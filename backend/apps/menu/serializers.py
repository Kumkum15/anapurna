from rest_framework import serializers

from .models import AddOn, Category, MenuItem, Variant


class VariantSerializer(serializers.ModelSerializer):
    class Meta:
        model = Variant
        fields = ["id", "name", "price", "is_default"]


class AddOnSerializer(serializers.ModelSerializer):
    class Meta:
        model = AddOn
        fields = ["id", "name", "price"]


class MenuItemSerializer(serializers.ModelSerializer):
    category = serializers.SlugRelatedField(slug_field="slug", read_only=True)
    variants = VariantSerializer(many=True, read_only=True)
    add_ons = serializers.SerializerMethodField()

    class Meta:
        model = MenuItem
        fields = [
            "id", "name", "slug", "category", "description", "price", "image",
            "spice_level", "jain_available", "is_bestseller", "is_available",
            "prep_time_minutes", "variants", "add_ons",
        ]

    def get_add_ons(self, obj):
        return AddOnSerializer([a for a in obj.add_ons.all() if a.is_available], many=True).data


class CategorySerializer(serializers.ModelSerializer):
    class Meta:
        model = Category
        fields = ["id", "name", "slug", "image", "sort_order"]
