import math
from decimal import Decimal

from django.core.exceptions import ValidationError
from django.db import models
from django.utils import timezone


def haversine_km(lat1, lon1, lat2, lon2) -> float:
    """Straight-line distance in km between two lat/lng points."""
    r = 6371.0
    p1, p2 = math.radians(float(lat1)), math.radians(float(lat2))
    dphi = p2 - p1
    dlmb = math.radians(float(lon2) - float(lon1))
    a = math.sin(dphi / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dlmb / 2) ** 2
    return 2 * r * math.asin(math.sqrt(a))


class RestaurantSettings(models.Model):
    """Single row holding restaurant-wide configuration. Edit it in Django admin."""

    name = models.CharField(max_length=100, default="Anapurna Pure Veg")
    phone = models.CharField(max_length=15, blank=True)
    address = models.TextField(
        default=(
            "Shop No.3 & 4, Swapna Sakar Society, opp. Paud Road, Left Bhusari Colony, "
            "Right Bhusari Colony, Kothrud, Pune, Maharashtra 411038"
        )
    )
    # Approximate pin for Bhusari Colony, Kothrud. Confirm the exact pin with the owner.
    latitude = models.DecimalField(max_digits=9, decimal_places=6, default=Decimal("18.507800"))
    longitude = models.DecimalField(max_digits=9, decimal_places=6, default=Decimal("73.789800"))

    delivery_radius_km = models.DecimalField(max_digits=5, decimal_places=2, default=Decimal("20.00"))
    min_order_amount = models.DecimalField(max_digits=8, decimal_places=2, default=Decimal("149.00"))
    base_delivery_fee = models.DecimalField(
        max_digits=8, decimal_places=2, default=Decimal("20.00"),
        help_text="Charged for the first 3 km.",
    )
    per_km_fee = models.DecimalField(
        max_digits=8, decimal_places=2, default=Decimal("5.00"),
        help_text="Charged per km beyond the first 3 km.",
    )
    free_delivery_above = models.DecimalField(
        max_digits=8, decimal_places=2, default=Decimal("499.00"),
        help_text="Order subtotal above which delivery is free. Set 0 to disable.",
    )
    packaging_charge = models.DecimalField(max_digits=8, decimal_places=2, default=Decimal("10.00"))
    gst_percent = models.DecimalField(max_digits=4, decimal_places=2, default=Decimal("5.00"))

    opens_at = models.TimeField(default="10:00")
    closes_at = models.TimeField(default="23:00")
    is_accepting_orders = models.BooleanField(
        default=True, help_text="Switch off to pause orders (e.g. kitchen busy, holiday)."
    )
    cod_enabled = models.BooleanField("Cash on delivery enabled", default=True)
    online_payment_enabled = models.BooleanField("Razorpay enabled", default=True)

    gstin = models.CharField("GSTIN", max_length=15, blank=True)
    fssai_license = models.CharField("FSSAI licence no.", max_length=14, blank=True)

    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = "Restaurant settings"
        verbose_name_plural = "Restaurant settings"

    def __str__(self):
        return self.name

    def clean(self):
        if not self.pk and RestaurantSettings.objects.exists():
            raise ValidationError("Only one restaurant settings row is allowed.")

    @classmethod
    def load(cls) -> "RestaurantSettings":
        obj, _ = cls.objects.get_or_create(pk=1)
        return obj

    # --- business rules -------------------------------------------------
    def is_open_now(self) -> bool:
        if not self.is_accepting_orders:
            return False
        now = timezone.localtime().time()
        if self.opens_at <= self.closes_at:
            return self.opens_at <= now <= self.closes_at
        return now >= self.opens_at or now <= self.closes_at  # past midnight

    def distance_km(self, lat, lng) -> float:
        return haversine_km(self.latitude, self.longitude, lat, lng)

    def delivery_fee_for(self, distance_km: float, subtotal: Decimal) -> Decimal:
        if self.free_delivery_above and subtotal >= self.free_delivery_above:
            return Decimal("0.00")
        extra_km = max(0, math.ceil(distance_km - 3))
        return self.base_delivery_fee + self.per_km_fee * extra_km


def num(d) -> str:
    """Human-friendly number for messages: Decimal('20.00') -> '20', Decimal('12.50') -> '12.5'."""
    return f"{Decimal(d).normalize():f}"
