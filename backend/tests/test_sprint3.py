import hashlib
import hmac
import json
from datetime import time, timedelta

import pytest
from asgiref.sync import async_to_sync
from channels.testing import WebsocketCommunicator
from django.core.management import call_command
from django.utils import timezone
from rest_framework.test import APIClient
from rest_framework_simplejwt.tokens import RefreshToken

from apps.accounts.models import User
from apps.delivery.models import RiderProfile
from apps.menu.models import MenuItem
from apps.notifications.models import DeviceToken
from apps.orders.models import Order
from apps.payments import razorpay_client
from apps.payments.models import Payment
from apps.restaurant.models import RestaurantSettings

pytestmark = pytest.mark.django_db

KEY_SECRET = "test_secret_123"
WEBHOOK_SECRET = "whsec_456"
KOTHRUD = {"latitude": "18.504000", "longitude": "73.800000"}


@pytest.fixture(autouse=True)
def setup(settings, tmp_path, monkeypatch):
    from django.core.cache import cache

    cache.clear()
    settings.MEDIA_ROOT = tmp_path
    settings.DEBUG = True
    settings.RAZORPAY_KEY_ID = "rzp_test_abc"
    settings.RAZORPAY_KEY_SECRET = KEY_SECRET
    settings.RAZORPAY_WEBHOOK_SECRET = WEBHOOK_SECRET
    settings.CHANNEL_LAYERS = {"default": {"BACKEND": "channels.layers.InMemoryChannelLayer"}}
    call_command("seed_demo", verbosity=0)
    rs = RestaurantSettings.load()
    rs.opens_at, rs.closes_at = time(0, 0), time(23, 59, 59)
    rs.save()

    # Fake Razorpay API: record calls, return realistic payloads.
    calls = {"orders": [], "refunds": []}

    def fake_create_order(amount, receipt, notes=None):
        rid = f"order_TEST{len(calls['orders']) + 1}"
        calls["orders"].append({"id": rid, "amount": razorpay_client.to_paise(amount), "receipt": receipt})
        return {"id": rid, "amount": razorpay_client.to_paise(amount), "currency": "INR"}

    def fake_refund(payment_id, amount=None):
        calls["refunds"].append({"payment_id": payment_id, "amount": amount})
        return {"id": f"rfnd_{payment_id}", "status": "processed"}

    monkeypatch.setattr(razorpay_client, "create_order", fake_create_order)
    monkeypatch.setattr(razorpay_client, "refund", fake_refund)
    return calls


@pytest.fixture
def rzp_calls(setup):
    return setup


def sign(order_id, payment_id, secret=KEY_SECRET):
    return hmac.new(secret.encode(), f"{order_id}|{payment_id}".encode(), hashlib.sha256).hexdigest()


def login(client, phone):
    code = client.post("/api/auth/otp/request/", {"phone": phone}).json()["debug_otp"]
    r = client.post("/api/auth/otp/verify/", {"phone": phone, "code": code}).json()
    client.credentials(HTTP_AUTHORIZATION=f"Bearer {r['access']}")
    return User.objects.get(phone=phone)


@pytest.fixture
def customer():
    c = APIClient()
    user = login(c, "9876543210")
    addr = c.post("/api/auth/addresses/", {"line1": "Flat 4", "city": "Pune", "pincode": "411038", **KOTHRUD}).json()
    c.address_id = addr["id"]
    c.user = user
    return c


@pytest.fixture
def staff():
    c = APIClient()
    c.force_authenticate(User.objects.create_superuser(phone="9999999990", password="x", name="Owner"))
    return c


def rider_client(phone="9000000001"):
    c = APIClient()
    c.force_authenticate(User.objects.get(phone=phone))
    return c


def cart():
    dal = MenuItem.objects.get(name="Dal Makhani")
    return [{"menu_item": dal.id, "variant": dal.variants.get(name="Full").id, "quantity": 1}]


def place(client, method="cod"):
    r = client.post("/api/orders/", {"items": cart(), "address_id": client.address_id, "payment_method": method}, format="json")
    assert r.status_code == 201, r.json()
    return r.json()


# ---------------- Online payment ----------------

def test_online_order_waits_for_payment_and_returns_checkout(customer, rzp_calls):
    o = place(customer, "online")
    assert o["status"] == "payment_pending"
    assert o["can_cancel"] is True
    rz = o["razorpay"]
    assert rz["key"] == "rzp_test_abc"
    assert rz["amount"] == round(float(o["total"]) * 100)
    assert rz["prefill"]["contact"] == "+919876543210"
    assert rzp_calls["orders"][0]["receipt"] == o["order_number"]


def test_unpaid_online_order_hidden_from_kitchen(customer, staff):
    place(customer, "online")
    assert staff.get("/api/staff/orders/").json() == []


def test_verify_payment_marks_paid_and_sends_to_kitchen(customer, staff):
    o = place(customer, "online")
    rid = o["razorpay"]["razorpay_order_id"]
    r = customer.post("/api/payments/razorpay/verify/", {
        "razorpay_order_id": rid, "razorpay_payment_id": "pay_ABC", "razorpay_signature": sign(rid, "pay_ABC"),
    })
    assert r.status_code == 200, r.json()
    assert r.json()["status"] == "placed" and r.json()["payment_status"] == "paid"
    assert Payment.objects.get(razorpay_order_id=rid).status == "captured"
    assert [x["order_number"] for x in staff.get("/api/staff/orders/").json()] == [o["order_number"]]


def test_tampered_signature_rejected(customer):
    o = place(customer, "online")
    rid = o["razorpay"]["razorpay_order_id"]
    r = customer.post("/api/payments/razorpay/verify/", {
        "razorpay_order_id": rid, "razorpay_payment_id": "pay_ABC", "razorpay_signature": sign(rid, "pay_OTHER"),
    })
    assert r.status_code == 400
    assert Order.objects.get(pk=o["id"]).status == "payment_pending"


def test_retry_payment_reuses_razorpay_order(customer, rzp_calls):
    o = place(customer, "online")
    again = customer.post("/api/payments/razorpay/start/", {"order_id": o["id"]}).json()
    assert again["razorpay_order_id"] == o["razorpay"]["razorpay_order_id"]
    assert len(rzp_calls["orders"]) == 1


def _webhook(client, event):
    body = json.dumps(event).encode()
    sig = hmac.new(WEBHOOK_SECRET.encode(), body, hashlib.sha256).hexdigest()
    return client.post("/api/payments/razorpay/webhook/", body, content_type="application/json", HTTP_X_RAZORPAY_SIGNATURE=sig)


def test_webhook_captures_payment_idempotently(customer):
    o = place(customer, "online")
    rid = o["razorpay"]["razorpay_order_id"]
    event = {"event": "payment.captured", "payload": {"payment": {"entity": {"id": "pay_WH", "order_id": rid, "method": "upi"}}}}
    anon = APIClient()
    assert _webhook(anon, event).status_code == 200
    assert _webhook(anon, event).status_code == 200  # Razorpay retries: must not double-process
    order = Order.objects.get(pk=o["id"])
    assert order.status == "placed" and order.payment_status == "paid"
    assert order.status_logs.filter(to_status="placed").count() == 1
    assert Payment.objects.get(razorpay_order_id=rid).method == "upi"


def test_webhook_with_bad_signature_rejected(customer):
    o = place(customer, "online")
    body = json.dumps({"event": "payment.captured", "payload": {"payment": {"entity": {"id": "x", "order_id": o["razorpay"]["razorpay_order_id"]}}}})
    r = APIClient().post("/api/payments/razorpay/webhook/", body, content_type="application/json", HTTP_X_RAZORPAY_SIGNATURE="forged")
    assert r.status_code == 400
    assert Order.objects.get(pk=o["id"]).status == "payment_pending"


def test_rejecting_paid_order_refunds(customer, staff, rzp_calls, django_capture_on_commit_callbacks):
    o = place(customer, "online")
    rid = o["razorpay"]["razorpay_order_id"]
    customer.post("/api/payments/razorpay/verify/", {"razorpay_order_id": rid, "razorpay_payment_id": "pay_R", "razorpay_signature": sign(rid, "pay_R")})
    with django_capture_on_commit_callbacks(execute=True):
        staff.post(f"/api/orders/{o['id']}/status/", {"status": "rejected"})
    assert rzp_calls["refunds"] == [{"payment_id": "pay_R", "amount": Payment.objects.get(razorpay_order_id=rid).amount}]
    assert Order.objects.get(pk=o["id"]).payment_status == "refunded"


def test_unpaid_orders_expire(customer):
    o = place(customer, "online")
    Order.objects.filter(pk=o["id"]).update(created_at=timezone.now() - timedelta(minutes=16))
    call_command("expire_unpaid_orders", verbosity=0)
    assert Order.objects.get(pk=o["id"]).status == "cancelled"


def test_online_unavailable_without_keys(customer, settings):
    settings.RAZORPAY_KEY_ID = ""
    r = customer.post("/api/orders/", {"items": cart(), "address_id": customer.address_id, "payment_method": "online"}, format="json")
    assert r.status_code == 400


# ---------------- Kitchen board & staff API ----------------

def test_kitchen_page_requires_staff(customer):
    from django.test import Client

    assert Client().get("/kitchen/").status_code == 302  # -> admin login
    web = Client()
    web.force_login(User.objects.create_superuser(phone="9999999991", password="x", name="Chef"))
    r = web.get("/kitchen/")
    assert r.status_code == 200 and b"Kitchen" in r.content


def test_staff_orders_and_riders(customer, staff):
    place(customer)
    orders = staff.get("/api/staff/orders/").json()
    assert orders[0]["customer_phone"] == "9876543210"
    riders = staff.get("/api/staff/riders/").json()
    assert len(riders) == 4 and {"is_on_duty", "active_orders"} <= set(riders[0])
    assert customer.get("/api/staff/orders/").status_code == 403


def test_assign_rider_rules(customer, staff):
    o = place(customer)
    rider = User.objects.get(phone="9000000001")
    # can't assign before the kitchen accepts
    assert staff.post(f"/api/orders/{o['id']}/assign/", {"rider_id": rider.id}).status_code == 400
    staff.post(f"/api/orders/{o['id']}/status/", {"status": "accepted"})
    r = staff.post(f"/api/orders/{o['id']}/assign/", {"rider_id": rider.id})
    assert r.status_code == 200 and r.json()["rider_name"] == "Rahul Patil"
    # a customer can't be assigned as rider
    assert staff.post(f"/api/orders/{o['id']}/assign/", {"rider_id": customer.user.id}).status_code == 400


# ---------------- Rider flow ----------------

def _ready_order_for_rider(customer, staff, method="cod"):
    o = place(customer, method)
    for s in ("accepted", "preparing"):
        staff.post(f"/api/orders/{o['id']}/status/", {"status": s})
    staff.post(f"/api/orders/{o['id']}/assign/", {"rider_id": User.objects.get(phone="9000000001").id})
    staff.post(f"/api/orders/{o['id']}/status/", {"status": "ready"})
    return o


def test_rider_full_delivery_flow(customer, staff):
    o = _ready_order_for_rider(customer, staff)
    rider = rider_client()
    assert rider.post("/api/rider/duty/", {"on_duty": True}, format="json").json()["is_on_duty"] is True

    mine = rider.get("/api/rider/orders/").json()
    assert [x["id"] for x in mine["active"]] == [o["id"]]
    assert mine["active"][0]["customer_phone"] == "9876543210"

    assert rider.post(f"/api/rider/orders/{o['id']}/pickup/").json()["status"] == "out_for_delivery"
    # customer now sees the rider
    assert customer.get(f"/api/orders/{o['id']}/").json()["rider"]["name"] == "Rahul Patil"
    # can't go off duty mid-delivery
    assert rider.post("/api/rider/duty/", {"on_duty": False}, format="json").status_code == 400
    # COD needs cash confirmation
    assert rider.post(f"/api/rider/orders/{o['id']}/deliver/").status_code == 400
    r = rider.post(f"/api/rider/orders/{o['id']}/deliver/", {"cash_collected": True}, format="json")
    assert r.json()["status"] == "delivered" and r.json()["payment_status"] == "paid"
    summary = rider.get("/api/rider/orders/").json()
    assert summary["active"] == [] and summary["cash_collected_today"] == r.json()["total"]


def test_other_rider_cannot_touch_order(customer, staff):
    o = _ready_order_for_rider(customer, staff)
    assert rider_client("9000000002").post(f"/api/rider/orders/{o['id']}/pickup/").status_code == 404
    assert customer.get("/api/rider/orders/").status_code == 403  # customers can't use rider API


def test_rider_location_updates_profile(customer, staff):
    o = _ready_order_for_rider(customer, staff)
    rider = rider_client()
    rider.post(f"/api/rider/orders/{o['id']}/pickup/")
    assert rider.post("/api/rider/location/", {"latitude": 18.5101234, "longitude": 73.8055678}, format="json").status_code == 200
    p = RiderProfile.objects.get(user__phone="9000000001")
    assert float(p.current_latitude) == pytest.approx(18.510123)
    assert customer.get(f"/api/orders/{o['id']}/").json()["rider"]["latitude"] == pytest.approx(18.510123)


@pytest.mark.django_db(transaction=True)
def test_customer_receives_rider_location_live(setup):
    from config.asgi import application

    c = APIClient()
    user = login(c, "9876500002")
    c.address_id = c.post("/api/auth/addresses/", {"line1": "A", "city": "Pune", "pincode": "411038", **KOTHRUD}).json()["id"]
    staff_c = APIClient()
    staff_c.force_authenticate(User.objects.create_superuser(phone="9999999992", password="x", name="O"))
    o = _ready_order_for_rider(c, staff_c)
    rider = rider_client()
    rider.post(f"/api/rider/orders/{o['id']}/pickup/")
    token = str(RefreshToken.for_user(user).access_token)

    async def scenario():
        comm = WebsocketCommunicator(application, f"/ws/orders/{o['id']}/?token={token}", headers=[(b"host", b"localhost")])
        assert (await comm.connect())[0]
        assert (await comm.receive_json_from(timeout=3))["status"] == "out_for_delivery"

        from channels.db import database_sync_to_async

        await database_sync_to_async(rider.post)("/api/rider/location/", {"latitude": 18.51, "longitude": 73.81}, format="json")
        msg = await comm.receive_json_from(timeout=3)
        assert msg["type"] == "location" and msg["latitude"] == pytest.approx(18.51)
        await comm.disconnect()

    async_to_sync(scenario)()


# ---------------- Notifications ----------------

def test_device_registration_and_push_on_status(customer, staff, caplog, django_capture_on_commit_callbacks):
    assert customer.post("/api/notifications/devices/", {"token": "fcm-token-1"}).status_code == 201
    assert DeviceToken.objects.get(token="fcm-token-1").user == customer.user
    o = place(customer)
    with caplog.at_level("INFO", logger="apps.notifications.services"), django_capture_on_commit_callbacks(execute=True):
        staff.post(f"/api/orders/{o['id']}/status/", {"status": "accepted"})
    assert any("Order confirmed" in r.getMessage() and "devices=1" in r.getMessage() for r in caplog.records)
