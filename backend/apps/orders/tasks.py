from functools import partial

from celery import shared_task
from django.db import transaction
from django.utils import timezone

from apps.business.datasets import commercial_operation
from apps.business.models import Brand
from apps.notification.utils import notify_user_safely
from apps.orders.demand import available_demand_quantity, available_demand_variant
from apps.orders.models import LocalOrderSubmission, Order, OrderDemandLineState
from apps.orders.views import _order_notice, readable_orders, tenant_orders
from apps.tally.customer_workflow import authorized_customers


@shared_task
def notify_restocked_demand(company_id=None, variant_id=None):
    receipts = LocalOrderSubmission.objects.filter(
        order_id__isnull=False, reconciliation__has_key="adjustments",
        actor__brand_id__isnull=False,
    ).exclude(reconciliation__adjustments=[])
    if company_id is not None:
        receipts = receipts.filter(actor__brand_id=company_id,
                                   reconciliation__adjustments__contains=[{"variant_id": variant_id}])
    for receipt_id, brand_id in receipts.values_list("pk", "actor__brand_id").iterator(chunk_size=200):
        with commercial_operation(brand_id, lane="orders", shared_lane=True, allow_paused=True) as context:
            if not context.available or Brand.objects.filter(pk=brand_id, commercial_pause_id__isnull=False).exists():
                continue
            receipt = receipts.filter(pk=receipt_id).select_for_update(of=("self",)).first()
            if receipt is None:
                continue
            order = context.scope(Order.objects.all()).filter(pk=receipt.order_id).exclude(
                status__in=("DRAFT", "CANCELLED"),
            ).select_related("agent__user", "customer").first()
            if order is None or order.agent is None or not order.agent.is_active:
                continue
            agent = order.agent.user
            if (not agent.is_active or agent.role != "AGENT" or agent.brand_id != brand_id
                    or not authorized_customers(agent).filter(pk=order.customer_id).exists()):
                continue
            if not readable_orders(agent, tenant_orders(agent)).filter(pk=order.pk).exists():
                continue
            terminal = set(receipt.demand_line_states.filter(
                notified_at__isnull=False,
            ).values_list("line", flat=True))
            terminal.update(receipt.demand_line_states.filter(
                fulfilled_at__isnull=False,
            ).values_list("line", flat=True))
            for line in receipt.reconciliation["adjustments"]:
                if (line["line"] in terminal or line["unfulfilled"] <= 0
                        or (variant_id is not None and line["variant_id"] != variant_id)):
                    continue
                variant = available_demand_variant(agent, line)
                if variant is None or available_demand_quantity(variant, line["size_group"]) < line["unfulfilled"]:
                    continue
                OrderDemandLineState.objects.update_or_create(
                    receipt=receipt, line=line["line"], defaults={"notified_at": timezone.now()},
                )
                transaction.on_commit(partial(
                    notify_user_safely, agent.pk, "Unfulfilled order stock is available",
                    f"Review unfulfilled demand for order #{order.pk}.",
                    data={"order_id": str(order.pk)}, commercial_notice=_order_notice(order),
                ), robust=True)
