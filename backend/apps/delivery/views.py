"""Rider app API (users with role='rider').

GET  /api/rider/me/                     profile + duty status
POST /api/rider/duty/                   {on_duty: true|false}
GET  /api/rider/orders/                 assigned orders (active first) + delivered today
POST /api/rider/orders/{id}/pickup/     ready -> picked up -> out for delivery
POST /api/rider/orders/{id}/deliver/    out for delivery -> delivered ({cash_collected: true} for COD)
POST /api/rider/location/               {latitude, longitude} every ~10 s while on duty
"""
from django.db import transaction
from django.shortcuts import get_object_or_404
from django.utils import timezone
from rest_framework import permissions, serializers, status
from rest_framework.response import Response
from rest_framework.views import APIView

from apps.accounts.models import User
from apps.orders import services as order_services
from apps.orders.models import Order
from apps.orders.serializers import StaffOrderSerializer

from .models import RiderProfile

ACTIVE = (Order.Status.ACCEPTED, Order.Status.PREPARING, Order.Status.READY,
          Order.Status.PICKED_UP, Order.Status.OUT_FOR_DELIVERY)


class IsRider(permissions.BasePermission):
    message = "This app is for Anapurna delivery riders only."

    def has_permission(self, request, view):
        u = request.user
        return bool(u and u.is_authenticated and u.role == User.Role.RIDER and u.is_active)


def _profile(user) -> RiderProfile:
    profile, _ = RiderProfile.objects.get_or_create(user=user)
    return profile


def _profile_data(user, profile):
    return {
        "id": user.id, "name": user.name, "phone": user.phone,
        "vehicle_number": profile.vehicle_number, "is_on_duty": profile.is_on_duty,
    }


def _my_orders(user):
    return Order.objects.filter(rider=user).select_related("customer", "rider__rider_profile").prefetch_related("items", "status_logs")


class RiderMeView(APIView):
    permission_classes = [IsRider]

    def get(self, request):
        return Response(_profile_data(request.user, _profile(request.user)))


class DutyView(APIView):
    permission_classes = [IsRider]

    def post(self, request):
        on = serializers.BooleanField().to_internal_value(request.data.get("on_duty"))
        profile = _profile(request.user)
        if not on and _my_orders(request.user).filter(status__in=(Order.Status.PICKED_UP, Order.Status.OUT_FOR_DELIVERY)).exists():
            return Response({"detail": "Finish your current delivery before going off duty."}, status=status.HTTP_400_BAD_REQUEST)
        profile.is_on_duty = on
        profile.save(update_fields=["is_on_duty"])
        return Response(_profile_data(request.user, profile))


class RiderOrdersView(APIView):
    permission_classes = [IsRider]

    def get(self, request):
        start = timezone.localtime().replace(hour=0, minute=0, second=0, microsecond=0)
        active = list(_my_orders(request.user).filter(status__in=ACTIVE).order_by("created_at"))
        done = list(_my_orders(request.user).filter(status=Order.Status.DELIVERED, delivered_at__gte=start).order_by("-delivered_at"))
        cash = sum((o.total for o in done if o.payment_method == Order.PaymentMethod.COD), 0)
        return Response({
            "active": StaffOrderSerializer(active, many=True).data,
            "delivered_today": StaffOrderSerializer(done, many=True).data,
            "cash_collected_today": str(cash),
        })


class PickupView(APIView):
    permission_classes = [IsRider]

    def post(self, request, pk):
        order = get_object_or_404(Order, pk=pk, rider=request.user)
        if order.status != Order.Status.READY:
            return Response({"detail": "This order isn't ready for pickup yet."}, status=status.HTTP_400_BAD_REQUEST)
        order_services.change_status(order, Order.Status.PICKED_UP, by_user=request.user)
        order_services.change_status(order, Order.Status.OUT_FOR_DELIVERY, by_user=request.user)
        return Response(StaffOrderSerializer(_my_orders(request.user).get(pk=pk)).data)


class DeliverView(APIView):
    permission_classes = [IsRider]

    def post(self, request, pk):
        order = get_object_or_404(Order, pk=pk, rider=request.user)
        if order.status != Order.Status.OUT_FOR_DELIVERY:
            return Response({"detail": "Pick up the order before marking it delivered."}, status=status.HTTP_400_BAD_REQUEST)
        if order.payment_method == Order.PaymentMethod.COD and not request.data.get("cash_collected"):
            return Response({"detail": f"Collect ₹{order.total} from the customer first."}, status=status.HTTP_400_BAD_REQUEST)
        order_services.change_status(order, Order.Status.DELIVERED, by_user=request.user,
                                     note="Cash collected" if order.payment_method == Order.PaymentMethod.COD else "")
        return Response(StaffOrderSerializer(_my_orders(request.user).get(pk=pk)).data)


class LocationSerializer(serializers.Serializer):
    latitude = serializers.DecimalField(max_digits=9, decimal_places=6, min_value=-90, max_value=90)
    longitude = serializers.DecimalField(max_digits=9, decimal_places=6, min_value=-180, max_value=180)


class LocationView(APIView):
    permission_classes = [IsRider]

    def post(self, request):
        s = LocationSerializer(data={
            "latitude": round(float(request.data.get("latitude", 0)), 6),
            "longitude": round(float(request.data.get("longitude", 0)), 6),
        })
        s.is_valid(raise_exception=True)
        lat, lng = s.validated_data["latitude"], s.validated_data["longitude"]
        with transaction.atomic():
            RiderProfile.objects.update_or_create(
                user=request.user,
                defaults={"current_latitude": lat, "current_longitude": lng, "location_updated_at": timezone.now()},
            )
        order_services.broadcast_rider_location(request.user.id, lat, lng)
        return Response({"ok": True})
