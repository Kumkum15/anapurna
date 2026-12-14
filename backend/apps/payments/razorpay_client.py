"""Minimal Razorpay REST client (orders, refunds, signature checks).

Docs: https://razorpay.com/docs/api/  — amounts are in paise (₹1 = 100 paise).
"""
import hashlib
import hmac
from decimal import Decimal

import requests
from django.conf import settings

API = "https://api.razorpay.com/v1"
TIMEOUT = 15


class RazorpayError(Exception):
    pass


def is_configured() -> bool:
    return bool(settings.RAZORPAY_KEY_ID and settings.RAZORPAY_KEY_SECRET)


def to_paise(amount: Decimal) -> int:
    return int((Decimal(amount) * 100).quantize(Decimal("1")))


def _request(method: str, path: str, **kwargs) -> dict:
    if not is_configured():
        raise RazorpayError("Online payments are not configured. Add Razorpay keys to backend/.env.")
    try:
        res = requests.request(
            method, f"{API}{path}", auth=(settings.RAZORPAY_KEY_ID, settings.RAZORPAY_KEY_SECRET),
            timeout=TIMEOUT, **kwargs,
        )
    except requests.RequestException as e:
        raise RazorpayError(f"Could not reach Razorpay: {e}") from e
    if res.status_code >= 400:
        try:
            msg = res.json()["error"]["description"]
        except (ValueError, KeyError, TypeError):
            msg = res.text[:200]
        raise RazorpayError(f"Razorpay error ({res.status_code}): {msg}")
    return res.json()


def create_order(amount: Decimal, receipt: str, notes: dict | None = None) -> dict:
    return _request("POST", "/orders", json={
        "amount": to_paise(amount), "currency": "INR", "receipt": receipt, "notes": notes or {},
    })


def refund(payment_id: str, amount: Decimal | None = None) -> dict:
    body = {"speed": "normal"}
    if amount is not None:
        body["amount"] = to_paise(amount)
    return _request("POST", f"/payments/{payment_id}/refund", json=body)


def _hmac(secret: str, message: bytes) -> str:
    return hmac.new(secret.encode(), message, hashlib.sha256).hexdigest()


def verify_payment_signature(razorpay_order_id: str, razorpay_payment_id: str, signature: str) -> bool:
    """Checkout success callback: signature = HMAC_SHA256(order_id + '|' + payment_id, key_secret)."""
    if not settings.RAZORPAY_KEY_SECRET or not signature:
        return False
    expected = _hmac(settings.RAZORPAY_KEY_SECRET, f"{razorpay_order_id}|{razorpay_payment_id}".encode())
    return hmac.compare_digest(expected, signature)


def verify_webhook_signature(body: bytes, signature: str) -> bool:
    """Webhooks: X-Razorpay-Signature = HMAC_SHA256(raw body, webhook secret)."""
    if not settings.RAZORPAY_WEBHOOK_SECRET or not signature:
        return False
    return hmac.compare_digest(_hmac(settings.RAZORPAY_WEBHOOK_SECRET, body), signature)
