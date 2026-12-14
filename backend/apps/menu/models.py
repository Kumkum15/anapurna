from django.db import models
from django.utils.text import slugify


class Category(models.Model):
    name = models.CharField(max_length=80, unique=True)
    slug = models.SlugField(max_length=90, unique=True, blank=True)
    image = models.ImageField(upload_to="categories/", blank=True)
    sort_order = models.PositiveIntegerField(default=0)
    is_active = models.BooleanField(default=True)

    class Meta:
        ordering = ["sort_order", "name"]
        verbose_name_plural = "categories"

    def save(self, *args, **kwargs):
        if not self.slug:
            self.slug = slugify(self.name)
        super().save(*args, **kwargs)

    def __str__(self):
        return self.name


class AddOn(models.Model):
    """Extra that can be added to a dish, e.g. 'Extra butter', 'Extra roti'."""

    name = models.CharField(max_length=80, unique=True)
    price = models.DecimalField(max_digits=8, decimal_places=2)
    is_available = models.BooleanField(default=True)

    class Meta:
        ordering = ["name"]

    def __str__(self):
        return f"{self.name} (+₹{self.price})"


class MenuItem(models.Model):
    class Spice(models.IntegerChoices):
        NONE = 0, "Not spicy"
        MILD = 1, "Mild"
        MEDIUM = 2, "Medium"
        HOT = 3, "Hot"

    category = models.ForeignKey(Category, on_delete=models.PROTECT, related_name="items")
    name = models.CharField(max_length=120)
    slug = models.SlugField(max_length=140, unique=True, blank=True)
    description = models.TextField(blank=True)
    price = models.DecimalField(
        max_digits=8, decimal_places=2,
        help_text="Base price. If the dish has variants, variant prices are used instead.",
    )
    image = models.ImageField(upload_to="menu/", blank=True)
    spice_level = models.PositiveSmallIntegerField(choices=Spice.choices, default=Spice.MILD)
    jain_available = models.BooleanField(
        "Jain option available", default=False, help_text="Can be made without onion/garlic."
    )
    is_bestseller = models.BooleanField(default=False)
    is_available = models.BooleanField(default=True, help_text="Untick when out of stock today.")
    prep_time_minutes = models.PositiveSmallIntegerField(default=15)
    add_ons = models.ManyToManyField(AddOn, blank=True, related_name="items")
    sort_order = models.PositiveIntegerField(default=0)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ["category__sort_order", "sort_order", "name"]

    def save(self, *args, **kwargs):
        if not self.slug:
            base = slugify(self.name)
            slug, n = base, 2
            while MenuItem.objects.filter(slug=slug).exclude(pk=self.pk).exists():
                slug, n = f"{base}-{n}", n + 1
            self.slug = slug
        super().save(*args, **kwargs)

    def __str__(self):
        return self.name


class Variant(models.Model):
    """Portion/size option with its own price, e.g. Half / Full."""

    item = models.ForeignKey(MenuItem, on_delete=models.CASCADE, related_name="variants")
    name = models.CharField(max_length=50)
    price = models.DecimalField(max_digits=8, decimal_places=2)
    is_default = models.BooleanField(default=False)
    sort_order = models.PositiveIntegerField(default=0)

    class Meta:
        ordering = ["sort_order", "price"]
        unique_together = [("item", "name")]

    def __str__(self):
        return f"{self.item.name} — {self.name}"
