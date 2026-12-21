from apps.accounts.permissions import admin_business
from apps.agents.models import AgentItem
from apps.items.models import ItemVariant, ItemVariantSize
from apps.orders.utils import SIZE_MAPPING


def available_demand_variant(user, line):
    variants = ItemVariant.objects.filter(
        pk=line["variant_id"], item_id=line["product_id"],
        item__brand_id=user.brand_id, item__is_deleted=False,
    )
    if user.role == "AGENT":
        variants = variants.filter(pk__in=AgentItem.objects.filter(
            agent__user=user, agent__is_active=True,
        ).values("variant_id"))
    elif business := admin_business(user):
        variants = variants.filter(item__type=business)
    return variants.select_related("item").first()


def available_demand_quantity(variant, size_group):
    sizes = SIZE_MAPPING.get(variant.item.type, {}).get(size_group, ())
    stock = dict(ItemVariantSize.objects.filter(item_variant=variant, size__in=sizes)
                 .values_list("size", "stock"))
    return min((stock.get(size, 0) for size in sizes), default=0)
