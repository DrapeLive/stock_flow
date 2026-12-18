from importlib import import_module

from django.db import migrations


def update_archive_census(apps, schema_editor):
    previous = import_module("apps.business.migrations.0013_legacy_archive_receipt_ids")
    previous.update_archive_function(apps, schema_editor)


class Migration(migrations.Migration):
    dependencies = [("business", "0013_legacy_archive_receipt_ids")]
    operations = [migrations.RunPython(update_archive_census, migrations.RunPython.noop)]
