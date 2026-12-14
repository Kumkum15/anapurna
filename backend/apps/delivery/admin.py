from django.contrib import admin

from .models import RiderProfile


@admin.register(RiderProfile)
class RiderProfileAdmin(admin.ModelAdmin):
    list_display = ["user", "vehicle_number", "is_on_duty", "location_updated_at"]
    list_filter = ["is_on_duty"]
    list_editable = ["is_on_duty"]
    search_fields = ["user__name", "user__phone", "vehicle_number"]
