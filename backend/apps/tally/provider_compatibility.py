"""Scoped continuation of installed master reads by the existing protected verifier."""

from datetime import timedelta
from json import dumps
from pathlib import PureWindowsPath
from re import fullmatch
from uuid import uuid4

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey
from django.utils import timezone
from django.utils.dateparse import parse_datetime
from rest_framework.exceptions import PermissionDenied, ValidationError

from .automatic_onboarding import INSTALLED, verified_catalog
from .financial_baseline_review import _binding, routine_authority
from .master_sync import COMPONENTS
from .models import TallyFinancialCheckpoint, TallyMasterCheckpoint, TallySyncRequest
from .routine_financial import registered_key
from .services import canonical_hash


CONTRACT = "TALLY_XML_MASTER_CONTINUITY_V1"
PREPARE = "provider_compatibility_prepare"
SUBMIT = "provider_compatibility_submit"
ACTIONS = {PREPARE, SUBMIT}
SLOT = "provider_compatibility"
CHALLENGE = "provider_compatibility_challenge"
CHALLENGE_AGE = timedelta(minutes=8)
EVIDENCE_AGE = timedelta(days=30)


def _digest(value, size=64):
    return isinstance(value, str) and fullmatch(rf"[a-f0-9]{{{size}}}", value) is not None


def _key(state, owner, scope):
    if (not scope or scope.get("automatic_contract") != INSTALLED
            or scope["manual_customer_refresh"]["installation"] != owner):
        return None
    decision = routine_authority(state.connection, scope)
    key = registered_key(state, owner, scope)
    if key and decision and decision.details["verifier_public_key"] == key:
        return {"key": key, "decision": decision.pk}
    return None


def _scope(scope, owner, key):
    return {**_binding(scope), "brand": scope["brand"], "dataset": scope["dataset"],
            "connection": scope["connection"], "company": scope["company"],
            "company_guid": scope["company_guid"], "data_directory": scope["data_directory"],
            "endpoint": scope["endpoint"], "installation": owner, "verifier": key,
            "profile": scope["profile"], "contract": CONTRACT, "interface": "HTTP_XML"}


def read_grant(state, owner, scope):
    entry = state.installations.get(owner, {})
    grant = entry.get(SLOT)
    if not grant or entry.get("revoked") or not (key := _key(state, owner, scope)):
        return None
    pending = entry.get(CHALLENGE) or {}
    now = timezone.now()
    if (pending.get("scope") == grant["scope"] and pending["runtime"] != grant["runtime"]
            and now < parse_datetime(pending["expires_at"])):
        return None
    if (grant["scope"] == _scope(scope, owner, key) and now < parse_datetime(grant["expires_at"])):
        return grant
    return None


def read_runtime(state, owner, scope):
    grant = read_grant(state, owner, scope)
    runtime = scope["manual_customer_refresh"]
    return {**{key: runtime[key] for key in ("data_directory", "provider_version")}, **(grant["runtime"] | {
        "compatibility_evidence": grant["evidence_sha256"],
    } if grant else {})}


def require_current_publication(connection, scope, request_id, *, expected=None):
    from . import fleet

    scheduling = TallySyncRequest.objects.filter(pk=request_id, connection=connection,
        workspace_revision=scope.get("workspace_revision")).values_list("scheduling", flat=True).first() or {}
    evidence = scheduling.get(SLOT)
    if expected is not None and evidence != expected:
        raise PermissionDenied("The original compatibility-authorized master request is no longer current.")
    if evidence:
        state = fleet.state_for(connection)
        grant = read_grant(state, scheduling.get("fleet_owner"), scope) if state else None
        if not grant or grant["evidence_sha256"] != evidence:
            raise PermissionDenied("The provider changed or compatibility was retired after this capture started.")
    return evidence


def _catalogue(state, scope):
    records = TallyMasterCheckpoint.objects.filter(connection_id=state.connection_id,
        workspace_revision=state.workspace_revision, source__epoch=scope["epoch"],
        source__company_guid=scope["company_guid"], recovery_reason="").values_list("component", "evidence__records")
    result = {component: {"count": len(rows), "digest": canonical_hash({identity: row["transport"]
               for identity, row in rows.items()})} for component, rows in records}
    if result.keys() != COMPONENTS.keys():
        raise PermissionDenied("Resume from a complete verified master checkpoint before qualifying a provider update.")
    return result


def connector_action(state, owner, request, scope):
    from . import fleet

    if not (key := _key(state, owner, scope)):
        raise PermissionDenied("A current reviewed protected verifier is required for changed-release publication.")
    entry = state.installations[owner]
    if state.pause or any(item.get("window") for item in state.installations.values()):
        raise PermissionDenied("Finish the existing provider window before checking compatibility.")
    now = timezone.now()
    binding = _scope(scope, owner, key)
    if request.data["action"] == PREPARE:
        runtime = request.data.get("runtime")
        if (not isinstance(runtime, dict) or runtime.keys() != {"provider_version", "executable_sha256"}
                or not _digest(runtime["executable_sha256"])
                or not isinstance(runtime["provider_version"], str)
                or not 0 < len(runtime["provider_version"]) <= 120):
            raise ValidationError("Supply the exact detected provider release and executable fingerprint.")
        if (grant := read_grant(state, owner, scope)) and runtime == grant["runtime"]:
            return {"ready": True, "expires_at": grant["expires_at"]}
        old = entry.get(CHALLENGE) or {}
        if (old.get("scope") == binding and old.get("runtime") == runtime
                and now < parse_datetime(old["expires_at"])):
            return {"pending": True, "expires_at": old["expires_at"]}
        statement = {"scope": binding, "runtime": runtime, "nonce": str(uuid4()),
                     "issued_at": now.isoformat(), "expires_at": (now + CHALLENGE_AGE).isoformat()}
        entry[CHALLENGE] = statement
        state.save(update_fields=["installations"])
        return {"statement": statement}

    statement = entry.get(CHALLENGE)
    envelope = request.data.get("envelope")
    if (not statement or statement["scope"] != binding or now >= parse_datetime(statement["expires_at"])
            or not isinstance(envelope, dict) or envelope.keys() != {"payload", "signature"}
            or not _digest(envelope["signature"], 128)):
        raise PermissionDenied("Use a current protected verifier challenge.")
    payload = envelope["payload"]
    if (not isinstance(payload, dict) or payload.keys() != {"statement", "identity", "catalog", "fingerprints"}
            or payload["statement"] != statement):
        raise PermissionDenied("The compatibility evidence belongs to a different runtime or challenge.")
    try:
        if len(dumps(payload, separators=(",", ":"))) > 16 * 1024:
            raise ValidationError("The compatibility evidence exceeds the bounded provider manifest.")
        Ed25519PublicKey.from_public_bytes(bytes.fromhex(key["key"])).verify(bytes.fromhex(envelope["signature"]),
            f"stockflow:{CONTRACT}:{canonical_hash(payload)}".encode("ascii"))
    except (InvalidSignature, ValueError, RecursionError, TypeError) as error:
        raise PermissionDenied("The protected verifier signature is invalid.") from error
    identity = payload["identity"]
    checkpoint = TallyFinancialCheckpoint.objects.filter(connection_id=state.connection_id,
        workspace_revision=state.workspace_revision, source__epoch=scope["epoch"],
        source__company_guid=scope["company_guid"]).values("source", "baseline__snapshot__reconciliation").first() or {}
    finance = checkpoint.get("source", {})
    baseline = (checkpoint.get("baseline__snapshot__reconciliation") or {}).get("financial_capture") or {}
    # The existing installed initial verifier only publishes when books and financial year start together.
    initial_opening = baseline.get("period_start") if baseline.get("initial") is True else None
    dates = {field: scope.get(field) or finance.get(field) or initial_opening for field in ("books_from", "starting_from")}
    if (not isinstance(identity, dict) or identity.keys() != {"number", "books_from", "starting_from", "currency"}
            or identity["number"] != PureWindowsPath(scope["data_directory"]).name
            or any(not isinstance(identity[field], str) or not fullmatch(r"\d{4}-\d{2}-\d{2}", identity[field])
                   or (dates[field] is not None and dates[field] != identity[field]) for field in dates)
            or not isinstance(identity["currency"], str) or not fullmatch(r"[A-Z]{3}", identity["currency"])
            or finance.get("movement_currency", identity["currency"]) != identity["currency"]):
        raise ValidationError("The verifier observed a different company directory, fiscal period or currency.")
    catalog = verified_catalog(payload["catalog"])
    expected = _catalogue(state, scope)
    if (payload["fingerprints"] != expected
            or any(part["count"] != expected[component]["count"] for component, part in catalog.items())):
        raise ValidationError("The changed provider does not reproduce the complete retained master checkpoint.")

    grant = {"scope": binding, "runtime": statement["runtime"], "issued_at": now.isoformat(),
             "capabilities": ["company_identity", "http_xml", "master_extract", "master_publish"],
             "expires_at": (now + EVIDENCE_AGE).isoformat(), "evidence_sha256": canonical_hash(envelope)}
    entry[SLOT] = grant
    del entry[CHALLENGE]
    state.save(update_fields=["installations"])
    fleet.audit(state, "PROVIDER_COMPATIBILITY_VERIFIED", evidence=grant)
    return {"ready": True, "expires_at": grant["expires_at"]}
