from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("tally", "0067_customer_sales_rule_preference")]
    operations = [
        migrations.AlterField(
            model_name="tallysyncrequest",
            name="status",
            field=models.CharField(
                choices=[
                    ("QUEUED", "Queued"),
                    ("CLAIMED", "Claimed"),
                    ("COMPLETED", "Completed"),
                    ("FAILED", "Failed"),
                    ("CANCELLED", "Cancelled"),
                ],
                default="QUEUED",
                max_length=16,
            ),
        ),
    ]
