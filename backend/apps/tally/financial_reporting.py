"""Read-only reporting over the published financial observations."""

from collections import Counter, defaultdict
from contextlib import contextmanager
from datetime import date, timedelta
from decimal import Decimal
from uuid import UUID

from django.conf import settings
from django.contrib.auth import get_user_model
from django.db import connection, transaction
from django.db.models import Exists, F, OuterRef, Q, Subquery
from django.db.models.fields.json import KeyTextTransform
from django.db.models.functions import Lower
from django.shortcuts import get_object_or_404
from django.utils import timezone
from rest_framework.exceptions import NotFound, PermissionDenied, ValidationError
from rest_framework.pagination import PageNumberPagination
from rest_framework.response import Response

from apps.agents.models import Agent
from apps.business.commercial_views import check_workspace
from apps.business.datasets import CommercialMaintenance, commercial_operation, commercial_report_context, lock_operation_lane
from apps.business.historical_ownership import historical_administrators
from apps.business.models import Brand, CommercialDataset
from apps.orders.models import DispatchInvoice

from .actual_financial import PROTOCOL as ACTUAL_FINANCE
from .connection_lifecycle import master_record_id
from .customer_workflow import authorized_customers, imported_customer_agents
from .financial_capture import FINANCIAL, OUTSTANDING, financial_ledger_authority, financial_lines, financial_snapshots
from .models import TallyBillOutstanding, TallyInvoiceSyncAction, TallyInvoiceSyncJob, TallyLedger, TallyVoucherVersion
from .operating_scope import accounting
from .permissions import admin_company
from .voucher_history import HISTORY, bill_observation, published_bill_rows, voucher_versions


BALANCE = "LEDGER_BALANCE"
CATEGORIES = {"SALES", "RECEIPT", "PAYMENT", "CREDIT_NOTE", "DEBIT_NOTE"}
AGING = ("CURRENT", "OVERDUE_1_30", "OVERDUE_31_60", "OVERDUE_61_90", "OVERDUE_OVER_90", "UNAVAILABLE")
DIAGNOSTICS = {
    "capture_failed": "Review the last synchronization attempt and retry the read-only capture.",
    "no_capture": "Capture a complete financial report in the current workspace.",
    "stale": "Refresh the published financial evidence.",
    "freshness_unknown": "A financial freshness threshold has not been configured.",
    "unverified_association": "Verify the customer's ledger and group ownership.",
    "incomplete_coverage": "Review customers with unavailable source evidence.",
    "held_evidence": "Review unsupported or conflicting voucher evidence.",
    "aging_unavailable": "Verify the source due date for pending bills without aging.",
    "unverified_period": "Capture the full selected period for the required transaction categories.",
}


class FinancialPagination(PageNumberPagination):
    page_size = 50
    page_size_query_param = "page_size"
    max_page_size = 200


def financial_attempt(snapshot):
    if snapshot is None:
        return None
    capture = snapshot.reconciliation[FINANCIAL]
    return {
        "status": snapshot.sync_run.status, "source_as_of": snapshot.snapshot_at,
        "transport": capture["transport"], "completeness": capture["completeness"],
        "diagnostic": snapshot.reconciliation.get("problem")
        or ("capture_failed" if snapshot.sync_run.status == "FAILED" else None),
    }


def provenance(snapshot, now):
    capture = snapshot.reconciliation[FINANCIAL]
    threshold = getattr(settings, "TALLY_FINANCIAL_STALE_MINUTES", None)
    freshness = "UNKNOWN" if threshold is None else (
        "STALE" if snapshot.snapshot_at < now - timedelta(minutes=threshold) else "FRESH"
    )
    return {
        "capture_id": str(snapshot.sync_run.sync_id), "report": capture["capture_type"],
        "source_as_of": snapshot.snapshot_at, "published_at": snapshot.completed_at,
        "accounting_as_of": capture.get("accounting_date"), "period_start": capture.get("period_start"),
        "period_end": capture.get("period_end"), "freshness": freshness, "transport": capture["transport"],
        "company_guid": capture.get("company_guid"), "dataset_id": capture.get("dataset_id"),
        "connection_id": snapshot.connection_id, "workspace_revision": snapshot.sync_run.workspace_revision,
        "verification": "VERIFIED" if snapshot.reconciliation.get("verified") else "UNAVAILABLE",
        "source_completeness": capture.get("completeness"),
    }


def voucher_observation(version, *, actual=False):
    evidence = version.evidence
    if actual:
        postings = [row for row in evidence["postings"] if row["ledger_guid"] == evidence["party_ledger_guid"]]
        if evidence["accounting_effect"] != "POSTED" or not postings:
            return None
        movements_only = "base_currency" in evidence
        return {
            **{key: evidence[key] for key in ("voucher_guid", "voucher_number", "voucher_date", "voucher_type", "state")},
            "category": "POSTED_MOVEMENT", "currency": evidence.get("base_currency") or postings[0]["currency"],
            "source_voucher_amount": None, "customer_posting_amount": format(sum(Decimal(p["amount"]) for p in postings), ".2f"),
            "ledger_guid": evidence["party_ledger_guid"], "allocation_coverage": "UNSUPPORTED" if movements_only else "QUALIFIED_HISTORY",
            "allocations": [],
            **({} if movements_only else {"allocation_observations": [a for row in postings for a in row["allocations"]]}),
        }
    posting = next(row for row in evidence["postings"] if row["ledger_guid"] == evidence["party_ledger_guid"])
    return {
        **{key: evidence[key] for key in ("voucher_guid", "voucher_number", "voucher_date", "category", "currency", "state")},
        "source_voucher_amount": evidence["amount"], "customer_posting_amount": posting["amount"],
        "ledger_guid": evidence["party_ledger_guid"], "allocation_coverage": posting["allocation_coverage"],
        "allocations": posting["allocations"],
    }


def period_filter(query, history):
    start, end = query.get("from"), query.get("to")
    if start is None and end is None:
        if not history:
            return None
        manifest = history[0].reconciliation[FINANCIAL]
        return manifest["period_start"], manifest["period_end"]
    try:
        if date.fromisoformat(start).isoformat() == start and date.fromisoformat(end).isoformat() == end and start <= end:
            return start, end
    except (ValueError, TypeError):
        pass
    raise ValidationError({"period": "Choose a valid inclusive accounting date range in YYYY-MM-DD."})


def _posted_snapshots(company):
    return financial_snapshots(company, HISTORY, include_movements=True).filter(
        status__in=("COMPLETE", "SUPERSEDED"), sync_run__status__in=("COMPLETED", "SUPERSEDED"),
        reconciliation__financial_capture__protocol=ACTUAL_FINANCE,
        reconciliation__verified=True, reconciliation__movements_verified=True,
    )


def _movement_versions(snapshots):
    census = TallyVoucherVersion.objects.filter(run__snapshot__in=snapshots, disposition__in=("VERIFIED", "HELD"))
    latest = census.filter(external_id=OuterRef("external_id"), run__connection_id=OuterRef("run__connection_id")).order_by(
        "-run__source_snapshot_at", "-pk",
    ).values("pk")[:1]
    return census.filter(pk=Subquery(latest), disposition="VERIFIED",
                         voucher__company_id=F("run__company_id"), voucher__connection_id=F("run__connection_id"))


def _posted_versions(snapshots):
    return _movement_versions(snapshots).filter(evidence__accounting_effect="POSTED")


def _posting_names(company, connection_id, evidence):
    keys = set()
    for row in evidence:
        keys.update(p["ledger_guid"] for p in row["postings"])
        if row["party_ledger_guid"]:
            keys.add(row["party_ledger_guid"])
    rows = accounting(TallyLedger.objects.all(), company).filter(connection_id=connection_id).annotate(
        native=Lower("external_id"),
    ).filter(native__in=keys)
    return dict(rows.values_list("native", "name"))


def _tally_sides(postings):
    # The installed XML movement contract records debit as negative and credit as positive.
    amounts = [Decimal(p["amount"]) for p in postings]
    return {"debit": format(-sum(n for n in amounts if n < 0), ".2f"),
            "credit": format(sum(n for n in amounts if n > 0), ".2f")}


@contextmanager
def _posted_report_operation(request, company):
    with _reporting_operation(company.pk) as (context, shared):
        actor = _report_member(get_user_model().objects.filter(pk=request.user.pk, is_active=True, role="ADMIN"), shared)
        if actor is None or (actor.brand_id != company.pk and not actor.is_superuser):
            raise PermissionDenied()
        check_workspace(request, context)
        yield


def _recent_regularized_invoices(request, ledger, posted, dates):
    from .installed_regularization import VERIFIED

    if (request.query_params.get("page") not in (None, "1")
            or not ledger.customer_id or ledger.customer.tally_ledger_id != ledger.pk):
        return []
    rows = TallyInvoiceSyncAction.objects.filter(
        action=VERIFIED, company_id=ledger.company_id, connection_id=ledger.connection_id,
        job__ledger=ledger, job__customer_id=ledger.customer_id, job__connection_id=ledger.connection_id,
        job__invoice__dataset_id=ledger.connection.dataset_id, job__voucher_state="REGULAR_VERIFIED",
        job__status="SYNCED",
    ).exclude(job__tally_voucher_identifier__in=posted.order_by().values("external_id"))
    if dates is not None:
        rows = rows.filter(job__tally_voucher_date__range=dates)
    return [
        {"invoice_id": row.job.invoice_id, "voucher_date": row.job.tally_voucher_date,
         "voucher_type": row.details["readback"]["accounting"]["voucher_type"],
         "voucher_number": row.details["readback"]["voucher_number"],
         "debit": row.details["readback"]["accounting"]["total"], "credit": "0.00", "currency": "INR"}
        for row in rows.select_related("job").order_by("-job__tally_voucher_date", "-pk")[:20]
    ]


def ledger_posted_vouchers(request, company, ledger_id):
    from .services import SyncConflict

    with _posted_report_operation(request, company):
        ledger = get_object_or_404(accounting(TallyLedger.objects.all(), company).select_related("connection", "customer"), pk=ledger_id)
        customer = request.query_params.get("customer")
        if customer is not None and (customer != str(ledger.customer_id) or not ledger.customer
                                     or ledger.customer.tally_ledger_id != ledger.pk):
            raise NotFound()
        snapshots = _posted_snapshots(company).filter(connection_id=ledger.connection_id)
        if getattr(request, "tally_recent_invoices_only", False):
            snapshots = snapshots.none()
        published = snapshots.filter(status="COMPLETE").select_related("sync_run").order_by("-snapshot_at", "-pk").first()
        paginator = FinancialPagination()
        native = master_record_id(ledger.external_id, str(ledger.connection.dataset_observed_guid))
        posted = _posted_versions(snapshots)
        dates = period_filter(request.query_params, ())
        recent = _recent_regularized_invoices(request, ledger, posted, dates) if native else []
        if published is None or native is None:
            return Response({"count": 0, "next": None, "previous": None, "results": [], "source": None, "period": None,
                             "recent_regularized_invoices": recent})
        source = provenance(published, timezone.now())
        if request.query_params.get("capture") not in (None, source["capture_id"]):
            raise SyncConflict("Voucher activity changed. Reload the ledger before continuing.")
        start, end = dates or period_filter(request.query_params, [published])
        if not source["period_start"] <= start <= end <= source["period_end"]:
            raise ValidationError({"period": "Choose dates in the verified voucher period."})
        rows = posted.filter(
            evidence__postings__contains=[{"ledger_guid": native}], evidence__voucher_date__range=(start, end),
        ).order_by("-evidence__voucher_date", "evidence__voucher_number", "voucher_id")
        page = paginator.paginate_queryset(rows, request)
        names = _posting_names(company, ledger.connection_id, (row.evidence for row in page))
        results = []
        for row in page:
            evidence = row.evidence
            postings = evidence["postings"]
            own = [p for p in postings if p["ledger_guid"] == native]
            counterparties = sorted({names.get(p["ledger_guid"], "Ledger unavailable") for p in postings if p["ledger_guid"] != native})
            results.append({"id": row.voucher_id, "version": row.pk, "counterparties": counterparties,
                            "currency": evidence.get("base_currency") or own[0]["currency"], **_tally_sides(own),
                            **{k: evidence[k] for k in ("voucher_date", "voucher_type", "voucher_number", "reference_number")}})
        response = paginator.get_paginated_response(results)
        response.data.update(source=source, period={"from": start, "to": end}, recent_regularized_invoices=recent)
        return response


def posted_voucher_detail(request, company, voucher_id):
    with _posted_report_operation(request, company):
        version = request.query_params.get("version", "")
        if not version.isascii() or not version.isdigit() or len(version) > 18:
            raise NotFound()
        row = get_object_or_404(_posted_versions(_posted_snapshots(company)).select_related("run__snapshot", "run__connection"),
                                voucher_id=voucher_id, pk=version)
        evidence = row.evidence
        names = _posting_names(company, row.run.connection_id, [evidence])
        return Response({
            **{k: evidence[k] for k in ("voucher_date", "voucher_type", "voucher_number", "reference_number")},
            "connection_name": row.run.connection.name,
            "party_ledger_name": names.get(evidence["party_ledger_guid"]),
            "source": provenance(row.run.snapshot, timezone.now()),
            "postings": [{"ledger_name": names.get(p["ledger_guid"], "Ledger unavailable"),
                          "currency": p["currency"] or evidence.get("base_currency"), **_tally_sides([p])}
                         for p in evidence["postings"]],
        })


def native_filter(query, field, *, allow_compound=False):
    value = query.get(field)
    if value is None:
        return None
    try:
        if allow_compound and len(value) == 45:
            key = master_record_id(value, str(UUID(value[:36])))
            if key:
                return key
        return str(UUID(value))
    except ValueError as error:
        raise NotFound() from error


def aging_bucket(observation):
    if observation["aging_status"] == "UNVERIFIED":
        return "UNAVAILABLE"
    days = (date.fromisoformat(observation["as_of"]) - date.fromisoformat(observation["due_date"])).days
    return AGING[0 if days <= 0 else 1 if days <= 30 else 2 if days <= 60 else 3 if days <= 90 else 4]


def ledger_associations(company, ids):
    rows = accounting(TallyLedger.objects.all(), company).filter(
        customer_id__in=ids, customer__tally_ledger_id=F("pk"), is_customer=True,
        customer__tally_synced_at__isnull=False, customer__import_status="ACTIVE",
    ).filter(financial_ledger_authority(company, "pk", "connection_id", "external_id")
             ).order_by().values_list("customer_id", "connection_id", "external_id", "pk",
                                      "connection__dataset_observed_guid").distinct()
    return {customer: (connection, native, pk) for customer, connection, key, pk, company in rows
            if (native := master_record_id(key, company))}


def invoice_exposure(company, context, ids):
    invoices = context.scope(DispatchInvoice.objects.filter(
        customer_id__in=ids, dispatch_order__customer_id=F("customer_id"),
        original_order__customer_id=F("customer_id"),
    )).filter(dispatch_order__dataset_id=context.dataset_id, original_order__dataset_id=context.dataset_id)
    jobs = accounting(TallyInvoiceSyncJob.objects.all(), company).filter(
        invoice__in=invoices, invoice__customer_id=F("customer_id"), invoice__dispatch_order_id=F("order_id"),
    ).order_by("-updated_at", "-pk").values("invoice_id", "status", "error_code", "verified_at", "voucher_state",
                                          "tally_voucher_identifier", "reconciliation_details")
    by_invoice = {}
    for job in jobs:
        by_invoice.setdefault(job["invoice_id"], job)
    result = defaultdict(list)
    for invoice in invoices.values("pk", "customer_id", "invoice_number", "review_status"):
        job = by_invoice.get(invoice["pk"])
        if invoice["review_status"] != "APPROVED":
            state = "DISPATCHED_UNAPPROVED"
        elif not job:
            state = "APPROVED_AWAITING_IMPORT"
        elif (job["reconciliation_details"].get("review_observation") or {}).get("outcome") == "ACCOUNTING_DISCREPANCY":
            state = "ACCOUNTING_DISCREPANCY"
        elif job["status"] in ("PROCESSING", "NEEDS_REVIEW") or job["error_code"] in ("OUTCOME_UNKNOWN", "UNKNOWN_OUTCOME"):
            state = "UNKNOWN_EXTERNAL_OUTCOME"
        elif job["verified_at"] and job["tally_voucher_identifier"] and job["voucher_state"] == "OPTIONAL_PENDING":
            state = "VERIFIED_OPTIONAL"
        elif job["verified_at"] and job["tally_voucher_identifier"] and job["voucher_state"] == "REGULAR_VERIFIED":
            state = "VERIFIED_REGULAR"
        elif job["status"] in ("FAILED", "VALIDATION_ONLY", "MAPPING_REQUIRED") or not getattr(settings, "TALLY_OUTBOUND_WRITES_ENABLED", False):
            state = "EXECUTION_HELD"
        else:
            state = "APPROVED_AWAITING_IMPORT"
        result[invoice["customer_id"]].append({"id": invoice["pk"], "number": invoice["invoice_number"], "state": state})
    return result


def report_amounts(customers, reports):
    ids = set(customers)
    groups = defaultdict(lambda: defaultdict(Decimal))
    seen = defaultdict(set)
    currency_seen = defaultdict(lambda: defaultdict(set))
    sources = defaultdict(dict)

    def add(currency, metric, amount, customer, source):
        groups[currency][metric] += Decimal(amount)
        seen[metric].add(customer)
        currency_seen[currency][metric].add(customer)
        sources[metric][source["capture_id"]] = source

    for pk in ids:
        row = reports[pk]
        for line in row["outstanding"]:
            add(line["currency"], "receivable", line["receivable"], pk, line["source"])
            add(line["currency"], "credit", line["credit"], pk, line["source"])
        for bill in row["bills"]:
            amount = Decimal(bill["pending_amount"])
            if bill["status"] == "CREDIT":
                add(bill["currency"], "bill_credit", -amount, pk, bill["source"])
            else:
                add(bill["currency"], "pending_bills", amount, pk, bill["source"])
            if bill["status"] == "PENDING":
                bucket = bill["aging_bucket"]
                add(bill["currency"], "aging_" + bucket.lower(), amount, pk, bill["source"])
                metric = "aging_unavailable" if bucket == "UNAVAILABLE" else "aging_covered"
                if metric != "aging_" + bucket.lower():
                    add(bill["currency"], metric, amount, pk, bill["source"])
        for voucher in row["vouchers"]:
            currency, category, source = voucher["currency"], voucher["category"].lower(), voucher["source"]
            if voucher["state"] != "REGULAR":
                continue
            amount = Decimal(voucher["customer_posting_amount"])
            add(currency, category, amount if category == "posted_movement" else abs(amount), pk, source)
            for allocation in voucher["allocations"]:
                kind = allocation["classification"].lower()
                if kind in ("advance", "on_account", "reversal"):
                    add(currency, kind, abs(Decimal(allocation["amount"])), pk, source)

    verified = seen["receivable"]
    observed = {pk for pk in ids if any(reports[pk][kind] for kind in ("outstanding", "ledger_balance", "bills", "vouchers"))}
    return {
        "currencies": [{"currency": key, **{m: format(value, ".2f") for m, value in sorted(totals.items())}}
                       for key, totals in sorted(groups.items())],
        "currency_coverage": {
            currency: {metric: {"observed_customers": len(owners),
                "scope": "COMPLETE" if metric in ("receivable", "credit") and owners == ids else "COVERED_SUBTOTAL"}
                for metric, owners in metrics.items()} for currency, metrics in currency_seen.items()
        },
        "sources": {k: sorted(values.values(), key=lambda p: p["source_as_of"], reverse=True) for k, values in sources.items()},
        "coverage": {
            "customers": len(ids), "verified_outstanding": len(verified), "outstanding_unavailable": len(ids - verified),
            "with_verified_evidence": len(observed), "unavailable": len(ids - observed),
            "stale": sum(any(r["source"]["freshness"] == "STALE" for kind in ("outstanding", "ledger_balance", "bills", "vouchers")
                             for r in reports[pk][kind]) for pk in observed),
            "unverified_association": sum(reports[pk]["association"] is None for pk in ids),
            "outstanding_scope": "COMPLETE" if ids and ids == verified else "COVERED_SUBTOTAL" if verified else "UNAVAILABLE",
            "activity_scope": "COVERED_SUBTOTAL" if any(reports[pk]["vouchers"] for pk in ids) else "UNAVAILABLE",
            "bill_scope": "COVERED_SUBTOTAL" if any(reports[pk]["bills"] for pk in ids) else "UNAVAILABLE",
        },
    }


def report_voucher_versions(company, customer_ids, *, period=None, **scope):
    eligible = voucher_versions(company, **scope).filter(customer_id__in=customer_ids)
    if connection.vendor == "postgresql":
        # Select the winner before decoding retained evidence or filtering by accounting date.
        latest = eligible.order_by("voucher_id", "-run__source_snapshot_at", "-pk").distinct("voucher_id").values("pk")
        eligible = TallyVoucherVersion.objects.filter(pk__in=Subquery(latest)).order_by(
            "-run__source_snapshot_at", "-pk",
        )
        if period:
            eligible = eligible.alias(observed_date=KeyTextTransform("voucher_date", "evidence")).filter(observed_date__range=period)
    return eligible.select_related("run__snapshot")


def read_reports(company, customers, query, *, include_exposure, connection_id=None):
    now = timezone.now()
    ids = customers.keys()
    connections = ledger_associations(company, ids)
    held_versions = TallyVoucherVersion.objects.filter(run_id=OuterRef("sync_run_id"), disposition="HELD")
    snapshots = financial_snapshots(company, None, include_movements=True).select_related("sync_run").annotate(
        has_held_versions=Exists(held_versions),
    ).order_by("-sync_run__started_at", "-pk")
    if not include_exposure:
        snapshots = snapshots.filter(connection_id__in={row[0] for row in connections.values()})
    if connection_id is not None:
        snapshots = snapshots.filter(connection_id=connection_id)
        connections = {pk: row for pk, row in connections.items() if row[0] == connection_id}
    attempts, published, historical = {}, {}, []
    for snapshot in snapshots:
        capture_type = snapshot.reconciliation[FINANCIAL]["capture_type"]
        key = (snapshot.connection_id, capture_type)
        attempts.setdefault(key, snapshot)
        if (snapshot.reconciliation.get("verified") and snapshot.status in ("COMPLETE", "SUPERSEDED")
            and snapshot.sync_run.status in ("COMPLETED", "SUPERSEDED")):
            if capture_type == HISTORY:
                historical.append(snapshot)
            if snapshot.status == "COMPLETE":
                published[key] = snapshot
    history = sorted(historical, key=lambda snap: snap.snapshot_at, reverse=True)
    period = period_filter(query, history)
    reports = {pk: {"id": pk, "name": name, "association": None, "outstanding": [], "ledger_balance": [],
                    "bills": [], "vouchers": [], "held_count": 0, "activity_scope": "UNAVAILABLE"} for pk, name in customers.items()}
    source = {}
    for pk, (ledger_connection, native, _) in connections.items():
        reports[pk]["association"] = {"status": "VERIFIED", "ledger_guid": native}
        reports[pk]["latest_sync"] = {
            kind: financial_attempt(attempts.get((ledger_connection, kind))) for kind in (OUTSTANDING, BALANCE, HISTORY)
        }

    def origin(snapshot):
        if snapshot.pk not in source:
            source[snapshot.pk] = provenance(snapshot, now)
        return source[snapshot.pk]

    # These exact ledger PKs already passed direct or restored authority in this locked workspace.
    authorized = [row[2] for row in connections.values()]
    history_scope = {"published": [row.pk for row in history], "authorized_ledgers": authorized}
    by_snapshot = {row.pk: row for row in snapshots}
    by_run = {row.sync_run_id: row for row in history}
    balances = {pk: value for (pk, kind), value in published.items() if kind == BALANCE}
    official = {connection: snapshot.pk for (connection, kind), snapshot in published.items()
                if kind == OUTSTANDING and snapshot.reconciliation[FINANCIAL]["protocol"] == ACTUAL_FINANCE}
    official_ids = set(official.values())
    current = [value.pk for (pk, kind), value in published.items() if kind in (OUTSTANDING, BALANCE)]
    prior_opening = {}
    if balances:
        prior = snapshots.filter(reconciliation__financial_capture__capture_type=BALANCE,
                                 status__in=("COMPLETE", "SUPERSEDED"), reconciliation__verified=True)
        for row in financial_lines(company, prior, authorized_ledgers=authorized).filter(
            customer_id__in=connections, source_evidence__opening_balance__isnull=False,
        ).select_related(None).only("customer_id", "currency", "source_evidence", "snapshot_id").order_by("-snapshot__snapshot_at", "-pk"):
            prior_opening.setdefault((row.customer_id, row.currency), {
                "amount": row.source_evidence["opening_balance"], "source": origin(by_snapshot[row.snapshot_id]),
            })
    for row in financial_lines(company, current, authorized_ledgers=authorized).filter(customer_id__in=connections).select_related(None).only(
        "customer_id", "snapshot_id", "currency", "source_evidence", "receivable_amount", "credit_amount",
    ):
        evidence = row.source_evidence
        metadata = origin(by_snapshot[row.snapshot_id])
        if metadata["report"] == OUTSTANDING:
            if all(value is not None for value in (row.receivable_amount, row.credit_amount)) and row.currency:
                reports[row.customer_id]["outstanding"].append({"currency": row.currency, "source": metadata,
                    "receivable": format(row.receivable_amount, ".2f"), "credit": format(row.credit_amount, ".2f")})
                if (row.snapshot_id in official_ids and metadata["source_completeness"] == "COMPLETE"
                        and row.receivable_amount == row.credit_amount == 0):
                    reports[row.customer_id]["verified_zero_bills"] = metadata
        else:
            opening = prior_opening.get((row.customer_id, row.currency))
            if opening:
                opening = {**opening, "basis": "SAME_CAPTURE" if opening["source"]["capture_id"] == metadata["capture_id"]
                           else "RETAINED_OBSERVATION"}
            reports[row.customer_id]["ledger_balance"].append({"currency": row.currency, "source": metadata,
                "closing_amount": evidence.get("amount"), "opening": opening,
                **({"closing_basis": evidence["closing_basis"]} if "closing_basis" in evidence else {})})

    seen_bills, seen_vouchers = set(), set()
    bills = [row.pk for row in history if row.connection_id not in official] + list(official.values())
    bill_rows = published_bill_rows(company, published=bills, authorized_ledgers=authorized).filter(customer_id__in=connections)
    if connection.vendor == "postgresql":
        bill_winners = bill_rows.order_by("customer_id", "source_identity", "-snapshot__snapshot_at", "-pk").distinct(
            "customer_id", "source_identity",
        ).values("pk")
        bill_rows = TallyBillOutstanding.objects.filter(pk__in=Subquery(bill_winners)).order_by("-snapshot__snapshot_at", "-pk")
    for row in bill_rows.select_related(None).only(
        "customer_id", "source_identity", "snapshot_id", "source_evidence", "pending_amount", "due_date",
    ).iterator(chunk_size=500):
        key = (row.customer_id, row.source_identity)
        if key in seen_bills:
            continue
        seen_bills.add(key)
        row.snapshot = by_snapshot[row.snapshot_id]
        observation = bill_observation(row)
        bill = {k: observation.get(k) for k in ("bill_guid", "bill_reference", "ledger_guid", "bill_date", "due_date",
                "due_date_status", "pending_amount", "currency", "status", "aging_status", "as_of")}
        if "snapshot_row_id" in observation:
            bill["snapshot_row_id"] = observation["snapshot_row_id"]
        bill["source"] = origin(row.snapshot)
        bill["aging_bucket"] = aging_bucket(observation) if bill["status"] == "PENDING" else None
        reports[row.customer_id]["bills"].append(bill)
    # A newer verified revision outside the requested period still supersedes an older hold.
    held_sources = [snapshot.pk for snapshot in history if snapshot.has_held_versions]
    current_versions = report_voucher_versions(company, connections, period=None if held_sources else period,
                                               retained=not held_sources, **history_scope).select_related(None).only(
        "voucher_id", "customer_id", "external_id", "run_id", "evidence",
    )
    cleared = None
    verified_dates = {}
    for version in current_versions.iterator(chunk_size=500):
        if version.voucher_id in seen_vouchers:
            continue
        seen_vouchers.add(version.voucher_id)
        proof = version.evidence.get("protected_job_id")
        if proof is not None:
            if cleared is None:
                cleared = set(accounting(TallyInvoiceSyncJob.objects.all(), company).filter(
                    status__in=("SYNCED", "OPTIONAL_PENDING"),
                    reconciliation_details__review_observation__isnull=True,
                ).values_list("pk", flat=True))
            if proof not in cleared:
                continue
        snapshot = by_run[version.run_id]
        actual = snapshot.reconciliation[FINANCIAL]["protocol"] == ACTUAL_FINANCE
        if held_sources:
            verified_dates[(version.customer_id, version.external_id)] = snapshot.sync_run.source_snapshot_at
        if not period or not period[0] <= version.evidence["voucher_date"] <= period[1]:
            continue
        voucher = voucher_observation(version, actual=actual)
        if voucher:
            voucher["source"] = origin(snapshot)
            reports[version.customer_id]["vouchers"].append(voucher)
    held_seen = set()
    for version in voucher_versions(company, held=True, published=held_sources,
                                    authorized_ledgers=authorized).filter(customer_id__in=connections).values(
        "customer_id", "external_id", "evidence", "run__source_snapshot_at",
    ):
        key = (version["customer_id"], version["external_id"])
        day = version["evidence"]["voucher_date"]
        if (key not in held_seen and period and period[0] <= day <= period[1]
            and (key not in verified_dates or verified_dates[key] <= version["run__source_snapshot_at"])):
            reports[key[0]]["held_count"] += 1
            held_seen.add(key)
    for pk, report in reports.items():
        report["vouchers"] = [row for row in report["vouchers"] if (pk, row["voucher_guid"]) not in held_seen]
        if report["vouchers"]:
            report["activity_scope"] = "COVERED_SUBTOTAL"
    return reports, period, attempts, published


def _share_sql(rows):
    sql, params = rows.query.sql_with_params()
    table = connection.ops.quote_name(rows.model._meta.db_table)
    return f"{sql} FOR SHARE OF {table}", params


def _report_member(rows, shared):
    if not shared:
        return rows.select_for_update().first()
    selected = rows.order_by("pk")[:1]
    return next(iter(selected.raw(*_share_sql(selected))), None)


@contextmanager
def _reporting_operation(brand_id, *, committed_snapshot=False):
    if connection.vendor != "postgresql" or connection.in_atomic_block or not connection.get_autocommit():
        with commercial_operation(brand_id) as context:
            yield context, False
        return

    # A compatible FOR SHARE can bypass an updater waiting on a MultiXact.
    # When that Brand has a tuple queue, take one conflicting turn in autocommit.
    # Release it before doing any report work. The actual authority locks follow.
    with connection.cursor() as cursor:
        cursor.execute("""
            SELECT EXISTS (
                SELECT 1 FROM business_brand AS b JOIN pg_catalog.pg_locks AS l
                  ON l.relation=b.tableoid AND l.locktype='tuple'
                 AND l.mode IN ('ExclusiveLock','AccessExclusiveLock')
                 AND b.ctid=('(' || l.page || ',' || l.tuple || ')')::tid
                WHERE b.id=%s AND l.database=(
                    SELECT oid FROM pg_catalog.pg_database WHERE datname=current_database())
            )
        """, [brand_id])
        if cursor.fetchone()[0]:
            cursor.execute("SELECT id FROM business_brand WHERE id=%s FOR UPDATE", [brand_id])

    with transaction.atomic():
        with connection.cursor() as cursor:
            cursor.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ" if committed_snapshot else
                           "SET TRANSACTION ISOLATION LEVEL READ COMMITTED")
            brand = Brand.objects.filter(pk=brand_id).values_list("commercial_pause_id", flat=True)
            cursor.execute(*_share_sql(brand))
            row = cursor.fetchone()
            if row is None:
                raise NotFound()
            if row[0] is not None:
                raise CommercialMaintenance()
            datasets = CommercialDataset.objects.filter(brand_id=brand_id).order_by("pk").values_list("pk", flat=True)
            cursor.execute(*_share_sql(datasets))
        # Accounting publishers use this lane exclusively to keep all report queries on committed evidence.
        if not committed_snapshot:
            lock_operation_lane(brand_id, "accounting", shared=True)
        with commercial_report_context(brand_id) as context:
            yield context, True


class FinancialReports:
    def finalize_response(self, request, response, *args, **kwargs):
        response = super().finalize_response(request, response, *args, **kwargs)
        response["Cache-Control"] = "private, no-store"
        return response

    def financial_report(self, request, *, customer_id=None, administrator=False, archive=False):
        if request.user.role == "ADMIN":
            requested_company = request.query_params.get("company")
            if archive and requested_company is None:
                raise ValidationError({"company": "Select the exact company for archived finance."})
            if request.user.is_superuser and not request.user.brand_id and requested_company is None:
                raise ValidationError({"company": "Select an authorized company."})
            if not request.user.is_superuser and requested_company not in (None, str(request.user.brand_id)):
                raise NotFound()
            company = admin_company(request)
        elif request.user.role == "AGENT" and request.user.brand_id and not administrator:
            company = request.user.brand
            if request.query_params.get("company") not in (None, str(company.pk)):
                raise NotFound()
        else:
            raise PermissionDenied()
        with _reporting_operation(company.pk) as (context, shared):
            actors = historical_administrators(company.pk, explicit_platform=True) if archive else get_user_model().objects.filter(is_active=True)
            actor = _report_member(actors.filter(pk=request.user.pk), shared)
            if not actor or actor.role != request.user.role or (
                actor.brand_id != company.pk and not (actor.role == "ADMIN" and actor.is_superuser)
            ):
                raise PermissionDenied()
            check_workspace(request, context)
            if archive:
                from .financial_archive import archived_financial_report

                return archived_financial_report(request, company, context)
            return self._report(request, actor, company, context, customer_id, shared=shared)

    def _report(self, request, actor, company, context, customer_id, *, shared=False):
        query = request.query_params
        part = query.get("part", "overview")
        if part not in ({"overview", "bills", "vouchers"} if customer_id else {"overview", "customers", "agents"}):
            raise ValidationError({"part": "Unknown financial report section."})
        admin = actor.role == "ADMIN"
        agent_id, connection_id = query.get("agent"), query.get("connection")
        if not admin and part == "agents":
            raise NotFound()
        if not admin:
            own = _report_member(Agent.objects.filter(user=actor, is_active=True), shared)
            if not own or agent_id not in (None, str(own.pk)) or connection_id is not None:
                raise NotFound()
        elif agent_id is not None:
            agent = get_object_or_404(Agent.objects.select_related("user"),
                                     pk=agent_id, is_active=True, user__is_active=True, user__brand=company)
            actor = agent.user
        if connection_id is not None:
            connection_id = get_object_or_404(accounting(company.tally_connections.all(), company), pk=connection_id).pk
        customers = authorized_customers(actor, company_id=company.pk).order_by("name", "pk")
        if customer_id:
            customers = customers.filter(pk=customer_id)
        search = query.get("search") or query.get("q")
        if part == "customers" and search:
            customers = customers.filter(name__icontains=search)
        paginator = FinancialPagination()
        people = dict(paginator.paginate_queryset(customers.values_list("pk", "name"), request)
                      if part == "customers" else customers.values_list("pk", "name"))
        if customer_id and customer_id not in people:
            raise NotFound()
        body = {"workspace": f"{company.pk}:{context.event_scope or 'closed'}", "mode": context.mode}
        if context.mode != "TALLY":
            return Response({**body, "availability": "UNAVAILABLE", "results": []})
        reports, period, attempts, published = read_reports(company, people, query, include_exposure=admin,
                                                           connection_id=connection_id)
        body["period"] = {"from": period[0], "to": period[1]} if period else None
        body["period_applies_to"] = "VOUCHER_ACTIVITY"
        body["exposure_monetary_availability"] = "UNAVAILABLE"
        if customer_id:
            report = reports[customer_id]
            if part in ("bills", "vouchers"):
                return self._details(request, body, report, part)
            totals = report_amounts(people, reports)
            diagnostics = self._diagnostics(reports, totals)
            exposure = invoice_exposure(company, context, people)[customer_id] if admin else []
            return Response({**body, **totals, "availability": "VERIFIED" if totals["currencies"] or report["ledger_balance"] else "UNAVAILABLE",
                             "id": customer_id, "name": report["name"], "association": report["association"],
                             "ledger_balance": report["ledger_balance"], "latest_sync": report.get("latest_sync", {}),
                             "held_count": report["held_count"], "pending_exposure": exposure, "diagnostics": diagnostics})
        if part == "customers":
            records = []
            for pk, report in reports.items():
                totals = report_amounts([pk], reports)
                records.append({"id": pk, "name": report["name"], "association": report["association"],
                                "currencies": totals["currencies"], "latest_sync": report.get("latest_sync", {}),
                                "coverage": totals["coverage"]})
            response = paginator.get_paginated_response(records)
            response.data.update(body)
            return response
        if part == "agents":
            imported = imported_customer_agents(customers, company.pk, context.dataset_id)
            groups = defaultdict(set)
            for pk, owners in imported.items():
                if len(owners) == 1:
                    groups[next(iter(owners))].add(pk)
            for pk, agent in customers.filter(source="LEGACY", agent__is_active=True, agent__user__is_active=True,
                                              agent__user__brand=company).values_list("pk", "agent_id"):
                groups[agent].add(pk)
            agents = Agent.objects.filter(pk__in=groups).order_by("user__username").values_list("pk", "user__username")
            return self._page(request, body, [{"id": pk, "name": name, **report_amounts(groups[pk], reports)} for pk, name in agents])
        totals = report_amounts(people, reports)
        exposure = invoice_exposure(company, context, people) if admin else {}
        latest = [{"source_report": kind, **financial_attempt(snapshot)} for (_, kind), snapshot in attempts.items()]
        official = [snapshot for (_, kind), snapshot in published.items() if kind == OUTSTANDING]
        empty = bool(admin and not agent_id and official and all(item.reconciliation.get("record_count") == 0 for item in official))
        totals["outstanding_availability"] = ("VERIFIED" if totals["coverage"]["verified_outstanding"]
                                               else "VERIFIED_EMPTY" if empty else "UNAVAILABLE")
        return Response({**body, **totals, "availability": "VERIFIED" if totals["currencies"] else "UNAVAILABLE",
                         "latest_sync": latest, "diagnostics": self._diagnostics(reports, totals, latest),
                         "pending_exposure": dict(Counter(row["state"] for items in exposure.values() for row in items))})

    @staticmethod
    def _diagnostics(reports, totals, latest=()):
        coverage = totals["coverage"]
        codes = []
        if not coverage["with_verified_evidence"]:
            codes.append("no_capture")
        if coverage["unverified_association"]:
            codes.append("unverified_association")
        if coverage["outstanding_unavailable"]:
            codes.append("incomplete_coverage")
        if coverage["stale"]:
            codes.append("stale")
        if any(source["freshness"] == "UNKNOWN" for items in totals["sources"].values() for source in items):
            codes.append("freshness_unknown")
        if any(attempt and attempt["status"] == "FAILED" for report in reports.values()
               for attempt in report.get("latest_sync", {}).values()) or any(item["status"] == "FAILED" for item in latest):
            codes.append("capture_failed")
        if any(row["held_count"] for row in reports.values()):
            codes.append("held_evidence")
        if "aging_unavailable" in totals["sources"]:
            codes.append("aging_unavailable")
        if coverage["activity_scope"] != "COMPLETE":
            codes.append("unverified_period")
        return [{"code": code, "action": DIAGNOSTICS[code]} for code in codes]

    def _details(self, request, body, report, part):
        query = request.query_params
        native = native_filter(query, "id", allow_compound=part == "vouchers")
        search = (query.get("search") or query.get("q") or "").casefold()
        if part == "bills":
            rows = report["bills"]
            related = defaultdict(list)
            for voucher in report["vouchers"]:
                for allocation in voucher["allocations"]:
                    if allocation.get("bill_guid"):
                        related[(voucher["ledger_guid"], allocation["bill_guid"])].append({
                            **allocation, **{key: voucher[key] for key in ("voucher_guid", "voucher_date", "state", "category", "currency")},
                        })
            records = [{**bill, "allocations": related[(bill["ledger_guid"], bill["bill_guid"])]} for bill in rows
                       if search in bill["bill_reference"].casefold() and (native is None or native == bill["bill_guid"])]
        else:
            category = query.get("category")
            if category is not None and category not in CATEGORIES and category != "POSTED_MOVEMENT":
                raise ValidationError({"category": "Unknown verified transaction category."})
            rows = report["vouchers"]
            records = [voucher for voucher in rows if (category is None or voucher["category"] == category)
                       and (native is None or native == voucher["voucher_guid"]) and search in voucher["voucher_number"].casefold()]
        if native and not records:
            raise NotFound()
        if part == "bills":
            zero_source = report.get("verified_zero_bills") if not rows else None
            scope = "COMPLETE" if zero_source else "COVERED_SUBTOTAL" if rows else "UNAVAILABLE"
            if zero_source:
                body = {**body, "verified_zero_bills": zero_source}
        else:
            zero_source = None
            scope = report["activity_scope"]
        return self._page(request, {**body, "availability": "VERIFIED" if rows or zero_source else "UNAVAILABLE",
                                    "held_count": report["held_count"], "coverage": scope}, records)

    @staticmethod
    def _page(request, body, records):
        paginator = FinancialPagination()
        page = paginator.paginate_queryset(records, request)
        response = paginator.get_paginated_response(page)
        response.data.update(body)
        return response
