from collections import defaultdict

from django.db import migrations
from django.db.models import Q


def recover_legacy_agent_brands(apps, schema_editor):
    alias = schema_editor.connection.alias
    users = apps.get_model("accounts", "User").objects.using(alias)
    agents = apps.get_model("agents", "Agent").objects.using(alias)
    customers = apps.get_model("customers", "Customer").objects.using(alias)
    orders = apps.get_model("orders", "Order").objects.using(alias)
    assignments = apps.get_model("agents", "AgentItem").objects.using(alias)
    brands = apps.get_model("business", "Brand").objects.using(alias)

    candidates = dict(agents.filter(user__role="AGENT", user__brand__isnull=True)
                      .values_list("pk", "user_id"))
    if not candidates:
        return
    by_user = {user: agent for agent, user in candidates.items()}
    evidence = defaultdict(set)

    def add(agent, *owners):
        if agent in candidates:
            evidence[agent].update(owner for owner in owners if owner is not None)

    for agent, company, dataset_brand in customers.filter(agent_id__in=candidates).values_list(
        "agent_id", "company_id", "dataset__brand_id",
    ).distinct().iterator():
        add(agent, company, dataset_brand)
    for agent, brand in assignments.filter(agent_id__in=candidates).values_list(
        "agent_id", "variant__item__brand_id",
    ).distinct().iterator():
        add(agent, brand)
    for agent, creator, company, customer_brand, order_brand in orders.filter(
        Q(agent_id__in=candidates) | Q(created_by_id__in=by_user),
    ).values_list("agent_id", "created_by_id", "customer__company_id",
                  "customer__dataset__brand_id", "dataset__brand_id").distinct().iterator():
        add(agent, company, customer_brand, order_brand)
        add(by_user.get(creator), company, customer_brand, order_brand)

    active = set(brands.filter(is_active=True).values_list("pk", flat=True))
    for agent, owners in evidence.items():
        if len(owners) == 1 and (brand := next(iter(owners))) in active:
            users.filter(pk=candidates[agent], role="AGENT", brand__isnull=True).update(brand_id=brand)


class Migration(migrations.Migration):
    dependencies = [
        ("agents", "0004_agentitem_variant"),
        ("accounts", "0008_password_recovery_credentials"),
        ("customers", "0013_commercial_dataset"),
        ("orders", "0031_orderdemandlinestate"),
    ]
    # A rollback cannot distinguish repaired ownership from a later authorized assignment.
    operations = [migrations.RunPython(recover_legacy_agent_brands, migrations.RunPython.noop)]
