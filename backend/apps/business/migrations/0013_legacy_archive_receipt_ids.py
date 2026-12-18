from django.db import migrations

from apps.business.restored_archive_sql import (
    ARCHIVE_WRITE_GRANTS,
    archive_apply_installed,
    archive_functions,
    automatic_archive_functions,
)


def update_archive_function(apps, schema_editor):
    if schema_editor.connection.vendor != "postgresql":
        return
    with schema_editor.connection.cursor() as cursor:
        if not archive_apply_installed(cursor):
            return
        cursor.execute(ARCHIVE_WRITE_GRANTS)
        cursor.execute("SELECT to_regprocedure('stockflow_restore_archive.resolve_scope(bigint,bigint,bigint)')")
        cursor.execute(automatic_archive_functions() if cursor.fetchone()[0] else archive_functions())


class Migration(migrations.Migration):
    dependencies = [("business", "0012_restore_legacy_archive_grants")]
    # The archive routine remains compatible with earlier API versions.
    operations = [migrations.RunPython(update_archive_function, migrations.RunPython.noop)]
