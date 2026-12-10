import os
from copy import deepcopy
from datetime import timedelta
from unittest import mock, skipUnless
from uuid import uuid4

from django.db import connection
from django.test import override_settings
from django.utils import timezone

from apps.business.test_phase_one_cutover import headers
from apps.business.datasets import operating_context
from . import actual_financial as actual
from .contention_rehearsal import commit_while_held
from .financial_capture import FINANCIAL
from .models import TallyFinancialCheckpoint, TallyLedger, TallyOutstandingSnapshot, TallyVoucher, TallyVoucherVersion
from .serializers import ActualLedgerBalanceBatchInput, ActualVoucherBatchInput, OfficialOutstandingBatchInput, SyncStartSerializer
from .services import canonical_hash
from .test_activation import ActivationFixture
from . import test_financial_capture as finance_tests
from .voucher_history import _json


@skipUnless(os.environ.get("STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY"), "requires disposable PostgreSQL")
@override_settings(TALLY_OUTBOUND_WRITES_ENABLED=False, TALLY_TEST_IMPORT_ENABLED=False,
                   TALLY_OPTIONAL_VOUCHER_ENABLED=False, TALLY_LEGACY_SYNC_ENABLED=False,
                   TALLY_INVOICE_WRITES_ENABLED=False, TALLY_LEDGER_WRITES_ENABLED=False)
class ActualFinancialTests(ActivationFixture):
    create_financial_history = False
    connector_post = finance_tests.FinancialCaptureTests.connector_post
    linked_customer = finance_tests.FinancialCaptureTests.linked_customer
    summary = finance_tests.FinancialCaptureTests.summary

    def setUp(self):
        super().setUp()
        self.first.refresh_from_db()
        self.company = str(self.first.dataset_observed_guid)
        self.ledger.external_id = self.company + "-00000001"
        self.ledger.save(update_fields=["external_id"])
        self.counter = TallyLedger.objects.create(company=self.brand, connection=self.first, name="Counter",
            external_id=self.company + "-00000002")
        self.scope = {
            "database": connection.settings_dict["NAME"], "connection": self.first.pk,
            "company_guid": self.company, "agent": self.first.agent.pk, "dataset": self.a.pk,
            "workspace_revision": operating_context(self.brand.pk).provenance, "epoch": str(uuid4()),
        }
        self.clock = timezone.now() - timedelta(minutes=5)

    def prepare(self, kind, records, *, movement_currency=None):
        self.clock += timedelta(seconds=1)
        history = kind == actual.HISTORY
        capture = {
            "protocol": actual.PROTOCOL, "company_guid": self.company, "capture_type": kind,
            "transport": "XML", "completeness": "COMPLETE", "accounting_date": "2026-11-01",
            "envelope_sha256": canonical_hash(records),
        }
        if history or kind == actual.LEDGER_BALANCE:
            capture.update(period_start="2026-04-01", period_end="2026-11-01")
        if kind == actual.LEDGER_BALANCE:
            capture["base_currency"] = "INR"
        if movement_currency:
            capture.update(voucher_scope=actual.POSTED_MOVEMENTS, base_currency=movement_currency)
        body = {
            "tally_company_identifier": self.company, "sync_id": str(uuid4()), "source_snapshot_at": self.clock.isoformat(),
            "expected_batches": int(not history), "total_ledger_count": len(records) if not history else 0,
            "expected_voucher_batches": int(history), "total_voucher_count": len(records) if history else 0,
            FINANCIAL: capture,
        }
        batch = {"batch_index": 0, "company_guid": self.company, "envelope_sha256": capture["envelope_sha256"],
                 "vouchers" if history else "rows": records}
        batch_types = {actual.HISTORY: ActualVoucherBatchInput, actual.OUTSTANDING: OfficialOutstandingBatchInput,
                       actual.LEDGER_BALANCE: ActualLedgerBalanceBatchInput}
        serializer = batch_types[kind](data=batch)
        serializer.is_valid(raise_exception=True)
        start = SyncStartSerializer(data=body)
        start.is_valid(raise_exception=True)
        approved = start.validated_data
        expected = (actual.voucher_batch if history else actual.ledger_batch)(serializer.validated_data)
        scope = {**self.scope, "financial_approvals": {capture.get("voucher_scope", kind): {
            "reference_sha256": "a" * 64, "batch_sha256": [canonical_hash(expected)],
            "manifest": _json({"capture": approved[FINANCIAL], "sync_id": approved["sync_id"],
                "source_snapshot_at": approved["source_snapshot_at"], "ledger_batches": approved["expected_batches"],
                "ledger_count": approved["total_ledger_count"], "voucher_batches": approved["expected_voucher_batches"],
                "voucher_count": approved["total_voucher_count"]}),
        }}}
        return scope, body, batch, f"/api/tally/sync/{body['sync_id']}"

    def voucher_row(self):
        allocation = {"bill_id": "77", "bill_reference": "shared", "bill_type": "Agst Ref",
                      "bill_date": "2026-09-01", "amount": "-5.00", "currency": "INR"}
        debit = {"ledger_guid": self.ledger.external_id, "amount": "-10.00", "currency": "INR",
                 "is_deemed_positive": False, "allocations": [allocation, deepcopy(allocation)]}
        credit = {"ledger_guid": self.counter.external_id, "amount": "20.00", "currency": "INR",
                  "is_deemed_positive": True, "allocations": []}
        return {"voucher_guid": self.company + "-000001ab", "master_id": 31, "alter_id": 73,
                "voucher_date": "2026-09-01", "voucher_type": "Journal", "voucher_number": "duplicate-number",
                "reference_number": "", "party_ledger_guid": self.ledger.external_id, "state": "REGULAR",
                "accounting_effect": "POSTED", "postings": [debit, deepcopy(debit), credit]}

    def test_customer_statement_export_and_voucher_documents(self):
        from apps.business.datasets import commercial_operation

        rows = []
        for index in range(61):
            row = self.voucher_row()
            row.update(voucher_guid=f"{self.company}-{0x1000 + index:08x}", master_id=100 + index)
            row["voucher_type"] = "Receipt" if index < 2 else "Journal"
            rows.append(row)
        cancelled = {**self.voucher_row(), "state": "CANCELLED", "accounting_effect": "NON_ACCOUNTING", "postings": []}
        rows.append(cancelled)
        for row in rows:
            for post in row["postings"]:
                post["currency"] = None
                for allocation in post["allocations"]:
                    allocation["currency"] = None
        for kind, values, currency in (
            (actual.HISTORY, rows, "INR"),
            (actual.LEDGER_BALANCE, [
                {"ledger_guid": self.ledger.external_id, "amount": "-1245.00",
                 "opening_balance": "-25.00", "closing_basis": "REPORTED"},
                {"ledger_guid": self.counter.external_id, "amount": "1245.00",
                 "opening_balance": "25.00", "closing_basis": "REPORTED"},
            ], None),
        ):
            scope, body, batch, url = self.prepare(kind, values, movement_currency=currency)
            with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
                self.start_batch(body, batch, url, history=kind == actual.HISTORY)
                finalized = self.connector_post(url + "/finalize/")
                self.assertEqual(finalized.status_code, 200, finalized.data)
        api = self.admin_api()
        request_headers = headers(self.brand)
        path = f"/api/tally/ledgers/{self.ledger.pk}/statement/"
        first = api.get(path, {"page_size": 10}, **request_headers)
        self.assertEqual(first.status_code, 200, first.data)
        body = first.data
        self.assertTrue(body["complete"])
        self.assertEqual((body["count"], len(body["results"])), (62, 10))
        self.assertEqual(body["summary"]["opening"], "-25.00")
        self.assertEqual(body["summary"]["closing"], "-1245.00")
        self.assertEqual(body["summary"]["debit"], "1220.00")
        self.assertIsNone(body["summary"]["outstanding"])
        self.assertIsNotNone(body["next"])
        second = api.get(path, {"page": 2, "page_size": 10, "version": body["version"]}, **request_headers)
        self.assertEqual(second.status_code, 200, second.data)
        self.assertTrue({x["id"] for x in body["results"]}.isdisjoint(x["id"] for x in second.data["results"]))
        self.assertEqual(api.get(path, {"version": "old", "export": "statement"}, **request_headers).status_code, 409)
        filtered = api.get(path, {"category": "receipts", "search": "duplicate"}, **request_headers)
        self.assertEqual(filtered.data["count"], 2)
        export = api.get(path, {"category": "receipts", "page_size": 10,
                                "version": filtered.data["version"], "export": "statement"}, **request_headers)
        self.assertEqual(len(export.data["results"]), 62)
        self.assertIsNone(next(x for x in export.data["results"] if x["state"] == "CANCELLED").get("debit"))
        self.assertEqual(export["Cache-Control"], "private, no-store")
        partial = api.get(path, {"from": "2026-09-01", "to": "2026-11-30"}, **request_headers)
        self.assertFalse(partial.data["complete"])
        self.assertIsNone(partial.data["summary"]["debit"])
        denied_export = api.get(path, {"from": "2026-09-01", "to": "2026-11-30", "export": "statement",
                                       "version": partial.data["version"]}, **request_headers)
        self.assertEqual(denied_export.status_code, 400)
        agent = self.admin_api(self.agent.user)
        assigned = {"customer": self.customer.pk}
        self.assertEqual(agent.get(path, assigned, **request_headers).status_code, 200)
        self.assertEqual(agent.get(path, **request_headers).status_code, 404)
        other, other_ledger = self.linked_customer("Unassigned customer")
        other.tally_ancestry = []
        other.save(update_fields=["tally_ancestry"])
        self.assertEqual(agent.get(f"/api/tally/ledgers/{other_ledger.pk}/statement/",
                                   {"customer": other.pk}, **request_headers).status_code, 404)
        for row in filtered.data["results"]:
            document = f"/api/tally/ledgers/{self.ledger.pk}/vouchers/{row['id']}/"
            args = {**assigned, "version": row["version"], "kind": row["kind"]}
            detail = agent.get(document, args, **request_headers)
            self.assertEqual(detail.status_code, 200, detail.data)
            self.assertEqual(detail.data["voucher_number"], "duplicate-number")
            self.assertEqual(detail.data["receipt_amount"], "20.00")
            self.assertEqual(detail.data["allocations"], [])
            self.assertEqual(detail.data["item_lines"], [])
            self.assertEqual(agent.get(document, {**args, "version": 999999}, **request_headers).status_code, 409)
            self.assertEqual(agent.get(f"/api/tally/ledgers/{other_ledger.pk}/vouchers/{row['id']}/",
                                       {**args, "customer": other.pk}, **request_headers).status_code, 404)

        self.counter.is_customer = True
        self.counter.save(update_fields=["is_customer"])
        protected = agent.get(document, args, **request_headers)
        self.assertEqual(protected.status_code, 200, protected.data)
        self.assertIsNone(protected.data["receipt_amount"])
        self.assertTrue(all(p["ledger_name"] == self.ledger.name for p in protected.data["postings"]))

        def hold_publication(signal):
            with commercial_operation(self.brand.pk, lane="accounting"):
                signal()

        def full_export():
            return self.admin_api().get(path, {"export": "statement", "version": body["version"]}, **request_headers)

        _, concurrent = commit_while_held("complete ledger export during financial publication", hold_publication,
                                         full_export, report=True)
        self.assertEqual(concurrent.status_code, 200, concurrent.data)
        self.assertEqual(len(concurrent.data["results"]), 62)

    def start_batch(self, body, batch, url, *, history=True):
        started = self.connector_post("/api/tally/sync/start/", body)
        self.assertEqual(started.status_code, 201, started.data)
        staged = self.connector_post(url + ("/vouchers/" if history else "/ledgers/"), batch)
        self.assertEqual(staged.status_code, 200, staged.data)

    def test_complete_compound_version_replacement_replay_and_conflict(self):
        row = self.voucher_row()
        scope, body, batch, url = self.prepare(actual.HISTORY, [row])
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=self.scope):
            self.assertEqual(self.connector_post("/api/tally/sync/start/", body).status_code, 403)
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            initial = self.connector_post("/api/tally/sync/start/", body)
            self.assertEqual(initial.status_code, 201, initial.data)
            self.assertGreaterEqual(self.connector_post(url + "/finalize/").status_code, 400)
            self.assertFalse(TallyFinancialCheckpoint.objects.exists())
            staged = self.connector_post(url + "/vouchers/", batch)
            self.assertEqual(staged.status_code, 200, staged.data)
            flipped = deepcopy(batch)
            flipped["vouchers"][0]["postings"].reverse()
            self.assertTrue(self.connector_post(url + "/vouchers/", flipped).data["duplicate"])
            finalized = self.connector_post(url + "/finalize/")
            self.assertEqual(finalized.status_code, 200, finalized.data)
            self.assertEqual(self.connector_post("/api/tally/sync/start/", body).status_code, 200)
            self.assertTrue(self.connector_post(url + "/vouchers/", flipped).data["duplicate"])
        retained = TallyVoucherVersion.objects.get()
        original = deepcopy(retained.evidence)
        self.assertEqual(original["source_epoch"], self.scope["epoch"])
        self.assertEqual(len(original["postings"]), 3)
        self.assertEqual(sum(len(p["allocations"]) for p in original["postings"]), 4)
        self.assertTrue(all("posting_guid" not in p for p in original["postings"]))
        voucher = TallyVoucher.objects.get()
        cp_before = TallyFinancialCheckpoint.objects.get().publication_id

        modified = deepcopy(row)
        modified["postings"].pop(0)
        modified["postings"][1]["amount"] = "10.00"
        modified["postings"][0]["allocations"].pop()
        scope, body, batch, url = self.prepare(actual.HISTORY, [modified])
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(body, batch, url)
            self.assertEqual(self.connector_post(url + "/finalize/").status_code, 409)
        self.assertEqual(TallyFinancialCheckpoint.objects.get().publication_id, cp_before)
        self.assertEqual(TallyVoucher.objects.get().sync_run_id, cp_before)
        self.assertEqual(TallyOutstandingSnapshot.objects.filter(status="COMPLETE").count(), 1)

        modified["alter_id"] += 1
        scope, body, batch, url = self.prepare(actual.HISTORY, [modified])
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(body, batch, url)
            publication, order = commit_while_held("actual-profile fixture and administrator order",
                lambda: self.connector_post(url + "/finalize/"), lambda: self.admin_api().post(
                    "/api/orders/", {"customer": self.customer.pk, "agent": self.agent.pk},
                    format="json", **headers(self.brand)))
            self.assertEqual(publication.status_code, 200, publication.data)
            self.assertEqual(order.status_code, 201, order.data)
        voucher.refresh_from_db()
        self.assertEqual(voucher.external_id, row["voucher_guid"])
        self.assertEqual(voucher.alter_id, modified["alter_id"])
        self.assertEqual(TallyFinancialCheckpoint.objects.get().publication_id, voucher.sync_run_id)
        self.assertEqual(TallyVoucherVersion.objects.get(pk=retained.pk).evidence, original)
        active = voucher.sync_run.voucher_versions.get()
        self.assertEqual(len(active.evidence["postings"]), 2)
        self.assertEqual(sum(len(p["allocations"]) for p in active.evidence["postings"]), 1)

        scope, body, batch, url = self.prepare(actual.HISTORY, [modified])
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(body, batch, url)
            self.assertEqual(self.connector_post(url + "/finalize/").status_code, 200)
        self.assertEqual(TallyVoucher.objects.count(), 1)
        self.assertEqual(TallyVoucherVersion.objects.filter(disposition="VERIFIED").count(), 2)
        self.assertEqual(TallyVoucherVersion.objects.get(disposition="REPLAY").evidence, {"replays_version": active.pk})

    def test_movement_scope_preserves_allocations_and_requires_exact_enrichment(self):
        whole = self.voucher_row()
        movement = deepcopy(whole)
        for post in movement["postings"]:
            post["currency"] = None
            for allocation in post["allocations"]:
                allocation["currency"] = None
        whole_scope, _, _, _ = self.prepare(actual.HISTORY, [whole])
        scope, body, batch, url = self.prepare(actual.HISTORY, [movement], movement_currency="INR")
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=whole_scope):
            self.assertEqual(self.connector_post("/api/tally/sync/start/", body).status_code, 403)
        mixed = deepcopy(movement)
        mixed["postings"][0]["currency"] = "USD"
        rejected_scope, rejected_start, rejected_batch, rejected_url = self.prepare(actual.HISTORY, [mixed], movement_currency="INR")
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=rejected_scope):
            self.assertEqual(self.connector_post("/api/tally/sync/start/", rejected_start).status_code, 201)
            self.assertEqual(self.connector_post(rejected_url + "/vouchers/", rejected_batch).status_code, 400)
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(body, batch, url)
            self.assertFalse(TallyFinancialCheckpoint.objects.exists())
            self.assertEqual(self.connector_post(url + "/finalize/").status_code, 200)
            self.assertEqual(self.connector_post(url + "/finalize/").status_code, 200)
            self.assertTrue(self.connector_post(url + "/vouchers/", batch).data["duplicate"])
        self.assertEqual(TallyVoucher.objects.count(), 1)
        checkpoint = TallyFinancialCheckpoint.objects.get()
        original = TallyVoucherVersion.objects.get(disposition="VERIFIED")
        self.assertEqual(checkpoint.cursor, 0)
        self.assertEqual(checkpoint.publication_id, original.run_id)
        self.assertTrue(original.run.snapshot.reconciliation["allocation_evidence_held"])
        self.assertEqual(sum(len(p["allocations"]) for p in original.evidence["postings"]), 4)

        admin = self.admin_api()
        params = {"part": "vouchers", "from": "2026-09-01", "to": "2026-09-01"}
        posted_urls = [f"/api/tally/ledgers/{ledger.pk}/" for ledger in (self.ledger, self.counter)]
        for path, sides in zip(posted_urls, (("20.00", "0.00"), ("0.00", "20.00"))):
            response = admin.get(path, params, **headers(self.brand))
            self.assertEqual(response.status_code, 200, response.data)
            row, = response.data["results"]
            self.assertEqual((row["debit"], row["credit"]), sides)
            self.assertEqual((row["id"], row["version"], row["currency"]), (original.voucher_id, original.pk, "INR"))
            self.assertEqual(response.data["source"]["period_start"], "2026-04-01")
        self.assertEqual(admin.get(posted_urls[0], {**params, "capture": "stale"}, **headers(self.brand)).status_code, 409)
        self.assertEqual(admin.get(posted_urls[0], {**params, "customer": self.customer.pk + 1}, **headers(self.brand)).status_code, 404)
        self.assertEqual(admin.get(posted_urls[0], {**params, "from": "2026-01-01"}, **headers(self.brand)).status_code, 400)
        detail_path = f"/api/tally/vouchers/{original.voucher_id}/"
        posted = admin.get(detail_path, {"part": "postings", "version": original.pk}, **headers(self.brand))
        self.assertEqual(posted.status_code, 200, posted.data)
        self.assertCountEqual([(p["debit"], p["credit"]) for p in posted.data["postings"]],
                              [("10.00", "0.00"), ("10.00", "0.00"), ("0.00", "20.00")])
        self.assertIn(self.counter.name, [p["ledger_name"] for p in posted.data["postings"]])
        self.assertFalse(any("allocations" in p for p in posted.data["postings"]))
        self.assertEqual(self.admin_api(self.agent.user).get(detail_path, {"part": "postings", "version": original.pk},
                                                               **headers(self.brand)).status_code, 403)

        report_url = f"/api/tally/customers/{self.customer.pk}/outstanding/"
        detail = {"report": "financial", "part": "vouchers", "id": whole["voucher_guid"]}
        for api in (self.admin_api(), self.admin_api(self.agent.user)):
            response = api.get(report_url, detail, **headers(self.brand))
            self.assertEqual(response.status_code, 200, response.data)
            row, = response.data["results"]
            self.assertEqual((row["currency"], row["customer_posting_amount"]), ("INR", "-20.00"))
            self.assertEqual(row["allocations"], [])
            self.assertNotIn("allocation_observations", row)
            bills = api.get(report_url, {"report": "financial", "part": "bills"}, **headers(self.brand))
            self.assertEqual((bills.data["count"], bills.data["coverage"]), (0, "UNAVAILABLE"))
        unassigned, _ = self.linked_customer("Unassigned movement customer")
        denied = self.admin_api(self.agent.user).get(f"/api/tally/customers/{unassigned.pk}/outstanding/", detail, **headers(self.brand))
        self.assertEqual(denied.status_code, 404)

        changed = deepcopy(whole)
        changed["postings"][0]["amount"] = "-11.00"
        changed["postings"][2]["amount"] = "21.00"
        scope, body, batch, url = self.prepare(actual.HISTORY, [changed])
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(body, batch, url)
            self.assertEqual(self.connector_post(url + "/finalize/").status_code, 409)
        self.assertEqual(TallyFinancialCheckpoint.objects.get().publication_id, original.run_id)
        scope, body, batch, url = self.prepare(actual.HISTORY, [whole])
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(body, batch, url)
            finalized = self.connector_post(url + "/finalize/")
            self.assertEqual(finalized.status_code, 200, finalized.data)
        self.assertEqual(TallyVoucher.objects.count(), 1)
        checkpoint.refresh_from_db()
        self.assertEqual(checkpoint.baseline_id, original.run_id)
        self.assertNotEqual(checkpoint.publication_id, original.run_id)
        self.assertFalse(checkpoint.publication.snapshot.reconciliation["allocation_evidence_held"])
        original.refresh_from_db()
        self.assertIn("base_currency", original.evidence)
        self.assertEqual(original.run.snapshot.status, "SUPERSEDED")
        enriched = self.admin_api(self.agent.user).get(report_url, detail, **headers(self.brand)).data["results"]
        self.assertEqual(len(enriched), 1)
        self.assertEqual(enriched[0]["allocation_coverage"], "QUALIFIED_HISTORY")
        self.assertEqual(len(enriched[0]["allocation_observations"]), 4)
        scope, body, batch, url = self.prepare(actual.HISTORY, [movement], movement_currency="INR")
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(body, batch, url)
            self.assertEqual(self.connector_post(url + "/finalize/").status_code, 409)
        self.assertEqual(TallyFinancialCheckpoint.objects.get().publication_id, checkpoint.publication_id)

    def test_all_ledger_balance_preserves_zero_without_claiming_official_outstanding(self):
        zero = {"ledger_guid": self.ledger.external_id, "closing_basis": "RECONCILED_ZERO",
                "amount": "0.00", "opening_balance": "-25.00"}
        other = {"ledger_guid": self.counter.external_id, "closing_basis": "REPORTED", "amount": "25.00"}
        scope, body, batch, url = self.prepare(actual.LEDGER_BALANCE, [zero])
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(body, batch, url, history=False)
            self.assertEqual(self.connector_post(url + "/finalize/").status_code, 409)
        scope, body, batch, url = self.prepare(actual.LEDGER_BALANCE, [zero, other])
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=self.scope):
            self.assertEqual(self.connector_post("/api/tally/sync/start/", body).status_code, 403)
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(body, batch, url, history=False)
            result = self.connector_post(url + "/finalize/")
            self.assertEqual(result.status_code, 200, result.data)
            self.assertTrue(self.connector_post(url + "/ledgers/", batch).data["duplicate"])
        snapshot = TallyOutstandingSnapshot.objects.get(status="COMPLETE")
        self.assertEqual(snapshot.customer_outstandings.count(), 2)
        self.assertIsNone(snapshot.customer_outstandings.get(ledger=self.counter).customer)
        self.assertEqual(snapshot.bills.count(), 0)
        self.assertFalse(TallyFinancialCheckpoint.objects.exists())
        for api in (self.admin_api(), self.admin_api(self.agent.user)):
            report = api.get(f"/api/tally/customers/{self.customer.pk}/outstanding/", {"report": "financial"},
                             **headers(self.brand))
            self.assertEqual(report.status_code, 200, report.data)
            balance, = report.data["ledger_balance"]
            self.assertEqual((balance["closing_amount"], balance["currency"], balance["closing_basis"]),
                             ("0.00", "INR", "RECONCILED_ZERO"))
            self.assertEqual(balance["opening"]["amount"], "-25.00")
            self.assertEqual(balance["source"]["accounting_as_of"], "2026-11-01")
            self.assertEqual(report.data["coverage"]["outstanding_scope"], "UNAVAILABLE")
            bills = api.get(f"/api/tally/customers/{self.customer.pk}/outstanding/",
                            {"report": "financial", "part": "bills"}, **headers(self.brand))
            self.assertEqual(bills.data["availability"], "UNAVAILABLE")
            self.assertNotIn("verified_zero_bills", bills.data)

    def test_official_outstanding_requires_complete_ledger_census_and_separate_approval(self):
        other, second = self.linked_customer("Explicit zero buyer")
        second.external_id = self.company + "-00000003"
        second.save(update_fields=["external_id"])
        row = {"ledger_guid": self.ledger.external_id, "currency": "INR", "receivable": "75.00", "credit": "10.00",
               "bills": [{"bill_reference": "B-1", "bill_date": "2026-03-31", "due_date": "2026-10-15",
                          "side": "RECEIVABLE", "amount": "75.00"},
                         {"bill_reference": "OFFSET", "bill_date": "2026-10-01", "due_date": None,
                          "side": "CREDIT", "amount": "10.00"}]}
        scope, body, batch, url = self.prepare(actual.OUTSTANDING, [row])
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(body, batch, url, history=False)
            self.assertEqual(self.connector_post(url + "/finalize/").status_code, 409)
        self.assertEqual(self.summary()["availability"], "UNAVAILABLE")
        zero = {"ledger_guid": second.external_id, "currency": "INR", "receivable": "0.00", "credit": "0.00", "bills": []}
        scope, body, batch, url = self.prepare(actual.OUTSTANDING, [row, zero])
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(body, batch, url, history=False)
            publication, order = commit_while_held("official-outstanding fixture and agent order",
                lambda: self.connector_post(url + "/finalize/"), lambda: self.admin_api(self.agent.user).post(
                    "/api/orders/", {"customer": self.customer.pk}, format="json", **headers(self.brand)))
            self.assertEqual(publication.status_code, 200, publication.data)
            self.assertEqual(order.status_code, 201, order.data)
            self.assertTrue(self.connector_post(url + "/ledgers/", batch).data["duplicate"])
        self.assertEqual(self.summary()["total_receivable"], "75.00")
        self.assertEqual(self.summary()["total_credit"], "10.00")
        admin = self.admin_api().get(f"/api/tally/customers/{other.pk}/outstanding/", **headers(self.brand))
        self.assertEqual(admin.data["receivable_amount"], "0.00")
        empty_bills = self.admin_api().get(f"/api/tally/customers/{other.pk}/outstanding/",
            {"report": "financial", "part": "bills"}, **headers(self.brand))
        self.assertEqual(empty_bills.status_code, 200, empty_bills.data)
        self.assertEqual((empty_bills.data["availability"], empty_bills.data["coverage"], empty_bills.data["results"]),
                         ("VERIFIED", "COMPLETE", []))
        self.assertEqual(empty_bills.data["verified_zero_bills"]["accounting_as_of"], "2026-11-01")
        agent = self.admin_api(self.agent.user).get(f"/api/tally/customers/{self.customer.pk}/outstanding/",
                                                   **headers(self.brand))
        self.assertEqual(agent.status_code, 200, agent.data)
        self.assertEqual(agent.data["receivable_amount"], "75.00")
        bills = self.admin_api(self.agent.user).get(f"/api/tally/customers/{self.customer.pk}/outstanding/",
            {"report": "financial", "part": "bills"}, **headers(self.brand))
        self.assertEqual(bills.status_code, 200, bills.data)
        by_side = {row["status"]: row for row in bills.data["results"]}
        self.assertEqual(set(by_side), {"PENDING", "CREDIT"})
        self.assertEqual(by_side["PENDING"]["aging_status"], "OVERDUE")
        self.assertEqual(by_side["PENDING"]["bill_date"], "2026-03-31")
        self.assertEqual(by_side["PENDING"]["as_of"], "2026-11-01")
        self.assertIsNone(by_side["PENDING"]["bill_guid"])
        self.assertTrue(by_side["PENDING"]["snapshot_row_id"])
        self.assertFalse(TallyFinancialCheckpoint.objects.exists())
        snapshot = TallyOutstandingSnapshot.objects.get(status="COMPLETE")
        self.assertEqual(snapshot.bills.count(), 2)
        self.assertTrue(all("snapshot_row_id" in bill.source_evidence for bill in snapshot.bills.all()))
        self.assertTrue(all("bill_guid" not in bill.source_evidence for bill in snapshot.bills.all()))
