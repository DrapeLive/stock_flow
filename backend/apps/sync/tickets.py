from datetime import timedelta

from django.conf import settings
from django.contrib.auth import get_user_model
from rest_framework_simplejwt.exceptions import TokenError
from rest_framework_simplejwt.tokens import Token
from apps.business.datasets import actor_context

User = get_user_model()


class RealtimeTicket(Token):
    token_type = "realtime"
    lifetime = timedelta(seconds=30)


def issue_ticket(user):
    token = RealtimeTicket.for_user(user)
    token["scope"] = "ws"
    token["brand_id"] = user.brand_id
    token["workspace"] = actor_context(user).event_scope or "closed"
    token.set_exp(lifetime=timedelta(seconds=settings.SYNC_WS_TICKET_SECONDS))
    return str(token)


def resolve_ticket(raw_ticket):
    if not raw_ticket:
        return None
    try:
        token = RealtimeTicket(raw_ticket)
    except TokenError:
        return None
    if token.get("scope") != "ws":
        return None
    user_id = token.get("user_id")
    if not user_id:
        return None
    user = (
        User.objects.select_related("brand")
        .filter(pk=user_id, is_active=True, brand_id=token.get("brand_id"))
        .first()
    )
    if user is None or token.get("workspace") != (actor_context(user).event_scope or "closed"):
        return None
    return user
