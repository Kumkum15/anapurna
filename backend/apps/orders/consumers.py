"""WebSocket consumers for live order updates.

Groups:
  order_<id>  -> the customer (and rider) watching one order
  kitchen     -> restaurant staff order board

Mobile apps authenticate with ?token=<JWT access token> (see config/ws_auth.py);
admin/browser sessions authenticate with the session cookie.
"""
from channels.db import database_sync_to_async
from channels.generic.websocket import AsyncJsonWebsocketConsumer


class OrderTrackingConsumer(AsyncJsonWebsocketConsumer):
    async def connect(self):
        self.order_id = self.scope["url_route"]["kwargs"]["order_id"]
        user = self.scope.get("user")
        if not user or not user.is_authenticated or not await self._can_view(user):
            await self.close(code=4403)
            return
        self.group = f"order_{self.order_id}"
        await self.channel_layer.group_add(self.group, self.channel_name)
        await self.accept()
        # Send the current state right away so the screen is correct even if an update was missed.
        await self.send_json(await self._current_state())

    async def disconnect(self, code):
        if hasattr(self, "group"):
            await self.channel_layer.group_discard(self.group, self.channel_name)

    async def order_update(self, event):
        """Handler for group messages of type 'order.update'."""
        await self.send_json(event["data"])

    async def order_location(self, event):
        """Rider's live position while the order is on the way."""
        await self.send_json({"type": "location", **event["data"]})

    @database_sync_to_async
    def _can_view(self, user):
        from django.db.models import Q

        from .models import Order

        if user.is_staff:
            return True
        return Order.objects.filter(Q(customer=user) | Q(rider=user), pk=self.order_id).exists()

    @database_sync_to_async
    def _current_state(self):
        from .models import Order
        from .services import order_event

        return order_event(Order.objects.get(pk=self.order_id))


class KitchenConsumer(AsyncJsonWebsocketConsumer):
    group = "kitchen"

    async def connect(self):
        user = self.scope.get("user")
        if not user or not user.is_authenticated or not (user.is_staff or user.role in ("staff", "admin")):
            await self.close(code=4403)
            return
        await self.channel_layer.group_add(self.group, self.channel_name)
        await self.accept()

    async def disconnect(self, code):
        await self.channel_layer.group_discard(self.group, self.channel_name)

    async def order_new(self, event):
        await self.send_json({"type": "new_order", **event["data"]})

    async def order_update(self, event):
        await self.send_json({"type": "order_update", **event["data"]})

    async def rider_location(self, event):
        await self.send_json({"type": "rider_location", **event["data"]})


class RiderConsumer(AsyncJsonWebsocketConsumer):
    """Rider app: newly assigned orders and status changes (e.g. 'ready for pickup')."""

    async def connect(self):
        user = self.scope.get("user")
        if not user or not user.is_authenticated or user.role != "rider":
            await self.close(code=4403)
            return
        self.group = f"rider_{user.id}"
        await self.channel_layer.group_add(self.group, self.channel_name)
        await self.accept()

    async def disconnect(self, code):
        if hasattr(self, "group"):
            await self.channel_layer.group_discard(self.group, self.channel_name)

    async def order_update(self, event):
        await self.send_json({"type": "order_update", **event["data"]})
