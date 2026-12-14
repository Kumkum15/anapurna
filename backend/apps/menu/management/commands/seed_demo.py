"""Seed demo data: restaurant settings, 20 veg dishes with placeholder images, 4 riders.

Usage:  python manage.py seed_demo           (safe to re-run; updates existing rows)
        python manage.py seed_demo --reset   (deletes menu items/categories first)
"""
import io
from decimal import Decimal

from django.core.files.base import ContentFile
from django.core.management.base import BaseCommand
from django.db import transaction
from PIL import Image, ImageDraw, ImageFont

from apps.accounts.models import User
from apps.delivery.models import RiderProfile
from apps.menu.models import AddOn, Category, MenuItem, Variant
from apps.restaurant.models import RestaurantSettings

GREEN = (46, 125, 50)
OFF_WHITE = (250, 248, 240)

CATEGORIES = [
    ("Starters", 1), ("Main Course", 2), ("Breads", 3), ("Rice & Biryani", 4),
    ("South Indian", 5), ("Desserts", 6), ("Beverages", 7),
]

ADDONS = [("Extra Butter", "15"), ("Extra Cheese", "25"), ("Extra Paneer", "40"), ("Raita", "30")]

# name, category, description, price, spice, jain, bestseller, variants, add-ons, tint
DISHES = [
    ("Paneer Tikka", "Starters", "Cottage cheese cubes marinated in spiced yogurt, chargrilled in the tandoor.", "240", 2, True, True, [], ["Extra Cheese"], (198, 120, 60)),
    ("Hara Bhara Kabab", "Starters", "Crispy spinach, peas and potato patties with mint chutney.", "180", 1, True, False, [], [], (90, 150, 70)),
    ("Veg Crispy", "Starters", "Golden fried mixed vegetables tossed in a tangy Indo-Chinese sauce.", "190", 2, False, False, [], [], (210, 150, 60)),
    ("Mushroom Chilli Dry", "Starters", "Button mushrooms tossed with peppers, onion and chilli sauce.", "210", 3, False, False, [], [], (140, 90, 60)),
    ("Paneer Butter Masala", "Main Course", "Soft paneer in a rich, creamy tomato and butter gravy.", "260", 1, True, True, [("Half", "160"), ("Full", "260")], ["Extra Butter", "Extra Paneer"], (220, 110, 50)),
    ("Dal Makhani", "Main Course", "Black lentils slow-cooked overnight with butter and cream.", "220", 1, False, True, [("Half", "140"), ("Full", "220")], ["Extra Butter"], (120, 60, 40)),
    ("Kadhai Veg", "Main Course", "Seasonal vegetables cooked with freshly ground kadhai masala.", "230", 2, True, False, [("Half", "150"), ("Full", "230")], [], (180, 90, 40)),
    ("Palak Paneer", "Main Course", "Paneer cubes in a smooth, mildly spiced spinach gravy.", "250", 1, True, False, [("Half", "155"), ("Full", "250")], ["Extra Paneer"], (70, 120, 50)),
    ("Butter Naan", "Breads", "Soft leavened bread from the tandoor, brushed with butter.", "50", 0, True, True, [], ["Extra Butter"], (230, 190, 120)),
    ("Tandoori Roti", "Breads", "Whole wheat flatbread baked in the tandoor.", "25", 0, True, False, [], ["Extra Butter"], (200, 160, 100)),
    ("Garlic Naan", "Breads", "Naan topped with garlic and fresh coriander.", "65", 0, False, False, [], [], (220, 180, 110)),
    ("Veg Biryani", "Rice & Biryani", "Fragrant basmati rice layered with vegetables and whole spices, served with raita.", "240", 2, False, True, [("Half", "150"), ("Full", "240")], ["Raita"], (210, 140, 40)),
    ("Jeera Rice", "Rice & Biryani", "Basmati rice tempered with cumin and ghee.", "150", 0, True, False, [], [], (230, 210, 150)),
    ("Masala Dosa", "South Indian", "Crispy rice crepe filled with spiced potato, with sambar and chutney.", "120", 1, True, True, [], ["Extra Butter"], (200, 150, 60)),
    ("Idli Sambar", "South Indian", "Steamed rice cakes with lentil sambar and coconut chutney.", "90", 1, True, False, [], [], (240, 230, 200)),
    ("Medu Vada", "South Indian", "Crispy lentil doughnuts with sambar and chutney.", "100", 1, True, False, [], [], (190, 130, 60)),
    ("Gulab Jamun", "Desserts", "Two warm milk dumplings soaked in rose-cardamom syrup.", "80", 0, True, True, [], [], (150, 60, 40)),
    ("Rasmalai", "Desserts", "Soft cottage cheese discs in saffron-flavoured thickened milk.", "110", 0, True, False, [], [], (240, 220, 170)),
    ("Sweet Lassi", "Beverages", "Thick, chilled Punjabi-style yogurt drink.", "80", 0, True, False, [], [], (245, 240, 225)),
    ("Masala Chaas", "Beverages", "Spiced buttermilk with roasted cumin and mint.", "50", 0, True, False, [], [], (225, 235, 210)),
]

RIDERS = [
    ("9000000001", "Rahul Patil", "MH12AB1001"),
    ("9000000002", "Sagar Jadhav", "MH12AB1002"),
    ("9000000003", "Amit Shinde", "MH12AB1003"),
    ("9000000004", "Vikas Pawar", "MH12AB1004"),
]
DEMO_PASSWORD = "rider@123"


def _font(size):
    for name in ("arialbd.ttf", "DejaVuSans-Bold.ttf", "arial.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            continue
    return ImageFont.load_default()


def placeholder_image(title: str, tint) -> bytes:
    """Simple branded placeholder: tinted 'plate' on off-white with the dish name."""
    w, h = 800, 600
    img = Image.new("RGB", (w, h), OFF_WHITE)
    d = ImageDraw.Draw(img)
    d.ellipse((200, 80, 600, 480), fill=(255, 255, 255), outline=(225, 222, 210), width=6)
    d.ellipse((260, 140, 540, 420), fill=tint)
    d.rectangle((0, h - 110, w, h), fill=GREEN)
    font = _font(44)
    tw = d.textlength(title, font=font)
    d.text(((w - tw) / 2, h - 82), title, fill=OFF_WHITE, font=font)
    buf = io.BytesIO()
    img.save(buf, "JPEG", quality=85)
    return buf.getvalue()


class Command(BaseCommand):
    help = "Seed demo restaurant settings, 20 dishes and 4 riders."

    def add_arguments(self, parser):
        parser.add_argument("--reset", action="store_true", help="Delete existing menu first.")

    @transaction.atomic
    def handle(self, *args, reset=False, **opts):
        if reset:
            Variant.objects.all().delete()
            MenuItem.objects.all().delete()
            Category.objects.all().delete()

        RestaurantSettings.load()  # creates the row with defaults (address, 20 km radius, COD + Razorpay)

        cats = {}
        for name, order in CATEGORIES:
            cats[name], _ = Category.objects.update_or_create(name=name, defaults={"sort_order": order})

        addons = {}
        for name, price in ADDONS:
            addons[name], _ = AddOn.objects.update_or_create(name=name, defaults={"price": Decimal(price)})

        for i, (name, cat, desc, price, spice, jain, best, variants, item_addons, tint) in enumerate(DISHES):
            item, created = MenuItem.objects.update_or_create(
                name=name,
                defaults=dict(
                    category=cats[cat], description=desc, price=Decimal(price),
                    spice_level=spice, jain_available=jain, is_bestseller=best,
                    is_available=True, sort_order=i,
                ),
            )
            if created or not item.image:
                item.image.save(f"{item.slug}.jpg", ContentFile(placeholder_image(name, tint)), save=True)
            item.add_ons.set([addons[a] for a in item_addons])
            item.variants.all().delete()
            for j, (vname, vprice) in enumerate(variants):
                Variant.objects.create(
                    item=item, name=vname, price=Decimal(vprice),
                    is_default=(j == len(variants) - 1), sort_order=j,
                )

        for phone, name, vehicle in RIDERS:
            user = User.objects.filter(phone=phone).first()
            if not user:
                user = User.objects.create_user(phone=phone, password=DEMO_PASSWORD, name=name, role=User.Role.RIDER)
            RiderProfile.objects.update_or_create(user=user, defaults={"vehicle_number": vehicle})

        self.stdout.write(self.style.SUCCESS(
            f"Seeded {len(CATEGORIES)} categories, {len(DISHES)} dishes, {len(RIDERS)} riders "
            f"(rider password: {DEMO_PASSWORD})."
        ))
