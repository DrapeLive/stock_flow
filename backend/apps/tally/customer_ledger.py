"""Customer statements from committed movement and balance evidence."""

from contextlib import contextmanager
from datetime import timedelta
from decimal import Decimal
from re import fullmatch

from django.conf import settings
from django.contrib.auth import get_user_model
from django.db.models import F, Q
from django.db.models.functions import Lower
from django.shortcuts import get_object_or_404
from django.utils import timezone
from rest_framework.exceptions import NotFound, PermissionDenied, ValidationError
from rest_framework.permissions import IsAuthenticated
from rest_framework.response import Response
from rest_framework.views import APIView

from apps.agents.models import Agent
from apps.business.commercial_views import check_workspace
from apps.business.datasets import operating_context
from apps.customers.models import Customer

from .actual_financial import PROTOCOL
from .connection_lifecycle import master_record_id
from .customer_workflow import authorized_customers, imported_customer_agents
from .financial_capture import FINANCIAL, OUTSTANDING, financial_lines, financial_snapshots
from .financial_reporting import (
    BALANCE, FinancialPagination, FinancialReports, _movement_versions, _posted_snapshots,
    _posting_names, _report_member, _reporting_operation, _tally_sides, period_filter, provenance,
)
from .installed_regularization import VERIFIED as REGULARIZED
from .ledger_voucher_sync import PROFILE as LEDGER_VOUCHERS, browsing_history
from .models import TallyBillOutstanding, TallyInvoiceSyncAction, TallyLedger, TallyOutstandingSnapshot, TallySyncRun, TallyVoucherVersion
from .operating_scope import accounting
from .permissions import admin_company
from .services import SyncConflict, canonical_hash


CATEGORIES = {
    "sales": "sales", "sale": "sales", "sales invoice": "sales", "purchase": "purchases",
    "purchase invoice": "purchases", "receipt": "receipts", "payment": "payments",
    "credit note": "credit_notes", "debit note": "debit_notes", "journal": "journals",
}


def _category(name):
    return CATEGORIES.get((name or "").strip().casefold(), "other")


@contextmanager
def _ledger_scope(request, ledger_id):
    actor = request.user
    if actor.role == "ADMIN":
        company = admin_company(request)
    elif actor.role == "AGENT" and actor.brand_id and request.query_params.get("company") in (None, str(actor.brand_id)):
        company = actor.brand
    else:
        raise PermissionDenied()
    with _reporting_operation(company.pk, committed_snapshot=True) as (context, shared):
        actor = _report_member(get_user_model().objects.filter(pk=actor.pk, is_active=True, role=actor.role), shared)
        if actor is None or (actor.brand_id != company.pk and not (actor.role == "ADMIN" and actor.is_superuser)):
            raise PermissionDenied()
        check_workspace(request, context)
        ledger = get_object_or_404(
            accounting(TallyLedger.objects.all(), company).select_related("connection", "customer__agent__user"),
            pk=ledger_id, company=company, connection__company=company,
        )
        customer = ledger.customer
        expected = request.query_params.get("customer")
        if (expected is not None and expected != str(ledger.customer_id)
                or customer and (customer.tally_ledger_id != ledger.pk
                                 or not authorized_customers(actor, company_id=company.pk).filter(pk=customer.pk).exists())
                or actor.role == "AGENT" and (not customer or expected is None)):
            raise NotFound()
        yield company, actor, context, ledger


def _business(company):
    return {"name": company.name, "address": "\n".join(filter(None, (company.address_line1, company.address_line2))),
            "phone": company.phone, "email": company.email, "gstin": company.gst,
            "logo_path": company.logo.url if company.logo else None}


def _customer(company, context, ledger):
    customer = ledger.customer
    if customer is None:
        return {"name": ledger.name}
    agent = customer.agent if customer.source != "TALLY" else None
    if customer.source == "TALLY":
        owners = imported_customer_agents(Customer.objects.filter(pk=customer.pk), company.pk, context.dataset_id).get(customer.pk, set())
        if len(owners) == 1:
            agent = Agent.objects.select_related("user").filter(pk=next(iter(owners)), user__brand=company).first()
    return {"name": customer.name, "address": customer.address, "gstin": customer.gst,
            "agent": agent.user.get_full_name() or agent.user.username if agent and agent.is_active else None}


def _snapshots(request, company, ledger):
    snapshots = _posted_snapshots(company).filter(connection_id=ledger.connection_id)
    if getattr(request, "tally_recent_invoices_only", False):
        snapshots = snapshots.none()
    published = snapshots.filter(status="COMPLETE").select_related("sync_run").order_by("-snapshot_at", "-pk").first()
    if published is None:
        baseline = getattr(settings, "TALLY_ACTUAL_MASTER_BASELINE", None) or {}
        if baseline.get("restored_connector") is not True or baseline.get("connection") != ledger.connection_id:
            return snapshots.none(), None
        observed = TallyOutstandingSnapshot.objects.filter(company=company, connection_id=ledger.connection_id,
            sync_run__workspace_revision=operating_context(company.pk).provenance,
            sync_run__company=company, sync_run__connection_id=ledger.connection_id,
            sync_run__status__in=("COMPLETED", "SUPERSEDED"), status__in=("COMPLETE", "SUPERSEDED"),
            reconciliation__ledger_vouchers__dataset_id=ledger.connection.dataset_id,
            reconciliation__ledger_vouchers__epoch=baseline.get("epoch"),
            reconciliation__ledger_vouchers__company_guid=str(ledger.connection.dataset_observed_guid))
        latest = observed.filter(status="COMPLETE", sync_run__status="COMPLETED").select_related("sync_run").order_by("-snapshot_at", "-pk").first()
        return (browsing_history(observed), latest) if latest else (snapshots.none(), None)
    return snapshots.filter(
        reconciliation__financial_capture__source_epoch=published.reconciliation[FINANCIAL]["source_epoch"],
    ), published


def _ledger_versions(snapshots, ledger):
    key = master_record_id(ledger.external_id, str(ledger.connection.dataset_observed_guid))
    rows = _movement_versions(snapshots)
    if not key:
        return rows.none(), None
    return rows.filter(Q(evidence__postings__contains=[{"ledger_guid": key}]) | Q(evidence__party_ledger_guid=key)), key


def _installed_actions(ledger):
    if not ledger.customer_id:
        return TallyInvoiceSyncAction.objects.none()
    return TallyInvoiceSyncAction.objects.filter(
        Q(action=REGULARIZED, job__status="SYNCED", job__voucher_state="REGULAR_VERIFIED",
          details__voucher_id=F("job__reconciliation_details__voucher_id"))
        | Q(action="OPTIONAL_READBACK", job__status="OPTIONAL_PENDING", job__voucher_state="OPTIONAL_PENDING",
            details__report_sha256=F("job__reconciliation_details__report_sha256")),
        company_id=ledger.company_id, connection_id=ledger.connection_id, job__connection_id=ledger.connection_id,
        job__ledger=ledger, job__customer_id=ledger.customer_id, job__invoice__dataset_id=ledger.connection.dataset_id,
        job__reconciliation_details__verified=True,
    ).select_related("job", "job__invoice")


def _amount_text(value):
    return format(value, ".2f") if value is not None else None


def _balance_observations(request, company, ledger, capture, posted_currency):
    if BALANCE not in getattr(request, "tally_statement_components", {BALANCE}):
        return None, None
    balances = financial_snapshots(company, BALANCE).filter(
        connection_id=ledger.connection_id, reconciliation__verified=True, status="COMPLETE", sync_run__status="COMPLETED",
    )
    observed = financial_lines(company, balances).filter(ledger=ledger).select_related("snapshot__sync_run").first()
    anchor = None
    if observed and capture:
        scope = observed.snapshot.reconciliation[FINANCIAL]
        if (scope.get("source_epoch") == capture.get("source_epoch")
                and scope.get("period_start") == capture["period_start"]
                and scope.get("accounting_date") == capture["period_end"] and observed.currency == posted_currency
                and observed.source_evidence.get("opening_balance") is not None and observed.signed_balance is not None):
            anchor = (Decimal(observed.source_evidence["opening_balance"]), observed.signed_balance)
    return observed, anchor


def _official_outstanding(request, company, ledger):
    if OUTSTANDING not in getattr(request, "tally_statement_components", {OUTSTANDING}):
        return None, None
    snapshots = financial_snapshots(company, OUTSTANDING).filter(
        connection_id=ledger.connection_id, status="COMPLETE", sync_run__status="COMPLETED",
        reconciliation__verified=True, reconciliation__financial_capture__protocol=PROTOCOL,
    )
    row = financial_lines(company, snapshots).filter(ledger=ledger).select_related("snapshot").first()
    if not row:
        return None, None
    as_of = row.snapshot.reconciliation[FINANCIAL].get("accounting_date")
    bills = TallyBillOutstanding.objects.filter(snapshot=row.snapshot, ledger=ledger, balance_type="DEBIT")
    overdue = None
    if as_of and not bills.filter(due_date__isnull=True).exists():
        overdue = sum(bills.filter(due_date__lt=as_of).values_list("pending_amount", flat=True), Decimal(0))
    return row.pk, {"amount": _amount_text(row.receivable_amount), "overdue": _amount_text(overdue),
                    "currency": row.currency, "as_of": as_of}


def _statement(request, company, actor, context, ledger):
    query = request.query_params
    export = query.get("export") == "statement"
    mirror = query.get("mirror")
    if mirror not in (None, "index", "rows") or mirror and export:
        raise ValidationError("Choose a supported ledger response.")
    keys = set()
    if mirror == "rows":
        keys = set(query.getlist("key"))
        if (not query.get("version") or not 1 <= len(keys) <= 50
                or any(not fullmatch(r"(?:capture|installed):[0-9]{1,18}", key) for key in keys)):
            raise ValidationError("Choose up to 50 rows in the current ledger revision.")
    snapshots, published = _snapshots(request, company, ledger)
    observed = published.reconciliation.get(LEDGER_VOUCHERS) if published else None
    capture = published.reconciliation.get(FINANCIAL, observed) if published else None
    source = ({"capture_id": str(published.sync_run.sync_id), "published_at": published.completed_at,
               "provider_observation": True} if observed else provenance(published, timezone.now()) if published else None)
    dates = period_filter(query, ())
    end_default = timezone.localdate()
    start, end = dates or ((capture["period_start"], capture["period_end"]) if capture
                           else ((end_default - timedelta(days=29)).isoformat(), end_default.isoformat()))
    versions, native = _ledger_versions(snapshots, ledger)
    covered = bool(capture and native and capture["period_start"] <= start <= end <= capture["period_end"])
    held = published and TallyVoucherVersion.objects.filter(run_id=published.sync_run_id, disposition="HELD").exists()
    complete = covered and not observed and not held
    books = (observed or {}).get("books_opening") or {}
    books_opening = books.get("amounts", {}).get(native)
    currency = capture.get("base_currency") if capture else None
    versions = versions.filter(evidence__voucher_date__range=(capture["period_start"], capture["period_end"])) if capture else versions.none()
    targeted = observed and mirror == "rows"
    display_versions = versions.filter(voucher_id__in=[int(key.split(":")[1]) for key in keys
                                                       if key.startswith("capture:")]) if targeted else versions
    evidence_rows = list(display_versions.order_by("evidence__voucher_date", "voucher_id").values_list(
        "voucher_id", "pk", "external_id", "evidence",
    ))
    if not currency:
        units = {p["currency"] for _, _, _, ev in evidence_rows if ev["accounting_effect"] == "POSTED"
                 for p in ev["postings"] if p["ledger_guid"] == native}
        currency = next(iter(units)) if len(units) == 1 else None
    latest, anchor = _balance_observations(request, company, ledger, None if observed else capture, currency)
    outstanding_id, outstanding = _official_outstanding(request, company, ledger)
    actions = list(_installed_actions(ledger).filter(job__tally_voucher_date__range=(start, end)))
    captured_states = {native_id: evidence["state"] for _, _, native_id, evidence in evidence_rows}
    if targeted and actions:
        action_ids = {action.job.tally_voucher_identifier for action in actions}
        captured_states.update(versions.filter(external_id__in=action_ids - captured_states.keys())
                               .values_list("external_id", "evidence__state"))
    actions = [a for a in actions if _supplements_capture(
        a, captured_states.get(a.job.tally_voucher_identifier), published,
    )]
    supplemented = any(a.action == REGULARIZED for a in actions)
    if supplemented:
        complete = False
    superseded = {a.job.tally_voucher_identifier for a in actions}
    version = canonical_hash([source and source["capture_id"], latest and latest.pk, outstanding_id, start, end,
                              sorted(a.pk for a in actions)])
    if (query.get("version") is not None and query["version"] != version or export and not query.get("version")):
        raise SyncConflict("The ledger changed. Refresh it before sharing or loading more transactions.")
    if export and not complete:
        raise ValidationError("Choose dates fully covered by a verified voucher report before sharing the ledger.")

    synced_totals = bool(observed and covered and not held and not supplemented)
    totals = [Decimal(0), Decimal(0)]
    opening = anchor[0] if anchor and complete else None
    closing = opening
    running = opening
    rows = []
    for pk, revision, native_id, evidence in evidence_rows:
        posted = evidence["accounting_effect"] == "POSTED"
        own = [p for p in evidence["postings"] if p["ledger_guid"] == native]
        unit = evidence.get("base_currency") or next((p["currency"] for p in own), None)
        sides = _tally_sides(own) if posted else {}
        d, c = (Decimal(sides["debit"]), Decimal(sides["credit"])) if posted else (Decimal(0), Decimal(0))
        day = evidence["voucher_date"]
        if running is not None:
            running += c - d
            if day < start:
                opening = running
            if day <= end:
                closing = running
        if start <= day <= end and native_id not in superseded:
            if evidence["accounting_effect"] == "UNKNOWN" or (posted and not own):
                synced_totals = False
            totals[0] += d
            totals[1] += c
            rows.append({"id": pk, "version": revision, "kind": "capture", "state": evidence["state"],
                         "accounting_effect": evidence["accounting_effect"],
                         "category": _category(evidence["voucher_type"]), "currency": unit, **sides,
                         "balance": _amount_text(running) if posted else None,
                         **{key: evidence[key] for key in ("voucher_type", "voucher_date", "voucher_number")},
                         "reference_number": evidence["reference_number"] if actor.role == "ADMIN" else "",
                         "_ledgers": evidence if actor.role == "ADMIN" else None})
    if anchor is None or running != anchor[1]:
        opening = closing = None
        for row in rows:
            row["balance"] = None
    observed_opening = books_opening is not None and start == books["as_of"]
    if observed_opening:
        opening = Decimal(books_opening)
    for action in actions:
        job, regular = action.job, action.action == REGULARIZED
        readback = _readback(action)
        rows.append({"id": job.reconciliation_details["voucher_id"], "version": action.pk, "kind": "installed",
                     "category": "sales", "state": "REGULAR" if regular else "OPTIONAL", "currency": "INR",
                     "voucher_date": job.tally_voucher_date.isoformat(), "voucher_number": readback["voucher_number"],
                     "voucher_type": readback["accounting"]["voucher_type"], "reference_number": job.invoice_number,
                     "debit": readback["accounting"]["total"] if regular else None, "balance": None})
    rows.sort(key=lambda row: (row["voucher_date"], row["id"]), reverse=not export)
    category, search = query.get("category"), query.get("search", "").strip().casefold()
    if category not in (None, "all", "other", *set(CATEGORIES.values())) or len(search) > 100:
        raise ValidationError("Choose a supported voucher type and a search of up to 100 characters.")
    if mirror == "rows":
        rows = [row for row in rows if _mirror_key(row) in keys]
    elif not export and not mirror:
        rows = [row for row in rows if (category in (None, "all", row["category"]))
                and any(search in row[k].casefold() for k in ("voucher_number", "voucher_type", "reference_number"))]
    paginator = FinancialPagination()
    page = rows if export or mirror else paginator.paginate_queryset(rows, request)
    names = _posting_names(company, ledger.connection_id, (row["_ledgers"] for row in page
                                                           if row.get("_ledgers"))) if actor.role == "ADMIN" else {}
    for row in page:
        ledger_evidence = row.pop("_ledgers", None)
        counterparties = {names[p["ledger_guid"]] for p in ledger_evidence["postings"]
                          if p["ledger_guid"] != native and p["ledger_guid"] in names} if ledger_evidence else set()
        row["particulars"] = ", ".join(sorted(counterparties)) or ledger.name
    syncing = TallySyncRun.objects.filter(company=company, connection_id=ledger.connection_id,
                                          workspace_revision=context.provenance, status="RUNNING").exists()
    body = {"version": version, "source": source, "period": {"from": start, "to": end}, "complete": complete,
            "sync_running": syncing,
            "business": _business(company), "customer": _customer(company, context, ledger), "ledger_name": ledger.name,
            "summary": {"currency": currency, "opening": _amount_text(opening), "closing": _amount_text(closing),
                        "opening_basis": "TALLY_BOOKS" if observed_opening else None,
                        "books_opening": books_opening,
                        "books_opening_as_of": books.get("as_of") if books_opening is not None else None,
                        "debit": _amount_text(totals[0]) if (complete and currency) or synced_totals else None,
                        "credit": _amount_text(totals[1]) if (complete and currency) or synced_totals else None,
                        "totals_basis": "SYNCED_VOUCHERS" if synced_totals else None,
                        "latest_closing": _amount_text(latest.signed_balance) if latest else None,
                        "latest_currency": latest.currency if latest else None,
                                "latest_as_of": latest.snapshot.reconciliation[FINANCIAL].get("accounting_date") if latest else None,
                                "latest_published_at": latest.snapshot.sync_run.completed_at if latest else None,
                        "outstanding": outstanding}}
    if mirror:
        manifest = [{"key": _mirror_key(row), "revision": canonical_hash(row)} for row in page]
        if mirror == "rows":
            return Response({"version": version, "rows": [{**item, "record": row} for item, row in zip(manifest, page)]})
        marker = canonical_hash(manifest)
        if marker == query.get("known"):
            return Response({**body, "marker": marker, "unchanged": True})
        return Response({**body, "marker": marker, "index": manifest})
    if export:
        return Response({**body, "results": page})
    result = paginator.get_paginated_response(page)
    result.data.update(body)
    return result


def _mirror_key(row):
    return f"{row['kind']}:{row['id']}"


def _readback(action):
    return (action.details["readback"] if action.action == REGULARIZED
            else action.job.reconciliation_details["creation_readback"])


def _supplements_capture(action, state, published):
    return state is None or (
        state == "OPTIONAL" and action.action == REGULARIZED and action.created_at > published.snapshot_at
    )


def _voucher_item_lines(evidence):
    def decimal_text(text):
        return format(Decimal(text), ".2f") if fullmatch(r"[+-]?[0-9]+(?:\.[0-9]{1,2})?", text) else None

    return [{**item,
             "quantity_pieces": item["billed_quantity"] or item["actual_quantity"],
             "rate": decimal_text(item["source_rate"].split("/", 1)[0].strip()),
             "amount": decimal_text(item["source_amount"])} for item in evidence.get("item_lines", [])]


def _voucher_document(request, company, actor, context, ledger, voucher_id):
    query = request.query_params
    version = query.get("version", "")
    if not version.isascii() or not version.isdigit() or len(version) > 18 or query.get("kind") not in ("capture", "installed"):
        raise NotFound()
    document = {"business": _business(company), "customer": _customer(company, context, ledger),
                "ledger_name": ledger.name, "item_lines": [], "postings": [], "allocations": []}
    snapshots, published = _snapshots(request, company, ledger)
    versions, native = _ledger_versions(snapshots, ledger)
    if query["kind"] == "installed":
        action = _installed_actions(ledger).filter(pk=version, job__reconciliation_details__voucher_id=voucher_id).first()
        captured = versions.filter(voucher_id=voucher_id).values_list("evidence__state", flat=True).first()
        if action is None or not _supplements_capture(action, captured, published):
            raise SyncConflict("This invoice version changed. Refresh the ledger to open the current voucher.")
        readback = _readback(action)
        facts = readback["accounting"]
        return {**document, "category": "sales", "state": "REGULAR" if action.action == REGULARIZED else "OPTIONAL",
                "voucher_type": facts["voucher_type"], "voucher_number": readback["voucher_number"],
                "voucher_date": facts["invoice_date"], "observed_at": action.created_at,
                "invoice_reference": action.job.invoice_number, "currency": "INR", "order_reference": str(action.job.order_id),
                "item_lines": facts["lines"] if facts["representation"] == "INVENTORY" else [],
                "postings": [{"ledger_name": facts["ledger_name"], "debit": facts["total"]},
                             {"ledger_name": facts["sales_ledger"], "credit": facts["subtotal"]},
                             *({"ledger_name": tax["ledger"], "credit": tax["amount"]} for tax in facts["tax_allocations"])],
                "totals": {key: facts[key] for key in ("subtotal", "discount", "total", "tax")},
                "taxes": facts["tax_allocations"]}
    row = versions.select_related("run__snapshot").filter(voucher_id=voucher_id, pk=version).first()
    if row is None:
        if versions.filter(voucher_id=voucher_id).exists():
            raise SyncConflict("This voucher changed. Refresh the ledger to open the current version.")
        raise NotFound()
    evidence = row.evidence
    if evidence["state"] == "OPTIONAL" and _installed_actions(ledger).filter(
        action=REGULARIZED, job__tally_voucher_identifier=row.external_id, created_at__gt=published.snapshot_at,
    ).exists():
        raise SyncConflict("This voucher was regularized. Refresh the ledger to open its current version.")
    postings = evidence["postings"]
    names = _posting_names(company, ledger.connection_id, [evidence])
    safe = actor.role == "ADMIN"
    if actor.role == "AGENT":
        counterparties = {p["ledger_guid"] for p in postings if p["ledger_guid"] != native}
        safe = evidence["party_ledger_guid"] == native and counterparties <= names.keys() and not (
            accounting(TallyLedger.objects.all(), company).alias(native=Lower("external_id")).filter(
                connection_id=ledger.connection_id, native__in=counterparties,
            ).filter(Q(is_customer=True) | Q(customer__isnull=False)).exists()
        )
        if not safe:
            postings = [p for p in postings if p["ledger_guid"] == native]
    eligible_allocations = (evidence["accounting_effect"] == "POSTED" and
                            row.run.snapshot.reconciliation.get("allocation_evidence_held") is False)
    receipt = (_tally_sides(postings)["debit"] if _category(evidence["voucher_type"]) == "receipts"
               and evidence["accounting_effect"] == "POSTED" and postings == evidence["postings"] else None)
    bank_ledger = None
    if receipt is not None:
        debit_keys = {post["ledger_guid"] for post in postings if Decimal(post["amount"]) < 0}
        bank_names = accounting(TallyLedger.objects.all(), company).alias(native=Lower("external_id")).filter(
            native__in=debit_keys, connection_id=ledger.connection_id,
            parent_group__connection_id=ledger.connection_id, parent_group__company=company,
            parent_group__name__in=("Bank Accounts", "Bank OD A/c", "Cash-in-Hand"),
        ).order_by("name").values_list("name", flat=True).distinct()
        bank_ledger = ", ".join(bank_names) or None
    return {**document, **{key: evidence[key] for key in ("voucher_type", "voucher_number", "voucher_date", "state")},
            "accounting_effect": evidence["accounting_effect"],
            "category": _category(evidence["voucher_type"]), "observed_at": row.run.source_snapshot_at,
            "receipt_amount": receipt, "bank_ledger": bank_ledger,
            "currency": evidence.get("base_currency") or (postings[0]["currency"] if postings else None),
            "reference": evidence["reference_number"] if safe else None,
            "item_lines": _voucher_item_lines(evidence) if safe else [],
            "voucher_format": evidence.get("entry_mode") or evidence.get("persisted_view") if safe else None,
            "source_item_detail": safe and "item_lines" in evidence,
            "narration": evidence.get("narration") if safe else None,
            "postings": [{"ledger_name": names.get(post["ledger_guid"], "Ledger unavailable"),
                          "currency": post["currency"] or evidence.get("base_currency"),
                          **(_tally_sides([post]) if evidence["accounting_effect"] == "POSTED" else {})} for post in postings],
            "allocations": [a for post in postings for a in post["allocations"]
                            if eligible_allocations and (actor.role == "ADMIN" or post["ledger_guid"] == native)]}


class CustomerLedgerStatementView(FinancialReports, APIView):
    permission_classes = [IsAuthenticated]

    def get(self, request, ledger_id):
        with _ledger_scope(request, ledger_id) as (company, actor, context, ledger):
            return _statement(request, company, actor, context, ledger)


class CustomerVoucherDocumentView(FinancialReports, APIView):
    permission_classes = [IsAuthenticated]

    def get(self, request, ledger_id, voucher_id):
        with _ledger_scope(request, ledger_id) as (company, actor, context, ledger):
            return Response(_voucher_document(request, company, actor, context, ledger, voucher_id))
