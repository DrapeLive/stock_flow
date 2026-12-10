"""Apply independently signed synthetic customer evidence through durable company onboarding."""

from hashlib import sha256
from pathlib import Path

from django.conf import settings
from django.contrib.auth import get_user_model
from django.core import signing
from rest_framework.exceptions import PermissionDenied, ValidationError

from apps.business.datasets import commercial_operation

from . import company_onboarding as authority
from .master_sync import ACTUAL_CUSTOMERS
from .models import TallySyncRequest


CONTRACT = "SYNTHETIC_XML_CUSTOMER_ONBOARDING_V1"


def signed_reference(registry, filename, contract):
    # The reference directory belongs to the verifier. The connector supplies no signing material or path.
    folder, secret = registry.get("reference_directory"), registry.get("reference_key")
    if not isinstance(folder, str) or not isinstance(secret, str) or len(secret) < 32:
        return None
    path = Path(folder) / filename
    try:
        with path.open("rb") as reference:
            packet = reference.read(32769)
        if len(packet) > 32768:
            return None
        body = signing.loads(packet.decode("ascii"), key=secret, salt=contract, max_age=3600, fallback_keys=[])
    except (OSError, ValueError, signing.BadSignature):
        return None
    return {**body, "evidence_digest": sha256(packet).hexdigest()} if isinstance(body, dict) else None


def _reference(registry, technical, state, key):
    body = signed_reference(registry, f"{technical.dataset_observed_guid}.signed", CONTRACT)
    if body is None or any(body.get(field) != expected for field, expected in {
            "contract": CONTRACT, "brand": technical.company_id, "company": technical.name,
            "company_guid": str(technical.dataset_observed_guid), "installation": key,
            "credential": state.scope["credential"], "revision": state.workspace_revision,
            "profile": ACTUAL_CUSTOMERS, "provider_edition": "Synthetic",
            "provider_version": registry.get("provider_version"),
    }.items()):
        return None
    return body


def registry_for(agent):
    registry = getattr(settings, "TALLY_SYNTHETIC_ONBOARDING", {})
    if (isinstance(registry, dict) and registry.get("contract") == CONTRACT
            and getattr(settings, "TALLY_SYNTHETIC_LIFECYCLE_ENABLED", False)
            and authority.enabled() and agent.is_preparation_only):
        from .invoice_rehearsal import _require_disposable_database

        try:
            _require_disposable_database()
        except ValidationError:
            return None
        return registry
    return None


def advance(request, agent):
    registry = registry_for(agent)
    if not registry:
        return
    technical = authority._technical(agent.company.pk, agent.connection.dataset_id)
    if not technical or technical.dataset.status != "PREPARING" or technical.agent.pk != agent.pk:
        return

    from .prepared_sync import PreparedMasterConnectorView

    with commercial_operation(technical.company_id) as context:
        state, key = authority.installation(technical)
        if not state or state.workspace_revision != context.revision or state.pause:
            return
        PreparedMasterConnectorView.require_installation(technical, request, owner=key)
        approved = authority._latest_preparation(technical)
        if approved:
            scope = approved.details["scope"]
            target_revision = 1 if context.legacy else context.revision + 2
            if (scope.get("automatic_contract") != CONTRACT or approved.details["source_revision"] != context.revision
                    or approved.actor_id != registry.get("reviewer") or not authority.preparation(technical)
                    or authority.activation_scope(context.brand_id, technical.dataset_id, target_revision)):
                return
            if not TallySyncRequest.objects.filter(
                    company_id=context.brand_id, connection=technical, status="COMPLETED",
                    sync_run__status="COMPLETED", sync_run__agent=agent, sync_run__workspace_revision=context.provenance,
                    sync_run__snapshot__reconciliation__master_capture__preparation_decision=approved.pk).exists():
                return
            actor = approved.actor_id
            decision = authority.ACTIVATE
            details = {"source_revision": context.revision, "request": approved.details["request"],
                       "preparation": approved.pk, "target_revision": target_revision,
                       "adopt_active": False}
        else:
            if authority._events(technical).filter(action=authority.REVOKE).exists():
                return
            reference = _reference(registry, technical, state, key)
            if not reference:
                return
            enrollment = authority._events(technical).filter(action="SETUP_PAIRING_REDEEMED").order_by("-pk").first()
            actor = registry.get("reviewer")
            users = get_user_model().objects.filter(brand_id=context.brand_id, is_active=True, role="ADMIN")
            if (type(actor) is not int or not enrollment or enrollment.actor_id == actor
                    or not users.filter(pk=actor, is_staff=True, is_superuser=True).exists()
                    or not users.filter(pk=enrollment.actor_id).exists()):
                return
            scope = authority._scope(technical, reference, state, key)
            scope["automatic_contract"] = CONTRACT
            details = {"source_revision": context.revision}
            nomination = authority._events(technical).filter(action=authority.REQUEST, details=details).first()
            if not nomination:
                nomination = authority._events(technical).create(company_id=context.brand_id, connection=technical,
                    actor_id=enrollment.actor_id, action=authority.REQUEST, details=details)
            if nomination.actor_id == actor:
                return
            decision = authority.PREPARE
            details.update(request=nomination.pk, scope=scope)

    # The separate reviewer session acquires the Brand lock in the existing database guard.
    try:
        authority.record_decision(technical.company_id, technical.pk, actor, decision, details)
    except PermissionDenied:
        if not authority._events(technical).filter(action=decision, actor_id=actor,
                details__source_revision=details["source_revision"], details__request=details["request"]).exists():
            raise
