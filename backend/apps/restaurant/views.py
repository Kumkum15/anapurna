from rest_framework import permissions
from rest_framework.response import Response
from rest_framework.views import APIView

from .models import RestaurantSettings
from .serializers import DeliveryCheckSerializer, RestaurantSettingsSerializer


class RestaurantInfoView(APIView):
    permission_classes = [permissions.AllowAny]

    def get(self, request):
        return Response(RestaurantSettingsSerializer(RestaurantSettings.load()).data)


class DeliveryCheckView(APIView):
    """POST {latitude, longitude} -> whether we deliver there and the distance."""

    permission_classes = [permissions.AllowAny]

    def post(self, request):
        s = DeliveryCheckSerializer(data=request.data)
        s.is_valid(raise_exception=True)
        rs = RestaurantSettings.load()
        distance = rs.distance_km(s.validated_data["latitude"], s.validated_data["longitude"])
        return Response(
            {
                "deliverable": distance <= float(rs.delivery_radius_km),
                "distance_km": round(distance, 2),
                "radius_km": float(rs.delivery_radius_km),
            }
        )
