"""Order business logic: pricing, placing orders, status changes + live broadcasts.

All money is computed here from the database. The app only sends *what* it wants
(item ids, variant, add-ons, quantity); it never sends prices.
"""
from dataclasses import dataclass, field
from decimal import ROUND_HALF_UP, Decimal

from asgiref.sync import async_to_sync
from channels.layers import get_channel_layer
from django.db import transaction
from rest_framework.exceptions import ValidationError

from apps.accounts.models import Address
from apps.menu.models import MenuItem
from apps.restaurant.models import RestaurantSettings, num

from .models import Order, OrderItem, OrderStatusLog

MAX_QTY_PER_LINE = 20


def money(v) -> Decimal:
    return Decimal(v).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)


@dataclass
class QuoteLine:
    menu_item: MenuItem
    name: str
    variant_name: str
    unit_price: Decimal
    add_ons: list
    quantity: int
    is_jain: bool

    @property
    def line_total(self) -> Decimal:
        return money(self.unit_price * self.quantity)


@dataclass
class Quote:
    lines: list = field(default_factory=list)
    subtotal: Decimal = Decimal("0")
    packaging_charge: Decimal = Decimal("0")
    delivery_fee: Decimal = Decimal("0")
    tax: Decimal = Decimal("0")
    discount: Decimal = Decimal("0")
    total: Decimal = Decimal("0")
    distance_km: float | None = None
    address: Address | None = None
    min_order_amount: Decimal = Decimal("0")
    errors: list = field(default_factory=list)

    def as_dict(self):
        return {
            "items": [
                {
                    "menu_item": ln.menu_item.id, "name": ln.name, "variant_name": ln.variant_name,
                    "unit_price": str(ln.unit_price), "add_ons": ln.add_ons, "quantity": ln.quantity,
                    "is_jain": ln.is_jain, "line_total": str(ln.line_total),
                }
                for ln in self.lines
            ],
            "subtotal": str(self.subtotal),
            "packaging_charge": str(self.packaging_charge),
            "delivery_fee": str(self.delivery_fee),
            "tax": str(self.tax),
            "discount": str(self.discount),
            "total": str(self.total),
            "distance_km": None if self.distance_km is None else round(self.distance_km, 2),
            "min_order_amount": str(self.min_order_amount),
            "can_place_order": not self.errors,
            "errors": self.errors,
        }


def build_quote(user, items: list[dict], address_id: int | None = None) -> Quote:
    """Price a cart. Problems that block ordering go into quote.errors (not exceptions),
    so the app can show them on the cart screen."""
    rs = RestaurantSettings.load()
    q = Quote(min_order_amount=rs.min_order_amount)

    if not items:
        raise ValidationError({"items": "Your cart is empty."})

    ids = {int(i["menu_item"]) for i in items}
    menu = {
        m.id: m
        for m in MenuItem.objects.filter(id__in=ids).select_related("category").prefetch_related("variants", "add_ons")
    }

    for raw in items:
        item = menu.get(int(raw["menu_item"]))
        if item is None:
            q.errors.append("An item in your cart is no longer on the menu.")
            continue
        if not item.is_available or not item.category.is_active:
            q.errors.append(f"{item.name} is sold out right now.")

        qty = int(raw.get("quantity", 1))
        if not 1 <= qty <= MAX_QTY_PER_LINE:
            raise ValidationError({"items": f"Quantity for {item.name} must be between 1 and {MAX_QTY_PER_LINE}."})

        variants = {v.id: v for v in item.variants.all()}
        variant_id = raw.get("variant")
        if variants:
            variant = variants.get(int(variant_id)) if variant_id else None
            if variant is None:
                raise ValidationError({"items": f"Please choose a portion for {item.name}."})
            base, variant_name = variant.price, variant.name
        else:
            base, variant_name = item.price, ""

        allowed = {a.id: a for a in item.add_ons.all() if a.is_available}
        chosen = []
        for aid in raw.get("add_ons", []) or []:
            addon = allowed.get(int(aid))
            if addon is None:
                raise ValidationError({"items": f"An add-on for {item.name} is not available."})
            chosen.append(addon)

        is_jain = bool(raw.get("is_jain", False))
        if is_jain and not item.jain_available:
            raise ValidationError({"items": f"{item.name} is not available in Jain style."})

        unit = money(base + sum((a.price for a in chosen), Decimal("0")))
        q.lines.append(QuoteLine(
            menu_item=item, name=item.name, variant_name=variant_name, unit_price=unit,
            add_ons=[{"name": a.name, "price": str(a.price)} for a in chosen],
            quantity=qty, is_jain=is_jain,
        ))

    q.subtotal = money(sum((ln.line_total for ln in q.lines), Decimal("0")))
    q.packaging_charge = money(rs.packaging_charge)

    if address_id:
        try:
            q.address = Address.objects.get(pk=address_id, user=user)
        except Address.DoesNotExist:
            raise ValidationError({"address_id": "Address not found."})
        q.distance_km = rs.distance_km(q.address.latitude, q.address.longitude)
        if q.distance_km > float(rs.delivery_radius_km):
            q.errors.append(f"This address is outside our {num(rs.delivery_radius_km)} km delivery area.")
        q.delivery_fee = money(rs.delivery_fee_for(q.distance_km, q.subtotal))

    q.tax = money((q.subtotal + q.packaging_charge) * rs.gst_percent / 100)
    q.total = money(q.subtotal + q.packaging_charge + q.delivery_fee + q.tax - q.discount)

    if q.subtotal < rs.min_order_amount:
        q.errors.append(f"Minimum order is ₹{num(rs.min_order_amount)}. Add ₹{num(rs.min_order_amount - q.subtotal)} more.")
    if not rs.is_open_now():
        q.errors.append(
            "We are not accepting orders right now."
            if not rs.is_accepting_orders
            else f"We are closed now. Orders open {rs.opens_at:%I:%M %p} – {rs.closes_at:%I:%M %p}."
        )
    return q


@transaction.atomic
def place_order(user, items, address_id, payment_method, instructions="") -> Order:
    rs = RestaurantSettings.load()
    if not address_id:
        raise ValidationError({"address_id": "Please choose a delivery address."})
    if payment_method == Order.PaymentMethod.COD and not rs.cod_enabled:
        raise ValidationError({"payment_method": "Cash on delivery is not available right now."})
    if payment_method == Order.PaymentMethod.ONLINE:
        from apps.payments import razorpay_client

        if not rs.online_payment_enabled or not razorpay_client.is_configured():
            raise ValidationError({"payment_method": "Online payment is not available right now. Please choose Cash on delivery."})

    q = build_quote(user, items, address_id)
    if q.errors:
        raise ValidationError({"detail": q.errors[0], "errors": q.errors})

    a = q.address
    parts = [a.line1, a.line2, a.landmark and f"Near {a.landmark}", f"{a.city} {a.pincode}"]
    order = Order.objects.create(
        customer=user,
        delivery_address=", ".join(p for p in parts if p),
        delivery_latitude=a.latitude,
        delivery_longitude=a.longitude,
        distance_km=money(q.distance_km),
        subtotal=q.subtotal,
        delivery_fee=q.delivery_fee,
        packaging_charge=q.packaging_charge,
        tax=q.tax,
        discount=q.discount,
        total=q.total,
        payment_method=payment_method,
        instructions=instructions[:255],
        # Online orders reach the kitchen only after payment is confirmed.
        status=Order.Status.PAYMENT_PENDING if payment_method == Order.PaymentMethod.ONLINE else Order.Status.PLACED,
    )
    OrderItem.objects.bulk_create([
        OrderItem(
            order=order, menu_item=ln.menu_item, name=ln.name, variant_name=ln.variant_name,
            unit_price=ln.unit_price, add_ons=ln.add_ons, quantity=ln.quantity,
            is_jain=ln.is_jain, line_total=ln.line_total,
        )
        for ln in q.lines
    ])
    if order.status == Order.Status.PLACED:
        transaction.on_commit(lambda: _after_status_change(order.pk))
    return order


def change_status(order: Order, new_status: str, by_user=None, note="") -> Order:
    from django.core.exceptions import ValidationError as DjangoValidationError

    with transaction.atomic():
        order = Order.objects.select_for_update().get(pk=order.pk)
        try:
            order.transition_to(new_status, by_user=by_user, note=note)
        except DjangoValidationError as e:
            raise ValidationError({"status": e.messages[0]})
        transaction.on_commit(lambda: _after_status_change(order.pk))
    return order


def _after_status_change(order_id: int) -> None:
    """Side effects once a status change is committed: refund, live update, push."""
    from apps.notifications.services import notify_order_status
    from apps.payments.services import refund_if_paid

    order = Order.objects.select_related("rider", "customer").get(pk=order_id)
    if order.status in (Order.Status.CANCELLED, Order.Status.REJECTED) and order.payment_status == Order.PaymentStatus.PAID:
        refund_if_paid(order)
        order.refresh_from_db()
    broadcast(order)
    notify_order_status(order)


ASSIGNABLE_STATUSES = (Order.Status.ACCEPTED, Order.Status.PREPARING, Order.Status.READY)


def assign_rider(order: Order, rider, by_user=None) -> Order:
    from apps.accounts.models import User
    from apps.notifications.services import notify_rider_assigned

    if rider.role != User.Role.RIDER or not rider.is_active:
        raise ValidationError({"rider_id": "Choose an active rider."})
    with transaction.atomic():
        order = Order.objects.select_for_update().get(pk=order.pk)
        if order.status not in ASSIGNABLE_STATUSES:
            raise ValidationError({"detail": f"A rider can't be assigned while the order is '{order.get_status_display()}'."})
        order.rider = rider
        order.save(update_fields=["rider", "updated_at"])
        OrderStatusLog.objects.create(
            order=order, from_status=order.status, to_status=order.status, by=by_user,
            note=f"Rider assigned: {rider.name or rider.phone}",
        )
    transaction.on_commit(lambda: (broadcast(order), notify_rider_assigned(order)))
    return order


def order_event(order: Order) -> dict:
    return {
        "order_id": order.id,
        "order_number": order.order_number,
        "status": order.status,
        "status_display": order.get_status_display(),
        "payment_status": order.payment_status,
        "rider_id": order.rider_id,
        "total": str(order.total),
        "updated_at": order.updated_at.isoformat(),
    }


def broadcast(order: Order) -> None:
    """Push the order's latest state to the customer's tracking screen, the kitchen board
    and the assigned rider. Unpaid online orders are not shown to the kitchen."""
    layer = get_channel_layer()
    if layer is None:
        return
    data = order_event(order)
    send = async_to_sync(layer.group_send)
    send(f"order_{order.id}", {"type": "order.update", "data": data})
    if order.status != Order.Status.PAYMENT_PENDING:
        kind = "order.new" if order.status == Order.Status.PLACED else "order.update"
        send("kitchen", {"type": kind, "data": data})
    if order.rider_id:
        send(f"rider_{order.rider_id}", {"type": "order.update", "data": data})


def broadcast_rider_location(rider_id: int, latitude, longitude) -> None:
    """Live rider position to customers whose order is on the way, and to the kitchen board."""
    layer = get_channel_layer()
    if layer is None:
        return
    send = async_to_sync(layer.group_send)
    data = {"rider_id": rider_id, "latitude": float(latitude), "longitude": float(longitude)}
    active = Order.objects.filter(
        rider_id=rider_id, status__in=(Order.Status.PICKED_UP, Order.Status.OUT_FOR_DELIVERY)
    ).values_list("id", flat=True)
    for order_id in active:
        send(f"order_{order_id}", {"type": "order.location", "data": {**data, "order_id": order_id}})
    send("kitchen", {"type": "rider.location", "data": data})
