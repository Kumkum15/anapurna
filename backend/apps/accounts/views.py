from django.conf import settings
from django.db import transaction
from rest_framework import generics, permissions, status, viewsets
from rest_framework.response import Response
from rest_framework.throttling import AnonRateThrottle
from rest_framework.views import APIView
from rest_framework_simplejwt.tokens import RefreshToken

from .models import Address, User
from .otp import OTPError, request_otp, verify_otp
from .serializers import AddressSerializer, OTPRequestSerializer, OTPVerifySerializer, UserSerializer


class OTPThrottle(AnonRateThrottle):
    rate = "10/min"


class OTPRequestView(APIView):
    """POST {phone} -> sends a 6-digit OTP."""

    permission_classes = [permissions.AllowAny]
    authentication_classes = []
    throttle_classes = [OTPThrottle]

    def post(self, request):
        s = OTPRequestSerializer(data=request.data)
        s.is_valid(raise_exception=True)
        try:
            code = request_otp(s.validated_data["phone"])
        except OTPError as e:
            return Response({"detail": str(e)}, status=status.HTTP_429_TOO_MANY_REQUESTS)
        data = {"detail": "OTP sent."}
        if settings.DEBUG:
            data["debug_otp"] = code  # dev convenience only, never in production
        return Response(data)


class OTPVerifyView(APIView):
    """POST {phone, code} -> JWT tokens. Creates the customer account on first login."""

    permission_classes = [permissions.AllowAny]
    authentication_classes = []
    throttle_classes = [OTPThrottle]

    def post(self, request):
        s = OTPVerifySerializer(data=request.data)
        s.is_valid(raise_exception=True)
        phone = s.validated_data["phone"]
        try:
            verify_otp(phone, s.validated_data["code"])
        except OTPError as e:
            return Response({"detail": str(e)}, status=status.HTTP_400_BAD_REQUEST)

        user, created = User.objects.get_or_create(phone=phone, defaults={"role": User.Role.CUSTOMER})
        if not user.is_active:
            return Response({"detail": "This account is disabled."}, status=status.HTTP_403_FORBIDDEN)
        refresh = RefreshToken.for_user(user)
        return Response(
            {
                "access": str(refresh.access_token),
                "refresh": str(refresh),
                "user": UserSerializer(user).data,
                "is_new": created or not user.name,
            }
        )


class MeView(generics.RetrieveUpdateAPIView):
    serializer_class = UserSerializer
    permission_classes = [permissions.IsAuthenticated]

    def get_object(self):
        return self.request.user


class AddressViewSet(viewsets.ModelViewSet):
    serializer_class = AddressSerializer
    permission_classes = [permissions.IsAuthenticated]
    pagination_class = None

    def get_queryset(self):
        return Address.objects.filter(user=self.request.user).order_by("-is_default", "-created_at")

    @transaction.atomic
    def perform_create(self, serializer):
        first = not self.get_queryset().exists()
        is_default = serializer.validated_data.get("is_default", False) or first
        self._ensure_single_default(serializer.save(user=self.request.user, is_default=is_default))

    @transaction.atomic
    def perform_update(self, serializer):
        self._ensure_single_default(serializer.save())

    def _ensure_single_default(self, address):
        if address.is_default:
            self.get_queryset().exclude(pk=address.pk).update(is_default=False)
