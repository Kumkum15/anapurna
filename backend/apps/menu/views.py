from rest_framework import permissions, viewsets

from .models import Category, MenuItem
from .serializers import CategorySerializer, MenuItemSerializer


class CategoryViewSet(viewsets.ReadOnlyModelViewSet):
    queryset = Category.objects.filter(is_active=True)
    serializer_class = CategorySerializer
    permission_classes = [permissions.AllowAny]
    pagination_class = None
    lookup_field = "slug"


class MenuItemViewSet(viewsets.ReadOnlyModelViewSet):
    """Public menu. Filter with ?category=<slug>, ?is_bestseller=true, search with ?search=paneer."""

    serializer_class = MenuItemSerializer
    permission_classes = [permissions.AllowAny]
    pagination_class = None
    lookup_field = "slug"
    filterset_fields = {
        "category__slug": ["exact"],
        "is_bestseller": ["exact"],
        "jain_available": ["exact"],
    }
    search_fields = ["name", "description"]
    ordering_fields = ["price", "name"]

    def get_queryset(self):
        qs = (
            MenuItem.objects.filter(category__is_active=True)
            .select_related("category")
            .prefetch_related("variants", "add_ons")
        )
        category = self.request.query_params.get("category")
        if category:
            qs = qs.filter(category__slug=category)
        return qs
