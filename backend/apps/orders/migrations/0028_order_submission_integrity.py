from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("orders", "0027_local_order_submission")]

    operations = [
        migrations.AddField(
            model_name="order", name="submitted_at",
            field=models.DateTimeField(null=True, editable=False),
        ),
        migrations.AddField(
            model_name="order", name="details_revision",
            field=models.PositiveBigIntegerField(default=0, editable=False),
        ),
        migrations.AddConstraint(
            model_name="order",
            constraint=models.CheckConstraint(
                condition=models.Q(submitted_at__isnull=True) | ~models.Q(status="DRAFT"),
                name="submitted_order_cannot_be_draft",
            ),
        ),
        migrations.AlterField(
            model_name="orderlog", name="action",
            field=models.CharField(max_length=20, choices=[
                ("ORDER_SUBMITTED", "Order Submitted"), ("ITEM_DELETED", "Item Deleted"),
                ("ORDER_DELETED", "Order Deleted"), ("ORDER_EDITED", "Order Edited"),
                ("DISPATCHED", "Dispatched"), ("PARTIAL_DISPATCH", "Partial Dispatch"),
                ("EDIT_STARTED", "Edit Started"), ("EDIT_SAVED", "Edit Saved"),
                ("EDIT_CANCELLED", "Edit Cancelled"),
            ]),
        ),
    ]
