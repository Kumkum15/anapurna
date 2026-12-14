from rest_framework import serializers

from .models import RestaurantSettings


class RestaurantSettingsSerializer(serializers.ModelSerializer):
    is_open_now = serializers.BooleanField(read_only=True)

    class Meta:
        model = RestaurantSettings
        exclude = ["id", "updated_at"]


class DeliveryCheckSerializer(serializers.Serializer):
    latitude = serializers.DecimalField(max_digits=9, decimal_places=6)
    longitude = serializers.DecimalField(max_digits=9, decimal_places=6)
