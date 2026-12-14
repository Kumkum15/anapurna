from decimal import Decimal

import pytest
from django.core.exceptions import ValidationError
from django.core.management import call_command
from rest_framework.test import APIClient

from apps.accounts.models import User
from apps.orders.models import Order
from apps.restaurant.models import RestaurantSettings

pytestmark = pytest.mark.django_db


@pytest.fixture
def client():
    return APIClient()


@pytest.fixture
def seeded(settings, tmp_path):
    settings.MEDIA_ROOT = tmp_path
    call_command("seed_demo", verbosity=0)


def test_seed_creates_20_dishes_and_4_riders(seeded):
    from apps.menu.models import MenuItem

    assert MenuItem.objects.count() == 20
    assert User.objects.filter(role=User.Role.RIDER).count() == 4


def test_menu_api_lists_items_and_filters_by_category(client, seeded):
    r = client.get("/api/menu/items/")
    assert r.status_code == 200
    assert len(r.json()) == 20

    r = client.get("/api/menu/items/?category=desserts")
    assert {i["name"] for i in r.json()} == {"Gulab Jamun", "Rasmalai"}


def test_delivery_check_inside_and_outside_radius(client):
    # Kothrud Depot area (~1 km away) -> deliverable
    r = client.post("/api/restaurant/delivery-check/", {"latitude": "18.5040", "longitude": "73.8000"}, format="json")
    assert r.json()["deliverable"] is True
    # Lonavala (~50 km away) -> not deliverable
    r = client.post("/api/restaurant/delivery-check/", {"latitude": "18.7546", "longitude": "73.4062"}, format="json")
    assert r.json()["deliverable"] is False


def test_delivery_fee_rules():
    rs = RestaurantSettings.load()
    assert rs.delivery_fee_for(2.0, Decimal("200")) == Decimal("20.00")   # within first 3 km
    assert rs.delivery_fee_for(7.2, Decimal("200")) == Decimal("45.00")   # 20 + 5 * 5 km
    assert rs.delivery_fee_for(7.2, Decimal("600")) == Decimal("0.00")    # free above 499


def test_order_state_machine():
    customer = User.objects.create_user(phone="9876543210", name="Test")
    order = Order.objects.create(
        customer=customer, delivery_address="Kothrud", delivery_latitude=18.5,
        delivery_longitude=73.8, payment_method=Order.PaymentMethod.COD,
    )
    assert order.order_number.startswith("AN")
    with pytest.raises(ValidationError):
        order.transition_to(Order.Status.DELIVERED)

    for s in ["accepted", "preparing", "ready", "picked_up", "out_for_delivery", "delivered"]:
        order.transition_to(s)
    order.refresh_from_db()
    assert order.payment_status == Order.PaymentStatus.PAID  # COD marked paid on delivery
    assert order.status_logs.count() == 6
