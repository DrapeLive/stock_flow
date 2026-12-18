from django.db import migrations

from apps.business.restored_archive_sql import ARCHIVE_WRITE_GRANTS, archive_apply_installed


def restore_archive_grants(apps, schema_editor):
    if schema_editor.connection.vendor != "postgresql":
        return
    with schema_editor.connection.cursor() as cursor:
        if archive_apply_installed(cursor):
            cursor.execute(ARCHIVE_WRITE_GRANTS)


class Migration(migrations.Migration):
    dependencies = [("business", "0011_automatic_legacy_archive")]
    # These are the original installer grants. Reversing the migration must
    # not strip privileges from an installation that already had them.
    operations = [migrations.RunPython(restore_archive_grants, migrations.RunPython.noop)]
