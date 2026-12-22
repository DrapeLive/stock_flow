"""Provision PostgreSQL runtime and review roles after owner-run migrations."""

import re
from pathlib import Path

from django.conf import settings
from django.core.management.base import BaseCommand, CommandError
from django.db import DatabaseError, connections, transaction
from psycopg2 import Error as PostgreSQLError, sql
from psycopg2.extensions import encrypt_password


AUTHORITY = "stockflow_tally_authority"
FUNCTIONS = (
    "sf_tally_record_year_decision(bigint,bigint,bigint,text,jsonb)",
    "sf_tally_record_source_review(bigint,bigint,bigint,jsonb)",
    "sf_tally_record_invoice_class(bigint,bigint,bigint,jsonb)",
    "sf_tally_record_invoice_allocation(bigint,bigint,bigint,jsonb)",
    "sf_tally_record_financial_baseline(bigint,bigint,bigint,jsonb)",
)


def read_secret(path):
    try:
        value = Path(path).read_text(encoding="utf-8").rstrip("\r\n")
    except (OSError, UnicodeError):
        raise CommandError("Could not read a mounted credential file.") from None
    if len(value) < 24 or len(value) > 1024 or any(ord(char) < 32 for char in value):
        raise CommandError("Supply separate high-entropy database credentials of at least 24 characters.")
    return value


class Command(BaseCommand):
    help = "Provision restricted runtime and Tally reviewer roles on the named PostgreSQL database."

    def add_arguments(self, parser):
        for name in ("expected-database", "runtime-role", "runtime-password-file",
                     "reviewer-role", "reviewer-password-file"):
            parser.add_argument(f"--{name}", required=True)

    def handle(self, **options):
        runtime, reviewer = options["runtime_role"], options["reviewer_role"]
        names = (runtime, reviewer, AUTHORITY)
        if len(set(names)) != 3 or any(not re.fullmatch(r"(?!pg_)[a-z_][a-z_0-9]{0,62}", name) for name in names):
            raise CommandError("Use distinct PostgreSQL role names reserved for this deployment.")
        passwords = [read_secret(options[f"{role}_password_file"]) for role in ("runtime", "reviewer")]
        if passwords[0] == passwords[1]:
            raise CommandError("Use different runtime and reviewer credentials.")
        db = connections["default"]
        if db.vendor != "postgresql" or settings.DEBUG or db.force_debug_cursor:
            raise CommandError("Run with PostgreSQL and database debug logging disabled.")

        try:
            with transaction.atomic(), db.cursor() as cursor:
                cursor.execute("SELECT current_database(), session_user, current_user")
                database, session_user, current_user = cursor.fetchone()
                if database != options["expected_database"] or session_user != current_user or current_user in names:
                    raise CommandError("Database identity or provisioning account does not match.")
                cursor.execute("SELECT pg_advisory_xact_lock(hashtext('stockflow.tally.roles'))")
                cursor.execute("SET LOCAL log_statement = 'none'")
                cursor.execute("SET LOCAL log_min_error_statement = 'panic'")
                cursor.execute("SET LOCAL log_min_duration_statement = -1")
                for signature in FUNCTIONS:
                    cursor.execute("SELECT to_regprocedure(%s) IS NOT NULL", [f"public.{signature}"])
                    if not cursor.fetchone()[0]:
                        raise CommandError("Apply the protected Tally migrations as the database owner first.")

                for role, login in ((AUTHORITY, False), (runtime, True), (reviewer, True)):
                    self.ensure_role(cursor, role, login, reviewer)
                cursor.execute(sql.SQL("GRANT {} TO {}").format(sql.Identifier(AUTHORITY), sql.Identifier(reviewer)))
                accounts = sql.SQL(", ").join(map(sql.Identifier, (runtime, reviewer)))
                cursor.execute(sql.SQL("GRANT CONNECT ON DATABASE {} TO {}").format(sql.Identifier(database), accounts))
                cursor.execute(sql.SQL("GRANT USAGE ON SCHEMA public TO {}").format(accounts))
                for grant in (
                    "GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO {}",
                    "REVOKE INSERT, UPDATE, DELETE ON public.django_migrations FROM {}",
                    "GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO {}",
                ):
                    cursor.execute(sql.SQL(grant).format(sql.Identifier(runtime)))
                for signature in FUNCTIONS:
                    cursor.execute(sql.SQL(f"GRANT EXECUTE ON FUNCTION public.{signature} TO {{}}").format(sql.Identifier(AUTHORITY)))
                self.verify_boundary(cursor, runtime, reviewer)
                for role, secret in zip((runtime, reviewer), passwords):
                    verifier = encrypt_password(secret, role, db.connection, algorithm="scram-sha-256")
                    cursor.execute(sql.SQL("ALTER ROLE {} PASSWORD {}").format(sql.Identifier(role), sql.Literal(verifier)))
        except (DatabaseError, PostgreSQLError):
            raise CommandError("PostgreSQL rejected role provisioning. Changes were rolled back.") from None
        self.stdout.write(self.style.SUCCESS("Restricted PostgreSQL roles provisioned."))

    @staticmethod
    def ensure_role(cursor, role, login, reviewer):
        cursor.execute("""
            SELECT r.rolcanlogin, r.rolsuper OR r.rolcreaterole OR r.rolcreatedb OR r.rolreplication OR r.rolbypassrls,
                   ARRAY(SELECT CASE WHEN m.admin_option THEN parent.rolname || ':admin' ELSE parent.rolname END
                         FROM pg_auth_members m JOIN pg_roles parent ON m.roleid=parent.oid WHERE m.member=r.oid),
                   EXISTS(SELECT 1 FROM pg_shdepend WHERE refclassid='pg_authid'::regclass AND refobjid=r.oid AND deptype='o')
            FROM pg_roles r WHERE r.rolname=%s
        """, [role])
        existing = cursor.fetchone()
        if existing is None:
            access = sql.SQL("LOGIN" if login else "NOLOGIN")
            cursor.execute(sql.SQL("CREATE ROLE {} {} NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS").format(
                sql.Identifier(role), access))
            return
        can_login, privileged, memberships, owns_objects = existing
        permitted = {AUTHORITY} if role == reviewer else set()
        if can_login != login or privileged or owns_objects or set(memberships) - permitted:
            raise CommandError(f"Existing role {role} is incompatible with restricted provisioning.")

    @staticmethod
    def verify_boundary(cursor, runtime, reviewer):
        cursor.execute("""
            SELECT pg_has_role(%s, %s, 'MEMBER'), pg_has_role(%s, %s, 'MEMBER'),
                   has_schema_privilege(%s, 'public', 'CREATE') OR has_schema_privilege(%s, 'public', 'CREATE'),
                   EXISTS(SELECT 1 FROM pg_tables WHERE schemaname='public' AND
                          has_table_privilege(%s, format('%%I.%%I', schemaname, tablename),
                                              'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'))
        """, [runtime, AUTHORITY, reviewer, AUTHORITY, runtime, reviewer, reviewer])
        if cursor.fetchone() != (False, True, False, False):
            raise CommandError("Existing database grants violate the runtime and reviewer separation.")
        for signature in FUNCTIONS:
            cursor.execute("SELECT has_function_privilege(%s, %s, 'EXECUTE'), has_function_privilege(%s, %s, 'EXECUTE')",
                           [runtime, f"public.{signature}", reviewer, f"public.{signature}"])
            if cursor.fetchone() != (False, True):
                raise CommandError("A protected function has incompatible execution grants.")
