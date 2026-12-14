from django.urls import path

from apps.orders.consumers import KitchenConsumer, OrderTrackingConsumer, RiderConsumer

websocket_urlpatterns = [
    path("ws/orders/<int:order_id>/", OrderTrackingConsumer.as_asgi()),
    path("ws/kitchen/", KitchenConsumer.as_asgi()),
    path("ws/rider/", RiderConsumer.as_asgi()),
]
