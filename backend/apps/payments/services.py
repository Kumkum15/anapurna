"""Online payment flow.

1. App places an order with payment_method=online -> order is PAYMENT_PENDING.
2. start_payment() creates a Razorpay order; the app opens Razorpay Checkout with it.
3. Checkout success -> app calls verify (signature check) -> mark_paid() -> order PLACED,
   kitchen gets it. The Razorpay webhook does the same, so a payment still counts if the
   app is closed right after paying. mark_paid() is idempotent.
4. Unpaid orders are cancelled after PAYMENT_TIMEOUT (management command expire_unpaid_orders).
5. If a paid order is rejected/cancelled, refund_if_paid() refunds it.
"""
import logging
from datetime import timedelta

from django.db import transaction
from django.utils import timezone
from rest_framework.exceptions import ValidationError

from apps.orders.models import Order

from . import razorpay_client as rzp
from .models import Payment

log = logging.getLogger(__name__)

PAYMENT_TIMEOUT = timedelta(minutes=15)


def checkout_payload(payment: Payment, order: Order) -> dict:
    """Everything the app needs to open Razorpay Checkout."""
    from django.conf import settings

    from apps.restaurant.models import RestaurantSettings

    customer = order.customer
    return {
        "key": settings.RAZORPAY_KEY_ID,
        "razorpay_order_id": payment.razorpay_order_id,
        "amount": rzp.to_paise(payment.amount),
        "currency": "INR",
        "name": RestaurantSettings.load().name,
        "description": f"Order {order.order_number}",
        "prefill": {"contact": f"+91{customer.phone}", "name": customer.name, "email": customer.email},
    }


def start_payment(order: Order) -> dict:
    if order.payment_method != Order.PaymentMethod.ONLINE:
        raise ValidationError({"detail": "This order is not an online-payment order."})
    if order.status != Order.Status.PAYMENT_PENDING:
        raise ValidationError({"detail": "This order is already paid or closed."})
    if timezone.now() - order.created_at > PAYMENT_TIMEOUT:
        raise ValidationError({"detail": "Payment time for this order has expired. Please place a new order."})

    # Reuse an open Razorpay order for retries (same amount), so the customer isn't charged twice.
    payment = order.payments.filter(status=Payment.Status.CREATED, amount=order.total).first()
    if payment is None:
        try:
            rz = rzp.create_order(order.total, receipt=order.order_number, notes={"order_id": str(order.id)})
        except rzp.RazorpayError as e:
            log.error("Razorpay create_order failed for %s: %s", order.order_number, e)
            raise ValidationError({"detail": "Online payment is unavailable right now. Please try again or choose Cash on delivery."})
        payment = Payment.objects.create(order=order, amount=order.total, razorpay_order_id=rz["id"])
    return checkout_payload(payment, order)


def mark_paid(razorpay_order_id: str, razorpay_payment_id: str, signature: str = "", method: str = "", raw=None) -> Order:
    from apps.orders.services import change_status

    with transaction.atomic():
        try:
            payment = Payment.objects.select_for_update().select_related("order").get(razorpay_order_id=razorpay_order_id)
        except Payment.DoesNotExist:
            raise ValidationError({"detail": "Unknown payment."})
        order = payment.order
        if payment.status == Payment.Status.CAPTURED:
            return order  # already processed (checkout callback and webhook both arrive)

        payment.status = Payment.Status.CAPTURED
        payment.razorpay_payment_id = razorpay_payment_id
        payment.razorpay_signature = signature or payment.razorpay_signature
        payment.method = method or payment.method
        if raw is not None:
            payment.raw_webhook = raw
        payment.save()

        order.payment_status = Order.PaymentStatus.PAID
        order.save(update_fields=["payment_status", "updated_at"])

    if order.status == Order.Status.PAYMENT_PENDING:
        order = change_status(order, Order.Status.PLACED, note=f"Paid online ({payment.method or 'Razorpay'})")
    elif order.status == Order.Status.CANCELLED:
        # Paid after the order had already expired/cancelled: give the money back.
        log.warning("Payment %s captured for cancelled order %s; refunding", razorpay_payment_id, order.order_number)
        refund_if_paid(order)
    return order


def mark_failed(razorpay_order_id: str, reason: str = "", raw=None) -> None:
    payment = Payment.objects.filter(razorpay_order_id=razorpay_order_id, status=Payment.Status.CREATED).first()
    if payment:
        payment.status = Payment.Status.FAILED
        payment.error_reason = reason[:255]
        if raw is not None:
            payment.raw_webhook = raw
        payment.save()


def refund_if_paid(order: Order) -> None:
    """Full refund of a captured online payment. Failures are recorded, not raised,
    so cancelling/rejecting an order never gets stuck on the payment gateway."""
    payment = order.payments.filter(status=Payment.Status.CAPTURED).first()
    if payment is None:
        return
    try:
        res = rzp.refund(payment.razorpay_payment_id, payment.amount)
        payment.status = Payment.Status.REFUNDED
        payment.razorpay_refund_id = res.get("id", "")
        payment.refund_error = ""
        Order.objects.filter(pk=order.pk).update(payment_status=Order.PaymentStatus.REFUNDED)
    except rzp.RazorpayError as e:
        log.error("Refund failed for %s: %s", order.order_number, e)
        payment.refund_error = str(e)[:255]
    payment.save()


def expire_unpaid_orders() -> int:
    from apps.orders.services import change_status

    cutoff = timezone.now() - PAYMENT_TIMEOUT
    count = 0
    for order in Order.objects.filter(status=Order.Status.PAYMENT_PENDING, created_at__lt=cutoff):
        change_status(order, Order.Status.CANCELLED, note="Payment not completed in time")
        count += 1
    return count
