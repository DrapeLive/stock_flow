"""Isolated actual XML publication over the existing financial run and version tables."""

import re
from collections import Counter
from datetime import date
from decimal import Decimal

from django.db.models import F
from django.db.models.functions import Lower
from django.utils import timezone
from rest_framework.exceptions import PermissionDenied, ValidationError

from apps.business.datasets import commercial_operation
from .connection_lifecycle import master_record_id
from .master_sync import require_actual
from .models import (
    TallyBillOutstanding, TallyCustomerOutstanding, TallyFinancialCheckpoint, TallyInvoiceSyncJob,
    TallyLedger, TallyOutstandingSnapshot, TallySyncBatch, TallySyncRun, TallyVoucherVersion,
)


PROTOCOL = "TALLY_XML_FINANCE_V1"
HISTORY = "VOUCHER_HISTORY"
OUTSTANDING = "OUTSTANDING"
LEDGER_BALANCE = "LEDGER_BALANCE"
POSTED_MOVEMENTS = "POSTED_MOVEMENTS"


def _digest(value):
    from .services import canonical_hash

    return canonical_hash(value)


def _approved(connection, actor, capture_type):
    baseline = require_actual(connection, actor)
    approvals = baseline.get("financial_approvals")
    approval = approvals.get(capture_type) if isinstance(approvals, dict) else None
    if (not isinstance(approval, dict) or not isinstance(approval.get("batch_sha256"), list)
        or not approval["batch_sha256"]
        or not all(isinstance(value, str) and re.fullmatch(r"[0-9a-f]{64}", value)
                   for value in [approval.get("reference_sha256"), *approval["batch_sha256"]])):
        raise PermissionDenied("This component requires separate approved independent financial evidence.")
    return baseline["epoch"], approval


def start_contract(connection, actor, data, capture):
    from .voucher_history import _json

    kind = capture["capture_type"]
    movement_scope = capture.get("voucher_scope")
    epoch, approval = _approved(connection, actor, movement_scope or kind)
    ledger_batches, voucher_batches = data["expected_batches"], data["expected_voucher_batches"]
    ledger_count, voucher_count = data["total_ledger_count"], data["total_voucher_count"]
    start, end, as_of = (capture.get(key) for key in ("period_start", "period_end", "accounting_date"))
    requires_base = bool(movement_scope) or kind == LEDGER_BALANCE
    if (kind not in (HISTORY, OUTSTANDING, LEDGER_BALANCE) or capture["transport"] != "XML"
        or capture["completeness"] != "COMPLETE" or "incremental" in capture
        or (movement_scope and kind != HISTORY) or requires_base != ("base_currency" in capture)
        or "voucher_categories" in capture or "bill_count" in capture or data.get("sync_request_id")
        or not as_of or data["source_snapshot_at"] > timezone.now() or as_of > timezone.localdate(data["source_snapshot_at"])
        or (kind == HISTORY and (not start or not end or not start <= end <= as_of
            or ledger_batches or ledger_count or not voucher_batches or not 0 < voucher_count <= 100000))
        or (kind != HISTORY and (voucher_batches or voucher_count or not ledger_batches or not 0 < ledger_count <= 100000))
        or (kind == OUTSTANDING and (start or end))
        or (kind == LEDGER_BALANCE and (not start or end != as_of or start > as_of))
        or len(approval["batch_sha256"]) != (voucher_batches or ledger_batches)):
        raise ValidationError("The approved actual financial capture requires exact full component scope.")
    manifest = _json({"capture": capture, "sync_id": data.get("sync_id"), "source_snapshot_at": data["source_snapshot_at"],
                      "ledger_batches": ledger_batches,
                      "ledger_count": ledger_count, "voucher_batches": voucher_batches, "voucher_count": voucher_count})
    if not data.get("sync_id") or approval.get("manifest") != manifest:
        raise PermissionDenied("Use the approved financial capture manifest and run identity.")
    return {**_json(capture), "source_epoch": epoch, "approval_sha256": _digest(approval),
            "reference_sha256": approval["reference_sha256"], "batch_sha256": approval["batch_sha256"]}


def check_approval(run, actor, capture):
    epoch, approved = _approved(run.connection, actor, capture.get("voucher_scope") or capture["capture_type"])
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


def stage(run, actor, data, kind):
    from .financial_capture import check_capture_scope
    from .services import SyncConflict
    from .voucher_history import _stage

    with commercial_operation(run.company_id, lane="accounting"):
        run = TallySyncRun.objects.select_for_update().get(pk=run.pk)
        snapshot = TallyOutstandingSnapshot.objects.select_for_update().get(sync_run=run)
        capture = check_capture_scope(run, snapshot, actor)
        if capture["protocol"] != PROTOCOL or capture["capture_type"] != kind:
            raise PermissionDenied("This run has a different financial scope.")
        payload = voucher_batch(data) if kind == HISTORY else ledger_batch(data)
        _verify_batch(capture, payload)
        index = payload["batch_index"]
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
        return _stage_ledgers(run, snapshot, capture, payload)


def _voucher_versions(run, capture, rows):
    from .financial_capture import _verified_customer

    identities = {post["ledger_guid"] for row in rows for post in row["postings"]}
    identities.update(row["party_ledger_guid"] for row in rows if row["party_ledger_guid"])
    ledgers = _ledgers(run, identities, capture["company_guid"])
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
        customer = _verified_customer(run, party) if party and party.is_customer else None
        versions.append(TallyVoucherVersion(run=run, external_id=row["voucher_guid"], party_ledger=party,
            customer=customer, disposition="STAGED",
            evidence={**row, "company_guid": capture["company_guid"], "source_epoch": capture["source_epoch"],
                      "line_identity": "VERSION_LOCAL_POSITION", **({"base_currency": base_currency} if base_currency else {})}))
    return versions


def _posting_currency_verified(postings, base_currency):
    currencies = {post["currency"] for post in postings}
    if base_currency:
        return currencies <= {None, base_currency}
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
    customers = verified_capture_customers(run, [ledger for ledger in ledgers.values() if ledger.is_customer or not balance_only])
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
            key = _digest([str(run.sync_id), row["ledger_guid"], side, bill["bill_reference"], bill_date])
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
        if (totals["RECEIVABLE"], totals["CREDIT"]) != (receivable, credit):
            raise ValidationError("The approved balance and itemized official bills do not agree.")
        balances.append(TallyCustomerOutstanding(company_id=run.company_id, snapshot=snapshot, ledger=ledger,
            customer=customer, currency=row["currency"], signed_balance=receivable-credit,
            receivable_amount=receivable, credit_amount=credit, last_synced_at=now,
            source_evidence={"ledger_guid": row["ledger_guid"], "currency": row["currency"]}))
    TallyCustomerOutstanding.objects.bulk_create(balances)
    TallyBillOutstanding.objects.bulk_create(bills)
    TallySyncBatch.objects.create(run=run, batch_index=payload["batch_index"], record_count=len(rows),
                                 payload_hash=_digest(payload))
    run.received_batches = run.batches.count()
    run.received_ledger_count = snapshot.customer_outstandings.count()
    run.save(update_fields=["received_batches", "received_ledger_count", "updated_at"])
    return {"duplicate": False, "batch_index": payload["batch_index"]}


def verify_receipts(run, capture):
    from .services import SyncConflict

    receipts = run.voucher_batches if capture["capture_type"] == HISTORY else run.batches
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


def publish_vouchers(run, capture):
    from .financial_capture import _verified_customer
    from .ledger_voucher_sync import BROWSING_SOURCE
    from .services import SyncConflict
    from .voucher_history import VERIFIED_SOURCE, _find_vouchers, _projection, _protected_references, _staged

    rows = _staged(run)
    previous = {
        row.external_id: row for row in TallyVoucherVersion.objects.filter(
            run__connection=run.connection, run__workspace_revision=run.workspace_revision,
            run__status__in=("COMPLETED", "SUPERSEDED"), run__snapshot__reconciliation__financial_capture__protocol=PROTOCOL,
            disposition__in=("VERIFIED", "HELD"),
        ).order_by("external_id", "-run__source_snapshot_at", "-pk").distinct("external_id")
    }
    if previous.keys() - {row.external_id for row in rows} or len({row.evidence["master_id"] for row in rows}) != len(rows):
        raise SyncConflict("The full voucher census omitted an existing identity or duplicated a MasterID.")
    cp = TallyFinancialCheckpoint.objects.select_for_update().filter(
        connection=run.connection, workspace_revision=run.workspace_revision).first()
    source = {"version": PROTOCOL, "epoch": capture["source_epoch"], "company_guid": capture["company_guid"],
              "period_start": capture["period_start"], "period_end": capture["period_end"]}
    movement_currency = capture.get("base_currency")
    if movement_currency:
        source["movement_currency"] = movement_currency
    previous_currency = cp.source.get("movement_currency") if cp else None
    enriching = bool(previous_currency and not movement_currency)
    previous_scope = {**source, "movement_currency": previous_currency} if enriching else source
    if cp and cp.source != previous_scope:
        raise SyncConflict("A full financial publication cannot replace a different epoch, period or profile.")
    movements_verified = bool(movement_currency or enriching or (cp and cp.publication.snapshot.reconciliation.get("movements_verified")))
    targets = _find_vouchers(run, [row.external_id for row in rows])
    keys = {post["ledger_guid"] for row in rows for post in row.evidence["postings"]}
    keys.update(row.evidence["party_ledger_guid"] for row in rows if row.evidence["party_ledger_guid"])
    ledgers = _ledgers(run, keys, capture["company_guid"])
    protected = list(_protected_references(run).values_list("external_id", "reference_number"))
    identifiers = {key.lower() for key, _ in protected}
    identifiers.update(key.lower() for key in TallyInvoiceSyncJob.objects.filter(company_id=run.company_id).exclude(
        tally_voucher_identifier__isnull=True).values_list("tally_voucher_identifier", flat=True))
    references = {ref for _, ref in protected if ref}
    seen = {v.evidence["master_id"]: v.external_id for v in previous.values()}
    held = sum(row.evidence["accounting_effect"] == "UNKNOWN" for row in rows)
    outcomes = Counter()
    for row in rows:
        evidence = row.evidence
        old = previous.get(row.external_id)
        party = ledgers.get(evidence["party_ledger_guid"])
        if (row.party_ledger_id != (party.pk if party else None)
            or row.customer_id != (_verified_customer(run, party).pk if party and party.is_customer else None)):
            raise SyncConflict("Voucher party attribution changed after staging.")
        if seen.get(evidence["master_id"], row.external_id) != row.external_id or (old and (
            old.evidence["master_id"] != evidence["master_id"] or old.party_ledger_id != row.party_ledger_id
            or old.customer_id != row.customer_id or evidence["alter_id"] < old.evidence["alter_id"]
            or (evidence["alter_id"] == old.evidence["alter_id"] and evidence != old.evidence
                and not (enriching and _movement_evidence(evidence) == _movement_evidence(old.evidence))))):
            raise SyncConflict("A voucher identity or payload changed without a valid newer revision.")
        row.disposition = "HELD" if evidence["accounting_effect"] == "UNKNOWN" else "VERIFIED"
        target = targets.get(row.external_id)
        if (row.external_id in identifiers or evidence["reference_number"] in references
            or (target and target.source_transport != BROWSING_SOURCE and (not old or target.source_transport != VERIFIED_SOURCE))):
            if row.disposition != "HELD":
                raise SyncConflict("The approved voucher overlaps protected execution or reconciliation evidence.")
            target = None
        if old and evidence == old.evidence:
            row.disposition = "REPLAY"
            row.evidence = {"replays_version": old.pk}
        elif row.disposition == "VERIFIED":
            target = _projection(run, row, target, {
                **{key: evidence[key] for key in ("alter_id", "voucher_date", "voucher_number", "voucher_type", "reference_number")},
                "party_ledger_name": party.name if party else "", "is_cancelled": evidence["state"] == "CANCELLED",
                "is_optional": evidence["state"] == "OPTIONAL", "source_transport": VERIFIED_SOURCE,
            })
        row.voucher = target
        outcomes[row.disposition] += 1
    TallyVoucherVersion.objects.bulk_update(rows, ("voucher", "disposition", "evidence"), batch_size=100)
    TallyFinancialCheckpoint.objects.update_or_create(connection=run.connection, workspace_revision=run.workspace_revision,
        defaults={"baseline": cp.baseline if cp else run, "publication": run, "source": source, "cursor": 0,
                  "record_count": len(rows), "manifest_digest": capture["approval_sha256"]})
    return {"voucher_count": len(rows), "held_count": held, "replayed_count": outcomes["REPLAY"],
            "movements_verified": movements_verified, "allocation_evidence_held": bool(movement_currency)}
