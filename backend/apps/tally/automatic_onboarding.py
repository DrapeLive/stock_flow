"""Advance durable company onboarding using enrolled connector or synthetic test evidence."""

from datetime import timedelta
from hashlib import sha256
from pathlib import Path
from re import fullmatch
from uuid import NAMESPACE_URL, uuid5

from django.conf import settings
from django.contrib.auth import get_user_model
from django.core import signing
from django.utils import timezone
from django.utils.dateparse import parse_datetime
from rest_framework.exceptions import PermissionDenied, ValidationError

from apps.business.datasets import commercial_operation, operating_context
from apps.sync.events import record_change

from . import company_onboarding as authority, fleet
from .master_sync import ACTUAL_CUSTOMERS, ACTUAL_SETUP, COMPONENTS, _hash
from .models import TallyManagementAudit, TallySyncRequest, TallySyncRun


CONTRACT = "SYNTHETIC_XML_CUSTOMER_ONBOARDING_V1"
INSTALLED = "TALLY_XML_INITIAL_MASTERS_V1"
INITIAL_BLOCKED = "YEAR_INITIAL_MASTER_BLOCKED"
INITIAL_PROBLEM_RETRY_DELAY = timedelta(minutes=1)
INITIAL_PROBLEMS = {
    "GST_REGISTRATION_INCOMPLETE": (
        "The initial import stopped because the company's GST registration in Tally is incomplete. "
        "Check the GST Registration Details in TallyPrime Company Features (F11). "
        "Save the company's correct GST setup and keep the connector open. It will retry automatically."
    ),
}
STATISTICS = {"ledger_groups": "Groups", "ledgers": "Ledgers", "stock_groups": "Stock Groups",
              "stock_masters": "Stock Items", "units": "Units", "voucher_types": "Voucher Types"}


def initial_request(technical, request, context):
    from .prepared_sync import PreparedMasterConnectorView
    from .source_reviews import qualified_successor, successor_for_invitation

    if (not authority.enabled() or not context.available or context.paused
            or technical.dataset.status != "PREPARING" or not technical.agent.is_preparation_only
            or authority._events(technical).filter(action__in=(authority.PREPARE, authority.REVOKE)).exists()):
        return None
    successor = None
    if technical.successor_review_id:
        review = successor_for_invitation(context.brand_id, context, technical.dataset_observed_guid,
                                          technical.name, technical.successor_review_id)
        successor = qualified_successor(review)
        if not successor:
            return None
    state, key = authority.installation(technical)
    if not state or state.pause or state.installations[key].get("window"):
        return None
    from .setup_pairing import ISSUED, REDEEMED

    events = authority._events(technical)
    enrollment = events.filter(action=REDEEMED).order_by("-pk").first()
    approval = events.filter(action=authority.REQUEST, details__source_revision=state.workspace_revision,
                             actor_id=enrollment.actor_id).last() if enrollment else None
    if not approval or not get_user_model().objects.filter(pk=approval.actor_id, brand_id=context.brand_id,
            role="ADMIN", is_active=True).exists():
        return None
    PreparedMasterConnectorView.require_installation(technical, request, owner=key)
    if state.workspace_revision != context.revision:
        # Only roll forward the same explicitly authorized, unused installation.
        # Old challenges, completed captures and reviewed fiscal sources remain revision-bound.
        if (technical.successor_review_id or state.workspace_revision >= context.revision
                or request.data.get("action") not in ("status", "claim")
                or len(state.installations) != 1 or state.installations[key].get("last_window")
                or state.installations[key].get("installation") != enrollment.details.get("device")
                or not TallyManagementAudit.objects.filter(
                    pk=enrollment.details.get("invitation"), company_id=context.brand_id,
                    actor_id=enrollment.actor_id, action=ISSUED,
                    details__device=enrollment.details["device"],
                    details__company_guid=str(technical.dataset_observed_guid)).exists()
                or events.filter(action=authority.ACTIVATE).exists()
                or TallySyncRequest.objects.filter(connection=technical).exists()
                or TallySyncRun.objects.filter(connection=technical).exists()):
            return None
        state.scope = fleet.scope_for(technical, technical.agent, revision=context.revision)
        state.workspace_revision = context.revision
        state.save(update_fields=["scope", "workspace_revision"])
        approval, _ = events.get_or_create(company_id=context.brand_id, connection=technical, actor_id=enrollment.actor_id,
            action=authority.REQUEST, details={"source_revision": context.revision})
    epoch = successor["epoch"] if successor else uuid5(
        NAMESPACE_URL, f"stockflow:initial-master:{technical.pk}:{key}:{state.scope['credential']}")
    return state, key, approval, {"company_guid": str(technical.dataset_observed_guid), "company": technical.name,
                                  "epoch": str(epoch), "installation": key, "request": approval.pk}


def _check_initial_challenge(scope, submitted):
    try:
        token = signing.loads(submitted.get("challenge", ""), salt=INSTALLED, max_age=900)
        observed = parse_datetime(submitted["observed_at"])
    except (KeyError, TypeError, ValueError, signing.BadSignature) as error:
        raise ValidationError("Use a fresh initial master observation from the enrolled connector.") from error
    now = timezone.now()
    if token != scope or not observed or timezone.is_naive(observed) or not now - timedelta(minutes=15) <= observed <= now:
        raise ValidationError("The initial observation no longer matches the authorized company.")


def record_initial_problem(technical, current, submitted):
    state, key, approval, scope = current
    _check_initial_challenge(scope, submitted)
    code = submitted.get("problem")
    if not isinstance(code, str) or code not in INITIAL_PROBLEMS:
        raise ValidationError("Use a supported initial master problem code.")
    _, created = authority._events(technical).get_or_create(action=INITIAL_BLOCKED, actor_id=approval.actor_id,
        company_id=technical.company_id, connection=technical, details={"source_revision": state.workspace_revision,
            "request": approval.pk, "installation": key, "code": code})
    if created:
        record_change(technical.company_id, "tally_status", technical.pk, "updated", "administrators",
                      dataset_id=operating_context(technical.company_id).dataset_id)


def initial_problem(technical, revision, state, key, *, for_connector=False):
    if not state or state.workspace_revision != revision or technical.dataset.status != "PREPARING":
        return None
    requested = authority._events(technical).filter(action=authority.REQUEST, details__source_revision=revision
                                                   ).order_by("-pk").first()
    if not requested:
        return None
    problem = authority._events(technical).filter(action=INITIAL_BLOCKED, details__request=requested.pk,
        details__source_revision=revision, details__installation=key).order_by("-pk").first()
    # A past observation stays visible in switch review. Connector readiness must
    # allow another verified capture after its cooldown, including after a restart.
    if for_connector and problem and problem.created_at <= timezone.now() - INITIAL_PROBLEM_RETRY_DELAY:
        return None
    if problem and (code := problem.details.get("code")) in INITIAL_PROBLEMS:
        return {"code": code, "detail": INITIAL_PROBLEMS[code]}
    return None


def seal_initial_capture(technical, current, submitted):
    state, key, approval, scope = current
    _check_initial_challenge(scope, submitted)
    proof = submitted.get("proof")
    components = verified_catalog(proof)
    runtime = {name: submitted.get(name) for name in ("endpoint", "data_directory", "provider_version", "provider_edition")}
    reference = authority._scope(technical, {**runtime, **scope, "profile": ACTUAL_SETUP, "evidence_digest": _hash(proof),
        "components": {name: {k: part[k] for k in ("count", "digest")} for name, part in components.items()}}, state, key)
    reference["automatic_contract"] = INSTALLED
    reference["installed_master_census"] = {name: part["census_sha256"] for name, part in components.items()}
    return approval.actor_id, {"scope": reference, "source_revision": state.workspace_revision, "request": approval.pk}


def verified_catalog(proof):
    if not isinstance(proof, dict) or proof.keys() != {"statistics", "tax_units", "components"}:
        raise ValidationError("Supply the verified Statistics and master census.")
    stats, components = proof["statistics"], proof["components"]
    if (not isinstance(stats, dict) or set(stats) != set(STATISTICS.values()) or not isinstance(components, dict)
            or components.keys() != COMPONENTS.keys() or type(proof["tax_units"]) is not int):
        raise ValidationError("The installed provider must supply all seven master components.")
    for name, part in components.items():
        if (not isinstance(part, dict) or part.keys() != {"count", "digest", "census_sha256"}
                or type(part["count"]) is not int or part["count"] < 0
                or any(not isinstance(part[key], str) or not fullmatch(r"[a-f0-9]{64}", part[key])
                       for key in ("digest", "census_sha256"))
                or (name in STATISTICS and (type(stats[STATISTICS[name]]) is not int
                                           or part["count"] != stats[STATISTICS[name]]))):
            raise ValidationError("An initial master component differs from its verified census.")
    if not 0 <= components["gst_registrations"]["count"] <= proof["tax_units"]:
        raise ValidationError("GST registrations do not reconcile to the tax unit census.")
    return components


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
    if not registry and not authority.enabled():
        return
    technical = authority._technical(agent.company.pk, agent.connection.dataset_id)
    if not technical or technical.dataset.status != "PREPARING" or technical.agent.pk != agent.pk:
        return

    from .prepared_sync import PreparedMasterConnectorView

    with commercial_operation(technical.company_id) as context:
        state, key = authority.installation(technical)
        if not state or state.workspace_revision != context.revision or state.pause:
            return
        approved = authority._latest_preparation(technical)
        if not registry and (not approved or approved.details["scope"].get("automatic_contract") != INSTALLED):
            return
        PreparedMasterConnectorView.require_installation(technical, request, owner=key)
        if approved:
            scope = approved.details["scope"]
            target_revision = 1 if context.legacy else context.revision + 2
            contract = scope.get("automatic_contract")
            if (not (contract == INSTALLED or (registry and contract == CONTRACT and approved.actor_id == registry.get("reviewer")))
                    or approved.details["source_revision"] != context.revision or not authority.preparation(technical)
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
            if not registry or authority._events(technical).filter(action=authority.REVOKE).exists():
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
    else:
        if decision == authority.ACTIVATE:
            # The administrator is still reading readiness from the outgoing workspace.
            current = operating_context(technical.company_id)
            if current.revision == details["source_revision"]:
                record_change(current.brand_id, "tally_status", technical.pk, "updated", "administrators",
                              dataset_id=current.dataset_id)
