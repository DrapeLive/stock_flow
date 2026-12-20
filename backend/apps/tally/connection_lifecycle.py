"""Identity and provisioning rules shared by ordinary pairing entry points."""

import re
from uuid import UUID

from django.db.models import Q, Value
from django.db.models.functions import Lower, Replace
from rest_framework.exceptions import PermissionDenied, ValidationError

from apps.business.datasets import operating_context

from .models import TallyCompanyConnection


def guid(value):
    try:
        parsed = UUID(str(value))
    except (TypeError, ValueError):
        return None
    return parsed if parsed.int else None


def master_record_id(value, company_guid=None):
    if key := guid(value):
        return str(key)
    if isinstance(value, str) and company_guid:
        key = value.lower()
        prefix = f"{company_guid}-"
        if key.startswith(prefix) and re.fullmatch(r"[0-9a-f]{8}", key[len(prefix):]):
            return key
    return None


def normalized_guid(field):
    """Match persisted UUID spellings without depending on database collation."""
    value = Lower(field)
    for part in ("urn:uuid:", "{", "}", "-"):
        value = Replace(value, Value(part), Value(""))
    return value


def matches_identifier(connection, supplied):
    """Compare the registered identifier. Company labels are only display data."""
    expected = connection.external_id
    expected_guid = guid(expected)
    return expected_guid == guid(supplied) if expected_guid else expected == supplied


def eligible_technical_rows(queryset):
    return queryset.filter(is_enabled=True, retired_at__isnull=True).exclude(status="DISABLED")


def pairing_connection(company, identifier):
    """Resolve inside the caller's Brand-locked commercial operation."""
    from .operating_scope import operational_connections

    identifier = identifier.strip()
    if not identifier or len(identifier) > 200:
        raise ValidationError({"external_id": "A stable company identifier is required."})
    context = operating_context(company.pk)
    if not context.available:
        raise PermissionDenied("An operational business workspace is required for pairing.")
    if not context.legacy:
        candidate = operational_connections(company.pk).first()
        if candidate and matches_identifier(candidate, identifier):
            return candidate
        raise PermissionDenied("Use the approved company lifecycle for a different company.")
    registered = TallyCompanyConnection.objects.filter(company=company)
    retained_identity = any(matches_identifier(row, identifier) for row in
                            registered.filter(retired_at__isnull=False).only("external_id"))
    if retained_identity:
        raise PermissionDenied("A retired connection requires verified restoration.")
    candidates = list(registered.filter(retired_at__isnull=True).order_by("pk")[:2])
    if not candidates:
        return TallyCompanyConnection.objects.create(company=company, external_id=identifier)
    candidate = candidates[0]
    if (len(candidates) == 1 and candidate.dataset_id is None and candidate.is_enabled
            and candidate.status != "DISABLED" and matches_identifier(candidate, identifier)):
        return candidate
    raise PermissionDenied("Resolve the existing company through the approved lifecycle before pairing another.")


def retire_inactive_company(connection, context, actor):
    from django.utils import timezone

    from apps.business.models import CommercialDataset
    from apps.sync.events import record_change

    from . import fleet
    from .models import (
        TallyAgent, TallyInvoiceSyncJob, TallyLedgerSyncJob, TallyManagementAudit, TallySyncRequest, TallySyncRun,
    )
    from .scheduling import WorkBlocked

    dataset = connection.dataset
    if dataset.brand_id != context.brand_id or dataset.mode != CommercialDataset.Mode.TALLY:
        raise WorkBlocked("The connection is outside this Tally workspace.")
    if dataset.status == CommercialDataset.Status.ACTIVE or dataset.pk == context.dataset_id:
        raise WorkBlocked("Switch to another workspace before deleting the active Tally company.")
    if connection.retired_at is not None:
        return

    scope = {"company_id": context.brand_id, "connection": connection}
    requests = TallySyncRequest.objects.filter(**scope)
    agent = TallyAgent.objects.select_for_update().filter(connection=connection).first()
    states = list(connection.fleet_states.select_for_update().order_by("pk"))
    if (connection.status == "SYNCING" or requests.filter(status="CLAIMED").exists()
            or TallySyncRun.objects.filter(**scope, status="RUNNING").exists()
            or any(entry.get("window") for state in states for entry in state.installations.values())):
        raise WorkBlocked("Wait for this company's synchronization or connector work to finish before deleting it.")
    unresolved_invoices = (fleet.HOLD | Q(status="QUEUED") | Q(reconciliation_details__has_key="observation_window")
                           | (Q(status="OPTIONAL_PENDING") & ~Q(voucher_state="OPTIONAL_PENDING")))
    if (TallyInvoiceSyncJob.objects.filter(unresolved_invoices, **scope).exists()
            or TallyLedgerSyncJob.objects.filter(fleet.HOLD | Q(status__in=("APPROVED", "QUEUED")), **scope).exists()):
        raise WorkBlocked("Resolve this company's pending or uncertain accounting work before deleting it.")

    provisioned = agent and agent.is_active and not agent.revoked_at and (agent.token_hash or agent.registration_key_hash)
    if provisioned and not (agent.is_preparation_only and dataset.status == CommercialDataset.Status.PREPARING):
        drained = [state for state in states if fleet.current_credential(state, historical=True)]
        if len(drained) != 1 or drained[0].pause.get("purpose") != "RETIREMENT":
            raise WorkBlocked("This company's original connector fleet must be drained before it can be deleted.")
        fleet.verified_drain(drained[0], drained[0].pause.get("id"), historical=True)

    now = timezone.now()
    stopped = requests.filter(status="QUEUED", workspace_revision=context.provenance).update(status="FAILED", completed_at=now,
        error_message="Synchronization stopped because the Tally company was removed.")
    if agent:
        agent.revoke()
        agent.registration_key_hash = ""
        agent.save(update_fields=["revoked_at", "is_active", "token_hash", "token_prefix", "registration_key_hash"])
    connection.retired_at = now
    connection.is_enabled = False
    connection.save(update_fields=["retired_at", "is_enabled", "updated_at"])
    TallyManagementAudit.objects.create(**scope, actor=actor, action="CONNECTION_REMOVED", details={
        "dataset_id": dataset.pk, "connection_id": connection.pk, "workspace_revision": context.revision,
        "queued_reads_stopped": stopped,
    })
    record_change(context.brand_id, "tally_status", connection.pk, "updated", "administrators")
