from django.db.models.signals import post_delete, post_save, pre_save
from django.dispatch import receiver

from .events import record_change


def _emit(company_id, entity, entity_id, action, scope="company", *, dataset_id=None):
    if entity_id is None:
        return
    record_change(company_id, entity, entity_id, action, scope=scope, dataset_id=dataset_id)


def _customer_scope(customer):
    return f"agent:{customer.agent_id}" if customer.agent_id else "company"


def _customer_company(customer):
    if customer.company_id:
        return customer.company_id
    if customer.agent_id and customer.agent.user.brand_id:
        return customer.agent.user.brand_id
    return 0


def _order_scope(order):
    return f"agent:{order.agent_id}" if order.agent_id else "company"


def _order_company(order):
    if order.customer.company_id:
        return order.customer.company_id
    if order.customer.agent_id and order.customer.agent.user.brand_id:
        return order.customer.agent.user.brand_id
    if order.agent_id and order.agent.user.brand_id:
        return order.agent.user.brand_id
    return 0


def _item_company(item):
    return item.brand_id or 0


@receiver(pre_save, sender="customers.Customer")
def customer_pre_save(sender, instance, raw=False, **kwargs):
    if raw or not instance.pk:
        return
    locked = instance.__dict__.pop("_sync_before_publication", None)
    if locked is not None:
        instance._sync_old_agent_id, instance._sync_old_company_id = locked
        return
    old = sender.objects.filter(pk=instance.pk).values("agent_id", "company_id").first()
    if old:
        instance._sync_old_agent_id = old["agent_id"]
        instance._sync_old_company_id = old["company_id"]


@receiver(post_save, sender="customers.Customer")
def customer_post_save(sender, instance, created, raw=False, **kwargs):
    if raw:
        return
    scope = _customer_scope(instance)
    company = _customer_company(instance)
    _emit(company, "customer", instance.pk, "created" if created else "updated", scope, dataset_id=instance.dataset_id)
    old_agent = getattr(instance, "_sync_old_agent_id", instance.agent_id)
    old_company = getattr(instance, "_sync_old_company_id", instance.company_id)
    old_scope = f"agent:{old_agent}" if old_agent else "company"
    old_company = old_company or company
    if old_scope != scope or old_company != company:
        _emit(old_company, "customer", instance.pk, "invalidated", old_scope, dataset_id=instance.dataset_id)


@receiver(post_delete, sender="customers.Customer")
def customer_post_delete(sender, instance, **kwargs):
    _emit(_customer_company(instance), "customer", instance.pk, "deleted", _customer_scope(instance),
          dataset_id=instance.dataset_id)


@receiver(pre_save, sender="orders.Order")
def order_pre_save(sender, instance, raw=False, **kwargs):
    if raw or not instance.pk:
        return
    old = sender.objects.filter(pk=instance.pk).values("agent_id", "customer_id").first()
    if old:
        old_customer = (
            sender.objects.select_related("customer__agent__user")
            .filter(pk=instance.pk)
            .first()
        )
        if old_customer:
            instance._sync_old_company_id = _order_company(old_customer)
        instance._sync_old_agent_id = old["agent_id"]


@receiver(post_save, sender="orders.Order")
def order_post_save(sender, instance, created, raw=False, **kwargs):
    if raw:
        return
    scope = _order_scope(instance)
    company = _order_company(instance)
    _emit(company, "order", instance.pk, "created" if created else "updated", scope, dataset_id=instance.dataset_id)
    old_agent = getattr(instance, "_sync_old_agent_id", instance.agent_id)
    old_company = getattr(instance, "_sync_old_company_id", company)
    old_scope = f"agent:{old_agent}" if old_agent else "company"
    if old_scope != scope or old_company != company:
        _emit(old_company, "order", instance.pk, "invalidated", old_scope, dataset_id=instance.dataset_id)


@receiver(post_delete, sender="orders.Order")
def order_post_delete(sender, instance, **kwargs):
    _emit(_order_company(instance), "order", instance.pk, "deleted", _order_scope(instance),
          dataset_id=instance.dataset_id)


@receiver(post_save, sender="orders.OrderItem")
def order_item_post_save(sender, instance, created, raw=False, **kwargs):
    if raw:
        return
    order = instance.order
    _emit(
        _order_company(order),
        "order",
        order.pk,
        "created" if created else "updated",
        _order_scope(order),
        dataset_id=order.dataset_id,
    )


@receiver(post_delete, sender="orders.OrderItem")
def order_item_post_delete(sender, instance, **kwargs):
    order = instance.order
    _emit(_order_company(order), "order", order.pk, "updated", _order_scope(order), dataset_id=order.dataset_id)


@receiver(post_save, sender="orders.DispatchInvoice")
def dispatch_post_save(sender, instance, created, raw=False, **kwargs):
    if raw:
        return
    order = instance.original_order
    _emit(
        _order_company(order),
        "order",
        order.pk,
        "created" if created else "updated",
        _order_scope(order),
        dataset_id=instance.dataset_id,
    )


@receiver(post_delete, sender="orders.DispatchInvoice")
def dispatch_post_delete(sender, instance, **kwargs):
    order = instance.original_order
    _emit(_order_company(order), "order", order.pk, "updated", _order_scope(order), dataset_id=instance.dataset_id)


@receiver(post_save, sender="items.Item")
def item_post_save(sender, instance, created, raw=False, **kwargs):
    if raw:
        return
    _emit(
        _item_company(instance),
        "item",
        instance.pk,
        "created" if created else "updated",
    )


@receiver(post_delete, sender="items.Item")
def item_post_delete(sender, instance, **kwargs):
    _emit(_item_company(instance), "item", instance.pk, "deleted")


@receiver(post_save, sender="items.ItemVariant")
def variant_post_save(sender, instance, created, raw=False, **kwargs):
    if raw:
        return
    _emit(
        _item_company(instance.item),
        "item_variant",
        instance.pk,
        "created" if created else "updated",
    )


@receiver(post_delete, sender="items.ItemVariant")
def variant_post_delete(sender, instance, **kwargs):
    _emit(_item_company(instance.item), "item_variant", instance.pk, "deleted")


@receiver(post_save, sender="items.ItemVariantSize")
def size_post_save(sender, instance, created, raw=False, **kwargs):
    if raw:
        return
    _emit(
        _item_company(instance.item_variant.item),
        "inventory",
        instance.pk,
        "created" if created else "updated",
    )


@receiver(post_delete, sender="items.ItemVariantSize")
def size_post_delete(sender, instance, **kwargs):
    _emit(_item_company(instance.item_variant.item), "inventory", instance.pk, "deleted")


@receiver(post_save, sender="agents.Agent")
def agent_post_save(sender, instance, created, raw=False, **kwargs):
    if raw:
        return
    _emit(
        instance.user.brand_id or 0,
        "agent",
        instance.pk,
        "created" if created else "updated",
    )


@receiver(post_delete, sender="agents.Agent")
def agent_post_delete(sender, instance, **kwargs):
    _emit(instance.user.brand_id or 0, "agent", instance.pk, "deleted")


@receiver(post_save, sender="agents.AgentItem")
def agent_item_post_save(sender, instance, created, raw=False, **kwargs):
    if raw:
        return
    _emit(
        instance.agent.user.brand_id or 0,
        "agent_item",
        instance.pk,
        "created" if created else "updated",
        f"agent:{instance.agent_id}",
    )


@receiver(post_delete, sender="agents.AgentItem")
def agent_item_post_delete(sender, instance, **kwargs):
    _emit(
        instance.agent.user.brand_id or 0,
        "agent_item",
        instance.pk,
        "deleted",
        f"agent:{instance.agent_id}",
    )
