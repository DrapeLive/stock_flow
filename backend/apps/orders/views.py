from contextlib import contextmanager, nullcontext
from datetime import timedelta
from decimal import Decimal
from functools import partial
from json import JSONDecodeError, loads
from logging import getLogger
from re import fullmatch
from uuid import uuid4

from django.conf import settings
from django.contrib.auth import get_user_model
from django.db import OperationalError, connection, transaction
from django.db.models import Exists, OuterRef, Q
from django.shortcuts import get_object_or_404
from django.utils import timezone
from drf_spectacular.utils import extend_schema
from rest_framework import serializers, status
from rest_framework.decorators import action
from rest_framework.exceptions import ValidationError, PermissionDenied
from rest_framework.pagination import PageNumberPagination
from rest_framework.permissions import IsAuthenticated
from rest_framework.response import Response
from rest_framework.views import APIView
from rest_framework.viewsets import ModelViewSet

from apps.accounts.permissions import (
    IsAdmin,
    IsAgent,
    IsAgentOrAdmin,
    admin_business,
    check_admin_pin,
)
from apps.tally.permissions import admin_company
from apps.tally.operating_scope import operational_connections
from apps.tally.customer_workflow import authorized_customers, company_customers, validate_customer_access
from apps.business.commercial_views import CommercialWriteMixin, check_workspace
from apps.business.datasets import (
    CommercialMaintenance, actor_context, commercial_operation, operating_context, platform_legacy,
)
from apps.agents.models import Agent, AgentItem
from apps.items.models import Item, ItemVariant, ItemVariantSize
from apps.items.services import adjust_variant_stock
from apps.notification.utils import notify_user_safely
from apps.sync.events import defer_publication_changes, record_change
from apps.tally.dispatch_readiness import (
    dispatch_accounting_readiness, dispatch_freshness_policy, dispatch_sales_ledger_options,
    master_publication_id, remembered_dispatch_masters, stockflow_only_dispatch_available,
)
from apps.orders.demand import available_demand_quantity, available_demand_variant
from apps.orders.models import DispatchInvoice, DispatchInvoiceAudit, LocalOrderSubmission, OfflineOrderPolicy, Order, OrderDemandLineState, OrderItem, OrderLog, UserViewedOrder
from apps.orders.serializers import (
    AddOrderItemSerializer,
    AdminDraftOrderSerializer,
    DraftDeliverySerializer,
    InvoiceSerializer,
    LocalOrderSubmissionSerializer,
    DispatchInvoiceSerializer,
    OrderItemSerializer,
    OrderSerializer,
    UnpackedOrderItemSerializer,
)
from apps.orders.utils import SIZE_MAPPING, get_piece_count
from apps.tally.services import (
    approve_dispatch_invoice, canonical_hash, create_dispatch_invoice, dispatch_invoice_items,
    refresh_unapproved_dispatch_accounting, resolve_supplier_registration, review_unsent_optional_bill_wise,
)
from apps.tally.models import TallyCompanyConnection, TallyCustomerSalesLedger, TallyInvoiceSyncJob, TallyLedger
from apps.customers.models import Customer

User = get_user_model()
logger = getLogger(__name__)


def _maybe_auto_approve(invoice, readiness):
    accounting = TallyCompanyConnection.objects.filter(
        pk=readiness.get("connection_id"), is_enabled=True
    ).select_related("company").first()
    if accounting is None or str(
        (accounting.accounting_config or {}).get("invoice_approval_policy") or "MANUAL"
    ).upper() != "AUTO":
        return
    try:
        approve_dispatch_invoice(invoice, None, company=accounting.company, source="AUTO")
    except OperationalError as error:
        sqlstate = getattr(error.__cause__, "sqlstate", None) or getattr(error.__cause__, "pgcode", None)
        if sqlstate != "55P03":
            raise
        blocking = {"code": "accounting_evidence_busy"}
    except ValidationError as error:
        blocking = error.detail
    else:
        return
    DispatchInvoiceAudit.objects.create(
        invoice=invoice, action="AUTO_APPROVAL_HELD", new_status=invoice.review_status,
        details={"blocking": blocking},
    )


class OrderPagination(PageNumberPagination):
    page_size = 50
    page_size_query_param = "page_size"
    max_page_size = 200


def _build_snapshot(order):
    """Build a list of dicts representing all OrderItems for reservation snapshot."""
    return [
        {
            "item_id": oi.item_id,
            "variant_id": oi.variant_id,
            "size_group": oi.size_group,
            "item_type": oi.item_type,
            "item_name": oi.item_name,
            "item_price": str(oi.item_price),
            "variant_image": oi.variant_image,
            "size": oi.size,
            "quantity": oi.quantity,
            "packed_quantity": oi.packed_quantity,
        }
        for oi in order.items.all()
    ]


def tenant_orders(user, queryset=None, *, context=None):
    if queryset is None:
        queryset = Order.objects.all()
    if not user.is_authenticated or not user.is_active:
        return queryset.none()
    if user.role == "ADMIN" and user.is_superuser and user.brand_id is None:
        return platform_legacy(queryset, ("customer__company_id", "customer__agent__user__brand_id", "agent__user__brand_id"))
    context = context if context is not None else actor_context(user)
    queryset = context.scope(queryset).filter(customer__in=context.scope(company_customers(user.brand_id))).filter(
        Q(agent__isnull=True) | Q(agent__user__brand_id=user.brand_id)
    )
    if context.managed:
        queryset = queryset.filter(~Q(status="DRAFT") | Q(draft_workspace_revision=context.revision))
    return queryset


def readable_orders(user, queryset):
    if user.role == "ADMIN":
        drafts = Q(status="DRAFT", created_by=user)
        if business := admin_business(user):
            return queryset.filter(drafts | (~Q(status="DRAFT") & Q(items__item_type=business))).distinct()
        return queryset.filter(drafts | ~Q(status="DRAFT"))
    return queryset.filter(agent__user=user)


def recent_orders(queryset):
    return _exclude_partial_dispatch_bundles(queryset.exclude(
        status="DISPATCHED", dispatched_at__lte=timezone.now() - timedelta(days=30),
    ))


class OrderCommercialWriteMixin(CommercialWriteMixin):
    concurrent_order_actions = ()

    @contextmanager
    def commercial_scope(self, request):
        brand_id = self.commercial_brand(request)
        lane = "orders" if request.user.brand_id else None
        concurrent = bool(lane and connection.vendor == "postgresql"
                          and getattr(self, "action", request.method) in self.concurrent_order_actions)
        with commercial_operation(brand_id, lane=lane, shared_lane=concurrent) as context:
            if lane and context.available and connection.vendor == "postgresql":
                order_id = self.kwargs.get("order_id") or self.kwargs.get("pk")
                if isinstance(self, OrderItemViewSet) and order_id:
                    order_id = OrderItem.objects.filter(pk=order_id).values_list("order_id", flat=True).first()
                customer_ids = []
                if order_id:
                    customer_ids.extend(tenant_orders(request.user).filter(pk=order_id).values_list("customer_id", flat=True))
                try:
                    requested_customer = int(getattr(request.data, "get", lambda key: None)("customer"))
                except (TypeError, ValueError, OverflowError):
                    pass  # The endpoint's serializer reports malformed input.
                else:
                    if 0 < requested_customer < 2**63:
                        customer_ids.append(requested_customer)
                if customer_ids:
                    customers = context.scope(company_customers(brand_id)).filter(pk__in=customer_ids).order_by("pk")
                    sql, params = customers.values_list("pk", flat=True).query.sql_with_params()
                    with connection.cursor() as cursor:
                        cursor.execute(f'{sql} FOR SHARE OF "customers_customer"', params)
            # Allocate feed cursors after the order and stock locks are released.
            with defer_publication_changes(brand_id) if brand_id else nullcontext():
                yield context

    def commercial_brand(self, request):
        user = request.user
        if user.brand_id is not None or user.role != "ADMIN" or not user.is_superuser:
            return user.brand_id
        customer_id = request.data.get("customer") if getattr(self, "action", None) == "create" else None
        order_id = self.kwargs.get("order_id") or self.kwargs.get("pk")
        if isinstance(self, OrderItemViewSet) and order_id:
            order_id = OrderItem.objects.filter(pk=order_id).values_list("order_id", flat=True).first()
        if not customer_id and order_id:
            customer_id = tenant_orders(user).filter(pk=order_id).values_list("customer_id", flat=True).first()
        if not customer_id:
            return None
        try:
            owner = Customer.objects.filter(pk=customer_id).values_list("company_id", "agent__user__brand_id").first()
        except (TypeError, ValueError):
            return None
        return (owner[0] or owner[1]) if owner else None


def _is_creator(user, order):
    """Whether ``user`` is the creator/owner of a draft order.

    Orders created after the ``created_by`` migration are owned strictly by
    ``created_by``. Legacy drafts have ``created_by`` NULL and are owned by the
    agent the order belongs to.
    """
    if order.created_by_id is not None:
        return order.created_by_id == user.id
    return bool(order.agent_id) and order.agent.user_id == user.id


def _order_notice(order, *, removed=False):
    customer = order.customer
    brand_id = customer.company_id or (customer.agent.user.brand_id if customer.agent_id else None)
    return {
        "brand_id": brand_id, "workspace_revision": operating_context(brand_id).provenance,
        "dataset_id": order.dataset_id, "order_id": order.pk, "agent_id": order.agent_id, "removed": removed,
    }


def _readiness_blocker_response(readiness):
    blockers = []
    for issue in readiness.get("blocking", []):
        blocker = {
            "code": issue.get("code"),
            "message": issue.get("message"),
            "action": issue.get("action"),
        }
        for key in ("evidence", "order_item_id", "fields", "gst"):
            if key in issue:
                blocker[key] = issue[key]
        blockers.append(blocker)
    code = "accounting_readiness_blocked"
    is_quantity_error = {row["code"] for row in blockers} == {"invalid_dispatch_quantities"}
    return Response({
        "error": blockers[0]["message"] if blockers else "Dispatch is not ready.",
        "code": code,
        "blocking": blockers,
        "workspace": {
            key: readiness.get(key) for key in (
                "company_id", "dataset_id", "workspace", "workspace_revision", "operating_mode",
            )
        },
    }, status=status.HTTP_400_BAD_REQUEST if is_quantity_error else status.HTTP_409_CONFLICT)


def _dispatch_invoice_selections(data):
    sales_ledger = data.get("sales_ledger_id")
    voucher_type = data.get("voucher_type_id")
    voucher_class = data.get("voucher_class")
    for key, value, label in (("sales_ledger_id", sales_ledger, "Sales ledger"),
                              ("voucher_type_id", voucher_type, "Sales voucher type")):
        if value is not None and (type(value) is not int or not 0 < value < 2**63):
            raise ValidationError({key: f"Select an imported {label} by ID."})
    if voucher_class is not None and (not isinstance(voucher_class, str) or not 0 < len(voucher_class) <= 100
                                      or voucher_class != voucher_class.strip()):
        raise ValidationError({"voucher_class": "Select a valid class for the Sales voucher type."})
    return sales_ledger, voucher_type, voucher_class


def _stockflow_dispatch_record(order, context):
    if (order.status != "DISPATCHED" or not order.dispatched_at or context.mode != "TALLY" or not context.managed
            or order.dataset_id != context.dataset_id
            or not stockflow_only_dispatch_available(context)):
        return None
    records = list(order.logs.filter(action="DISPATCHED").values_list("details", flat=True)[:2])
    if len(records) == 1 and records[0].get("stockflow_only") is True:
        return records[0]
    return None


def _recorded_shipment(order, record, *, lock=True):
    items = order.items.order_by("pk")
    items = list(items.select_for_update() if lock else items)
    shipped = []
    for item in items:
        pieces = get_piece_count(item.size_group, item.item_type or "gents")
        if not 0 <= item.packed_quantity <= item.quantity * pieces:
            raise ValidationError("The recorded packed quantities require shipment review.")
        if sets := item.packed_quantity // pieces:
            shipped.append((item, sets))
    if shipped and (record.get("total_items"), record.get("packed_items")) == (len(items), len(shipped)):
        snapshot, subtotal = dispatch_invoice_items(shipped)
        if "shipment_items" in record:
            if snapshot == record["shipment_items"]:
                return snapshot, subtotal
        # Older stock-only receipts prove the complete quantities when every line shipped in full.
        elif len(shipped) == len(items) and all(
            item.packed_quantity == item.quantity * get_piece_count(item.size_group, item.item_type or "gents")
            for item in items
        ):
            return snapshot, subtotal
    raise ValidationError("The dispatched quantities could not be matched to the shipment record.")


def _shipment_invoice_quantities(data, *, query=False):
    if "quantities" not in data:
        return None
    value = data["quantities"]
    if query:
        try:
            value = loads(value) if len(value) <= 65536 else None
        except (JSONDecodeError, RecursionError, ValueError):
            value = None
    if not isinstance(value, dict) or any(
        not isinstance(key, str) or not fullmatch(r"[1-9][0-9]{0,18}", key)
        or type(quantity) is not int or not 0 <= quantity < 2**31
        for key, quantity in value.items()
    ):
        raise ValidationError({"quantities": "Enter whole, non-negative piece quantities for dispatched items."})
    return {int(key): quantity for key, quantity in value.items()}


def _invoiced_pieces(lines):
    pieces = {}
    for line in lines:
        key = line["order_item_id"]
        pieces[key] = pieces.get(key, 0) + line["quantity"] * line["piece_count"]
    return pieces


def _remaining_invoice_pieces(shipment, invoices):
    remaining = _invoiced_pieces(shipment)
    for invoice in invoices:
        for item_id, quantity in _invoiced_pieces(invoice.item_snapshot).items():
            if item_id not in remaining or not 0 < quantity <= remaining[item_id]:
                raise ValidationError("Saved invoice quantities do not match the original shipment.")
            remaining[item_id] -= quantity
    return remaining


def _invoice_preparation_totals(snapshot):
    """Expose the accounting calculation without returning the internal provider payload."""
    config = snapshot["accounting_config"]
    item_fields = ("tally_stock_item_name", "stock_item_description", "hsn", "unit", "quantity_pieces",
                   "rate", "amount", "gst_rate", "sales_ledger", "discount")
    lines = [{field: line.get(field) for field in item_fields} for line in snapshot["grouped_lines"]]
    for source, projected in zip(snapshot["grouped_lines"], lines, strict=True):
        projected["shipment_items"] = [line.get("item_name") for line in source["original_items"]]
        projected["sales_ledger"] = projected["sales_ledger"] or config.get("sales_ledger")
    return {**{field: snapshot[field] for field in ("invoice_date", "subtotal", "discount", "tax", "total")},
            "taxable": str(Decimal(snapshot["subtotal"]) - Decimal(snapshot["discount"])),
            "lines": lines, "taxes": snapshot["tax_allocations"], "gst_treatment": snapshot["gst_treatment"],
            **({"round_off": snapshot["round_off"]} if snapshot.get("round_off") else {})}


def _preparation_digest(order, context, selection, snapshot, remaining):
    return canonical_hash([order.pk, context.brand_id, context.event_scope, selection, _invoice_preparation_totals(snapshot),
                           snapshot["accounting_config"], snapshot["items"], snapshot.get("sales_rule"), sorted(remaining.items())])


def _edit_access_error(user, order):
    """Return a 403 ``Response`` when ``user`` may not edit ``order``, else None.

    An admin may start/save/cancel an edit on any order inside their business
    scope (mirroring every other admin order action), including an order that
    belongs to an agent, because the edit session can be the admin's own. Agents
    remain limited to their own orders.
    """
    if user.role == "ADMIN":
        biz = admin_business(user)
        if biz and not order.items.filter(item_type=biz).exists():
            return Response(
                {"error": "This order is outside your business type"},
                status=status.HTTP_403_FORBIDDEN,
            )
        return None

    if order.agent_id and order.agent.user_id == user.id:
        return None
    return Response({"error": "Unauthorized"}, status=status.HTTP_403_FORBIDDEN)


def _draft_expiry_cutoff(user):
    minutes = getattr(settings, "ADMIN_DRAFT_EXPIRY_MINUTES", 30) if user.role == "ADMIN" else 30
    return timezone.now() - timedelta(minutes=minutes)


def _reap_stale_drafts(user, *, order_id=None):
    """Delete stale DRAFT orders using role-based expiry (Option A lazy sweep).

    * Agents: drafts they created (or legacy drafts owned via their agent FK)
      older than 30 minutes.
    * Admins: drafts they created older than ``ADMIN_DRAFT_EXPIRY_MINUTES``.
    """
    stale_orders = tenant_orders(user).filter(
        status="DRAFT",
        submitted_at__isnull=True,
        created_at__lt=_draft_expiry_cutoff(user),
    )
    if order_id is not None:
        stale_orders = stale_orders.filter(pk=order_id)
    if user.role == "ADMIN":
        stale_orders = stale_orders.filter(created_by=user)
    else:
        stale_orders = stale_orders.filter(agent__user=user).filter(
            Q(created_by=user) | Q(created_by__isnull=True)
        )
    _delete_stale_drafts(stale_orders, actor=user)


def _delete_stale_drafts(orders, *, actor):
    """Release stock held by draft lines before removing expired orders."""
    candidates = orders.exclude(logs__action="ORDER_SUBMITTED")
    for order_id in candidates.values_list("id", flat=True):
        with transaction.atomic():
            try:
                order = orders.select_for_update(of=("self",)).get(pk=order_id)
            except Order.DoesNotExist:
                continue
            # Read the audit after acquiring the row lock so evidence inserted
            # while the sweep was waiting is visible in this statement.
            if order.logs.filter(action="ORDER_SUBMITTED").exists():
                continue
            reserved_lines = 0
            for order_item in order.items.filter(stock_reserved=True).select_related("item", "variant"):
                _return_reserved_stock_for_item(order_item)
                reserved_lines += 1
            audit = {
                "order_id": order_id,
                "dataset_id": order.dataset_id,
                "company_id": actor.brand_id,
                "actor_id": actor.pk,
                "reserved_lines": reserved_lines,
                "reason": "server_draft_expiry",
            }
            order.delete()
            transaction.on_commit(
                partial(logger.info, "Server draft expired %s", audit, extra=audit),
                robust=True,
            )


def _maintain_order_list(user):
    try:
        with commercial_operation(user.brand_id, lane="orders"), defer_publication_changes(user.brand_id):
            _reap_stale_drafts(user)
            stale_editing = tenant_orders(user).filter(
                status="EDITING", editing_started_at__lt=timezone.now() - timedelta(minutes=15),
            ).filter(Q(agent__user=user) | Q(logs__action="EDIT_STARTED", logs__performed_by=user))
            for order_id in stale_editing.order_by("pk").values_list("pk", flat=True).distinct():
                with transaction.atomic():
                    # Recheck timeout and scope after obtaining the Order lock.
                    # An edit can finish or start a newer session while the sweep waits.
                    order = Order.objects.select_for_update().filter(pk=order_id).first()
                    if order is not None and stale_editing.filter(pk=order_id).exists():
                        _restore_edit_snapshot(order)
                        OrderLog.objects.create(
                            order=order,
                            action="EDIT_CANCELLED",
                            details={"reason": "edit_session_expired"},
                        )
    except CommercialMaintenance:
        # Preserve draft reservations and edits while keeping the listing readable.
        return


def _exclude_partial_dispatch_bundles(queryset):
    """Keep partial bundles reachable by detail links, not as order-list rows."""
    partial_dispatch_logs = OrderLog.objects.filter(
        order_id=OuterRef("pk"),
        action="DISPATCHED",
        details__partial=True,
    )
    return queryset.annotate(
        _is_partial_dispatch_bundle=Exists(partial_dispatch_logs)
    ).filter(_is_partial_dispatch_bundle=False)


def _restore_edit_snapshot(order):
    """Restore an editing order while the caller holds its row lock."""
    order.items.all().delete()
    for snap in order.reservation_snapshot:
        OrderItem.objects.create(
            order=order,
            item_id=snap["item_id"],
            variant_id=snap["variant_id"],
            size_group=snap["size_group"],
            item_type=snap["item_type"],
            item_name=snap["item_name"],
            item_price=snap["item_price"],
            variant_image=snap.get("variant_image"),
            size=snap.get("size", ""),
            quantity=snap["quantity"],
            packed_quantity=snap.get("packed_quantity", 0),
            stock_reserved=True,
        )
    order.reservation_snapshot = []
    order.editing_started_at = None
    order.status = order.previous_edit_status or "PENDING"
    order.previous_edit_status = None
    order.save(update_fields=["reservation_snapshot", "editing_started_at", "status", "previous_edit_status"])


def _active_transport(value, field="preferred_transport"):
    if value is None or value == "":
        return None
    from transports.models import Transport

    try:
        return Transport.objects.get(pk=value, is_active=True)
    except (Transport.DoesNotExist, ValueError, TypeError):
        raise ValidationError({field: "This transport is no longer available. Choose an active transport."})


def _placed_order_response(order):
    return Response({"message": "Order placed successfully", "order_id": order.pk})


def _delivery_fields(data):
    serializer = DraftDeliverySerializer(data=data, partial=True)
    serializer.is_valid(raise_exception=True)
    values = dict(serializer.validated_data)
    if "preferred_transport" in values:
        transport = values["preferred_transport"]
        values["preferred_transport"] = _active_transport(transport.pk if transport else None)
    return values


def _cart_line_conflict(data, order, line):
    if any(
        field in data and str(data[field]) != str(current)
        for field, current in (
            ("expected_quantity", line.quantity),
            ("expected_size_group", line.size_group),
            ("expected_status", order.status),
        )
    ):
        return Response(
            {"error": "This order line changed on another session. Check the latest cart before retrying.",
             "code": "cart_line_changed"},
            status=status.HTTP_409_CONFLICT,
        )
    return None


def _merge_reserved_order_lines(order):
    groups = {}
    for line in order.items.filter(stock_reserved=True, item__isnull=False, variant__isnull=False).order_by("pk"):
        key = (line.item_id, line.variant_id, line.size_group, line.item_type, line.item_price)
        groups.setdefault(key, []).append(line)
    merged = 0
    for first, *duplicates in groups.values():
        if not duplicates:
            continue
        first.quantity += sum(line.quantity for line in duplicates)
        first.packed_quantity += sum(line.packed_quantity for line in duplicates)
        first.save(update_fields=["quantity", "packed_quantity"])
        order.items.filter(pk__in=[line.pk for line in duplicates]).delete()
        merged += len(duplicates)
    return merged


def place_draft_order(order, data, *, placed_by=None, source="draft", operation=None):
    """Place a DRAFT order and transition to PENDING.

    New draft lines already hold stock. Legacy/unreserved lines are checked
    and reserved here. Admin draft-accept shares this exact transaction.
    """
    out_of_stock_items = []

    admin_ids = set()

    with transaction.atomic():
        order = get_object_or_404(Order.objects.select_for_update(), pk=order.pk)
        if order.status != "DRAFT":
            return Response(
                {"error": "This order has already been placed."},
                status=status.HTTP_409_CONFLICT,
            )

        from apps.tally.customer_workflow import validate_customer_access
        actor = order.created_by or (order.agent.user if order.agent_id else None)
        if actor is None:
            raise ValidationError({"customer": "Order has no authorized owner."})
        validate_customer_access(actor, order.customer)
        if not order.items.exists():
            raise ValidationError("Cannot place an empty order.")
        delivery = _delivery_fields(data)
        revision = delivery.pop("details_revision", None)
        if revision is not None and revision != order.details_revision:
            return Response({"error": "Order details have changed. Reload before placing.",
                             "details_revision": order.details_revision},
                            status=status.HTTP_409_CONFLICT)
        if "preferred_transport" not in delivery:
            _active_transport(order.preferred_transport_id)
        notice = _order_notice(order)
        admins = User.objects.filter(brand_id=notice["brand_id"], role="ADMIN", is_active=True)
        admin_ids.update(admins.filter(is_superuser=True).values_list("id", flat=True))

        remaining = {}
        for order_item in order.items.select_related("item", "variant").order_by("variant_id", "id"):
            if order_item.stock_reserved:
                continue
            if order_item.item is None or order_item.item.is_deleted:
                continue

            matched_admins = admins.filter(
                business=order_item.item.type,
            ).values_list("id", flat=True)

            admin_ids.update(matched_admins)

            out_of_stock_items.extend(_stock_shortages(order_item, remaining=remaining))

        if out_of_stock_items:
            agent_user_id = order.agent.user_id if order.agent else None
            if agent_user_id:
                notify_user_safely(
                    agent_user_id,
                    "Items Out of Stock",
                    f"{len(out_of_stock_items)} item(s) in your order are out of stock",
                    commercial_notice=notice,
                )

            for admin_id in admin_ids:
                notify_user_safely(
                    admin_id,
                    "Stock Alert",
                    f"Order #{order.id} has {len(out_of_stock_items)} out-of-stock item(s)",
                    commercial_notice=notice,
                )

            return Response(
                {
                    "error": "Some items are no longer available. Another agent may have placed an order.",
                    "out_of_stock_items": out_of_stock_items,
                },
                status=status.HTTP_400_BAD_REQUEST,
            )

        drained = set()
        for order_item in order.items.select_related("item", "variant"):
            if order_item.stock_reserved:
                continue
            if order_item.item is None or order_item.item.is_deleted:
                continue

            item_type = order_item.item.type
            required_sizes = SIZE_MAPPING[item_type][order_item.size_group]

            adjust_variant_stock(order_item.variant_id, required_sizes, -order_item.quantity)
            drained.update((order_item.variant_id, size) for size in required_sizes)
            order_item.stock_reserved = True
            order_item.save(update_fields=["stock_reserved"])

        now_out_of_stock = []
        for variant_id, size in drained:
            try:
                ivs = ItemVariantSize.objects.select_related(
                    "item_variant__item"
                ).get(item_variant_id=variant_id, size=size, stock=0)
            except ItemVariantSize.DoesNotExist:
                continue
            now_out_of_stock.append(ivs)
            if len(now_out_of_stock) >= 20:
                break
        if now_out_of_stock:
            names = ", ".join(
                f"{ivs.item_variant.item.name} ({ivs.size})"
                for ivs in now_out_of_stock
            )
            for admin_id in admin_ids:
                transaction.on_commit(
                    partial(
                        notify_user_safely,
                        admin_id,
                        "Item Out of Stock",
                        f"Out of stock: {names}",
                    ),
                    robust=True,
                )

        merged = _merge_reserved_order_lines(order) if data.get("merge_duplicates") is True else 0
        for field, value in delivery.items():
            setattr(order, field, value)
        order.status = "PENDING"
        order.submitted_at = timezone.now()
        order.details_revision += 1
        order.save(update_fields=[*delivery, "status", "submitted_at", "details_revision"])
        OrderLog.objects.create(
            order=order, action="ORDER_SUBMITTED", performed_by=placed_by or actor,
            details={"source": source, "dataset_id": order.dataset_id,
                     "workspace_revision": order.draft_workspace_revision,
                     "merged_lines": merged,
                     **({"operation": str(operation)} if operation else {})},
        )

        total_price = 0
        for oi in order.items.select_related("item"):
            if oi.item is None or oi.item.is_deleted:
                continue
            piece_count = get_piece_count(
                oi.size_group, oi.item_type if oi.item_type else "gents"
            )
            total_price += (
                float(oi.item_price or 0) * oi.quantity * piece_count
            )
        customer_name = order.customer.name if order.customer else ""
        order_detail = f"{customer_name} · ₹{total_price:,.2f}"

        for id in admin_ids:
            transaction.on_commit(
                partial(
                    notify_user_safely,
                    id,
                    "New Order",
                    order_detail,
                    data={"order_id": str(order.id)},
                    commercial_notice=notice,
                ),
                robust=True,
            )

    return _placed_order_response(order)


class PlaceOrderView(OrderCommercialWriteMixin, APIView):
    permission_classes = [IsAgentOrAdmin]

    @extend_schema(
        summary="Place a DRAFT order",
        request=None,
        responses={200: None, 400: None, 403: None},
    )
    def post(self, request, order_id):
        order = get_object_or_404(tenant_orders(request.user).select_for_update(of=("self",)), id=order_id)

        if order.submitted_at and _is_creator(request.user, order):
            validate_customer_access(request.user, order.customer)
            return _placed_order_response(order)

        # Admins may only place a draft order they created themselves.
        if request.user.role == "ADMIN" and (
            order.status != "DRAFT" or not _is_creator(request.user, order)
        ):
            return Response(
                {"error": "An admin can only place a draft order they created"},
                status=status.HTTP_403_FORBIDDEN,
            )

        if order.status != "DRAFT":
            return Response(
                {"error": "Only DRAFT orders can be placed"},
                status=status.HTTP_400_BAD_REQUEST,
            )

        if not _is_creator(request.user, order):
            return Response(
                {"error": "You can only place your own draft orders"},
                status=status.HTTP_403_FORBIDDEN,
            )

        if not order.items.exists():
            return Response(
                {"error": "Cannot place an empty order"},
                status=status.HTTP_400_BAD_REQUEST,
            )

        return place_draft_order(order, request.data, placed_by=request.user, source="draft")


def _is_agent_created_draft(order):
    """Whether ``order`` is an abandoned draft owned by an agent.

    Mirrors the ownership rule used by ``_reap_stale_drafts``: an order
    created by an agent user, or a legacy draft (``created_by`` NULL) that
    belongs to an agent. Admin-created drafts are rejected here so they keep
    flowing through the normal place-order endpoint.
    """
    if order.agent_id is None:
        return False
    if order.created_by_id is None:
        return True
    return order.created_by.role == "AGENT"


def _agent_draft_guard(user, order, rejected=False):
    """Shared validation for the admin abandoned-draft endpoints.

    Returns a 4xx ``Response`` when ``order`` may not be actioned, else
    ``None``. Check order: status -> agent-created -> business scope ->
    30-minute window -> empty.
    """
    if order.status != "DRAFT":
        return Response(
            {
                "error": (
                    "Only DRAFT orders can be rejected"
                    if rejected
                    else "Only DRAFT orders can be placed"
                )
            },
            status=status.HTTP_400_BAD_REQUEST,
        )

    if not _is_agent_created_draft(order):
        return Response(
            {"error": "Only abandoned agent drafts can be actioned"},
            status=status.HTTP_403_FORBIDDEN,
        )

    biz = admin_business(user)
    if biz and not order.items.filter(item_type=biz).exists():
        return Response(
            {"error": "This order is outside your business type"},
            status=status.HTTP_403_FORBIDDEN,
        )

    if order.created_at < timezone.now() - timedelta(minutes=30):
        return Response(
            {"error": "This draft has expired"},
            status=status.HTTP_400_BAD_REQUEST,
        )

    if not order.items.exists():
        return Response(
            {"error": "Cannot place an empty order"},
            status=status.HTTP_400_BAD_REQUEST,
        )

    return None


class AdminDraftAcceptView(OrderCommercialWriteMixin, APIView):
    """Accept an abandoned agent DRAFT with admin PIN confirmation."""

    permission_classes = [IsAdmin]

    @extend_schema(
        summary="Accept an abandoned agent DRAFT order",
        request=None,
        responses={200: None, 400: None, 403: None, 404: None},
    )
    def post(self, request, order_id):
        order = get_object_or_404(tenant_orders(request.user).select_for_update(of=("self",)), id=order_id)

        if order.submitted_at and order.logs.filter(
            action="ORDER_SUBMITTED", performed_by=request.user, details__source="admin_accept",
        ).exists():
            if denial := _edit_access_error(request.user, order):
                return denial
            return check_admin_pin(request) or _placed_order_response(order)

        denial = _agent_draft_guard(request.user, order)
        if denial:
            return denial

        pin_error = check_admin_pin(request)
        if pin_error:
            return pin_error

        with transaction.atomic():
            locked = get_object_or_404(Order.objects.select_for_update(), pk=order_id)
            if denial := _agent_draft_guard(request.user, locked):
                return denial

            response = place_draft_order(locked, request.data, placed_by=request.user, source="admin_accept")

            if response.status_code == status.HTTP_200_OK:
                agent_user_id = locked.agent.user_id if locked.agent else None
                if agent_user_id:
                    customer_name = locked.customer.name if locked.customer else ""
                    transaction.on_commit(
                        partial(
                            notify_user_safely,
                            agent_user_id,
                            "Order Placed",
                            f"Your unfinished order #{locked.id} for {customer_name}"
                            " was accepted by admin and is now pending",
                            data={"type": "order_status", "order_id": str(locked.id), "customer_name": customer_name},
                            commercial_notice=_order_notice(locked),
                        ),
                        robust=True,
                    )

        return response


class AdminDraftRejectView(OrderCommercialWriteMixin, APIView):
    """Discard an abandoned agent DRAFT. Admin PIN required (superusers skip)."""

    permission_classes = [IsAdmin]

    @extend_schema(
        summary="Reject an abandoned agent DRAFT order",
        request=None,
        responses={200: None, 400: None, 403: None, 404: None},
    )
    def post(self, request, order_id):
        order = get_object_or_404(tenant_orders(request.user), id=order_id)

        denial = _agent_draft_guard(request.user, order, rejected=True)
        if denial:
            return denial

        pin_error = check_admin_pin(request)
        if pin_error:
            return pin_error

        with transaction.atomic():
            locked = get_object_or_404(Order.objects.select_for_update(), pk=order_id)
            if denial := _agent_draft_guard(request.user, locked, rejected=True):
                return denial

            agent_user_id = locked.agent.user_id if locked.agent else None
            customer_name = locked.customer.name if locked.customer else ""
            notice = _order_notice(locked, removed=True)
            for order_item in locked.items.select_related("item", "variant"):
                _return_reserved_stock_for_item(order_item)
            locked.delete()

            if agent_user_id:
                transaction.on_commit(
                    partial(
                        notify_user_safely,
                        agent_user_id,
                        "Draft Discarded",
                        f"Your unfinished order #{order_id} for {customer_name}"
                        " was discarded",
                        data={"type": "order_status", "order_id": str(order_id), "customer_name": customer_name},
                        commercial_notice=notice,
                    ),
                    robust=True,
                )

        return Response(
            {"message": "Draft rejected", "order_id": order_id}
        )


def return_stock_for_item(order_item):
    """Return stock to warehouse for an order item."""
    if order_item.item is None:
        return

    item_type = order_item.item.type
    required_sizes = SIZE_MAPPING[item_type][order_item.size_group]

    adjust_variant_stock(order_item.variant_id, required_sizes, order_item.quantity)


def _return_reserved_stock_for_item(order_item):
    """Release only stock actually reserved by this order line."""
    if not order_item.stock_reserved:
        return
    return_stock_for_item(order_item)


def _stock_shortages(order_item, *, remaining=None):
    """Lock and report missing/insufficient size rows for one order line."""
    if order_item.item is None or order_item.item.is_deleted:
        return []
    required_sizes = SIZE_MAPPING[order_item.item.type][order_item.size_group]
    shortages = []
    for size in required_sizes:
        key = (order_item.variant_id, size)
        if remaining is not None and key in remaining:
            available = remaining[key]
        else:
            stock = ItemVariantSize.objects.select_for_update().filter(
                item_variant_id=order_item.variant_id, size=size,
            ).values_list("stock", flat=True).first()
            available = stock if stock is not None else 0
        if remaining is not None:
            remaining[key] = max(0, available - order_item.quantity)
        if available < order_item.quantity:
            shortages.append({
                "item_name": order_item.item_name,
                "size_group": order_item.size_group,
                "size": size,
                "required": order_item.quantity,
                "available": available,
                "order_item_id": order_item.id,
            })
    return shortages


def _deduct_stock_for_item(order_item):
    if order_item.item is None or order_item.item.is_deleted:
        return
    required_sizes = SIZE_MAPPING[order_item.item.type][order_item.size_group]
    adjust_variant_stock(order_item.variant_id, required_sizes, -order_item.quantity)


class StartEditView(OrderCommercialWriteMixin, APIView):
    permission_classes = [IsAgentOrAdmin]

    @extend_schema(
        summary="Start editing a PENDING or PACKED order",
        request=None,
        responses={200: None, 400: None, 403: None},
    )
    def post(self, request, order_id):
        with transaction.atomic():
            order = get_object_or_404(
                tenant_orders(request.user, Order.objects.select_for_update(of=('self',))), id=order_id
            )

            if order.status not in ("PENDING", "PACKED"):
                return Response(
                    {"error": "Only PENDING or PACKED orders can be edited"},
                    status=status.HTTP_400_BAD_REQUEST,
                )

            denied = _edit_access_error(request.user, order)
            if denied:
                return denied

            order.reservation_snapshot = _build_snapshot(order)
            order.editing_started_at = timezone.now()
            order.previous_edit_status = order.status
            order.status = "EDITING"
            order.details_revision += 1
            order.save(
                update_fields=[
                    "reservation_snapshot",
                    "editing_started_at",
                    "previous_edit_status",
                    "status",
                    "details_revision",
                ]
            )
            # The original inventory remains held by the snapshot during edit.
            # Edited lines must not claim that same stock a second time.
            order.items.update(stock_reserved=False)
            # Remove viewed entries for non-pending/packed orders
            UserViewedOrder.objects.filter(order=order).delete()

            OrderLog.objects.create(
                order=order,
                action="EDIT_STARTED",
                details={"items_count": len(order.reservation_snapshot)},
                performed_by=request.user,
            )

            return Response(
                {
                    "message": "Edit started",
                    "status": order.status,
                    "order_id": order.id,
                }
            )


class SaveEditView(OrderCommercialWriteMixin, APIView):
    permission_classes = [IsAgentOrAdmin]

    @extend_schema(
        summary="Save edits made to a PENDING/PACKED order",
        request=None,
        responses={200: None, 400: None, 403: None},
    )
    def post(self, request, order_id):
        order = get_object_or_404(tenant_orders(request.user).select_for_update(of=("self",)), id=order_id)

        denied = _edit_access_error(request.user, order)
        if denied:
            return denied

        if order.status != "EDITING":
            return Response(
                {"error": "Order is not in editing mode"},
                status=status.HTTP_400_BAD_REQUEST,
            )

        delivery = _delivery_fields(request.data)
        revision = delivery.pop("details_revision", None)
        if revision is not None and revision != order.details_revision:
            return Response({"error": "This editing session changed. Reopen the order before saving.",
                             "details_revision": order.details_revision},
                            status=status.HTTP_409_CONFLICT)

        with transaction.atomic():
            for snap in order.reservation_snapshot:
                item_type = snap["item_type"]
                required_sizes = SIZE_MAPPING[item_type][snap["size_group"]]
                adjust_variant_stock(snap["variant_id"], required_sizes, snap["quantity"])

            out_of_stock_items = []
            remaining = {}
            for order_item in order.items.select_related("item", "variant").order_by("variant_id", "id"):
                out_of_stock_items.extend(_stock_shortages(order_item, remaining=remaining))

            if out_of_stock_items:
                notice = _order_notice(order)
                admins = User.objects.filter(brand_id=notice["brand_id"], role="ADMIN", is_active=True)
                admin_ids = set(
                    admins.filter(is_superuser=True).values_list("id", flat=True)
                )
                for order_item in order.items.select_related("item"):
                    if order_item.item is None or order_item.item.is_deleted:
                        continue
                    matched = admins.filter(
                        business=order_item.item.type,
                    ).values_list("id", flat=True)
                    admin_ids.update(matched)

                agent_user_id = order.agent.user_id if order.agent else None
                if agent_user_id:
                    notify_user_safely(
                        agent_user_id,
                        "Items Out of Stock",
                        f"{len(out_of_stock_items)} item(s) in your edited order are out of stock",
                        commercial_notice=notice,
                    )

                for admin_id in admin_ids:
                    notify_user_safely(
                        admin_id,
                        "Stock Alert",
                        f"Order #{order.id} has {len(out_of_stock_items)} out-of-stock item(s) after edit",
                        commercial_notice=notice,
                    )

                transaction.set_rollback(True)
                return Response(
                    {
                        "error": "Some items are no longer available. Another agent may have placed an order.",
                        "out_of_stock_items": out_of_stock_items,
                    },
                    status=status.HTTP_400_BAD_REQUEST,
                )

            for order_item in order.items.select_related("item", "variant"):
                if order_item.item is None or order_item.item.is_deleted:
                    continue

                item_type = order_item.item.type
                required_sizes = SIZE_MAPPING[item_type][order_item.size_group]

                adjust_variant_stock(order_item.variant_id, required_sizes, -order_item.quantity)
                order_item.stock_reserved = True
                order_item.save(update_fields=["stock_reserved"])

            if request.data.get("merge_duplicates") is True:
                _merge_reserved_order_lines(order)
            for field, value in delivery.items():
                setattr(order, field, value)
            order.reservation_snapshot = []
            order.editing_started_at = None
            order.status = order.previous_edit_status or "PENDING"
            order.previous_edit_status = None
            order.details_revision += 1
            order.save(update_fields=[
                *delivery, "reservation_snapshot", "editing_started_at",
                "status", "previous_edit_status", "details_revision",
            ])

        OrderLog.objects.create(
            order=order,
            action="EDIT_SAVED",
            details={"items_count": order.items.count()},
            performed_by=request.user,
        )

        return Response(
            {
                "message": "Order saved successfully",
                "order_id": order.id,
                "status": order.status,
            }
        )


class OfflineOrderPolicySerializer(serializers.ModelSerializer):
    class Meta:
        model = OfflineOrderPolicy
        fields = ("revision", "automatic_submission", "reduce_partial", "remove_unavailable", "adjustment_notifications")
        read_only_fields = ("revision",)


class OrderViewSet(OrderCommercialWriteMixin, ModelViewSet):
    serializer_class = OrderSerializer
    permission_classes = [IsAuthenticated]
    pagination_class = OrderPagination
    concurrent_order_actions = ("create", "submit_local_draft")

    def get_queryset(self):

        user = self.request.user
        native_history = self.action == "list" and self.request.query_params.get("history") == "1"
        if native_history:
            check_workspace(self.request, actor_context(user).require())

        if self.action == "list" and user.brand_id and not getattr(self.request, "tally_hosted_customer_history", False):
            _maintain_order_list(user)

        qs = Order.objects.order_by("-created_at")
        if self.action != "dispatch_order":
            qs = qs.prefetch_related("items__variant", "items__item")

        qs = tenant_orders(user, qs)

        if self.action == "list":
            if native_history:
                qs = qs.exclude(status="DRAFT").order_by("-created_at", "-pk")
                if not self.request.query_params.get("search", "").strip().isdecimal():
                    qs = _exclude_partial_dispatch_bundles(qs)
            else:
                qs = recent_orders(qs)

        customer_id = self.request.query_params.get("customer")
        if customer_id:
            qs = qs.filter(customer_id=customer_id)

        from_date = self.request.query_params.get("from_date")
        if from_date:
            qs = qs.filter(created_at__date__gte=from_date)

        to_date = self.request.query_params.get("to_date")
        if to_date:
            qs = qs.filter(created_at__date__lte=to_date)

        agent_id = self.request.query_params.get("agent")
        if agent_id and user.role == "ADMIN":
            qs = qs.filter(agent_id=agent_id)

        statuses = self.request.query_params.getlist("status")

        if statuses:
            qs = qs.filter(status__in=[s.upper() for s in statuses])
        search = self.request.query_params.get("search")
        if search:
            qs = qs.filter(
                Q(customer__name__icontains=search)
                | Q(agent__user__username__icontains=search)
                | Q(id__icontains=search)
            ).distinct()

        return readable_orders(user, qs)

    @extend_schema(
        summary="Create an order (DRAFT)",
        responses={201: OrderSerializer, 400: None},
    )
    def create(self, request, *args, **kwargs):
        permitted = {"customer", "agent", "status", "expected_delivery_date", "preferred_transport", "notes"}
        if set(request.data) - permitted or request.data.get("status", "DRAFT") != "DRAFT":
            raise ValidationError("New orders must be drafts with only customer, agent and delivery details.")
        return super().create(request, *args, **kwargs)

    @action(detail=False, methods=["get", "patch"], url_path="offline-submission-policy",
            permission_classes=[IsAgentOrAdmin])
    def offline_submission_policy(self, request):
        context = actor_context(request.user).require()
        check_workspace(request, context)
        company = context.brand_id
        if request.method == "PATCH":
            if request.user.role != "ADMIN":
                raise PermissionDenied("Only administrators can edit offline order settings.")
            policy, _ = OfflineOrderPolicy.objects.select_for_update().get_or_create(company_id=company)
            update = OfflineOrderPolicySerializer(policy, data=request.data, partial=True)
            update.is_valid(raise_exception=True)
            if any(getattr(policy, key) != value for key, value in update.validated_data.items()):
                policy = update.save(revision=policy.revision + 1)
        else:
            policy = OfflineOrderPolicy.objects.filter(company_id=company).first() or OfflineOrderPolicy()
        return Response({"stock_policy": "adjust-stock-v1", **OfflineOrderPolicySerializer(policy).data},
                        headers={"Cache-Control": "private, no-store"})

    @action(detail=False, methods=["get"], url_path="unfulfilled-demand",
            permission_classes=[IsAgentOrAdmin])
    def unfulfilled_demand(self, request):
        context = actor_context(request.user).require()
        check_workspace(request, context)
        visible = readable_orders(request.user, tenant_orders(request.user)).filter(
            customer__in=authorized_customers(request.user),
            logs__action="ORDER_ADJUSTED",
        ).distinct()
        for field in ("customer", "agent"):
            if value := request.query_params.get(field):
                parsed = serializers.IntegerField(min_value=1, max_value=2**63 - 1).run_validation(value)
                visible = visible.filter(**{f"{field}_id": parsed})
        if customer_name := request.query_params.get("customer_name", "").strip():
            visible = visible.filter(customer__name__icontains=customer_name[:120])
        if agent_name := request.query_params.get("agent_name", "").strip():
            visible = visible.filter(agent__user__username__icontains=agent_name[:120])
        for param, comparison in (("from", "gte"), ("to", "lte")):
            if value := request.query_params.get(param):
                date = serializers.DateField().run_validation(value)
                visible = visible.filter(**{f"submitted_at__date__{comparison}": date})
        rows = LocalOrderSubmission.objects.filter(
            order_id__in=visible.order_by().values("pk"),
            reconciliation__has_key="adjustments",
        ).exclude(reconciliation__adjustments=[]).order_by("-pk").prefetch_related("demand_line_states")
        page = self.paginate_queryset(rows)
        orders = visible.filter(pk__in=[receipt.order_id for receipt in page]).select_related("customer")
        by_id = {order.pk: order for order in orders}
        return self.get_paginated_response([
            {"order_id": receipt.order_id, "customer_name": by_id[receipt.order_id].customer.name,
             "submitted_at": by_id[receipt.order_id].submitted_at, **receipt.reconciliation,
             "fulfilled_lines": [row.line for row in receipt.demand_line_states.all() if row.fulfilled_at]}
            for receipt in page if receipt.order_id in by_id
        ])

    @action(detail=True, methods=["get", "post"], url_path="demand-follow-up",
            permission_classes=[IsAgentOrAdmin])
    def demand_follow_up(self, request, pk=None):
        user = request.user
        context = actor_context(user).require()
        check_workspace(request, context)
        data = request.query_params if request.method == "GET" else request.data
        line_number = serializers.IntegerField(min_value=1).run_validation(data.get("line"))
        source = get_object_or_404(readable_orders(user, tenant_orders(user)).filter(
            customer__in=authorized_customers(user),
            logs__action="ORDER_ADJUSTED",
        ), pk=pk)
        receipts = LocalOrderSubmission.objects.filter(order_id=source.pk, reconciliation__has_key="adjustments")
        if request.method == "POST":
            receipts = receipts.select_for_update()
        receipt = get_object_or_404(receipts)
        adjustment = next((line for line in receipt.reconciliation["adjustments"]
                           if line["line"] == line_number and line["unfulfilled"] > 0), None)
        if adjustment is None:
            raise ValidationError({"line": "No unfulfilled quantity exists for this line."})
        state = receipt.demand_line_states.filter(line=line_number, fulfilled_at__isnull=False).first()
        if state is not None:
            if state.follow_up_id is None:
                return Response({"error": "This demand was already followed up."}, status=409)
            order = get_object_or_404(readable_orders(user, tenant_orders(user)), pk=state.follow_up_id)
            return Response({"order_id": order.pk, "already_created": True})
        if source.status in {"DRAFT", "CANCELLED"}:
            raise ValidationError({"order": "This order is no longer eligible for a follow-up."})
        variant = available_demand_variant(user, adjustment)
        if variant is None:
            raise ValidationError({"line": "This item is no longer available to you."})
        if request.method == "GET":
            return Response({
                "name": variant.item.name, "price": str(variant.item.price),
                "size_group": adjustment["size_group"], "quantity": adjustment["unfulfilled"],
                "available": available_demand_quantity(variant, adjustment["size_group"]),
            }, headers={"Cache-Control": "private, no-store"})
        serializer = LocalOrderSubmissionSerializer(data={
            "customer": source.customer_id, "operation": uuid4(),
            "items": [{
                "qr_code": variant.qr_code, "size_group": adjustment["size_group"],
                "quantity": adjustment["unfulfilled"], "expected_price": data.get("expected_price"),
            }],
        })
        serializer.is_valid(raise_exception=True)
        result = self._submit_local_order(user, context, serializer.validated_data)
        if result.status_code < 400:
            OrderDemandLineState.objects.update_or_create(
                receipt=receipt, line=line_number,
                defaults={"follow_up_id": result.data["order_id"], "fulfilled_at": timezone.now()},
            )
        return result

    @action(detail=False, methods=["post"], url_path="submit-local-draft", permission_classes=[IsAgentOrAdmin])
    def submit_local_draft(self, request):
        user = request.user
        if not user.brand_id:
            raise PermissionDenied("An authorized company is required.")
        context = actor_context(user).require()
        workspace = f"{user.brand_id}:{context.event_scope}"
        if request.headers.get("X-StockFlow-Workspace") != workspace:
            raise ValidationError({"workspace": "Refresh the order workspace before submitting."})

        serializer = LocalOrderSubmissionSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        return self._submit_local_order(user, context, serializer.validated_data)

    def _submit_local_order(self, user, context, draft):
        workspace = f"{user.brand_id}:{context.event_scope}"
        customer = get_object_or_404(authorized_customers(user), pk=draft["customer"])
        validate_customer_access(user, customer)
        digest = canonical_hash(draft)
        receipt, created = LocalOrderSubmission.objects.get_or_create(
            actor=user, operation=draft["operation"],
            defaults={"workspace": workspace, "payload_digest": digest},
        )
        if not created:
            if (receipt.workspace, receipt.payload_digest) != (workspace, digest):
                return Response({"error": "This submission reference has already been used."}, status=409)
            order = get_object_or_404(readable_orders(user, tenant_orders(user)), pk=receipt.order_id)
            return Response({"order_id": order.pk, **receipt.reconciliation})

        reconcile = draft.get("stock_policy") == "adjust-stock-v1"
        policy = None
        if reconcile:
            policy = OfflineOrderPolicy.objects.filter(company_id=user.brand_id).first() or OfflineOrderPolicy()
            if not policy.automatic_submission or draft.get("stock_policy_revision", 0) != policy.revision:
                return Response({"error": "The offline submission policy changed. Review the order before retrying.",
                                 "code": "order_policy_changed"}, status=409)
        agent = customer.agent if user.role == "ADMIN" else getattr(user, "agent", None)
        if not agent or not agent.is_active or not agent.user.is_active or agent.user.brand_id != user.brand_id:
            raise ValidationError({"customer": "Assign an active agent before submitting this order."})
        variants = ItemVariant.objects.filter(
            qr_code__in=[line["qr_code"] for line in draft["items"]],
            item__is_deleted=False, item__brand_id=user.brand_id,
        )
        if business := admin_business(user):
            variants = variants.filter(item__type=business)
        if user.role == "AGENT":
            variants = variants.filter(pk__in=AgentItem.objects.filter(agent=agent).values("variant_id"))
        # Acquire product locks in a common order before locking variants or sizes.
        # Shared-lane submissions for unrelated products can then proceed independently.
        locked_items = list(Item.objects.select_for_update().filter(
            pk__in=variants.order_by().values("item_id"),
        ).order_by("pk").values_list("pk", flat=True))
        available = {
            variant.qr_code: variant
            for variant in variants.filter(item_id__in=locked_items).select_related("item")
            .select_for_update(of=("self",)).order_by("pk")
        }
        order = Order.objects.create(
            customer=customer, agent=agent, created_by=user, dataset_id=customer.dataset_id,
            draft_workspace_revision=context.provenance,
        )
        order_type = None
        adjustments = []
        requested_value = confirmed_value = Decimal("0")
        requested_pieces = confirmed_pieces = 0
        for index, line in enumerate(draft["items"], start=1):
            variant = available.get(line["qr_code"])
            if not variant:
                raise ValidationError({"items": {index: "This item is no longer available to you."}})
            item = variant.item
            if line["expected_price"] != item.price:
                return Response({"error": "The item price changed.", "code": "order_price_changed", "line": index,
                                 "current_price": str(item.price)}, status=409)
            size_group = line["size_group"]
            if size_group not in SIZE_MAPPING.get(item.type, {}) or order_type not in (None, item.type):
                raise ValidationError({"items": {index: "This size or item type cannot be ordered together."}})
            order_type = item.type
            order_item = OrderItem(
                order=order, item=item, variant=variant, item_type=item.type, item_name=item.name,
                item_price=item.price, size_group=size_group, quantity=line["quantity"], stock_reserved=True,
            )
            if shortages := _stock_shortages(order_item):
                available_qty = min(entry["available"] for entry in shortages)
                if (policy is None or (available_qty > 0 and not policy.reduce_partial)
                        or (available_qty == 0 and not policy.remove_unavailable)):
                    return Response({"error": "There is insufficient stock.", "code": "order_stock_insufficient", "line": index,
                                     "out_of_stock_items": shortages}, status=409)
                order_item.quantity = available_qty
                adjustments.append({
                    "line": index, "product_id": item.pk, "variant_id": variant.pk,
                    "name": item.name, "size_group": size_group, "price": str(item.price),
                    "requested": line["quantity"], "confirmed": order_item.quantity,
                    "unfulfilled": line["quantity"] - order_item.quantity,
                    "reason": "insufficient_stock",
                })
            pieces = get_piece_count(size_group, item.type)
            requested_pieces += line["quantity"] * pieces
            confirmed_pieces += order_item.quantity * pieces
            requested_value += line["quantity"] * pieces * item.price
            confirmed_value += order_item.quantity * pieces * item.price
            if order_item.quantity:
                _deduct_stock_for_item(order_item)
                order_item.save()

        if not order.items.exists():
            return Response({"error": "None of the requested items are available.",
                             "code": "order_all_stock_unavailable"}, status=409)

        result = place_draft_order(order, draft, placed_by=user, source="local_draft",
                                  operation=draft["operation"])
        if result.status_code < 400:
            receipt.order_id = order.pk
            if reconcile:
                receipt.reconciliation = {
                    "stock_policy": draft["stock_policy"], "adjustments": adjustments,
                    "customer_id": customer.pk, "agent_id": agent.pk, "workspace": workspace,
                    "requested_pieces": requested_pieces, "confirmed_pieces": confirmed_pieces,
                    "requested_value": str(requested_value), "confirmed_value": str(confirmed_value),
                }
                result.data.update(receipt.reconciliation)
                if adjustments:
                    OrderLog.objects.create(
                        order=order, action="ORDER_ADJUSTED", performed_by=user,
                        details=receipt.reconciliation,
                    )
                if not adjustments or policy.adjustment_notifications:
                    transaction.on_commit(partial(
                        notify_user_safely, agent.user_id,
                        "Order submitted with adjustments" if adjustments else "Order submitted",
                        f"Order #{order.pk} was confirmed.",
                        data={"order_id": str(order.pk)}, commercial_notice=_order_notice(order),
                    ), robust=True)
            receipt.save(update_fields=["order_id", "reconciliation"])
        return result

    def retrieve(self, request, *args, **kwargs):
        retain = request.query_params.get("retain") == "1" and request.user.brand_id
        if retain:
            context = actor_context(request.user).require()
            check_workspace(request, context)
        order = self.get_object()
        user = request.user
        if (user.brand_id and order.status == "DRAFT" and order.submitted_at is None
                and _is_creator(user, order) and order.created_at < _draft_expiry_cutoff(user)):
            # A reconnect can reopen the cart directly without listing orders.
            # Run the same scoped cleanup against just this draft.
            try:
                with commercial_operation(user.brand_id, lane="orders"), defer_publication_changes(user.brand_id):
                    _reap_stale_drafts(user, order_id=order.pk)
            except CommercialMaintenance:
                return Response({"error": "Wait for the workspace update before reopening this draft."}, status=409)
            order = self.get_object()
        payload = self.get_serializer(order).data
        if request.user.role == "ADMIN" and order.status == "DISPATCHED":
            accounting_context = operating_context(self.commercial_brand(request))
            invoices = list(order.shipment_invoices.filter(dataset_id=order.dataset_id))
            payload["dispatch_invoices"] = [{"id": invoice.pk, "invoice_number": invoice.invoice_number} for invoice in invoices]
            if record := _stockflow_dispatch_record(order, accounting_context):
                try:
                    shipment, _ = _recorded_shipment(order, record, lock=False)
                    payload["can_prepare_dispatched_invoice"] = any(_remaining_invoice_pieces(shipment, invoices).values())
                except (KeyError, TypeError, ValidationError):
                    payload["can_prepare_dispatched_invoice"] = False
        if retain and order.status != "DRAFT" and (
            order.status != "DISPATCHED"
            or not order.dispatched_at
            or order.dispatched_at > timezone.now() - timedelta(days=30)
        ):
            detail = {key: payload[key] for key in (
                "id", "status", "created_at", "dispatched_at", "expected_delivery_date",
                "total_sets", "total_pieces", "preferred_transport", "transport_company",
                "lr_number", "split_from", "dispatch_history", "has_partial_dispatch_remainder",
                "dispatch_invoice_id", "dispatch_invoice_number", "dispatch_invoices",
            ) if key in payload}
            detail["customer_details"] = {key: payload["customer_details"][key] for key in ("id", "name")}
            if agent := payload.get("agent_details"):
                detail["agent_details"] = {key: agent[key] for key in ("id", "username")}
            detail["items"] = [{key: line[key] for key in (
                "id", "item", "variant", "item_name", "item_price", "variant_image",
                "variant_display_order", "size_group", "size", "quantity", "stock_reserved",
                "packed_quantity", "piece_count",
            ) if key in line} for line in payload["items"]]
            for field in ("preferred_transport", "transport_company"):
                transport = getattr(order, field)
                detail[f"{field}_name"] = transport.name if transport else None
            detail["history"] = list(order.logs.order_by("-created_at", "-pk").values("action", "created_at")[:25])
            check_workspace(request, actor_context(request.user).require())
            now = timezone.now()
            payload["retained_detail"] = {
                "workspace": f"{context.brand_id}:{context.event_scope}",
                "server_time": now,
                "authorized_until": now + timedelta(minutes=30 if request.user.role == "ADMIN" else 15),
                "order": detail,
            }
        return Response(payload)

    def perform_create(self, serializer):
        user = self.request.user
        context = operating_context(user.brand_id)

        if user.role == "ADMIN":
            agent = serializer.validated_data.get("agent")
            if agent is None:
                raise ValidationError(
                    {"agent": "An agent is required when an admin creates an order."}
                )
            if not agent.is_active:
                raise ValidationError(
                    {
                        "agent": (
                            "The selected agent is inactive and cannot be assigned orders."
                        )
                    }
                )
            if not agent.user.is_active:
                raise ValidationError(
                    {
                        "agent": (
                            "The selected agent's user account is inactive."
                        )
                    }
                )

            serializer.save(agent=agent, created_by=user, draft_workspace_revision=context.provenance)
            return

        serializer.save(agent=user.agent, created_by=user, draft_workspace_revision=context.provenance)

    def update(self, request, *args, **kwargs):
        visible = self.get_object()
        order = get_object_or_404(Order.objects.select_for_update(), pk=visible.pk)
        if "status" in request.data:
            next_status = request.data["status"]
            if (set(request.data) != {"status"} or order.status not in ("PENDING", "PACKED")
                    or next_status not in ("PENDING", "PACKED")):
                raise ValidationError("Only packing status can be changed here. Use the dedicated order action.")
            if order.status != next_status:
                order.status = next_status
                order.save(update_fields=["status"])
            return Response(self.get_serializer(order).data)

        if order.status == "DRAFT":
            if not _is_creator(request.user, order):
                raise PermissionDenied("You can only edit your own draft orders.")
        elif order.status == "EDITING":
            if denial := _edit_access_error(request.user, order):
                return denial
        else:
            return Response({"error": "Order details can only be saved in a draft or active edit."},
                            status=status.HTTP_409_CONFLICT)
        validate_customer_access(request.user, order.customer)
        if set(request.data) - set(DraftDeliverySerializer.Meta.fields):
            raise ValidationError("Only delivery details and notes can be saved here.")
        delivery = _delivery_fields(request.data)
        revision = delivery.pop("details_revision", None)
        if revision is not None and revision != order.details_revision:
            return Response({"error": "Order details have changed. Reload before saving.",
                             "details_revision": order.details_revision},
                            status=status.HTTP_409_CONFLICT)
        if delivery:
            for field, value in delivery.items():
                setattr(order, field, value)
            order.details_revision += 1
            order.save(update_fields=[*delivery, "details_revision"])
        return Response(self.get_serializer(order).data)

    def destroy(self, request, pk=None):
        pin_error = check_admin_pin(request)
        if pin_error:
            return pin_error
        visible = self.get_object()
        order = get_object_or_404(Order.objects.select_for_update(), pk=visible.pk)
        if order.status == "EDITING":
            for line in order.reservation_snapshot:
                sizes = SIZE_MAPPING[line["item_type"]][line["size_group"]]
                adjust_variant_stock(line["variant_id"], sizes, line["quantity"])
        elif order.status != "DISPATCHED":
            for order_item in order.items.select_related("item", "variant"):
                if order.status == "DRAFT":
                    _return_reserved_stock_for_item(order_item)
                else:
                    return_stock_for_item(order_item)
        transaction.on_commit(partial(
            logger.info, "Explicit order removal company=%s dataset=%s order=%s actor=%s status=%s",
            self.commercial_brand(request), order.dataset_id, order.pk, request.user.pk, order.status,
        ), robust=True)
        order.delete()
        return Response(status=status.HTTP_204_NO_CONTENT)

    @action(detail=True, methods=["get", "patch"], url_path="dispatch-sales-ledgers")
    def dispatch_sales_ledgers(self, request, pk=None):
        if request.user.role != "ADMIN":
            raise PermissionDenied("Only an administrator can select the dispatch accounting details.")
        order = self.get_object()
        context = getattr(self, "_commercial_locked", None) or operating_context(self.commercial_brand(request))
        options = dispatch_sales_ledger_options(context, order.customer_id)
        if request.method == "PATCH":
            ledger_id = request.data.get("sales_ledger_id")
            voucher_type_id = request.data.get("voucher_type_id")
            if type(ledger_id) is not int or not any(row["id"] == ledger_id for row in options["ledgers"]):
                raise ValidationError({"sales_ledger_id": "Select a current Sales ledger in this workspace."})
            if type(voucher_type_id) is not int or not any(
                row["id"] == voucher_type_id and row.get("selectable", True) for row in options["voucher_types"]
            ):
                raise ValidationError({"voucher_type_id": "Select a current Sales voucher type in this workspace."})
            TallyCustomerSalesLedger.objects.update_or_create(customer_id=order.customer_id,
                defaults={"ledger_id": ledger_id, "voucher_type_id": voucher_type_id})
            options["saved_ledger"] = next(row for row in options["ledgers"] if row["id"] == ledger_id)
            options["saved_voucher_type"] = next(row for row in options["voucher_types"] if row["id"] == voucher_type_id)
        if options.get("required") and options.get("voucher_classes_ready"):
            from apps.tally.company_onboarding import enabled
            from apps.tally.invoice_setup_verification import _preparation_only, available

            options["can_verify_invoice_setup"] = available(context)
            options["can_prepare_verified_dispatch"] = (
                options["can_verify_invoice_setup"] and enabled() and _preparation_only()
            )
        return Response({**options, "stockflow_only_available": stockflow_only_dispatch_available(context)})

    @action(detail=True, methods=["get", "post"], url_path="verify-tally-invoice-setup")
    def verify_tally_invoice_setup(self, request, pk=None):
        from apps.tally import invoice_setup_verification
        from apps.tally.sales_rules import order_selection, requested_rule_id

        if request.user.role != "ADMIN":
            raise PermissionDenied("Only an administrator can verify the invoice setup.")
        order = self.get_object()
        if request.method == "GET":
            from apps.business.commercial_views import check_workspace

            context = operating_context(self.commercial_brand(request))
            check_workspace(request, context)
            identifier = request.query_params.get("request", "")
            if not fullmatch(r"[1-9][0-9]{0,17}", identifier):
                raise ValidationError("Select the verification request to review.")
            outcome = invoice_setup_verification.read(order, context, int(identifier))
        else:
            if not isinstance(request.data, dict):
                raise ValidationError("Select a Sales voucher type, GST class and Sales ledger.")
            sales_rule_id = requested_rule_id(request.data)
            sales, voucher, voucher_class = order_selection(self._commercial_locked, order,
                                                            _dispatch_invoice_selections(request.data), rule_id=sales_rule_id)
            if not sales or not voucher:
                raise ValidationError("Select a Sales voucher type and Sales ledger.")
            if not voucher_class and not sales_rule_id:
                raise ValidationError("Select the GST class or a Sales rule configured without a class.")
            outcome = invoice_setup_verification.queue(order, self._commercial_locked, request.user,
                                                       sales, voucher, voucher_class, sales_rule_id=sales_rule_id)
        return Response(outcome, headers={"Cache-Control": "private, no-store"})

    @action(detail=True, methods=["get", "post"], url_path="prepare-dispatch-invoice")
    def prepare_dispatch_invoice(self, request, pk=None):
        from apps.tally import fleet, invoice_setup_verification
        from apps.tally.scheduling import WorkBlocked
        from apps.tally.sales_rules import order_selection, remember_rule, requested_rule_id

        if request.user.role != "ADMIN":
            raise PermissionDenied("Only an administrator can prepare an invoice for a shipment.")
        preview_only = request.method in ("GET", "HEAD")
        if preview_only:
            context = operating_context(self.commercial_brand(request))
            check_workspace(request, context)
        else:
            context = self._commercial_locked
        order = self.get_object()
        if not preview_only:
            root = order
            while root.split_from_id:
                root = root.split_from
            # Use the same order lock for every invoice and for sequence allocation on split shipments.
            locked_root = Order.objects.select_for_update().get(pk=root.pk)
            order = locked_root if order.pk == root.pk else Order.objects.select_for_update().get(pk=order.pk)
        record = _stockflow_dispatch_record(order, context)
        if record is None:
            raise ValidationError("This order has no eligible dispatch in the active Tally workspace.")
        company = operational_connections(context.brand_id, context=context).first()
        state = fleet.state_for(company) if company else None
        if TallyInvoiceSyncJob.objects.filter(order_id=order.pk, invoice__isnull=True).exists():
            raise ValidationError("Review the original Tally invoice job before preparing another invoice.")
        if preview_only:
            selection = {}
            for key in ("sales_ledger_id", "voucher_type_id", "voucher_class", "sales_rule_id"):
                if (value := request.query_params.get(key)) is not None:
                    selection[key] = int(value) if key in ("sales_ledger_id", "voucher_type_id") and fullmatch(r"[0-9]{1,19}", value) else value
        elif not isinstance(request.data, dict):
            raise ValidationError("Select a Sales voucher type and Sales ledger.")
        else:
            selection = request.data
        quantities = _shipment_invoice_quantities(request.query_params if preview_only else selection, query=preview_only)
        digest = None if preview_only else request.data.get("preview_digest")
        if not preview_only and (quantities is not None or selection.get("sales_rule_id") is not None) and (
            not isinstance(digest, str) or not fullmatch(r"[0-9a-f]{64}", digest)
        ):
            raise ValidationError("Refresh the invoice preview before preparing this invoice.")
        invoices = list(order.shipment_invoices.filter(dataset_id=context.dataset_id))
        if digest and (previous := order.shipment_invoices.filter(dataset_id=context.dataset_id,
            audit_events__action="INVOICE_GENERATED", audit_events__details__preview_digest=digest).first()):
            if quantities is None or _invoiced_pieces(previous.item_snapshot) == {k: v for k, v in quantities.items() if v}:
                return Response({"invoice_id": previous.pk, "invoice_number": previous.invoice_number})

        shipment, subtotal = _recorded_shipment(order, record, lock=not preview_only)
        remaining = _remaining_invoice_pieces(shipment, invoices)
        if quantities is None and invoices and not any(remaining.values()):
            return Response({"invoice_id": invoices[-1].pk, "invoice_number": invoices[-1].invoice_number})
        if not preview_only and company and company.sales_rules is not None and (
            not isinstance(digest, str) or not fullmatch(r"[0-9a-f]{64}", digest)
        ):
            raise ValidationError("Refresh the invoice preview before preparing this invoice.")
        if state and state.pause.get("purpose") == "RETIREMENT":
            raise WorkBlocked("Company switching is in progress. Reopen the order after the workspace is active.")
        selected_pieces = remaining if quantities is None else quantities
        if any(key not in remaining or count > remaining[key] for key, count in selected_pieces.items()):
            if not preview_only:
                return Response({"detail": "Invoice quantities exceed the remaining shipped pieces. Refresh and retry."}, status=409)
            raise ValidationError({"quantities": "Invoice quantities exceed the remaining shipped pieces."})
        if not preview_only and not any(selected_pieces.values()):
            raise ValidationError({"quantities": "Select at least one piece to prepare an invoice."})

        quantity_rows = [
            {"order_item_id": key, "item_name": line["item_name"], "item_price": line["item_price"],
             "remaining_quantity": remaining[key], "quantity_pieces": selected_pieces.get(key, 0)}
            for line in shipment if remaining[key := line["order_item_id"]]
        ]
        pieces_mode = quantities is not None or bool(invoices)
        if pieces_mode:
            shipment = [
                {**line, "quantity": pieces, "piece_count": 1, "quantity_is_pieces": True,
                 "line_total": str(Decimal(line["item_price"]) * pieces)}
                for line in shipment if (pieces := selected_pieces.get(line["order_item_id"], 0))
            ]
            subtotal = sum((Decimal(line["line_total"]) for line in shipment), Decimal("0.00"))
        sales_rule_id = requested_rule_id(selection)
        sales_ledger, voucher_type, voucher_class = _dispatch_invoice_selections(selection)
        sales_issue = None
        try:
            sales_ledger, voucher_type, voucher_class = order_selection(context, order, (sales_ledger, voucher_type, voucher_class), rule_id=sales_rule_id)
        except ValidationError as error:
            if not preview_only:
                raise
            sales_issue = str(error.detail[0])
            sales_ledger, voucher_type, voucher_class = None, None, None
        if not preview_only and (sales_ledger is None or voucher_type is None):
            raise ValidationError("Select a Sales voucher type and Sales ledger.")
        shipped_sets = {line["order_item_id"]: line["quantity"] for line in shipment}
        publication = master_publication_id(context)
        readiness = {"ready": False, "blocking": []}
        if shipment and sales_ledger and voucher_type:
            readiness = dispatch_accounting_readiness(
                context, order.pk, shipped_sets, freshness=dispatch_freshness_policy(context),
                dispatched_at=order.dispatched_at, invoice_created_at=timezone.now(), sales_ledger_id=sales_ledger,
                voucher_type_id=voucher_type, voucher_class=voucher_class, apply_sales_rules=True,
                quantities_in_pieces=pieces_mode, sales_rule_id=sales_rule_id,
            )
        selected = (sales_ledger, voucher_type, voucher_class)
        prepared = None
        sealed_issue = sales_issue
        if shipment and sales_ledger and voucher_type and not readiness["ready"]:
            try:
                prepared = invoice_setup_verification.shipment_preparation_snapshot(
                    order, context, shipment, subtotal, selected, lock=not preview_only, allow_saved_setup=True, sales_rule_id=sales_rule_id,
                )
            except (WorkBlocked, ValidationError) as error:
                if not preview_only:
                    raise
                sealed_issue = str(error.detail[0]) if isinstance(error, ValidationError) else str(error.detail)
        snapshot = readiness.get("invoice_snapshot") or (prepared[0] if prepared else None)
        if master_publication_id(context) != publication:
            return Response({"detail": "Accounting evidence changed. Refresh and retry."}, status=409)
        if preview_only:
            return self._shipment_preparation_preview(
                order, context, shipment, subtotal, selected, readiness, snapshot, sealed_issue,
                company=company, review_only=bool(prepared), quantity_rows=quantity_rows, remaining=remaining, sales_rule_id=sales_rule_id,
            )
        if "preview_digest" in request.data and (snapshot is None or request.data["preview_digest"] !=
                                                 _preparation_digest(order, context, selected, snapshot, remaining)):
            return Response({"detail": "Invoice evidence or amounts changed. Refresh the preview before preparing."}, status=409)
        if prepared:
            invoice = invoice_setup_verification.prepared_shipment(
                order, context, shipment, subtotal, selected, prepared=prepared, preparation_digest=digest,
            )
        elif not readiness["ready"]:
            response = _readiness_blocker_response(readiness)
            response.data["shipment_preview"] = {
                "order_id": order.pk,
                "subtotal": str(subtotal),
                "lines": [{key: line[key] for key in ("item_name", "quantity", "piece_count", "line_total")}
                          for line in shipment],
            }
            verified = invoice_setup_verification.shipment_invoice_preview(
                order, context, readiness, shipment, subtotal, sales_ledger, voucher_type, voucher_class, sales_rule_id=sales_rule_id,
            )
            if verified:
                response.data["shipment_preview"]["invoice"] = verified
            return response
        else:
            if not snapshot.get("sales_rule"):
                readiness.update(remember_sales_ledger=True, remember_voucher_type=True)
            invoice = create_dispatch_invoice(order, order.dispatched_at, shipped_sets, readiness,
                                              quantities_in_pieces=pieces_mode, preparation_digest=digest)
        if sales_rule_id is not None and (rule := snapshot.get("sales_rule")):
            remember_rule(company, order.customer, rule)
        return Response({"invoice_id": invoice.pk, "invoice_number": invoice.invoice_number}, status=201)

    def _shipment_preparation_preview(self, order, context, shipment, subtotal, selection, readiness, snapshot,
                                      sealed_issue, *, company, review_only, quantity_rows, remaining, sales_rule_id=None):
        from apps.tally import fleet, invoice_setup_verification

        sales_id, voucher_id, class_name = selection
        options = dispatch_sales_ledger_options(context, order.customer_id, rule_id=sales_rule_id)
        config = (company.accounting_config or {}) if company else {}
        if options.get("sales_rule"):
            config = (snapshot or {}).get("accounting_config") or readiness.get("accounting_config") or {
                **config, "invoice_representation": options["sales_rule"].get("invoice_representation"),
            }
        supplier = resolve_supplier_registration(company, config) if company else {}
        connection_hold, _ = fleet.invoice_connection_hold(company) if company else (None, None)
        online = bool(company and not connection_hold)
        voucher = next((row for row in options["voucher_types"] if row["id"] == voucher_id), {})
        ledger = next((row for row in options["ledgers"] if row["id"] == sales_id), {})
        classes = voucher.get("classes", [])
        class_option = next((row for row in classes if row["name"] == class_name), {})
        class_required = bool(options.get("voucher_classes_ready") and classes)
        live = None
        if shipment and snapshot is None and class_required and class_option and sales_id and voucher_id:
            live = invoice_setup_verification.shipment_invoice_preview(
                order, context, readiness, shipment, subtotal, *selection, sales_rule_id=sales_rule_id,
            )
        class_check = None
        if class_name:
            if not class_required or not voucher.get("selectable", True) or not class_option:
                class_check = {"status": "UNSUPPORTED", "message": "Select a class supported by this voucher type and invoice format."}
            elif ledger and class_option.get("sales_ledger") and class_option["sales_ledger"] != ledger["name"]:
                class_check = {"status": "CONFLICT", "message": f'Select {class_option["sales_ledger"]}, the Sales ledger assigned to this class.'}
            elif snapshot is not None or live or (not options.get("company_sales_rules") and class_option.get("selectable", True) and
                                                   class_option.get("sales_ledger") == ledger.get("name")):
                class_check = {"status": "VERIFIED", "message": ("Verified for this shipment review." if review_only else
                               "The voucher class and its ledger allocations are verified.")}
            elif company and sales_id and voucher_id:
                class_check = invoice_setup_verification.refresh_status(order, context, company, selection, online=online, sales_rule_id=sales_rule_id)
            else:
                class_check = {"status": "REQUIRED", "message": "Select the Sales ledger assigned to this class."}
        elif class_required:
            class_check = {"status": "REQUIRED", "message": "Select the GST class for this voucher type."}
        elif shipment and company and sales_id and voucher_id and (rule := options.get("sales_rule")):
            class_check = ({"status": "VERIFIED", "message": "Verified for this shipment review."}
                           if snapshot is not None else invoice_setup_verification.refresh_status(
                               order, context, company, selection, online=online, sales_rule_id=rule["id"],
                           ))
        if (class_check and class_check["status"] == "VERIFIED" and snapshot is None and live is None
                and company and any(issue["code"] in {"verification_missing", "verification_stale"}
                                    and issue.get("evidence") in {"master_sync", "stock_master"}
                                    for issue in readiness["blocking"])):
            refresh = invoice_setup_verification.refresh_status(order, context, company, selection, online=online, sales_rule_id=sales_rule_id)
            if refresh.get("can_refresh") or refresh["status"] == "OFFLINE":
                class_check = refresh
        blockers = [] if snapshot else _readiness_blocker_response(readiness).data["blocking"]
        if sealed_issue:
            blockers.insert(0, {"message": sealed_issue})
        stock_names = {
            line["order_item_id"]: line["tally_stock_item_name"]
            for line in readiness.get("lines", [])
            if line.get("stock_mapping_status") == "VERIFIED" and line.get("tally_stock_item_name")
        }
        if snapshot:
            stock_names.update({
                line["order_item_id"]: line["tally_stock_item_name"]
                for group in snapshot["grouped_lines"] for line in group["original_items"]
                if line.get("stock_mapping_status") == "VERIFIED" and line.get("tally_stock_item_name")
            })
        elif live:
            stock_names.update({line["order_item_id"]: live["item"] for line in shipment})
        registration = supplier.get("state") if supplier.get("gstin") else None
        options["configured_voucher_class"] = config.get("voucher_class")
        result = {
            "order_id": order.pk, "shipment": f"#{order.pk}",
            "dispatched_date": timezone.localdate(order.dispatched_at).isoformat(),
            "customer": order.customer.name, "gst_registration_type": order.customer.gst_registration_type,
            "customer_state": order.customer.state, "company": company.name if company else None,
            "connector_online": online, "connection_hold": connection_hold, "options": options, "class_check": class_check,
            "invoice_format": config.get("invoice_representation") or config.get("voucher_mode"),
            "gst_registration": registration,
            "import_preference": ("AUTOMATIC" if company.auto_invoice_sync_enabled else "MANUAL")
                                 if company and config.get("sync_intent") == "OPTIONAL" else None,
            "ready": snapshot is not None,
            "review_only": review_only,
            "blockers": blockers,
            "subtotal": str(subtotal),
            "invoiceable_items": [
                {**row, "tally_stock_item_name": stock_names.get(row["order_item_id"], "")}
                for row in quantity_rows
            ],
            "shipment_items": [{field: line[field] for field in ("item_name", "quantity", "piece_count", "item_price", "line_total")}
                               for line in shipment],
        }
        if snapshot:
            result.update(invoice=_invoice_preparation_totals(snapshot),
                          preview_digest=_preparation_digest(order, context, selection, snapshot, remaining))
        elif live:
            result["invoice"] = {
                "invoice_date": live["date"], "subtotal": str(subtotal), "taxable": str(subtotal),
                "discount": "0.00", "tax": live["tax"], "total": live["total"], "taxes": live["taxes"],
                "lines": [{**row, "tally_stock_item_name": live["item"], "unit": live["unit"], "hsn": live["hsn"],
                           "gst_rate": live["gst_rate"], "sales_ledger": live["sales_ledger"]} for row in live["lines"]],
            }
        return Response(result, headers={"Cache-Control": "private, no-store"})

    @extend_schema(summary="Dispatch all or part of a PENDING/PACKED order")
    @action(detail=True, methods=["post"], url_path="dispatch")
    def dispatch_order(self, request, pk=None):
        from apps.tally.invoice_setup_verification import prepared_shipment, shipment_preparation_snapshot
        from apps.tally.sales_rules import order_selection, requested_rule_id

        if request.user.role != "ADMIN":
            return Response({"error": "Only Admin can dispatch orders."}, status=403)
        order = self.get_object()
        dispatch_type = request.data.get("dispatch_type", "full")
        if dispatch_type not in ("full", "partial"):
            return Response(
                {"error": "dispatch_type must be 'full' or 'partial'"},
                status=status.HTTP_400_BAD_REQUEST,
            )
        transport_company = _active_transport(request.data.get("transport_company"), "transport_company")
        lr_number = request.data.get("lr_number", "")
        stockflow_only = request.data.get("stockflow_only", False)
        sales_rule_id = requested_rule_id(request.data)
        requested_sales_ledger, requested_voucher_type, voucher_class = _dispatch_invoice_selections(request.data)
        if type(stockflow_only) is not bool or (stockflow_only and any(
            value is not None for value in (requested_sales_ledger, requested_voucher_type, voucher_class, sales_rule_id)
        )):
            raise ValidationError({"stockflow_only": "Confirm StockFlow-only dispatch with no invoice selections."})
        with transaction.atomic():
            order = Order.objects.select_related("customer", "agent").select_for_update(of=("self",)).get(pk=order.pk)
            if order.status not in ["PENDING", "PACKED"]:
                return Response(
                    {"error": "Only PENDING or PACKED orders can be dispatched"},
                    status=status.HTTP_400_BAD_REQUEST,
                )

            item_quantities = []
            for order_item in order.items.select_related("item", "variant"):
                piece_count = get_piece_count(
                    order_item.size_group, order_item.item_type or "gents"
                )
                if not 0 <= (order_item.packed_quantity or 0) <= order_item.quantity * piece_count:
                    return Response({"error": "Packed quantity exceeds ordered pieces."}, status=400)
                packed_sets = min(
                    order_item.quantity,
                    (order_item.packed_quantity or 0) // max(piece_count, 1),
                )
                item_quantities.append((order_item, packed_sets))

            if not any(packed_sets > 0 for _, packed_sets in item_quantities):
                return Response({"error": "There are no fully packed sets to dispatch."}, status=400)

            selected_sets = {
                item.pk: packed_sets for item, packed_sets in item_quantities if packed_sets > 0
            }
            context = getattr(self, "_commercial_locked", None) or operating_context(
                self.commercial_brand(request)
            )
            invoice_fields = {"stockflow_only": True} if stockflow_only else {}
            shipment = {}
            prepared = None

            def prepare_invoice():
                if prepared:
                    return prepared_shipment(order, context, shipment_lines, shipment_subtotal, selection, prepared=prepared)
                invoice = create_dispatch_invoice(
                    order, order.dispatched_at, selected_sets, readiness,
                    order_items=(item for item, packed_sets in item_quantities if packed_sets),
                )
                _maybe_auto_approve(invoice, readiness)
                return invoice

            if stockflow_only:
                if not stockflow_only_dispatch_available(context):
                    raise PermissionDenied("StockFlow-only dispatch is unavailable for this workspace.")
                shipment["shipment_items"] = dispatch_invoice_items(
                    (item, selected_sets[item.pk]) for item, _ in sorted(item_quantities, key=lambda row: row[0].pk)
                    if item.pk in selected_sets
                )[0]
            else:
                publication = master_publication_id(context) if context.mode == "TALLY" else None
                supplied = requested_sales_ledger, requested_voucher_type, voucher_class
                technical = operational_connections(context.brand_id, context=context).first() if context.mode == "TALLY" else None
                uses_rules = technical is not None and technical.sales_rules is not None
                saved_sales_ledger, saved_voucher_type = (remembered_dispatch_masters(order.customer_id)
                    if context.mode == "TALLY" and not context.legacy and not uses_rules else (None, None))
                if sales_rule_id is not None and not uses_rules:
                    raise ValidationError("The chosen Sales rule is outside this workspace.")
                selection = order_selection(context, order, supplied, connection=technical, rule_id=sales_rule_id) if uses_rules else (
                    requested_sales_ledger or saved_sales_ledger, requested_voucher_type or saved_voucher_type, voucher_class)
                readiness = dispatch_accounting_readiness(context, order.pk, selected_sets,
                    freshness=dispatch_freshness_policy(context), sales_ledger_id=selection[0],
                    voucher_type_id=selection[1], voucher_class=selection[2], apply_sales_rules=uses_rules, sales_rule_id=sales_rule_id)
                if not readiness["ready"] and all(selection):
                    shipment_lines, shipment_subtotal = dispatch_invoice_items(
                        (item, packed) for item, packed in sorted(item_quantities, key=lambda row: row[0].pk) if packed
                    )
                    prepared = shipment_preparation_snapshot(order, context, shipment_lines, shipment_subtotal,
                                                             selection, lock=True, sales_rule_id=sales_rule_id)
                if context.mode == "TALLY" and master_publication_id(context) != publication:
                    return Response({
                        "code": "accounting_evidence_changed",
                        "detail": "Accounting evidence was published during dispatch. Refresh and retry.",
                    }, status=409)
                if not readiness["ready"] and not prepared:
                    return _readiness_blocker_response(readiness)
                readiness["remember_sales_ledger"] = (not uses_rules and requested_sales_ledger is not None
                                                      and requested_sales_ledger != saved_sales_ledger)
                readiness["remember_voucher_type"] = (not uses_rules and requested_voucher_type is not None
                                                      and requested_voucher_type != saved_voucher_type)

            if dispatch_type == "partial":
                packed_lines = [
                    (item, packed_sets)
                    for item, packed_sets in item_quantities
                    if packed_sets > 0
                ]
                if not packed_lines:
                    return Response(
                        {"error": "There are no fully packed sets to dispatch."},
                        status=status.HTTP_400_BAD_REQUEST,
                    )
                if all(
                    item.quantity == packed_sets
                    for item, packed_sets in item_quantities
                ):
                    return Response(
                        {"error": "All items are packed; use full dispatch."},
                        status=status.HTTP_400_BAD_REQUEST,
                    )

                now = timezone.now()
                pending_order = Order.objects.create(
                    customer=order.customer,
                    dataset_id=order.dataset_id,
                    agent=order.agent,
                    created_by_id=order.created_by_id,
                    split_from=order,
                    status="PENDING",
                    expected_delivery_date=order.expected_delivery_date,
                    preferred_transport_id=order.preferred_transport_id,
                    notes=order.notes,
                )
                # The remainder is still the same customer order, so keep its
                # original order date instead of using the split timestamp.
                Order.objects.filter(pk=pending_order.pk).update(
                    created_at=order.created_at
                )

                shipped_details = []
                for order_item, packed_sets in item_quantities:
                    piece_count = get_piece_count(
                        order_item.size_group, order_item.item_type or "gents"
                    )
                    if packed_sets:
                        shipped_details.append(
                            {
                                "order_item_id": order_item.id,
                                "item_name": order_item.item_name,
                                "quantity": packed_sets,
                            }
                        )

                    remaining_sets = order_item.quantity - packed_sets
                    if remaining_sets:
                        OrderItem.objects.create(
                            order=pending_order,
                            item=order_item.item,
                            variant=order_item.variant,
                            size_group=order_item.size_group,
                            item_type=order_item.item_type,
                            item_name=order_item.item_name,
                            item_price=order_item.item_price,
                            variant_image=order_item.variant_image,
                            size=order_item.size,
                            quantity=remaining_sets,
                            packed_quantity=max(
                                0,
                                (order_item.packed_quantity or 0)
                                - packed_sets * piece_count,
                            ),
                            stock_reserved=True,
                        )
                    order_item.quantity = packed_sets
                    order_item.packed_quantity = packed_sets * piece_count
                    order_item.stock_reserved = True
                    if packed_sets:
                        order_item.save(
                            update_fields=[
                                "quantity",
                                "packed_quantity",
                                "stock_reserved",
                            ]
                        )
                    else:
                        order_item.delete()

                order.status = "DISPATCHED"
                order.dispatched_at = now
                if transport_company is not None:
                    order.transport_company = transport_company
                if lr_number:
                    order.lr_number = lr_number
                order.save()

                OrderLog.objects.create(
                    order=order,
                    action="PARTIAL_DISPATCH",
                    details={
                        "remaining_order_id": pending_order.id,
                        "items": shipped_details,
                    },
                    performed_by=request.user,
                )
                OrderLog.objects.create(
                    order=order,
                    action="DISPATCHED",
                    details={
                        "partial": True,
                        "remaining_order_id": pending_order.id,
                        "packed_items": len(packed_lines),
                        "total_items": len(packed_lines),
                        **invoice_fields,
                        **shipment,
                    },
                    performed_by=request.user,
                )
                OrderLog.objects.create(
                    order=pending_order,
                    action="PARTIAL_DISPATCH",
                    details={"dispatched_order_id": order.id},
                    performed_by=request.user,
                )
                if not stockflow_only:
                    dispatch_invoice = prepare_invoice()
                    invoice_fields = {"invoice_id": dispatch_invoice.id, "invoice_number": dispatch_invoice.invoice_number}
                UserViewedOrder.objects.filter(order=order).delete()
                result = {
                    "message": "Packed items dispatched successfully",
                    "dispatch_type": "partial",
                    "dispatched_order_id": order.id,
                    "remaining_order_id": pending_order.id,
                    **invoice_fields,
                }
                agent_user_id = order.agent.user_id if order.agent else None
                if agent_user_id:
                    transaction.on_commit(
                        partial(
                            notify_user_safely,
                            agent_user_id,
                            "Order Partially Dispatched",
                            f"Packed items from {order.customer.name if order.customer else 'Customer'}'s order have been dispatched. "
                            f"The remaining items are on order #{pending_order.id}.",
                            data={
                                "type": "order_status",
                                "order_id": str(order.id),
                                "remaining_order_id": str(pending_order.id),
                                "customer_name": order.customer.name if order.customer else "Customer",
                            },
                            commercial_notice=_order_notice(order),
                        ),
                        robust=True,
                    )
                return Response(result)

            for order_item, packed_sets in item_quantities:
                if order_item.item is None or order_item.item.is_deleted:
                    continue
                unpacked_sets = order_item.quantity - packed_sets
                if unpacked_sets > 0:
                    item_type = order_item.item.type
                    required_sizes = SIZE_MAPPING[item_type][order_item.size_group]
                    adjust_variant_stock(order_item.variant_id, required_sizes, unpacked_sets)

            OrderLog.objects.create(
                order=order,
                action="DISPATCHED",
                details={
                    "packed_items": sum(
                        1 for _, packed_sets in item_quantities if packed_sets > 0
                    ),
                    "total_items": len(item_quantities),
                    **invoice_fields,
                    **shipment,
                },
                performed_by=request.user,
            )

            order.status = "DISPATCHED"
            order.dispatched_at = timezone.now()

            if transport_company is not None:
                order.transport_company = transport_company

            if lr_number:
                order.lr_number = lr_number

            order.save()

            # Remove viewed entries for non-pending/packed orders
            UserViewedOrder.objects.filter(order=order).delete()
            if not stockflow_only:
                dispatch_invoice = prepare_invoice()
                invoice_fields = {"invoice_id": dispatch_invoice.id, "invoice_number": dispatch_invoice.invoice_number}

        agent_user_id = order.agent.user_id if order.agent else None
        if agent_user_id:
            transaction.on_commit(
                partial(
                    notify_user_safely,
                    agent_user_id,
                    "Order Dispatched",
                    f"Order for {order.customer.name if order.customer else 'Customer'} has been dispatched",
                    data={"type": "order_status", "order_id": str(order.id), "customer_name": order.customer.name if order.customer else "Customer"},
                    commercial_notice=_order_notice(order),
                ),
                robust=True,
            )
        return Response({
            "message": "Order dispatched successfully",
            "dispatch_type": "full",
            **invoice_fields,
        })

    @extend_schema(summary="Cancel an in-progress order edit")
    @action(detail=True, methods=["post"], url_path="cancel-edit")
    @transaction.atomic
    def cancel_edit(self, request, pk=None):
        initial = self.get_object()
        order = get_object_or_404(Order.objects.select_for_update(), pk=initial.pk)

        denied = _edit_access_error(request.user, order)
        if denied:
            return denied

        if order.status != "EDITING" or order.editing_started_at != initial.editing_started_at:
            return Response(
                {"error": "Order is not in editing mode"},
                status=status.HTTP_400_BAD_REQUEST,
            )

        _restore_edit_snapshot(order)

        OrderLog.objects.create(
            order=order,
            action="EDIT_CANCELLED",
            details={},
            performed_by=request.user,
        )

        return Response(
            {
                "message": "Edit cancelled",
                "order_id": order.id,
                "status": order.status,
            }
        )

    @extend_schema(summary="List order IDs viewed by the current user")
    @action(detail=False, methods=["get"], url_path="my-viewed-ids")
    def my_viewed_ids(self, request):
        """Return list of order IDs the current user has viewed."""
        orders = self.get_queryset().filter(status__in=("PENDING", "PACKED"))
        viewed = UserViewedOrder.objects.filter(user=request.user, order__in=orders).values_list(
            "order_id", flat=True
        )
        return Response(list(viewed))

    @extend_schema(summary="Mark an order as viewed by the current user")
    @action(detail=True, methods=["post"], url_path="mark-viewed")
    def mark_viewed(self, request, pk=None):
        """Mark order as viewed by current user (only for PENDING/PACKED orders)."""
        order = self.get_object()
        brand = request.user.brand_id or order.customer.company_id or 0
        with transaction.atomic(), defer_publication_changes(brand):
            if order.status in ["PENDING", "PACKED"]:
                _, changed = UserViewedOrder.objects.get_or_create(user=request.user, order=order)
            else:
                changed, _ = UserViewedOrder.objects.filter(user=request.user, order=order).delete()
            if changed:
                record_change(brand, "order_read", 0, "updated", f"user:{request.user.pk}", dataset_id=order.dataset_id)
        return Response({"message": "Viewed status updated"})

    @extend_schema(summary="List lightweight {id, status} pairs for the current user")
    @action(detail=False, methods=["get"], url_path="order-ids")
    def order_ids(self, request):
        """Return lightweight list of {id, status} for all orders (for unread count)."""
        user = request.user
        qs = tenant_orders(user)

        if user.role == "ADMIN":
            biz = admin_business(user)
            if biz:
                qs = qs.filter(items__item_type=biz).distinct()
            # Admin clients hide DRAFTs entirely, so omit them here too to
            # keep badge/"All" counts consistent with the visible list.
            qs = qs.exclude(status="DRAFT")
        else:
            qs = qs.filter(agent__user=user)

        qs = _exclude_partial_dispatch_bundles(qs)

        qs = qs.values_list("id", "status")
        return Response([{"id": oid, "status": stat} for oid, stat in qs])

    @extend_schema(summary="List dispatched orders archived after 30 days")
    @action(detail=False, methods=["get"], url_path="archived")
    def get_archived(self, request):
        from datetime import timedelta

        from django.utils import timezone

        cutoff = timezone.now() - timedelta(days=30)
        user = request.user

        qs = (
            Order.objects.prefetch_related("items__variant", "items__item")
            .filter(
                status="DISPATCHED",
                dispatched_at__isnull=False,
                dispatched_at__lte=cutoff,
            )
            .order_by("-dispatched_at")
        )
        qs = _exclude_partial_dispatch_bundles(tenant_orders(user, qs))

        if user.role == "ADMIN":
            biz = admin_business(user)
            if biz:
                qs = qs.filter(items__item_type=biz).distinct()
        else:
            qs = qs.filter(agent__user=user)

        page = self.paginate_queryset(qs)
        if page is not None:
            serializer = self.get_serializer(page, many=True)
            return self.get_paginated_response(serializer.data)

        serializer = self.get_serializer(qs, many=True)
        return Response(serializer.data)

    @extend_schema(
        summary="List abandoned agent DRAFT orders from the last 30 minutes"
    )
    @action(
        detail=False,
        methods=["get"],
        url_path="admin-drafts",
        permission_classes=[IsAdmin],
    )
    def admin_drafts(self, request):
        """Agent-owned, non-empty drafts still inside the 30-minute window.

        Deliberately does not call ``_reap_stale_drafts``: browsing this list
        must never change when a draft gets deleted.
        """
        cutoff = timezone.now() - timedelta(minutes=30)
        qs = (
            Order.objects.filter(
                status="DRAFT",
                agent__isnull=False,
                created_at__gte=cutoff,
            )
            .filter(Q(created_by__isnull=True) | Q(created_by__role="AGENT"))
            .filter(items__isnull=False)
            .select_related("agent__user", "customer", "created_by")
            .prefetch_related("items")
            .order_by("created_at")
        )

        qs = tenant_orders(request.user, qs)
        biz = admin_business(request.user)
        if biz:
            qs = qs.filter(items__item_type=biz).distinct()

        page = self.paginate_queryset(qs)
        serializer = AdminDraftOrderSerializer(
            page, many=True, context={"request": request}
        )
        if page is not None:
            return self.get_paginated_response(serializer.data)

        return Response(serializer.data)


class AddOrderItemView(OrderCommercialWriteMixin, APIView):
    permission_classes = [IsAgentOrAdmin]
    concurrent_order_actions = ("POST",)

    @extend_schema(
        summary="Add an item to a DRAFT/EDITING/PENDING order",
        request=AddOrderItemSerializer,
        responses={201: None, 400: None, 403: None},
    )
    def post(self, request, order_id):

        serializer = AddOrderItemSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)

        order = get_object_or_404(tenant_orders(request.user), id=order_id)

        # Admins may add items to a draft order they created themselves or to
        # an order currently being edited (started via start-edit).
        if request.user.role == "ADMIN":
            is_own_draft = order.status == "DRAFT" and _is_creator(
                request.user, order
            )
            is_active_edit = order.status == "EDITING"
            if not (is_own_draft or is_active_edit):
                return Response(
                    {
                        "error": "An admin can only add items to a draft order they created or to an order being edited"
                    },
                    status=status.HTTP_403_FORBIDDEN,
                )
            if is_active_edit:
                denied = _edit_access_error(request.user, order)
                if denied:
                    return denied

        if order.status not in ("DRAFT", "EDITING", "PENDING"):
            return Response(
                {"error": "Items can only be added to DRAFT or EDITING orders"},
                status=status.HTTP_400_BAD_REQUEST,
            )

        if order.status == "DRAFT" and not _is_creator(request.user, order):
            return Response(
                {"error": "You can only add items to your own draft orders"},
                status=status.HTTP_403_FORBIDDEN,
            )

        item = serializer.validated_data["item"]
        variant = serializer.validated_data["variant"]
        qty = serializer.validated_data["quantity"]
        size_group = serializer.validated_data["size_group"]

        if item.brand_id != self.commercial_brand(request):
            raise ValidationError({"qr_code": "This item is outside your company."})

        # D1: admins can build their own drafts without item assignments.
        if request.user.role == "AGENT" and not AgentItem.objects.filter(
            agent=request.user.agent, variant__item=item, variant=variant
        ).exists():
            return Response(
                {
                    "error": "This item is not assigned to you. Please contact admin for assignment."
                },
                status=status.HTTP_400_BAD_REQUEST,
            )

        existing = order.items.first()
        if existing and existing.item_type != item.type:
            return Response(
                {"error": f"Order can only contain items of {existing.item_type} type"},
                status=status.HTTP_400_BAD_REQUEST,
            )

        item_type = item.type

        if size_group not in SIZE_MAPPING[item_type]:
            return Response(
                {"error": "Invalid size group"}, status=status.HTTP_400_BAD_REQUEST
            )

        with transaction.atomic():
            # Serialize item additions with placement/deletion for this order.
            order = Order.objects.select_for_update().get(pk=order.pk)
            if order.status not in ("DRAFT", "EDITING", "PENDING"):
                return Response(
                    {"error": "Items can only be added to DRAFT or EDITING orders"},
                    status=status.HTTP_400_BAD_REQUEST,
                )
            if order.status == "DRAFT" and not _is_creator(request.user, order):
                return Response(
                    {"error": "You can only add items to your own draft orders"},
                    status=status.HTTP_403_FORBIDDEN,
                )
            validate_customer_access(request.user, order.customer)
            if order.status != "DRAFT":
                denied = _edit_access_error(request.user, order)
                if denied:
                    return denied
            expected_status = serializer.validated_data.get("expected_status")
            if expected_status is not None and expected_status != order.status:
                return Response({"error": "The order state changed. Check the latest cart.",
                                 "code": "cart_line_changed"}, status=status.HTTP_409_CONFLICT)
            locked_existing = order.items.first()
            if locked_existing and locked_existing.item_type != item.type:
                return Response(
                    {
                        "error": (
                            "Order can only contain items of "
                            f"{locked_existing.item_type} type"
                        )
                    },
                    status=status.HTTP_400_BAD_REQUEST,
                )
            if serializer.validated_data["expected_absent"] and order.items.filter(
                variant=variant, size_group=size_group,
            ).exists():
                return Response({"error": "This line already exists. Review the current draft."}, status=409)
            order_item = OrderItem(
                order=order,
                item=item,
                variant=variant,
                size_group=size_group,
                item_type=item_type,
                item_name=serializer.validated_data["item_name"],
                item_price=serializer.validated_data["item_price"],
                variant_image=serializer.validated_data.get("variant_image"),
                size=serializer.validated_data.get("size", ""),
                quantity=qty,
            )
            if order.status == "DRAFT":
                shortages = _stock_shortages(order_item)
                if shortages:
                    return Response(
                        {
                            "error": "Insufficient stock to reserve this draft item.",
                            "out_of_stock_items": shortages,
                        },
                        status=status.HTTP_400_BAD_REQUEST,
                    )
                _deduct_stock_for_item(order_item)
                order_item.stock_reserved = True
            order_item.save()

        return Response(
            {"message": "Item added successfully", "item": OrderItemSerializer(order_item).data},
            status=status.HTTP_201_CREATED,
        )


class DeleteOrderItemView(OrderCommercialWriteMixin, APIView):
    permission_classes = [IsAuthenticated]

    @extend_schema(
        summary="Delete an item from an order",
        responses={200: None, 403: None, 404: None},
    )
    def delete(self, request, order_id, item_id):

        order = get_object_or_404(tenant_orders(request.user).select_for_update(of=("self",)), id=order_id)
        if order.status == "DISPATCHED":
            raise ValidationError("Dispatched items cannot be removed.")

        if order.status == "DRAFT" and not _is_creator(request.user, order):
            return Response(
                {"error": "You can only edit your own draft orders"},
                status=status.HTTP_403_FORBIDDEN,
            )

        order_item = get_object_or_404(OrderItem.objects.select_for_update(), id=item_id, order=order)
        conflict = _cart_line_conflict(request.query_params, order, order_item)
        if conflict is not None:
            return conflict

        if order.status not in ("DRAFT", "EDITING"):
            if order_item.item is not None and not order_item.item.is_deleted:
                item_type = order_item.item.type
                required_sizes = SIZE_MAPPING[item_type][order_item.size_group]

                adjust_variant_stock(order_item.variant_id, required_sizes, order_item.quantity)

                OrderLog.objects.create(
                    order=order,
                    action="ITEM_DELETED",
                    details={
                        "item_name": order_item.item_name,
                        "size_group": order_item.size_group,
                        "quantity": order_item.quantity,
                        "stock_returned": True,
                    },
                    performed_by=request.user,
                )
        elif order.status == "EDITING":
            OrderLog.objects.create(
                order=order,
                action="ITEM_DELETED",
                details={
                    "item_name": order_item.item_name,
                    "size_group": order_item.size_group,
                    "quantity": order_item.quantity,
                    "stock_returned": False,
                },
                performed_by=request.user,
            )
        else:
            with transaction.atomic():
                order = Order.objects.select_for_update().get(pk=order.pk)
                order_item = OrderItem.objects.select_for_update().get(
                    pk=order_item.pk, order=order
                )
                _return_reserved_stock_for_item(order_item)
                OrderLog.objects.create(
                    order=order,
                    action="ITEM_DELETED",
                    details={
                        "item_name": order_item.item_name,
                        "size_group": order_item.size_group,
                        "quantity": order_item.quantity,
                        "stock_returned": order_item.stock_reserved,
                    },
                    performed_by=request.user,
                )
                order_item.delete()
            return Response({"message": "Item Deleted Successfully"})

        order_item.delete()

        return Response({"message": "Item Deleted Successfully"})


class InvoiceView(APIView):
    permission_classes = [IsAuthenticated]

    @extend_schema(
        summary="Get the invoice for an order",
        responses={200: InvoiceSerializer, 404: None},
    )
    def get(self, request, order_id):
        order = get_object_or_404(
            tenant_orders(request.user, Order.objects.prefetch_related("items__item__brand")), id=order_id
        )

        if request.user.role != "ADMIN" and (
            request.user.role != "AGENT" or not order.agent_id or order.agent.user_id != request.user.pk
        ):
            raise PermissionDenied("Invoice access is not allowed.")
        biz = admin_business(request.user)
        if biz and not order.items.filter(item_type=biz).exists():
            return Response({"error": "Not found"}, status=404)

        serializer = InvoiceSerializer(order, context={"request": request})

        return Response(serializer.data, headers={"Cache-Control": "private, no-store"})


class DispatchInvoiceView(CommercialWriteMixin, APIView):
    permission_classes = [IsAuthenticated]

    def commercial_brand(self, request):
        return admin_company(request).pk if request.user.role == "ADMIN" else request.user.brand_id

    def _check_access(self, request, invoice):
        brand_id = admin_company(request).pk if request.user.role == "ADMIN" else request.user.brand_id
        context = actor_context(request.user, brand_id=brand_id)
        if not context.available or context.dataset_id != invoice.dataset_id:
            raise PermissionDenied("Invoice is outside the operational workspace.")
        customers = context.scope(company_customers(brand_id))
        orders = context.scope(Order.objects.filter(customer__in=customers)).filter(
            Q(agent__isnull=True) | Q(agent__user__brand_id=brand_id),
        )
        order_ids = {invoice.original_order_id, invoice.dispatch_order_id}
        if (not customers.filter(pk=invoice.customer_id).exists()
                or orders.filter(pk__in=order_ids).count() != len(order_ids)
                or not orders.filter(pk=invoice.dispatch_order_id, customer_id=invoice.customer_id).exists()):
            raise PermissionDenied("Invoice belongs to another company.")
        if request.user.role != "ADMIN" and (
            request.user.role != "AGENT" or not invoice.dispatch_order.agent_id or invoice.dispatch_order.agent.user_id != request.user.pk
        ):
            raise PermissionDenied("Invoice access is not allowed.")

    def get(self, request, invoice_id):
        invoice = get_object_or_404(
            DispatchInvoice.objects.select_related(
                "dispatch_order", "customer", "approved_by"
            ).prefetch_related("audit_events"),
            id=invoice_id,
        )
        self._check_access(request, invoice)
        biz = admin_business(request.user)
        if biz and not invoice.dispatch_order.items.filter(item_type=biz).exists():
            return Response({"error": "Not found"}, status=404)
        return Response(DispatchInvoiceSerializer(invoice).data, headers={"Cache-Control": "private, no-store"})

    def post(self, request, invoice_id):
        action = request.data.get("action")
        if action not in (None, "refresh_accounting", "review_unsent"):
            raise ValidationError({"action": "Unsupported invoice action."})
        if (request.data.get("sync_intent") not in (None, "OPTIONAL")
            or request.data.get("operation") not in (None, "OPTIONAL_SALES")):
            raise ValidationError({"invoice": ["regular_sales_intent_rejected"]})
        invoice = get_object_or_404(
            DispatchInvoice.objects.select_related("dispatch_order", "customer"),
            id=invoice_id,
        )
        self._check_access(request, invoice)
        if request.user.role != "ADMIN":
            return Response({"error": "Admin authorization is required."}, status=403)
        if invoice.dispatch_order.status != "DISPATCHED":
            return Response({"error": "Only finalized dispatches can be approved."}, status=400)
        admin_comp = admin_company(request)
        if operating_context(admin_comp.pk).mode == "STANDALONE":
            return Response({"error": "This StockFlow invoice has no Tally approval workflow."}, status=400)
        with transaction.atomic():
            locked = DispatchInvoice.objects.select_for_update().get(pk=invoice.pk)
            if action == "refresh_accounting":
                refreshed = refresh_unapproved_dispatch_accounting(locked, request.user, self._commercial_locked)
                return Response(DispatchInvoiceSerializer(refreshed).data)
            if action == "review_unsent":
                refreshed = review_unsent_optional_bill_wise(locked, request.user, self._commercial_locked)
                return Response(DispatchInvoiceSerializer(refreshed).data)
            if locked.review_status == "APPROVED":
                return Response(DispatchInvoiceSerializer(locked).data)
            approved = approve_dispatch_invoice(locked, request.user, admin_comp, source="MANUAL")
        return Response(DispatchInvoiceSerializer(approved).data)


class OrderLogsView(APIView):
    permission_classes = [IsAuthenticated]

    @extend_schema(
        summary="Get the audit log for an order",
        responses={200: None, 403: None, 404: None},
    )
    def get(self, request, order_id):
        order = get_object_or_404(tenant_orders(request.user), id=order_id)

        if request.user.role == "ADMIN":
            biz = admin_business(request.user)
            if biz and not order.items.filter(item_type=biz).exists():
                return Response({"error": "Not found"}, status=404)
        elif not order.agent_id or order.agent.user != request.user:
            return Response({"error": "Unauthorized"}, status=403)

        logs = order.logs.all().order_by("-created_at")

        result = []
        for log in logs:
            user_name = None
            if log.performed_by:
                user_name = log.performed_by.username

            result.append(
                {
                    "id": log.id,
                    "action": log.action,
                    "details": log.details,
                    "performed_by": user_name,
                    "created_at": log.created_at.isoformat(),
                }
            )

        return Response(result)


class OrderItemViewSet(OrderCommercialWriteMixin, ModelViewSet):
    queryset = OrderItem.objects.all()
    serializer_class = OrderItemSerializer
    permission_classes = [IsAuthenticated]

    def create(self, request, *args, **kwargs):
        raise ValidationError("Use Add item to reserve stock for an order.")

    def get_queryset(self):

        user = self.request.user

        qs = OrderItem.objects.filter(order__in=tenant_orders(user))
        if user.role == "ADMIN":
            biz = admin_business(user)
            if biz:
                qs = qs.filter(item_type=biz)
            return qs

        return qs.filter(order__agent__user=user)

    @transaction.atomic
    def update(self, request, *args, **kwargs):
        initial = self.get_object()
        order = get_object_or_404(Order.objects.select_for_update(), pk=initial.order_id)
        order_item = get_object_or_404(OrderItem.objects.select_for_update(), pk=initial.pk)
        if set(request.data) - {
            "quantity", "size_group", "packed_quantity",
            "expected_quantity", "expected_size_group", "expected_status",
        }:
            raise ValidationError("Remove and re-add an item to change its product or variant.")
        if "packed_quantity" in request.data and request.user.role != "ADMIN":
            return Response({"error": "Only Admin can pack order items."}, status=403)

        if order.status == "DRAFT" and not _is_creator(request.user, order):
            return Response(
                {"error": "You can only edit your own draft orders"},
                status=status.HTTP_403_FORBIDDEN,
            )

        conflict = _cart_line_conflict(request.data, order, order_item)
        if conflict is not None:
            return conflict

        if order.status not in ["DRAFT", "EDITING", "PENDING", "PACKED"]:
            return Response(
                {"error": "Cannot edit items in this order status"},
                status=status.HTTP_400_BAD_REQUEST,
            )

        validation = self.get_serializer(order_item, data=request.data, partial=True)
        validation.is_valid(raise_exception=True)
        old_quantity = order_item.quantity
        old_size_group = order_item.size_group

        new_quantity = validation.validated_data.get("quantity", old_quantity)
        new_size_group = validation.validated_data.get("size_group", old_size_group)
        if new_quantity <= 0:
            raise ValidationError({"quantity": "Must be greater than zero."})

        item_type = order_item.item_type
        if new_size_group not in SIZE_MAPPING.get(item_type, {}):
            return Response(
                {"error": "Invalid size group for this item type"},
                status=status.HTTP_400_BAD_REQUEST,
            )

        if order.status == "EDITING":
            validation.save()
            return Response(validation.data)

        if order.status == "DRAFT":
            with transaction.atomic():
                _return_reserved_stock_for_item(order_item)
                order_item.quantity = new_quantity
                order_item.size_group = new_size_group
                shortages = _stock_shortages(order_item)
                if shortages:
                    transaction.set_rollback(True)
                    return Response(
                        {
                            "error": "Insufficient stock to update this draft item.",
                            "out_of_stock_items": shortages,
                        },
                        status=status.HTTP_400_BAD_REQUEST,
                    )
                _deduct_stock_for_item(order_item)
                order_item.stock_reserved = True
                validation.save()
            return Response(validation.data)

        if order.status != "DRAFT":
            with transaction.atomic():
                if old_quantity != new_quantity or old_size_group != new_size_group:
                    return_stock_for_item(order_item)

                    if order_item.item:
                        item_type = order_item.item.type
                        required_sizes = SIZE_MAPPING[item_type][new_size_group]

                        for size in required_sizes:
                            try:
                                size_obj = (
                                    ItemVariantSize.objects.select_for_update().get(
                                        item_variant=order_item.variant, size=size
                                    )
                                )
                            except ItemVariantSize.DoesNotExist:
                                transaction.set_rollback(True)
                                return Response(
                                    {
                                        "error": f"Size {size} not found for this variant"
                                    },
                                    status=status.HTTP_400_BAD_REQUEST,
                                )

                            if size_obj.stock < new_quantity:
                                transaction.set_rollback(True)
                                return Response(
                                    {"error": f"Insufficient stock in {size}"},
                                    status=status.HTTP_400_BAD_REQUEST,
                                )

                        adjust_variant_stock(order_item.variant_id, required_sizes, -new_quantity)

                    order_item.quantity = new_quantity
                    order_item.size_group = new_size_group

                    OrderLog.objects.create(
                        order=order,
                        action="ORDER_EDITED",
                        details={
                            "item_id": order_item.id,
                            "item_name": order_item.item_name,
                            "old_quantity": old_quantity,
                            "new_quantity": new_quantity,
                            "old_size_group": old_size_group,
                            "new_size_group": new_size_group,
                        },
                        performed_by=request.user,
                    )

        validation.save()
        return Response(validation.data)

    def destroy(self, request, *args, **kwargs):
        order_item = self.get_object()
        result = DeleteOrderItemView().delete(request, order_item.order_id, order_item.pk)
        return Response(status=status.HTTP_204_NO_CONTENT) if result.status_code < 400 else result

    @extend_schema(summary="List unpacked items from PENDING orders")
    @action(detail=False, methods=["get"], url_path="unpacked")
    def unpacked(self, request):
        qs = (
            self.get_queryset()
            .filter(packed_quantity=0, order__status="PENDING")
            .select_related("variant")
            .order_by("-id")
        )
        serializer = UnpackedOrderItemSerializer(qs, many=True, context={"request": request})
        return Response(serializer.data)
