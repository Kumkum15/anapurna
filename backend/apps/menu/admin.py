from django.contrib import admin
from django.utils.html import format_html

from .models import AddOn, Category, MenuItem, Variant


class VariantInline(admin.TabularInline):
    model = Variant
    extra = 0


@admin.register(Category)
class CategoryAdmin(admin.ModelAdmin):
    list_display = ["name", "sort_order", "is_active", "item_count"]
    list_editable = ["sort_order", "is_active"]
    prepopulated_fields = {"slug": ("name",)}

    @admin.display(description="Items")
    def item_count(self, obj):
        return obj.items.count()


@admin.register(MenuItem)
class MenuItemAdmin(admin.ModelAdmin):
    list_display = ["thumb", "name", "category", "price", "is_available", "is_bestseller", "jain_available"]
    list_display_links = ["thumb", "name"]
    list_editable = ["price", "is_available", "is_bestseller"]
    list_filter = ["category", "is_available", "is_bestseller", "jain_available", "spice_level"]
    search_fields = ["name", "description"]
    prepopulated_fields = {"slug": ("name",)}
    filter_horizontal = ["add_ons"]
    inlines = [VariantInline]
    actions = ["mark_available", "mark_unavailable"]

    @admin.display(description="")
    def thumb(self, obj):
        if obj.image:
            return format_html('<img src="{}" style="height:40px;border-radius:6px">', obj.image.url)
        return "—"

    @admin.action(description="Mark selected as available")
    def mark_available(self, request, queryset):
        queryset.update(is_available=True)

    @admin.action(description="Mark selected as out of stock")
    def mark_unavailable(self, request, queryset):
        queryset.update(is_available=False)


@admin.register(AddOn)
class AddOnAdmin(admin.ModelAdmin):
    list_display = ["name", "price", "is_available"]
    list_editable = ["price", "is_available"]
