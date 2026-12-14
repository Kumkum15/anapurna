from django.conf import settings
from django.db import models


class RiderProfile(models.Model):
    """Extra details for a restaurant delivery rider (User with role='rider')."""

    user = models.OneToOneField(
        settings.AUTH_USER_MODEL, on_delete=models.CASCADE, related_name="rider_profile",
        limit_choices_to={"role": "rider"},
    )
    vehicle_number = models.CharField(max_length=15, blank=True)
    is_on_duty = models.BooleanField(default=False)
    current_latitude = models.DecimalField(max_digits=9, decimal_places=6, null=True, blank=True)
    current_longitude = models.DecimalField(max_digits=9, decimal_places=6, null=True, blank=True)
    location_updated_at = models.DateTimeField(null=True, blank=True)

    def __str__(self):
        return f"Rider: {self.user.name or self.user.phone}"
