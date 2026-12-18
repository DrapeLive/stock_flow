from django.db import migrations

from apps.business.restored_archive_sql import (
    archive_apply_installed,
    archive_relationship_guard_bodies,
    relationship_guards,
)


def restore_relationship_guards(apps, schema_editor):
    if schema_editor.connection.vendor != "postgresql":
        return
    with schema_editor.connection.cursor() as cursor:
        if not archive_apply_installed(cursor):
            return
        for root, original, archive in archive_relationship_guard_bodies():
            cursor.execute("SELECT prosrc FROM pg_catalog.pg_proc WHERE oid=pg_catalog.to_regprocedure(%s)",
                           [f"public.sf_dataset_{root}()"])
            row = cursor.fetchone()
            if not row or row[0].strip() not in (original.strip(), archive.strip()):
                raise RuntimeError(f"Cannot restore archive support for the unexpected {root} dataset guard.")
        for statement in relationship_guards():
            cursor.execute(statement)


class Migration(migrations.Migration):
    dependencies = [("business", "0014_legacy_archive_standby_preparation")]
    operations = [migrations.RunPython(restore_relationship_guards, migrations.RunPython.noop)]
