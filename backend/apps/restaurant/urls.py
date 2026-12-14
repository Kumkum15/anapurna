from django.urls import path

from .views import DeliveryCheckView, RestaurantInfoView

urlpatterns = [
    path("", RestaurantInfoView.as_view(), name="restaurant-info"),
    path("delivery-check/", DeliveryCheckView.as_view(), name="delivery-check"),
]
