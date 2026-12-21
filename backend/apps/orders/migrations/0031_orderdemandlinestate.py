import django.db.models.deletion
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("orders", "0030_offlineorderpolicy")]
    operations = [
        migrations.CreateModel(
            name="OrderDemandLineState",
            fields=[
                ("id", models.BigAutoField(auto_created=True, primary_key=True, serialize=False, verbose_name="ID")),
                ("line", models.PositiveIntegerField()),
                ("notified_at", models.DateTimeField(null=True)),
                ("fulfilled_at", models.DateTimeField(null=True)),
                ("follow_up", models.ForeignKey(null=True, on_delete=django.db.models.deletion.SET_NULL,
                                                related_name="+", to="orders.order")),
                ("receipt", models.ForeignKey(on_delete=django.db.models.deletion.CASCADE,
                                              related_name="demand_line_states", to="orders.localordersubmission")),
            ],
            options={"constraints": [models.UniqueConstraint(fields=["receipt", "line"], name="unique_order_demand_line")]},
        ),
    ]
