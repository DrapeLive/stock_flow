from django.db.models import BigIntegerField, Case, Exists, OuterRef, Q, When
from django.db.models.functions import Cast

from apps.accounts.permissions import admin_business
from apps.business.datasets import actor_context

from .events import COMMERCIAL_ENTITIES


def visible_changes(queryset, user, agent_id, context=None):
    context = context if context is not None else actor_context(user)
    admin = user.role == "ADMIN"
    scopes = ["company", f"agent:{agent_id}"] if agent_id else ["company"]
    permanent = ~Q(entity__in=COMMERCIAL_ENTITIES)
    if not admin:
        permanent &= Q(scope__in=scopes)
    if not context.available or (not admin and not agent_id):
        return queryset.filter(permanent)

    commercial = Q(entity__in=COMMERCIAL_ENTITIES, commercial_scope=context.event_scope)
    financial_invalidation = Q(entity="financial", scope="company") & commercial
    business = admin_business(user)
    if admin and not business:
        return queryset.filter(permanent | commercial)

    from apps.orders.views import tenant_orders
    from apps.tally.customer_workflow import authorized_customers

    object_id = Case(
        When(entity_id__regex=r"^[0-9]{1,18}$", then=Cast("entity_id", BigIntegerField())),
        output_field=BigIntegerField(),
    )
    queryset = queryset.alias(commercial_object_id=object_id)
    orders = tenant_orders(user).filter(pk=OuterRef("commercial_object_id"))
    if admin:
        orders = orders.filter(Q(status="DRAFT", created_by=user) | (~Q(status="DRAFT") & Q(items__item_type=business)))
        eligible = Q(entity="customer") | Q(entity="order", commercial_order_visible=True)
    else:
        orders = orders.filter(agent_id=agent_id)
        customers = authorized_customers(user).filter(pk=OuterRef("commercial_object_id"))
        queryset = queryset.alias(commercial_customer_visible=Exists(customers))
        eligible = (Q(entity="customer", commercial_customer_visible=True) | Q(entity="order", commercial_order_visible=True)
                    | Q(action__in=("deleted", "invalidated")))
        commercial &= Q(scope=f"agent:{agent_id}")
    queryset = queryset.alias(commercial_order_visible=Exists(orders))
    return queryset.filter(permanent | financial_invalidation | (commercial & eligible))
