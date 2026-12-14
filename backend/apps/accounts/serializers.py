from rest_framework import serializers

from apps.restaurant.models import num

from .models import Address, User, phone_validator


class UserSerializer(serializers.ModelSerializer):
    class Meta:
        model = User
        fields = ["id", "phone", "name", "email", "role"]
        read_only_fields = ["id", "phone", "role"]


class OTPRequestSerializer(serializers.Serializer):
    phone = serializers.CharField(max_length=10, validators=[phone_validator])


class OTPVerifySerializer(serializers.Serializer):
    phone = serializers.CharField(max_length=10, validators=[phone_validator])
    code = serializers.RegexField(r"^\d{6}$", error_messages={"invalid": "Enter the 6-digit OTP."})


class AddressSerializer(serializers.ModelSerializer):
    distance_km = serializers.SerializerMethodField()
    is_deliverable = serializers.SerializerMethodField()

    class Meta:
        model = Address
        fields = [
            "id", "label", "line1", "line2", "landmark", "city", "pincode",
            "latitude", "longitude", "is_default", "distance_km", "is_deliverable",
        ]

    def _settings(self):
        from apps.restaurant.models import RestaurantSettings

        if "_rs" not in self.context:
            self.context["_rs"] = RestaurantSettings.load()
        return self.context["_rs"]

    def get_distance_km(self, obj):
        return round(self._settings().distance_km(obj.latitude, obj.longitude), 2)

    def get_is_deliverable(self, obj):
        rs = self._settings()
        return rs.distance_km(obj.latitude, obj.longitude) <= float(rs.delivery_radius_km)

    def validate_pincode(self, value):
        if not (value.isdigit() and len(value) == 6):
            raise serializers.ValidationError("Enter a valid 6-digit pincode.")
        return value

    def validate(self, attrs):
        lat = attrs.get("latitude", getattr(self.instance, "latitude", None))
        lng = attrs.get("longitude", getattr(self.instance, "longitude", None))
        rs = self._settings()
        if lat is not None and lng is not None and rs.distance_km(lat, lng) > float(rs.delivery_radius_km):
            raise serializers.ValidationError(
                f"Sorry, we only deliver within {num(rs.delivery_radius_km)} km of the restaurant."
            )
        return attrs
