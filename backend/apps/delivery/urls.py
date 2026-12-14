from django.urls import path

from . import views

urlpatterns = [
    path("me/", views.RiderMeView.as_view(), name="rider-me"),
    path("duty/", views.DutyView.as_view(), name="rider-duty"),
    path("orders/", views.RiderOrdersView.as_view(), name="rider-orders"),
    path("orders/<int:pk>/pickup/", views.PickupView.as_view(), name="rider-pickup"),
    path("orders/<int:pk>/deliver/", views.DeliverView.as_view(), name="rider-deliver"),
    path("location/", views.LocationView.as_view(), name="rider-location"),
]
