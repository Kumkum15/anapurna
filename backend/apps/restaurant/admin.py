from django.contrib import admin

from .models import RestaurantSettings


@admin.register(RestaurantSettings)
class RestaurantSettingsAdmin(admin.ModelAdmin):
    fieldsets = (
        ("Restaurant", {"fields": ("name", "phone", "address", ("latitude", "longitude"))}),
        ("Status", {"fields": ("is_accepting_orders", ("opens_at", "closes_at"))}),
        ("Delivery", {"fields": (
            "delivery_radius_km", "min_order_amount", "base_delivery_fee",
            "per_km_fee", "free_delivery_above", "packaging_charge",
        )}),
        ("Payments & tax", {"fields": ("cod_enabled", "online_payment_enabled", "gst_percent")}),
        ("Legal", {"fields": ("gstin", "fssai_license")}),
    )

    def has_add_permission(self, request):
        return not RestaurantSettings.objects.exists()

    def has_delete_permission(self, request, obj=None):
        return False
