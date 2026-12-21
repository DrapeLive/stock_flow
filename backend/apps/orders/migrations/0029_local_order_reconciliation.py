from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("orders", "0028_order_submission_integrity")]
    operations = [
        migrations.AddField(
            model_name="localordersubmission",
            name="reconciliation",
            field=models.JSONField(default=dict, blank=True),
        ),
        migrations.AlterField(
            model_name="orderlog", name="action",
            field=models.CharField(max_length=20, choices=[
                ("ORDER_SUBMITTED", "Order Submitted"),
                ("ORDER_ADJUSTED", "Order Submitted with Adjustments"),
                ("ITEM_DELETED", "Item Deleted"), ("ORDER_DELETED", "Order Deleted"),
                ("ORDER_EDITED", "Order Edited"), ("DISPATCHED", "Dispatched"),
                ("PARTIAL_DISPATCH", "Partial Dispatch"), ("EDIT_STARTED", "Edit Started"),
                ("EDIT_SAVED", "Edit Saved"), ("EDIT_CANCELLED", "Edit Cancelled"),
            ]),
        ),
    ]
