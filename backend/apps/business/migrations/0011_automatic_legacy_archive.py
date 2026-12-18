from django.db import migrations

from apps.business.restored_archive_sql import archive_functions, automatic_archive_functions


def upgrade(apps, schema_editor):
    if schema_editor.connection.vendor != "postgresql":
        return
    with schema_editor.connection.cursor() as cursor:
        cursor.execute("SELECT to_regprocedure('stockflow_restore_archive.census(bigint,bigint,bigint)')")
        if cursor.fetchone()[0] is not None:
            cursor.execute(automatic_archive_functions())


def downgrade(apps, schema_editor):
    if schema_editor.connection.vendor != "postgresql":
        return
    with schema_editor.connection.cursor() as cursor:
        cursor.execute("SELECT to_regprocedure('stockflow_restore_archive.resolve_scope(bigint,bigint,bigint)')")
        if cursor.fetchone()[0] is not None:
            cursor.execute(archive_functions())
            cursor.execute("DROP FUNCTION stockflow_restore_archive.resolve_scope(bigint,bigint,bigint)")


class Migration(migrations.Migration):
    dependencies = [("business", "0010_tally_successor_dataset"), ("tally", "0067_customer_sales_rule_preference")]
    operations = [migrations.RunPython(upgrade, downgrade)]
