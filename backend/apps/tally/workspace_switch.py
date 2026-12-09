"""Mobile workspace selection for verified, read-only Tally imports."""

import json
from collections import Counter

from django.conf import settings
from django.core import signing
from django.db import IntegrityError, connection
from django.db.models import F
from django.utils import timezone
from rest_framework.exceptions import NotFound, PermissionDenied, ValidationError
from rest_framework.response import Response
from rest_framework.views import APIView

from apps.business.commercial_views import check_workspace
from apps.business.datasets import COMMERCIAL_PROTOCOL, _load_operating_context, commercial_operation
from apps.business.historical_ownership import ORDER_SWITCH_REASONS
from apps.business.models import CommercialDataset
from apps.customers.models import Customer
from apps.orders.models import Order
from apps.sync.events import batch_customer_publication_changes

from . import fleet
from .customer_workflow import _publish_customers, company_customers
from .master_sync import _hash
from .models import CompanyIdentityEvidence, TallyCompanyConnection, TallyLedger, TallyLedgerGroup, TallyManagementAudit, TallySyncRequest
from .operating_scope import operational_connections
from .permissions import IsTallyAdmin
from .prepared_sync import KIND, COMPONENTS, approved_baseline
from .switching_readiness import _readiness_in_snapshot


SALT = "stockflow.mobile-workspace-switch"
SWITCHED = "MOBILE_WORKSPACE_SWITCHED"


def workspace_switch_enabled(brand_id):
    return (getattr(settings, "TALLY_READ_ONLY_WORKSPACE_SWITCH_ENABLED", False)
            and connection.vendor == "postgresql" and bool(approved_baseline(brand_id)))


def _approved(actor):
    if not actor.is_active or not actor.brand_id:
        raise PermissionDenied("An active workspace administrator is required.")
    if not workspace_switch_enabled(actor.brand_id):
        raise PermissionDenied("Workspace switching is unavailable on this backend.")
    return approved_baseline(actor.brand_id)


def _masters(destination, scope):
    if destination.pk != scope["dataset"]:
        return None
    technical = TallyCompanyConnection.objects.filter(
        pk=scope["connection"], company_id=scope["brand"], dataset=destination, is_enabled=True,
        retired_at__isnull=True, dataset_observed_guid=destination.verified_tally_company_guid,
        dataset_verified_at__isnull=False, dataset_verification_source="CONNECTOR_XML",
        agent__pk=scope["agent"], agent__is_active=True, agent__revoked_at__isnull=True,
    ).exclude(status="DISABLED").exclude(agent__token_hash="").first()
    if not technical or technical.dataset_verification_connector != technical.agent.identifier:
        return None
    if str(technical.dataset_observed_guid) != scope["company_guid"]:
        return None
    if CompanyIdentityEvidence.objects.filter(challenge__brand_id=scope["brand"], challenge__connection=technical,
            decision=CompanyIdentityEvidence.Decision.MISMATCH, observed_at__gte=technical.dataset_verified_at).exists():
        return None
    job = TallySyncRequest.objects.filter(company_id=scope["brand"], connection=technical, scheduling__kind=KIND
        ).select_related("sync_run__snapshot").order_by("-pk").first()
    if (not job or job.status != "COMPLETED" or not job.sync_run_id
            or (job.sync_run.company_id, job.sync_run.connection_id, job.sync_run.agent_id, job.sync_run.status)
            != (scope["brand"], technical.pk, scope["agent"], "COMPLETED")
            or not hasattr(job.sync_run, "snapshot")
            or job.sync_run.snapshot.reconciliation.get("preparation_only") is not True):
        return None
    rows = {key: [] for key in COMPONENTS}
    for batch in job.sync_run.batches.order_by("batch_index"):
        page = batch.master_page
        if not isinstance(page, dict) or page.get("component") not in scope["components"]:
            return None
        if page["component"] in rows:
            rows[page["component"]].extend(page["records"])
    groups = TallyLedgerGroup.objects.filter(connection=technical, company_id=scope["brand"])
    ledgers = TallyLedger.objects.filter(connection=technical, company_id=scope["brand"])
    for key, members in (("ledger_groups", groups), ("ledgers", ledgers)):
        expected = scope["components"][key]
        if (len(rows[key]) != expected["count"] or _hash(rows[key]) != expected["digest"]
                or set(members.values_list("external_id", flat=True)) != {row["identity"] for row in rows[key]}):
            return None
    return job.sync_run, ledgers


def _describe(dataset):
    return {"id": dataset.pk, "name": dataset.name, "mode": dataset.mode, "status": dataset.status}


def _legacy_archive_preview(brand_id, actor_id, destination):
    if not getattr(settings, "TALLY_RESTORED_LEGACY_ARCHIVE_ENABLED", False):
        return None
    with connection.cursor() as cursor:
        cursor.execute("SELECT to_regprocedure('stockflow_restore_archive.census(bigint,bigint,bigint)')")
        if cursor.fetchone()[0] is None:
            return None
        cursor.execute("SELECT stockflow_restore_archive.census(%s,%s,%s)::text",
                       [brand_id, actor_id, destination.pk])
        payload = cursor.fetchone()[0]
    return json.loads(payload) if payload else None


def _preview(context, destination, scope, actor_id):
    brand_id = context.brand_id
    customers = context.scope(company_customers(brand_id))
    orders = context.scope(Order.objects.filter(customer__in=customers))
    source = {"id": None, "name": "Existing StockFlow data", "mode": context.mode, "status": "ACTIVE"}
    if context.dataset_id:
        source = _describe(CommercialDataset.objects.get(pk=context.dataset_id, brand_id=brand_id))
    blockers = Counter()
    retained_count = 0
    source_fingerprint = None
    archive = {"customers": customers.count(), "orders": orders.count()}
    if context.legacy:
        retained_count = orders.filter(status__in=ORDER_SWITCH_REASONS).count()
        approval = _legacy_archive_preview(brand_id, actor_id, destination)
        if not approval or archive != {key: approval[key] for key in archive} or retained_count != approval["open_orders"]:
            blockers["LEGACY_ARCHIVE_REQUIRED"] += 1
        else:
            source_fingerprint = approval["fingerprint"]
    elif not context.available or destination.pk == context.dataset_id:
        blockers["SELECT_ANOTHER_WORKSPACE"] += 1
    else:
        readiness = _readiness_in_snapshot(brand_id, archive_open_orders=True)
        source_fingerprint = readiness["fingerprint"]
        retained_count = len(readiness["retained_open_order_ids"])
        blockers.update(row["code"] for key in ("operational", "identity", "historical") for row in readiness[key])
        if fleet.monitor_exists(brand_id):
            blockers["MANAGED_FLEET_LIFECYCLE_REQUIRED"] += 1
        if context.mode == CommercialDataset.Mode.TALLY and context.dataset_id != scope["dataset"]:
            blockers["CURRENT_TALLY_LIFECYCLE_REQUIRED"] += 1
    if context.paused:
        blockers["COMMERCIAL_MAINTENANCE"] = 1
    if TallySyncRequest.objects.filter(company_id=brand_id, status__in=("QUEUED", "CLAIMED")).exists():
        blockers["SYNC_IN_PROGRESS"] += 1
    if (destination.status == CommercialDataset.Status.PREPARING and destination.mode != CommercialDataset.Mode.TALLY
            or destination.status == CommercialDataset.Status.ACTIVE):
        blockers["DESTINATION_NOT_READY"] += 1

    masters = _masters(destination, scope) if destination.mode == CommercialDataset.Mode.TALLY else None
    if destination.mode == CommercialDataset.Mode.TALLY and masters is None:
        blockers["VERIFIED_LEDGER_SYNC_REQUIRED"] += 1
    destination_customers = Customer.objects.filter(company_id=brand_id, dataset=destination)
    if destination_customers.filter(import_status="REVIEW").exists():
        blockers["DESTINATION_CUSTOMER_REVIEW_REQUIRED"] += 1
    if masters:
        _, ledgers = masters
        preparing = destination.status == CommercialDataset.Status.PREPARING
        if (preparing and (destination_customers.exists() or ledgers.filter(customer__isnull=False).exists())) or (
            not preparing and (
                ledgers.filter(is_customer=True).exclude(
                    customer__company_id=brand_id, customer__dataset=destination, customer__tally_ledger_id=F("pk"),
                ).exists() or destination_customers.filter(source="TALLY").exclude(tally_ledger__in=ledgers).exists()
            )
        ):
            blockers["DESTINATION_CUSTOMER_REVIEW_REQUIRED"] += 1
    return {
        "current": source, "destination": _describe(destination), "workspace": context.metadata(),
        "archive": {**archive, "open_orders": retained_count},
        "initial_migration": context.legacy,
        "destination_customers": masters[1].filter(is_customer=True).count() if masters else destination_customers.count(),
        "blockers": [{"code": code, "count": count} for code, count in sorted(blockers.items())],
    }, {"source": source_fingerprint, "run": masters[0].pk if masters else None}, masters


class WorkspaceSwitchView(APIView):
    permission_classes = [IsTallyAdmin]

    def get(self, request, dataset_id=None):
        scope = _approved(request.user)
        with commercial_operation(scope["brand"], allow_paused=True) as context:
            datasets = CommercialDataset.objects.filter(brand_id=scope["brand"]).order_by("name", "pk")
            if dataset_id is None:
                return Response({"workspace": context.metadata(), "datasets": [_describe(row) for row in datasets]})
            destination = self.destination(datasets, dataset_id)
            preview, proof, _ = _preview(context, destination, scope, request.user.pk)
            if not preview["blockers"]:
                preview["confirmation"] = signing.dumps(
                    {"actor": request.user.pk, "preview": preview, "proof": proof}, salt=SALT,
                )
            return Response(preview)

    def post(self, request, dataset_id=None):
        scope = _approved(request.user)
        if (dataset_id is None or not isinstance(request.data, dict)
                or request.headers.get("X-StockFlow-Commercial-Protocol") != str(COMMERCIAL_PROTOCOL)
                or request.data.get("archive_current") is not True):
            raise ValidationError("Confirm the archive preview using the current app.")
        try:
            confirmation = request.data.get("confirmation")
            approved = signing.loads(confirmation if isinstance(confirmation, str) else "", salt=SALT, max_age=300)
        except signing.BadSignature as exc:
            raise ValidationError("The switch preview expired. Review it again.") from exc
        with commercial_operation(scope["brand"]) as context:
            check_workspace(request, context)
            datasets = CommercialDataset.objects.filter(brand_id=scope["brand"])
            destination = self.destination(datasets, dataset_id)
            preview, proof, masters = _preview(context, destination, scope, request.user.pk)
            if preview["blockers"] or approved != {"actor": request.user.pk, "preview": preview, "proof": proof}:
                raise ValidationError("Workspace readiness changed. Review the archive preview again.")
            now = timezone.now()
            if masters and destination.status == CommercialDataset.Status.PREPARING:
                run, ledgers = masters
                with batch_customer_publication_changes(scope["brand"], destination.pk):
                    _publish_customers(run, ledger_ids=ledgers.filter(is_customer=True).values_list("pk", flat=True))
                if ledgers.filter(is_customer=True).exclude(
                    customer__dataset=destination, customer__company_id=scope["brand"], customer__tally_ledger_id=F("pk"),
                ).exists():
                    raise ValidationError("Customer publication did not match the verified ledger identities.")
            archive_id = context.dataset_id
            if context.legacy:
                try:
                    with connection.cursor() as cursor:
                        cursor.execute("SELECT stockflow_restore_archive.apply(%s,%s,%s,%s)",
                            [scope["brand"], request.user.pk, destination.pk, proof["source"]])
                        archive_id = cursor.fetchone()[0]
                except IntegrityError as exc:
                    raise ValidationError("The archive preview changed. Review the migration again.") from exc
            else:
                datasets.filter(pk=archive_id).update(status="ARCHIVED", archived_at=now)
                datasets.filter(pk=destination.pk).update(status="ACTIVE", activated_at=now, archived_at=None)
            updated = _load_operating_context(scope["brand"])
            expected = [masters[0].connection_id] if masters else []
            expected_revision = 1 if context.legacy else context.revision + 2
            if (updated.dataset_id != destination.pk or updated.revision != expected_revision
                    or list(operational_connections(scope["brand"], context=updated).values_list("pk", flat=True)) != expected):
                raise ValidationError("The workspace did not switch.")
            TallyManagementAudit.objects.create(company_id=scope["brand"], actor=request.user,
                connection=masters[0].connection if masters else None, action=SWITCHED, details={
                    "previous_dataset_id": archive_id, "dataset_id": destination.pk,
                    "workspace_revision": updated.revision, "archive": preview["archive"], "proof": proof,
                })
            return Response({"workspace": updated.metadata(), "active": {**_describe(destination), "status": "ACTIVE"}})

    @staticmethod
    def destination(datasets, dataset_id):
        dataset = datasets.filter(pk=dataset_id).first()
        if not dataset:
            raise NotFound("Workspace not found.")
        return dataset
