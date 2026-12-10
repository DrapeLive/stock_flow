"""Independent authority for installed Optional Item Invoice execution."""

from datetime import date, datetime
from decimal import Decimal
from json import dumps
from re import escape, fullmatch
from xml.etree import ElementTree

from django.db import OperationalError, connections, transaction
from django.db.models import Exists, OuterRef
from django.utils import timezone
from django.utils.dateparse import parse_datetime
from rest_framework.exceptions import PermissionDenied, ValidationError

from . import company_onboarding, fleet, invoice_stock_allocation
from .invoice_setup_verification import (
    PREPARED, _current_party, _expectations, _latest_result, _preparation_only, _value, _xml, new_bill_allocations,
    review_config_matches as _business_config_matches,
)
from .models import TallyInvoiceSyncJob, TallyManagementAudit
from .operating_scope import operational_connections
from .scheduling import WorkBlocked, active_request_administrator


REVIEW = "OPTIONAL_EXECUTION_REVIEW"
PROFILE = "OPTIONAL_OPERATION_PROFILE"
BUSINESS_APPROVED = "INVOICE_BUSINESS_APPROVED"
SEND_REQUESTED = "INVOICE_OPTIONAL_SEND_REQUESTED"
SEND_ATTENTION = "INVOICE_OPTIONAL_SEND_ATTENTION"
ACTIONS = {"claim_optional_invoice", "recheck_optional_invoice", "report_optional_invoice", "recover_optional_readback"}


def _reviews(connection):
    return TallyManagementAudit.objects.filter(company_id=connection.company_id, connection=connection, action=REVIEW)


def _profiles(connection):
    return TallyManagementAudit.objects.filter(company_id=connection.company_id, connection=connection, action=PROFILE)


def _record_profile(connection, reviewer, details):
    if existing := _profiles(connection).filter(details__contains=details).first():
        return existing.pk
    try:
        with transaction.atomic(using=company_onboarding.REVIEW_DB), connections[company_onboarding.REVIEW_DB].cursor() as cursor:
            cursor.execute("SET LOCAL lock_timeout = '5s'")
            cursor.execute("SELECT public.sf_tally_record_optional_operation_profile(%s,%s,%s,%s::jsonb)",
                           [connection.company_id, connection.pk, reviewer.pk, dumps(details)])
            return cursor.fetchone()[0]
    except OperationalError as error:
        if getattr(error.__cause__, "sqlstate", None) != "55P03":
            raise
        raise ValidationError("A company update is in progress. Retry the execution review.") from error


def runtime(connection):
    if not company_onboarding.enabled() or not _preparation_only():
        return None
    scope = company_onboarding.active_scope(connection)
    if scope and _reviews(connection).filter(details__scope=scope["onboarding_decision"]).exists():
        return {**scope["manual_customer_refresh"], "controlled_review": True}


def _draft(invoice):
    from .services import canonical_hash

    row = invoice.audit_events.filter(action=PREPARED).order_by("-pk").values_list("details", flat=True).first()
    if not row or canonical_hash(row["snapshot"]) != row["sha256"]:
        raise ValidationError("The original invoice preparation is unavailable.")
    return row


def business_approval(invoice):
    events = getattr(invoice, "prepared_review_events", None)
    if events is None:
        events = invoice.audit_events.filter(action__in=(PREPARED, BUSINESS_APPROVED)).order_by("-pk")
    approval = None
    for event in events:
        if event.action == PREPARED:
            return approval if approval and approval.details["candidate_sha256"] == event.details["sha256"] else None
        if approval is None:
            approval = event
    return None


def latest_send_request(invoice, digest):
    return invoice.audit_events.filter(action__in=(SEND_REQUESTED, SEND_ATTENTION),
        details__candidate_sha256=digest).order_by("-pk").first()


def hold_send_request(invoice, context, actor, digest):
    """Retain the administrator's exact intent while execution authority is unavailable."""
    from apps.orders.models import DispatchInvoiceAudit

    row = _draft(invoice)
    connection = operational_connections(context.brand_id, context=context).filter(
        pk=row["snapshot"]["connection_id"],
    ).first()
    if row["sha256"] != digest:
        raise ValidationError("This invoice changed. Refresh it and review the amounts before syncing to Tally.")
    if not connection or not active_request_administrator(actor.pk, context.brand_id):
        raise PermissionDenied("An active administrator of this Tally workspace is required.")
    business_review_draft(invoice, connection, context)
    if not business_approval(invoice):
        DispatchInvoiceAudit.objects.create(invoice=invoice, actor=actor, action=BUSINESS_APPROVED,
            old_status="AWAITING_REVIEW", new_status="APPROVED", details={"candidate_sha256": digest})
    prior = latest_send_request(invoice, digest)
    if not prior or prior.action != SEND_REQUESTED:
        DispatchInvoiceAudit.objects.create(invoice=invoice, actor=actor, action=SEND_REQUESTED,
            details={"candidate_sha256": digest, "connection": connection.pk, "revision": context.provenance,
                     "profile": _profile_key(row["snapshot"])})
    return {"status": "WAITING_COMPANY_SETUP", "invoice": invoice.pk}


def releasable_send_requests(connection, context):
    from apps.orders.models import DispatchInvoiceAudit

    scope = company_onboarding.active_scope(connection)
    if not scope:
        return DispatchInvoiceAudit.objects.none()
    routine = _profiles(connection).filter(details__scope=scope["onboarding_decision"], details__routine=True)
    superseded = DispatchInvoiceAudit.objects.filter(invoice_id=OuterRef("invoice_id"),
        pk__gt=OuterRef("pk"), action__in=(SEND_REQUESTED, SEND_ATTENTION))
    return DispatchInvoiceAudit.objects.filter(action=SEND_REQUESTED, invoice__dataset_id=context.dataset_id,
        invoice__review_status="AWAITING_REVIEW", invoice__tally_sync_jobs__isnull=True,
        details__connection=connection.pk, details__revision=context.provenance,
        details__profile__in=routine.values("details__profile")).exclude(Exists(superseded))


def release_send_request(connection, context):
    """A normal protocol-2 worker may promote one request under routine authority."""
    from apps.orders.models import DispatchInvoice, DispatchInvoiceAudit
    from .models import TallyCompanyConnection
    from .services import prepare_invoice_sync_job, queue_installed_optional_invoice

    event = releasable_send_requests(connection, context).select_related("actor").order_by("pk").first()
    if not event:
        return None
    invoice = DispatchInvoice.objects.select_for_update(of=("self",), skip_locked=True).filter(pk=event.invoice_id,
        review_status="AWAITING_REVIEW", tally_sync_jobs__isnull=True).first()
    if not invoice:
        return None
    try:
        with transaction.atomic():
            connection = TallyCompanyConnection.objects.select_for_update(nowait=True).get(pk=connection.pk)
            if _draft(invoice)["sha256"] != event.details["candidate_sha256"]:
                raise ValidationError("This invoice changed. Review its current amounts before syncing to Tally.")
            reviewed = decision(invoice, connection, context, lock=True)
            if not reviewed or reviewed.action != PROFILE or reviewed.details.get("routine") is not True:
                return None
            current = latest_send_request(invoice, event.details["candidate_sha256"])
            if not current or current.pk != event.pk:
                return None
            job = prepare_invoice_sync_job(invoice, event.actor, execute=True,
                reviewed_draft=event.details["candidate_sha256"])
            if not job:
                raise ValidationError("Review the current invoice before requesting a send.")
            return queue_installed_optional_invoice(job, event.actor)
    except WorkBlocked:
        return None
    except OperationalError as error:
        if getattr(error.__cause__, "sqlstate", None) != "55P03":
            raise
        return None
    except (PermissionDenied, ValidationError) as error:
        DispatchInvoiceAudit.objects.create(invoice=invoice, action=SEND_ATTENTION,
            details={"candidate_sha256": event.details["candidate_sha256"],
                     "message": str(error.detail[0] if isinstance(error.detail, list) else error.detail)})



def business_review_draft(invoice, connection, context):
    """Check the recorded shipment and prepared accounting facts for a local review."""
    from .services import invoice_validation_errors

    row = _draft(invoice)
    draft = row["snapshot"]
    scope = company_onboarding.active_scope(connection)
    if (not scope or not context.available or context.paused or context.mode != "TALLY"
            or invoice.dataset_id != context.dataset_id or invoice.dispatch_order.status != "DISPATCHED"
            or draft.get("invoice_id") != invoice.pk or draft.get("connection_id") != connection.pk
            or draft.get("workspace_revision") != context.provenance or draft.get("source_epoch") != scope["epoch"]
            or draft.get("tally_company_guid") != scope["company_guid"] or not draft.get("preparation_only")
            or draft.get("ledger_id") != invoice.customer.tally_ledger_id
            or not _business_config_matches(connection, row["evidence"].get("config"))
            or not _current_party(invoice.dispatch_order, row["evidence"])):
        raise ValidationError("The invoice setup or customer ledger changed after preparation. Verify the current setup before approving.")
    if invoice_validation_errors(draft) or any(
        Decimal(str(draft[key])) != getattr(invoice, key) for key in ("subtotal", "discount", "tax", "total")
    ):
        raise ValidationError("The prepared invoice amounts or accounting details do not match the shipment.")
    return row


def _check(invoice, connection, context, row, *, fresh, lock=False, profile=None):
    from .services import invoice_validation_errors

    draft = row["snapshot"]
    scope = company_onboarding.active_scope(connection)
    config = connection.accounting_config or {}
    try:
        voucher_date = date.fromisoformat(draft.get("invoice_date", ""))
    except (ValueError, TypeError):
        raise ValidationError("The approved voucher date is invalid.") from None
    rule_config = None
    if stored_rule := draft.get("sales_rule"):
        from .sales_rules import resolve, scoped_config

        if resolve(connection, invoice.customer, voucher_date, context=context) != stored_rule:
            raise ValidationError("The Sales rule changed after preparation. Review the current Invoice Setup.")
        rule_config = scoped_config(connection, stored_rule)
    if (not scope or not _preparation_only() or context.paused or invoice.dataset_id != context.dataset_id
            or draft.get("connection_id") != connection.pk or draft.get("workspace_revision") != context.provenance
            or draft.get("source_epoch") != scope["epoch"] or draft.get("tally_company_guid") != scope["company_guid"]
            or draft.get("installation") != scope["manual_customer_refresh"]["installation"]
            or voucher_date > timezone.localdate() or (not profile and voucher_date != timezone.localdate())
            or invoice.dispatch_order.status != "DISPATCHED"
            or not draft.get("preparation_only") or draft.get("invoice_representation") != "INVENTORY"
            or draft.get("invoice_tax_mode") != "NORMAL_GST" or draft.get("sync_intent") != "OPTIONAL"
            or type(draft.get("bill_wise")) is not bool
            or draft["bill_wise"] != row["evidence"]["verified"].get("bill_wise", False)
            or draft.get("bill_allocations") != new_bill_allocations(draft)
            or config.get("invoice_approval_policy") != "MANUAL"
            or connection.auto_invoice_sync_enabled and not (profile and profile.details["automatic"])
            or not _business_config_matches(connection, row["evidence"].get("config")) or invoice_validation_errors(draft)):
        raise ValidationError("The original approved company, GST setup, voucher date or invoice draft changed.")
    state = fleet.state_for(connection)
    owner = scope["manual_customer_refresh"]["installation"]
    allocation = invoice_stock_allocation.current(
        connection, scope, draft["master_identities"], draft["accounting_config"]["voucher_class"],
    )
    if (not state or not allocation or draft.get("stock_allocation_review") != allocation["id"]
            or draft.get("stock_allocation") != allocation["details"]["allocation"]):
        raise ValidationError("A current verified stock allocation and enrolled provider are required.")
    fleet.prevent_new(connection)
    saved = draft["accounting_config"]
    if profile:
        from .invoice_class_qualification import current

        selected = (saved["sales_ledger_id"], saved["voucher_type_id"], saved["voucher_class"])
        facts = current(connection, context, scope, selected, config_override=rule_config)
        if not facts and rule_config:
            facts = current(connection, context, scope, selected)
        if (not facts or facts["decision"] != profile.details["class_review"]
                or profile.details["allocation_review"] != allocation["id"]
                or not _current_party(invoice.dispatch_order, row["evidence"])):
            raise ValidationError("The qualified invoice class or stock allocation changed. Verify the current setup.")
    if fresh:
        expected = _expectations(invoice.dispatch_order, connection, context, saved["sales_ledger_id"],
                                 saved["voucher_type_id"], saved["voucher_class"], legacy=not draft.get("sales_rule"),
                                 voucher_date=voucher_date)
        result = _latest_result(invoice.dispatch_order, context, state, owner, expected, lock=lock)
        proof = row["evidence"]
        if (expected["party_fingerprint"] != proof["party_fingerprint"] or not result or result["status"] != "VERIFIED"
                or result.get("stock_allocation_review") != allocation["id"]
                or result.get("bill_wise", False) != draft["bill_wise"]
                or any(result.get(field) != proof["verified"].get(field) for field in
                       ("date", "item", "unit", "hsn", "gst_rate", "cgst_rate", "sgst_rate", "igst_rate",
                        "cess_rate", "state_cess_rate", "tax_ledgers"))):
            raise ValidationError("Refresh this invoice’s current Tally verification before sending.", code="optional_evidence_stale")
    return scope, state, allocation


def review(connection, context, reviewer, data):
    from apps.orders.models import DispatchInvoice
    from .services import canonical_hash

    invoice_id = data.get("invoice")
    keys = ("candidate_sha256", "xml_sha256", "backup_sha256")
    if (type(invoice_id) is not int or data.get("operator_approved") is not True
            or data.get("stock_effect_accepted") is not True or any(
                not isinstance(data.get(key), str) or not fullmatch(r"[a-f0-9]{64}", data[key]) for key in keys)):
        raise ValidationError("Record the exact operator-approved draft, reviewed XML, backup and stock-effect consent.")
    invoice = DispatchInvoice.objects.select_for_update(of=("self",)).filter(pk=invoice_id, dataset_id=context.dataset_id,
        review_status="AWAITING_REVIEW", approved_tally_snapshot={}).first()
    if not invoice or TallyInvoiceSyncJob.objects.filter(order_id=invoice.dispatch_order_id).exists():
        raise ValidationError("The approved test must be an untouched prepared invoice.")
    row = _draft(invoice)
    scope, state, allocation = _check(invoice, connection, context, row, fresh=False)
    if (row["sha256"] != data["candidate_sha256"] or any(item.get("window") for item in state.installations.values())
            or reviewer.pk == company_onboarding.requesting_admin(scope)
            or canonical_hash(data.get("witness")) != allocation["details"]["evidence"]["optional"]):
        raise PermissionDenied("The operator approval, original allocation witness or enrolled fleet changed.")
    try:
        voucher = _xml(data, "witness", "VOUCHER")
        witness = {"reference_voucher_guid": _value(voucher, "GUID"),
                   "reference_master_id": int(_value(voucher, "MASTERID")),
                   "reference_voucher_date": datetime.strptime(_value(voucher, "DATE"), "%Y%m%d").date().isoformat()}
    except (ValueError, ElementTree.ParseError) as error:
        raise ValidationError("Supply the exact previously reviewed native Optional voucher witness.") from error
    if witness["reference_voucher_guid"] != allocation["details"]["allocation"]["optional_witness"] or witness["reference_master_id"] <= 0:
        raise ValidationError("The native voucher witness has a different identity.")
    details = {**{key: data[key] for key in keys}, **witness, "scope": scope["onboarding_decision"],
               "invoice": invoice_id, "risk_acknowledged": True, "allocation_review": allocation["id"]}
    existing = _reviews(connection).filter(details__invoice=invoice_id).order_by("-pk").first()
    if existing:
        if all(existing.details[key] == value for key, value in details.items()):
            return existing.pk
        raise ValidationError("This draft already has a retained execution decision.")
    database = company_onboarding.REVIEW_DB
    try:
        with transaction.atomic(using=database), connections[database].cursor() as cursor:
            cursor.execute("SET LOCAL lock_timeout = '5s'")
            cursor.execute("SELECT public.sf_tally_record_optional_execution(%s,%s,%s,%s::jsonb)",
                           [connection.company_id, connection.pk, reviewer.pk, dumps(details)])
            return cursor.fetchone()[0]
    except OperationalError as error:
        if getattr(error.__cause__, "sqlstate", None) != "55P03":
            raise
        raise ValidationError("A company update is in progress. Retry the execution review.") from error


def _profile_key(draft):
    return {
        "masters": {key: value for key, value in draft["master_identities"].items() if key != "customer"},
        "class": draft["accounting_config"]["voucher_class"],
        "representation": draft["invoice_representation"],
        "source_epoch": draft["source_epoch"],
        "installation": draft["installation"],
        "workspace_revision": draft["workspace_revision"],
        **({"bill_wise": True} if draft.get("bill_wise") is True else {}),
    }


def _legacy_impact_evidence(job, captures):
    """Reconcile an independently captured before/after pair for an acknowledged legacy CREATE."""
    from .services import canonical_hash

    fields = {f"{stage}_{kind}" for stage in ("before", "after") for kind in ("stock", "ledgers", "voucher")}
    if not isinstance(captures, dict) or captures.keys() != fields:
        raise ValidationError("Supply original stock, posting balances and exact-reference captures for both sides of the legacy send.")
    snapshot = job.invoice_snapshot
    identities = snapshot["master_identities"]
    expected_ledgers = {row["guid"]: row["name"] for row in snapshot["approval_facts"]["ledgers"]}
    line = snapshot["grouped_lines"][0]

    def rows(stage, kind, tag):
        collection = _xml(captures, f"{stage}_{kind}", "ENVELOPE").find("BODY/DATA/COLLECTION")
        if collection is None or any(row.tag != tag for row in collection):
            raise ValueError("The archive does not contain the expected native collection.")
        return list(collection)

    def field(row, tag):
        values = row.findall(tag)
        if len(values) != 1:
            raise ValueError("An archived balance or identity field is missing or ambiguous.")
        return (values[0].text or "").strip()

    def observations(stage):
        [stock] = rows(stage, "stock", "STOCKITEM")
        if (field(stock, "GUID"), stock.get("NAME"), field(stock, "BASEUNITS")) != (
            identities["stock"], line["tally_stock_item_name"], line["unit"],
        ):
            raise ValueError("The archived stock identity or unit differs from the approved invoice.")
        balance = field(stock, "CLOSINGBALANCE")
        if not fullmatch(rf"[+-]?\d+(?:\.\d+)? {escape(line['unit'])}", balance):
            raise ValueError("The archive lacks a numeric stock balance in the approved unit.")
        ledger_rows = rows(stage, "ledgers", "LEDGER")
        actual = {field(row, "GUID"): row.get("NAME") for row in ledger_rows}
        if len(ledger_rows) != len(expected_ledgers) or actual != expected_ledgers:
            raise ValueError("The archived posting ledgers differ from the approved invoice.")
        return balance, sorted((field(row, "GUID"), field(row, "OPENINGBALANCE"), field(row, "CLOSINGBALANCE"))
                               for row in ledger_rows)

    readback = job.reconciliation_details["creation_readback"]
    try:
        if observations("before") != observations("after") or rows("before", "voucher", "VOUCHER"):
            raise ValueError("The archive shows a stock or posting change, or an existing invoice reference before sending.")
        [voucher] = rows("after", "voucher", "VOUCHER")
        if (field(voucher, "GUID"), int(field(voucher, "MASTERID")), field(voucher, "VOUCHERNUMBER"),
                field(voucher, "REFERENCE"), field(voucher, "ISOPTIONAL")) != (
                readback["voucher_guid"], readback["master_id"], readback["voucher_number"],
                snapshot["external_reference"], "Yes"):
            raise ValueError("The archived voucher differs from the acknowledged original CREATE.")
    except (ElementTree.ParseError, ValueError) as error:
        raise ValidationError(str(error)) from None
    return canonical_hash({"job": job.pk, "readback": readback, "captures": captures})


def review_profile(connection, context, reviewer, data):
    """Authorize a closed installed test set under one reusable, observed configuration."""
    from apps.orders.models import DispatchInvoice
    from .invoice_class_qualification import current

    ids = data.get("invoices")
    if (data.get("operator_approved") is not True or data.get("stock_effect_accepted") is not True
            or type(data.get("automatic")) is not bool or type(data.get("witness_job")) is not int
            or not isinstance(ids, list) or not 2 <= len(ids) <= 20
            or any(type(pk) is not int or not 0 < pk < 2**63 for pk in ids) or len(set(ids)) != len(ids)):
        raise ValidationError("Provide the approved shipment set and verified installed Optional execution witness.")
    witness = TallyInvoiceSyncJob.objects.filter(pk=data["witness_job"], connection=connection,
        workspace_revision=context.provenance, status="OPTIONAL_PENDING", verified_at__isnull=False,
        reconciliation_details__verified=True, reconciliation_details__creation_readback__optional=True).first()
    if not witness or not witness.invoice_snapshot.get("controlled_execution_review") or not approved_job(witness, connection):
        raise ValidationError("The original verified installed Optional job is required.")
    sample = witness.invoice_snapshot
    scope = company_onboarding.active_scope(connection)
    saved = sample["accounting_config"]
    selection = (saved["sales_ledger_id"], saved["voucher_type_id"], saved["voucher_class"])
    facts = current(connection, context, scope, selection) if scope else None
    if not facts:
        raise ValidationError("The installed sample’s GST class is no longer qualified.")
    drafts = DispatchInvoice.objects.filter(pk__in=ids, dataset_id=context.dataset_id,
        review_status="AWAITING_REVIEW", approved_tally_snapshot={}, tally_sync_jobs__isnull=True)
    candidates = [(invoice, _draft(invoice)) for invoice in drafts]
    if len(candidates) != len(ids):
        raise ValidationError("Each authorized shipment must have an untouched prepared invoice in this workspace.")
    sample_key = _profile_key(sample)
    test_key = _profile_key(candidates[0][1]["snapshot"])
    if ({key: value for key, value in test_key.items() if key != "bill_wise"}
            != {key: value for key, value in sample_key.items() if key != "bill_wise"}):
        raise ValidationError("The installed example must use the same Sales, GST and stock configuration as the test set.")
    details = {"scope": scope["onboarding_decision"], "profile": test_key, "class_review": facts["decision"],
        "allocation_review": sample["stock_allocation_review"], "automatic": data["automatic"],
        "date": timezone.localdate().isoformat(), "witness_job": witness.pk, "risk_acknowledged": True,
        "reference": {key: sample["installed_gst_item_invoice"][key] for key in (
            "reference_voucher_guid", "reference_master_id", "reference_voucher_date")}, "candidates": {}}
    if "legacy_impact" in data:
        if (test_key != sample_key or witness.attempt_count != 1 or witness.invoice_id in ids or sample.get("operation_profile")
                or witness.reconciliation_details["creation_receipt"].get("created") != 1):
            raise ValidationError("Only a distinct, acknowledged legacy installed invoice can supply this evidence.")
        details["legacy_impact_sha256"] = _legacy_impact_evidence(witness, data["legacy_impact"])
    preview = TallyManagementAudit(details=details)
    for invoice, row in candidates:
        if _profile_key(row["snapshot"]) != test_key:
            raise ValidationError("Each authorized shipment must use the qualified installed configuration.")
        _check(invoice, connection, context, row, fresh=False, profile=preview)
        details["candidates"][str(invoice.pk)] = row["sha256"]
    return _record_profile(connection, reviewer, details)


def promote_profile(connection, context, reviewer, data):
    """Open routine execution only after independent installed acceptance of the reusable profile."""
    scope = company_onboarding.active_scope(connection)
    qualification = data.get("qualification")
    evidence = data.get("acceptance_sha256")
    if (not scope or type(qualification) is not int or not isinstance(evidence, str)
            or not fullmatch(r"[a-f0-9]{64}", evidence) or data.get("operator_approved") is not True):
        raise ValidationError("Record the independent installed acceptance and exact company qualification.")
    test = _profiles(connection).filter(pk=qualification, details__scope=scope["onboarding_decision"],
                                         details__has_key="candidates").first()
    legacy = bool(test and fullmatch(r"[a-f0-9]{64}", test.details.get("legacy_impact_sha256", "")))
    if not test or len(test.details["candidates"]) + int(legacy) < 5:
        raise ValidationError("Five separately prepared and verified installed shipments are required for this profile.")
    jobs = TallyInvoiceSyncJob.objects.filter(connection=connection, workspace_revision=context.provenance,
        invoice_snapshot__operation_profile=test.pk, status__in=("OPTIONAL_PENDING", "SYNCED"),
        verified_at__isnull=False, attempt_count=1, reconciliation_details__verified=True,
        reconciliation_details__creation_readback__optional=True)
    outcomes = {str(job.invoice_id): job.invoice_snapshot.get("candidate_sha256") for job in jobs
                if job.tally_voucher_identifier and fullmatch(r"[a-f0-9]{64}", job.reconciliation_details.get("impact_sha256", ""))}
    if outcomes != test.details["candidates"]:
        raise ValidationError("Complete all qualified test shipments and verify their stock and posted balances first.")
    automatic = data.get("automatic", False)
    if type(automatic) is not bool or automatic and (not test.details["automatic"] or not jobs.filter(request_source="AUTO").exists()):
        raise ValidationError("Automatic import requires its own successful installed acceptance.")
    details = {key: test.details[key] for key in ("scope", "profile", "class_review", "allocation_review", "reference",
                                                "witness_job", "risk_acknowledged")}
    if legacy:
        details["legacy_impact_sha256"] = test.details["legacy_impact_sha256"]
    return _record_profile(connection, reviewer, {**details, "routine": True, "automatic": automatic,
                           "qualification": test.pk, "acceptance_sha256": evidence})


def decision(invoice, connection, context, *, fresh=False, lock=False, reviewed_id=None):
    if not runtime(connection):
        return None
    scope = company_onboarding.active_scope(connection)
    if not scope:
        return None
    exact = _reviews(connection).filter(details__invoice=invoice.pk, details__scope=scope["onboarding_decision"])
    profiles = _profiles(connection).filter(details__scope=scope["onboarding_decision"])
    if reviewed_id is not None:
        exact = exact.filter(pk=reviewed_id)
        profiles = profiles.filter(pk=reviewed_id)
    routine = profiles.filter(details__routine=True)
    tests = profiles.filter(details__date=timezone.localdate().isoformat(), details__candidates__has_key=str(invoice.pk))
    if not exact.exists() and not routine.exists() and not tests.exists():
        return None
    row = _draft(invoice)
    if reviewed := exact.filter(details__candidate_sha256=row["sha256"]).first():
        _, _, allocation = _check(invoice, connection, context, row, fresh=fresh, lock=lock)
        return reviewed if reviewed.details["allocation_review"] == allocation["id"] else None
    key = _profile_key(row["snapshot"])
    profile = routine.filter(details__profile=key).order_by("-pk").first()
    if not profile:
        profile = tests.filter(details__candidates__contains={str(invoice.pk): row["sha256"]},
                               details__profile=key).order_by("-pk").first()
    if profile:
        _check(invoice, connection, context, row, fresh=fresh, lock=lock, profile=profile)
    return profile


def ready(invoice, connection, context):
    try:
        reviewed = decision(invoice, connection, context)
        if reviewed and reviewed.action == REVIEW:
            _check(invoice, connection, context, _draft(invoice), fresh=True)
        return bool(reviewed)
    except (PermissionDenied, ValidationError, WorkBlocked):
        return False


def refresh_queued(job, connection, context):
    """Refresh read-only evidence before the first claim, keeping the original job and payload."""
    from .invoice_setup_verification import queue

    active = decision(job.invoice, connection, context, lock=True,
                      reviewed_id=job.invoice_snapshot["operation_profile"])
    if not active or active.pk != job.invoice_snapshot["operation_profile"]:
        raise ValidationError("The approved test scope or Tally configuration changed.")
    row = _draft(job.invoice)
    try:
        _check(job.invoice, connection, context, row, fresh=True, lock=True, profile=active)
    except ValidationError as error:
        if error.get_codes() != ["optional_evidence_stale"]:
            raise
    else:
        return True

    scope = company_onboarding.active_scope(connection)
    state = fleet.state_for(connection)
    owner = scope["manual_customer_refresh"]["installation"]
    saved = row["snapshot"]["accounting_config"]
    selection = (saved["sales_ledger_id"], saved["voucher_type_id"], saved["voucher_class"])
    order = job.invoice.dispatch_order
    legacy = not row["snapshot"].get("sales_rule")
    voucher_date = date.fromisoformat(row["snapshot"]["invoice_date"])
    expected = _expectations(order, connection, context, *selection, legacy=legacy, voucher_date=voucher_date)
    latest = _latest_result(order, context, state, owner, expected, lock=True)
    if latest and latest["status"] in {"FAILED", "VERIFIED", "PROVIDER_BUSY"}:
        raise ValidationError(latest.get("message") or "The live accounting facts differ from the approved invoice.")
    if not job.requested_by or not active_request_administrator(job.requested_by_id, context.brand_id):
        raise ValidationError("The administrator who authorized this send is no longer active.")
    queue(order, context, job.requested_by, *selection, legacy=legacy, voucher_date=voucher_date)
    return False


def authorize_business_approval(invoice, context, actor, source):
    from .dispatch_readiness import _approval_facts
    from .services import canonical_hash

    row = _draft(invoice)
    draft = row["snapshot"]
    connection = operational_connections(context.brand_id, context=context).filter(pk=draft["connection_id"]).first()
    if (source != "MANUAL" or not connection or not active_request_administrator(actor.pk, context.brand_id)
            or TallyInvoiceSyncJob.objects.filter(order_id=invoice.dispatch_order_id).exists()
            or not (reviewed := decision(invoice, connection, context, lock=True))):
        raise ValidationError("This Optional invoice requires exact execution approval and fresh verification.")
    business_review_draft(invoice, connection, context)
    if reviewed.action == REVIEW:
        _check(invoice, connection, context, row, fresh=True, lock=True)
    config = draft["accounting_config"]
    reference = reviewed.details["reference"] if reviewed.action == PROFILE else {key: reviewed.details[key] for key in (
        "reference_voucher_guid", "reference_master_id", "reference_voucher_date")}
    profile = {**draft["stock_allocation"], **reference,
        "recurring_opt_in": True, "source_epoch": draft["source_epoch"], "bill_wise": draft["bill_wise"]}
    ledger = invoice.customer.tally_ledger
    facts = _approval_facts(connection, ledger, draft, config, stock_effect={
        "id": reviewed.pk, "authority": reviewed.action, "risk_acknowledged": True,
    })
    facts.update(voucher_class={"name": config["voucher_class"], "sales_ledger": config["sales_ledger"],
                               "tax_ledgers": sorted(tax["ledger"] for tax in draft["tax_allocations"])},
                 installed_gst_item_invoice=profile)
    draft = {**draft, "preparation_only": False, "expected_stock_effect": "NONE",
             "controlled_execution_review": reviewed.pk,
             "installed_gst_item_invoice": profile, "approval_facts": facts, "approval_source": source,
             "approval_policy": "MANUAL", "import_policy": "AUTO" if connection.auto_invoice_sync_enabled else "MANUAL",
             "voucher_state": "OPTIONAL_PENDING",
             "optional_voucher": config["voucher_type"], "approval_id": actor.pk,
             "approved_at": timezone.now().isoformat()}
    if reviewed.action == PROFILE:
        draft["operation_profile"] = reviewed.pk
        draft["candidate_sha256"] = row["sha256"]
    else:
        draft["wire_sha256"] = reviewed.details["xml_sha256"]
    draft["approval_sha256"] = canonical_hash(draft)
    return draft


def approved_job(job, connection):
    reviewed = job.invoice_snapshot.get("controlled_execution_review")
    if reviewed and job.invoice_snapshot.get("operation_profile") == reviewed:
        profiles = _profiles(connection).filter(pk=reviewed)
        if profiles.filter(details__routine=True, details__profile=_profile_key(job.invoice_snapshot)).exists():
            return job.invoice.audit_events.filter(action=PREPARED, details__sha256=job.invoice_snapshot.get("candidate_sha256")).exists()
        return bool(profiles.filter(details__candidates__contains={
            str(job.invoice_id): job.invoice_snapshot.get("candidate_sha256"),
        }).exists())
    return bool(reviewed and _reviews(connection).filter(pk=reviewed, details__invoice=job.invoice_id,
        details__xml_sha256=job.invoice_snapshot.get("wire_sha256")).exists())
