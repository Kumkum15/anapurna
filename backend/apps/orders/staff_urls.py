from django.urls import path

from .views import StaffOrdersView, StaffRidersView

urlpatterns = [
    path("orders/", StaffOrdersView.as_view(), name="staff-orders"),
    path("riders/", StaffRidersView.as_view(), name="staff-riders"),
]
