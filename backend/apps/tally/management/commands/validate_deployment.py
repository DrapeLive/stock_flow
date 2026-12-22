"""Validate a configured runtime without printing secrets or changing records."""

import os
from pathlib import Path
from urllib.parse import urlsplit

from django.conf import settings
from django.core.management.base import BaseCommand, CommandError
from django.db import DatabaseError, connections
from redis import Redis
from redis.exceptions import RedisError


class Command(BaseCommand):
    help = "Check StockFlow settings, PostgreSQL role separation, media and Redis before runtime startup."

    def add_arguments(self, parser):
        parser.add_argument("--settings-only", action="store_true")

    def handle(self, **options):
        errors = []
        profile = settings.DEPLOYMENT_PROFILE
        if profile not in {"development", "test", "production"}:
            errors.append("Set DEPLOYMENT_PROFILE to development, test or production.")
        if len(settings.SECRET_KEY) < 32 or (settings.OFFLINE_SIGNING_SECRET and
                                            len(settings.OFFLINE_SIGNING_SECRET) < 32):
            errors.append("Configure persistent, high-entropy application and offline signing secrets.")
        if not settings.ALLOWED_HOSTS or "*" in settings.ALLOWED_HOSTS or settings.CORS_ALLOW_ALL_ORIGINS:
            errors.append("Configure explicit allowed hosts and CORS origins.")
        if profile == "production" and (settings.DEBUG or settings.TALLY_TEST_IMPORT_ENABLED):
            errors.append("Production requires DEBUG and TALLY_TEST_IMPORT_ENABLED to be off.")
        if settings.TALLY_TEST_IMPORT_ENABLED and not settings.TALLY_TEST_COMPANY_IDENTIFIERS:
            errors.append("Test imports require an explicit company allowlist.")
        for alias in ("default", "tally_authority"):
            database = settings.DATABASES.get(alias)
            if database is not None and not all(database.get(key) for key in ("NAME", "USER", "PASSWORD", "HOST")):
                errors.append(f"Complete PostgreSQL configuration for {alias}.")
        if settings.TALLY_DURABLE_ONBOARDING_ENABLED:
            authority = settings.DATABASES.get("tally_authority")
            if authority is None or authority["USER"] == settings.DATABASES["default"]["USER"]:
                errors.append("Tally onboarding and company switching require the separate approval login.")
        urls = {"Celery broker": settings.CELERY_BROKER_URL, "Realtime Redis": settings.CHANNEL_REDIS_URL}
        for label, url in urls.items():
            try:
                parsed = urlsplit(url)
                if parsed.scheme not in {"redis", "rediss"} or not parsed.hostname:
                    raise ValueError
            except ValueError:
                errors.append(f"Configure a Redis URL for {label}.")
        if settings.DEPLOYMENT_REQUIRE_SMTP and not all((settings.EMAIL_HOST, settings.EMAIL_HOST_USER,
                                                         settings.EMAIL_HOST_PASSWORD, settings.DEFAULT_FROM_EMAIL)):
            errors.append("SMTP is required but its configuration is incomplete.")
        if settings.DEPLOYMENT_REQUIRE_WEB_PUSH and not all((settings.PUBLIC_VAPID_KEY, settings.PRIVATE_VAPID_KEY)):
            errors.append("Web push requires both VAPID keys.")
        if settings.DEPLOYMENT_REQUIRE_FCM and not settings.FIREBASE_CREDENTIALS:
            errors.append("Mobile push requires a mounted Firebase credential file.")
        if settings.FIREBASE_CREDENTIALS and not os.access(settings.FIREBASE_CREDENTIALS, os.R_OK):
            errors.append("Firebase credential file is unreadable.")
        if errors:
            raise CommandError("\n".join(errors))
        if not options["settings_only"]:
            self.check_services(urls)
        self.stdout.write("Deployment configuration passed.")

    @staticmethod
    def check_services(urls):
        for label, url in urls.items():
            try:
                with Redis.from_url(url, socket_connect_timeout=3, socket_timeout=3) as client:
                    client.ping()
            except (RedisError, OSError, ValueError):
                raise CommandError(f"Cannot connect to {label}.") from None
        if not Path(settings.MEDIA_ROOT).is_dir() or not os.access(settings.MEDIA_ROOT, os.R_OK | os.W_OK):
            raise CommandError("The persistent media directory must be readable and writable.")
        for alias in settings.DATABASES:
            if alias not in {"default", "tally_authority"}:
                continue
            db = connections[alias]
            if db.vendor != "postgresql":
                raise CommandError(f"The {alias} connection must use PostgreSQL.")
            try:
                with db.cursor() as cursor:
                    cursor.execute("""
                        SELECT rolsuper OR rolcreaterole OR rolcreatedb OR rolreplication OR rolbypassrls,
                               has_schema_privilege(current_user, 'public', 'CREATE'),
                               has_function_privilege(current_user,
                                  to_regprocedure('public.sf_tally_record_year_decision(bigint,bigint,bigint,text,jsonb)'),
                                  'EXECUTE')
                        FROM pg_roles WHERE rolname=current_user
                    """)
                    elevated, schema_create, may_approve = cursor.fetchone()
            except DatabaseError:
                raise CommandError(f"Cannot verify the PostgreSQL {alias} connection.") from None
            expected_approval = alias == "tally_authority"
            if elevated or schema_create or (may_approve is True) != expected_approval:
                raise CommandError(f"The PostgreSQL {alias} connection has incompatible privileges.")
