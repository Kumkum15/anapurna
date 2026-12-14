import uuid
from decimal import Decimal

from django.conf import settings
from django.core.exceptions import ValidationError
from django.db import models
from django.utils import timezone


class Order(models.Model):
    class Status(models.TextChoices):
        # Online orders wait here until Razorpay confirms payment; the kitchen never sees them.
        PAYMENT_PENDING = "payment_pending", "Awaiting payment"
        PLACED = "placed", "Placed"
        ACCEPTED = "accepted", "Accepted"
        PREPARING = "preparing", "Preparing"
        READY = "ready", "Ready for pickup"
        PICKED_UP = "picked_up", "Picked up"
        OUT_FOR_DELIVERY = "out_for_delivery", "Out for delivery"
        DELIVERED = "delivered", "Delivered"
        CANCELLED = "cancelled", "Cancelled"
        REJECTED = "rejected", "Rejected"

    # Allowed status transitions (the order state machine).
    TRANSITIONS = {
        Status.PAYMENT_PENDING: {Status.PLACED, Status.CANCELLED},
        Status.PLACED: {Status.ACCEPTED, Status.REJECTED, Status.CANCELLED},
        Status.ACCEPTED: {Status.PREPARING, Status.CANCELLED},
        Status.PREPARING: {Status.READY, Status.CANCELLED},
        Status.READY: {Status.PICKED_UP},
        Status.PICKED_UP: {Status.OUT_FOR_DELIVERY},
        Status.OUT_FOR_DELIVERY: {Status.DELIVERED},
        Status.DELIVERED: set(),
        Status.CANCELLED: set(),
        Status.REJECTED: set(),
    }

    class PaymentMethod(models.TextChoices):
        COD = "cod", "Cash on delivery"
        ONLINE = "online", "Online (Razorpay)"

    class PaymentStatus(models.TextChoices):
        PENDING = "pending", "Pending"
        PAID = "paid", "Paid"
        FAILED = "failed", "Failed"
        REFUNDED = "refunded", "Refunded"

    order_number = models.CharField(max_length=20, unique=True, editable=False)
    customer = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.PROTECT, related_name="orders"
    )
    rider = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True,
        related_name="deliveries", limit_choices_to={"role": "rider"},
    )
    status = models.CharField(max_length=20, choices=Status.choices, default=Status.PLACED)

    # Delivery address snapshot (kept even if the customer edits/deletes the address later).
    delivery_address = models.TextField()
    delivery_latitude = models.DecimalField(max_digits=9, decimal_places=6)
    delivery_longitude = models.DecimalField(max_digits=9, decimal_places=6)
    distance_km = models.DecimalField(max_digits=6, decimal_places=2, default=Decimal("0"))

    # Money: always computed on the server, never trusted from the app.
    subtotal = models.DecimalField(max_digits=10, decimal_places=2, default=Decimal("0"))
    delivery_fee = models.DecimalField(max_digits=8, decimal_places=2, default=Decimal("0"))
    packaging_charge = models.DecimalField(max_digits=8, decimal_places=2, default=Decimal("0"))
    tax = models.DecimalField(max_digits=8, decimal_places=2, default=Decimal("0"))
    discount = models.DecimalField(max_digits=8, decimal_places=2, default=Decimal("0"))
    total = models.DecimalField(max_digits=10, decimal_places=2, default=Decimal("0"))

    payment_method = models.CharField(max_length=10, choices=PaymentMethod.choices)
    payment_status = models.CharField(
        max_length=10, choices=PaymentStatus.choices, default=PaymentStatus.PENDING
    )

    instructions = models.CharField(max_length=255, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)
    delivered_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        ordering = ["-created_at"]

    def __str__(self):
        return self.order_number

    def save(self, *args, **kwargs):
        if not self.order_number:
            self.order_number = "AN" + timezone.localtime().strftime("%y%m%d") + uuid.uuid4().hex[:5].upper()
        super().save(*args, **kwargs)

    def can_transition_to(self, new_status) -> bool:
        return new_status in self.TRANSITIONS.get(self.status, set())

    def transition_to(self, new_status, by_user=None, note=""):
        if not self.can_transition_to(new_status):
            raise ValidationError(f"Cannot change order from '{self.status}' to '{new_status}'.")
        old = self.status
        self.status = new_status
        if new_status == self.Status.DELIVERED:
            self.delivered_at = timezone.now()
            if self.payment_method == self.PaymentMethod.COD:
                self.payment_status = self.PaymentStatus.PAID
        self.save()
        OrderStatusLog.objects.create(order=self, from_status=old, to_status=new_status, by=by_user, note=note)


class OrderItem(models.Model):
    order = models.ForeignKey(Order, on_delete=models.CASCADE, related_name="items")
    menu_item = models.ForeignKey("menu.MenuItem", on_delete=models.SET_NULL, null=True)
    # Snapshots so old orders stay correct after menu changes.
    name = models.CharField(max_length=150)
    variant_name = models.CharField(max_length=50, blank=True)
    unit_price = models.DecimalField(max_digits=8, decimal_places=2)
    add_ons = models.JSONField(default=list, blank=True)  # [{"name": "...", "price": "10.00"}]
    quantity = models.PositiveSmallIntegerField(default=1)
    is_jain = models.BooleanField(default=False)
    line_total = models.DecimalField(max_digits=10, decimal_places=2)

    def __str__(self):
        return f"{self.quantity} × {self.name}"


class OrderStatusLog(models.Model):
    order = models.ForeignKey(Order, on_delete=models.CASCADE, related_name="status_logs")
    from_status = models.CharField(max_length=20, choices=Order.Status.choices)
    to_status = models.CharField(max_length=20, choices=Order.Status.choices)
    by = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True)
    note = models.CharField(max_length=255, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["created_at"]
