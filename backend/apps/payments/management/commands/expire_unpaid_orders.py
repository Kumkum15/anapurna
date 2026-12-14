"""Cancel online orders that were never paid. Run every few minutes (cron / Celery beat):
    python manage.py expire_unpaid_orders
"""
from django.core.management.base import BaseCommand

from apps.payments.services import expire_unpaid_orders


class Command(BaseCommand):
    help = "Cancel online-payment orders that stayed unpaid for more than 15 minutes."

    def handle(self, *args, **options):
        n = expire_unpaid_orders()
        self.stdout.write(self.style.SUCCESS(f"Cancelled {n} unpaid order(s)."))
