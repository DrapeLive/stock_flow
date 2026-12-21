import django.db.models.deletion
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("orders", "0029_local_order_reconciliation")]
    operations = [
        migrations.CreateModel(
            name="OfflineOrderPolicy",
            fields=[
                ("id", models.BigAutoField(auto_created=True, primary_key=True, serialize=False, verbose_name="ID")),
                ("revision", models.PositiveBigIntegerField(default=0)),
                ("automatic_submission", models.BooleanField(default=True)),
                ("reduce_partial", models.BooleanField(default=True)),
                ("remove_unavailable", models.BooleanField(default=True)),
                ("adjustment_notifications", models.BooleanField(default=True)),
                ("company", models.OneToOneField(on_delete=django.db.models.deletion.CASCADE, to="business.brand")),
            ],
        ),
    ]
