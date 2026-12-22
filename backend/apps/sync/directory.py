from decimal import Decimal

from django.db.models import Case, Exists, F, OuterRef, Prefetch, Q, Value, When
from django.db.models.functions import Coalesce, Lower, NullIf, Replace
from django.utils import timezone
from rest_framework.exceptions import PermissionDenied
from rest_framework.response import Response

from apps.accounts.permissions import admin_business
from apps.agents.models import Agent
from apps.business.commercial_views import check_workspace
from apps.business.datasets import actor_context
from apps.business.historical_ownership import historical_administrators
from apps.items.models import ItemCategory
from apps.orders.models import DispatchInvoice, Order, OrderItem, OrderLog
from apps.orders.serializers import OrderSerializer
from apps.orders.utils import get_piece_count
from apps.orders.views import readable_orders, recent_orders, tenant_orders
from apps.tally.actual_financial import retained_invoice_document_reference
from apps.tally.customer_workflow import authorized_customers
from apps.tally.financial_archive import _generation, _historical_generations
from apps.tally.financial_reporting import _reporting_operation
from apps.tally.models import TallyInvoiceSyncJob, TallyMasterCheckpoint
from apps.tally.operating_scope import operational_connections
from apps.tally.supplier_finance import _population
from apps.tally.services import canonical_hash
from transports.models import Transport

from .events import flush_publication_changes
from .projection import DELTA_LIMIT, numeric_targets, projection_page
from .visibility import visible_changes


NATIVE_CUSTOMER_PROFILE = "native-v1"
NATIVE_ORDER_PROFILE = "native-history-v1"
CUSTOMER_PROFILE_FIELDS = (
    "address", "contact", "gst", "state_code", "country", "pincode", "gst_registration_type",
    "place_of_supply", "place_of_supply_code", "supply_classification", "gst_treatment",
)


def _workspace_projection(request, agent, limit, entity, queryset, serialize, *, profile=None):
    user = request.user
    company = user.brand_id
    if not company or user.role not in ("ADMIN", "AGENT") or (user.role == "AGENT" and not agent):
        raise PermissionDenied("This synchronization projection is unavailable for your account.")
    context = actor_context(user).require()
    if request.headers.get("X-StockFlow-Offline-Device") or profile == NATIVE_ORDER_PROFILE:
        check_workspace(request, context)
    workspace = context.event_scope
    scope = f"{company}:{user.pk}:{user.role}:{admin_business(user) or ''}:{agent or 0}:{workspace}"
    if entity == "order":
        scope += f":{profile or 'card-summary-3'}"
    elif entity == "customer":
        scope += ":labels-1"
        if profile:
            scope += f":{profile}:ledger-link-1"
    rows = queryset(user, context)
    if profile != NATIVE_ORDER_PROFILE:
        flush_publication_changes(company)

    def affected(changes):
        targets = numeric_targets(changes)
        ids = {pk for kind, pk in targets if kind == entity or
               (profile == NATIVE_ORDER_PROFILE and kind == "order_history_revoked")}
        labels = Q(agent_id__in=[pk for kind, pk in targets if kind == "agent_label"])
        if entity == "order":
            labels |= Q(customer_id__in=[pk for kind, pk in targets if kind == "order_customer_label"])
            if profile == NATIVE_ORDER_PROFILE:
                labels |= Q(shipment_invoices__pk__in=[pk for kind, pk in targets if kind == "invoice"])
        related = set()
        if entity in ("customer", "order"):
            related = set(rows.filter(labels).order_by("pk").values_list("pk", flat=True).distinct()[:DELTA_LIMIT + 1])
        return ids | related, ids

    topics = {
        "customer": ("customer", "agent_label"),
        "order": ("order", "agent_label", "order_customer_label"),
    }.get(entity, (entity,))
    if profile == NATIVE_ORDER_PROFILE:
        topics += ("order_history_revoked",)
        if user.role == "ADMIN":
            topics += ("invoice",)

    response = projection_page(
        request, rows, company=company, scope=scope, limit=limit, serialize=serialize,
        visible=lambda changes: visible_changes(changes.filter(entity__in=topics), user, agent, context),
        affected=affected, minutes=15 if agent or profile else 30, salt=f"stockflow.{entity}s.snapshot.v2",
        row_key="rows", removal_key="removed_ids",
        metadata={"workspace": workspace, **({"profile": profile} if profile else {})},
        delta_limit=25 if profile == NATIVE_ORDER_PROFILE else DELTA_LIMIT,
    )
    if actor_context(user).event_scope != workspace:
        return Response({"detail": "Commercial workspace changed."}, status=409)
    return response


def customer_directory(request, agent, limit):
    profile = request.query_params.get("profile") == NATIVE_CUSTOMER_PROFILE

    def serialize(customers, count):
        group = {}
        if profile:
            owned = Q(
                tally_ledger__company_id=request.user.brand_id,
                tally_ledger__connection__company_id=request.user.brand_id,
                tally_ledger__connection__dataset_id=F("dataset_id"),
            )
            group["group_path"] = Case(When(owned, then=F("tally_ledger__group_path")))
            group["navigation_ledger_id"] = Case(When(
                owned,
                tally_ledger__customer_id=F("pk"),
                tally_ledger__connection__in=operational_connections(request.user.brand_id),
                then=F("tally_ledger_id"),
            ))
        rows = list(customers.order_by("pk").values(
            "id", "name", "state", "is_active", "agent_id", "tally_ledger_id", "preferred_transport_id",
            *(CUSTOMER_PROFILE_FIELDS if profile else ()),
            group_id=F("tally_ledger__parent_group_id"), agent_name=F("agent__user__username"),
            **group,
        )[:count])
        if profile:
            for row in rows:
                row["profile"] = {field: row.pop(field) for field in (*CUSTOMER_PROFILE_FIELDS, "group_path")}
        return rows

    return _workspace_projection(request, agent, limit, "customer",
        lambda user, _: authorized_customers(user, hide_superseded=True), serialize,
        profile=NATIVE_CUSTOMER_PROFILE if profile else None)


def agent_directory(request, agent, limit):
    if request.user.role != "ADMIN":
        raise PermissionDenied("Only an administrator can synchronize the agent directory.")

    def serialize(agents, count):
        return list(agents.order_by("pk").values(
            "id", "user_id", username=F("user__username"),
            name=Coalesce(NullIf("user__display_name", Value("")), "user__username"),
        )[:count])

    population = Agent.objects.filter(
        user__brand_id=request.user.brand_id, user__role="AGENT", user__is_active=True, is_active=True,
    )
    if request.query_params.get("reference_scope") == "shared":
        return shared_reference(request, limit, "agent", population, serialize)
    return _workspace_projection(request, agent, limit, "agent", lambda user, _: population, serialize)


def shared_reference(request, limit, topic, queryset=None, serialize=None):
    user = request.user
    if not user.brand_id or not user.brand.is_active or user.role not in ("ADMIN", "AGENT"):
        raise PermissionDenied()
    agent = None
    if user.role == "AGENT":
        agent = Agent.objects.filter(user=user, is_active=True).values_list("id", flat=True).first()
        if agent is None or topic == "agent":
            raise PermissionDenied()
    workspace = f"references:{user.brand_id}"
    scope = f"{user.brand_id}:{user.pk}:{user.role}:{admin_business(user) or ''}:{agent or 0}:{workspace}"
    if topic == "agent":
        scope += ":bootstrap-v1"
    if queryset is None:
        queryset = ItemCategory.objects.all() if topic == "item_category" else Transport.objects.filter(is_active=True)
        fields = ("pk", "name") if topic == "item_category" else ("pk", "name", "is_active", "created_at")
        def serialize(query, count):
            return [{"id": row.pop("pk"), **row} for row in query.order_by("pk").values(*fields)[:count]]

    def affected(events):
        ids = {pk for _, pk in numeric_targets(events)}
        return ids, ids

    return projection_page(
        request, queryset, company=user.brand_id, scope=scope, limit=limit, serialize=serialize,
        visible=lambda stream: stream.filter(entity=topic, scope="administrators" if topic == "agent" else "company"),
        affected=affected, minutes=30, salt=f"stockflow.references.{topic}.v1",
        row_key="rows", removal_key="removed_ids", reset_on=(topic, "0"), metadata={"workspace": workspace},
    )


def supplier_directory(request, agent, limit):
    if request.user.role != "ADMIN":
        raise PermissionDenied("Only an administrator can synchronize the supplier directory.")

    def suppliers(user, context):
        connection = operational_connections(user.brand_id, context=context).values_list("pk", flat=True).first()
        usable = TallyMasterCheckpoint.objects.filter(
            connection_id=connection, workspace_revision=context.provenance, component="ledgers",
            recovery_reason="", publication__status="COMPLETED",
        ).values_list("evidence__usable", flat=True).first()
        return _population(user.brand_id, connection).alias(
            master_key=Replace(Lower("external_id"), Value("-")),
        ).filter(master_key__in=list(usable or ()))

    def serialize(ledgers, count):
        return list(ledgers.order_by("pk").values(
            "id", "name", "parent_group_id", parent_group_path=F("parent_group__path"),
        )[:count])

    return _workspace_projection(request, agent, limit, "supplier", suppliers, serialize)


def order_directory(request, agent, limit):
    if request.query_params.get("profile") == NATIVE_ORDER_PROFILE:
        if not request.user.brand_id or request.user.role not in ("ADMIN", "AGENT") or (
            request.user.role == "AGENT" and agent is None
        ):
            raise PermissionDenied()
        flush_publication_changes(request.user.brand_id)
        with _reporting_operation(request.user.brand_id, committed_snapshot=True):
            return _workspace_projection(
                request, agent, min(limit, 25), "order",
                lambda user, context: readable_orders(user, tenant_orders(user, context=context)).exclude(status="DRAFT"),
                lambda rows, count: order_history_rows(rows, count, request.user), profile=NATIVE_ORDER_PROFILE,
            )

    def serialize(orders, count):
        serializer = OrderSerializer()
        rows = []
        for order in orders.order_by("pk").select_related("customer", "agent__user").prefetch_related("items", "split_orders")[:count]:
            lines = order.items.all()
            pieces = [(item, item.quantity * get_piece_count(item.size_group, item.item_type or "gents")) for item in lines]
            value = sum((item.item_price or 0) * quantity for item, quantity in pieces)
            if order.status == "DISPATCHED" and order.split_from_id:
                value += sum(Decimal(bundle["total_price"]) for bundle in serializer.get_dispatch_history(order))
            rows.append({
                "id": order.pk, "status": order.status, "sort_at": order.created_at,
                "created_at": serializer.original_created_at(order), "dispatched_at": order.dispatched_at,
                "customer_id": order.customer_id, "name": order.customer.name, "agent_id": order.agent_id,
                "agent_name": order.agent.user.username if order.agent_id else "",
                "split_from_id": order.split_from_id, "total_sets": sum(item.quantity for item in lines),
                "total_pieces": sum(quantity for _, quantity in pieces), "line_count": len(lines),
                "unpacked_lines": sum(item.packed_quantity < quantity for item, quantity in pieces)
                if order.status in ("PENDING", "PACKED") else 0,
                "total_value": str(value),
                "has_partial_dispatch_remainder": serializer.get_has_partial_dispatch_remainder(order),
            })
        return rows

    return _workspace_projection(request, agent, limit, "order",
                                 lambda user, _: readable_orders(user, recent_orders(tenant_orders(user))), serialize)


def order_history_rows(rows, count, actor, *, archived=False):
    partial = OrderLog.objects.filter(order_id=OuterRef("pk"), action="DISPATCHED", details__partial=True)
    jobs = TallyInvoiceSyncJob.objects.filter(company_id=actor.brand_id).order_by("-pk")
    invoices = DispatchInvoice.objects.filter(customer__company_id=actor.brand_id,
        original_order__customer__company_id=actor.brand_id,
    ).filter(Q(dataset_id=F("dispatch_order__dataset_id"), customer__dataset_id=F("dispatch_order__dataset_id"),
               original_order__dataset_id=F("dispatch_order__dataset_id")) |
             Q(dataset__isnull=True, customer__dataset__isnull=True, original_order__dataset__isnull=True,
               dispatch_order__dataset__isnull=True),
    ).order_by("-sequence", "-pk").prefetch_related(Prefetch("tally_sync_jobs", jobs[:1], to_attr="history_jobs"))
    rows = rows.annotate(is_partial_bundle=Exists(partial)).order_by("pk").select_related(
        "customer", "agent__user", "preferred_transport", "transport_company", "split_from",
    ).prefetch_related(
        Prefetch("items", OrderItem.objects.select_related("variant").order_by("pk")), "split_orders",
        Prefetch("logs", OrderLog.objects.order_by("-created_at", "-pk")[:25], to_attr="history_logs"),
        Prefetch("shipment_invoices", invoices, to_attr="history_invoices"),
    )[:count]
    serializer = OrderSerializer()
    result = []
    for order in rows:
        order.dispatch_invoice = order.history_invoices[0] if order.history_invoices else None
        payload = serializer.to_representation(order)
        detail = {key: payload[key] for key in (
            "id", "status", "created_at", "dispatched_at", "expected_delivery_date", "notes",
            "total_sets", "total_pieces", "preferred_transport", "transport_company", "lr_number",
            "split_from", "dispatch_history", "has_partial_dispatch_remainder", "dispatch_invoice_id",
            "dispatch_invoice_number",
        )}
        items = [{key: line[key] for key in (
            "id", "item", "variant", "item_name", "item_price", "variant_image", "variant_display_order",
            "variant_qr_code", "size_group", "size", "quantity", "packed_quantity", "piece_count", "item_type",
        ) if key in line} for line in payload["items"]]
        total = sum(Decimal(line["item_price"]) * line["quantity"] * line["piece_count"] for line in items)
        bundled = sum(Decimal(bundle["total_price"]) for bundle in detail["dispatch_history"]
                      ) if order.status == "DISPATCHED" else 0
        detail.update(
            name=order.customer.name, customer_id=order.customer_id,
            customer_details={"id": order.customer_id, "name": order.customer.name},
            agent_id=order.agent_id, agent_details=payload["agent_details"],
            agent_name=order.agent.user.username if order.agent_id else "",
            order_at=int(order.created_at.timestamp() * 1000), order_day=timezone.localdate(order.created_at).isoformat(),
            order_dataset=order.dataset_id, partial_bundle=order.is_partial_bundle,
            items=items, line_count=len(items), line_value=str(total), total_value=str(total + bundled),
            unpacked_lines=sum(line["packed_quantity"] < line["quantity"] * line["piece_count"] for line in items)
                           if order.status in ("PENDING", "PACKED") else 0,
            preferred_transport_name=order.preferred_transport.name if order.preferred_transport else None,
            transport_company_name=order.transport_company.name if order.transport_company else None,
            history=[{"action": log.action, "created_at": log.created_at} for log in order.history_logs],
            dispatch_invoices=[_order_invoice_reference(invoice, actor, archived=archived) for invoice in order.history_invoices],
        )
        result.append(detail)
    return result


def _order_invoice_reference(invoice, actor, *, archived):
    entry = {"id": invoice.pk, "invoice_number": invoice.invoice_number}
    if actor.role == "ADMIN":
        entry.update(total=str(invoice.total), review_status=invoice.review_status)
        if invoice.history_jobs:
            job = invoice.history_jobs[0]
            entry.update(sync_status=job.status, voucher_number=job.tally_voucher_number)
            if not archived and (reference := retained_invoice_document_reference(job)):
                entry["retained_document"] = reference
    return entry


def archived_order_directory(request, limit):
    user = request.user
    if not user.brand_id or not historical_administrators(user.brand_id).filter(pk=user.pk).exists():
        raise PermissionDenied()
    flush_publication_changes(user.brand_id)
    with _reporting_operation(user.brand_id, committed_snapshot=True) as (context, _):
        return _archived_order_directory(request, limit, user, context.require())


def _archived_order_directory(request, limit, user, context):
    check_workspace(request, context)
    workspace = context.event_scope
    sources = list(_historical_generations(user.brand).filter(dataset__status="ARCHIVED"))
    datasets = {source.dataset_id for source in sources}
    rows = Order.objects.filter(dataset_id__in=datasets, customer__dataset_id=F("dataset_id"),
        customer__company_id=user.brand_id,
    ).filter(Q(agent__isnull=True) | Q(agent__user__brand_id=user.brand_id)).exclude(status="DRAFT")
    generations = [_generation(source) for source in sources]
    scope = f"{user.brand_id}:{user.pk}:{user.role}:{admin_business(user) or ''}:0:{workspace}:archives:{canonical_hash(generations)}"
    response = projection_page(
        request, rows, company=user.brand_id, scope=scope, limit=min(limit, 25),
        serialize=lambda selected, count: order_history_rows(selected, count, user, archived=True),
        visible=lambda events: events.filter(entity__in=("order", "order_customer_label"),
            commercial_scope__in=[f"dataset:{dataset}@{context.revision}" for dataset in datasets]),
        affected=lambda events: ({pk for _, pk in numeric_targets(events)}, {pk for _, pk in numeric_targets(events)}),
        minutes=30, salt="stockflow.order-archives.v1", row_key="rows", removal_key="removed_ids",
        metadata={"workspace": workspace, "profile": NATIVE_ORDER_PROFILE},
        initial={"reference_options": {"generations": generations}}, delta_limit=25,
        reset_entities=("order_customer_label",),
    )
    if actor_context(user).event_scope != workspace:
        return Response({"detail": "Commercial workspace changed."}, status=409)
    return response
