"""JWT auth for WebSockets: the mobile app connects to ws://.../ws/orders/12/?token=<access>.

Browsers/admin sessions keep working through Channels' session AuthMiddlewareStack.
"""
from urllib.parse import parse_qs

from channels.db import database_sync_to_async
from channels.middleware import BaseMiddleware
from channels.security.websocket import OriginValidator


@database_sync_to_async
def _user_from_token(raw_token):
    from django.contrib.auth import get_user_model
    from rest_framework_simplejwt.exceptions import TokenError
    from rest_framework_simplejwt.settings import api_settings
    from rest_framework_simplejwt.tokens import AccessToken

    try:
        token = AccessToken(raw_token)
        user = get_user_model().objects.get(**{api_settings.USER_ID_FIELD: token[api_settings.USER_ID_CLAIM]})
        return user if user.is_active else None
    except (TokenError, KeyError, get_user_model().DoesNotExist):
        return None


class JWTAuthMiddleware(BaseMiddleware):
    async def __call__(self, scope, receive, send):
        token = parse_qs(scope.get("query_string", b"").decode()).get("token", [None])[0]
        if token:
            user = await _user_from_token(token)
            if user is not None:
                scope = dict(scope, user=user)
        return await super().__call__(scope, receive, send)


class _AppFriendlyOriginValidator(OriginValidator):
    """Like Channels' AllowedHostsOriginValidator, but lets through connections with
    no Origin header. Browsers always send Origin (that's what the check protects
    against); the Android app doesn't, and it authenticates with a JWT instead."""

    def valid_origin(self, parsed_origin):
        if parsed_origin is None:
            return True
        return self.validate_origin(parsed_origin)


def AppOriginValidator(application):
    from django.conf import settings

    allowed_hosts = settings.ALLOWED_HOSTS
    if settings.DEBUG and not allowed_hosts:
        allowed_hosts = ["localhost", "127.0.0.1", "[::1]"]
    return _AppFriendlyOriginValidator(application, allowed_hosts)
