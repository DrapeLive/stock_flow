"""Isolated actual XML publication over the existing financial run and version tables."""

import json
import re
from collections import Counter, defaultdict
from datetime import date
from decimal import Decimal
from hashlib import sha256
try:
    from itertools import batched
except ImportError:
    from itertools import islice

    def batched(iterable, n):
        iterator = iter(iterable)
        while batch := tuple(islice(iterator, n)):
            yield batch

from django.db.models import F, Q
from django.db.models.functions import Lower
from django.utils import timezone
from rest_framework.exceptions import PermissionDenied, ValidationError

from apps.business.datasets import commercial_operation
from .connection_lifecycle import master_record_id
from .master_sync import require_actual
from .models import (
    TallyBillOutstanding, TallyCustomerOutstanding, TallyFinancialCheckpoint, TallyInvoiceSyncJob,
    TallyLedger, TallyMasterCheckpoint, TallyOutstandingSnapshot, TallySyncBatch, TallySyncRun, TallyVoucherVersion,
)


PROTOCOL = "TALLY_XML_FINANCE_V1"
HISTORY = "VOUCHER_HISTORY"
OUTSTANDING = "OUTSTANDING"
LEDGER_BALANCE = "LEDGER_BALANCE"
POSTED_MOVEMENTS = "POSTED_MOVEMENTS"


def voucher_detail_state(evidence):
    source = evidence.get("invoice") or {}
    mode = source.get("entry_mode", "").casefold()
    if source.get("item_lines") or (source.get("ledger_lines") and "item invoice" not in mode):
        return "AVAILABLE"
    return "SOURCE_UNAVAILABLE" if source.get("source_observed") else "PENDING"


def movement_without_details(evidence):
    return {key: value for key, value in evidence.items() if key != "invoice"}


def _digest(value):
    from .services import canonical_hash

    return canonical_hash(value)


def _approved(connection, actor, capture_type, sync_id):
    baseline = require_actual(connection, actor)
    if baseline.get("onboarding_decision"):
        from .financial_baseline_review import approved_baseline

        approval = approved_baseline(connection, baseline, capture_type, sync_id)
    else:
        approvals = baseline.get("financial_approvals")
        approval = approvals.get(capture_type) if isinstance(approvals, dict) else None
    if not valid_approval(approval):
        raise PermissionDenied("This component requires separate approved independent financial evidence.")
    return baseline["epoch"], approval


def valid_approval(approval, *, allow_empty=False):
    return (isinstance(approval, dict) and isinstance(approval.get("batch_sha256"), list)
            and (bool(approval["batch_sha256"]) or allow_empty)
            and all(isinstance(value, str) and re.fullmatch(r"[0-9a-f]{64}", value)
                    for value in [approval.get("reference_sha256"), *approval["batch_sha256"]]))


def is_paged(capture):
    return bool(capture.get("initial_paged") or capture.get("delta_paged"))


def start_contract(connection, actor, data, capture):
    kind = capture.get("voucher_scope") or capture["capture_type"]
    routine = data.get("_routine_finance")
    if routine:
        epoch, approval = routine["epoch"], routine["approval"]
    else:
        epoch, approval = _approved(connection, actor, kind, data.get("sync_id"))
    check_manifest(data, capture, approval)
    from .voucher_history import _json

    return {**_json(capture), "source_epoch": epoch, "approval_sha256": _digest(approval),
            "reference_sha256": approval["reference_sha256"], "batch_sha256": approval["batch_sha256"],
            **({"ledger_report": True, "ledger_digests": routine.get("ledger_digests", {})}
               if routine and routine.get("ledger_report") else {}),
            **({"initial": True} if routine and routine.get("initial") else {}),
            **({("initial_paged" if routine.get("initial_paged") else "delta_paged"): True,
                "voucher_types": routine["voucher_types"],
                "initial_voucher_digests": approval["initial_voucher_digests"],
                "initial_ledger_digests": approval["initial_ledger_digests"]}
               if routine and is_paged(routine) else {}),
            **({"routine_authority": routine["authority"], "routine_expires": routine["expires"],
                "routine_request_id": routine["request"], "attestation_sha256": routine["attestation_sha256"],
                "routine_policy_sha256": routine["routine_policy_sha256"],
                "authorization": routine["authorization"],
                **({key: routine[key] for key in ("signed_payload_sha256", "verifier_signature") if key in routine})}
               if routine else {})}


def check_manifest(data, capture, approval):
    from .voucher_history import _json

    kind = capture["capture_type"]
    movement_scope = capture.get("voucher_scope")
    ledger_batches, voucher_batches = data["expected_batches"], data["expected_voucher_batches"]
    ledger_count, voucher_count = data["total_ledger_count"], data["total_voucher_count"]
    start, end, as_of = (capture.get(key) for key in ("period_start", "period_end", "accounting_date"))
    requires_base = bool(movement_scope) or kind == LEDGER_BALANCE
    delta = "movement_base" in capture
    initial = bool(data.get("_routine_finance", {}).get("initial"))
    paged = is_paged(data.get("_routine_finance", {}))
    if (kind not in (HISTORY, OUTSTANDING, LEDGER_BALANCE) or capture["transport"] != "XML"
        or capture["completeness"] != "COMPLETE" or "incremental" in capture
        or (movement_scope and kind != HISTORY) or requires_base != ("base_currency" in capture)
        or (delta and (movement_scope != POSTED_MOVEMENTS or end != as_of or (not paged and voucher_count > 1000)))
        or ("future_vouchers" in capture and not delta)
        or ("provider_calculated_ledgers" in capture and not (initial and paged))
        or ((delta or initial) and not paged) != ("movement_balances" in capture)
        or (paged and (not (initial or delta) or bool(ledger_batches) != bool(ledger_count)
            or not (1 if initial else 0) <= ledger_count <= 100000))
        or (initial and (delta or movement_scope != POSTED_MOVEMENTS or end != as_of or (not paged and voucher_count > 1000)))
        or "voucher_categories" in capture or "bill_count" in capture or data.get("sync_request_id")
        or not as_of or data["source_snapshot_at"] > timezone.now() or as_of > timezone.localdate(data["source_snapshot_at"])
        or (kind == HISTORY and (not start or not end or not start <= end <= as_of
            or (not paged and (ledger_batches or ledger_count)) or (voucher_count > 0) != bool(voucher_batches)
            or not (0 if initial else 1) <= voucher_count <= 100000))
        or (kind != HISTORY and (voucher_batches or voucher_count or not ledger_batches or not 0 < ledger_count <= 100000))
        or (kind == OUTSTANDING and (start or end))
        or (kind == LEDGER_BALANCE and (not start or end != as_of or start > as_of))
        or len(approval["batch_sha256"]) != (0 if paged else voucher_batches or ledger_batches)):
        raise ValidationError("The approved actual financial capture requires exact full component scope.")
    manifest = _json({"capture": capture, "sync_id": data.get("sync_id"), "source_snapshot_at": data["source_snapshot_at"],
                      "ledger_batches": ledger_batches,
                      "ledger_count": ledger_count, "voucher_batches": voucher_batches, "voucher_count": voucher_count})
    if not data.get("sync_id") or approval.get("manifest") != manifest:
        raise PermissionDenied("Use the approved financial capture manifest and run identity.")


def check_approval(run, actor, capture):
    if "routine_authority" in capture:
        from django.utils.dateparse import parse_datetime
        from .financial_baseline_review import routine_authority
        from .services import canonical_hash

        scope = require_actual(run.connection, actor)
        expires = parse_datetime(capture["routine_expires"])
        if is_paged(capture) and (run.received_voucher_batches or run.received_batches):
            from .routine_financial import MAX_EVIDENCE_AGE

            # Only a newly accepted manifest page advances updated_at. Exact replay cannot keep a stalled upload alive.
            expires = max(expires, run.updated_at + MAX_EVIDENCE_AGE)
        if capture.get("authorization") == "enrolled_company":
            from .routine_financial import company_authority

            decision = company_authority(run.connection, scope)
        else:
            decision = routine_authority(run.connection, scope)
        if (not decision or decision.pk != capture["routine_authority"] or scope["epoch"] != capture["source_epoch"]
                or (capture.get("routine_policy_sha256") and canonical_hash(decision.details) != capture["routine_policy_sha256"])
                or (run.status == "RUNNING" and timezone.now() >= expires)):
            raise PermissionDenied("The routine financial authorization or verifier evidence is no longer current.")
        return
    epoch, approved = _approved(run.connection, actor, capture.get("voucher_scope") or capture["capture_type"], run.sync_id)
    if epoch != capture["source_epoch"] or _digest(approved) != capture["approval_sha256"]:
        raise PermissionDenied("The approved financial source or evidence changed.")


def _native(value, company):
    key = master_record_id(value, company)
    if key is None or len(key) != 45:
        raise ValidationError("Require the complete compound identity in this exact Tally company.")
    return key


def _ledgers(run, keys, company):
    keys = set(keys)
    result = {}
    for ledger in TallyLedger.objects.select_for_update().filter(
        company_id=run.company_id, connection_id=run.connection_id,
    ).alias(native=Lower("external_id")).filter(native__in=keys):
        key = _native(ledger.external_id, company)
        if key in result:
            raise ValidationError("The verified ledger identity is ambiguous.")
        result[key] = ledger
    if keys != result.keys():
        raise ValidationError("An approved posting ledger is absent from the exact ledger baseline.")
    return result


def _ordered(rows):
    from .voucher_history import _json

    return sorted((_json(row) for row in rows), key=_digest)


def voucher_batch(data):
    """Normalize provider lists as multisets. Each canonical position is local to a version."""
    from .voucher_history import _json

    company = str(data["company_guid"])
    rows = []
    for voucher in data["vouchers"]:
        entries = [{**row, "ledger_guid": _native(row["ledger_guid"], company),
                    "allocations": _ordered(row["allocations"])} for row in voucher["postings"]]
        rows.append({**voucher, "voucher_guid": _native(voucher["voucher_guid"], company),
                     "party_ledger_guid": (_native(voucher["party_ledger_guid"], company)
                                           if voucher["party_ledger_guid"] is not None else None),
                     "postings": _ordered(entries)})
    return _json({**data, "vouchers": sorted(rows, key=lambda row: row["voucher_guid"])})


def ledger_batch(data):
    from .voucher_history import _json

    rows = [{**row, "ledger_guid": _native(row["ledger_guid"], str(data["company_guid"])),
             **({"bills": _ordered(row["bills"])} if "bills" in row else {})} for row in data["rows"]]
    return _json({**data, "rows": sorted(rows, key=lambda row: row["ledger_guid"])})


def _verify_batch(capture, payload):
    from .services import SyncConflict

    index = payload["batch_index"]
    hashes = capture["batch_sha256"]
    if (payload["company_guid"] != capture["company_guid"] or payload["envelope_sha256"] != capture["envelope_sha256"]
        or not 0 <= index < len(hashes) or _digest(payload) != hashes[index]):
        raise SyncConflict("This batch does not match the approved financial evidence.")


def stage(run, actor, data, kind, *, wire_rows=None):
    from .financial_capture import check_capture_scope
    from .serializers import INITIAL_FINANCIAL_PAGE_ROWS
    from .services import SyncConflict
    from .voucher_history import _stage

    with commercial_operation(run.company_id, lane="accounting"):
        run = TallySyncRun.objects.select_for_update().get(pk=run.pk)
        snapshot = TallyOutstandingSnapshot.objects.select_for_update().get(sync_run=run)
        capture = check_capture_scope(run, snapshot, actor)
        paged = is_paged(capture)
        if capture["protocol"] != PROTOCOL or (capture["capture_type"] != kind and not (paged and kind == LEDGER_BALANCE)):
            raise PermissionDenied("This run has a different financial scope.")
        payload = voucher_batch(data) if kind == HISTORY else ledger_batch(data)
        index = payload["batch_index"]
        if paged:
            digests = capture["initial_voucher_digests" if kind == HISTORY else "initial_ledger_digests"]
            rows = payload["vouchers" if kind == HISTORY else "rows"]
            if (not 0 <= index < len(digests) or not 1 <= len(rows) <= INITIAL_FINANCIAL_PAGE_ROWS
                    or _digest(wire_rows) != digests[index]
                    or payload["company_guid"] != capture["company_guid"]
                    or payload["envelope_sha256"] != capture["envelope_sha256"]
                    or (kind == HISTORY and any(row["voucher_type"] not in capture["voucher_types"]
                        or (capture.get("delta_paged") and row["accounting_effect"] == "UNKNOWN")
                        or (row["accounting_effect"] != "POSTED" and row["postings"]) for row in rows))):
                raise SyncConflict("This financial batch is outside the verified company and manifest.")
        else:
            _verify_batch(capture, payload)
        receipts = run.voucher_batches if kind == HISTORY else run.batches
        existing = receipts.filter(batch_index=index).first()
        if existing:
            if existing.payload_hash != _digest(payload):
                raise SyncConflict("This approved batch was already staged with different evidence.")
            return {"duplicate": True, "batch_index": index}
        if run.status != "RUNNING":
            raise SyncConflict("This capture is no longer accepting batches.")
        if kind == HISTORY:
            return _stage(run, index, _voucher_versions(run, capture, payload["vouchers"]), payload)
        if paged:
            return _stage_initial_balances(run, snapshot, capture, payload)
        return _stage_ledgers(run, snapshot, capture, payload)


def _voucher_versions(run, capture, rows):
    from .financial_capture import verified_capture_customers

    identities = {post["ledger_guid"] for row in rows for post in row["postings"]}
    parties = {row["party_ledger_guid"] for row in rows if row["party_ledger_guid"]}
    identities.update(parties)
    ledgers = _ledgers(run, identities, capture["company_guid"])
    customers = verified_capture_customers(run, [ledgers[key] for key in parties if ledgers[key].is_customer])
    versions = []
    base_currency = capture.get("base_currency")
    for row in rows:
        effect = row["accounting_effect"]
        if (not capture["period_start"] <= row["voucher_date"] <= capture["period_end"]
            or (row["state"] == "CANCELLED" and row["postings"])
            or (base_currency and effect == "UNKNOWN")
            or (effect == "POSTED" and (row["state"] != "REGULAR" or not row["postings"]
                or not _posting_currency_verified(row["postings"], base_currency)
                or sum(Decimal(post["amount"]) for post in row["postings"]) != 0))):
            raise ValidationError("The provider voucher status, dates or posting currency are inconsistent.")
        party = ledgers.get(row["party_ledger_guid"])
        customer = customers.get(party.pk) if party else None
        versions.append(TallyVoucherVersion(run=run, external_id=row["voucher_guid"], party_ledger=party,
            customer=customer, disposition="STAGED",
            evidence={**row, "company_guid": capture["company_guid"], "source_epoch": capture["source_epoch"],
                      "line_identity": "VERSION_LOCAL_POSITION", **({"base_currency": base_currency} if base_currency else {})}))
    return versions


def _posting_currency_verified(postings, base_currency):
    currencies = {post["currency"] for post in postings}
    if base_currency:
        return currencies <= {None, base_currency} and all(
            allocation["currency"] in (None, base_currency)
            for post in postings for allocation in post["allocations"]
        )
    return None not in currencies and len(currencies) == 1 and all(
        allocation["currency"] == post["currency"] for post in postings for allocation in post["allocations"]
    )


def _movement_evidence(evidence):
    header = {key: value for key, value in evidence.items() if key not in ("postings", "base_currency")}
    postings = _ordered([
        {**{key: val for key, val in post.items() if key != "allocations"},
         "currency": (post["currency"] or evidence.get("base_currency")) if evidence["accounting_effect"] == "POSTED" else None}
        for post in evidence["postings"]
    ])
    return header, postings


def _movement_display_change(previous, current):
    # The installed source has changed case and assigned numbers without incrementing AlterID.
    return (previous["voucher_type"].casefold() == current["voucher_type"].casefold()
            and {**previous, "voucher_type": current["voucher_type"], "voucher_number": current["voucher_number"]} == current)


def _continues_verified_voucher(previous, current, *, allow_display_change):
    return previous["master_id"] == current["master_id"] and (
        current["alter_id"] > previous["alter_id"]
        or (current["alter_id"] == previous["alter_id"] and (
            current == previous or (allow_display_change and _movement_display_change(previous, current))))
    )


def _allocation_details_enrichment(previous, current):
    if previous.get("allocation_details_observed") or current.get("allocation_details_observed") is not True:
        return False
    if any(allocation.get(field) for posting in previous["postings"] for allocation in posting["allocations"]
           for field in ("bill_id", "bill_date", "due_date")):
        return False

    def facts(voucher):
        currency = voucher.get("base_currency")
        return _ordered([
            {**posting, "currency": posting["currency"] or currency, "allocations": _ordered([
                {"bill_reference": allocation["bill_reference"], "bill_type": allocation["bill_type"],
                 "amount": allocation["amount"], "currency": allocation["currency"] or currency}
                for allocation in posting["allocations"]
            ])}
            for posting in voucher["postings"]
        ])

    return (previous["accounting_effect"] == current["accounting_effect"] == "POSTED"
            and previous["voucher_date"] == current["voucher_date"]
            and previous["state"] == current["state"]
            and previous["voucher_type"].casefold() == current["voucher_type"].casefold()
            and previous["reference_number"] == current["reference_number"]
            and facts(previous) == facts(current))


def _stage_ledgers(run, snapshot, capture, payload):
    from .financial_capture import verified_capture_customers
    from .services import SyncConflict

    rows = payload["rows"]
    keys = [row["ledger_guid"] for row in rows]
    ledgers = _ledgers(run, keys, capture["company_guid"])
    if (len(keys) != len(ledgers) or snapshot.customer_outstandings.filter(ledger__in=ledgers.values()).exists()
        or snapshot.customer_outstandings.count() + len(rows) > run.total_ledger_count):
        raise SyncConflict("The financial batch duplicates ledgers or exceeds approved coverage.")
    balance_only = capture["capture_type"] == LEDGER_BALANCE
    ledger_report = capture.get("ledger_report")
    if ledger_report:
        from .supplier_finance import require_supplier

        for ledger in ledgers.values():
            if not ledger.is_customer:
                require_supplier(ledger)
    customers = verified_capture_customers(run, [
        ledger for ledger in ledgers.values() if ledger.is_customer or not (balance_only or ledger_report)
    ])
    now = timezone.now()
    balances, bills, identities = [], [], set()
    for row in rows:
        ledger = ledgers[row["ledger_guid"]]
        customer = customers.get(ledger.pk)
        if balance_only:
            if row["closing_basis"] == "RECONCILED_ZERO" and Decimal(row["amount"]) != 0:
                raise ValidationError("A reconciled zero closing requires an exact zero amount.")
            currency = capture["base_currency"]
            balances.append(TallyCustomerOutstanding(company_id=run.company_id, snapshot=snapshot, ledger=ledger,
                customer=customer, currency=currency, signed_balance=Decimal(row["amount"]), last_synced_at=now,
                source_evidence={**row, "currency": currency}))
            continue
        totals = Counter()
        for bill in row["bills"]:
            side, amount = bill["side"], Decimal(bill["amount"])
            bill_date, due_date = bill["bill_date"], bill["due_date"]
            if (bill_date and bill_date > capture["accounting_date"]) or (bill_date and due_date and due_date < bill_date):
                raise ValidationError("The approved bill dates are inconsistent with this snapshot.")
            identity = (["native", bill["native_bill_id"]] if "native_bill_id" in bill
                        else [side, bill["bill_reference"], bill_date])
            key = _digest([str(run.sync_id), row["ledger_guid"], *identity])
            if key in identities:
                raise ValidationError("The official bill report does not distinguish two rows on the same ledger.")
            identities.add(key)
            totals[side] += amount
            bills.append(TallyBillOutstanding(snapshot=snapshot, ledger=ledger, customer=customer,
                source_identity=key, bill_reference=bill["bill_reference"], bill_date=bill_date, due_date=due_date,
                pending_amount=amount if side == "RECEIVABLE" else -amount,
                balance_type="DEBIT" if side == "RECEIVABLE" else "CREDIT",
                source_evidence={**bill, "ledger_guid": row["ledger_guid"], "currency": row["currency"],
                                 "snapshot_row_id": key, "due_date_status": "VERIFIED" if due_date else "MISSING"}))
        receivable, credit = Decimal(row["receivable"]), Decimal(row["credit"])
        on_account = {key: row[key] for key in ("on_account_receivable", "on_account_credit")}
        total_receivable = totals["RECEIVABLE"] + Decimal(on_account["on_account_receivable"])
        total_credit = totals["CREDIT"] + Decimal(on_account["on_account_credit"])
        if (total_receivable, total_credit) != (receivable, credit):
            raise ValidationError("Official bills and on-account amounts do not reconcile to the gross balances.")
        if row.get("report_scope") and (not ledger_report or not row["bills"] or any(map(Decimal, on_account.values()))):
            raise ValidationError("Named-bill coverage requires a scoped report with observed bills only.")
        balances.append(TallyCustomerOutstanding(company_id=run.company_id, snapshot=snapshot, ledger=ledger,
            customer=customer, currency=row["currency"], signed_balance=receivable-credit,
            receivable_amount=receivable, credit_amount=credit, last_synced_at=now,
            source_evidence={"ledger_guid": row["ledger_guid"], "currency": row["currency"],
                             **({"report_scope": row["report_scope"]} if row.get("report_scope") else on_account),
                             **({"report_sha256": row["report_sha256"]} if "report_sha256" in row else {})}))
    TallyCustomerOutstanding.objects.bulk_create(balances)
    TallyBillOutstanding.objects.bulk_create(bills)
    TallySyncBatch.objects.create(run=run, batch_index=payload["batch_index"], record_count=len(rows),
                                 payload_hash=_digest(payload))
    run.received_batches = run.batches.count()
    run.received_ledger_count = snapshot.customer_outstandings.count()
    run.save(update_fields=["received_batches", "received_ledger_count", "updated_at"])
    return {"duplicate": False, "batch_index": payload["batch_index"]}


def _stage_initial_balances(run, snapshot, capture, payload):
    from .financial_capture import verified_capture_customers
    from .services import SyncConflict

    rows = payload["rows"]
    if run.received_ledger_count + len(rows) > run.total_ledger_count:
        raise SyncConflict("Initial ledger pages exceed the declared coverage.")
    ledgers = _ledgers(run, (row["ledger_guid"] for row in rows), capture["company_guid"])
    if len(ledgers) != len(rows) or snapshot.customer_outstandings.filter(ledger__in=ledgers.values()).exists():
        raise SyncConflict("An initial balance occurs in more than one row.")
    customers = verified_capture_customers(run, [ledger for ledger in ledgers.values() if ledger.is_customer])
    now = timezone.now()
    TallyCustomerOutstanding.objects.bulk_create([
        TallyCustomerOutstanding(company_id=run.company_id, snapshot=snapshot, ledger=ledger,
            customer=customers.get(ledger.pk), currency=capture["base_currency"],
            signed_balance=Decimal(row["months"][-1]["closing"]), last_synced_at=now,
            source_evidence={**row, "opening_balance": row["opening"], "currency": capture["base_currency"]})
        for row in rows for ledger in (ledgers[row["ledger_guid"]],)
    ])
    TallySyncBatch.objects.create(run=run, batch_index=payload["batch_index"], record_count=len(rows),
                                 payload_hash=_digest(payload))
    run.received_batches += 1
    run.received_ledger_count += len(rows)
    run.save(update_fields=["received_batches", "received_ledger_count", "updated_at"])
    return {"duplicate": False, "batch_index": payload["batch_index"]}


def provider_calculated_roots(connection_id, workspace_revision, epoch):
    records = TallyMasterCheckpoint.objects.filter(connection_id=connection_id, workspace_revision=workspace_revision,
        source__epoch=epoch, component="ledgers", recovery_reason="",
    ).values_list("evidence__records", flat=True).first() or {}
    return {key for key, row in records.items() if row.get("root") is True}


def verify_receipts(run, capture):
    from .services import SyncConflict

    receipts = run.voucher_batches if capture["capture_type"] == HISTORY else run.batches
    if is_paged(capture):
        if (list(receipts.order_by("batch_index").values_list("batch_index", flat=True))
                != list(range(run.expected_voucher_batches))
                or run.voucher_versions.count() != run.total_voucher_count):
            raise SyncConflict("The paged voucher batch manifest is incomplete.")
        return  # The common finalizer checks ledger receipts and counts.
    hashes = list(receipts.order_by("batch_index").values_list("batch_index", "payload_hash"))
    if hashes != list(enumerate(capture["batch_sha256"])):
        raise SyncConflict("The approved financial batch manifest is incomplete.")


def require_outstanding_coverage(run, rows):
    from .financial_capture import financial_ledger_authority
    from .services import SyncConflict

    expected = TallyLedger.objects.filter(connection=run.connection, company_id=run.company_id, is_customer=True,
        customer__company_id=run.company_id, customer__dataset_id=run.connection.dataset_id,
        customer__tally_ledger_id=F("pk"), customer__is_active=True,
        customer__import_status="ACTIVE", customer__tally_synced_at__isnull=False,
    ).filter(financial_ledger_authority(run.company, "pk", "connection_id", "external_id")).values_list("pk", flat=True)
    if set(expected) != {row.ledger_id for row in rows}:
        raise SyncConflict("Official outstanding requires the current verified customer ledger census, including explicit zeros.")


def require_ledger_coverage(run, rows):
    from .services import SyncConflict

    expected = TallyLedger.objects.filter(connection_id=run.connection_id, company_id=run.company_id).values_list("pk", flat=True)
    if set(expected) != {row.ledger_id for row in rows}:
        raise SyncConflict("Ledger balances require the current complete ledger identity census.")


def retained_financial_versions(connection_id, workspace_revision, epoch):
    return TallyVoucherVersion.objects.filter(
        run__connection_id=connection_id, run__workspace_revision=workspace_revision,
        run__status__in=("COMPLETED", "SUPERSEDED"),
        run__snapshot__reconciliation__financial_capture__protocol=PROTOCOL,
        run__snapshot__reconciliation__financial_capture__source_epoch=epoch,
        disposition__in=("VERIFIED", "HELD"),
    ).order_by("external_id", "-run__source_snapshot_at", "-pk").distinct("external_id")


def current_invoice_voucher_versions(jobs, *, workspace_revision=None, source_epoch=None):
    groups = defaultdict(list)
    for job in jobs:
        receipt = job.reconciliation_details.get("creation_receipt") or {}
        epoch = job.invoice_snapshot.get("source_epoch")
        identity = job.tally_voucher_identifier.lower()
        if (job.verified_at and epoch and (source_epoch is None or source_epoch == epoch)
                and receipt.get("master_id") and identity):
            revision = job.workspace_revision if workspace_revision is None else workspace_revision
            groups[job.company_id, job.connection_id, revision, epoch].append((job, identity, receipt))
    for (company, connection, revision, epoch), batch in groups.items():
        # Choose the latest publication before checking disposition. A held version
        # cannot be replaced by an older verified observation.
        versions = {row.external_id: row for row in retained_financial_versions(connection, revision, epoch).filter(
            external_id__in={identity for _, identity, _ in batch}, run__company_id=company,
            run__source_snapshot_at__gte=min(job.verified_at for job, _, _ in batch),
            run__snapshot__status__in=("COMPLETE", "SUPERSEDED"),
            run__snapshot__reconciliation__verified=True,
        ).select_related("run")}
        for job, identity, receipt in batch:
            version = versions.get(identity)
            if (version and version.disposition == "VERIFIED" and version.run.source_snapshot_at >= job.verified_at
                    and version.evidence.get("master_id") == receipt["master_id"]
                    and version.evidence.get("company_guid") == receipt.get("company_guid")):
                yield job, version


def _current_invoice_voucher_version(job):
    return next((version for _, version in current_invoice_voucher_versions([job])), None)


def retained_invoice_document_reference(job):
    version = _current_invoice_voucher_version(job)
    if (version and version.voucher_id and job.ledger_id and version.party_ledger_id == job.ledger_id
            and voucher_detail_state(version.evidence) == "AVAILABLE"):
        return {"voucher": version.voucher_id, "version": version.pk, "ledger": job.ledger_id}
    return None


def current_invoice_voucher(job):
    version = _current_invoice_voucher_version(job)
    if version is None:
        return None
    evidence = version.evidence
    current = {"state": evidence["state"], "number": evidence["voucher_number"],
               "date": evidence["voucher_date"], "observed_at": version.run.source_snapshot_at}
    if voucher_detail_state(evidence) == "AVAILABLE" and version.party_ledger_id == job.ledger_id and job.ledger_id:
        from .customer_ledger import _imported_invoice

        document = _imported_invoice(evidence["invoice"], job.connection.name, job.ledger.name)
        current.update({key: document[key] for key in ("item_lines", "totals", "taxes", "rounding", "charges", "particulars")})
        if document.get("e_invoice"):
            current["e_invoice"] = document["e_invoice"]
    return current


def _matches_verified_execution(run, capture, row, target, job):
    from .invoice_rehearsal import _verify_creation_receipt

    evidence = row.evidence
    details = job.reconciliation_details
    receipt = details.get("creation_receipt") or {}
    if (job.invoice_snapshot.get("source_epoch") != capture["source_epoch"]
            or receipt.get("company_guid") != capture["company_guid"]
            or receipt.get("master_id") != evidence["master_id"]
            or target.alter_id > evidence["alter_id"]):
        return False
    if job.workspace_revision == run.workspace_revision:
        return True

    # The execution projection outlives workspace activation. Only its original
    # installed, verified receipt can link an independent read in a later revision.
    readback = details.get("creation_readback") or {}
    claim = details.get("synthetic_claim") or {}
    if (details.get("verified") is not True or not details.get("installed_transport")
            or details.get("voucher_id") != target.pk or details.get("master_id") != evidence["master_id"]
            or job.invoice_snapshot.get("external_reference") != target.reference_number
            or readback.get("company_guid") != capture["company_guid"]
            or readback.get("master_id") != evidence["master_id"] or readback.get("optional") is not True
            or master_record_id(readback.get("voucher_guid"), capture["company_guid"]) != row.external_id
            or any(claim.get(key) != value for key, value in {
                "job_id": job.pk, "brand_id": run.company_id, "dataset_id": run.connection.dataset_id,
                "connection_id": run.connection_id, "workspace_revision": job.workspace_revision,
                "company_guid": capture["company_guid"], "operation": "OPTIONAL_SALES",
            }.items())):
        return False
    try:
        _verify_creation_receipt(job, claim, required=True)
    except ValidationError:
        return False
    return True


def publish_vouchers(run, capture, ledger_rows=()):
    from .financial_capture import verified_capture_customers
    from .ledger_voucher_sync import BROWSING_SOURCE
    from .ledger_outstandings import voucher_dependencies
    from .services import SyncConflict
    from .voucher_history import (
        VERIFIED_SOURCE, _find_vouchers, _persist_projection_batch, _projection, _protected_references, _staged,
    )

    paged = is_paged(capture)
    rows = _staged(run, stream=paged)
    delta = capture.get("movement_base")
    cp = TallyFinancialCheckpoint.objects.select_for_update(of=("self",)).select_related("publication__snapshot").filter(
        connection=run.connection, workspace_revision=run.workspace_revision).first()
    if delta and (not cp or str(cp.publication.sync_id) != delta
                  or cp.publication.status != "COMPLETED" or cp.publication.snapshot.status != "COMPLETE"
                  or cp.publication.snapshot.reconciliation.get("verified") is not True
                  or cp.publication.snapshot.reconciliation.get("movements_verified") is not True
                  or cp.source.get("movement_currency") != capture["base_currency"]):
        raise SyncConflict("The reviewed movement delta requires the original verified checkpoint.")
    retained = retained_financial_versions(run.connection_id, run.workspace_revision, capture["source_epoch"])
    initial = capture.get("initial", False)
    if paged and initial and retained.exists():
        raise SyncConflict("A first import cannot replace existing verified financial history.")
    previous = {} if paged and initial else {row.external_id: row for row in retained}
    if paged:
        capture = {**capture, "movement_balances": [row.source_evidence for row in ledger_rows]}
    if initial:
        expected = set(TallyLedger.objects.filter(connection_id=run.connection_id,
            company_id=run.company_id).annotate(native=Lower("external_id")).values_list("native", flat=True))
        if paged:
            _, census = _paged_movement_census(rows.order_by("external_id"))
        else:
            census = _movement_census({}, rows)
        unknown = (rows.filter(evidence__accounting_effect="UNKNOWN").exists() if paged else
                   any(row.evidence["accounting_effect"] == "UNKNOWN" for row in rows))
        held_balances = set(capture.get("provider_calculated_ledgers", {}))
        if held_balances and not held_balances <= provider_calculated_roots(
                run.connection_id, run.workspace_revision, capture["source_epoch"]):
            raise SyncConflict("Only verified reserved ledgers can have provider-calculated balances.")
        covered = {row["ledger_guid"] for row in capture["movement_balances"]}
        if (cp or previous or census != capture["envelope_sha256"]
                or held_balances & covered or covered | held_balances != expected
                or unknown):
            raise SyncConflict("Initial finance must match a new complete voucher and ledger scope.")
    if paged and initial:
        if rows.order_by().values("evidence__master_id").distinct().count() != run.total_voucher_count:
            raise SyncConflict("The initial voucher census duplicated a MasterID.")
    else:
        incoming = {row.external_id for row in rows}
        if ((not delta and previous.keys() - incoming)
                or len({row.evidence["master_id"] for row in rows}) != len(rows) or len(incoming) != len(rows)):
            raise SyncConflict("The full voucher census omitted an existing identity or duplicated a MasterID.")
    if delta:
        count = len(previous.keys() | incoming)
        if (len(previous) != cp.record_count or count > 100000
                or _movement_census(previous, rows) != capture["envelope_sha256"]):
            raise SyncConflict("The reviewed movement census differs from the retained checkpoint and staged rows.")
    else:
        count = run.total_voucher_count if paged else len(rows)
    source = {"version": PROTOCOL, "epoch": capture["source_epoch"], "company_guid": capture["company_guid"],
              "period_start": capture["period_start"], "period_end": capture["period_end"]}
    movement_currency = capture.get("base_currency")
    if movement_currency:
        source["movement_currency"] = movement_currency
    previous_currency = cp.source.get("movement_currency") if cp else None
    enriching = bool(previous_currency and not movement_currency)
    previous_scope = {**source, "movement_currency": previous_currency} if enriching else source
    extending = bool(cp and cp.cursor == 0 and movement_currency and cp.source.get("period_end", "") < source["period_end"]
        and cp.source == {**source, "period_end": cp.source.get("period_end")})
    if cp and cp.source != previous_scope and not extending:
        raise SyncConflict("A full financial publication cannot replace a different epoch, period or profile.")
    balances = reconcile_movement_balances(
        capture, previous, rows.iterator(chunk_size=200) if paged and initial else rows,
    ) if delta or initial else {}
    movements_verified = bool(movement_currency or enriching or (cp and cp.publication.snapshot.reconciliation.get("movements_verified")))
    protected = list(_protected_references(run).values_list("external_id", "reference_number"))
    protected_ids = {key.lower() for key, _ in protected}
    execution_scope = Q(connection_id=run.connection_id)
    if run.connection.dataset_id is not None:
        execution_scope |= Q(connection__dataset_id=run.connection.dataset_id)
    jobs = TallyInvoiceSyncJob.objects.filter(execution_scope, company_id=run.company_id).exclude(tally_voucher_identifier="")
    execution_ids = {key.lower() for key in jobs.values_list("tally_voucher_identifier", flat=True)}
    verified_executions = jobs.filter(connection_id=run.connection_id, workspace_revision__lte=run.workspace_revision,
        verified_at__lte=run.source_snapshot_at).annotate(identity=Lower("tally_voucher_identifier"))
    references = {ref for _, ref in protected if ref}
    seen = {v.evidence["master_id"]: v.external_id for v in previous.values()}
    held = 0 if paged else sum(row.evidence["accounting_effect"] == "UNKNOWN" for row in rows)
    outcomes = Counter()
    outstanding_affected = set()
    verified_detail_read = (capture.get("authorization") == "enrolled_company"
                            or bool(capture.get("routine_authority") and capture.get("verifier_signature")))
    chunks = batched(rows.iterator(chunk_size=200), 200) if paged else (rows,)
    for chunk in chunks:
        projection_batch = ([], defaultdict(list), timezone.now()) if paged else None
        targets = _find_vouchers(run, [row.external_id for row in chunk])
        matching_jobs = defaultdict(list)
        archived_executions = {}
        execution_candidates = [key for key, target in targets.items()
                                if key in execution_ids and target.source_transport == "XML"]
        if movement_currency and execution_candidates:
            for job in verified_executions.filter(identity__in=execution_candidates):
                matching_jobs[job.identity].append(job)
            archived_targets = [targets[key].pk for key, matches in matching_jobs.items()
                                if len(matches) == 1 and matches[0].workspace_revision < run.workspace_revision]
            if archived_targets:
                archived_executions = {version.voucher_id: version.evidence for version in TallyVoucherVersion.objects.filter(
                    voucher_id__in=archived_targets, disposition="VERIFIED", run__connection_id=run.connection_id,
                    run__workspace_revision__lt=run.workspace_revision, run__status__in=("COMPLETED", "SUPERSEDED"),
                    run__snapshot__status__in=("COMPLETE", "SUPERSEDED"), run__snapshot__reconciliation__verified=True,
                    run__snapshot__reconciliation__financial_capture__protocol=PROTOCOL,
                    run__snapshot__reconciliation__financial_capture__source_epoch=capture["source_epoch"],
                    run__snapshot__reconciliation__financial_capture__company_guid=capture["company_guid"],
                ).order_by("voucher_id", "-run__source_snapshot_at", "-pk").distinct("voucher_id")}
        archived = {}
        if initial and targets:
            archived = {version.voucher_id: version for version in TallyVoucherVersion.objects.filter(
                voucher_id__in=[target.pk for target in targets.values() if target.source_transport == VERIFIED_SOURCE],
                disposition="VERIFIED", run_id=F("voucher__sync_run_id"), run__connection_id=run.connection_id,
                run__workspace_revision__lt=run.workspace_revision, run__status__in=("COMPLETED", "SUPERSEDED"),
                run__snapshot__status__in=("COMPLETE", "SUPERSEDED"), run__snapshot__reconciliation__verified=True,
                run__snapshot__reconciliation__financial_capture__protocol=PROTOCOL,
                run__snapshot__reconciliation__financial_capture__source_epoch=capture["source_epoch"],
                run__snapshot__reconciliation__financial_capture__company_guid=capture["company_guid"],
            )}
        keys = {post["ledger_guid"] for row in chunk for post in row.evidence["postings"]}
        parties = {row.evidence["party_ledger_guid"] for row in chunk if row.evidence["party_ledger_guid"]}
        keys.update(parties)
        ledgers = _ledgers(run, keys, capture["company_guid"])
        customers = verified_capture_customers(run, [ledgers[key] for key in parties if ledgers[key].is_customer])
        for row in chunk:
            evidence = row.evidence
            old = previous.get(row.external_id)
            invoice_enrichment = False
            allocation_enrichment = False
            if (delta and verified_detail_read and old
                    and evidence["alter_id"] == old.evidence["alter_id"]):
                previous_movement = movement_without_details(old.evidence)
                current_movement = movement_without_details(evidence)
                if _allocation_details_enrichment(old.evidence, evidence):
                    # This read adds native bill fields to the original, already verified posting.
                    row.evidence = evidence = {**old.evidence, "postings": evidence["postings"],
                                               "allocation_details_observed": True}
                    allocation_enrichment = True
                elif "invoice" in evidence and voucher_detail_state(old.evidence) == "AVAILABLE":
                    # Keep the original document when only same-marker header spellings change.
                    previous_invoice = old.evidence["invoice"]
                    incoming_invoice = evidence["invoice"]
                    # A same-marker IRN observation may supplement a verified, identical
                    # document. It cannot alter postings, party, or other invoice details.
                    if (incoming_invoice.get("e_invoice")
                            and current_movement == previous_movement
                            and {k: v for k, v in incoming_invoice.items() if k != "e_invoice"}
                            == {k: v for k, v in previous_invoice.items() if k != "e_invoice"}):
                        previous_invoice = {**previous_invoice, "e_invoice": incoming_invoice["e_invoice"]}
                        invoice_enrichment = True
                    evidence = row.evidence = {**current_movement, "invoice": previous_invoice}
                elif ("invoice" in evidence
                        and current_movement["voucher_type"].casefold() == previous_movement["voucher_type"].casefold()
                        and _movement_evidence({**current_movement, "voucher_number": previous_movement["voucher_number"],
                                                "voucher_type": previous_movement["voucher_type"]})
                        == _movement_evidence(previous_movement)):
                    # Tally can renumber without a new AlterID. A detail-only read keeps the already verified header.
                    evidence = row.evidence = {**old.evidence, "invoice": evidence["invoice"]}
                    invoice_enrichment = True
            party = ledgers.get(evidence["party_ledger_guid"])
            customer = customers.get(party.pk) if party else None
            if (row.party_ledger_id != (party.pk if party else None)
                or row.customer_id != (customer.pk if customer else None)):
                raise SyncConflict("Voucher party attribution changed after staging.")
            if seen.get(evidence["master_id"], row.external_id) != row.external_id or (old and (
                old.evidence["master_id"] != evidence["master_id"] or evidence["alter_id"] < old.evidence["alter_id"]
                or (evidence["alter_id"] == old.evidence["alter_id"]
                    and (old.party_ledger_id != row.party_ledger_id or old.customer_id != row.customer_id))
                or (evidence["alter_id"] == old.evidence["alter_id"] and evidence != old.evidence
                    and not (enriching and _movement_evidence(evidence) == _movement_evidence(old.evidence))
                    and not (movement_currency and _movement_display_change(old.evidence, evidence))
                    and not invoice_enrichment and not allocation_enrichment))):
                raise SyncConflict("A voucher identity or payload changed without a valid newer revision.")
            row.disposition = "HELD" if evidence["accounting_effect"] == "UNKNOWN" else "VERIFIED"
            target = targets.get(row.external_id)
            prior_revision = archived.get(target.pk) if target else None
            # The native projection belongs to the company, while financial versions belong to a workspace revision.
            # A verified reactivation can reuse the projection and publish a new version without changing history.
            reactivating = (prior_revision and prior_revision.external_id == row.external_id
                and _continues_verified_voucher(prior_revision.evidence, evidence, allow_display_change=bool(movement_currency)))
            reference = evidence["reference_number"]
            # Link the independently verified financial version without changing the original execution projection.
            matches = matching_jobs.get(row.external_id, ())
            preserve_execution = (
                row.disposition == "VERIFIED" and len(matches) == 1
                and row.external_id not in protected_ids and reference not in references
                and target and target.source_transport == "XML" and reference and reference == target.reference_number
                and _matches_verified_execution(run, capture, row, target, matches[0])
            )
            if preserve_execution and (archived_evidence := archived_executions.get(target.pk)) and not old:
                preserve_execution = _continues_verified_voucher(archived_evidence, evidence, allow_display_change=True)
            if not preserve_execution and (
                row.external_id in protected_ids or row.external_id in execution_ids or reference in references
                or (target and target.source_transport != BROWSING_SOURCE
                    and (target.source_transport != VERIFIED_SOURCE or not (old or reactivating)))):
                if row.disposition != "HELD":
                    raise SyncConflict("The approved voucher overlaps protected execution or reconciliation evidence.")
                target = None
            if old and evidence == old.evidence:
                row.disposition = "REPLAY"
                row.evidence = {"replays_version": old.pk}
            elif row.disposition == "VERIFIED" and not preserve_execution and not (
                    target and (invoice_enrichment or allocation_enrichment)):
                target = _projection(run, row, target, {
                    **{key: evidence[key] for key in ("alter_id", "voucher_date", "voucher_number", "voucher_type", "reference_number")},
                    "party_ledger_name": party.name if party else "", "is_cancelled": evidence["state"] == "CANCELLED",
                    "is_optional": evidence["state"] == "OPTIONAL", "source_transport": VERIFIED_SOURCE,
                }, projection_batch=projection_batch)
            row.voucher = target
            if movements_verified and cp and row.disposition == "VERIFIED":
                outstanding_affected.update(voucher_dependencies(old.evidence if old else {}, evidence))
            outcomes[row.disposition] += 1
        if projection_batch is not None:
            _persist_projection_batch(run, projection_batch)
            for row in chunk:
                row.voucher_id = row.voucher.pk if row.voucher is not None else None
        TallyVoucherVersion.objects.bulk_update(chunk, ("voucher", "disposition", "evidence"), batch_size=100)
    if balances and not paged:
        scoped = _ledgers(run, balances, capture["company_guid"])
        customers = verified_capture_customers(run, [ledger for ledger in scoped.values() if ledger.is_customer])
        stamp = timezone.now()
        TallyCustomerOutstanding.objects.bulk_create([
            TallyCustomerOutstanding(company_id=run.company_id, snapshot=run.snapshot, ledger=ledger,
                customer=customers.get(ledger.pk), currency=movement_currency, signed_balance=Decimal(balances[key]["amount"]),
                last_synced_at=stamp, source_evidence=balances[key])
            for key, ledger in scoped.items()
        ])
    TallyFinancialCheckpoint.objects.update_or_create(connection=run.connection, workspace_revision=run.workspace_revision,
        defaults={"baseline": cp.baseline if cp else run, "publication": run, "source": source, "cursor": 0,
                  "record_count": count, "manifest_digest": capture["approval_sha256"]})
    return {"voucher_count": count, "held_count": held, "replayed_count": outcomes["REPLAY"],
            "movements_verified": movements_verified, "allocation_evidence_held": bool(movement_currency),
            "outstanding_affected": sorted(outstanding_affected),
            **({"provider_calculated_balance_held": len(capture["provider_calculated_ledgers"])}
               if "provider_calculated_ledgers" in capture else {}),
            **({"reconciled_movement_ledgers": len(balances)} if delta or initial else {})}


def _movement_census(previous, rows):
    """Bind the exact retained and changed headers to the independently reviewed census."""
    merged = {**previous, **{row.external_id: row for row in rows}}
    fields = ("master_id", "alter_id", "voucher_date", "voucher_type", "state")
    return _digest([[key, *(merged[key].evidence[field] for field in fields)] for key in sorted(merged)])


def _paged_movement_census(rows):
    fields = ("external_id", "evidence__master_id", "evidence__alter_id", "evidence__voucher_date",
              "evidence__voucher_type", "evidence__state")
    digest = sha256(b"[")
    count = 0
    for row in rows.values_list(*fields).iterator(chunk_size=500):
        if count:
            digest.update(b",")
        digest.update(json.dumps(row, separators=(",", ":"), default=str).encode("utf-8"))
        count += 1
    digest.update(b"]")
    return count, digest.hexdigest()


def reconcile_movement_balances(capture, previous, rows):
    from .services import SyncConflict

    def posted(version):
        return version.evidence["postings"] if version and version.evidence["accounting_effect"] == "POSTED" else ()

    def vector(version):
        return Counter((version.evidence["voucher_date"], post["ledger_guid"], Decimal(post["amount"]),
                        post["currency"] or capture["base_currency"]) for post in posted(version))

    affected, legacy_affected = set(), set()
    initial = capture.get("initial", False)
    if not initial:
        for row in rows:
            old = previous.get(row.external_id)
            keys = {post["ledger_guid"] for version in (old, row) for post in posted(version)}
            legacy_affected.update(keys)
            if vector(old) != vector(row):
                affected.update(keys)
    reports = {entry["ledger_guid"]: entry for entry in capture["movement_balances"]}
    if ((not initial and reports.keys() != affected and reports.keys() != legacy_affected)
            or len(reports) != len(capture["movement_balances"])):
        raise SyncConflict("The reviewed monthly summaries must cover the exact previous and current posting ledgers.")
    if not reports:
        return {}
    start, end = (date.fromisoformat(capture[key]) for key in ("period_start", "period_end"))
    if end < start:
        raise SyncConflict("The affected-ledger reconciliation is outside the supported books period.")
    month_count = (end.year - start.year) * 12 + end.month - start.month + 1
    movements = Counter()
    versions = rows if initial else {**previous, **{row.external_id: row for row in rows}}.values()
    for version in versions:
        day = date.fromisoformat(version.evidence["voucher_date"])
        if not start <= day <= end:
            raise SyncConflict("A retained movement is outside the reviewed reporting period.")
        month = (day.year - start.year) * 12 + day.month - start.month
        for post in posted(version):
            if initial and post["ledger_guid"] not in reports:
                raise SyncConflict("A posted ledger is outside the verified first-import balance reports.")
            if post["ledger_guid"] in reports:
                if post["currency"] not in (None, capture["base_currency"]):
                    raise SyncConflict("A retained posting does not have the reviewed base currency.")
                amount = Decimal(post["amount"])
                movements[post["ledger_guid"], month, amount < 0] += amount
    result = {}
    for ledger, report in reports.items():
        if len(report["months"]) != month_count:
            raise SyncConflict("The affected ledger monthly report is incomplete.")
        reported_openings = report.get("reported_openings", [])
        whole_period = report.get("whole_period_balance")
        if bool(reported_openings) != bool(whole_period):
            raise SyncConflict("Separate period openings require an independently verified full Trial Balance.")
        period_openings = {}
        for observation in reported_openings:
            day = date.fromisoformat(observation["period_start"])
            month = (day.year - start.year) * 12 + day.month - start.month
            if not start < day <= end or day.day != 1 or month % 12 or month in period_openings:
                raise SyncConflict("The reported opening is outside the verified ledger report period.")
            period_openings[month] = Decimal(observation["amount"])
        books_opening = closing = unbroken_closing = Decimal(report["opening"])
        for month, observation in enumerate(report["months"]):
            debit, credit = (movements[ledger, month, debit] for debit in (True, False))
            unbroken_closing += debit + credit
            closing = period_openings.get(month, closing) + debit + credit
            if tuple(Decimal(observation[key]) for key in ("debit", "credit", "closing")) != (debit, credit, closing):
                raise SyncConflict("Retained and changed posted entries disagree with the reviewed monthly report.")
        if whole_period and (Decimal(whole_period["opening"]), Decimal(whole_period["closing"])) != (
            books_opening, unbroken_closing,
        ):
            raise SyncConflict("The full Trial Balance disagrees with the verified ledger history.")
        result[ledger] = {"ledger_guid": ledger, "opening_balance": report["opening"],
                          "amount": format(closing, ".2f"), "currency": capture["base_currency"],
                          "report_sha256": report["report_sha256"],
                          **({"reported_openings": reported_openings, "whole_period_balance": whole_period}
                             if reported_openings else {})}
    return result
