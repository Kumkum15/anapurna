from django.contrib import admin, messages
from rest_framework.exceptions import ValidationError

from . import services
from .models import Order, OrderItem, OrderStatusLog


class OrderItemInline(admin.TabularInline):
    model = OrderItem
    extra = 0
    readonly_fields = ["name", "variant_name", "unit_price", "add_ons", "quantity", "is_jain", "line_total"]
    exclude = ["menu_item"]
    can_delete = False

    def has_add_permission(self, request, obj=None):
        return False


class StatusLogInline(admin.TabularInline):
    model = OrderStatusLog
    extra = 0
    readonly_fields = ["from_status", "to_status", "by", "note", "created_at"]
    can_delete = False

    def has_add_permission(self, request, obj=None):
        return False


def _status_action(new_status, label):
    """Admin bulk action that moves orders through the state machine and pushes live updates."""

    def action(modeladmin, request, queryset):
        done, failed = 0, []
        for order in queryset:
            try:
                services.change_status(order, new_status, by_user=request.user, note="via admin")
                done += 1
            except ValidationError:
                failed.append(f"{order.order_number} ({order.get_status_display()})")
        if done:
            modeladmin.message_user(request, f"{done} order(s) marked '{label}'.", messages.SUCCESS)
        if failed:
            modeladmin.message_user(
                request, f"Not allowed from current status: {', '.join(failed)}", messages.WARNING
            )

    action.__name__ = f"mark_{new_status}"
    action.short_description = f"→ {label}"
    return action


@admin.register(Order)
class OrderAdmin(admin.ModelAdmin):
    list_display = ["order_number", "customer", "status", "total", "payment_method", "payment_status", "rider", "created_at"]
    list_filter = ["status", "payment_method", "payment_status", "created_at"]
    search_fields = ["order_number", "customer__phone", "customer__name"]
    # Status changes go through the actions below so the state machine and live updates are respected.
    readonly_fields = [
        "order_number", "customer", "status", "payment_status", "subtotal", "delivery_fee",
        "packaging_charge", "tax", "discount", "total", "distance_km", "created_at", "delivered_at",
    ]
    inlines = [OrderItemInline, StatusLogInline]
    date_hierarchy = "created_at"
    actions = [
        _status_action(Order.Status.ACCEPTED, "Accept"),
        _status_action(Order.Status.PREPARING, "Preparing"),
        _status_action(Order.Status.READY, "Ready for pickup"),
        _status_action(Order.Status.PICKED_UP, "Picked up"),
        _status_action(Order.Status.OUT_FOR_DELIVERY, "Out for delivery"),
        _status_action(Order.Status.DELIVERED, "Delivered"),
        _status_action(Order.Status.REJECTED, "Reject"),
        _status_action(Order.Status.CANCELLED, "Cancel"),
    ]
