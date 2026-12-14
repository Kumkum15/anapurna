"""Push notifications.

settings.PUSH_BACKEND:
  "console" (default) - logs the notification; nothing is sent.
  "fcm"               - Firebase Cloud Messaging via firebase-admin. Needs
                        FIREBASE_CREDENTIALS_FILE (service-account JSON) and `pip install firebase-admin`.
"""
import logging

from django.conf import settings

from .models import DeviceToken

log = logging.getLogger(__name__)

# What the customer sees for each order status.
CUSTOMER_MESSAGES = {
    "placed": ("Order received 🧾", "We've got your order {num}. The restaurant will confirm it shortly."),
    "accepted": ("Order confirmed ✅", "Anapurna has accepted your order {num}."),
    "preparing": ("Cooking now 👨‍🍳", "Your food is being freshly prepared."),
    "ready": ("Packed and ready 🛍️", "Your order is packed and waiting for the rider."),
    "out_for_delivery": ("On the way 🛵", "{rider} is on the way with your order."),
    "delivered": ("Delivered 🎉", "Enjoy your meal! Thank you for ordering from Anapurna."),
    "rejected": ("Order not accepted", "Sorry, the restaurant couldn't accept order {num}.{refund}"),
    "cancelled": ("Order cancelled", "Your order {num} has been cancelled.{refund}"),
}

_fcm_app = None


def _fcm_send(tokens: list[str], title: str, body: str, data: dict) -> list[str]:
    """Send via FCM; returns tokens that are no longer valid (to delete)."""
    global _fcm_app
    import firebase_admin
    from firebase_admin import credentials, messaging

    if _fcm_app is None:
        _fcm_app = firebase_admin.initialize_app(credentials.Certificate(settings.FIREBASE_CREDENTIALS_FILE))
    msg = messaging.MulticastMessage(
        tokens=tokens,
        notification=messaging.Notification(title=title, body=body),
        data={k: str(v) for k, v in data.items()},
        android=messaging.AndroidConfig(priority="high", notification=messaging.AndroidNotification(channel_id="orders")),
    )
    resp = messaging.send_each_for_multicast(msg)
    dead = []
    for token, r in zip(tokens, resp.responses):
        if not r.success and r.exception and r.exception.code in ("NOT_FOUND", "INVALID_ARGUMENT", "UNREGISTERED"):
            dead.append(token)
    return dead


def send_to_user(user_id: int, title: str, body: str, data: dict | None = None) -> int:
    """Send to all of a user's devices. Returns the number of devices targeted."""
    data = data or {}
    tokens = list(DeviceToken.objects.filter(user_id=user_id).values_list("token", flat=True))
    backend = getattr(settings, "PUSH_BACKEND", "console")
    if backend == "console" or not tokens:
        log.info("[PUSH:%s] user=%s devices=%d | %s — %s | %s", backend, user_id, len(tokens), title, body, data)
        return len(tokens)
    if backend == "fcm":
        try:
            dead = _fcm_send(tokens, title, body, data)
            if dead:
                DeviceToken.objects.filter(token__in=dead).delete()
        except Exception:
            log.exception("FCM send failed for user %s", user_id)
        return len(tokens)
    raise ValueError(f"Unknown PUSH_BACKEND {backend!r}")


def notify_order_status(order) -> None:
    """Queue the customer notification for the order's current status."""
    from .tasks import send_push

    msg = CUSTOMER_MESSAGES.get(order.status)
    if not msg:
        return
    refund = " Your payment will be refunded in 5–7 working days." if order.payment_status == "refunded" else ""
    rider = (order.rider.name.split()[0] if order.rider and order.rider.name else "Our rider")
    title, body = msg
    send_push.delay(
        order.customer_id, title, body.format(num=order.order_number, rider=rider, refund=refund),
        {"type": "order_status", "order_id": order.id, "status": order.status},
    )


def notify_rider_assigned(order) -> None:
    from .tasks import send_push

    send_push.delay(
        order.rider_id, "New delivery assigned 🛵",
        f"Order {order.order_number} • {order.delivery_address[:60]}",
        {"type": "assigned", "order_id": order.id},
    )
