from datetime import timedelta

from django.db.models import Count, Q
from django.shortcuts import get_object_or_404
from django.utils import timezone
from rest_framework import mixins, permissions, status, viewsets
from rest_framework.decorators import action
from rest_framework.response import Response
from rest_framework.views import APIView

from apps.accounts.models import User

from . import services
from .models import Order
from .serializers import (
    AssignRiderSerializer, OrderListSerializer, OrderSerializer, PlaceOrderSerializer,
    QuoteRequestSerializer, StaffOrderSerializer, StatusUpdateSerializer,
)


class IsRestaurantStaff(permissions.BasePermission):
    def has_permission(self, request, view):
        u = request.user
        return bool(u and u.is_authenticated and (u.is_staff or u.role in ("staff", "admin")))


def _orders_qs():
    return Order.objects.select_related("rider__rider_profile", "customer").prefetch_related("items", "status_logs")


class OrderViewSet(mixins.ListModelMixin, mixins.RetrieveModelMixin, viewsets.GenericViewSet):
    """Customer orders.

    POST /api/orders/quote/       price a cart (no order created)
    POST /api/orders/             place an order (online orders also return Razorpay checkout options)
    GET  /api/orders/             my orders
    GET  /api/orders/{id}/        order detail (tracking)
    POST /api/orders/{id}/cancel/ cancel while unpaid or still 'placed'
    POST /api/orders/{id}/status/ staff: move order to next status
    POST /api/orders/{id}/assign/ staff: assign a rider
    """

    permission_classes = [permissions.IsAuthenticated]
    pagination_class = None

    def get_queryset(self):
        qs = _orders_qs()
        if self.action in ("update_status", "assign"):
            return qs
        return qs.filter(customer=self.request.user)

    def get_serializer_class(self):
        return OrderListSerializer if self.action == "list" else OrderSerializer

    def list(self, request, *args, **kwargs):
        qs = self.get_queryset()[:50]
        return Response(OrderListSerializer(qs, many=True).data)

    @action(detail=False, methods=["post"])
    def quote(self, request):
        s = QuoteRequestSerializer(data=request.data)
        s.is_valid(raise_exception=True)
        q = services.build_quote(request.user, s.validated_data["items"], s.validated_data.get("address_id"))
        return Response(q.as_dict())

    def create(self, request):
        from apps.payments.services import start_payment

        s = PlaceOrderSerializer(data=request.data)
        s.is_valid(raise_exception=True)
        d = s.validated_data
        order = services.place_order(
            request.user, d["items"], d["address_id"], d["payment_method"], d.get("instructions", "")
        )
        data = OrderSerializer(self.get_queryset().get(pk=order.pk)).data
        if order.status == Order.Status.PAYMENT_PENDING:
            try:
                data["razorpay"] = start_payment(order)
            except Exception:
                data["razorpay"] = None  # app shows "Retry payment"; the order stays unpaid
        return Response(data, status=status.HTTP_201_CREATED)

    @action(detail=True, methods=["post"])
    def cancel(self, request, pk=None):
        order = self.get_object()
        if order.status not in (Order.Status.PAYMENT_PENDING, Order.Status.PLACED):
            return Response(
                {"detail": "This order is already being prepared and can't be cancelled. Please call the restaurant."},
                status=status.HTTP_400_BAD_REQUEST,
            )
        services.change_status(order, Order.Status.CANCELLED, by_user=request.user, note="Cancelled by customer")
        return Response(OrderSerializer(self.get_queryset().get(pk=order.pk)).data)

    @action(detail=True, methods=["post"], url_path="status", permission_classes=[IsRestaurantStaff])
    def update_status(self, request, pk=None):
        order = get_object_or_404(Order, pk=pk)
        s = StatusUpdateSerializer(data=request.data)
        s.is_valid(raise_exception=True)
        services.change_status(order, s.validated_data["status"], by_user=request.user, note=s.validated_data["note"])
        return Response(StaffOrderSerializer(self.get_queryset().get(pk=order.pk)).data)

    @action(detail=True, methods=["post"], permission_classes=[IsRestaurantStaff])
    def assign(self, request, pk=None):
        order = get_object_or_404(Order, pk=pk)
        s = AssignRiderSerializer(data=request.data)
        s.is_valid(raise_exception=True)
        rider = get_object_or_404(User, pk=s.validated_data["rider_id"])
        services.assign_rider(order, rider, by_user=request.user)
        return Response(StaffOrderSerializer(self.get_queryset().get(pk=order.pk)).data)


class StaffOrdersView(APIView):
    """Kitchen board: GET /api/staff/orders/?scope=active (default) or ?scope=today."""

    permission_classes = [IsRestaurantStaff]

    def get(self, request):
        qs = _orders_qs().exclude(status=Order.Status.PAYMENT_PENDING)
        if request.query_params.get("scope") == "today":
            start = timezone.localtime().replace(hour=0, minute=0, second=0, microsecond=0)
            qs = qs.filter(created_at__gte=start)
        else:
            closed = (Order.Status.DELIVERED, Order.Status.CANCELLED, Order.Status.REJECTED)
            recent = timezone.now() - timedelta(hours=24)
            qs = qs.exclude(status__in=closed).filter(created_at__gte=recent)
        return Response(StaffOrderSerializer(qs.order_by("created_at")[:200], many=True).data)


class StaffRidersView(APIView):
    """Riders for the assignment dropdown, with duty status and current load."""

    permission_classes = [IsRestaurantStaff]

    def get(self, request):
        active = (Order.Status.ACCEPTED, Order.Status.PREPARING, Order.Status.READY,
                  Order.Status.PICKED_UP, Order.Status.OUT_FOR_DELIVERY)
        riders = (
            User.objects.filter(role=User.Role.RIDER, is_active=True)
            .select_related("rider_profile")
            .annotate(active_orders=Count("deliveries", filter=Q(deliveries__status__in=active)))
            .order_by("name")
        )
        data = []
        for r in riders:
            p = getattr(r, "rider_profile", None)
            data.append({
                "id": r.id,
                "name": r.name or r.phone,
                "phone": r.phone,
                "is_on_duty": bool(p and p.is_on_duty),
                "active_orders": r.active_orders,
                "location_updated_at": p.location_updated_at if p else None,
            })
        return Response(data)
