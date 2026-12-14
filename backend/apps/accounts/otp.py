"""Phone OTP login.

The SMS provider is pluggable via settings.OTP_SMS_BACKEND:
  "console" (default) - logs the code; in DEBUG it is also returned in the API response.
  "msg91" / "firebase" - to be added when the client's SMS account is ready.
"""
import logging
import secrets
from datetime import timedelta

from django.conf import settings
from django.contrib.auth.hashers import check_password, make_password
from django.utils import timezone

from .models import PhoneOTP

log = logging.getLogger(__name__)

OTP_LENGTH = 6
OTP_TTL = timedelta(minutes=5)
MAX_VERIFY_ATTEMPTS = 5
MAX_REQUESTS_PER_HOUR = 5
RESEND_COOLDOWN = timedelta(seconds=30)


class OTPError(Exception):
    pass


def _send_sms(phone: str, code: str) -> None:
    backend = getattr(settings, "OTP_SMS_BACKEND", "console")
    if backend == "console":
        log.warning("OTP for %s is %s", phone, code)
        print(f"[DEV OTP] {phone}: {code}")
        return
    raise NotImplementedError(f"OTP SMS backend '{backend}' is not configured yet")


def request_otp(phone: str) -> str:
    """Create and send an OTP. Returns the code (only exposed to the client in DEBUG)."""
    now = timezone.now()
    recent = PhoneOTP.objects.filter(phone=phone, created_at__gte=now - timedelta(hours=1))
    if recent.count() >= MAX_REQUESTS_PER_HOUR:
        raise OTPError("Too many OTP requests. Please try again after some time.")
    last = recent.first()
    if last and now - last.created_at < RESEND_COOLDOWN:
        wait = int((RESEND_COOLDOWN - (now - last.created_at)).total_seconds()) + 1
        raise OTPError(f"Please wait {wait} seconds before requesting a new OTP.")

    # Test numbers (e.g. for Play Store reviewers) get a fixed code and no SMS.
    fixed = getattr(settings, "OTP_TEST_NUMBERS", {}).get(phone)
    code = fixed or "".join(secrets.choice("0123456789") for _ in range(OTP_LENGTH))

    PhoneOTP.objects.filter(phone=phone, is_used=False).update(is_used=True)  # invalidate older codes
    PhoneOTP.objects.create(phone=phone, code_hash=make_password(code), expires_at=now + OTP_TTL)
    if not fixed:
        _send_sms(phone, code)
    return code


def verify_otp(phone: str, code: str) -> None:
    otp = PhoneOTP.objects.filter(phone=phone, is_used=False).first()
    if not otp or otp.expires_at < timezone.now():
        raise OTPError("OTP expired. Please request a new one.")
    if otp.attempts >= MAX_VERIFY_ATTEMPTS:
        raise OTPError("Too many wrong attempts. Please request a new OTP.")
    if not check_password(code, otp.code_hash):
        otp.attempts += 1
        otp.save(update_fields=["attempts"])
        raise OTPError("Incorrect OTP.")
    otp.is_used = True
    otp.save(update_fields=["is_used"])
