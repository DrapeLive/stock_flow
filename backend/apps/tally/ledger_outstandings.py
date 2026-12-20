"""Ledger-wise evidence in the existing enrolled connector's financial window."""

from collections import defaultdict
from datetime import date, timedelta
from decimal import Decimal
from uuid import UUID, uuid4, uuid5

from django.core.cache import cache
from django.db.models import Exists, F, OuterRef, Q
from django.utils import timezone
from django.utils.dateparse import parse_datetime
from rest_framework import serializers
from rest_framework.exceptions import PermissionDenied, ValidationError

from . import actual_financial as finance
from .models import (TallyBillOutstanding, TallyCustomerOutstanding, TallyFinancialCheckpoint, TallyMasterCheckpoint,
                     TallySyncRequest, TallySyncRun, TallyVoucherVersion)
from .serializers import ExactFinancialAmount, OfficialOutstandingBatchInput, SyncStartSerializer
from .services import canonical_hash, finalize_sync, start_sync
from .voucher_history import _json


PLAN = "ledger_outstandings_plan"
SUBMIT = "ledger_outstandings_submit"
ATTEMPTS = "ledger_outstandings_attempts"
BULK = "ledger_outstandings_bulk"
INACTIVE = "ledger_inactivity"
PROGRESS = "ledger_outstandings_progress"
PAGE_SIZE = 12
GROUPED_WINDOW_SIZE = 50
GROUP_SIZE = 25
BACKLOG_SLOTS = 4
DIRECT_PROFILE = "ledger-outstandings-xml-v1"
DIRECT_OUTCOMES = ("OBSERVED", "UNSUPPORTED_FORMAT", "UNAVAILABLE", "SKIPPED")
RECONCILIATION_INTERVAL = timedelta(minutes=15)


class ReportRow(serializers.Serializer):
    reference = serializers.CharField(max_length=255)
    reportedBillDate = serializers.DateField(allow_null=True)
    pending = ExactFinancialAmount(max_digits=18, decimal_places=2)
    dueDate = serializers.DateField(allow_null=True)
    isAdvance = serializers.BooleanField(required=False, allow_null=True)
    nativeBillId = serializers.RegexField(r"\A[1-9][0-9]{0,18}\Z", required=False, allow_null=True)


class Report(serializers.Serializer):
    ledgerGuid = serializers.CharField(max_length=45)
    asOf = serializers.DateField()
    reportSha256 = serializers.RegexField(r"\A[0-9a-f]{64}\Z")
    namedBillsOnly = serializers.BooleanField(default=False)
    rows = ReportRow(many=True, min_length=1, max_length=1000)


def voucher_dependencies(before, after):
    def postings(voucher):
        by_ledger = defaultdict(list)
        if voucher.get("accounting_effect") == "POSTED" or (
                "accounting_effect" not in voucher and voucher.get("state") == "REGULAR"):
            for posting in voucher["postings"]:
                by_ledger[posting["ledger_guid"]].append(canonical_hash([
                    voucher["voucher_date"], posting["amount"], posting["currency"],
                    sorted(canonical_hash(allocation) for allocation in posting["allocations"]),
                ]))
        return {key: sorted(values) for key, values in by_ledger.items()}

    old, new = postings(before), postings(after)
    return {key for key in old.keys() | new.keys() if old.get(key) != new.get(key)}


def changed_party_ledgers(state, scope, checkpoint, since):
    publications = TallySyncRun.objects.filter(
        company_id=checkpoint.publication.company_id, connection_id=state.connection_id, workspace_revision=state.workspace_revision,
        status__in=("COMPLETED", "SUPERSEDED"), completed_at__gt=since, completed_at__lte=checkpoint.publication.completed_at,
        snapshot__reconciliation__financial_capture__source_epoch=scope["epoch"],
        snapshot__reconciliation__movements_verified=True,
    ).order_by("completed_at", "pk").values_list("completed_at", "snapshot__reconciliation__outstanding_affected")
    entries = list(publications)
    if all(keys is not None for _, keys in entries):
        return {key: finished for finished, keys in entries for key in keys}
    history = TallyVoucherVersion.objects.filter(
        run__company_id=checkpoint.publication.company_id, run__connection_id=state.connection_id,
        run__workspace_revision=state.workspace_revision,
        run__status__in=("COMPLETED", "SUPERSEDED"),
        run__snapshot__reconciliation__financial_capture__source_epoch=scope["epoch"],
        run__snapshot__reconciliation__movements_verified=True, disposition="VERIFIED",
    )
    changes = list(history.filter(run__completed_at__gt=since,
                                  run__completed_at__lte=checkpoint.publication.completed_at)
                   .order_by("run__completed_at", "pk").values_list("external_id", "evidence", "run__completed_at"))
    previous = dict(history.filter(run__completed_at__lte=since, external_id__in={key for key, _, _ in changes})
                    .order_by("external_id", "-run__completed_at", "-pk").distinct("external_id")
                    .values_list("external_id", "evidence"))
    affected = {}
    for key, current, completed in changes:
        old = previous.get(key, {})
        affected.update(dict.fromkeys(voucher_dependencies(old, current), completed))
        previous[key] = current
    return affected


def inactive_ledgers(versions, count, start, end, candidates, *, settled=None, currency=None, allow_opening_bills=False,
                     non_bill_movements=None, cleared_bill_candidates=None):
    """Classify only complete history. The caller still needs stored opening evidence."""
    inactive = set(candidates)
    books = defaultdict(lambda: defaultdict(list))
    unusable = set()
    movements = {}
    observed = 0
    for disposition, row in versions:
        observed += 1
        if (disposition != "VERIFIED" or not start <= row["voucher_date"] <= end
                or row.get("accounting_effect") not in ("POSTED", "NON_ACCOUNTING")):
            return set()
        if row["accounting_effect"] == "POSTED":
            inactive.difference_update(posting["ledger_guid"] for posting in row["postings"])
            if settled is not None:
                for posting in row["postings"]:
                    ledger = posting["ledger_guid"]
                    if ledger not in candidates:
                        continue
                    allocations = posting.get("allocations", [])
                    posted_currency = posting.get("currency") or row.get("base_currency") or currency
                    if non_bill_movements is not None:
                        prior = movements.get(ledger, (start, Decimal(0)))
                        movements[ledger] = (None if prior is None or posted_currency != currency or allocations
                                             else (max(prior[0], row["voucher_date"]), prior[1] - Decimal(posting["amount"])))
                    if ledger in unusable:
                        continue
                    if (posted_currency != currency or not allocations
                            or any(not entry.get("bill_id") or not entry.get("bill_date")
                                   or entry["bill_date"] > row["voucher_date"]
                                   or (entry["bill_date"] < start and (not allow_opening_bills or entry["bill_type"] != "Agst Ref"))
                                   or entry["bill_type"] not in ("New Ref", "Agst Ref", "Advance")
                                   or (entry.get("currency") or posted_currency) != currency for entry in allocations)
                            or sum(Decimal(entry["amount"]) for entry in allocations) != Decimal(posting["amount"])):
                        unusable.add(ledger)
                        books.pop(ledger, None)
                        continue
                    for entry in allocations:
                        books[ledger][entry["bill_id"]].append((entry, row["voucher_date"], Decimal(entry["amount"])))
    if observed != count:
        return set()
    if settled is not None:
        for key, bills in books.items():
            opening_bills = settlement_openings(bills, start)
            if opening_bills is not None:
                settled[key] = (max(day for rows in bills.values() for _, day, _ in rows), opening_bills)
            elif cleared_bill_candidates is not None and len(bills) <= 1000 and all(
                    rows[0][0]["bill_date"] >= start and fully_settled(rows, allow_reversals=True)
                    for rows in bills.values()):
                # An adjustment can reverse a previous settlement. Require Tally to
                # confirm the final status of every native reference in that ledger.
                cleared_bill_candidates[key] = sorted(bills)
                settled[key] = (max(day for rows in bills.values() for _, day, _ in rows), [])
    if non_bill_movements is not None:
        non_bill_movements.update({key: movement for key, movement in movements.items() if movement is not None})
    return inactive


def settlement_openings(bills, start):
    openings = {}
    for rows in bills.values():
        if fully_settled(rows):
            continue
        first, _, first_amount = rows[0]
        day = first["bill_date"]
        reference = (first.get("bill_reference") or "").strip()
        identity = (reference, day)
        if (day >= start or not reference or len(reference) > 255 or reference.casefold() == "on account"
                or identity in openings or not first_amount or any(
                    item["bill_type"] != "Agst Ref" or item["bill_date"] != day
                    or (item.get("bill_reference") or "").strip() != reference or amount * first_amount <= 0
                    for item, _, amount in rows)):
            return None
        openings[identity] = -sum(amount for _, _, amount in rows)
    return [{"reference": reference, "date": day, "amount": format(amount, ".2f")}
            for (reference, day), amount in sorted(openings.items())] if len(openings) <= 1000 else None


def fully_settled(rows, *, allow_reversals=False):
    originations = [(item, day, amount) for item, day, amount in rows if item["bill_type"] in ("New Ref", "Advance")]
    if len(originations) != 1:
        return False
    origin, opened, principal = originations[0]
    return (bool(principal) and origin["bill_date"] == opened and sum(amount for _, _, amount in rows) == 0
            and all(item["bill_date"] == origin["bill_date"] and day >= opened
                    and (item["bill_type"] != "Agst Ref" or (amount != 0 if allow_reversals else amount * principal < 0))
                    for item, day, amount in rows))


def settled_zero_balances(state, scope, checkpoint, settled, revisions, *, non_bill=None, cleared=None):
    start, end = (checkpoint.source[key] for key in ("period_start", "period_end"))
    capture = "snapshot__reconciliation__financial_capture__"
    balances = TallyCustomerOutstanding.objects.filter(company_id=state.connection.company_id,
        ledger__external_id__in=settled.keys() | (non_bill or {}).keys(), snapshot__connection_id=state.connection_id,
        snapshot__sync_run__workspace_revision=state.workspace_revision,
        snapshot__sync_run__status__in=("COMPLETED", "SUPERSEDED"), currency=checkpoint.source["movement_currency"],
        snapshot__status__in=("COMPLETE", "SUPERSEDED"), snapshot__reconciliation__verified=True, **{
            f"{capture}source_epoch": scope["epoch"],
            f"{capture}capture_type__in": (finance.LEDGER_BALANCE, finance.HISTORY),
            f"{capture}accounting_date__range": (start, end),
        }).order_by("ledger__external_id", f"-{capture}accounting_date", "-snapshot__sync_run__completed_at", "-pk").distinct(
            "ledger__external_id",
        ).values_list("ledger__external_id", "source_evidence__opening_balance", "signed_balance",
                      f"{capture}period_start", f"{capture}accounting_date", "snapshot__sync_run__completed_at")
    verified = set()
    older = {}
    for key, opening, closing, books_from, day, completed in balances:
        if key in settled:
            last_posting, opening_bills = settled[key]
            expected_opening = sum((Decimal(bill["amount"]) for bill in opening_bills), Decimal(0))
        else:
            last_posting, expected_opening = non_bill[key]
            opening_bills = []
        if opening != format(expected_opening, ".2f") or closing != 0:
            continue
        if (opening_bills or key not in settled or key in (cleared or {})) and (key not in revisions or books_from != start):
            continue
        if day == end:
            verified.add(key)
        elif (key in revisions and books_from == start and last_posting <= day
              and completed is not None and completed <= checkpoint.publication.completed_at):
            older[key] = completed
    if older:
        # An unchanged zero balance can cross a reporting date. The current
        # voucher census must still prove every allocation was settled by that date.
        changes = changed_party_ledgers(state, scope, checkpoint, min(older.values()))
        verified.update(key for key, completed in older.items()
                        if key not in changes or changes[key] <= completed)
    return verified


def eligible_carry_in_zeros(connection, identities):
    """A split's empty opening allocations alone cannot prove gross carry-in was zero."""
    identities = set(identities)
    if not identities or not connection.successor_review_id:
        return identities

    from .source_reviews import qualified_successor

    review = connection.successor_review
    split = qualified_successor(review)
    if not split:
        return set()
    cutoff = (date.fromisoformat(split["books_from"]) - timedelta(days=1)).isoformat()
    closed = TallyCustomerOutstanding.objects.filter(
        company_id=connection.company_id, ledger__connection_id=review.connection_id,
        ledger__external_id__in=identities, snapshot__connection_id=review.connection_id,
        snapshot__sync_run__workspace_revision=review.details["source_revision"],
        snapshot__sync_run__status__in=("COMPLETED", "SUPERSEDED"),
        snapshot__status__in=("COMPLETE", "SUPERSEDED"), snapshot__reconciliation__verified=True,
        snapshot__reconciliation__financial_capture__protocol=finance.PROTOCOL,
        snapshot__reconciliation__financial_capture__source_epoch=split["predecessor_epoch"],
        snapshot__reconciliation__financial_capture__capture_type=finance.OUTSTANDING,
        snapshot__reconciliation__financial_capture__accounting_date=cutoff,
        snapshot__reconciliation__financial_capture__completeness="COMPLETE",
    ).exclude(source_evidence__has_key="report_scope")
    # Inspect the latest complete evidence per currency before testing its amounts.
    rows = closed.order_by("ledger__external_id", "currency", "-snapshot__snapshot_at", "-pk").distinct(
        "ledger__external_id", "currency",
    ).values_list("ledger__external_id", "receivable_amount", "credit_amount", "signed_balance", "source_evidence")
    zero, unresolved = set(), set()
    for key, receivable, credit, net, evidence in rows:
        explicit = evidence.get("on_account_receivable") == evidence.get("on_account_credit") == "0.00"
        (zero if explicit and receivable == credit == net == 0 else unresolved).add(key)
    return zero - unresolved


def latest_inactivity(requests):
    request_id, evidence = requests.filter(scheduling__has_key=INACTIVE).order_by("-pk").values_list(
        "pk", f"scheduling__{INACTIVE}").first() or (None, {})
    if "reuses" in evidence:
        previous = requests.filter(pk=evidence["reuses"]).values_list(f"scheduling__{INACTIVE}", flat=True).first()
        if not previous or "verified" not in previous:
            return None, {}
        return evidence["reuses"], {**evidence, "verified": previous["verified"]}
    return request_id, evidence


def basis(state, scope, checkpoint, window, *, supports_bulk=False, supports_tracking=False, supports_inactive=False,
          supports_non_bill_openings=False, supports_settled_opening_bills=False, supports_non_bill_settlements=False,
          supports_cleared_bills=False, revisions=None, change_driven=False):
    from .financial_capture import financial_ledger_authority

    master = TallyMasterCheckpoint.objects.filter(connection_id=state.connection_id, workspace_revision=state.workspace_revision,
        component="ledgers", source__epoch=scope["epoch"], recovery_reason="").only("digest").first()
    if not master:
        raise PermissionDenied("Ledger Outstandings requires the current verified ledger catalog.")
    latest = checkpoint.publication
    baseline_at = checkpoint.baseline.completed_at
    now = timezone.now()
    as_of = max(checkpoint.source["period_end"], window.get("verified_financial_through", ""))
    provider = scope.get("manual_customer_refresh", {}).get("provider_version", "")
    requests = TallySyncRequest.objects.filter(connection_id=state.connection_id, workspace_revision=state.workspace_revision)
    progress = {}
    affected = {}
    reconcile = True
    if change_driven and revisions is not None:
        binding = canonical_hash([2, scope["epoch"], checkpoint.baseline_id, checkpoint.source["period_start"],
                                  checkpoint.source["movement_currency"], provider])
        marks = canonical_hash(revisions)
        previous = requests.filter(scheduling__ledger_outstandings_progress__binding=binding).order_by(
            "-scheduling__ledger_outstandings_progress__at", "-pk").values_list(f"scheduling__{PROGRESS}", flat=True).first() or {}
        since = parse_datetime(previous["through"]) if previous else baseline_at
        affected = {key: parse_datetime(stamp) for key, stamp in previous.get("pending", {}).items()}
        if since < latest.completed_at:
            affected.update(changed_party_ledgers(state, scope, checkpoint, since))
        reconciliation_due = (not previous or previous["master"] != master.digest or previous["marks"] != marks
                              or parse_datetime(previous["reconcile_after"]) <= now)
        # Older receipts did not record whether the previous scan exhausted its backlog.
        reconcile = reconciliation_due or previous.get("scan_pending", True)
        progress = {"binding": binding, "at": now.isoformat(), "master": master.digest, "marks": marks,
                    "epoch": scope["epoch"], "through": latest.completed_at.isoformat(), "as_of": as_of,
                    "eligible": previous.get("eligible", 0),
                    "reconcile_after": ((now + RECONCILIATION_INTERVAL).isoformat() if reconciliation_due
                                        else previous["reconcile_after"]), "pending": {}, "scan_pending": False}
    plan = {"sync_id": str(uuid4()), "created_at": now.isoformat(), "publication": latest.pk,
            "master": master.digest, "company_guid": scope["company_guid"], "epoch": scope["epoch"],
            "from": checkpoint.source["period_start"], "as_of": as_of,
            "currency": checkpoint.source["movement_currency"], "bulk": {}, "inactive": {}, "ledgers": {},
            **({"batch_size": GROUP_SIZE, "provider": provider} if revisions is not None else {})}
    if progress and not reconcile and not affected:
        return {**plan, "eligible": progress["eligible"], PROGRESS: progress}

    ledgers = state.connection.ledgers.filter(company_id=state.connection.company_id).filter(
        Q(is_customer=True, party_type="CUSTOMER", customer__tally_ledger_id=F("pk"), customer__is_active=True,
          customer__import_status="ACTIVE", customer__dataset_id=state.connection.dataset_id,
          customer__company_id=state.connection.company_id, customer__tally_synced_at__isnull=False)
        & financial_ledger_authority(state.connection.company, "pk", "connection_id", "external_id")
        | Q(is_customer=False, party_type="SUPPLIER", customer__isnull=True,
            parent_group__company_id=state.connection.company_id, parent_group__connection_id=state.connection_id)
    )
    if not reconcile:
        ledgers = ledgers.filter(external_id__in=affected)
    records = master.evidence["records"]
    candidates = {key.lower(): {"name": name, "digest": canonical_hash(records[key.lower()]),
                                "party": [party, customer]}
                  for key, name, customer, party in ledgers.values_list("external_id", "name", "customer_id", "party_type")
                  if key.lower() in records}
    if reconcile and progress:
        progress["eligible"] = len(candidates)
    bulk_history = requests.filter(
        scheduling__ledger_outstandings_bulk__epoch=scope["epoch"]).order_by("-pk")
    last_bulk = bulk_history.values_list("scheduling__" + BULK, flat=True).first() or {}
    tracked = bulk_history.filter(scheduling__ledger_outstandings_bulk__master=master.digest,
        scheduling__ledger_outstandings_bulk__has_key="tracking").exclude(scheduling__ledger_outstandings_bulk__tracking={}
        ).values_list(f"scheduling__{BULK}__tracking", flat=True).first() or {}
    tracking = {key: records[key].get("bill_wise") if type(records[key].get("bill_wise")) is bool else tracked.get(key)
                for key in candidates}
    # An open-item report can contain on-account balances even for a party
    # without named bill tracking. Only target these with a proven revision.
    non_bill_parties = {key for key in candidates if tracking[key] is False and key in (revisions or {})}
    bill_candidates = {key for key in candidates if tracking[key] is not False} | non_bill_parties
    inactive = set()
    settled = set()
    settled_openings = {}
    non_bill_settlements = {}
    cleared_bills = {}
    if supports_inactive:
        allow_opening_bills = supports_settled_opening_bills and not state.connection.successor_review_id
        allow_cleared_bills = supports_cleared_bills and not state.connection.successor_review_id
        # Cached membership is only an acceleration of an immutable verified history and catalog.
        cache_key = "tally:zero-proofs:" + canonical_hash([
            5, bool(progress), allow_opening_bills, allow_cleared_bills, state.connection_id, state.workspace_revision, scope["epoch"],
            checkpoint.publication_id, checkpoint.record_count, master.digest, checkpoint.source["period_start"], checkpoint.source["period_end"],
        ])
        zero_history = cache.get(cache_key)
        if zero_history is None:
            versions = finance.retained_financial_versions(state.connection_id, state.workspace_revision, scope["epoch"])
            settled_history = {}
            movements = {}
            cleared = {}
            inactive_history = inactive_ledgers(versions.filter(run__company_id=state.connection.company_id)
                .values_list("disposition", "evidence").iterator(chunk_size=500), checkpoint.record_count,
                checkpoint.source["period_start"], checkpoint.source["period_end"], records,
                settled=settled_history if progress else None, currency=plan["currency"], allow_opening_bills=allow_opening_bills,
                non_bill_movements=movements if progress else None,
                cleared_bill_candidates=cleared if progress and allow_cleared_bills else None)
            zero_history = inactive_history, settled_history, movements, cleared
            cache.set(cache_key, zero_history, timeout=900)
        inactive_history, settled_history, movements, cleared = zero_history
        inactive = {key for key in bill_candidates if key in inactive_history
                    and (tracking[key] is True or (supports_non_bill_openings and key in non_bill_parties))}
        settlements = {key: settled_history[key] for key in bill_candidates
                       if tracking[key] is True and key in settled_history and (key not in cleared or key in revisions)}
        if supports_non_bill_openings and not state.connection.successor_review_id:
            non_bill_settlements = {key: movement for key, movement in movements.items() if key in non_bill_parties
                                    and (movement[1] == 0 or supports_non_bill_settlements)}
        if settlements or non_bill_settlements:
            settled = settled_zero_balances(state, scope, checkpoint, settlements, revisions or {},
                                            non_bill=non_bill_settlements, cleared=cleared)
            cleared_bills = {key: cleared[key] for key in settled & cleared.keys()}
            for key in settled & settlements.keys():
                bills = settlements[key][1]
                if bills:
                    amount = sum(Decimal(bill["amount"]) for bill in bills)
                    settled_openings[key] = {"opening_bills": bills, "opening_balance": format(amount, ".2f")}
            for key in settled & non_bill_settlements.keys():
                if opening := non_bill_settlements[key][1]:
                    settled_openings[key] = {"opening_balance": format(opening, ".2f")}
        inactive.update(settled)
    inactivity = requests.filter(scheduling__ledger_inactivity__epoch=scope["epoch"],
                                 scheduling__ledger_inactivity__from=checkpoint.source["period_start"])
    _, prior = latest_inactivity(inactivity) if inactive or progress else (None, {})
    recovered = False
    if progress and inactive and not prior.get("verified"):
        # Recover proofs masked by an empty tracking receipt only at the same immutable checkpoint and catalog.
        _, previous_proofs = latest_inactivity(inactivity.filter(scheduling__ledger_inactivity__publication=latest.pk,
            scheduling__ledger_inactivity__master=master.digest, scheduling__ledger_inactivity__has_key="verified"
        ).exclude(scheduling__ledger_inactivity__verified={}))
        if previous_proofs.get("verified"):
            prior, recovered = previous_proofs, True
    prior_inactive = prior.get("verified", {})
    if state.connection.successor_review_id:
        eligible = eligible_carry_in_zeros(state.connection, inactive | prior_inactive.keys())
        inactive.intersection_update(eligible)
        prior_inactive = {key: record for key, record in prior_inactive.items() if key in eligible}
    if progress:
        same_evidence = (prior.get("publication") == latest.pk and prior.get("master") == master.digest
                         and prior.get("as_of") == as_of)
        carried = {key: record for key, record in prior_inactive.items()
                   if (key not in affected or prior.get("publication") == latest.pk)
                   and (revisions[key] == record["revision"] if key in revisions else same_evidence)
                   and prior.get("currency") == plan["currency"] and (key in inactive or not reconcile)}
        if recovered:
            for key in conflicting_outstanding(state.connection.company_id, state.connection_id, state.workspace_revision,
                                               scope["epoch"], as_of, carried):
                carried.pop(key)
        inactive.difference_update(carried)
        bill_candidates.difference_update(carried)
        prior_inactive = {key: record for key, record in prior_inactive.items() if key not in affected}
        if carried or prior_inactive:
            plan["carry_inactive"] = carried
            plan["carry_changed"] = (recovered or prior.get("publication") != latest.pk or prior.get("master") != master.digest
                                     or prior.get("verified") != carried)
    else:
        bill_candidates.difference_update(inactive & prior_inactive.keys())
    last_attempt = {}
    cutoff = now - timedelta(days=7)
    receipts = requests.filter(completed_at__gte=baseline_at, scheduling__has_key=ATTEMPTS)
    if not reconcile:
        receipts = receipts.filter(scheduling__ledger_outstandings_attempts__has_any_keys=list(candidates))
    for finished, attempts in receipts.order_by("completed_at", "pk").values_list("completed_at", f"scheduling__{ATTEMPTS}"):
        for key, attempt in attempts.items():
            if key not in candidates or finished is None:
                continue
            if isinstance(attempt, str):
                last_attempt[key] = {"through": finished, "digest": attempt, "at": finished}
            elif attempt.get("epoch") == scope["epoch"]:
                last_attempt[key] = {**attempt, "through": parse_datetime(attempt["through"]), "at": parse_datetime(attempt["at"])}

    # Named bills alone do not establish gross coverage for any unverified party.
    oldest = max(baseline_at, min((last_attempt.get(key, {}).get("through", baseline_at)
                                  for key in bill_candidates), default=latest.completed_at))
    if not progress and oldest < latest.completed_at:
        affected = changed_party_ledgers(state, scope, checkpoint, oldest)
    discrepancies = set(last_bulk.get("discrepancies", []))
    bulk_at = parse_datetime(last_bulk["at"]) if last_bulk else None
    missing_tracking = {key: value["name"] for key, value in candidates.items() if type(tracking[key]) is not bool}

    def priority(key):
        prior = last_attempt.get(key, {})
        if key in affected and prior.get("through", baseline_at) < affected[key]:
            return 0
        if (prior and prior["digest"] != candidates[key]["digest"]) or (
                "party" in prior and prior["party"] != candidates[key]["party"]) or (
                revisions is not None and prior.get("revision") is not None and key in revisions
                and prior["revision"] != revisions[key]) or (
                key in discrepancies and (not prior or prior["at"] < bulk_at)):
            return 1
        return 2

    pending = {key: priority(key) for key in bill_candidates}
    urgent = sorted((key for key, rank in pending.items() if rank < 2), key=lambda key: (pending[key], key))
    def unavailable_format(prior):
        return (prior.get("direct") == "UNSUPPORTED_FORMAT" and prior.get("profile") == DIRECT_PROFILE
                and bool(provider) and prior.get("provider") == provider)

    def retry_due(prior):
        if revisions is None:
            return prior.get("published") is False and prior["at"] < cutoff
        if prior.get("direct") == "UNSUPPORTED_FORMAT":
            return not unavailable_format(prior) or prior["at"] < cutoff
        if prior.get("published") and prior.get("direct") != "UNAVAILABLE":
            return prior["at"] < cutoff
        return prior["at"] < now - timedelta(minutes=20)

    # A grouped named-bill publication can succeed without attempting a gross report.
    named_only = {key for key, prior in last_attempt.items()
                  if revisions is not None and prior.get("published") and prior.get("direct") == "SKIPPED"}
    gross_budget = previous.get("gross_capacity", PAGE_SIZE) if progress else PAGE_SIZE
    first_gross = sorted((key for key in named_only if pending.get(key) == 2),
                         key=lambda key: (last_attempt[key]["at"], key))[:gross_budget]
    # Backlog attempts survive closed or interrupted provider windows.
    untried = sorted(key for key, rank in pending.items() if rank == 2 and key not in last_attempt)
    retry = sorted(
        (key for key, rank in pending.items() if rank == 2 and key in last_attempt
         and key not in first_gross and retry_due(last_attempt[key])), key=lambda key: (last_attempt[key]["at"], key),
    )
    backlog = first_gross + untried + retry if reconcile else []
    window_size = GROUPED_WINDOW_SIZE if revisions is not None else PAGE_SIZE
    reconciliation_waiting = bool(progress and previous and reconcile)
    reserved = min(BACKLOG_SLOTS, len(backlog)) if len(urgent) >= window_size or urgent and reconciliation_waiting else 0
    selected = urgent[:window_size - reserved]
    if progress and urgent:
        selected += backlog[:reserved]
    else:
        selected += backlog[:window_size - len(selected)]
    first_gross_reads = set((
        [key for key in selected if key in named_only]
        + [key for key in selected if revisions is not None and key not in last_attempt]
    )[:gross_budget])
    observed = TallyCustomerOutstanding.objects.filter(
        company_id=state.connection.company_id,
        snapshot__connection_id=state.connection_id, snapshot__sync_run__workspace_revision=state.workspace_revision,
        snapshot__status__in=("COMPLETE", "SUPERSEDED"), snapshot__reconciliation__verified=True,
        snapshot__reconciliation__financial_capture__ledger_report=True,
        snapshot__reconciliation__financial_capture__source_epoch=scope["epoch"],
    )
    directly_observed = observed.filter(source_evidence__report_scope__isnull=True)
    if not progress:
        directly_observed = directly_observed.filter(snapshot__reconciliation__financial_capture__accounting_date=as_of)
    direct = set(directly_observed.filter(ledger__external_id__in=selected).values_list("ledger__external_id", flat=True))
    bulk = {}
    last_bulk_attempt = parse_datetime(through) if (through := last_bulk.get("through")) else None
    refresh_changed = sum(
        rank == 0 and (last_bulk_attempt is None or affected[key] > last_bulk_attempt)
        for key, rank in pending.items()
    ) > window_size
    periodic_bulk = reconcile and not urgent and (bulk_at is None or bulk_at < cutoff)
    if supports_bulk and ((periodic_bulk if progress else bulk_at is None or bulk_at < cutoff
                          or last_bulk.get("as_of") != as_of or refresh_changed)
                          or ((not progress or not urgent) and supports_tracking and missing_tracking and (
                              last_bulk.get("master") != master.digest or "tracking" not in last_bulk))):
        native_bills = TallyBillOutstanding.objects.filter(snapshot_id=OuterRef("snapshot_id"),
            ledger_id=OuterRef("ledger_id"), source_evidence__has_key="native_bill_id")
        richer = set(directly_observed.filter(ledger__external_id__in=pending).values_list("ledger__external_id", flat=True))
        richer.update(observed.filter(ledger__external_id__in=pending,
            snapshot__reconciliation__financial_capture__accounting_date__gte=as_of).filter(Exists(native_bills))
          .values_list("ledger__external_id", flat=True))
        richer.difference_update(urgent)
        # A failed targeted read must still retain any independently reported named bills.
        bulk = {key: candidates[key]["name"] for key in pending if key not in richer and key not in non_bill_parties}

    def assignment(key):
        retry_gross = key in last_attempt and last_attempt[key].get("direct") in ("UNAVAILABLE", "UNSUPPORTED_FORMAT")
        ledger = {**candidates[key], "prefer_ledger_report": (
                      key in direct or key in discrepancies or key in first_gross_reads or key in non_bill_parties or retry_gross),
                  "probe_missing": revisions is not None or pending[key] < 2 or key not in last_attempt,
                  "retain_scoped": key in direct and pending[key] == 2}
        if revisions is not None:
            ledger["revision"] = revisions.get(key)
            prior = last_attempt.get(key, {})
            if ((not progress or pending[key] == 2) and prior.get("as_of") == as_of and prior["digest"] == candidates[key]["digest"]
                    and prior.get("party") == candidates[key]["party"]
                    and prior.get("currency") == checkpoint.source["movement_currency"] and key not in bulk
                    and (bulk_at is None or prior["at"] >= bulk_at)):
                ledger["prior_amounts"] = prior.get("amounts")
        return ledger

    if progress:
        progress["pending"] = {key: affected.get(key, latest.completed_at).isoformat() for key in urgent}
        # Plan creation precedes the provider reads. Confirm exhaustion on the next plan using committed receipts.
        progress["scan_pending"] = bool(backlog)
        progress["gross_capacity"] = gross_budget
        if urgent:
            inactive.intersection_update(affected.keys() | set(urgent))
        # A later page in the same window gains no evidence from repeating an
        # opening read at the same publication, date and native revisions.
        previous_page = window.get(PLAN, {})
        if (all(previous_page.get(key) == plan[key] for key in ("publication", "master", "as_of"))
                and previous_page.get(PROGRESS, {}).get("marks") == progress["marks"]):
            checked_openings = set(previous_page.get("checked_openings", ()))
            if "inactive" in previous_page.get("results", {}):
                checked_openings.update(previous_page["inactive"])
            if checked_openings:
                inactive.difference_update(checked_openings)
                plan["checked_openings"] = sorted(checked_openings)
    return {**plan, "bulk": bulk, "ledger_digests": {key: candidates[key]["digest"] for key in bulk | dict.fromkeys(selected)},
            "inactive": {key: {"name": candidates[key]["name"], "prior": prior_inactive.get(key),
                               **({"revision": revisions[key]} if progress and key in revisions else {}),
                               **({"bill_wise": False} if key in non_bill_parties else {}),
                               **({"basis": "NON_BILL_SETTLED" if key in non_bill_settlements else "SETTLED"}
                                  if key in settled else {}), **settled_openings.get(key, {}),
                               **({"cleared_bill_ids": cleared_bills[key]} if key in cleared_bills else {})}
                         for key in sorted(inactive)},
            **({"bill_tracking": missing_tracking} if bulk and supports_tracking and missing_tracking else {}),
            "ledgers": {key: assignment(key) for key in selected},
            "eligible": progress["eligible"] if progress else len(candidates), **({PROGRESS: progress} if progress else {})}


def connector_action(state, scope, decision, terminal, window, request, checkpoint):
    if not checkpoint or not checkpoint.source.get("movement_currency"):
        raise PermissionDenied("Ledger Outstandings requires the verified financial period and currency.")
    plan = window.get(PLAN)
    if request.data["action"] == PLAN:
        previous_page = request.data.get("after_plan")
        if previous_page and plan and previous_page != plan.get("after_plan"):
            results = plan.get("results", {})
            finished = set(results.get("inactive", {}).get("verified", []))
            for result in results.values():
                finished.update(result.get("attempted", {}))
            if (previous_page != plan["sync_id"] or not plan.get(PROGRESS, {}).get("scan_pending")
                    or not plan["ledgers"] or not plan["ledgers"].keys() <= finished
                    or ("bulk" not in results and plan.get("bulk"))
                    or ("inactive" not in results and plan.get("inactive"))
                    or checkpoint.publication_id != plan["publication"]
                    or timezone.now() > parse_datetime(plan["created_at"]) + timedelta(minutes=15)):
                raise ValidationError("Continue only the fully acknowledged outstanding page at this checkpoint.")
            plan = None
        elif previous_page and not plan:
            raise ValidationError("The previous outstanding page is outside this provider window.")
        if plan is None:
            intent = window.get("verification_intent") or {}
            if not intent.get("finished"):
                raise PermissionDenied("Finish verifying the voucher period before reading Ledger Outstandings.")
            revisions = request.data.get("ledger_revisions")
            if revisions is not None and (not isinstance(revisions, dict) or len(revisions) > 20000
                    or any(len(key) > 45 or type(value) is not int or not 0 <= value < 2**63
                           for key, value in revisions.items())):
                raise ValidationError("Supply bounded native ledger revision evidence.")
            plan = basis(state, scope, checkpoint, window, supports_bulk=request.data.get("supports_bulk") is True,
                         supports_tracking=request.data.get("supports_bill_tracking") is True,
                         supports_inactive=request.data.get("supports_inactive") is True,
                         supports_non_bill_openings=request.data.get("supports_non_bill_openings") is True,
                         supports_settled_opening_bills=request.data.get("supports_settled_opening_bills") is True,
                         supports_non_bill_settlements=request.data.get("supports_non_bill_settlements") is True,
                         supports_cleared_bills=request.data.get("supports_cleared_bills") is True,
                         revisions=revisions,
                         change_driven=request.data.get("change_driven") is True)
            if PROGRESS in plan:
                terminal.scheduling = {**terminal.scheduling, PROGRESS: plan[PROGRESS]}
                terminal.save(update_fields=["scheduling"])
                if plan.get("carry_changed"):
                    save_inactive(state, terminal, checkpoint, scope["epoch"], plan, plan["carry_inactive"])
            window[PLAN] = plan
            if previous_page:
                plan["after_plan"] = previous_page
            state.save(update_fields=["installations"])
        return {key: plan[key] for key in ("sync_id", "from", "as_of", "company_guid", "epoch", "eligible",
                                         "bulk", "bill_tracking", "inactive", "currency", "batch_size") if key in plan} | {
            "more_outstanding": bool(plan["ledgers"] and plan.get(PROGRESS, {}).get("scan_pending")),
            "ledgers": {key: {field: value for field, value in ledger.items() if field not in ("prior_amounts", "party")}
                        for key, ledger in plan["ledgers"].items()}}
    if (not plan or request.data.get("sync_id") != plan["sync_id"] or checkpoint.publication_id != plan["publication"]
            or timezone.now() > parse_datetime(plan["created_at"]) + timedelta(minutes=15)
            or not TallyMasterCheckpoint.objects.filter(connection_id=state.connection_id,
                workspace_revision=state.workspace_revision, component="ledgers", digest=plan["master"],
                source__epoch=scope["epoch"], recovery_reason="").exists()):
        raise PermissionDenied("The ledger report plan no longer matches the current master and financial checkpoints.")
    key = request.data.get("ledger")
    raw = request.data.get("reports")
    if key == "inactive":
        return publish_inactive(state, scope, terminal, checkpoint, plan, raw)
    if key == "group":
        return publish_group(state, scope, decision, terminal, request.auth, checkpoint, plan,
                             raw, request.data.get("attempts"))
    tracking = request.data.get("bill_tracking")
    bulk = key == "bulk"
    limit = len(plan.get("bulk", {})) if bulk else 1
    if (not isinstance(key, str) or not limit or (not bulk and key not in plan["ledgers"])
            or not isinstance(raw, list) or len(raw) > limit):
        raise ValidationError("Supply the assigned ledger reports from the current plan.")
    if tracking is not None and (not bulk or not isinstance(tracking, dict)
            or any(key not in plan.get("bill_tracking", {}) or type(value) is not bool for key, value in tracking.items())):
        raise ValidationError("Bill tracking must match the verified ledger catalog.")
    digest = canonical_hash({"reports": raw, "tracking": tracking} if tracking is not None else raw)
    results = plan.setdefault("results", {})
    if key in results:
        if results[key]["digest"] != digest:
            raise ValidationError("The ledger report is already committed.")
        return results[key]
    serializer = Report(data=raw, many=True, max_length=limit)
    serializer.is_valid(raise_exception=True)
    observations = serializer.validated_data
    permitted = plan["bulk"] if bulk else (key,)
    if (len({row["ledgerGuid"] for row in observations}) != len(observations)
            or any(row["ledgerGuid"] not in permitted or row["asOf"].isoformat() != plan["as_of"]
                   or (bulk and not row["namedBillsOnly"]) for row in observations)
            or (bulk and len({row["reportSha256"] for row in observations}) > 1)):
        raise ValidationError("Ledger reports must match the assigned identities and accounting date.")
    rows = [row for report in serializer.validated_data if (row := report_amounts(report, plan["currency"])) is not None]
    capture = {**plan, "sync_id": str(uuid5(UUID(plan["sync_id"]), key)),
               "created_at": timezone.now().isoformat()}
    publication = publish(state, scope, decision, terminal, request.auth, capture, rows, digest) if rows else None
    if bulk:
        # A matched dated closing can reveal missing components. It cannot establish gross or zero coverage.
        signed_bills = {row["ledger_guid"]: row["credit"] - row["receivable"] for row in rows}
        discrepancies = []
        if rows:
            dated_closings = TallyCustomerOutstanding.objects.filter(company_id=state.connection.company_id,
                snapshot__connection_id=state.connection_id, snapshot__sync_run__workspace_revision=state.workspace_revision,
                snapshot__status__in=("COMPLETE", "SUPERSEDED"), snapshot__reconciliation__verified=True,
                snapshot__reconciliation__financial_capture__source_epoch=scope["epoch"],
                snapshot__reconciliation__financial_capture__capture_type__in=(finance.LEDGER_BALANCE, finance.HISTORY),
                snapshot__reconciliation__financial_capture__accounting_date=plan["as_of"],
                currency=plan["currency"], signed_balance__isnull=False,
                ledger__external_id__in=plan["bulk"],
            ).order_by("ledger__external_id", "-snapshot__snapshot_at", "-pk").distinct("ledger__external_id")
            discrepancies = [key for key, closing in dated_closings.values_list("ledger__external_id", "signed_balance")
                             if closing != signed_bills.get(key, Decimal(0))]
        terminal.scheduling = {**terminal.scheduling, BULK: {"at": timezone.now().isoformat(), "epoch": scope["epoch"],
                               "through": checkpoint.publication.completed_at.isoformat(),
                               "as_of": plan["as_of"], "assigned": len(plan["bulk"]),
                               "ledgers": len(rows), "bills": sum(len(row["bills"]) for row in rows),
                               "master": plan["master"], **({"tracking": tracking} if tracking else {}),
                               "discrepancies": discrepancies}}
    else:
        terminal.scheduling = {**terminal.scheduling, ATTEMPTS: {**terminal.scheduling.get(ATTEMPTS, {}), key: {
            "digest": plan["ledgers"][key]["digest"], "epoch": scope["epoch"],
            "through": checkpoint.publication.completed_at.isoformat(), "at": timezone.now().isoformat(),
            "published": bool(rows),
        }}}
    terminal.save(update_fields=["scheduling"])
    results[key] = {"digest": digest, "published": bool(rows), "publication": publication, "ledgers": len(rows)}
    state.save(update_fields=["installations"])
    return results[key]


def publish_group(state, scope, decision, terminal, actor, checkpoint, plan, raw, status):
    limit = plan.get("batch_size", 0)
    if (not isinstance(status, dict) or not 0 < len(status) <= limit or not status.keys() <= plan["ledgers"].keys()
            or not isinstance(raw, list) or len(raw) > len(status)):
        raise ValidationError("Supply a bounded group of assigned ledger reports.")
    statuses = serializers.DictField(child=serializers.ChoiceField(choices=DIRECT_OUTCOMES)).run_validation(status)
    key = "group:" + canonical_hash(sorted(statuses))
    digest = canonical_hash({"reports": raw, "attempts": statuses})
    results = plan.setdefault("results", {})
    if key in results:
        if results[key]["digest"] != digest:
            raise ValidationError("The ledger report group is already committed.")
        return results[key]
    if any(statuses.keys() & previous.get("attempted", {}).keys() for previous in results.values()):
        raise ValidationError("An assigned ledger was already reported in another group.")

    serializer = Report(data=raw, many=True, max_length=limit)
    serializer.is_valid(raise_exception=True)
    observations = serializer.validated_data
    identities = {report["ledgerGuid"] for report in observations}
    if (len(identities) != len(observations) or not identities <= statuses.keys()
            or any(report["asOf"].isoformat() != plan["as_of"] or (
                not report["namedBillsOnly"] and statuses[report["ledgerGuid"]] != "OBSERVED") for report in observations)):
        raise ValidationError("Ledger reports must match the assigned identities, report scope and accounting date.")

    amounts, rows = {}, []
    for report in observations:
        row = report_amounts(report, plan["currency"])
        if row is None:
            continue
        ledger = row["ledger_guid"]
        semantic = {**row, "bills": sorted((_json(bill) for bill in row["bills"]), key=canonical_hash)}
        del semantic["report_sha256"]
        amounts[ledger] = canonical_hash(_json(semantic))
        if amounts[ledger] != plan["ledgers"][ledger].get("prior_amounts"):
            rows.append(row)
    now = timezone.now().isoformat()
    capture = {**plan, "sync_id": str(uuid5(UUID(plan["sync_id"]), key)), "created_at": now}
    publication = publish(state, scope, decision, terminal, actor, capture, rows, digest) if rows else None
    attempts = {ledger: {"digest": plan["ledgers"][ledger]["digest"], "epoch": scope["epoch"],
        "through": checkpoint.publication.completed_at.isoformat(), "at": now, "as_of": plan["as_of"],
        "currency": plan["currency"], "revision": plan["ledgers"][ledger]["revision"], "provider": plan["provider"],
        "party": plan["ledgers"][ledger]["party"],
        "profile": DIRECT_PROFILE, "direct": outcome, "published": ledger in amounts,
        "amounts": amounts.get(ledger, plan["ledgers"][ledger].get("prior_amounts")),
    } for ledger, outcome in statuses.items()}
    terminal.scheduling = {**terminal.scheduling, ATTEMPTS: {**terminal.scheduling.get(ATTEMPTS, {}), **attempts}}
    if PROGRESS in terminal.scheduling:
        # Measure end-to-end group latency on the server, including provider
        # backpressure. Only durable group acknowledgements influence pacing.
        progress = terminal.scheduling[PROGRESS]
        direct_reads = sum(outcome != "SKIPPED" for outcome in statuses.values())
        started = parse_datetime(plan.get("last_group_at", plan["created_at"]))
        elapsed = (parse_datetime(now) - started).total_seconds()
        if elapsed > 0 and direct_reads:
            previous_capacity = progress.get("gross_capacity", PAGE_SIZE)
            # A completed unsupported export consumes time too. Evidence coverage
            # is independent of the provider throughput used to pace future reads.
            capacity = int(5 * direct_reads / elapsed)
            progress["gross_capacity"] = max(1, min(GROUPED_WINDOW_SIZE, previous_capacity * 2, capacity))
        plan["last_group_at"] = now
    acknowledge_progress(terminal, statuses)
    terminal.save(update_fields=["scheduling"])
    results[key] = {"digest": digest, "ledgers": len(amounts), "published": len(rows), "publication": publication,
                    "attempted": dict.fromkeys(statuses)}
    state.save(update_fields=["installations"])
    return results[key]


def acknowledge_progress(terminal, identities):
    if PROGRESS in terminal.scheduling:
        pending = terminal.scheduling[PROGRESS]["pending"]
        for key in identities:
            pending.pop(key, None)


class InactiveOpening(serializers.Serializer):
    revision = serializers.IntegerField(min_value=0, max_value=9223372036854775807)
    sha256 = serializers.RegexField(r"\A[0-9a-f]{64}\Z")
    opening_balance = serializers.RegexField(r"\A-?\d{1,18}\.\d{2}\Z", required=False)
    cleared_bills_sha256 = serializers.RegexField(r"\A[0-9a-f]{64}\Z", required=False)


def publish_inactive(state, scope, terminal, checkpoint, plan, raw):
    assigned = plan.get("inactive", {})
    if not assigned or not isinstance(raw, dict) or not raw.keys() <= assigned.keys():
        raise ValidationError("Supply the stored-opening observations for the assigned ledgers.")
    observations = serializers.DictField(child=InactiveOpening()).run_validation(raw)
    if any("revision" in assigned[key] and assigned[key]["revision"] != row["revision"]
           for key, row in observations.items()):
        raise ValidationError("An inactive opening must match the observed ledger revision.")
    if any(assigned[key].get("opening_balance") != row.get("opening_balance") for key, row in observations.items()):
        raise ValidationError("A settled opening must match the planned opening bill total.")
    if any(("cleared_bill_ids" in assigned[key]) != ("cleared_bills_sha256" in row)
           for key, row in observations.items()):
        raise ValidationError("The original bill references require an independent Tally clearance observation.")
    digest = canonical_hash(raw)
    results = plan.setdefault("results", {})
    if "inactive" in results:
        if results["inactive"]["digest"] != digest:
            raise ValidationError("The inactive-ledger evidence is already committed.")
        return results["inactive"]

    blocked = conflicting_outstanding(state.connection.company_id, state.connection_id, state.workspace_revision,
                                      scope["epoch"], plan["as_of"], observations)
    eligible = eligible_carry_in_zeros(state.connection, observations.keys() - blocked)
    verified = {key: {**observations[key], **({"basis": assigned[key]["basis"]} if "basis" in assigned[key] else {})}
                for key in sorted(eligible)}
    acknowledge_progress(terminal, verified)
    save_inactive(state, terminal, checkpoint, scope["epoch"], plan, {**plan.get("carry_inactive", {}), **verified})
    if PROGRESS in plan and verified:
        from apps.sync.events import defer_publication_changes, record_change

        with defer_publication_changes(state.connection.company_id):
            record_change(state.connection.company_id, "financial", 0, "invalidated", dataset_id=state.connection.dataset_id)
    results["inactive"] = {"digest": digest, "ledgers": len(verified), "verified": list(verified)}
    state.save(update_fields=["installations"])
    return results["inactive"]


def save_inactive(state, terminal, checkpoint, epoch, plan, verified):
    existing_id, existing = latest_inactivity(TallySyncRequest.objects.filter(connection_id=state.connection_id,
        workspace_revision=state.workspace_revision, scheduling__ledger_inactivity__publication=checkpoint.publication_id,
        scheduling__ledger_inactivity__epoch=epoch, scheduling__ledger_inactivity__master=plan["master"],
        scheduling__ledger_inactivity__as_of=plan["as_of"],
    ).exclude(pk=terminal.pk))
    terminal.scheduling = {**terminal.scheduling, INACTIVE: {
        "publication": checkpoint.publication_id, "master": plan["master"], "epoch": epoch,
        "from": plan["from"], "as_of": plan["as_of"], "currency": plan["currency"],
        "at": timezone.now().isoformat(), "eligible": plan["eligible"], "assigned": len(plan["inactive"]),
        **({"reuses": existing_id} if existing_id and existing["verified"] == verified else {"verified": verified}),
    }}
    terminal.save(update_fields=["scheduling"])


def conflicting_outstanding(company_id, connection_id, revision, epoch, as_of, identities):
    # Keep any conflicting dated evidence and leave its gross coverage unresolved.
    return set(TallyCustomerOutstanding.objects.filter(company_id=company_id, ledger__external_id__in=identities,
        snapshot__connection_id=connection_id, snapshot__sync_run__workspace_revision=revision,
        snapshot__status__in=("COMPLETE", "SUPERSEDED"), snapshot__reconciliation__verified=True,
        snapshot__reconciliation__financial_capture__source_epoch=epoch,
        snapshot__reconciliation__financial_capture__accounting_date__gte=as_of,
    ).filter(Q(receivable_amount__gt=0) | Q(credit_amount__gt=0) | Q(signed_balance__lt=0) | Q(signed_balance__gt=0))
      .values_list("ledger__external_id", flat=True))


def bill_tracking_mode(connection_id, revision, native):
    master = TallyMasterCheckpoint.objects.filter(connection_id=connection_id, workspace_revision=revision,
        component="ledgers", recovery_reason="").first()
    if not master:
        return "UNKNOWN"
    observation = master.evidence.get("records", {}).get(native, {}).get("bill_wise")
    if type(observation) is bool:
        return "BILL_WISE" if observation else "NON_BILL_WISE"
    observation = TallySyncRequest.objects.filter(connection_id=connection_id, workspace_revision=revision,
        scheduling__ledger_outstandings_bulk__master=master.digest,
        scheduling__ledger_outstandings_bulk__epoch=master.source.get("epoch"),
        scheduling__ledger_outstandings_bulk__tracking__has_key=native,
    ).order_by("-pk").values_list(f"scheduling__{BULK}__tracking__{native}", flat=True).first()
    if type(observation) is bool:
        return "BILL_WISE" if observation else "NON_BILL_WISE"
    return "UNKNOWN"


def report_dependencies(company_id, connection_id, revision, since):
    checkpoint = TallyFinancialCheckpoint.objects.filter(connection_id=connection_id, connection__company_id=company_id,
        workspace_revision=revision, publication__status="COMPLETED", publication__snapshot__status="COMPLETE",
        publication__snapshot__reconciliation__movements_verified=True).select_related("publication").first()
    if not checkpoint or not (epoch := checkpoint.source.get("epoch")):
        return None
    master = TallyMasterCheckpoint.objects.filter(connection_id=connection_id, workspace_revision=revision,
        component="ledgers", recovery_reason="", source__epoch=epoch).values_list("evidence__records", flat=True).first()
    if master is None:
        return None
    latest = checkpoint.publication.completed_at
    progress = TallySyncRequest.objects.filter(connection_id=connection_id, workspace_revision=revision,
        scheduling__ledger_outstandings_progress__epoch=epoch,
        scheduling__ledger_outstandings_progress__through=latest.isoformat()).order_by(
            "-scheduling__ledger_outstandings_progress__at", "-pk").values_list(f"scheduling__{PROGRESS}", flat=True).first() or {}
    affected = changed_party_ledgers(checkpoint, {"epoch": epoch}, checkpoint, since) if since < latest else {}
    return epoch, master, affected, progress.get("as_of") or checkpoint.source.get("period_end")


def scoped_report_date(snapshot, ledger, dependencies):
    capture = snapshot.reconciliation["financial_capture"]
    as_of = date.fromisoformat(capture["accounting_date"])
    if not dependencies:
        return as_of, False
    epoch, master, changes, verified_through = dependencies
    digest = capture.get("ledger_digests", {}).get(ledger)
    affected = changes.get(ledger)
    stale = (capture.get("source_epoch") != epoch or (affected is not None and affected > snapshot.snapshot_at)
             or (digest is not None and (ledger not in master or digest != canonical_hash(master[ledger]))))
    if not stale and verified_through:
        as_of = max(as_of, date.fromisoformat(verified_through))
    return as_of, stale


def verified_inactive(company, connection_id, revision, identities):
    from .financial_reporting import provenance

    checkpoint = TallyFinancialCheckpoint.objects.filter(connection_id=connection_id, connection__company=company,
        workspace_revision=revision, publication__status="COMPLETED", publication__snapshot__status="COMPLETE",
        publication__snapshot__reconciliation__movements_verified=True).select_related(
            "publication__snapshot", "connection__successor_review",
        ).first()
    if not checkpoint or not (epoch := checkpoint.source.get("epoch")):
        return {}, None
    master = TallyMasterCheckpoint.objects.filter(connection_id=connection_id, workspace_revision=revision,
        component="ledgers", recovery_reason="", source__epoch=epoch).first()
    if not master:
        return {}, None
    _, evidence = latest_inactivity(TallySyncRequest.objects.filter(connection_id=connection_id, workspace_revision=revision,
        scheduling__ledger_inactivity__publication=checkpoint.publication_id, scheduling__ledger_inactivity__epoch=epoch,
        scheduling__ledger_inactivity__master=master.digest,
    ))
    if not evidence:
        return {}, None
    verified = set(identities) & evidence["verified"].keys()
    if not verified:
        return {}, None
    verified.difference_update(conflicting_outstanding(company.pk, connection_id, revision, epoch, evidence["as_of"], verified))
    verified = eligible_carry_in_zeros(checkpoint.connection, verified)
    if not verified:
        return {}, None
    now = timezone.now()
    observed_at = parse_datetime(evidence["at"])
    source = provenance(checkpoint.publication.snapshot, now, observed_at=observed_at)
    bases = {evidence["verified"][key].get("basis", "INACTIVE") for key in verified}
    openings = {key: evidence["verified"][key].get("opening_balance", "0.00") for key in verified}
    return openings, {**source, "report": finance.OUTSTANDING, "source_as_of": observed_at,
                      "published_at": observed_at, "accounting_as_of": evidence["as_of"],
                      "period_end": evidence["as_of"], "source_completeness": "COMPLETE", "currency": evidence["currency"],
                      "zero_basis": next(iter(bases)) if len(bases) == 1 else "MIXED"}


def report_amounts(report, currency):
    receivable = credit = on_account_receivable = on_account_credit = Decimal(0)
    bills = []
    identities = set()
    native_ids = set()
    for row in report["rows"]:
        pending = row["pending"]
        if not pending:
            continue
        debit, amount = pending < 0, abs(pending)
        receivable += amount if debit else 0
        credit += amount if not debit else 0
        if row["reference"].casefold() == "on account" and row["dueDate"] is None:
            if report.get("namedBillsOnly"):
                return None
            on_account_receivable += amount if debit else 0
            on_account_credit += amount if not debit else 0
            continue
        side = "RECEIVABLE" if debit else "CREDIT"
        native_id = row.get("nativeBillId")
        if native_id:
            if native_id in native_ids:
                return None
            native_ids.add(native_id)
        else:
            identity = (row["reference"], row["reportedBillDate"], side)
            if identity in identities:
                return None
            identities.add(identity)
        bills.append({"bill_reference": row["reference"], "bill_date": row["reportedBillDate"], "due_date": row["dueDate"],
                      "side": side, "amount": amount,
                      **({"native_bill_id": native_id} if native_id else {}),
                      **({"is_advance": row["isAdvance"]} if row.get("isAdvance") is not None else {})})
    if not (receivable or credit):
        return None
    return {"ledger_guid": report["ledgerGuid"], "currency": currency, "report_sha256": report["reportSha256"],
            **({"report_scope": "NAMED_BILLS_ONLY"} if report.get("namedBillsOnly") else {}),
            "receivable": receivable, "credit": credit, "on_account_receivable": on_account_receivable,
            "on_account_credit": on_account_credit, "bills": bills}


def publish(state, scope, decision, terminal, actor, plan, rows, digest):
    capture = {"protocol": finance.PROTOCOL, "company_guid": scope["company_guid"], "capture_type": finance.OUTSTANDING,
               "transport": "XML", "completeness": "COMPLETE", "accounting_date": plan["as_of"], "envelope_sha256": digest}
    batches = []
    batch_size = 250
    for offset in range(0, len(rows), batch_size):
        batch = OfficialOutstandingBatchInput(data=_json({"batch_index": len(batches), "company_guid": scope["company_guid"],
            "envelope_sha256": digest, "rows": rows[offset:offset + batch_size]}))
        batch.is_valid(raise_exception=True)
        batches.append(batch.validated_data)
    start = SyncStartSerializer(data={"sync_id": plan["sync_id"], "tally_company_identifier": scope["company_guid"],
        "source_snapshot_at": plan["created_at"], "expected_batches": len(batches), "total_ledger_count": len(rows),
        "financial_capture": capture})
    start.is_valid(raise_exception=True)
    data = start.validated_data
    approval = {"reference_sha256": digest, "batch_sha256": [canonical_hash(finance.ledger_batch(batch)) for batch in batches],
        "manifest": _json({"capture": data["financial_capture"], "sync_id": data["sync_id"],
            "source_snapshot_at": data["source_snapshot_at"], "ledger_batches": len(batches), "ledger_count": len(rows),
            "voucher_batches": 0, "voucher_count": 0})}
    data["_routine_finance"] = {"epoch": scope["epoch"], "approval": approval, "authority": decision.pk,
        "expires": (parse_datetime(plan["created_at"]) + timedelta(minutes=15)).isoformat(), "request": terminal.pk,
        "attestation_sha256": digest, "routine_policy_sha256": canonical_hash(decision.details),
        "authorization": "enrolled_company", "ledger_report": True,
        "ledger_digests": {key: plan["ledger_digests"][key] for row in rows
                           if (key := row["ledger_guid"]) in plan.get("ledger_digests", {})}}
    run, _ = start_sync(state.connection, actor, data)
    for batch in batches:
        finance.stage(run, actor, batch, finance.OUTSTANDING)
    return finalize_sync(run, actor=actor).pk
