"""Supplier statements built from independently sealed synthetic financial captures."""

from collections import defaultdict
from datetime import UTC, date
from decimal import Decimal

from django.conf import settings
from django.contrib.auth import get_user_model
from django.db.models import F
from django.shortcuts import get_object_or_404
from django.utils import timezone
from rest_framework.exceptions import NotFound, PermissionDenied, ValidationError
from rest_framework.response import Response
from rest_framework.views import APIView

from apps.business.commercial_views import check_workspace
from .financial_capture import FINANCIAL, SUPPLIER_PAYABLES, financial_snapshots
from .financial_reporting import (FinancialPagination, FinancialReports, _report_member, _reporting_operation,
                                  aging_bucket, provenance, voucher_observation)
from .models import TallyLedger
from .permissions import IsTallyAdmin, admin_company


AMOUNTS = ("gross_payable", "gross_debit", "on_account_payable", "on_account_debit")
CATEGORIES = {"PURCHASE", "PAYMENT", "CREDIT_NOTE", "DEBIT_NOTE", "RECEIPT"}


def require_reference(connection, revision, capture, data):
    approved = getattr(settings, "TALLY_SYNTHETIC_SUPPLIER_REFERENCE", {})
    scope = {
        "brand": connection.company_id, "connection": connection.pk, "dataset": connection.dataset_id,
        "revision": revision, "company_guid": str(capture["company_guid"]),
        "source_snapshot_at": data["source_snapshot_at"].astimezone(UTC).isoformat(),
        "envelope_sha256": capture["envelope_sha256"],
        **{key: capture[key] for key in ("period_start", "period_end", "accounting_date", "bill_count", "voucher_categories")},
    }
    if (not isinstance(approved, dict) or approved.get("scope") != scope
            or set(capture["voucher_categories"]) != CATEGORIES
            or data["total_ledger_count"] > 100000
            or not isinstance(approved.get("ledger_pages"), list)
            or len(approved["ledger_pages"]) != data["expected_batches"]
            or not isinstance(approved.get("voucher_pages"), list)
            or len(approved["voucher_pages"]) != data["expected_voucher_batches"]):
        raise PermissionDenied("An independent reference for this complete synthetic supplier capture is required.")
    return approved


def require_supplier(ledger):
    if ledger.party_type != "SUPPLIER" or ledger.customer_id or ledger.is_customer:
        raise ValidationError("Evidence must use an unambiguous supplier ledger.")


def validate_balance(row):
    if (not set(AMOUNTS + ("opening_balance",)).issubset(row)
            or row["gross_debit"] - row["gross_payable"] != row["amount"]
            or row["on_account_payable"] > row["gross_payable"]
            or row["on_account_debit"] > row["gross_debit"]):
        raise ValidationError("The independently reported supplier totals do not reconcile to its signed closing balance.")


def _population(company_id, connection_id):
    return TallyLedger.objects.filter(company_id=company_id, connection_id=connection_id, party_type="SUPPLIER",
        is_customer=False, customer__isnull=True, parent_group__company_id=company_id, parent_group__connection_id=connection_id)


def reconcile_supplier_capture(run, snapshot, capture, rows):
    from .voucher_history import _allocations, _staged, _validate_allocations

    approved = require_reference(run.connection, run.workspace_revision, capture, {
        "source_snapshot_at": run.source_snapshot_at, "expected_batches": run.expected_batches,
        "total_ledger_count": run.total_ledger_count, "expected_voucher_batches": run.expected_voucher_batches,
    })
    for receipts, reference in ((run.batches, "ledger_pages"), (run.voucher_batches, "voucher_pages")):
        if list(receipts.order_by("batch_index").values_list("payload_hash", flat=True)) != approved[reference]:
            raise ValidationError("Staged supplier receipts differ from the independent reference.")
    owners = {row.ledger_id: row for row in rows}
    if owners.keys() != set(_population(run.company_id, run.connection_id).values_list("pk", flat=True)):
        raise ValidationError("Supplier evidence must cover the whole current supplier population.")

    versions = _staged(run, load_relations=False)
    bills = {bill.source_identity: bill for bill in snapshot.bills.all()}
    if len(bills) != capture["bill_count"]:
        raise ValidationError("The supplier bill census is incomplete.")
    activity = defaultdict(Decimal)
    allocated = defaultdict(Decimal)
    originated = set()
    for version in versions:
        data = version.evidence
        owner = owners.get(version.party_ledger_id)
        if not owner or version.customer_id or owner.currency != data["currency"] or version.disposition != "VERIFIED":
            raise ValidationError("Supplier movements must have verified detail and use the ledger reporting currency.")
        if data["state"] == "REGULAR":
            party = next(post for post in data["postings"] if post["ledger_guid"] == data["party_ledger_guid"])
            activity[version.party_ledger_id] += Decimal(party["amount"])
            for allocation in _allocations(data):
                if bill_guid := allocation.get("bill_guid"):
                    identity = f"{data['party_ledger_guid']}:{bill_guid}"
                    allocated[identity] += Decimal(allocation["amount"])
                    if allocation["classification"] == "NEW_BILL":
                        if identity in originated:
                            raise ValidationError("A supplier bill has more than one original allocation.")
                        originated.add(identity)
    _validate_allocations(versions, bills, {})

    pending = defaultdict(lambda: [Decimal(0), Decimal(0)])
    period_start = date.fromisoformat(capture["period_start"])
    for bill in bills.values():
        owner = owners.get(bill.ledger_id)
        if not owner or bill.customer_id or owner.currency != bill.source_evidence["currency"] or not bill.bill_date:
            raise ValidationError("Supplier bills require their original bill date, ledger and reporting currency.")
        if bill.bill_date >= period_start and (bill.source_identity not in originated
                                               or allocated[bill.source_identity] != bill.pending_amount):
            raise ValidationError("In-period supplier bills must reconcile to their original allocation and settlements.")
        debit, payable = pending[bill.ledger_id]
        pending[bill.ledger_id] = [debit + max(bill.pending_amount, 0), payable + max(-bill.pending_amount, 0)]
    for key, row in owners.items():
        evidence = row.source_evidence
        debit, payable = pending[key]
        if (row.customer_id or Decimal(evidence["opening_balance"]) + activity[key] != row.signed_balance
                or debit + Decimal(evidence["on_account_debit"]) != Decimal(evidence["gross_debit"])
                or payable + Decimal(evidence["on_account_payable"]) != Decimal(evidence["gross_payable"])):
            raise ValidationError("Supplier opening, movements, closing or independently observed pending totals disagree.")
    return {"voucher_count": len(versions), "bill_count": len(bills)}


def _ledger_row(row):
    return {"id": row.ledger_id, "name": row.ledger.name, "currency": row.currency,
            "opening": row.source_evidence["opening_balance"], "closing": str(row.signed_balance),
            **{key: row.source_evidence[key] for key in AMOUNTS}}


def _bill_row(row, as_of):
    payable = row.pending_amount < 0
    aging = aging_bucket({"as_of": as_of.isoformat(), "due_date": row.due_date.isoformat() if row.due_date else None,
                          "aging_status": "VERIFIED" if row.due_date else "UNVERIFIED"}) if payable else None
    return {**row.source_evidence, "pending_amount": str(row.pending_amount),
            "status": "PAYABLE" if payable else "DEBIT" if row.pending_amount else "SETTLED", "aging_bucket": aging}


class SupplierPayablesView(FinancialReports, APIView):
    permission_classes = [IsTallyAdmin]

    def get(self, request, ledger_id=None):
        company = admin_company(request)
        with _reporting_operation(company.pk, committed_snapshot=True) as (context, shared):
            member = _report_member(get_user_model().objects.filter(pk=request.user.pk, is_active=True, role="ADMIN"), shared)
            if not member or (member.brand_id != company.pk and not member.is_superuser):
                raise PermissionDenied()
            check_workspace(request, context)
            snapshot = financial_snapshots(company, SUPPLIER_PAYABLES).filter(
                status="COMPLETE", sync_run__status="COMPLETED", reconciliation__verified=True,
            ).select_related("sync_run").order_by("-snapshot_at", "-pk").first()
            if not snapshot:
                return Response({"availability": "UNAVAILABLE", "currencies": [], "workspace": context.metadata()})
            population = _population(company.pk, snapshot.connection_id)
            rows = snapshot.customer_outstandings.filter(customer__isnull=True, company=company).select_related("ledger")
            if (rows.exclude(ledger__in=population).exists() or population.exclude(pk__in=rows.values("ledger_id")).exists()):
                return Response({"availability": "UNAVAILABLE", "currencies": [], "workspace": context.metadata()})
            capture = snapshot.reconciliation[FINANCIAL]
            as_of = date.fromisoformat(capture["accounting_date"])
            metadata = {"availability": "VERIFIED" if rows.exists() else "VERIFIED_EMPTY", "workspace": context.metadata(),
                        "period": {"from": capture["period_start"], "to": capture["period_end"]},
                        "accounting_as_of": as_of.isoformat(), "source": provenance(snapshot, timezone.now())}
            bills = snapshot.bills.filter(ledger__in=population, customer__isnull=True)
            paginator = FinancialPagination()
            part = request.query_params.get("part", "overview")
            if ledger_id is not None:
                owner = get_object_or_404(rows, ledger_id=ledger_id)
                if part == "overview":
                    return Response({**metadata, "ledger": _ledger_row(owner)})
                if part == "bills":
                    page = paginator.paginate_queryset(bills.filter(ledger_id=ledger_id).order_by("due_date", "pk"), request)
                    results = [_bill_row(row, as_of) for row in page]
                elif part == "vouchers":
                    versions = snapshot.sync_run.voucher_versions.filter(party_ledger_id=ledger_id, disposition="VERIFIED",
                        customer__isnull=True).order_by("evidence__voucher_date", "pk")
                    page = paginator.paginate_queryset(versions, request)
                    results = []
                    for version in page:
                        row = voucher_observation(version)
                        row["supplier_posting_amount"] = row.pop("customer_posting_amount")
                        results.append(row)
                else:
                    raise NotFound()
                response = paginator.get_paginated_response(results)
                response.data.update(metadata)
                return response
            if part == "ledgers":
                page = paginator.paginate_queryset(rows.order_by("ledger__name", "pk"), request)
                response = paginator.get_paginated_response([_ledger_row(row) for row in page])
                response.data.update(metadata)
                return response
            if part != "overview":
                raise NotFound()
            totals = defaultdict(lambda: defaultdict(Decimal))
            for currency, evidence in rows.values_list("currency", "source_evidence").iterator(chunk_size=1000):
                for key in AMOUNTS:
                    totals[currency][key] += Decimal(evidence[key])
            for bill in bills.filter(pending_amount__lt=0).annotate(report_currency=F("source_evidence__currency")).iterator(chunk_size=1000):
                totals[bill.report_currency]["aging_" + _bill_row(bill, as_of)["aging_bucket"].lower()] -= bill.pending_amount
            return Response({**metadata, "currencies": [{"currency": currency, **{key: str(value) for key, value in values.items()}}
                for currency, values in sorted(totals.items())]})
