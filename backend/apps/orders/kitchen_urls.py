from django.urls import path

from .kitchen import kitchen_board

urlpatterns = [
    path("", kitchen_board, name="kitchen-board"),
]
