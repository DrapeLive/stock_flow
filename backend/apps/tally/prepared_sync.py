"""Read-only master import for the verified restored test company."""

import json
from datetime import timedelta
from uuid import uuid4

from django.conf import settings
from django.db import connection as database
from django.db.models import F
from django.utils import timezone
from rest_framework.exceptions import PermissionDenied, ValidationError
from rest_framework.response import Response
from rest_framework.views import APIView

from apps.business.datasets import commercial_operation, operating_context

from .authentication import TallyObservationAuthentication
from .connection_lifecycle import guid
from .master_sync import (
    ACTUAL_COMPONENTS, ACTUAL_CUSTOMERS, ACTUAL_SETUP, CATALOG_FIELDS, MAX_BYTES, MAX_ROWS,
    _component_result, _dependencies, _hash, validate_voucher_class_page, voucher_class_evidence,
)
from .models import (
    TallyCompanyConnection, TallyLedger, TallyLedgerGroup, TallyMasterCheckpoint, TallyOutstandingSnapshot,
    TallySyncRequest, TallySyncRun, TallyUnitOfMeasure, TallyVoucherType,
)
from .permissions import IsTallyAgent
from .services import upload_ledgers, upsert_groups, upsert_units, upsert_voucher_types


KIND = "PREPARED_CUSTOMER_MASTERS"
COMPONENTS = {"ledger_groups", "ledgers"}
LIFETIME = timedelta(minutes=3)


def _page_count(component):
    return max(1, (component["count"] + MAX_ROWS - 1) // MAX_ROWS)


def approved_baseline(brand_id):
    scope = getattr(settings, "TALLY_PREPARED_LEDGER_BASELINE", {})
    if (not scope or brand_id != scope["brand"]
            or (database.settings_dict["NAME"], database.settings_dict["HOST"]) != (scope["database"], scope["database_host"])
            or any(getattr(settings, flag, False) for flag in (
                "TALLY_OUTBOUND_WRITES_ENABLED", "TALLY_INVOICE_WRITES_ENABLED", "TALLY_LEDGER_WRITES_ENABLED", "TALLY_TEST_IMPORT_ENABLED",
                "TALLY_OPTIONAL_VOUCHER_ENABLED", "TALLY_SYNTHETIC_FLEET_ENABLED",
            ))):
        return None
    profile = scope.get("profile", ACTUAL_CUSTOMERS)
    if profile not in (ACTUAL_CUSTOMERS, ACTUAL_SETUP) or scope["components"].keys() != ACTUAL_COMPONENTS[profile]:
        return None
    return scope


def active_test_scope(context):
    scope = approved_baseline(context.brand_id)
    if (scope and context.managed and not context.paused and context.dataset_id == scope["dataset"]
            and getattr(settings, "TALLY_READ_ONLY_WORKSPACE_SWITCH_ENABLED", False)):
        return scope
    return {}


def prepared_scope(brand_id, connection_id):
    scope = approved_baseline(brand_id)
    if not scope or str(connection_id) != str(scope["connection"]):
        return None
    context = operating_context(brand_id)
    active = bool(active_test_scope(context))
    if (not active and context.event_scope != scope["workspace"]) or context.paused:
        return None
    technical = TallyCompanyConnection.objects.filter(
        pk=scope["connection"], company_id=brand_id, dataset_id=scope["dataset"], dataset__brand_id=brand_id,
        dataset__status="ACTIVE" if active else "PREPARING",
        dataset__mode="TALLY", dataset__verified_tally_company_guid=scope["company_guid"],
        dataset_verified_at__isnull=False, dataset_verification_source="CONNECTOR_XML", dataset_observed_guid=scope["company_guid"],
        is_enabled=True, retired_at__isnull=True, status="PENDING", agent__pk=scope["agent"],
        agent__is_preparation_only=True, agent__is_active=True, agent__revoked_at__isnull=True,
    ).exclude(agent__token_hash="").first()
    return (technical, scope) if technical else None


def require_prepared_agent(run, agent):
    approved = prepared_scope(run.company_id, run.connection_id)
    if not approved or agent.pk != approved[1]["agent"] or run.agent_id != agent.pk:
        raise PermissionDenied("This installation cannot publish to the prepared company.")


def requests_for(technical):
    return TallySyncRequest.objects.filter(connection=technical, company_id=technical.company_id,
        workspace_revision=operating_context(technical.company_id).provenance, scheduling__kind=KIND)


def queue_prepared(technical, actor=None):
    requests = requests_for(technical)
    pending = requests.filter(status__in=("QUEUED", "CLAIMED")).first()
    if pending:
        return pending, False
    return requests.create(company_id=technical.company_id, connection=technical,
        workspace_revision=operating_context(technical.company_id).provenance,
        requested_by=actor, scheduling={"kind": KIND}), True


def expire_prepared_claim(technical):
    now = timezone.now()
    expired = requests_for(technical).filter(status="CLAIMED", claim_expires_at__lte=now)
    TallySyncRun.objects.filter(pk__in=expired.values("sync_run_id"), status="RUNNING").update(status="FAILED", completed_at=now)
    return expired.update(status="FAILED", completed_at=now,
                          error_message="The last read did not complete. Check Tally and request a new sync when it is ready.")


class PreparedMasterConnectorView(APIView):
    authentication_classes = [TallyObservationAuthentication]
    permission_classes = [IsTallyAgent]

    def post(self, request):
        agent = request.auth
        if not isinstance(request.data, dict):
            raise ValidationError("Expected a prepared master request.")
        with commercial_operation(agent.company.pk) as context:
            approved = prepared_scope(agent.company.pk, agent.connection_id)
            if not approved or approved[1]["agent"] != agent.pk:
                raise PermissionDenied("A verified read-only import is unavailable for this installation.")
            technical, scope = approved
            profile = scope.get("profile", ACTUAL_CUSTOMERS)
            now = timezone.now()
            if not technical.connector_last_seen_at or technical.connector_last_seen_at < now - timedelta(seconds=30):
                TallyCompanyConnection.objects.filter(pk=technical.pk).update(connector_last_seen_at=now)
            action = request.data.get("action")
            if action == "status":
                return Response({"enabled": True})
            if action == "claim":
                expired = expire_prepared_claim(technical)
                queue = requests_for(technical)
                if expired or queue.filter(status="CLAIMED").exists():
                    return Response({"request": None})
                if request.data.get("manual") is True:
                    queue_prepared(technical)
                job = queue.filter(status="QUEUED").first()
                if not job:
                    return Response({"request": None})
                job.status = "CLAIMED"
                job.claimed_by = str(uuid4())
                job.claimed_at = timezone.now()
                job.claim_expires_at = job.claimed_at + LIFETIME
                run = TallySyncRun.objects.create(company_id=technical.company_id, connection=technical, agent=agent,
                    workspace_revision=context.provenance, source_snapshot_at=job.claimed_at,
                    total_ledger_count=scope["components"]["ledgers"]["count"],
                    expected_batches=sum(_page_count(component) for component in scope["components"].values()))
                job.sync_run = run
                job.save(update_fields=["status", "claimed_by", "claimed_at", "claim_expires_at", "sync_run"])
                TallyOutstandingSnapshot.objects.create(company_id=technical.company_id, connection=technical,
                    sync_run=run, snapshot_at=job.claimed_at,
                    reconciliation={"master_capture": {"source": {"version": profile, "epoch": scope["epoch"],
                        "company_guid": scope["company_guid"]},
                        "components": {key: {"records": part["count"]} for key, part in scope["components"].items()}},
                        "preparation_only": True})
                return Response({"request": job.pk, "claim": job.claimed_by, "profile": profile,
                    "observe_voucher_classes": profile == ACTUAL_SETUP, **{
                    key: scope[key] for key in ("company_guid", "epoch", "components", "endpoint", "data_directory", "provider_version")
                }})

            request_id = request.data.get("request")
            if type(request_id) is not int or not isinstance(request.data.get("claim"), str):
                raise ValidationError("The original preparation claim is required.")
            job = requests_for(technical).filter(pk=request_id, claimed_by=request.data["claim"], sync_run__agent=agent).first()
            if not job:
                raise PermissionDenied("The original preparation claim is required.")
            if action == "finish" and job.status == "COMPLETED":
                return Response({"status": "COMPLETED", "ledgers": job.sync_run.total_ledger_count})
            if job.status != "CLAIMED" or job.claim_expires_at <= timezone.now():
                raise PermissionDenied("This preparation claim is closed.")
            if action == "page":
                return self.stage(job.sync_run, request.data.get("page"), scope["components"])
            if action == "finish":
                return self.complete(job, agent, scope)
            if action == "fail":
                now = timezone.now()
                TallySyncRun.objects.filter(pk=job.sync_run_id).update(status="FAILED", completed_at=now)
                job.status = "FAILED"
                job.completed_at = now
                job.error_message = "Ledger import stopped. Check the approved Tally company and the connector status before retrying."
                job.save(update_fields=["status", "completed_at", "error_message"])
                return Response({"status": "FAILED"})
            raise ValidationError("Unknown prepared master action.")

    @staticmethod
    def stage(run, page, reference):
        if not isinstance(page, dict) or set(page) - {"voucher_classes"} != {
            "window", "component", "page", "lower", "upper", "terminal", "records",
        }:
            raise ValidationError("Invalid prepared master page.")
        component, number, entries = page["component"], page["page"], page["records"]
        if (not isinstance(component, str) or component not in reference or type(number) is not int
                or not isinstance(entries, list) or type(page["terminal"]) is not bool
                or not isinstance(page["window"], str) or not guid(page["window"])
                or any(type(page[key]) is not int or page[key] != 0 for key in ("lower", "upper"))
                or len(entries) > MAX_ROWS or len(json.dumps(page, ensure_ascii=False).encode()) > MAX_BYTES):
            raise ValidationError("Invalid prepared master page scope.")
        page_counts = {name: _page_count(part) for name, part in reference.items()}
        expected = page_counts[component]
        if (not 0 <= number < expected or page["terminal"] != (number + 1 == expected)
                or len(entries) != min(MAX_ROWS, reference[component]["count"] - number * MAX_ROWS)):
            raise ValidationError("Invalid prepared master page range.")
        validate_voucher_class_page(page, allowed="voucher_types" in reference)
        offset = sum(count for name, count in page_counts.items() if name < component)
        digest = _hash(page)
        previous = run.batches.filter(batch_index=offset + number).first()
        if previous:
            if previous.payload_hash != digest:
                raise ValidationError("A repeated master page differed from the saved page.")
        else:
            run.batches.create(batch_index=offset + number, payload_hash=digest, record_count=len(entries), master_page=page)
            TallySyncRun.objects.filter(pk=run.pk).update(
                received_batches=F("received_batches") + 1,
                received_ledger_count=F("received_ledger_count") + (len(entries) if component == "ledgers" else 0),
            )
        return Response({"received": True})

    @staticmethod
    def complete(job, agent, scope):
        run = job.sync_run
        invoice_setup = scope.get("profile") == ACTUAL_SETUP
        capture, changes = {"stock_groups": {}, "units": {}, "stock_masters": {}}, {}
        pages = [batch.master_page for batch in run.batches.order_by("batch_index")]
        if not pages or len({page["window"] for page in pages}) != 1:
            raise ValidationError("A complete capture from one verified window is required.")
        for component, terminal in scope["components"].items():
            component_pages = [page for page in pages if page["component"] == component]
            entries = [entry for page in component_pages for entry in page["records"]]
            if len(entries) != terminal["count"] or _hash(entries) != terminal["digest"]:
                raise ValidationError("Tally master detail differs from the approved reference.")
            spec = {"pages": len(component_pages), "records": len(entries), "digest": _hash(component_pages),
                    "strategy": "FULL", "lower": 0, "upper": 0}
            capture[component], changes[component] = _component_result(component, spec, component_pages, {},
                run.connection.dataset_observed_guid, CATALOG_FIELDS.get(component) if invoice_setup else None)
        usable = _dependencies(capture, run.connection.dataset_observed_guid, catalog=invoice_setup)
        if any(usable[key] != set(changes[key]) for key in changes):
            raise ValidationError("A master record lacks a verified dependency.")
        upsert_groups(run, changes["ledger_groups"].values(), native_company=run.connection.dataset_observed_guid)
        upload_ledgers(run, 0, changes["ledgers"].values(), staged_master=True, prepared_agent=agent)
        models = [(TallyLedgerGroup, "ledger_groups"), (TallyLedger, "ledgers")]
        if invoice_setup:
            upsert_units(run, changes["units"].values())
            upsert_voucher_types(run, changes["voucher_types"].values())
            models.extend(((TallyUnitOfMeasure, "units"), (TallyVoucherType, "voucher_types")))
        for model, key in models:
            if model.objects.filter(connection=run.connection).count() != scope["components"][key]["count"]:
                raise ValidationError("The prepared projection contains records outside the verified capture.")
        now = timezone.now()
        count = len(changes["ledgers"])
        TallySyncRun.objects.filter(pk=run.pk).update(status="COMPLETED", completed_at=now,
            expected_batches=len(pages), received_batches=len(pages), total_ledger_count=count, received_ledger_count=count)
        if invoice_setup and run.workspace_revision is not None:
            for component, records in capture.items():
                evidence = {"records": records, "usable": dict.fromkeys(
                    (key.replace("-", "") for key in usable[component]), True)}
                if component == "voucher_types" and any("voucher_classes" in page for page in pages):
                    evidence.update(voucher_class_evidence(pages))
                TallyMasterCheckpoint.objects.update_or_create(
                    connection=run.connection, workspace_revision=run.workspace_revision, component=component,
                    defaults={"baseline": run, "publication": run,
                        "source": run.snapshot.reconciliation["master_capture"]["source"], "cursor": 0,
                        "evidence": evidence, "digest": _hash(evidence), "recovery_reason": ""})
        job.status = "COMPLETED"
        job.completed_at = now
        job.save(update_fields=["status", "completed_at"])
        TallyCompanyConnection.objects.filter(pk=run.connection_id).update(last_successful_sync_at=now)
        return Response({"status": "COMPLETED", "ledgers": count})
