from django.conf import settings
from django.db.models import Q
from rest_framework import status
from rest_framework.permissions import IsAuthenticated
from rest_framework.response import Response
from rest_framework.views import APIView

from apps.accounts.permissions import admin_business
from apps.agents.models import Agent
from apps.business.datasets import actor_context
from apps.customers.serializers import CustomerSerializer
from apps.orders.models import Order
from apps.orders.serializers import OrderSerializer
from apps.orders.views import tenant_orders
from apps.tally.customer_workflow import authorized_customers

from .events import COMMERCIAL_ENTITIES, event_payload, flush_publication_changes, pruned_through, tail_cursor
from .models import SyncChange
from .tickets import issue_ticket
from .visibility import visible_changes


def _company(user):
    return user.brand_id or 0


def _limit(request, default=200, maximum=1000):
    try:
        return max(1, min(int(request.query_params.get("limit", default)), maximum))
    except (TypeError, ValueError):
        return default


def _agent_id(user):
    agent = Agent.objects.filter(user=user, is_active=True).only("id").first()
    return agent.id if agent else None


class SyncTicketView(APIView):
    permission_classes = [IsAuthenticated]

    def post(self, request):
        if not settings.SYNC_REALTIME_ENABLED:
            return Response(
                {"detail": "Realtime sync is disabled."},
                status=status.HTTP_503_SERVICE_UNAVAILABLE,
            )
        return Response(
            {
                "ticket": issue_ticket(request.user),
                "expires_in": settings.SYNC_WS_TICKET_SECONDS,
                "cursor": tail_cursor(_company(request.user)),
                **actor_context(request.user).metadata(),
            }
        )


class SyncChangesView(APIView):
    permission_classes = [IsAuthenticated]

    def get(self, request):
        company = _company(request.user)
        try:
            cursor = max(0, int(request.query_params.get("cursor", 0)))
        except (TypeError, ValueError):
            return Response(
                {"detail": "cursor must be an integer."},
                status=status.HTTP_400_BAD_REQUEST,
            )
        limit = _limit(request)
        flush_publication_changes(company)
        pruned = pruned_through(company)
        tail = tail_cursor(company)
        context = actor_context(request.user)
        workspace = context.event_scope or "closed"
        received_workspace = request.query_params.get("workspace")
        qs = SyncChange.objects.filter(company_id=company, seq__gt=cursor, seq__lte=tail)
        unknown_history = qs.filter(entity__in=COMMERCIAL_ENTITIES, commercial_scope__isnull=True).exists()
        if cursor < pruned or cursor > tail or (received_workspace is not None and received_workspace != workspace) or unknown_history:
            return Response(
                {
                    "schema": 1,
                    "cursor": tail,
                    "next_cursor": tail,
                    "workspace": workspace,
                    "has_more": False,
                    "resync_required": True,
                    "changes": [],
                }
            )

        qs = visible_changes(qs, request.user, _agent_id(request.user), context)
        rows = list(qs.order_by("seq")[: limit + 1])
        has_more = len(rows) > limit
        rows = rows[:limit]
        next_cursor = rows[-1].seq if has_more else tail
        return Response(
            {
                "schema": 1,
                "cursor": next_cursor,
                "next_cursor": next_cursor,
                "workspace": workspace,
                "has_more": has_more,
                "resync_required": False,
                "changes": [event_payload(row) for row in rows],
            }
        )


class SyncStateView(APIView):
    permission_classes = [IsAuthenticated]

    def get(self, request):
        company = _company(request.user)
        return Response(
            {
                "schema": 1,
                "cursor": tail_cursor(company),
                **actor_context(request.user).metadata(),
                "pruned_through": pruned_through(company),
                "retention_events": settings.SYNC_RETENTION_EVENTS,
            }
        )


class SyncSnapshotView(APIView):
    permission_classes = [IsAuthenticated]

    def get(self, request):
        entity = request.query_params.get("entity", "")
        limit = _limit(request, default=500, maximum=1000)
        try:
            cursor = max(0, int(request.query_params.get("cursor", 0)))
        except (TypeError, ValueError):
            cursor = 0
        company = _company(request.user)

        workspace = actor_context(request.user).event_scope or "closed"
        supplied = request.query_params.get("workspace")
        if supplied is not None and supplied != workspace:
            return Response({"detail": "Commercial workspace changed.", "workspace": workspace}, status=409)
        if entity == "customers":
            qs = authorized_customers(
                request.user, include_inactive=request.user.role == "ADMIN"
            ).select_related("agent__user")
            if cursor:
                qs = qs.filter(id__lt=cursor)
            rows = list(qs.order_by("-id")[: limit + 1])
            has_more = len(rows) > limit
            rows = rows[:limit]
            data = CustomerSerializer(
                rows, many=True, context={"request": request}
            ).data
        elif entity == "orders":
            qs = Order.objects.select_related(
                "customer__company", "customer__agent__user", "agent__user"
            ).prefetch_related("items__variant", "items__item")
            qs = tenant_orders(request.user, qs)
            if request.user.role == "ADMIN":
                biz = admin_business(request.user)
                if biz:
                    qs = qs.filter(
                        Q(status="DRAFT", created_by=request.user)
                        | (~Q(status="DRAFT") & Q(items__item_type=biz))
                    ).distinct()
            else:
                qs = qs.filter(agent__user=request.user)
            if cursor:
                qs = qs.filter(id__lt=cursor)
            rows = list(qs.order_by("-id")[: limit + 1])
            has_more = len(rows) > limit
            rows = rows[:limit]
            data = OrderSerializer(
                rows, many=True, context={"request": request}
            ).data
        else:
            return Response(
                {"detail": "entity must be customers or orders."},
                status=status.HTTP_400_BAD_REQUEST,
            )

        current_workspace = actor_context(request.user).event_scope or "closed"
        if current_workspace != workspace:
            return Response({"detail": "Commercial workspace changed.", "workspace": current_workspace}, status=409)
        next_cursor = rows[-1].id if rows else cursor
        return Response(
            {
                "schema": 1,
                "company_id": company,
                "workspace": workspace,
                "entity": entity,
                "cursor": next_cursor,
                "has_more": has_more,
                "results": data,
            }
        )
