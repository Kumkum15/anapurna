import json
import logging

from django.shortcuts import get_object_or_404
from rest_framework import permissions, serializers, status
from rest_framework.response import Response
from rest_framework.views import APIView

from apps.orders.models import Order

from . import razorpay_client as rzp
from . import services

log = logging.getLogger(__name__)


class StartPaymentView(APIView):
    """POST {order_id} -> Razorpay Checkout options (also used to retry a failed payment)."""

    permission_classes = [permissions.IsAuthenticated]

    def post(self, request):
        order = get_object_or_404(Order, pk=request.data.get("order_id"), customer=request.user)
        return Response(services.start_payment(order))


class VerifySerializer(serializers.Serializer):
    razorpay_order_id = serializers.CharField(max_length=64)
    razorpay_payment_id = serializers.CharField(max_length=64)
    razorpay_signature = serializers.CharField(max_length=256)


class VerifyPaymentView(APIView):
    """Called by the app after Razorpay Checkout succeeds."""

    permission_classes = [permissions.IsAuthenticated]

    def post(self, request):
        s = VerifySerializer(data=request.data)
        s.is_valid(raise_exception=True)
        d = s.validated_data
        get_object_or_404(Order, payments__razorpay_order_id=d["razorpay_order_id"], customer=request.user)
        if not rzp.verify_payment_signature(d["razorpay_order_id"], d["razorpay_payment_id"], d["razorpay_signature"]):
            log.warning("Bad payment signature for %s", d["razorpay_order_id"])
            return Response({"detail": "Payment could not be verified."}, status=status.HTTP_400_BAD_REQUEST)
        order = services.mark_paid(d["razorpay_order_id"], d["razorpay_payment_id"], d["razorpay_signature"])
        return Response({"order_id": order.id, "status": order.status, "payment_status": order.payment_status})


class RazorpayWebhookView(APIView):
    """Razorpay -> server notifications. Configure in Razorpay Dashboard → Webhooks with
    events payment.captured, payment.failed, order.paid and the RAZORPAY_WEBHOOK_SECRET."""

    permission_classes = [permissions.AllowAny]
    authentication_classes = []

    def post(self, request):
        body = request.body
        if not rzp.verify_webhook_signature(body, request.headers.get("X-Razorpay-Signature", "")):
            return Response({"detail": "invalid signature"}, status=status.HTTP_400_BAD_REQUEST)
        event = json.loads(body)
        kind = event.get("event", "")
        entity = (event.get("payload", {}).get("payment") or {}).get("entity") or {}
        rz_order_id = entity.get("order_id")
        try:
            if kind in ("payment.captured", "order.paid") and rz_order_id:
                services.mark_paid(rz_order_id, entity.get("id", ""), method=entity.get("method", ""), raw=event)
            elif kind == "payment.failed" and rz_order_id:
                services.mark_failed(rz_order_id, entity.get("error_description") or "", raw=event)
        except Exception:  # never make Razorpay retry forever on our bugs; log and ack
            log.exception("Webhook %s handling failed", kind)
        return Response({"ok": True})
