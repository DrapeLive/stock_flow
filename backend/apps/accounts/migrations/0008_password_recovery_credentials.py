from hashlib import sha256

from django.db import migrations, models


def digest_existing_links(apps, schema_editor):
    ResetToken = apps.get_model("accounts", "PasswordResetToken")
    rows = ResetToken.objects.using(schema_editor.connection.alias)
    for row in rows.iterator(chunk_size=500):
        row.token_digest = sha256(row.token_digest.encode("utf-8")).hexdigest()
        row.save(using=schema_editor.connection.alias, update_fields=["token_digest"])


class Migration(migrations.Migration):
    dependencies = [("accounts", "0007_session_marker")]

    operations = [
        migrations.AddField(
            model_name="user",
            name="credential_generation",
            field=models.PositiveBigIntegerField(default=0),
        ),
        migrations.RenameField(
            model_name="passwordresettoken",
            old_name="token",
            new_name="token_digest",
        ),
        # Rolling back would allow pre-reset JWTs to authenticate again.
        migrations.RunPython(digest_existing_links),
    ]
