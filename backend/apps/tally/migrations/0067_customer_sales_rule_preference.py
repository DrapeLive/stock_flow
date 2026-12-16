from django.db import migrations, models
import django.db.models.deletion


class Migration(migrations.Migration):
    dependencies = [("tally", "0066_pin_workspace_activation"), ("customers", "0013_commercial_dataset")]
    operations = [
        migrations.CreateModel(
            name="TallyCustomerSalesRule",
            fields=[
                ("id", models.BigAutoField(auto_created=True, primary_key=True, serialize=False, verbose_name="ID")),
                ("rule_id", models.CharField(max_length=64)),
                ("updated_at", models.DateTimeField(auto_now=True)),
                ("customer", models.ForeignKey(on_delete=django.db.models.deletion.CASCADE, to="customers.customer")),
                ("connection", models.ForeignKey(on_delete=django.db.models.deletion.CASCADE, to="tally.tallycompanyconnection")),
            ],
            options={"constraints": [models.UniqueConstraint(fields=("customer", "connection"), name="unique_customer_connection_sales_rule")]},
        )
    ]
