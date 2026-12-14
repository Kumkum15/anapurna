from django.contrib.admin.views.decorators import staff_member_required
from django.shortcuts import render
from django.views.decorators.csrf import ensure_csrf_cookie

from apps.restaurant.models import RestaurantSettings


@staff_member_required
@ensure_csrf_cookie
def kitchen_board(request):
    """Live order board for the restaurant's tablet/PC. Log in with a staff account."""
    return render(request, "orders/kitchen.html", {"restaurant": RestaurantSettings.load()})
