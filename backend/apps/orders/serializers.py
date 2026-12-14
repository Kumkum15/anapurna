from rest_framework import serializers

from .models import Order, OrderItem, OrderStatusLog


class CartLineSerializer(serializers.Serializer):
    menu_item = serializers.IntegerField()
    variant = serializers.IntegerField(required=False, allow_null=True)
    add_ons = serializers.ListField(child=serializers.IntegerField(), required=False, default=list)
    quantity = serializers.IntegerField(min_value=1, max_value=20, default=1)
    is_jain = serializers.BooleanField(required=False, default=False)


class QuoteRequestSerializer(serializers.Serializer):
    items = CartLineSerializer(many=True, allow_empty=False)
    address_id = serializers.IntegerField(required=False, allow_null=True)


class PlaceOrderSerializer(QuoteRequestSerializer):
    address_id = serializers.IntegerField()
    payment_method = serializers.ChoiceField(choices=Order.PaymentMethod.choices)
    instructions = serializers.CharField(required=False, allow_blank=True, max_length=255, default="")


class StatusUpdateSerializer(serializers.Serializer):
    status = serializers.ChoiceField(choices=Order.Status.choices)
    note = serializers.CharField(required=False, allow_blank=True, max_length=255, default="")


class OrderItemSerializer(serializers.ModelSerializer):
    class Meta:
        model = OrderItem
        fields = ["id", "menu_item", "name", "variant_name", "unit_price", "add_ons", "quantity", "is_jain", "line_total"]


class StatusLogSerializer(serializers.ModelSerializer):
    class Meta:
        model = OrderStatusLog
        fields = ["to_status", "created_at"]


class OrderSerializer(serializers.ModelSerializer):
    items = OrderItemSerializer(many=True, read_only=True)
    status_display = serializers.CharField(source="get_status_display", read_only=True)
    payment_method_display = serializers.CharField(source="get_payment_method_display", read_only=True)
    timeline = StatusLogSerializer(source="status_logs", many=True, read_only=True)
    rider = serializers.SerializerMethodField()
    can_cancel = serializers.SerializerMethodField()
    is_active = serializers.SerializerMethodField()

    class Meta:
        model = Order
        fields = [
            "id", "order_number", "status", "status_display", "is_active", "can_cancel",
            "items", "subtotal", "packaging_charge", "delivery_fee", "tax", "discount", "total",
            "payment_method", "payment_method_display", "payment_status",
            "delivery_address", "delivery_latitude", "delivery_longitude", "distance_km",
            "instructions", "rider", "timeline", "created_at", "delivered_at",
        ]

    def get_rider(self, obj):
        """Rider details (and last known position) only while the order is on its way."""
        if obj.rider_id and obj.status in (Order.Status.PICKED_UP, Order.Status.OUT_FOR_DELIVERY):
            data = {"name": obj.rider.name, "phone": obj.rider.phone, "latitude": None, "longitude": None}
            profile = getattr(obj.rider, "rider_profile", None)
            if profile and profile.current_latitude is not None:
                data["latitude"] = float(profile.current_latitude)
                data["longitude"] = float(profile.current_longitude)
            return data
        return None

    def get_can_cancel(self, obj):
        return obj.status in (Order.Status.PAYMENT_PENDING, Order.Status.PLACED)

    def get_is_active(self, obj):
        return obj.status not in (Order.Status.DELIVERED, Order.Status.CANCELLED, Order.Status.REJECTED)


class OrderListSerializer(OrderSerializer):
    class Meta(OrderSerializer.Meta):
        fields = ["id", "order_number", "status", "status_display", "is_active", "total", "items", "created_at"]


class AssignRiderSerializer(serializers.Serializer):
    rider_id = serializers.IntegerField()


class StaffOrderSerializer(OrderSerializer):
    """Kitchen board / rider app view: includes the customer's contact details."""

    customer_name = serializers.CharField(source="customer.name", read_only=True)
    customer_phone = serializers.CharField(source="customer.phone", read_only=True)
    rider_id = serializers.IntegerField(read_only=True)
    rider_name = serializers.SerializerMethodField()

    class Meta(OrderSerializer.Meta):
        fields = OrderSerializer.Meta.fields + ["customer_name", "customer_phone", "rider_id", "rider_name", "updated_at"]

    def get_rider_name(self, obj):
        return (obj.rider.name or obj.rider.phone) if obj.rider_id else None
