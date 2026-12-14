from datetime import time
from decimal import Decimal

import pytest
from asgiref.sync import async_to_sync
from channels.testing import WebsocketCommunicator
from django.core.management import call_command
from rest_framework.test import APIClient
from rest_framework_simplejwt.tokens import RefreshToken

from apps.accounts.models import Address, PhoneOTP, User
from apps.menu.models import MenuItem
from apps.orders.models import Order
from apps.restaurant.models import RestaurantSettings

pytestmark = pytest.mark.django_db

KOTHRUD = {"latitude": "18.504000", "longitude": "73.800000"}  # ~1.2 km from restaurant


@pytest.fixture(autouse=True)
def setup(settings, tmp_path):
    from django.core.cache import cache

    cache.clear()  # reset rate-limit counters between tests
    settings.MEDIA_ROOT = tmp_path
    settings.DEBUG = True
    call_command("seed_demo", verbosity=0)
    rs = RestaurantSettings.load()
    rs.opens_at, rs.closes_at = time(0, 0), time(23, 59, 59)  # always open during tests
    rs.save()


def login(client, phone="9876543210"):
    code = client.post("/api/auth/otp/request/", {"phone": phone}).json()["debug_otp"]
    r = client.post("/api/auth/otp/verify/", {"phone": phone, "code": code})
    assert r.status_code == 200, r.json()
    client.credentials(HTTP_AUTHORIZATION=f"Bearer {r.json()['access']}")
    return r.json()


@pytest.fixture
def customer_client():
    c = APIClient()
    login(c)
    return c


@pytest.fixture
def address(customer_client):
    r = customer_client.post("/api/auth/addresses/", {
        "label": "home", "line1": "Flat 4, Sai Residency", "line2": "Karve Road",
        "city": "Pune", "pincode": "411038", **KOTHRUD,
    })
    assert r.status_code == 201, r.json()
    return r.json()


def item(name):
    return MenuItem.objects.get(name=name)


def cart_dal_and_naan():
    dal = item("Dal Makhani")
    full = dal.variants.get(name="Full")
    butter = dal.add_ons.get(name="Extra Butter")
    return [
        {"menu_item": dal.id, "variant": full.id, "add_ons": [butter.id], "quantity": 1},
        {"menu_item": item("Butter Naan").id, "quantity": 4},
    ]


# ---------------- OTP login ----------------

def test_otp_login_creates_customer_and_returns_tokens():
    c = APIClient()
    data = login(c, "9123456789")
    assert data["is_new"] is True
    assert data["user"]["role"] == "customer"
    assert User.objects.filter(phone="9123456789").exists()
    assert c.get("/api/auth/me/").json()["phone"] == "9123456789"
    # OTP is stored hashed, never in plain text
    assert not PhoneOTP.objects.filter(code_hash__regex=r"^\d{6}$").exists()


def test_wrong_otp_and_reuse_rejected():
    c = APIClient()
    code = c.post("/api/auth/otp/request/", {"phone": "9123456780"}).json()["debug_otp"]
    wrong = "000000" if code != "000000" else "111111"
    assert c.post("/api/auth/otp/verify/", {"phone": "9123456780", "code": wrong}).status_code == 400
    assert c.post("/api/auth/otp/verify/", {"phone": "9123456780", "code": code}).status_code == 200
    assert c.post("/api/auth/otp/verify/", {"phone": "9123456780", "code": code}).status_code == 400


def test_otp_resend_cooldown():
    c = APIClient()
    assert c.post("/api/auth/otp/request/", {"phone": "9123456781"}).status_code == 200
    assert c.post("/api/auth/otp/request/", {"phone": "9123456781"}).status_code == 429


def test_invalid_phone_rejected():
    assert APIClient().post("/api/auth/otp/request/", {"phone": "12345"}).status_code == 400


# ---------------- Addresses ----------------

def test_address_outside_radius_rejected(customer_client):
    r = customer_client.post("/api/auth/addresses/", {
        "line1": "Somewhere", "city": "Lonavala", "pincode": "410401",
        "latitude": "18.754600", "longitude": "73.406200",
    })
    assert r.status_code == 400
    assert "20 km" in str(r.json())


def test_first_address_becomes_default(address):
    assert address["is_default"] is True
    assert address["is_deliverable"] is True


# ---------------- Quote & place order ----------------

def test_quote_computes_prices_on_server(customer_client, address):
    r = customer_client.post("/api/orders/quote/", {"items": cart_dal_and_naan(), "address_id": address["id"]}, format="json")
    q = r.json()
    # Dal Full 220 + butter 15 = 235; Naan 50 x 4 = 200 -> subtotal 435
    assert q["subtotal"] == "435.00"
    assert q["packaging_charge"] == "10.00"
    assert q["delivery_fee"] == "20.00"           # < 3 km, under free-delivery threshold
    assert q["tax"] == "22.25"                     # 5% of 445
    assert q["total"] == "487.25"
    assert q["can_place_order"] is True


def test_quote_reports_min_order_and_sold_out(customer_client):
    tikka = item("Paneer Tikka")
    tikka.is_available = False
    tikka.save()
    r = customer_client.post("/api/orders/quote/", {"items": [
        {"menu_item": item("Tandoori Roti").id, "quantity": 1},
        {"menu_item": tikka.id, "quantity": 1},
    ]}, format="json").json()
    assert r["can_place_order"] is False
    assert any("sold out" in e for e in r["errors"])


def test_variant_required_for_items_with_portions(customer_client):
    r = customer_client.post("/api/orders/quote/", {"items": [{"menu_item": item("Dal Makhani").id}]}, format="json")
    assert r.status_code == 400


def test_place_cod_order_and_track(customer_client, address):
    r = customer_client.post("/api/orders/", {
        "items": cart_dal_and_naan(), "address_id": address["id"],
        "payment_method": "cod", "instructions": "Less spicy please",
    }, format="json")
    assert r.status_code == 201, r.json()
    order = r.json()
    assert order["status"] == "placed"
    assert order["total"] == "487.25"
    assert len(order["items"]) == 2
    assert "Karve Road" in order["delivery_address"]

    assert customer_client.get("/api/orders/").json()[0]["order_number"] == order["order_number"]
    assert customer_client.get(f"/api/orders/{order['id']}/").json()["can_cancel"] is True


def test_online_payment_not_yet_available(customer_client, address):
    r = customer_client.post("/api/orders/", {
        "items": cart_dal_and_naan(), "address_id": address["id"], "payment_method": "online",
    }, format="json")
    assert r.status_code == 400


def test_closed_restaurant_blocks_order(customer_client, address):
    rs = RestaurantSettings.load()
    rs.is_accepting_orders = False
    rs.save()
    r = customer_client.post("/api/orders/", {
        "items": cart_dal_and_naan(), "address_id": address["id"], "payment_method": "cod",
    }, format="json")
    assert r.status_code == 400


def test_customer_cannot_see_other_customers_orders(customer_client, address):
    oid = customer_client.post("/api/orders/", {
        "items": cart_dal_and_naan(), "address_id": address["id"], "payment_method": "cod",
    }, format="json").json()["id"]
    other = APIClient()
    login(other, "9988776655")
    assert other.get(f"/api/orders/{oid}/").status_code == 404


# ---------------- Status changes ----------------

def _place(client, address):
    return client.post("/api/orders/", {
        "items": cart_dal_and_naan(), "address_id": address["id"], "payment_method": "cod",
    }, format="json").json()


def test_customer_cancel_only_while_placed(customer_client, address):
    o = _place(customer_client, address)
    assert customer_client.post(f"/api/orders/{o['id']}/cancel/").json()["status"] == "cancelled"

    o2 = _place(customer_client, address)
    Order.objects.get(pk=o2["id"]).transition_to("accepted")
    assert customer_client.post(f"/api/orders/{o2['id']}/cancel/").status_code == 400


def test_staff_status_update_and_permissions(customer_client, address):
    o = _place(customer_client, address)
    # customers can't change status
    assert customer_client.post(f"/api/orders/{o['id']}/status/", {"status": "accepted"}).status_code == 403

    staff = APIClient()
    admin = User.objects.create_superuser(phone="9999999990", password="x", name="Owner")
    staff.force_authenticate(admin)
    assert staff.post(f"/api/orders/{o['id']}/status/", {"status": "accepted"}).json()["status"] == "accepted"
    # invalid jump is rejected by the state machine
    assert staff.post(f"/api/orders/{o['id']}/status/", {"status": "delivered"}).status_code == 400


# ---------------- WebSocket live tracking ----------------

@pytest.mark.django_db(transaction=True)
def test_websocket_receives_live_status(settings, tmp_path):
    from config.asgi import application

    settings.CHANNEL_LAYERS = {"default": {"BACKEND": "channels.layers.InMemoryChannelLayer"}}
    c = APIClient()
    login(c, "9876500000")
    addr = c.post("/api/auth/addresses/", {"line1": "A", "city": "Pune", "pincode": "411038", **KOTHRUD}).json()
    o = _place(c, addr)
    customer = User.objects.get(phone="9876500000")
    token = str(RefreshToken.for_user(customer).access_token)

    async def scenario():
        from channels.db import database_sync_to_async

        from apps.orders import services

        comm = WebsocketCommunicator(application, f"/ws/orders/{o['id']}/?token={token}",
                                     headers=[(b"host", b"localhost"), (b"origin", b"http://localhost")])
        connected, _ = await comm.connect()
        assert connected
        first = await comm.receive_json_from(timeout=3)
        assert first["status"] == "placed"

        order = await database_sync_to_async(Order.objects.get)(pk=o["id"])
        await database_sync_to_async(services.change_status)(order, "accepted")
        update = await comm.receive_json_from(timeout=3)
        assert update["status"] == "accepted"
        await comm.disconnect()

        # No/invalid token -> rejected
        bad = WebsocketCommunicator(application, f"/ws/orders/{o['id']}/?token=garbage",
                                    headers=[(b"host", b"localhost"), (b"origin", b"http://localhost")])
        connected, _ = await bad.connect()
        assert not connected

    async_to_sync(scenario)()


@pytest.mark.django_db(transaction=True)
def test_websocket_mobile_app_without_origin_header(settings):
    """The Android app sends no Origin header; it must still connect (JWT protects it),
    while a foreign website's Origin is still rejected."""
    from config.asgi import application

    settings.CHANNEL_LAYERS = {"default": {"BACKEND": "channels.layers.InMemoryChannelLayer"}}
    c = APIClient()
    login(c, "9876500001")
    addr = c.post("/api/auth/addresses/", {"line1": "A", "city": "Pune", "pincode": "411038", **KOTHRUD}).json()
    o = _place(c, addr)
    token = str(RefreshToken.for_user(User.objects.get(phone="9876500001")).access_token)

    async def scenario():
        app = WebsocketCommunicator(application, f"/ws/orders/{o['id']}/?token={token}",
                                    headers=[(b"host", b"10.0.2.2:8000")])
        connected, _ = await app.connect()
        assert connected
        assert (await app.receive_json_from(timeout=3))["status"] == "placed"
        await app.disconnect()

        evil = WebsocketCommunicator(application, f"/ws/orders/{o['id']}/?token={token}",
                                     headers=[(b"host", b"localhost"), (b"origin", b"https://evil.example.com")])
        connected, _ = await evil.connect()
        assert not connected

    async_to_sync(scenario)()
