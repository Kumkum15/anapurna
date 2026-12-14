from django.db import models


class Payment(models.Model):
    """One Razorpay payment attempt for an order. COD orders don't create rows."""

    class Status(models.TextChoices):
        CREATED = "created", "Created"
        CAPTURED = "captured", "Captured"
        FAILED = "failed", "Failed"
        REFUNDED = "refunded", "Refunded"

    order = models.ForeignKey("orders.Order", on_delete=models.PROTECT, related_name="payments")
    amount = models.DecimalField(max_digits=10, decimal_places=2)
    status = models.CharField(max_length=10, choices=Status.choices, default=Status.CREATED)
    razorpay_order_id = models.CharField(max_length=64, unique=True)
    razorpay_payment_id = models.CharField(max_length=64, blank=True, db_index=True)
    razorpay_signature = models.CharField(max_length=256, blank=True)
    method = models.CharField(max_length=20, blank=True, help_text="upi / card / netbanking / wallet")
    error_reason = models.CharField(max_length=255, blank=True)
    razorpay_refund_id = models.CharField(max_length=64, blank=True)
    refund_error = models.CharField(max_length=255, blank=True)
    raw_webhook = models.JSONField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ["-created_at"]

    def __str__(self):
        return f"{self.razorpay_order_id} ({self.status})"
