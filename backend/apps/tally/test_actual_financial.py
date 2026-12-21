import os
import json
from copy import deepcopy
from datetime import date, datetime, timedelta
from decimal import Decimal
from gzip import decompress
from types import SimpleNamespace
from time import perf_counter
from unittest import mock, skipUnless
from uuid import UUID, uuid4

from django.db import connection, transaction
from django.test import SimpleTestCase, override_settings
from django.test.utils import CaptureQueriesContext
from django.utils import timezone

from apps.business.test_phase_one_cutover import headers
from apps.business.datasets import advance_workspace_revision, operating_context
from . import actual_financial as actual, routine_financial, scheduling
from .contention_rehearsal import commit_while_held
from .financial_capture import FINANCIAL
from .models import (
    TallyFinancialCheckpoint, TallyInvoiceSyncJob, TallyLedger, TallyMasterCheckpoint, TallyOutstandingSnapshot,
    TallySyncRequest, TallySyncRun, TallyVoucher, TallyVoucherType, TallyVoucherVersion,
)
from .serializers import (
    ActualLedgerBalanceBatchInput, ActualVoucherBatchInput,
    InitialMovementBalanceBatchInput, OfficialOutstandingBatchInput, SyncStartSerializer,
)
from .services import SyncConflict, canonical_hash, finalize_sync, start_sync
from .test_activation import ActivationFixture
from . import test_financial_capture as finance_tests
from .voucher_history import _json


class NativeSettlementEvidenceTests(SimpleTestCase):
    def test_paged_census_counts_and_hashes_the_same_rows_in_one_pass(self):
        rows = [
            ("fixture-1", 1, 7, "2026-12-01", "Receipt", "REGULAR"),
            ("fixture-2", 2, 8, "2026-12-01", "Sales", "OPTIONAL"),
        ]
        scope = mock.Mock()
        projected = scope.values_list.return_value
        projected.iterator.return_value = iter(rows)
        self.assertEqual(actual._paged_movement_census(scope), (2, canonical_hash(rows)))
        projected.iterator.assert_called_once_with(chunk_size=500)
        scope.count.assert_not_called()

    def test_financial_basis_compression_preserves_the_authenticated_payload(self):
        from rest_framework.renderers import JSONRenderer
        from . import fleet_views

        state = SimpleNamespace(installations={"owner": {}})
        data = {"basis": {"Retained": [{"voucher_guid": str(uuid4()), "postings": ["10.00", "-10.00"]}] * 100}}
        with (mock.patch.object(fleet_views, "operational_connections"),
              mock.patch.object(fleet_views.company_onboarding, "governed", return_value=True),
              mock.patch.object(fleet_views.fleet, "state_for", return_value=state),
              mock.patch.object(fleet_views.fleet, "authenticate", return_value="owner") as authenticate,
              mock.patch.object(routine_financial, "connector_action", return_value=data) as action):
            for name, encoding in (("routine_finance_prepare", "gzip"), ("routine_finance_basis", ""),
                                   ("routine_finance_submit", "gzip")):
                request = SimpleNamespace(data={"action": name}, META={"HTTP_ACCEPT_ENCODING": encoding},
                                          auth=SimpleNamespace(company=SimpleNamespace(pk=1), connection_id=2))
                response = fleet_views.ConnectorFleetView().post(request)
                authenticate.assert_called_with(state, request.auth, request)
                action.assert_called_with(state, "owner", request)
                response.accepted_renderer = JSONRenderer()
                response.accepted_media_type = "application/json"
                response.renderer_context = {}
                response.render()
                self.assertEqual(response["Cache-Control"], "private, no-store")
                if name == "routine_finance_prepare":
                    self.assertEqual(response["Content-Encoding"], "gzip")
                    self.assertEqual(json.loads(decompress(response.content)), data)
                else:
                    self.assertNotIn("Content-Encoding", response)
                    self.assertEqual(json.loads(response.content), data)

    def test_no_change_receipt_finishes_the_window_and_replays_only_at_the_same_checkpoint(self):
        from rest_framework.exceptions import PermissionDenied
        from . import fleet

        authority = SimpleNamespace(pk=7)
        checkpoint = SimpleNamespace(publication_id=11)
        terminal = SimpleNamespace(scheduling={}, save=mock.Mock())
        intent = {"authority": authority.pk, "started_at": timezone.now().isoformat()}
        window = {routine_financial.CONNECTED: True, "verification_intent": intent}
        state = SimpleNamespace(connection=object(), connection_id=3, installations={"installation": {"window": window}},
                                pause={}, save=mock.Mock())
        scope = {"manual_customer_refresh": {"installation": "installation"}}
        envelope = {"observation": {"to": "2026-12-14"}}
        submit = SimpleNamespace(data={"action": "routine_finance_submit", "envelope": envelope,
                                       "finish_no_change": True}, auth=object())
        with mock.patch.object(actual, "require_actual", return_value=scope), mock.patch.object(
            fleet, "published_window", return_value=terminal,
        ), mock.patch.object(fleet, "require_window"), mock.patch.object(
            routine_financial, "company_authority", return_value=authority,
        ), mock.patch.object(routine_financial, "_checkpoint", return_value=checkpoint), mock.patch.object(
            routine_financial, "connected_plan", return_value={
                "no_change": True, "publication_id": 11, "future_vouchers": [{"voucher_date": "2026-12-15"}]},
        ) as verify:
            for _ in range(2):
                self.assertEqual(routine_financial.connector_action(state, "installation", submit),
                                 {"accepted": True, "no_change": True})
            verify.assert_called_once()
            terminal.save.assert_called_once_with(update_fields=["scheduling"])
            self.assertEqual(terminal.scheduling["financial_retry"], {"publication": 11, "eligible_on": "2026-12-15"})
            self.assertEqual(window["verified_financial_through"], "2026-12-14")
            self.assertTrue(intent["finished"])
            checkpoint.publication_id = 12
            with self.assertRaises(PermissionDenied):
                routine_financial.connector_action(state, "installation", submit)

    def test_connected_submission_returns_its_sealed_plan_in_one_request(self):
        from . import fleet

        authority = SimpleNamespace(pk=7)
        terminal = SimpleNamespace(pk=5)
        intent = {"authority": authority.pk, "started_at": timezone.now().isoformat(), "sync_id": str(uuid4())}
        window = {routine_financial.CONNECTED: True, "verification_intent": intent}
        state = SimpleNamespace(connection=object(), connection_id=3, installations={"installation": {"window": window}},
                                pause={}, save=mock.Mock())
        scope = {"manual_customer_refresh": {"installation": "installation"}}
        plan = {"start": {"sync_id": intent["sync_id"]}, "batches": [], "voucher_types": ["Sales"],
                "authority": authority.pk, "approval": {}, "attestation_sha256": "b" * 64}
        envelope = {"observation": {"ChangedVoucherCount": 1}}
        submit = SimpleNamespace(data={"action": "routine_finance_submit", "envelope": envelope,
                                       "finish_no_change": True, "return_plan": True}, auth=object())
        with mock.patch.object(actual, "require_actual", return_value=scope), mock.patch.object(
            fleet, "published_window", return_value=terminal,
        ), mock.patch.object(fleet, "require_window"), mock.patch.object(
            routine_financial, "company_authority", return_value=authority,
        ), mock.patch.object(routine_financial, "_checkpoint", return_value=object()), mock.patch.object(
            routine_financial, "connected_plan", return_value=plan,
        ) as verify:
            first = routine_financial.connector_action(state, "installation", submit)
            self.assertEqual(first, {"accepted": True, "plan": {key: plan[key] for key in ("start", "batches", "voucher_types")}})
            self.assertEqual(window[routine_financial.SLOT], routine_financial.assignment(plan))
            self.assertTrue(intent["finished"])
            self.assertEqual(routine_financial.connector_action(state, "installation", submit), {"accepted": True})
            verify.assert_called_once()

    def test_verified_settlements_distinguish_zero_net_from_zero_pending(self):
        from .ledger_outstandings import inactive_ledgers

        def version(day, ledger, kind, bill_id, amount, bill_date="2026-05-01"):
            return ("VERIFIED", {"voucher_date": day, "accounting_effect": "POSTED", "postings": [{"ledger_guid": ledger,
                "currency": "INR", "amount": amount, "allocations": [{"bill_id": bill_id, "bill_date": bill_date,
                    "bill_type": kind, "amount": amount, "currency": "INR"}]}]})

        rows = [
            version("2026-05-01", "fully-settled", "New Ref", "12", "-100.00"),
            version("2026-05-02", "fully-settled", "Agst Ref", "12", "40.00"),
            version("2026-05-03", "fully-settled", "Agst Ref", "12", "60.00"),
            version("2026-05-01", "offsetting", "New Ref", "1", "-100.00"),
            version("2026-05-01", "offsetting", "Advance", "2", "100.00"),
            version("2026-05-14", "carried-forward", "Agst Ref", "3", "100.00", "2026-03-14"),
            version("2026-05-01", "on-account", "New Ref", "4", "-100.00"),
            version("2026-05-02", "on-account", "On Account", "4", "100.00"),
            version("2026-05-01", "no-native-key", "New Ref", "", "50.00"),
        ]
        candidates = {row["postings"][0]["ledger_guid"] for _, row in rows} | {"new-inactive"}
        settled = {}
        inactive = inactive_ledgers(iter(rows), len(rows), "2026-04-01", "2026-12-14", candidates,
                                    settled=settled, currency="INR")
        self.assertEqual(inactive, {"new-inactive"})
        self.assertEqual(settled, {"fully-settled": ("2026-05-03", [])})
        settled.clear()
        self.assertEqual(inactive_ledgers(iter(rows), len(rows) + 1, "2026-04-01", "2026-12-14", candidates,
                                         settled=settled, currency="INR"), set())
        self.assertEqual(settled, {})

        reversed_rows = [
            version("2026-05-01", "reversed", "New Ref", "9", "-100.00"),
            version("2026-05-02", "reversed", "Agst Ref", "9", "110.00"),
            version("2026-05-03", "reversed", "Agst Ref", "9", "-10.00"),
        ]
        inactive_ledgers(iter(reversed_rows), len(reversed_rows), "2026-04-01", "2026-12-14", {"reversed"},
                         settled=settled, currency="INR")
        self.assertEqual(settled, {})
        cleared = {}
        inactive_ledgers(iter(reversed_rows), len(reversed_rows), "2026-04-01", "2026-12-14", {"reversed"},
                         settled=settled, currency="INR", cleared_bill_candidates=cleared)
        self.assertEqual((settled, cleared), ({"reversed": ("2026-05-03", [])}, {"reversed": ["9"]}))

    def test_outstanding_dependencies_follow_only_changed_posting_ledgers(self):
        from .ledger_outstandings import voucher_dependencies

        party = {"ledger_guid": "first", "amount": "50.00", "currency": "INR", "allocations": [{"bill_id": "1"}]}
        bank = {"ledger_guid": "bank", "amount": "-50.00", "currency": "INR", "allocations": []}
        original = {"accounting_effect": "POSTED", "voucher_date": "2026-11-01", "postings": [party, bank]}
        moved = {**original, "postings": [bank, {**party, "ledger_guid": "second"}]}
        self.assertEqual(voucher_dependencies(original, moved), {"first", "second"})
        self.assertEqual(voucher_dependencies(original, {**original, "postings": [bank, party]}), set())
        changed_bill = {**original, "postings": [bank, {**party, "allocations": [{"bill_id": "2"}]}]}
        self.assertEqual(voucher_dependencies(original, changed_bill), {"first"})
        self.assertEqual(voucher_dependencies(original, {**original, "voucher_date": "2026-10-30"}), {"first", "bank"})
        for state in ("OPTIONAL", "CANCELLED", "DELETED"):
            terminal = {"state": state, "voucher_date": original["voucher_date"], "postings": original["postings"]}
            self.assertEqual(voucher_dependencies(original, terminal), {"first", "bank"})
            self.assertEqual(voucher_dependencies(terminal, original), {"first", "bank"})

    def test_inactivity_needs_all_verified_versions_and_excludes_any_posted_activity(self):
        from .ledger_outstandings import inactive_ledgers

        candidates = {"new-customer", "new-supplier", "settled", "offsetting", "cancelled", "optional"}
        posted = [{"ledger_guid": key, "amount": amount} for key in ("settled", "offsetting") for amount in ("-40.00", "40.00")]
        movement = {"voucher_date": "2026-05-01", "accounting_effect": "POSTED", "postings": posted}
        inactive = {**movement, "accounting_effect": "NON_ACCOUNTING", "postings": [
            {"ledger_guid": "cancelled"}, {"ledger_guid": "optional"},
        ]}
        rows = [("VERIFIED", movement), ("VERIFIED", inactive)]

        def classify(versions, count):
            return inactive_ledgers(iter(versions), count, "2026-04-01", "2026-12-13", candidates)

        self.assertEqual(classify(rows, 2), {"new-customer", "new-supplier", "cancelled", "optional"})
        new_voucher = {**movement, "postings": [{"ledger_guid": "new-customer", "amount": "-5.00"}]}
        self.assertEqual(classify(rows + [("VERIFIED", new_voucher)], 3), {"new-supplier", "cancelled", "optional"})
        self.assertEqual(classify(rows, 3), set())
        self.assertEqual(classify(rows + [("HELD", new_voucher)], 3), set())
        self.assertEqual(classify(rows + [("VERIFIED", {**movement, "voucher_date": "2026-12-14"})], 3), set())

    def test_same_marker_allocation_enrichment_preserves_the_posting_and_bounds_settlement_links(self):
        from .financial_reporting import bill_settlements, scoped_settlement_observations

        ledger = "party-one"
        original = {"voucher_guid": "source-voucher", "voucher_type": "Receipt", "reference_number": "",
                    "voucher_date": "2026-09-10", "state": "REGULAR", "accounting_effect": "POSTED",
                    "base_currency": "INR", "postings": [{"ledger_guid": ledger, "amount": "40.00",
                        "is_deemed_positive": False, "currency": None, "allocations": [
                            {"bill_id": "", "bill_date": None, "bill_reference": "Same across years",
                             "bill_type": "Agst Ref", "currency": None, "amount": "40.00"},
                        ]}]}
        enriched = deepcopy(original)
        enriched["allocation_details_observed"] = True
        allocation = enriched["postings"][0]["allocations"][0]
        allocation.update(bill_id="2537", bill_date="2026-09-01", due_date="2026-09-30")
        self.assertTrue(actual._allocation_details_enrichment(original, enriched))
        allocation["amount"] = "-0.01"
        self.assertFalse(actual._allocation_details_enrichment(original, enriched))

        epoch = "verified-epoch"
        voucher = {"source_epoch": epoch, "ledger_guid": ledger, "state": "REGULAR",
                   "voucher_guid": original["voucher_guid"], "voucher_type": "Receipt",
                   "voucher_number": "590", "voucher_date": "2026-09-10",
                   "allocation_observations": [{"bill_id": "2537", "bill_date": "2026-09-01",
                       "bill_type": "Agst Ref", "bill_reference": "Same across years", "amount": "40.00", "currency": "INR"}]}
        bills = {"ledger_guid": ledger, "native_bill_id": "2537", "bill_date": "2026-09-01",
                 "bill_reference": "Same across years", "currency": "INR", "as_of": "2026-09-30"}
        related = scoped_settlement_observations([
            voucher, {**voucher, "ledger_guid": "other party"}, {**voucher, "source_epoch": "older epoch"},
            {**voucher, "voucher_date": "2026-10-01"}, {**voucher, "state": "CANCELLED"},
        ])
        applied, = bill_settlements(bills, epoch, related)
        self.assertEqual(applied["voucher_number"], "590")
        self.assertFalse(bill_settlements({**bills, "bill_date": "2025-09-01"}, epoch, related))
        self.assertFalse(bill_settlements({**bills, "native_bill_id": None}, epoch, related))

class InvoiceVoucherProjectionTests(ActivationFixture):
    create_financial_history = False

    def test_latest_published_identity_does_not_rewrite_creation(self):
        from .switching_readiness import _current_invoice_findings

        if connection.vendor != "postgresql":
            self.skipTest("Published versions use PostgreSQL DISTINCT ON.")
        brand, company = self.brand, self.first
        context = operating_context(brand.pk)
        revision = context.revision
        now = timezone.now()
        epoch = str(uuid4())
        guid = str(uuid4())
        identity = f"{guid}-0000001f"
        job = self.job
        job.verified_at = now
        job.tally_voucher_identifier = identity
        job.invoice_snapshot = {**job.invoice_snapshot, "source_epoch": epoch}
        job.status = job.voucher_state = "OPTIONAL_PENDING"
        job.reconciliation_details = {"creation_receipt": {"company_guid": guid, "master_id": 31}}
        job.save(update_fields=["verified_at", "tally_voucher_identifier", "invoice_snapshot", "status", "voucher_state",
                               "reconciliation_details"])
        mirror = TallyVoucher.objects.create(company=brand, connection=company, external_id=identity, is_optional=True)
        pending_job = {"code": "UNRESOLVED_INVOICE_JOB", "record": ["tally.TallyInvoiceSyncJob", job.pk]}
        optional_job = {"code": "OPTIONAL_VOUCHER_REVIEW", "record": ["tally.TallyInvoiceSyncJob", job.pk]}
        optional_voucher = {"code": "OPTIONAL_VOUCHER_REVIEW", "record": ["tally.TallyVoucher", mirror.pk]}
        findings = [pending_job, optional_job, optional_voucher]

        def current_findings():
            return _current_invoice_findings(findings, context, company)[0]

        def publish(state, offset, *, source=epoch, native_id=identity, disposition="VERIFIED", effect=None,
                    workspace_revision=revision):
            stamp = now + timedelta(seconds=offset)
            run = TallySyncRun.objects.create(company=brand, connection=company,
                source_snapshot_at=stamp, status="COMPLETED", workspace_revision=workspace_revision)
            TallyOutstandingSnapshot.objects.create(company=brand, connection=company, sync_run=run,
                snapshot_at=stamp, status="COMPLETE", reconciliation={"verified": True, "movements_verified": True,
                    FINANCIAL: {"source_epoch": source, "protocol": actual.PROTOCOL}})
            TallyVoucherVersion.objects.create(run=run, external_id=native_id, disposition=disposition,
                voucher=mirror if native_id == identity else None,
                evidence={"company_guid": guid, "master_id": 31, "state": state,
                          "accounting_effect": effect,
                          "voucher_number": "S-31", "voucher_date": "2026-12-13"})
            return run

        self.assertEqual(current_findings(), findings)
        publish("REGULAR", 1)
        publish("CANCELLED", 2, source=str(uuid4()))
        publish("DELETED", 3, native_id=f"{guid}-00000020")
        self.assertEqual(actual.current_invoice_voucher(job)["state"], "REGULAR")
        self.assertEqual(current_findings(), [])
        publish("OPTIONAL", 4, effect="NON_ACCOUNTING")
        self.assertEqual(actual.current_invoice_voucher(job)["state"], "OPTIONAL")
        self.assertEqual(current_findings(), [])
        publish("OPTIONAL", 4.5)
        self.assertEqual(current_findings(), findings)
        publish("CANCELLED", 5)
        self.assertEqual(actual.current_invoice_voucher(job)["state"], "CANCELLED")
        self.assertEqual(current_findings(), [])
        publish("DELETED", 6, disposition="HELD")
        self.assertIsNone(actual.current_invoice_voucher(job))
        self.assertEqual(current_findings(), findings)
        prior = publish("DELETED", 7)
        self.assertEqual(actual.current_invoice_voucher(job)["state"], "DELETED")
        self.assertEqual(current_findings(), [])

        advance_workspace_revision(tenant=brand, expected_revision=revision)
        context = operating_context(brand.pk)
        self.assertEqual(current_findings(), findings)
        TallyFinancialCheckpoint.objects.create(connection=company, workspace_revision=revision,
            baseline=prior, publication=prior, source={"epoch": epoch, "company_guid": guid, "version": actual.PROTOCOL},
            cursor=0, record_count=0)
        with mock.patch("apps.tally.company_onboarding.active_scope", return_value={"epoch": epoch, "company_guid": guid}):
            self.assertEqual(current_findings(), [])
        with mock.patch("apps.tally.company_onboarding.active_scope", return_value={"epoch": str(uuid4()), "company_guid": guid}):
            self.assertEqual(current_findings(), findings)
        run = publish("OPTIONAL", 8, effect="NON_ACCOUNTING", workspace_revision=context.revision)
        checkpoint = TallyFinancialCheckpoint.objects.create(connection=company, workspace_revision=context.revision,
            baseline=run, publication=run, source={"epoch": str(uuid4())}, cursor=0, record_count=1)
        with mock.patch("apps.tally.company_onboarding.active_scope", return_value={"epoch": epoch, "company_guid": guid}):
            self.assertEqual(current_findings(), findings)
        checkpoint.source = {"epoch": epoch}
        checkpoint.save(update_fields=["source"])
        unknown = {"code": "UNKNOWN_VOUCHER_OUTCOME", "record": pending_job["record"]}
        self.assertEqual(_current_invoice_findings([*findings, unknown], context, company)[0], [unknown])
        publish("OPTIONAL", 9, disposition="HELD", workspace_revision=context.revision)
        self.assertEqual(current_findings(), findings)
        mirror.refresh_from_db()
        job.refresh_from_db()
        self.assertTrue(mirror.is_optional)
        self.assertEqual(job.status, "OPTIONAL_PENDING")
        self.assertEqual(job.workspace_revision, revision)

    def test_only_a_proven_superseded_attempt_is_removed_from_switch_readiness(self):
        from .switching_readiness import _current_invoice_findings

        context = operating_context(self.brand.pk)
        self.job.status, self.job.error_code = "FAILED", "SUPERSEDED_BEFORE_SEND"
        self.job.save(update_fields=["status", "error_code"])
        findings = [{"code": "UNRESOLVED_INVOICE_JOB", "record": ["tally.TallyInvoiceSyncJob", self.job.pk]}]
        self.assertEqual(_current_invoice_findings(findings, context, self.first)[0], findings)
        with mock.patch("apps.tally.services.stopped_before_optional_send", return_value=True) as proof:
            self.assertEqual(_current_invoice_findings(findings, context, self.first)[0], [])
            proof.assert_called_once_with(self.job, superseded=True)
            advance_workspace_revision(tenant=self.brand, expected_revision=context.revision)
            self.assertEqual(_current_invoice_findings(findings, operating_context(self.brand.pk), self.first)[0], [])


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

    def prepare(self, kind, records, *, movement_currency=None, period_end="2026-11-01",
                movement_base=None, census_digest=None, movement_balances=None):
        self.clock += timedelta(seconds=1)
        history = kind == actual.HISTORY
        capture = {
            "protocol": actual.PROTOCOL, "company_guid": self.company, "capture_type": kind,
            "transport": "XML", "completeness": "COMPLETE", "accounting_date": period_end,
            "envelope_sha256": canonical_hash(records),
        }
        if history or kind == actual.LEDGER_BALANCE:
            capture.update(period_start="2026-04-01", period_end=period_end)
        if kind == actual.LEDGER_BALANCE:
            capture["base_currency"] = "INR"
        if movement_currency:
            capture.update(voucher_scope=actual.POSTED_MOVEMENTS, base_currency=movement_currency)
        if movement_base:
            capture.update(movement_base=str(movement_base), envelope_sha256=census_digest,
                           movement_balances=movement_balances)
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

    def test_initial_connected_finance_reconciles_and_publishes_without_existing_checkpoint(self):
        for with_voucher in (True, False):
            with self.subTest(with_voucher=with_voucher), transaction.atomic():
                self.check_initial_connected_finance(with_voucher)
                transaction.set_rollback(True)

    def test_reactivated_company_publishes_existing_voucher_in_new_revision(self):
        self.check_initial_connected_finance(True, reactivation=True)

    def test_voucher_staging_checks_party_scope_once_per_batch(self):
        from rest_framework.exceptions import ValidationError

        other, other_ledger = self.linked_customer("Another authorized buyer")
        other_ledger.external_id = f"{self.company}-00000003"
        other_ledger.save(update_fields=["external_id"])
        run = TallySyncRun(company=self.brand, connection=self.first, agent=self.first.agent)
        capture = {"company_guid": self.company, "source_epoch": self.scope["epoch"], "base_currency": "INR",
                   "period_start": "2026-04-01", "period_end": "2026-12-31"}
        small_batch = [{**self.voucher_row(), "party_ledger_guid": ledger.external_id, "state": "OPTIONAL",
                        "accounting_effect": "NON_ACCOUNTING", "postings": []}
                       for ledger in (self.ledger, other_ledger)]
        large_batch = [{**row, "voucher_guid": f"{self.company}-{index:08x}"}
                       for index, row in enumerate(small_batch * 40, start=1)]
        with transaction.atomic(), CaptureQueriesContext(connection) as small_queries:
            small = actual._voucher_versions(run, capture, small_batch)
        with transaction.atomic(), CaptureQueriesContext(connection) as large_queries:
            large = actual._voucher_versions(run, capture, large_batch)
        self.assertEqual([version.customer_id for version in small], [self.customer.pk, other.pk])
        self.assertEqual([version.customer_id for version in large], [self.customer.pk, other.pk] * 40)
        self.assertEqual(len(large_queries), len(small_queries))

        other.is_active = False
        other.save(update_fields=["is_active"])
        with transaction.atomic(), self.assertRaisesMessage(ValidationError, "Verify both sides"):
            actual._voucher_versions(run, capture, large_batch)

    def test_initial_finance_stages_and_replays_multi_year_books_above_the_single_packet_limits(self):
        from rest_framework.exceptions import ValidationError

        revision = self.scope["workspace_revision"]
        voucher_type = TallyVoucherType.objects.create(company=self.brand, connection=self.first,
            external_id=self.company + "-00000010", name="Journal")
        master_run = TallySyncRun.objects.create(company=self.brand, connection=self.first, agent=self.first.agent,
            workspace_revision=revision, source_snapshot_at=self.clock, status="COMPLETED")
        extra = TallyLedger.objects.bulk_create([
            TallyLedger(company=self.brand, connection=self.first, name=f"Test ledger {key}",
                        external_id=f"{self.company}-{key:08x}") for key in range(200, 450)
        ])
        reserved = extra[-1]
        independently_observed = extra[-2]
        ledgers = [self.ledger, self.counter, *extra[:-1]]
        for component, ids in (("ledgers", [ledger.external_id for ledger in [*ledgers, reserved]]),
                               ("voucher_types", [voucher_type.external_id])):
            records = dict.fromkeys(ids, {})
            if component == "ledgers":
                records[reserved.external_id] = {"root": True}
            TallyMasterCheckpoint.objects.create(connection=self.first, workspace_revision=revision, component=component,
                baseline=master_run, publication=master_run, source={"epoch": self.scope["epoch"]}, cursor=0,
                evidence={"records": records}, digest="a" * 64)
        today = timezone.localdate()
        books_from = today.replace(year=today.year - 1, day=1)
        voucher = {**self.voucher_row(), "voucher_date": today.isoformat(), "state": "OPTIONAL",
                   "accounting_effect": "NON_ACCOUNTING", "postings": []}
        rows = [{**voucher, "voucher_guid": f"{self.company}-{key:08x}", "master_id": key} for key in range(1, 1002)]
        posted = self.voucher_row()
        rows[0].update(state="REGULAR", accounting_effect="POSTED", postings=[
            {**post, "allocations": []} for post in posted["postings"]
        ])
        rows[1].update(state="CANCELLED")
        rows[-1]["voucher_date"] = books_from.isoformat()
        balances = [{"ledger_guid": ledger.external_id, "opening": "0.00", "report_sha256": "a" * 64,
                     "months": [{"debit": "0.00", "credit": "0.00", "closing": "0.00"} for _ in range(13)]}
                    for ledger in ledgers]
        balances[0].update(opening="-5.00", months=[{"debit": "-20.00", "credit": "0.00", "closing": "-25.00"}])
        balances[1].update(opening="5.00", months=[{"debit": "0.00", "credit": "20.00", "closing": "25.00"}])
        for balance in balances[:2]:
            balance["months"] = [{"debit": "0.00", "credit": "0.00", "closing": balance["opening"]} for _ in range(12)
                                 ] + balance["months"]
        balances[-1]["months"][-1]["closing"] = "2.00"
        balances[-1]["reported_openings"] = [{
            "period_start": today.replace(day=1).isoformat(), "amount": "2.00", "evidence_sha256": "b" * 64,
        }]
        balances[-1]["whole_period_balance"] = {"opening": "0.00", "closing": "0.00", "evidence_sha256": "a" * 64}
        fields = ("voucher_guid", "master_id", "alter_id", "voucher_date", "voucher_type", "state")
        census = canonical_hash([[row[key] for key in fields] for row in rows])
        decision = SimpleNamespace(pk=99, details={"scope": {"company_guid": self.company},
                                                  "authorization": "enrolled_company"})
        intent = {"initial": True, "initial_paged": True, "connected": True, "request": 123, "nonce": str(uuid4()),
                  "sync_id": str(uuid4()), "started_at": self.clock.isoformat()}
        payload = {"authority": decision.pk, "connection": self.first.pk, "request": intent["request"],
                   "nonce": intent["nonce"], "voucher_types": ["Journal"],
                   "observation": {"Company": self.company, "Epoch": self.scope["epoch"], "Publication": str(UUID(int=0)),
                                   "ObservedAt": timezone.now().isoformat(), "From": books_from.isoformat(),
                                   "To": today.isoformat(), "Currency": "INR", "VoucherCount": 1001, "VoucherBatches": 5,
                                   "LedgerCount": 251, "LedgerBatches": 2, "CensusSha256": census, "ReferenceSha256": "b" * 64,
                                   "VoucherDigests": [canonical_hash(rows[index:index + 250]) for index in range(0, len(rows), 250)],
                                   "LedgerDigests": [canonical_hash(balances[:250]), canonical_hash(balances[250:])],
                                   "ProviderCalculatedLedgers": {reserved.external_id: "c" * 64}}}
        invalid = deepcopy(payload)
        invalid["observation"]["ProviderCalculatedLedgers"] = {self.ledger.external_id: "c" * 64}
        with self.assertRaisesMessage(ValidationError, "exact verified reserved ledger scope"):
            routine_financial.connected_plan(invalid, intent, self.first, self.scope, decision, None)
        plan = routine_financial.connected_plan(payload, intent, self.first, self.scope, decision, None)
        serializer = SyncStartSerializer(data=plan["start"])
        serializer.is_valid(raise_exception=True)
        for whole_period, message in (
            (None, "independently verified full Trial Balance"),
            ({**balances[-1]["whole_period_balance"], "closing": "2.00"}, "disagrees with the verified ledger history"),
        ):
            invalid_balances = deepcopy(balances)
            invalid_balances[-1]["whole_period_balance"] = whole_period
            with self.assertRaisesMessage(SyncConflict, message):
                actual.reconcile_movement_balances(
                    {**plan["start"]["financial_capture"], "initial": True, "movement_balances": invalid_balances},
                    {}, [SimpleNamespace(evidence=rows[0])],
                )
        with self.assertRaisesMessage(SyncConflict, "posted ledger is outside"):
            actual.reconcile_movement_balances(
                {**plan["start"]["financial_capture"], "initial": True, "movement_balances": balances}, {},
                [SimpleNamespace(evidence={**rows[0], "postings": [
                    {**rows[0]["postings"][0], "ledger_guid": reserved.external_id},
                ]})],
            )
        fragmented = deepcopy(payload)
        fragmented["observation"].update(VoucherBatches=1001, VoucherDigests=[canonical_hash([row]) for row in rows])
        self.assertEqual(routine_financial.connected_plan(fragmented, intent, self.first, self.scope, decision, None)
                         ["start"]["expected_voucher_batches"], 1001)

        def upload(index, kind, records):
            resource, field = ("vouchers", "vouchers") if kind == actual.HISTORY else ("ledgers", "rows")
            return self.connector_post(f"/api/tally/sync/{run.sync_id}/{resource}/", {
                "batch_index": index, "company_guid": self.company, "envelope_sha256": census, field: records,
            })

        with mock.patch("apps.tally.actual_financial.require_actual", return_value=self.scope), mock.patch(
            "apps.tally.routine_financial.company_authority", return_value=decision,
        ):
            run, created = start_sync(self.first, self.first.agent, {**serializer.validated_data,
                "_routine_finance": {**plan, "epoch": self.scope["epoch"], "request": intent["request"]}})
            self.assertTrue(created)
            changed_balance = deepcopy(balances[:250])
            changed_balance[0]["opening"] = "-6.00"
            self.assertEqual(upload(0, actual.LEDGER_BALANCE, changed_balance).status_code, 409)
            oversized = InitialMovementBalanceBatchInput(data={
                "batch_index": 0, "company_guid": self.company, "envelope_sha256": census, "rows": balances,
            })
            self.assertFalse(oversized.is_valid())
            accepted = upload(0, actual.LEDGER_BALANCE, balances[:250])
            self.assertEqual(accepted.status_code, 200, accepted.data)
            snapshot = run.snapshot
            snapshot.reconciliation[FINANCIAL]["routine_expires"] = (timezone.now() - timedelta(seconds=1)).isoformat()
            snapshot.save(update_fields=["reconciliation"])
            self.assertTrue(upload(0, actual.LEDGER_BALANCE, balances[:250]).data["duplicate"])
            with self.assertRaises(SyncConflict):
                finalize_sync(run, actor=self.first.agent)
            self.assertFalse(TallyFinancialCheckpoint.objects.exists())
            TallySyncRun.objects.filter(pk=run.pk).update(updated_at=timezone.now() - timedelta(minutes=16))
            self.assertEqual(upload(1, actual.LEDGER_BALANCE, balances[250:]).status_code, 403)
            TallySyncRun.objects.filter(pk=run.pk).update(updated_at=timezone.now())
            self.assertEqual(upload(1, actual.LEDGER_BALANCE, balances[250:]).status_code, 200)
            self.assertEqual(upload(0, actual.HISTORY, rows[:251]).status_code, 409)
            for index in range(5):
                page = rows[index * 250:(index + 1) * 250]
                response = upload(index, actual.HISTORY, page)
                self.assertEqual(response.status_code, 200, response.data)
            self.assertTrue(upload(4, actual.HISTORY, rows[1000:]).data["duplicate"])
            self.assertEqual(finalize_sync(run, actor=self.first.agent).status, "COMPLETED")
        checkpoint = TallyFinancialCheckpoint.objects.get(connection=self.first, workspace_revision=revision)
        self.assertEqual((checkpoint.publication_id, checkpoint.record_count), (run.pk, 1001))
        self.assertEqual(checkpoint.source["period_start"], books_from.isoformat())
        self.assertTrue(run.voucher_versions.filter(evidence__voucher_date=books_from.isoformat()).exists())
        self.assertEqual(run.snapshot.customer_outstandings.count(), 251)
        self.assertFalse(run.snapshot.customer_outstandings.filter(ledger=reserved).exists())
        self.assertEqual(run.snapshot.customer_outstandings.get(ledger=self.ledger).signed_balance, -25)
        self.assertEqual(run.snapshot.customer_outstandings.exclude(signed_balance=0).count(), 3)
        native_balance = run.snapshot.customer_outstandings.get(ledger=independently_observed)
        self.assertEqual(native_balance.signed_balance, 2)
        self.assertEqual(native_balance.source_evidence["reported_openings"], balances[-1]["reported_openings"])
        self.assertEqual(native_balance.source_evidence["whole_period_balance"], balances[-1]["whole_period_balance"])
        self.assertEqual(run.voucher_versions.filter(evidence__accounting_effect="POSTED").count(), 1)
        params = {"entity": "voucher-summaries", "protocol": 2, "limit": 3}
        projected = self.admin_api().get("/api/sync/snapshot/", params, **headers(self.brand))
        self.assertEqual(projected.status_code, 200, projected.data)
        self.assertIsNotNone(projected.data["next_snapshot"])
        rows = projected.data["rows"]
        self.assertEqual([row["state"] for row in rows], ["REGULAR", "CANCELLED", "OPTIONAL"])
        self.assertEqual(rows[0]["movements"], [{"currency": "INR", "debit": "20.00", "credit": "0.00"}])
        self.assertEqual(rows[1]["movements"], [])
        self.assertEqual(rows[2]["movements"], [])
        self.assertNotIn("postings", rows[0])
        self.assertEqual(self.admin_api(self.agent.user).get("/api/sync/snapshot/", params, **headers(self.brand)).status_code, 403)

    def test_paged_delta_reconciles_over_1000_changes_and_100_ledgers_at_one_checkpoint(self):
        from rest_framework.exceptions import PermissionDenied

        self.check_initial_connected_finance(True)
        checkpoint = TallyFinancialCheckpoint.objects.get(connection=self.first, workspace_revision=self.scope["workspace_revision"])
        today = timezone.localdate()
        posted = self.voucher_row()
        retained = actual.retained_financial_versions(self.first.pk, checkpoint.workspace_revision, self.scope["epoch"]).get().evidence
        ledgers = TallyLedger.objects.bulk_create([
            TallyLedger(company=self.brand, connection=self.first, name=f"Delta ledger {key}",
                        external_id=f"{self.company}-{key:08x}") for key in range(200, 301)
        ])
        rows = [{**posted, "voucher_guid": f"{self.company}-{key:08x}", "master_id": key,
                 "voucher_date": today.isoformat(), "state": "OPTIONAL", "accounting_effect": "NON_ACCOUNTING",
                 "postings": []} for key in range(1000, 2001)]
        balances = []
        for row, ledger in zip(rows, ledgers):
            row.update(state="REGULAR", accounting_effect="POSTED", postings=[
                {**posted["postings"][0], "ledger_guid": ledger.external_id, "amount": "-1.00", "allocations": []},
                {**posted["postings"][-1], "amount": "1.00", "allocations": []},
            ])
            balances.append({"ledger_guid": ledger.external_id, "opening": "0.00", "report_sha256": "a" * 64,
                             "months": [{"debit": "-1.00", "credit": "0.00", "closing": "-1.00"}]})
        balances.append({"ledger_guid": self.counter.external_id, "opening": "5.00", "report_sha256": "a" * 64,
                         "months": [{"debit": "0.00", "credit": "121.00", "closing": "126.00"}]})
        voucher_pages = [rows[index:index + 250] for index in range(0, len(rows), 250)]
        ledger_pages = [balances[:100], balances[100:]]
        fields = ("voucher_guid", "master_id", "alter_id", "voucher_date", "voucher_type", "state")
        census = canonical_hash(sorted([[row[key] for key in fields] for row in [retained, *rows]]))
        decision = SimpleNamespace(pk=99, details={"scope": {"company_guid": self.company},
                                                  "authorization": "enrolled_company"})
        intent = {"delta_paged": True, "connected": True, "request": 124, "nonce": str(uuid4()),
                  "sync_id": str(uuid4()), "started_at": timezone.now().isoformat()}
        observation = {"Company": self.company, "Epoch": self.scope["epoch"],
                       "Publication": str(checkpoint.publication.sync_id), "ObservedAt": timezone.now().isoformat(),
                       "From": checkpoint.source["period_start"], "To": today.isoformat(), "Currency": "INR",
                       "VoucherCount": 1002, "ChangedVoucherCount": 1001, "VoucherBatches": len(voucher_pages),
                       "LedgerCount": 102, "LedgerBatches": len(ledger_pages), "CensusSha256": census,
                       "ReferenceSha256": "b" * 64, "VoucherDigests": [canonical_hash(page) for page in voucher_pages],
                       "LedgerDigests": [canonical_hash(page) for page in ledger_pages]}
        payload = {"authority": decision.pk, "connection": self.first.pk, "request": intent["request"],
                   "nonce": intent["nonce"], "voucher_types": ["Journal"], "observation": observation}
        with self.assertRaises(PermissionDenied):
            routine_financial.connected_plan({**payload, "observation": {**observation, "Publication": str(uuid4())}},
                                             intent, self.first, self.scope, decision, checkpoint)
        plan = routine_financial.connected_plan(payload, intent, self.first, self.scope, decision, checkpoint)
        serializer = SyncStartSerializer(data=plan["start"])
        serializer.is_valid(raise_exception=True)

        def upload(resource, field, index, records):
            return self.connector_post(f"/api/tally/sync/{run.sync_id}/{resource}/", {
                "batch_index": index, "company_guid": self.company, "envelope_sha256": census, field: records,
            })

        with mock.patch("apps.tally.actual_financial.require_actual", return_value=self.scope), mock.patch(
            "apps.tally.routine_financial.company_authority", return_value=decision,
        ):
            run, created = start_sync(self.first, self.first.agent, {**serializer.validated_data,
                "_routine_finance": {**plan, "epoch": self.scope["epoch"], "request": intent["request"]}})
            self.assertTrue(created)
            for index, page in enumerate(voucher_pages):
                response = upload("vouchers", "vouchers", index, page)
                self.assertEqual(response.status_code, 200, response.data)
            self.assertTrue(upload("vouchers", "vouchers", 0, voucher_pages[0]).data["duplicate"])
            self.assertEqual(upload("ledgers", "rows", 0, ledger_pages[0]).status_code, 200)
            with self.assertRaises(SyncConflict):
                finalize_sync(run, actor=self.first.agent)
            self.assertEqual(TallyFinancialCheckpoint.objects.get(pk=checkpoint.pk).publication_id, checkpoint.publication_id)
            self.assertEqual(upload("ledgers", "rows", 1, ledger_pages[1]).status_code, 200)
            start = perf_counter()
            with CaptureQueriesContext(connection) as finalization:
                self.assertEqual(finalize_sync(run, actor=self.first.agent).status, "COMPLETED")
            projection_writes = sum(
                query["sql"].startswith(('INSERT INTO "tally_tallyvoucher" ', 'UPDATE "tally_tallyvoucher" '))
                for query in finalization.captured_queries
            )
            print(f"PAGED_DELTA_FINALIZATION elapsed_ms={(perf_counter() - start) * 1000:.1f} "
                  f"queries={len(finalization)} projection_writes={projection_writes}")
            self.assertLess(projection_writes, 20)
            self.assertEqual(finalize_sync(run, actor=self.first.agent).status, "COMPLETED")
        checkpoint.refresh_from_db()
        self.assertEqual((checkpoint.publication_id, checkpoint.record_count), (run.pk, 1002))
        self.assertEqual(run.snapshot.customer_outstandings.get(ledger=self.counter).signed_balance, 126)
        self.assertEqual(run.voucher_versions.count(), 1001)
        self.assertEqual(run.voucher_versions.filter(voucher__sync_run=run).count(), 1001)

    def check_initial_connected_finance(self, with_voucher, *, reactivation=False):
        from rest_framework.exceptions import PermissionDenied, ValidationError

        archived_revision = self.scope["workspace_revision"]
        if reactivation:
            self.check_initial_connected_finance(True)
            old_version = TallyVoucherVersion.objects.get(run__connection=self.first, run__workspace_revision=archived_revision,
                                                          disposition="VERIFIED")
            advance_workspace_revision(tenant=self.brand, expected_revision=archived_revision)
            self.scope["workspace_revision"] = operating_context(self.brand.pk).provenance
            self.clock += timedelta(seconds=1)
        revision = self.scope["workspace_revision"]
        voucher_type, _ = TallyVoucherType.objects.get_or_create(company=self.brand, connection=self.first,
            external_id=self.company + "-00000010", defaults={"name": "Journal"})
        master_run = TallySyncRun.objects.create(company=self.brand, connection=self.first, agent=self.first.agent,
            workspace_revision=revision, source_snapshot_at=self.clock, status="COMPLETED")
        catalog = {"ledgers": (self.ledger.external_id, self.counter.external_id),
                   "voucher_types": (voucher_type.external_id,)}
        for component, identities in catalog.items():
            TallyMasterCheckpoint.objects.create(connection=self.first, workspace_revision=revision, component=component,
                baseline=master_run, publication=master_run, source={"epoch": self.scope["epoch"]}, cursor=0,
                evidence={"records": dict.fromkeys(identities, {})}, digest="a" * 64)
        self.assertTrue(routine_financial.initial_basis(self.first, self.scope)["Initial"])
        self.assertFalse(TallyFinancialCheckpoint.objects.filter(connection=self.first, workspace_revision=revision).exists())
        today = timezone.localdate()
        voucher = {**self.voucher_row(), "voucher_date": today.isoformat()}
        if reactivation:
            voucher["voucher_number"] = "renumbered by Tally"
        for posting in voucher["postings"]:
            posting["allocations"] = []
        fields = ("voucher_guid", "master_id", "alter_id", "voucher_date", "voucher_type", "state")
        amount = 20 if with_voucher else 0
        balances = [{"ledger_guid": ledger.external_id, "opening": f"{opening:.2f}", "report_sha256": "a" * 64,
                     "months": [{"debit": f"{min(movement, 0):.2f}", "credit": f"{max(movement, 0):.2f}",
                                 "closing": f"{opening + movement:.2f}"}]}
                    for ledger, opening, movement in ((self.ledger, -5, -amount), (self.counter, 5, amount))]
        decision = SimpleNamespace(pk=99, details={"scope": {"company_guid": self.company},
                                                  "authorization": "enrolled_company"})
        intent = {"initial": True, "connected": True, "request": 123, "nonce": str(uuid4()),
                  "sync_id": str(uuid4()), "started_at": self.clock.isoformat()}
        observation = {"Company": self.company, "Epoch": self.scope["epoch"], "Publication": str(UUID(int=0)),
                       "ObservedAt": timezone.now().isoformat(), "From": today.replace(day=1).isoformat(),
                       "To": today.isoformat(), "Currency": "INR", "VoucherCount": int(with_voucher),
                       "Vouchers": [voucher] if with_voucher else [], "AffectedLedgers": balances,
                       "CensusSha256": canonical_hash([[voucher[key] for key in fields]] if with_voucher else []),
                       "ReferenceSha256": "b" * 64}
        payload = {"authority": decision.pk, "connection": self.first.pk, "request": intent["request"],
                   "nonce": intent["nonce"], "voucher_types": ["Journal"], "observation": observation}
        with self.assertRaises(ValidationError):
            routine_financial.connected_plan({**payload, "observation": {**observation, "AffectedLedgers": balances[:1]}},
                                             intent, self.first, self.scope, decision, None)
        with self.assertRaises(PermissionDenied):
            routine_financial.connected_plan({**payload, "observation": {**observation, "Currency": "?"}},
                                             intent, self.first, self.scope, decision, None)
        # A bad financial report survives the shape checks, then fails atomic reconciliation.
        wrong_balances = deepcopy(balances)
        wrong_balances[0]["months"][0]["closing"] = "0.00"
        with mock.patch("apps.tally.actual_financial.require_actual", return_value=self.scope), mock.patch(
            "apps.tally.routine_financial.company_authority", return_value=decision,
        ):
            for good, report in ((False, wrong_balances), (True, balances)):
                attempt = {**intent, "sync_id": str(uuid4())}
                plan = routine_financial.connected_plan({**payload, "observation": {**observation, "AffectedLedgers": report}},
                                                       attempt, self.first, self.scope, decision, None)
                serializer = SyncStartSerializer(data=plan["start"])
                serializer.is_valid(raise_exception=True)
                run, created = start_sync(self.first, self.first.agent, {**serializer.validated_data,
                    "_routine_finance": {**plan, "epoch": self.scope["epoch"], "request": intent["request"]}})
                self.assertTrue(created)
                for batch in plan["batches"]:
                    serializer = ActualVoucherBatchInput(data=batch)
                    serializer.is_valid(raise_exception=True)
                    actual.stage(run, self.first.agent, serializer.validated_data, actual.HISTORY)
                if not good:
                    with self.assertRaises(SyncConflict):
                        finalize_sync(run, actor=self.first.agent)
                    self.assertFalse(TallyFinancialCheckpoint.objects.filter(connection=self.first, workspace_revision=revision).exists())
                    self.assertEqual(TallyVoucher.objects.filter(connection=self.first).count(), int(reactivation))
            if reactivation:
                staged = run.voucher_versions.get()
                with transaction.atomic():
                    run.voucher_versions.update(evidence={**staged.evidence, "reference_number": "changed at same AlterID"})
                    with self.assertRaisesMessage(SyncConflict, "overlaps protected execution or reconciliation evidence"):
                        finalize_sync(run, actor=self.first.agent)
                    transaction.set_rollback(True)
            self.assertEqual(finalize_sync(run, actor=self.first.agent).status, "COMPLETED")
            self.assertEqual(finalize_sync(run, actor=self.first.agent).status, "COMPLETED")
        if reactivation:
            published = run.voucher_versions.get()
            self.assertEqual((published.voucher_id, published.disposition), (old_version.voucher_id, "VERIFIED"))
            self.assertEqual(published.evidence, {**old_version.evidence, "voucher_number": voucher["voucher_number"]})
            self.assertEqual(TallyVoucher.objects.filter(connection=self.first).count(), 1)
            old_version.refresh_from_db()
            self.assertEqual((old_version.run.workspace_revision, old_version.disposition), (archived_revision, "VERIFIED"))
        checkpoint = TallyFinancialCheckpoint.objects.get(connection=self.first, workspace_revision=revision)
        self.assertEqual((checkpoint.publication_id, checkpoint.record_count, checkpoint.cursor),
                         (run.pk, int(with_voucher), 0))
        observed = run.snapshot.customer_outstandings.get(ledger=self.ledger)
        self.assertEqual((observed.source_evidence["opening_balance"], observed.signed_balance),
                         ("-5.00", -5 - amount))
        with self.assertRaises(PermissionDenied):
            routine_financial.initial_basis(self.first, self.scope)

    def test_ledger_report_publishes_scoped_credit_and_does_not_verify_zero(self):
        from .ledger_outstandings import publish, report_amounts

        plan = {"sync_id": str(uuid4()), "created_at": self.clock.isoformat(), "as_of": "2026-11-01"}
        report = {"ledgerGuid": self.ledger.external_id, "reportSha256": "a" * 64,
                  "rows": [{"reference": "Bill 1", "reportedBillDate": date(2026, 9, 1),
                            "dueDate": date(2026, 9, 15), "pending": Decimal("-100.00")},
                           {"reference": "On Account", "reportedBillDate": date(2026, 10, 1),
                            "dueDate": None, "pending": Decimal("150.00")}]}
        row = report_amounts(report, "INR")
        self.assertIsNone(report_amounts({**report, "rows": []}, "INR"))
        self.assertEqual((row["receivable"], row["credit"], row["on_account_credit"]), (100, 150, 150))
        state = SimpleNamespace(connection=self.first)
        decision = SimpleNamespace(pk=99, details={})
        with transaction.atomic(), self.settings(TALLY_ACTUAL_MASTER_BASELINE=self.scope), mock.patch(
            "apps.tally.routine_financial.company_authority", return_value=decision,
        ), mock.patch("apps.tally.master_sync.require_actual", return_value=self.scope), mock.patch(
            "apps.tally.actual_financial.require_actual", return_value=self.scope,
        ):
            publication = publish(state, self.scope, decision, SimpleNamespace(pk=123), self.first.agent,
                                  plan, [row], "b" * 64)
        self.assertTrue(TallyOutstandingSnapshot.objects.get(sync_run_id=publication).reconciliation[FINANCIAL]["ledger_report"])
        path = f"/api/tally/customers/{self.customer.pk}/outstanding/"
        for actor in (self.admin, self.agent.user):
            response = self.admin_api(actor).get(path, {"report": "financial", "part": "bills"}, **headers(self.brand))
            self.assertEqual(response.status_code, 200, response.data)
            self.assertEqual(response.data["coverage"], "COVERED_SUBTOTAL")
            self.assertNotIn("verified_zero_bills", response.data)
            self.assertEqual(response.data["ledger_outstandings"]["on_account_credit"], "150.00")
            bill, = response.data["results"]
            self.assertEqual(bill["bill_reference"], "Bill 1")
            self.assertNotIn("original_amount", bill)
        self.assertEqual(self.admin_api().get(path, {"report": "financial"}, **headers(self.brand)).data["outstanding"], [])

    def test_inactive_opening_publication_replays_and_expires_on_checkpoint_or_source_change(self):
        from rest_framework.exceptions import ValidationError
        from .ledger_outstandings import BULK, INACTIVE, basis, publish_inactive, verified_inactive

        revision = self.scope["workspace_revision"]
        epoch = self.scope["epoch"]
        ledger = self.ledger.external_id
        as_of = "2026-11-01"
        run = TallySyncRun.objects.create(company=self.brand, connection=self.first, agent=self.first.agent,
            workspace_revision=revision, source_snapshot_at=self.clock, status="COMPLETED")
        TallyOutstandingSnapshot.objects.create(company=self.brand, connection=self.first, sync_run=run,
            status="COMPLETE", snapshot_at=self.clock, reconciliation={"movements_verified": True, "verified": True,
                FINANCIAL: {"transport": "XML", "capture_type": actual.HISTORY, "source_epoch": epoch}})
        checkpoint = TallyFinancialCheckpoint.objects.create(connection=self.first, workspace_revision=revision,
            baseline=run, publication=run, source={"epoch": epoch}, cursor=0, record_count=0, manifest_digest="a" * 64)
        master = TallyMasterCheckpoint.objects.create(connection=self.first, workspace_revision=revision, component="ledgers",
            baseline=run, publication=run, source={"epoch": epoch}, cursor=0, digest="b" * 64)
        terminal = TallySyncRequest.objects.create(company=self.brand, connection=self.first,
            workspace_revision=revision, status="COMPLETED")
        state = SimpleNamespace(connection=self.first, connection_id=self.first.pk, workspace_revision=revision, save=mock.Mock())
        plan = {"inactive": {ledger: {"name": self.ledger.name}}, "master": master.digest, "from": "2026-04-01",
                "as_of": as_of, "currency": "INR", "eligible": 2}
        report = {ledger: {"revision": 4, "sha256": "c" * 64}}
        published = publish_inactive(state, self.scope, terminal, checkpoint, plan, report)
        self.assertEqual(published["verified"], [ledger])
        self.assertEqual(publish_inactive(state, self.scope, terminal, checkpoint, plan, report), published)
        with self.assertRaises(ValidationError):
            publish_inactive(state, self.scope, terminal, checkpoint, plan, {})
        with self.assertRaises(ValidationError):
            publish_inactive(state, self.scope, terminal, checkpoint, plan, {self.counter.external_id: report[ledger]})
        verified, source = verified_inactive(self.brand, self.first.pk, revision, [ledger])
        self.assertEqual(verified, {ledger: "0.00"})
        self.assertEqual(source["accounting_as_of"], as_of)
        repeat = TallySyncRequest.objects.create(company=self.brand, connection=self.first,
            workspace_revision=revision, status="COMPLETED")
        new_plan = {key: value for key, value in plan.items() if key != "results"}
        self.assertEqual(publish_inactive(state, self.scope, repeat, checkpoint, new_plan, report), published)
        self.assertEqual(repeat.scheduling["ledger_inactivity"]["reuses"], terminal.pk)
        self.assertEqual(verified_inactive(self.brand, self.first.pk, revision, [ledger])[0], {ledger: "0.00"})
        self.assertEqual(verified_inactive(self.brand, self.first.pk, revision + 1, [ledger]), ({}, None))
        master.digest = "d" * 64
        master.save(update_fields=["digest"])
        self.assertEqual(verified_inactive(self.brand, self.first.pk, revision, [ledger]), ({}, None))
        master.digest = plan["master"]
        master.save(update_fields=["digest"])
        run.completed_at = timezone.now()
        run.save(update_fields=["completed_at"])
        checkpoint.source = {"epoch": epoch, "period_start": "2026-04-01", "period_end": as_of, "movement_currency": "INR"}
        checkpoint.save(update_fields=["source"])
        master.evidence = {"records": {ledger: {}}}
        master.save(update_fields=["evidence"])
        for tracking in ({ledger: True}, {}):
            bulk = {"at": timezone.now().isoformat(), "master": master.digest, "epoch": epoch, "tracking": tracking}
            scheduling = {BULK: bulk}
            if not tracking:
                scheduling[INACTIVE] = {**terminal.scheduling[INACTIVE], "verified": {}}
            TallySyncRequest.objects.create(company=self.brand, connection=self.first, workspace_revision=revision,
                status="COMPLETED", completed_at=timezone.now(), scheduling=scheduling)
        repaired = basis(state, self.scope, checkpoint, {}, supports_inactive=True, revisions={ledger: 4}, change_driven=True)
        self.assertEqual(repaired["carry_inactive"], report)
        self.assertTrue(repaired["carry_changed"])
        self.assertEqual(repaired["inactive"], {})
        checkpoint.source = {"epoch": str(uuid4())}
        checkpoint.save(update_fields=["source"])
        self.assertEqual(verified_inactive(self.brand, self.first.pk, revision, [ledger]), ({}, None))

    def test_outstanding_plan_prioritizes_changed_revisions_and_reserves_reconciliation_work(self):
        from .ledger_outstandings import ATTEMPTS, DIRECT_PROFILE, GROUPED_WINDOW_SIZE, PAGE_SIZE, basis

        revision, epoch = (self.scope[key] for key in ("workspace_revision", "epoch"))
        run = TallySyncRun.objects.create(company=self.brand, connection=self.first, agent=self.first.agent,
            workspace_revision=revision, source_snapshot_at=self.clock, completed_at=self.clock, status="COMPLETED")
        ledger_keys = [self.linked_customer(f"Party {index}")[1].external_id for index in range(56)]
        master_row = {"bill_wise": True}
        TallyMasterCheckpoint.objects.create(connection=self.first, workspace_revision=revision, component="ledgers",
            baseline=run, publication=run, source={"epoch": epoch}, cursor=0, digest="b" * 64,
            evidence={"records": dict.fromkeys(ledger_keys, master_row)})
        checkpoint = TallyFinancialCheckpoint.objects.create(connection=self.first, workspace_revision=revision,
            baseline=run, publication=run, source={"epoch": epoch, "period_start": "2026-04-01",
                "period_end": "2026-11-01", "movement_currency": "INR"}, cursor=0, record_count=0, manifest_digest="a" * 64)
        moment = timezone.now().isoformat()
        prior = dict(digest=canonical_hash(master_row), epoch=epoch, through=moment, at=moment, published=False,
                     direct="UNSUPPORTED_FORMAT", profile=DIRECT_PROFILE, provider="7.1", revision=1)
        terminal = TallySyncRequest.objects.create(company=self.brand, connection=self.first,
            workspace_revision=revision, status="COMPLETED", completed_at=timezone.now(),
            scheduling={ATTEMPTS: dict.fromkeys(ledger_keys, prior)})
        scope = {**self.scope, "manual_customer_refresh": {"provider_version": "7.1"}}
        state = SimpleNamespace(connection=self.first, connection_id=self.first.pk, workspace_revision=revision)
        for changed in (0, 1, 12, 50):
            marks = {key: 2 if index < changed else 1 for index, key in enumerate(ledger_keys)}
            self.assertEqual(set(basis(state, scope, checkpoint, {}, revisions=marks)["ledgers"]), set(ledger_keys[:changed]))
        # A fresh failure in a scope with the same format waits, while an ordinary unusable result can be retried sooner.
        terminal.scheduling[ATTEMPTS][ledger_keys[-1]] = {**prior, "direct": "UNAVAILABLE",
            "at": (timezone.now() - timedelta(minutes=21)).isoformat()}
        terminal.save(update_fields=["scheduling"])
        rerun = basis(state, scope, checkpoint, {}, revisions=dict.fromkeys(ledger_keys, 1))
        self.assertEqual(list(rerun["ledgers"]), [ledger_keys[-1]])
        self.assertTrue(rerun["ledgers"][ledger_keys[-1]]["prefer_ledger_report"])
        changed_format = {**scope, "manual_customer_refresh": {"provider_version": "7.2"}}
        self.assertEqual(len(basis(state, changed_format, checkpoint, {}, revisions=marks)["ledgers"]), GROUPED_WINDOW_SIZE)
        # Recently published named bills must get a bounded first gross read. A
        # provider that already returned an unsupported format keeps its backoff.
        named = {**prior, "direct": "SKIPPED", "published": True}
        terminal.scheduling[ATTEMPTS] = {**dict.fromkeys(ledger_keys, prior),
                                         **dict.fromkeys(ledger_keys[:PAGE_SIZE + 3], named)}
        terminal.save(update_fields=["scheduling"])
        gross_plan = basis(state, scope, checkpoint, {}, revisions=dict.fromkeys(ledger_keys, 1))["ledgers"]
        self.assertEqual(len(gross_plan), PAGE_SIZE)
        self.assertTrue(set(gross_plan) <= set(ledger_keys[:PAGE_SIZE + 3]))
        self.assertTrue(all(entry["prefer_ledger_report"] for entry in gross_plan.values()))
        terminal.scheduling[ATTEMPTS] = dict.fromkeys(ledger_keys[:50], prior)
        terminal.save(update_fields=["scheduling"])
        refresh = basis(state, scope, checkpoint, {}, revisions=marks)
        self.assertEqual(len(refresh["ledgers"]), GROUPED_WINDOW_SIZE)
        self.assertTrue(set(refresh["ledgers"]) & set(ledger_keys[50:]))

    def test_settled_zero_requires_independent_closing_and_current_opening_evidence(self):
        from rest_framework.exceptions import ValidationError
        from .ledger_outstandings import basis, publish_inactive, settled_zero_balances, verified_inactive
        from .models import TallyCustomerOutstanding

        revision, epoch = (self.scope[key] for key in ("workspace_revision", "epoch"))
        key = self.ledger.external_id
        day = "2026-11-01"
        run = TallySyncRun.objects.create(company=self.brand, connection=self.first, agent=self.first.agent,
            workspace_revision=revision, source_snapshot_at=self.clock, completed_at=self.clock, status="COMPLETED")
        snapshot = TallyOutstandingSnapshot.objects.create(company=self.brand, connection=self.first, sync_run=run,
            snapshot_at=self.clock, status="COMPLETE", reconciliation={"movements_verified": True, "verified": True,
                FINANCIAL: {"capture_type": actual.HISTORY, "source_epoch": epoch, "protocol": actual.PROTOCOL,
                            "period_start": "2026-04-01", "accounting_date": day, "transport": "XML"}})
        TallyMasterCheckpoint.objects.create(connection=self.first, workspace_revision=revision, component="ledgers",
            baseline=run, publication=run, source={"epoch": epoch}, cursor=0, digest="b" * 64,
            evidence={"records": {key: {"bill_wise": True}}})
        checkpoint = TallyFinancialCheckpoint.objects.create(connection=self.first, workspace_revision=revision,
            baseline=run, publication=run, source={"epoch": epoch, "period_start": "2026-04-01", "period_end": day,
                "movement_currency": "INR"}, cursor=0, record_count=2, manifest_digest="a" * 64)
        for number, (kind, amount) in enumerate((("New Ref", "-100.00"), ("Agst Ref", "100.00")), 1):
            TallyVoucherVersion.objects.create(run=run, external_id=f"{self.company}-{number:08x}", disposition="VERIFIED",
                evidence={"accounting_effect": "POSTED", "voucher_date": day, "postings": [{"ledger_guid": key,
                    "amount": amount, "currency": "INR", "allocations": [{"bill_id": "77", "bill_date": day,
                        "bill_type": kind, "amount": amount, "currency": "INR"}]}]})
        state = SimpleNamespace(connection=self.first, connection_id=self.first.pk, workspace_revision=revision, save=mock.Mock())
        options = {"supports_inactive": True, "revisions": {key: 2}, "change_driven": True}
        self.assertNotIn(key, basis(state, self.scope, checkpoint, {}, **options)["inactive"])
        TallyCustomerOutstanding.objects.create(company=self.brand, snapshot=snapshot, ledger=self.ledger,
            customer=self.customer, currency="INR", signed_balance=0, last_synced_at=self.clock,
            source_evidence={"opening_balance": "0.00"})
        self.assertEqual(basis(state, self.scope, checkpoint, {}, **options)["inactive"][key]["basis"], "SETTLED")

        tomorrow = "2026-11-02"
        finished = self.clock + timedelta(minutes=1)
        next_run = TallySyncRun.objects.create(company=self.brand, connection=self.first, agent=self.first.agent,
            workspace_revision=revision, source_snapshot_at=finished, completed_at=finished, status="COMPLETED")
        next_snapshot = TallyOutstandingSnapshot.objects.create(company=self.brand, connection=self.first, sync_run=next_run,
            snapshot_at=finished, status="COMPLETE", reconciliation={**snapshot.reconciliation,
                "outstanding_affected": [key], FINANCIAL: {**snapshot.reconciliation[FINANCIAL], "accounting_date": tomorrow}})
        checkpoint.publication = next_run
        checkpoint.source = {**checkpoint.source, "period_end": tomorrow}
        checkpoint.save(update_fields=["publication", "source"])
        self.assertNotIn(key, basis(state, self.scope, checkpoint, {}, **options)["inactive"])
        next_snapshot.reconciliation["outstanding_affected"] = []
        next_snapshot.save(update_fields=["reconciliation"])
        self.assertEqual(settled_zero_balances(state, self.scope, checkpoint, {key: (tomorrow, [])}, options["revisions"]), set())
        self.assertNotIn(key, basis(state, self.scope, checkpoint, {}, **{**options, "revisions": {}})["inactive"])

        plan = basis(state, self.scope, checkpoint, {}, **options)
        self.assertEqual(plan["inactive"][key]["basis"], "SETTLED")
        terminal = TallySyncRequest.objects.create(company=self.brand, connection=self.first, workspace_revision=revision,
            status="COMPLETED", completed_at=timezone.now())
        self.assertEqual(verified_inactive(self.brand, self.first.pk, revision, [key]), ({}, None))
        self.assertEqual(publish_inactive(state, self.scope, terminal, checkpoint, plan,
            {key: {"revision": 2, "sha256": "c" * 64}})["verified"], [key])
        verified, source = verified_inactive(self.brand, self.first.pk, revision, [key])
        self.assertEqual((verified, source["zero_basis"], source["accounting_as_of"]), ({key: "0.00"}, "SETTLED", tomorrow))

        # The same closing zero can settle an opening bill if the connector
        # independently verifies its original reference, date and amount.
        opening_day = "2026-03-31"
        original, receipt = TallyVoucherVersion.objects.filter(run=run).order_by("pk")
        original.evidence = {**original.evidence, "accounting_effect": "NON_ACCOUNTING", "postings": []}
        original.save(update_fields=["evidence"])
        receipt.evidence["postings"][0]["allocations"][0].update(bill_reference="Opening 77", bill_date=opening_day)
        receipt.save(update_fields=["evidence"])
        TallyCustomerOutstanding.objects.filter(snapshot=snapshot, ledger=self.ledger).update(
            source_evidence={"opening_balance": "-100.00"})
        options["revisions"] = {key: 3}
        self.assertNotIn(key, basis(state, self.scope, checkpoint, {}, **options)["inactive"])
        options["supports_settled_opening_bills"] = True
        plan = basis(state, self.scope, checkpoint, {}, **options)
        self.assertEqual(plan["inactive"][key]["opening_bills"], [{"reference": "Opening 77", "date": opening_day, "amount": "-100.00"}])
        self.assertEqual(plan["inactive"][key]["opening_balance"], "-100.00")
        with self.assertRaises(ValidationError):
            publish_inactive(state, self.scope, terminal, checkpoint, plan, {key: {"revision": 3, "sha256": "d" * 64}})
        self.assertEqual(publish_inactive(state, self.scope, terminal, checkpoint, plan,
            {key: {"revision": 3, "sha256": "d" * 64, "opening_balance": "-100.00"}})["verified"], [key])
        self.assertEqual(verified_inactive(self.brand, self.first.pk, revision, [key])[0], {key: "-100.00"})
        plan["inactive"][key]["cleared_bill_ids"] = ["77"]
        plan.pop("results")
        with self.assertRaisesMessage(ValidationError, "independent Tally clearance"):
            publish_inactive(state, self.scope, terminal, checkpoint, plan,
                {key: {"revision": 3, "sha256": "d" * 64, "opening_balance": "-100.00"}})

    def test_non_bill_opening_requires_a_revised_ledger_and_complete_inactive_history(self):
        from rest_framework.exceptions import ValidationError
        from .ledger_outstandings import PLAN, basis, publish_inactive, verified_inactive
        from .models import TallyCustomerOutstanding

        revision, epoch = (self.scope[key] for key in ("workspace_revision", "epoch"))
        inactive = self.ledger.external_id
        posted = self.linked_customer("Non-bill party with a posting")[1].external_id
        day = "2026-11-01"
        run = TallySyncRun.objects.create(company=self.brand, connection=self.first, agent=self.first.agent,
            workspace_revision=revision, source_snapshot_at=self.clock, completed_at=self.clock, status="COMPLETED")
        snapshot = TallyOutstandingSnapshot.objects.create(company=self.brand, connection=self.first, sync_run=run,
            snapshot_at=self.clock, status="COMPLETE", reconciliation={"movements_verified": True, "verified": True,
                FINANCIAL: {"capture_type": actual.HISTORY, "source_epoch": epoch, "protocol": actual.PROTOCOL,
                            "accounting_date": day, "period_start": "2026-04-01", "transport": "XML"}})
        TallyMasterCheckpoint.objects.create(connection=self.first, workspace_revision=revision, component="ledgers",
            baseline=run, publication=run, source={"epoch": epoch}, cursor=0, digest="b" * 64,
            evidence={"records": {key: {"bill_wise": False} for key in (inactive, posted)}})
        checkpoint = TallyFinancialCheckpoint.objects.create(connection=self.first, workspace_revision=revision,
            baseline=run, publication=run, source={"epoch": epoch, "period_start": "2026-04-01", "period_end": day,
                "movement_currency": "INR"}, cursor=0, record_count=1, manifest_digest="a" * 64)
        TallyVoucherVersion.objects.create(run=run, external_id=f"{self.company}-00000100", disposition="VERIFIED",
            evidence={"accounting_effect": "POSTED", "voucher_date": day, "postings": [
                {"ledger_guid": posted, "amount": "-100.00", "currency": "INR"},
            ]})
        state = SimpleNamespace(connection=self.first, connection_id=self.first.pk, workspace_revision=revision, save=mock.Mock())
        options = {"supports_inactive": True, "revisions": {inactive: 4, posted: 5}, "change_driven": True}
        self.assertEqual(basis(state, self.scope, checkpoint, {}, **options)["inactive"], {})
        plan = basis(state, self.scope, checkpoint, {}, **options, supports_non_bill_openings=True)
        self.assertEqual(plan["inactive"], {inactive: {"name": self.ledger.name, "prior": None,
                                                        "revision": 4, "bill_wise": False}})
        self.assertTrue(plan["ledgers"][posted]["prefer_ledger_report"])
        terminal = TallySyncRequest.objects.create(company=self.brand, connection=self.first,
            workspace_revision=revision, status="COMPLETED", completed_at=timezone.now())
        with self.assertRaises(ValidationError):
            publish_inactive(state, self.scope, terminal, checkpoint, plan,
                             {inactive: {"revision": 3, "sha256": "c" * 64}})
        self.assertIn(inactive, basis(state, self.scope, checkpoint, {PLAN: plan}, **options,
                                      supports_non_bill_openings=True)["inactive"])
        self.assertEqual(publish_inactive(state, self.scope, terminal, checkpoint, plan, {})["verified"], [])
        continued = basis(state, self.scope, checkpoint, {PLAN: plan}, **options, supports_non_bill_openings=True)
        self.assertEqual(continued["inactive"], {})
        self.assertTrue(continued["ledgers"][posted]["prefer_ledger_report"])
        self.assertEqual(basis(state, self.scope, checkpoint, {PLAN: continued}, **options,
                               supports_non_bill_openings=True)["inactive"], {})
        revised = {**options, "revisions": {inactive: 6, posted: 5}}
        self.assertIn(inactive, basis(state, self.scope, checkpoint, {PLAN: plan}, **revised,
                                      supports_non_bill_openings=True)["inactive"])
        plan = basis(state, self.scope, checkpoint, {}, **options, supports_non_bill_openings=True)
        self.assertIn(inactive, plan["inactive"])
        self.assertEqual(verified_inactive(self.brand, self.first.pk, revision, [inactive, posted]), ({}, None))
        self.assertEqual(publish_inactive(state, self.scope, terminal, checkpoint, plan,
            {inactive: {"revision": 4, "sha256": "c" * 64}})["verified"], [inactive])
        self.assertEqual(verified_inactive(self.brand, self.first.pk, revision, [inactive, posted])[0], {inactive: "0.00"})

        ledger = self.first.ledgers.get(external_id=posted)
        TallyCustomerOutstanding.objects.create(company=self.brand, snapshot=snapshot, ledger=ledger,
            customer=ledger.customer, currency="INR", signed_balance=0, last_synced_at=self.clock,
            source_evidence={"opening_balance": "100.00"})
        self.assertNotIn(posted, basis(state, self.scope, checkpoint, {}, **options,
                                      supports_non_bill_openings=True)["inactive"])
        plan = basis(state, self.scope, checkpoint, {}, **options, supports_non_bill_openings=True,
                     supports_non_bill_settlements=True)
        self.assertEqual(plan["inactive"][posted]["basis"], "NON_BILL_SETTLED")
        self.assertEqual(plan["inactive"][posted]["opening_balance"], "100.00")
        self.assertFalse(plan["inactive"][posted]["bill_wise"])
        self.assertNotIn("opening_bills", plan["inactive"][posted])
        self.assertEqual(publish_inactive(state, self.scope, terminal, checkpoint, plan,
            {posted: {"revision": 5, "sha256": "d" * 64, "opening_balance": "100.00"}})["verified"], [posted])

    def test_split_carry_in_zeros_require_verified_predecessor_gross_zero(self):
        from .ledger_outstandings import eligible_carry_in_zeros
        from .models import TallyCustomerOutstanding
        from .source_reviews import SPLIT_CONTRACT

        revision, epoch = (self.scope[key] for key in ("workspace_revision", "epoch"))
        predecessors = {
            key: TallyLedger.objects.create(company=self.brand, connection=self.first, name=key,
                external_id=f"{self.company}-{number:08x}")
            for number, key in enumerate(("zero", "gross pair", "named only", "missing", "unproven zero"), 50)
        }
        run = TallySyncRun.objects.create(company=self.brand, connection=self.first, agent=self.first.agent,
            workspace_revision=revision, source_snapshot_at=self.clock, completed_at=self.clock, status="COMPLETED")
        snapshot = TallyOutstandingSnapshot.objects.create(
            company=self.brand, connection=self.first, sync_run=run, snapshot_at=self.clock, status="COMPLETE",
            reconciliation={"verified": True, FINANCIAL: {
                "protocol": actual.PROTOCOL, "source_epoch": epoch, "capture_type": actual.OUTSTANDING,
                "accounting_date": "2027-03-31", "completeness": "COMPLETE",
            }},
        )
        on_account_zero = {"on_account_receivable": "0.00", "on_account_credit": "0.00"}
        for key, amount, evidence in (("zero", 0, on_account_zero), ("gross pair", 1000, on_account_zero),
                                       ("named only", 0, {"report_scope": "NAMED_BILLS_ONLY"}), ("unproven zero", 0, {})):
            TallyCustomerOutstanding.objects.create(
                company=self.brand, snapshot=snapshot, ledger=predecessors[key], currency="INR",
                signed_balance=0, receivable_amount=amount, credit_amount=amount,
                last_synced_at=self.clock, source_evidence=evidence,
            )
        review = SimpleNamespace(connection_id=self.first.pk, details={
            "finding": "split_verified", "source_revision": revision,
            "successor": {"contract": SPLIT_CONTRACT, "predecessor_epoch": epoch, "books_from": "2027-04-01",
                          "provider_version": "fixture", "provider_edition": "Fixture", "qualification_digest": "c" * 64},
        })
        successor = SimpleNamespace(company_id=self.brand.pk, successor_review_id=1, successor_review=review)
        candidates = {ledger.external_id for ledger in predecessors.values()}
        self.assertEqual(eligible_carry_in_zeros(successor, candidates), set())
        with self.settings(TALLY_SPLIT_SUCCESSOR_QUALIFICATIONS={
            "fixture": {"edition": "Fixture", "evidence_digest": "c" * 64},
        }):
            self.assertEqual(eligible_carry_in_zeros(successor, candidates), {predecessors["zero"].external_id})
            self.assertEqual(eligible_carry_in_zeros(self.first, candidates), candidates)

    def test_change_driven_outstanding_persists_affected_work_without_rescanning_unrelated_ledgers(self):
        from rest_framework.exceptions import ValidationError
        from .ledger_outstandings import ATTEMPTS, PLAN, PROGRESS, SUBMIT, connector_action, scoped_report_date
        from .scheduling import master_diagnostics

        revision, epoch = (self.scope[key] for key in ("workspace_revision", "epoch"))
        ledgers = [self.linked_customer(f"Outstanding party {index}")[1].external_id for index in range(5)]
        first, second, zero, unrelated, non_bill = ledgers
        records = {key: {"bill_wise": key != non_bill} for key in ledgers}
        original_time = timezone.now() - timedelta(hours=1)
        baseline = TallySyncRun.objects.create(company=self.brand, connection=self.first, agent=self.first.agent,
            workspace_revision=revision, source_snapshot_at=original_time, completed_at=original_time, status="COMPLETED")
        master = TallyMasterCheckpoint.objects.create(connection=self.first, workspace_revision=revision,
            component="ledgers", baseline=baseline, publication=baseline, source={"epoch": epoch}, cursor=0,
            digest="a" * 64, evidence={"records": records})
        source = {"epoch": epoch, "period_start": "2026-04-01", "period_end": "2026-11-01", "movement_currency": "INR"}
        checkpoint = TallyFinancialCheckpoint.objects.create(connection=self.first, workspace_revision=revision,
            baseline=baseline, publication=baseline, source=source, cursor=0, record_count=0, manifest_digest="a" * 64)
        state = SimpleNamespace(connection=self.first, connection_id=self.first.pk, workspace_revision=revision, save=mock.Mock())
        stamp = timezone.now().isoformat()
        receipt = {key: {"digest": canonical_hash(record), "epoch": epoch, "through": stamp, "at": stamp,
                         "published": True} for key, record in records.items()}

        def request(data, terminal=None, window=None):
            terminal = terminal or TallySyncRequest.objects.create(company=self.brand, connection=self.first,
                workspace_revision=revision, status="COMPLETED", completed_at=timezone.now())
            window = window or {"verification_intent": {"finished": True}, "verified_financial_through": "2026-11-02"}
            return connector_action(state, self.scope, None, terminal, window,
                                    SimpleNamespace(data=data, auth=self.first.agent), checkpoint)

        plan_request = {"action": PLAN, "ledger_revisions": dict.fromkeys(ledgers, 1), "change_driven": True}
        without_revisions = {**plan_request, "ledger_revisions": {}}
        with mock.patch("apps.tally.ledger_outstandings.GROUPED_WINDOW_SIZE", 2):
            first_plan = request(without_revisions)
            self.assertEqual(len(first_plan["ledgers"]), 2)
            resumed_request = TallySyncRequest.objects.create(company=self.brand, connection=self.first,
                workspace_revision=revision, status="COMPLETED", completed_at=timezone.now())
            resumed_window = {"verification_intent": {"finished": True}}
            resumed = request(without_revisions, resumed_request, resumed_window)
            self.assertEqual(resumed["ledgers"], first_plan["ledgers"])
            following = {**without_revisions, "after_plan": resumed["sync_id"]}
            with self.assertRaises(ValidationError):
                request(following, resumed_request, resumed_window)
            resumed_request.scheduling[PROGRESS]["gross_capacity"] = 1
            tick = timezone.now()
            resumed_window[PLAN]["last_group_at"] = (tick - timedelta(seconds=2)).isoformat()
            with mock.patch("apps.tally.ledger_outstandings.timezone.now", return_value=tick):
                request({"action": SUBMIT, "sync_id": resumed["sync_id"], "ledger": "group",
                         "attempts": dict.fromkeys(resumed["ledgers"], "UNAVAILABLE"), "reports": []},
                        resumed_request, resumed_window)
            self.assertEqual(set(request(without_revisions)["ledgers"]), set(ledgers) - set(resumed["ledgers"]) - {non_bill})
            next_page = request(following, resumed_request, resumed_window)
            self.assertEqual(resumed_request.scheduling[PROGRESS]["gross_capacity"], 2)
            self.assertFalse(set(next_page["ledgers"]) & set(resumed["ledgers"]))
            self.assertEqual(request(following, resumed_request, resumed_window)["sync_id"], next_page["sync_id"])

        terminal = TallySyncRequest.objects.create(company=self.brand, connection=self.first, workspace_revision=revision,
            status="COMPLETED", completed_at=timezone.now(), scheduling={ATTEMPTS: receipt})
        with CaptureQueriesContext(connection) as initial_queries:
            self.assertEqual(request(plan_request, terminal)["ledgers"], {})
        next_request = TallySyncRequest.objects.create(company=self.brand, connection=self.first,
            workspace_revision=revision, status="COMPLETED", completed_at=timezone.now())
        with CaptureQueriesContext(connection) as repeat_queries:
            no_change = request({**plan_request, "supports_bulk": True, "supports_inactive": True}, next_request)
            self.assertEqual((no_change["ledgers"], no_change["bulk"], no_change["inactive"]), ({}, {}, {}))
        self.assertLess(len(repeat_queries), len(initial_queries))
        self.assertFalse(any('FROM "tally_tallyledger"' in query["sql"] for query in repeat_queries))
        print(f"OUTSTANDING_CHANGE_PLAN initial_sql={len(initial_queries)} no_change_sql={len(repeat_queries)}")

        published_at = timezone.now() + timedelta(seconds=1)
        updated = TallySyncRun.objects.create(company=self.brand, connection=self.first, agent=self.first.agent,
            workspace_revision=revision, source_snapshot_at=published_at, completed_at=published_at, status="COMPLETED")
        TallyOutstandingSnapshot.objects.create(company=self.brand, connection=self.first, sync_run=updated,
            snapshot_at=published_at, status="COMPLETE", reconciliation={"movements_verified": True,
                "outstanding_affected": [first, second, non_bill], FINANCIAL: {"source_epoch": epoch}})
        checkpoint.publication = updated
        checkpoint.save(update_fields=["publication"])
        terminal = TallySyncRequest.objects.create(company=self.brand, connection=self.first, workspace_revision=revision,
            status="COMPLETED", completed_at=timezone.now())
        window = {"verification_intent": {"finished": True}}
        plan = request(plan_request, terminal, window)
        self.assertEqual(set(plan["ledgers"]), {first, second, non_bill})
        self.assertTrue(plan["ledgers"][non_bill]["prefer_ledger_report"])
        terminal.refresh_from_db()
        self.assertEqual(set(terminal.scheduling[PROGRESS]["pending"]), {first, second, non_bill})
        request({"action": SUBMIT, "sync_id": plan["sync_id"], "ledger": "group",
                 "attempts": {first: "UNAVAILABLE"}, "reports": []}, terminal, window)
        after_restart = request(plan_request)
        self.assertEqual(set(after_restart["ledgers"]), {second, non_bill})
        self.assertFalse(set(after_restart["ledgers"]) & {zero, unrelated})

        completed = timezone.now() + timedelta(seconds=2)
        TallySyncRequest.objects.create(company=self.brand, connection=self.first, workspace_revision=revision,
            status="COMPLETED", completed_at=completed)
        with mock.patch("apps.tally.company_onboarding.governed", return_value=True):
            diagnostics = master_diagnostics(self.first, 1800, completed, include_checkpoints=False)
            self.assertEqual(diagnostics["next_due_at"], completed + timedelta(minutes=5))

        old_scope = SimpleNamespace(snapshot_at=original_time, reconciliation={FINANCIAL: {"source_epoch": epoch,
            "accounting_date": "2026-11-01", "ledger_digests": {first: canonical_hash(records[first])}}})
        dependencies = (epoch, records, {first: published_at}, "2026-11-20")
        self.assertEqual(scoped_report_date(old_scope, first, dependencies), (date(2026, 11, 1), True))
        self.assertEqual(scoped_report_date(old_scope, unrelated, dependencies), (date(2026, 11, 20), False))

    def test_grouped_outstanding_publication_compares_equivalent_single_runs(self):
        from rest_framework.exceptions import ValidationError
        from .ledger_outstandings import ATTEMPTS, GROUP_SIZE, publish, publish_group, report_amounts

        state = SimpleNamespace(connection=self.first, connection_id=self.first.pk,
                                workspace_revision=self.scope["workspace_revision"], save=mock.Mock())
        decision = SimpleNamespace(pk=99, details={})
        checkpoint = SimpleNamespace(publication=SimpleNamespace(completed_at=self.clock))
        ledger_keys = []
        for index in range(12):
            _, ledger = self.linked_customer(f"Outstanding control {index}")
            ledger.external_id = f"{self.company}-{index + 256:08x}"
            ledger.save(update_fields=["external_id"])
            ledger_keys.append(ledger.external_id)
        as_of = "2026-11-01"
        ledgers = {key: {"digest": "b" * 64, "revision": 1, "party": ["CUSTOMER", index]}
                   for index, key in enumerate(ledger_keys)}
        reports = [{"ledgerGuid": ledger, "asOf": as_of, "reportSha256": "a" * 64, "rows": [
            {"reference": "Bill 1", "reportedBillDate": "2026-09-01", "dueDate": "2026-09-15", "pending": "-100.00"},
            {"reference": "On Account", "reportedBillDate": "2026-10-01", "dueDate": None, "pending": "50.00"},
        ]} for ledger in ledger_keys]
        statuses = dict.fromkeys(ledger_keys, "OBSERVED")
        with transaction.atomic(), self.settings(TALLY_ACTUAL_MASTER_BASELINE=self.scope), mock.patch(
            "apps.tally.routine_financial.company_authority", return_value=decision,
        ), mock.patch("apps.tally.master_sync.require_actual", return_value=self.scope), mock.patch(
            "apps.tally.actual_financial.require_actual", return_value=self.scope,
        ):
            terminal = TallySyncRequest.objects.create(company=self.brand, connection=self.first, status="COMPLETED",
                workspace_revision=state.workspace_revision)
            savepoint = transaction.savepoint()
            baseline_started = perf_counter()
            with CaptureQueriesContext(connection) as singles:
                for report in reports:
                    row = {**report, "rows": [{**value,
                        "reportedBillDate": date.fromisoformat(value["reportedBillDate"]), "pending": Decimal(value["pending"]),
                        "dueDate": date.fromisoformat(value["dueDate"]) if value["dueDate"] else None,
                    } for value in report["rows"]]}
                    plan = {"sync_id": str(uuid4()), "as_of": as_of, "created_at": timezone.now().isoformat()}
                    publish(state, self.scope, decision, terminal, self.first.agent, plan, [report_amounts(row, "INR")], "b" * 64)
            single_ms = (perf_counter() - baseline_started) * 1000
            transaction.savepoint_rollback(savepoint)
            plan = {"sync_id": str(uuid4()), "as_of": as_of, "currency": "INR", "provider": "7.1",
                    "batch_size": GROUP_SIZE, "ledgers": ledgers}
            group_started = perf_counter()
            with CaptureQueriesContext(connection) as grouped:
                result = publish_group(state, self.scope, decision, terminal, self.first.agent, checkpoint, plan, reports, statuses)
            group_ms = (perf_counter() - group_started) * 1000
            self.assertEqual((result["ledgers"], result["published"]), (12, 12))
            self.assertLess(len(grouped), len(singles))
            print(f"OUTSTANDING_PUBLICATION ledgers=12 single_sql={len(singles)} grouped_sql={len(grouped)} "
                  f"single_ms={single_ms:.1f} grouped_ms={group_ms:.1f}")
            self.assertEqual(publish_group(state, self.scope, decision, terminal, self.first.agent, checkpoint, plan, reports, statuses), result)
            with self.assertRaises(ValidationError):
                publish_group(state, self.scope, decision, terminal, self.first.agent, checkpoint, plan, [], {ledger_keys[0]: "SKIPPED"})
            with self.assertRaises(ValidationError):
                publish_group(state, self.scope, decision, terminal, self.first.agent, checkpoint, plan, reports,
                              {**statuses, str(uuid4()): "UNAVAILABLE"})
            next_plan = {**plan, "sync_id": str(uuid4()), "results": {}, "ledgers": {
                key: {**value, "prior_amounts": terminal.scheduling[ATTEMPTS][key]["amounts"]} for key, value in ledgers.items()}}
            same_amounts = [{**report, "reportSha256": "c" * 64} for report in reports]
            repeated = publish_group(state, self.scope, decision, terminal, self.first.agent, checkpoint, next_plan,
                                     same_amounts, statuses)
            self.assertEqual((repeated["ledgers"], repeated["published"], repeated["publication"]), (12, 0, None))

        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=self.scope), mock.patch(
            "apps.tally.routine_financial.company_authority", return_value=decision,
        ), mock.patch("apps.tally.master_sync.require_actual", return_value=self.scope), mock.patch(
            "apps.tally.actual_financial.require_actual", return_value=self.scope,
        ):
            concurrent_plan = {**plan, "sync_id": str(uuid4()), "results": {}}
            publication, order = commit_while_held("grouped outstanding publication and agent order",
                lambda: publish_group(state, self.scope, decision, terminal, self.first.agent, checkpoint,
                                      concurrent_plan, reports, statuses),
                lambda: self.admin_api(self.agent.user).post("/api/orders/", {"customer": self.customer.pk},
                                                            format="json", **headers(self.brand)))
        self.assertEqual(publication["published"], 12)
        self.assertEqual(order.status_code, 201, order.data)
        overview = self.admin_api().get("/api/tally/overview/", **headers(self.brand))
        self.assertEqual(overview.status_code, 200, overview.data)
        self.assertIsNone(overview.data["total_receivable"])
        coverage = overview.data["receivables_coverage"]
        self.assertEqual((coverage["scope"], coverage["verified_ledgers"], coverage["eligible_ledgers"]),
                         ("PARTIAL", 12, 13))
        self.assertEqual(coverage["verified_by_currency"], [{"currency": "INR", "receivable": "1200.00", "credit": "600.00"}])

        # A future sync can publish just one named-bill observation. That observation
        # cannot replace the entire company population or prove the ledger's gross total.
        named = {**reports[0], "namedBillsOnly": True, "rows": reports[0]["rows"][:1]}
        single_plan = {**plan, "sync_id": str(uuid4()), "results": {}}
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=self.scope), mock.patch(
            "apps.tally.routine_financial.company_authority", return_value=decision,
        ), mock.patch("apps.tally.master_sync.require_actual", return_value=self.scope), mock.patch(
            "apps.tally.actual_financial.require_actual", return_value=self.scope,
        ):
            self.assertEqual(publish_group(state, self.scope, decision, terminal, self.first.agent, checkpoint,
                                          single_plan, [named], {ledger_keys[0]: "UNAVAILABLE"})["published"], 1)
        for path in ("overview", "outstanding/summary"):
            summary = self.admin_api().get(f"/api/tally/{path}/", **headers(self.brand))
            self.assertEqual(summary.status_code, 200, summary.data)
            self.assertIsNone(summary.data["total_receivable"])
            coverage = summary.data["receivables_coverage"]
            self.assertEqual(coverage["verified_ledgers"], 11)
            self.assertEqual(coverage["verified_by_currency"], [{"currency": "INR", "receivable": "1100.00", "credit": "550.00"}])

    def test_supplier_ledger_balance_does_not_claim_zero_outstanding(self):
        self.counter.parent_group = self.group
        self.counter.party_type = "SUPPLIER"
        self.counter.save(update_fields=["parent_group", "party_type"])
        balances = [{"ledger_guid": ledger.external_id, "amount": "0.00", "closing_basis": "REPORTED"}
                    for ledger in (self.ledger, self.counter)]
        scope, body, batch, url = self.prepare(actual.LEDGER_BALANCE, balances)
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(body, batch, url, history=False)
            result = self.connector_post(url + "/finalize/")
            self.assertEqual(result.status_code, 200, result.data)

        path = "/api/tally/supplier-payables/"
        admin = self.admin_api()
        listed = admin.get(path, {"part": "ledgers"}, **headers(self.brand))
        self.assertEqual(listed.data["results"], [{"id": self.counter.pk, "name": self.counter.name}])
        detail = admin.get(f"{path}{self.counter.pk}/", **headers(self.brand))
        self.assertEqual(detail.data["coverage"], "UNAVAILABLE")
        self.assertEqual(detail.data["ledger_balance"]["closing"], "0.00")
        self.assertEqual(detail.data["ledger_balance"]["closing_side"], "ZERO")
        self.assertNotIn("ledger", detail.data)
        agent = self.admin_api(self.agent.user)
        self.assertEqual(agent.get(f"{path}{self.counter.pk}/", **headers(self.brand)).status_code, 403)

    def test_scoped_supplier_totals_require_every_ledger_and_the_same_verified_date(self):
        from .models import TallyCustomerOutstanding
        from .supplier_finance import scoped_supplier_overview

        revision, epoch = (self.scope[key] for key in ("workspace_revision", "epoch"))
        run = TallySyncRun.objects.create(company=self.brand, connection=self.first, agent=self.first.agent,
            workspace_revision=revision, source_snapshot_at=self.clock, status="COMPLETED")
        snapshot = TallyOutstandingSnapshot.objects.create(company=self.brand, connection=self.first, sync_run=run,
            snapshot_at=self.clock, status="COMPLETE", reconciliation={"verified": True, FINANCIAL: {
                "capture_type": actual.OUTSTANDING, "source_epoch": epoch, "transport": "XML", "accounting_date": "2026-11-01",
                "ledger_report": True}})
        row = TallyCustomerOutstanding.objects.create(company=self.brand, snapshot=snapshot, ledger=self.counter,
            currency="INR", receivable_amount=12, credit_amount=75, last_synced_at=self.clock,
            source_evidence={"on_account_credit": "3.00", "on_account_receivable": "4.00"})
        suppliers = TallyLedger.objects.filter(pk__in=(self.counter.pk, self.ledger.pk))
        master = {ledger.external_id: {} for ledger in (self.counter, self.ledger)}
        native = self.ledger.external_id
        source = {"accounting_as_of": "2026-11-01", "currency": "INR", "freshness": "FRESH"}
        summarize = lambda: scoped_supplier_overview(self.brand, revision, suppliers, [row])
        with mock.patch("apps.tally.ledger_outstandings.verified_inactive", return_value=({native: "0.00"}, source)), mock.patch(
            "apps.tally.ledger_outstandings.report_dependencies", return_value=(epoch, master, {}, "2026-11-01"),
        ) as dependencies:
            result = summarize()
            self.assertEqual((result["verified_ledgers"], result["coverage"]), (2, "COMPLETE"))
            self.assertEqual(result["currencies"], [{"currency": "INR", "gross_payable": "75.00", "gross_debit": "12.00",
                "on_account_payable": "3.00", "on_account_debit": "4.00"}])
            source["accounting_as_of"] = "2026-11-02"
            self.assertEqual((summarize()["verified_ledgers"], summarize()["currencies"]), (1, []))
            dependencies.return_value = (epoch, master, {self.counter.external_id: self.clock + timedelta(seconds=1)}, "2026-11-02")
            self.assertEqual(summarize()["currencies"], [])
            dependencies.return_value = (epoch, master, {}, "2026-11-02")
            row.source_evidence["report_scope"] = "NAMED_BILLS_ONLY"
            self.assertEqual(summarize()["currencies"], [])

    def test_customer_statement_derives_opening_from_exact_dated_closing_and_movements(self):
        balances = [{"ledger_guid": self.ledger.external_id, "amount": "-45.00", "closing_basis": "REPORTED"},
                    {"ledger_guid": self.counter.external_id, "amount": "45.00", "closing_basis": "REPORTED"}]
        scope, body, batch, url = self.prepare(actual.LEDGER_BALANCE, balances)
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(body, batch, url, history=False)
            self.assertEqual(self.connector_post(url + "/finalize/").status_code, 200)
        scope, body, batch, url = self.prepare(actual.HISTORY, [self.voucher_row()], movement_currency="INR")
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(body, batch, url)
            self.assertEqual(self.connector_post(url + "/finalize/").status_code, 200)
        response = self.admin_api().get(f"/api/tally/ledgers/{self.ledger.pk}/statement/", **headers(self.brand))
        summary = response.data["summary"]
        self.assertEqual((summary["opening"], summary["closing"], summary["opening_basis"]),
                         ("-25.00", "-45.00", "RECONCILED_FROM_CLOSING"))

    def test_imported_invoice_keeps_quantity_rates_tax_and_original_party(self):
        from .customer_ledger import _imported_invoice

        items = [
            {"tally_stock_item_name": "Junior Shirt", "billed_quantity": f"{quantity}.00 pcs",
             "actual_quantity": f"{quantity}.00 pcs", "source_rate": f"{rate}.00/pcs",
             "source_amount": f"{quantity * rate}.00", "discount": "", "hsn": "", "direction": ""}
            for quantity, rate in ((189, 330), (54, 340), (27, 350), (18, 360), (9, 370))
        ]
        source = {"item_lines": items, "entry_mode": "Item Invoice", "voucher_class": "5%", "narration": "Sample note",
                  "party_address": "Original address", "party_gstin": "", "party_name": "Original buyer",
                  "ledger_lines": [
                      {"ledger": "Customer", "amount": "-104990.00", "tax_rate": "", "is_party": True},
                      {"ledger": "IGST 5%", "amount": "4999.50", "tax_rate": "0", "is_party": False},
                      {"ledger": "Rounding", "amount": "0.50", "tax_rate": "0", "is_party": False},
                  ]}
        doc = _imported_invoice(source, "Tally company", "Customer")
        self.assertEqual([item["rate"] for item in doc["item_lines"]], ["330.00", "340.00", "350.00", "360.00", "370.00"])
        self.assertEqual(doc["total_quantity"], "297 pcs")
        self.assertEqual(doc["totals"], {"subtotal": "99990.00", "total": "104990.00"})
        self.assertEqual((doc["taxes"][0]["rate"], doc["taxes"][0]["amount"], doc["rounding"][0]["amount"]), ("5", "4999.50", "0.50"))
        self.assertEqual(doc["customer"], {"name": "Original buyer", "address": "Original address", "gstin": ""})
        self.assertEqual(doc["narration"], "Sample note")
        accounting = _imported_invoice({**source, "entry_mode": "Accounting Invoice", "item_lines": [],
            "ledger_lines": [*source["ledger_lines"], {"ledger": "Sales", "amount": "99990.00", "tax_rate": "", "is_party": False}]},
            "Tally company", "Customer")
        self.assertEqual(accounting["particulars"][0]["ledger"], "Sales")
        self.assertEqual(accounting["totals"], doc["totals"])
        purchase = {**source, "item_lines": [{**item, "source_amount": f"-{item['source_amount']}"} for item in items],
                    "ledger_lines": [dict(row, amount=str(-Decimal(row["amount"]))) for row in source["ledger_lines"]]}
        purchase["ledger_lines"].append({"ledger": "Purchase", "amount": "-99990.00", "tax_rate": "",
                                         "is_party": False, "represented_by_items": True})
        purchase_doc = _imported_invoice(purchase, "Tally company", "Customer", category="purchases")
        self.assertEqual(purchase_doc["totals"], doc["totals"])
        self.assertEqual(purchase_doc["taxes"][0]["amount"], "4999.50")
        self.assertEqual(purchase_doc["charges"], [])

    def test_receipt_from_customer_does_not_display_the_receiving_bank_as_payer(self):
        from .models import TallyLedgerGroup

        self.counter.parent_group = TallyLedgerGroup.objects.create(company=self.brand, connection=self.first,
            external_id=self.company + "-00000003", name="Bank Accounts", path="Bank Accounts")
        self.counter.save(update_fields=["parent_group"])
        row = {**self.voucher_row(), "voucher_type": "Receipt", "party_ledger_guid": self.counter.external_id}
        row["postings"] = [
            {"ledger_guid": ledger.external_id, "amount": amount, "currency": "INR",
             "is_deemed_positive": deemed, "allocations": []}
            for ledger, amount, deemed in ((self.counter, "-20.00", False), (self.ledger, "20.00", True))
        ]
        row["invoice"] = {"source_observed": True, "item_lines": [], "entry_mode": "Accounting Voucher View",
                          "voucher_class": "", "narration": "", "party_name": self.counter.name,
                          "party_address": "", "party_gstin": "",
                          "ledger_lines": [{"ledger": ledger.name, "amount": amount, "tax_rate": "", "is_party": party}
                                           for ledger, amount, party in ((self.counter, "-20.00", True),
                                                                         (self.ledger, "20.00", False))]}
        scope, body, batch, url = self.prepare(actual.HISTORY, [row], movement_currency="INR")
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(body, batch, url)
            finalized = self.connector_post(url + "/finalize/")
            self.assertEqual(finalized.status_code, 200, finalized.data)
        version = TallyFinancialCheckpoint.objects.get().publication.voucher_versions.get()
        path = f"/api/tally/ledgers/{self.ledger.pk}/vouchers/{version.voucher_id}/"
        response = self.admin_api().get(path, {"version": version.pk, "kind": "capture"}, **headers(self.brand))
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual((response.data["customer"]["name"], response.data["bank_ledger"], response.data["receipt_amount"]),
                         (self.ledger.name, self.counter.name, "20.00"))

    def test_unchanged_voucher_backfill_preserves_postings_and_document_reference(self):
        original = {**self.voucher_row(), "voucher_type": "Receipt"}
        scope, body, batch, url = self.prepare(actual.HISTORY, [original], movement_currency="INR")
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(body, batch, url)
            finalized = self.connector_post(url + "/finalize/")
            self.assertEqual(finalized.status_code, 200, finalized.data)
        checkpoint = TallyFinancialCheckpoint.objects.get()
        previous = checkpoint.publication.voucher_versions.get()
        document = f"/api/tally/ledgers/{self.ledger.pk}/vouchers/{previous.voucher_id}/"
        query = {"version": previous.pk, "kind": "capture"}
        api = self.admin_api()
        pending = api.get(document, query, **headers(self.brand))
        self.assertEqual(pending.status_code, 200, pending.data)
        self.assertEqual(pending.data["business"], {"name": self.first.name})
        self.assertEqual(pending.data["source_detail_state"], "PENDING")
        self.assertEqual(pending.data["document_version"], previous.pk)

        details = {"source_observed": True, "entry_mode": "Accounting Voucher View", "voucher_class": "",
                   "narration": "Original receipt narration", "party_name": "Imported party", "party_address": "",
                   "party_gstin": "", "item_lines": [], "ledger_lines": [
                       {"ledger": self.ledger.name, "amount": "-20.00", "tax_rate": "", "is_party": True},
                       {"ledger": self.counter.name, "amount": "20.00", "tax_rate": "", "is_party": False}]}
        restored = {**deepcopy(original), "invoice": details, "voucher_number": "provider-display-renumbered"}
        for post in restored["postings"]:
            post["allocations"] = []
        digest = actual._movement_census({previous.external_id: previous}, ())
        scope, body, batch, url = self.prepare(actual.HISTORY, [restored], movement_currency="INR",
            movement_base=checkpoint.publication.sync_id, census_digest=digest, movement_balances=[])
        publish = actual.publish_vouchers
        with (self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope),
              mock.patch.object(actual, "publish_vouchers", side_effect=lambda run, capture:
                                publish(run, {**capture, "authorization": "enrolled_company"}))):
            self.start_batch(body, batch, url)
            finalized = self.connector_post(url + "/finalize/")
            self.assertEqual(finalized.status_code, 200, finalized.data)
        checkpoint.refresh_from_db()
        current = checkpoint.publication.voucher_versions.get()
        self.assertEqual(checkpoint.record_count, 1)
        self.assertEqual(current.voucher_id, previous.voucher_id)
        self.assertEqual(actual.movement_without_details(current.evidence), previous.evidence)
        loaded = api.get(document, query, **headers(self.brand))
        self.assertEqual(loaded.status_code, 200, loaded.data)
        self.assertEqual(loaded.data["source_detail_state"], "AVAILABLE")
        self.assertEqual(loaded.data["document_version"], current.pk)
        self.assertEqual(loaded.data["narration"], details["narration"])
        exact_old = api.get(document, {**query, "exact": "1"}, **headers(self.brand))
        self.assertEqual(exact_old.status_code, 409, exact_old.data)
        exact_current = api.get(document, {**query, "version": current.pk, "exact": "1"}, **headers(self.brand))
        self.assertEqual(exact_current.status_code, 200, exact_current.data)
        self.assertEqual(exact_current.data["document_version"], current.pk)
        self.assertEqual(actual.voucher_detail_state({"invoice": {**details, "entry_mode": "Item Invoice"}}),
                         "SOURCE_UNAVAILABLE")

    def test_agent_sales_invoice_exposes_only_the_assigned_customers_invoice(self):
        voucher = {**self.voucher_row(), "voucher_type": "Regional Sales Invoice"}
        item = {"tally_stock_item_name": "Sample shirt", "billed_quantity": "2 pcs",
                "actual_quantity": "2 pcs", "source_rate": "10.00/pcs",
                "source_amount": "19.00", "discount": "5", "hsn": "", "direction": "OUT"}
        voucher["invoice"] = {
            "source_observed": True, "entry_mode": "Item Invoice", "voucher_class": "",
            "party_name": self.ledger.name, "party_address": "", "party_gstin": "",
            "narration": "Private accounting notes", "item_lines": [item],
            "ledger_lines": [
                {"ledger": self.ledger.name, "amount": "-20.00", "is_party": True, "tax_rate": ""},
                {"ledger": "CGST", "amount": "0.48", "is_party": False, "tax_rate": "2.5"},
                {"ledger": "SGST", "amount": "0.48", "is_party": False, "tax_rate": "2.5"},
                {"ledger": "Round Off", "amount": "0.04", "is_party": False, "tax_rate": ""},
            ],
        }
        scope, body, batch, url = self.prepare(actual.HISTORY, [voucher], movement_currency="INR")
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(body, batch, url)
            finalized = self.connector_post(url + "/finalize/")
            self.assertEqual(finalized.status_code, 200, finalized.data)
        version = TallyFinancialCheckpoint.objects.get().publication.voucher_versions.get()
        path = f"/api/tally/ledgers/{self.ledger.pk}/vouchers/{version.voucher_id}/"
        query = {"version": version.pk, "kind": "capture", "customer": self.customer.pk}
        agent = self.admin_api(self.agent.user)
        response = agent.get(path, query, **headers(self.brand))
        self.assertEqual(response.status_code, 200, response.data)
        document = response.data
        self.assertEqual(document["category"], "other")
        self.assertEqual(document["source_detail_state"], "AVAILABLE")
        self.assertEqual(document["voucher_format"], "Item Invoice")
        self.assertEqual(document["item_lines"][0]["quantity_pieces"], "2")
        self.assertEqual(document["item_lines"][0]["discount"], "5")
        self.assertEqual(document["totals"], {"subtotal": "19.00", "total": "20.00"})
        self.assertEqual(document["rounding"][0]["amount"], "0.04")
        self.assertEqual([tax["amount"] for tax in document["taxes"]], ["0.48", "0.48"])
        self.assertIsNone(document["narration"])
        self.assertEqual({posting["ledger_name"] for posting in document["postings"]}, {self.ledger.name})
        self.assertEqual(agent.get(path, {**query, "customer": self.customer.pk + 1},
                                   **headers(self.brand)).status_code, 404)

    def test_open_customer_invoice_follows_a_cancelled_capture(self):
        original = {**self.voucher_row(), "voucher_type": "Sales"}
        cancelled = {**original, "alter_id": original["alter_id"] + 1, "state": "CANCELLED",
                     "accounting_effect": "NON_ACCOUNTING", "postings": []}
        old_version = None
        for voucher in (original, cancelled):
            scope, body, batch, url = self.prepare(actual.HISTORY, [voucher], movement_currency="INR")
            with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
                self.start_batch(body, batch, url)
                finalized = self.connector_post(url + "/finalize/")
                self.assertEqual(finalized.status_code, 200, finalized.data)
            if old_version is None:
                old_version = TallyFinancialCheckpoint.objects.get().publication.voucher_versions.get()
        query = {"version": old_version.pk, "kind": "capture", "customer": self.customer.pk}
        path = f"/api/tally/ledgers/{self.ledger.pk}/vouchers/{old_version.voucher_id}/"
        api = self.admin_api()
        self.assertEqual(api.get(path, query, **headers(self.brand)).status_code, 409)
        current = api.get(path, {**query, "latest": "1"}, **headers(self.brand))
        self.assertEqual(current.status_code, 200, current.data)
        self.assertEqual((current.data["state"], current.data["accounting_effect"], current.data["postings"]),
                         ("CANCELLED", "NON_ACCOUNTING", []))

    def test_customer_statement_export_and_voucher_documents(self):
        from apps.business.datasets import commercial_operation

        rows = []
        for index in range(61):
            row = self.voucher_row()
            row.update(voucher_guid=f"{self.company}-{0x1000 + index:08x}", master_id=100 + index)
            row["voucher_type"] = ("Receipt", "Receipt", "Bank settlement")[index] if index < 3 else "Journal"
            rows.append(row)
        bank_receipt = rows[0]
        bank_receipt["party_ledger_guid"] = self.counter.external_id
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
        activity = api.get(f"/api/tally/customers/{self.customer.pk}/outstanding/",
                           {"report": "financial", "part": "vouchers", "category": "RECEIPT"}, **request_headers)
        self.assertEqual(activity.status_code, 200, activity.data)
        receipt = next(row for row in activity.data["results"] if row["voucher_guid"] == bank_receipt["voucher_guid"])
        self.assertEqual(receipt["ledger_guid"], self.ledger.external_id)
        self.assertEqual(receipt["customer_posting_amount"], "-20.00")
        self.assertEqual(receipt["allocation_coverage"], "UNSUPPORTED")
        self.assertEqual(receipt["allocations"], [])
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
        with mock.patch("apps.tally.customer_ledger.qualified_catalog", return_value={
            "categories": {"bank settlement": "payments"}, "run": "test-classification",
        }):
            payments = api.get(path, {"category": "payment_activity", "search": "duplicate"}, **request_headers)
        self.assertEqual(payments.status_code, 200, payments.data)
        self.assertEqual(payments.data["count"], 3)
        self.assertEqual({row["category"] for row in payments.data["results"]}, {"receipts", "payments"})
        self.assertIsNone(payments.data["summary"]["outstanding"])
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
        voucher_query = {"report": "financial", "part": "vouchers", "category": "RECEIPT"}
        assigned_activity = agent.get(f"/api/tally/customers/{self.customer.pk}/outstanding/",
                                      voucher_query, **request_headers)
        self.assertEqual(assigned_activity.status_code, 200, assigned_activity.data)
        self.assertEqual({row["ledger_guid"] for row in assigned_activity.data["results"]}, {self.ledger.external_id})
        self.assertIn(bank_receipt["voucher_guid"], {row["voucher_guid"] for row in assigned_activity.data["results"]})
        self.assertEqual(agent.get(path, assigned, **request_headers).status_code, 200)
        self.assertEqual(agent.get(path, **request_headers).status_code, 404)
        other, other_ledger = self.linked_customer("Unassigned customer")
        other.tally_ancestry = []
        other.save(update_fields=["tally_ancestry"])
        self.assertEqual(agent.get(f"/api/tally/ledgers/{other_ledger.pk}/statement/",
                                   {"customer": other.pk}, **request_headers).status_code, 404)
        self.assertEqual(agent.get(f"/api/tally/customers/{other.pk}/outstanding/", voucher_query,
                                   **request_headers).status_code, 404)
        for row in filtered.data["results"]:
            document = f"/api/tally/ledgers/{self.ledger.pk}/vouchers/{row['id']}/"
            args = {**assigned, "version": row["version"], "kind": row["kind"]}
            detail = agent.get(document, args, **request_headers)
            self.assertEqual(detail.status_code, 200, detail.data)
            self.assertEqual(detail.data["voucher_number"], "duplicate-number")
            self.assertEqual(detail.data["receipt_amount"], "20.00")
            self.assertIsNone(detail.data["bank_ledger"])
            self.assertEqual(detail.data["source_detail_state"], "RESTRICTED")
            self.assertEqual({p["ledger_name"] for p in detail.data["postings"]}, {self.ledger.name})
            self.assertEqual(detail.data["allocations"], [])
            self.assertEqual(detail.data["item_lines"], [])
            self.assertEqual(agent.get(document, {**args, "version": 999999}, **request_headers).status_code, 409)
            self.assertEqual(agent.get(f"/api/tally/ledgers/{other_ledger.pk}/vouchers/{row['id']}/",
                                       {**args, "customer": other.pk}, **request_headers).status_code, 404)

        self.counter.is_customer = True
        self.counter.save(update_fields=["is_customer"])
        protected = agent.get(document, args, **request_headers)
        self.assertEqual(protected.status_code, 200, protected.data)
        self.assertEqual(protected.data["receipt_amount"], "20.00")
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

    def test_movement_observes_a_regularized_invoice_without_rewriting_verified_execution(self):
        movement = self.voucher_row()
        movement["reference_number"] = "INV-13-01"
        movement["invoice"] = {"source_observed": True, "entry_mode": "Accounting Voucher View",
            "voucher_class": "", "narration": "", "party_name": self.ledger.name,
            "party_address": "", "party_gstin": "", "item_lines": [], "ledger_lines": [
                {"ledger": self.ledger.name, "amount": "-20.00", "tax_rate": "", "is_party": True},
                {"ledger": self.counter.name, "amount": "20.00", "tax_rate": "", "is_party": False},
            ]}
        original = TallyVoucher.objects.create(company=self.brand, connection=self.first,
            external_id=movement["voucher_guid"], reference_number=movement["reference_number"],
            source_transport="XML", alter_id=72, is_optional=True, raw_xml="Original readback")
        job = self.job
        job.invoice_number = original.reference_number
        job.verified_at = self.clock
        job.tally_voucher_identifier = original.external_id.upper()
        job.status = "OPTIONAL_PENDING"
        job.invoice_snapshot = {"source_epoch": self.scope["epoch"]}
        job.reconciliation_details = {"creation_receipt": {"master_id": movement["master_id"], "company_guid": self.company}}
        job.save()
        original_values = TallyVoucher.objects.values().get(pk=original.pk)
        job_values = TallyInvoiceSyncJob.objects.values().get(pk=job.pk)
        admin = self.admin_api()
        sync_path = "/api/sync/snapshot/"
        sync_params = {"entity": "orders", "protocol": 2, "profile": "native-history-v1"}
        initial = admin.get(sync_path, sync_params, **headers(self.brand))
        self.assertEqual(initial.status_code, 200, initial.data)
        order, = initial.data["rows"]
        self.assertNotIn("retained_document", order["dispatch_invoices"][0])
        since = {**sync_params, "since": initial.data["cursor"], "scope": initial.data["scope"]}

        mismatched = {**movement, "reference_number": "Different reference"}
        scope, start, batch, url = self.prepare(actual.HISTORY, [mismatched], movement_currency="INR")
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(start, batch, url)
            self.assertEqual(self.connector_post(url + "/finalize/").status_code, 409)
            self.assertFalse(TallyFinancialCheckpoint.objects.exists())
        self.assertEqual(admin.get(sync_path, since, **headers(self.brand)).data["rows"], [])

        scope, start, batch, url = self.prepare(actual.HISTORY, [movement], movement_currency="INR")
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(start, batch, url)
            started = perf_counter()
            response = self.connector_post(url + "/finalize/")
            finalize_ms = (perf_counter() - started) * 1000
            self.assertEqual(response.status_code, 200, response.data)
        version = TallyVoucherVersion.objects.get(disposition="VERIFIED")
        self.assertEqual((version.voucher_id, version.evidence["state"]), (original.pk, "REGULAR"))
        self.assertEqual(TallyFinancialCheckpoint.objects.get().publication_id, version.run_id)
        self.assertEqual(TallyVoucher.objects.values().get(pk=original.pk), original_values)
        self.assertEqual(TallyInvoiceSyncJob.objects.values().get(pk=job.pk), job_values)
        started = perf_counter()
        delta = admin.get(sync_path, since, **headers(self.brand))
        delta_ms = (perf_counter() - started) * 1000
        self.assertEqual(delta.status_code, 200, delta.data)
        if os.environ.get("STOCKFLOW_P07_TIMINGS"):
            print(f"P07 finalize {finalize_ms:.1f}ms, native delta {delta_ms:.1f}ms, {len(delta.content)} bytes")
        retained, = delta.data["rows"]
        self.assertEqual(retained["id"], self.order.pk)
        self.assertEqual(retained["dispatch_invoices"][0]["retained_document"],
                         {"ledger": self.ledger.pk, "version": version.pk, "voucher": original.pk})
        self.assertFalse(delta.data["removed_ids"])
        empty = admin.get(sync_path, {**since, "since": delta.data["cursor"]}, **headers(self.brand))
        self.assertEqual(empty.data["rows"], [])
        current_voucher = actual.current_invoice_voucher(job)
        self.assertEqual((current_voucher["state"], current_voucher["number"]), ("REGULAR", movement["voucher_number"]))
        job.invoice_snapshot = {"source_epoch": str(uuid4())}
        self.assertIsNone(actual.current_invoice_voucher(job))
        listed = admin.get("/api/tally/vouchers/", {"ledger": self.counter.pk}, **headers(self.brand))
        self.assertEqual(listed.status_code, 200, listed.data)
        row, = listed.data["results"]
        self.assertEqual((row["id"], row["is_optional"], row["voucher_number"]),
                         (original.pk, False, movement["voucher_number"]))
        detail = admin.get(f"/api/tally/vouchers/{original.pk}/", **headers(self.brand))
        self.assertEqual(detail.status_code, 200, detail.data)
        self.assertEqual(detail.data["financial_verification"], "VERIFIED_FINANCIAL")
        self.assertEqual(len(detail.data["postings"]), 3)
        self.assertFalse(detail.data.get("raw_xml"))
        self.assertNotIn("allocations", detail.data["postings"][0])

        closing_rows = [
            {"ledger_guid": self.ledger.external_id, "amount": "-20.00", "closing_basis": "REPORTED"},
            {"ledger_guid": self.counter.external_id, "amount": "20.00", "closing_basis": "REPORTED"},
        ]
        scope, start, batch, url = self.prepare(actual.LEDGER_BALANCE, closing_rows)
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(start, batch, url, history=False)
            response = self.connector_post(url + "/finalize/")
            self.assertEqual(response.status_code, 200, response.data)
        statement = f"/api/tally/ledgers/{self.ledger.pk}/statement/"
        current = admin.get(statement, **headers(self.brand)).data["summary"]
        self.assertEqual((current["closing"], current["closing_basis"]), ("-20.00", "TALLY_REPORTED"))
        self.assertEqual((current["opening"], current["opening_basis"]), ("0.00", "RECONCILED_FROM_CLOSING"))
        earlier = admin.get(statement, {"from": "2026-04-01", "to": "2026-10-31"}, **headers(self.brand)).data["summary"]
        self.assertEqual((earlier["opening"], earlier["closing"]), ("0.00", "-20.00"))

    def test_reactivated_finance_reuses_the_exact_archived_execution_without_rewriting_it(self):
        movement = {**self.voucher_row(), "reference_number": "retained execution"}
        original = TallyVoucher.objects.create(company=self.brand, connection=self.first,
            external_id=movement["voucher_guid"], reference_number=movement["reference_number"],
            source_transport="XML", is_optional=True, raw_xml="Original readback")
        job = self.job
        initial_revision = self.scope["workspace_revision"]
        claim = {"job_id": job.pk, "brand_id": self.brand.pk, "dataset_id": self.a.pk,
                 "connection_id": self.first.pk, "workspace_revision": initial_revision,
                 "company_guid": self.company, "operation": "OPTIONAL_SALES"}
        receipt = {"master_id": movement["master_id"], "company_guid": self.company,
                   "created": 1, "altered": 0, "deleted": 0, "errors": 0, "exceptions": 0}
        readback = {"master_id": receipt["master_id"], "company_guid": self.company,
                    "voucher_guid": original.external_id, "optional": True}
        report = {"scope": claim, "status": "OPTIONAL_PENDING", "receipt": receipt, "readback": readback}
        details = {"synthetic_claim": claim, "creation_receipt": receipt, "creation_readback": readback,
                   "voucher_id": original.pk, "master_id": receipt["master_id"], "verified": True,
                   "installed_transport": {"window": str(uuid4())}, "report_sha256": canonical_hash(report)}
        snapshot = {"source_epoch": self.scope["epoch"], "external_reference": original.reference_number}
        TallyInvoiceSyncJob.objects.filter(pk=job.pk).update(verified_at=self.clock, status="OPTIONAL_PENDING",
            tally_voucher_identifier=original.external_id.upper(), invoice_snapshot=snapshot, reconciliation_details=details)
        original_values = TallyVoucher.objects.values().get(pk=original.pk)

        def finalize(row, expected):
            scope, start, batch, url = self.prepare(actual.HISTORY, [row], movement_currency="INR")
            with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
                self.start_batch(start, batch, url)
                response = self.connector_post(url + "/finalize/")
                self.assertEqual(response.status_code, expected, response.data)

        finalize(movement, 200)
        previous = TallyVoucherVersion.objects.get(disposition="VERIFIED")
        advance_workspace_revision(tenant=self.brand, expected_revision=initial_revision)
        revision = self.scope["workspace_revision"] = operating_context(self.brand.pk).provenance
        for bad_scope, bad_details, observed in (
            (snapshot, details, {**movement, "reference_number": "another reference"}),
            (snapshot, details, {**movement, "alter_id": movement["alter_id"] - 1}),
            ({**snapshot, "source_epoch": str(uuid4())}, details, movement),
            (snapshot, {**details, "report_sha256": "f" * 64}, movement),
        ):
            TallyInvoiceSyncJob.objects.filter(pk=job.pk).update(invoice_snapshot=bad_scope, reconciliation_details=bad_details)
            finalize(observed, 409)
            self.assertFalse(TallyFinancialCheckpoint.objects.filter(workspace_revision=revision).exists())
        TallyInvoiceSyncJob.objects.filter(pk=job.pk).update(invoice_snapshot=snapshot, reconciliation_details=details)
        accepted_job = TallyInvoiceSyncJob.objects.values().get(pk=job.pk)
        finalize({**movement, "voucher_number": "renumbered by Tally"}, 200)

        checkpoint = TallyFinancialCheckpoint.objects.get(workspace_revision=revision, connection=self.first)
        version = checkpoint.publication.voucher_versions.get(disposition="VERIFIED")
        self.assertEqual((checkpoint.record_count, version.voucher_id, version.evidence["voucher_number"]),
                         (1, original.pk, "renumbered by Tally"))
        self.assertEqual(TallyVoucher.objects.values().get(pk=original.pk), original_values)
        self.assertEqual(TallyInvoiceSyncJob.objects.values().get(pk=job.pk), accepted_job)
        self.assertEqual(TallyVoucherVersion.objects.get(pk=previous.pk).evidence, previous.evidence)

    def test_new_approved_financial_period_extends_the_same_baseline(self):
        original = self.voucher_row()
        added = {**original, "voucher_guid": self.company + "-000001ac", "master_id": 32, "voucher_date": "2026-11-02"}
        for records, end, expected in (([original], "2026-11-01", 200), ([original, added], "2026-11-03", 200),
                                      ([original, added], "2026-11-02", 409)):
            scope, start, batch, url = self.prepare(actual.HISTORY, records, movement_currency="INR", period_end=end)
            with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
                self.start_batch(start, batch, url)
                response = self.connector_post(url + "/finalize/")
                self.assertEqual(response.status_code, expected, response.data)
        checkpoint = TallyFinancialCheckpoint.objects.get()
        self.assertEqual((checkpoint.source["period_end"], checkpoint.record_count, checkpoint.cursor), ("2026-11-03", 2, 0))
        self.assertNotEqual(checkpoint.baseline_id, checkpoint.publication_id)
        self.assertEqual(TallyVoucherVersion.objects.filter(disposition="VERIFIED").count(), 2)
        self.assertEqual(TallyVoucherVersion.objects.filter(disposition="REPLAY").count(), 1)

    def test_future_nonposting_anchor_survives_an_independent_publication_and_is_retried(self):
        from rest_framework.exceptions import ValidationError

        original = {**self.voucher_row(), "voucher_guid": self.company + "-0000001f",
                    "state": "OPTIONAL", "accounting_effect": "NON_ACCOUNTING", "postings": []}
        second = {**original, "voucher_guid": self.company + "-00000020", "master_id": 32}
        scope, start, batch, url = self.prepare(actual.HISTORY, [original, second], movement_currency="INR")
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(start, batch, url)
            self.assertEqual(self.connector_post(url + "/finalize/").status_code, 200)
        TallyVoucherType.objects.create(company=self.brand, connection=self.first,
                                       external_id=self.company + "-00000010", name="Journal")
        decision = SimpleNamespace(pk=99, details={"scope": {"company_guid": self.company},
                                                 "authorization": "enrolled_company"})
        fields = ("voucher_guid", "master_id", "alter_id", "voucher_date", "voucher_type", "state")
        deferred = {**{field: original[field] for field in fields}, "voucher_date": "2026-11-02",
                    "alter_id": 74, "state": "REGULAR", "detail_sha256": "c" * 64}
        edited = {**second, "alter_id": 74, "voucher_number": "edited-optional"}
        regular = {**self.voucher_row(), "voucher_guid": original["voucher_guid"], "alter_id": deferred["alter_id"],
                   "voucher_date": deferred["voucher_date"]}
        months = [{"debit": "0.00", "credit": "0.00", "closing": "0.00"}] * 7
        reports = [{"ledger_guid": ledger.external_id, "opening": "0.00", "report_sha256": "a" * 64,
                    "months": [*months, {"debit": debit, "credit": credit, "closing": closing}]}
                   for ledger, debit, credit, closing in ((self.ledger, "-20.00", "0.00", "-20.00"),
                                                          (self.counter, "0.00", "20.00", "20.00"))]
        with mock.patch.object(actual, "require_actual", return_value=self.scope), mock.patch.object(
            routine_financial, "company_authority", return_value=decision,
        ):
            for change, retained, future, end, balances in (
                (edited, original, [deferred], "2026-11-01", []),
                (regular, edited, [], "2026-11-02", reports),
            ):
                checkpoint = TallyFinancialCheckpoint.objects.get()
                stamp = timezone.now()
                intent = {"connected": True, "request": 123, "nonce": str(uuid4()), "sync_id": str(uuid4()),
                          "started_at": (stamp - timedelta(seconds=1)).isoformat()}
                census = sorted((change, retained), key=lambda row: row["voucher_guid"])
                observation = {"Company": self.company, "Epoch": self.scope["epoch"],
                               "Publication": str(checkpoint.publication.sync_id), "From": "2026-04-01", "To": end,
                               "ObservedAt": stamp.isoformat(), "Currency": "INR", "VoucherCount": 2,
                               "Vouchers": [change], "AffectedLedgers": balances, "FutureVouchers": future,
                               "CensusSha256": canonical_hash([[row[key] for key in fields] for row in census]),
                               "ReferenceSha256": "b" * 64}
                payload = {"authority": decision.pk, "connection": self.first.pk, "request": intent["request"],
                           "nonce": intent["nonce"], "voucher_types": ["Journal"], "observation": observation}
                if future:
                    for invalid in ({**deferred, "voucher_date": end},
                                    {**deferred, "alter_id": original["alter_id"]},
                                    {**deferred, "master_id": second["master_id"]}):
                        with self.assertRaises(ValidationError):
                            routine_financial.connected_plan({**payload, "observation": {
                                **observation, "FutureVouchers": [invalid]}}, intent, self.first, self.scope, decision, checkpoint)
                plan = routine_financial.connected_plan(payload, intent, self.first, self.scope, decision, checkpoint)
                self.assertEqual(plan["start"][FINANCIAL].get("future_vouchers", []), future)
                serializer = SyncStartSerializer(data=plan["start"])
                serializer.is_valid(raise_exception=True)
                run, _ = start_sync(self.first, self.first.agent, {**serializer.validated_data,
                    "_routine_finance": {**plan, "epoch": self.scope["epoch"], "request": intent["request"]}})
                serializer = ActualVoucherBatchInput(data=plan["batches"][0])
                serializer.is_valid(raise_exception=True)
                actual.stage(run, self.first.agent, serializer.validated_data, actual.HISTORY)
                self.assertEqual(finalize_sync(run, actor=self.first.agent).status, "COMPLETED")
                self.assertEqual(TallyVoucher.objects.filter(connection=self.first).count(), 2)
                self.assertEqual(TallyFinancialCheckpoint.objects.get().cursor, 0)
                if future:
                    revision = self.scope["workspace_revision"]
                    cutoff = timezone.make_aware(datetime(2026, 11, 2))
                    last = cutoff - timedelta(minutes=10)
                    normal = last + timedelta(minutes=30)
                    requests = TallySyncRequest.objects.filter(connection=self.first, workspace_revision=revision)
                    self.assertEqual(scheduling.future_financial_due(self.first, requests, revision, last, normal), cutoff)
                    terminal = requests.create(company=self.brand, connection=self.first, workspace_revision=revision,
                                               status="COMPLETED", completed_at=last, scheduling={"origin": "scheduled"})
                    routine_financial.record_no_change_financial_coverage(
                        {}, terminal, {"To": end}, {"publication_id": run.pk})
                    self.assertEqual(scheduling.future_financial_due(self.first, requests, revision, last, normal), normal)
                active = {row.external_id: row.evidence for row in actual.retained_financial_versions(
                    self.first.pk, self.scope["workspace_revision"], self.scope["epoch"])}
                self.assertEqual(active[retained["voucher_guid"]]["alter_id"], retained["alter_id"])
                self.assertEqual(active[change["voucher_guid"]]["state"], change["state"])

    def test_older_settlement_edit_stays_pending_after_a_newer_publication(self):
        from types import SimpleNamespace
        from .ledger_outstandings import changed_party_ledgers

        original = self.voucher_row()
        changed = deepcopy(original)
        changed["alter_id"] += 1
        changed["postings"][0]["allocations"][0]["bill_reference"] = "Changed reference"
        for record in (original, changed):
            scope, start, batch, url = self.prepare(actual.HISTORY, [record], movement_currency="INR")
            with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
                self.start_batch(start, batch, url)
                response = self.connector_post(url + "/finalize/")
                self.assertEqual(response.status_code, 200, response.data)
        checkpoint = TallyFinancialCheckpoint.objects.get()
        change_date = checkpoint.publication.completed_at
        scope, start, batch, url = self.prepare(actual.HISTORY, [changed], movement_currency="INR", period_end="2026-11-02")
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(start, batch, url)
            response = self.connector_post(url + "/finalize/")
            self.assertEqual(response.status_code, 200, response.data)
        checkpoint.refresh_from_db()
        state = SimpleNamespace(connection_id=self.first.pk, workspace_revision=self.scope["workspace_revision"])
        scope = {"epoch": checkpoint.source["epoch"]}
        pending = changed_party_ledgers(state, scope, checkpoint, checkpoint.baseline.completed_at)
        self.assertEqual(pending[self.ledger.external_id], change_date)
        self.assertEqual(changed_party_ledgers(state, scope, checkpoint, change_date), {})

        _, new_ledger = self.linked_customer("Amended voucher destination")
        new_ledger.external_id = self.company + "-00000003"
        new_ledger.save(update_fields=["external_id"])
        moved = deepcopy(changed)
        moved["alter_id"] += 1
        moved["party_ledger_guid"] = new_ledger.external_id
        for posting in moved["postings"]:
            if posting["ledger_guid"] == self.ledger.external_id:
                posting["ledger_guid"] = new_ledger.external_id
        approval, start, batch, url = self.prepare(actual.HISTORY, [moved], movement_currency="INR", period_end="2026-11-02")
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=approval):
            self.start_batch(start, batch, url)
            response = self.connector_post(url + "/finalize/")
            self.assertEqual(response.status_code, 200, response.data)
        checkpoint.refresh_from_db()
        affected = changed_party_ledgers(state, scope, checkpoint, change_date)
        self.assertEqual(set(affected), {self.ledger.external_id, new_ledger.external_id})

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

    def test_reviewed_movement_display_change_preserves_history_at_same_alter_id(self):
        original = self.voucher_row()
        corrected = {**original, "voucher_type": "JOURNAL", "voucher_number": "renumbered"}
        base = None
        fields = ("voucher_guid", "master_id", "alter_id", "voucher_date", "voucher_type", "state")
        for row in (original, corrected):
            digest = canonical_hash([[row[field] for field in fields]])
            scope, body, batch, url = self.prepare(actual.HISTORY, [row], movement_currency="INR",
                                                  movement_base=base, census_digest=digest, movement_balances=[])
            with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
                self.start_batch(body, batch, url)
                result = self.connector_post(url + "/finalize/")
                self.assertEqual(result.status_code, 200, result.data)
            base = body["sync_id"]
        self.assertEqual(list(TallyVoucherVersion.objects.filter(disposition="VERIFIED").order_by("pk")
                              .values_list("evidence__voucher_number", flat=True)), ["duplicate-number", "renumbered"])
        checkpoint = TallyFinancialCheckpoint.objects.get()
        statement = self.admin_api().get(f"/api/tally/ledgers/{self.ledger.pk}/statement/", **headers(self.brand))
        self.assertEqual(statement.data["summary"]["debit"], "20.00")

        changed = deepcopy(corrected)
        changed["postings"][0]["amount"] = "-15.00"
        changed["postings"][2]["amount"] = "25.00"
        scope, body, batch, url = self.prepare(actual.HISTORY, [changed], movement_currency="INR")
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(body, batch, url)
            self.assertEqual(self.connector_post(url + "/finalize/").status_code, 409)
        self.assertEqual(TallyFinancialCheckpoint.objects.get().publication_id, checkpoint.publication_id)
        changed["alter_id"] += 1
        digest = canonical_hash([[changed[field] for field in fields]])
        scope, body, batch, url = self.prepare(actual.HISTORY, [changed], movement_currency="INR",
                                              movement_base=base, census_digest=digest, movement_balances=[])
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(body, batch, url)
            self.assertEqual(self.connector_post(url + "/finalize/").status_code, 409)
        self.assertEqual(TallyFinancialCheckpoint.objects.get().publication_id, checkpoint.publication_id)

    def test_reviewed_delta_publishes_only_changed_details_against_the_current_full_census(self):
        initial = self.voucher_row()
        _, unchanged = self.linked_customer("Unchanged ledger")
        unchanged.external_id = self.company + "-00000201"
        unchanged.save(update_fields=["external_id"])
        previous_balances = [
            {"ledger_guid": ledger.external_id, "amount": amount, "opening_balance": "0.00", "closing_basis": "REPORTED"}
            for ledger, amount in ((self.ledger, "-20.00"), (self.counter, "20.00"))
        ] + [{"ledger_guid": unchanged.external_id, "amount": "-125.00", "opening_balance": "-125.00",
              "closing_basis": "REPORTED"}]
        scope, body, batch, url = self.prepare(actual.LEDGER_BALANCE, previous_balances)
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(body, batch, url, history=False)
            self.assertEqual(self.connector_post(url + "/finalize/").status_code, 200)
        scope, body, batch, url = self.prepare(actual.HISTORY, [initial], movement_currency="INR")
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(body, batch, url)
            self.assertEqual(self.connector_post(url + "/finalize/").status_code, 200)
        cp = TallyFinancialCheckpoint.objects.get()
        base = cp.publication.sync_id
        extra = {**initial, "voucher_guid": self.company + "-0000000f", "master_id": 15,
                 "alter_id": initial["alter_id"] + 1, "voucher_number": "new-voucher"}
        optional = {**extra, "voucher_guid": self.company + "-00000010", "master_id": 16,
                    "alter_id": extra["alter_id"] + 1, "state": "OPTIONAL", "accounting_effect": "NON_ACCOUNTING"}
        fields = ("voucher_guid", "master_id", "alter_id", "voucher_date", "voucher_type", "state")
        digest = canonical_hash([[row[field] for field in fields]
                                 for row in sorted([initial, extra, optional], key=lambda row: row["voucher_guid"])])
        reports = []
        for ledger, debit, credit, closing in ((self.ledger, "-40.00", "0.00", "-40.00"),
                                                (self.counter, "0.00", "40.00", "40.00")):
            zero = {"debit": "0.00", "credit": "0.00", "closing": "0.00"}
            months = [deepcopy(zero) for _ in range(8)]
            months[5] = {"debit": debit, "credit": credit, "closing": closing}
            months[6:] = [{**zero, "closing": closing}, {**zero, "closing": closing}]
            reports.append({"ledger_guid": ledger.external_id, "opening": "0.00", "months": months,
                            "report_sha256": "e" * 64})
        wrong = deepcopy(reports)
        wrong[0]["months"][7]["closing"] = "0.00"
        for candidate, evidence, status in (("0" * 64, reports, 409), (digest, wrong, 409), (digest, reports, 200)):
            scope, body, batch, url = self.prepare(actual.HISTORY, [extra, optional], movement_currency="INR",
                                                  movement_base=base, census_digest=candidate, movement_balances=evidence)
            with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
                self.start_batch(body, batch, url)
                self.assertEqual(self.connector_post(url + "/finalize/").status_code, status)
                if status == 200:
                    self.assertTrue(self.connector_post(url + "/vouchers/", batch).data["duplicate"])
                    self.assertEqual(self.connector_post(url + "/finalize/").status_code, 200)
            cp.refresh_from_db()
            self.assertEqual(cp.record_count, 3 if status == 200 else 1)
        self.assertEqual(cp.cursor, 0)
        self.assertEqual(cp.publication.voucher_versions.count(), 2)
        self.assertEqual(cp.publication.snapshot.customer_outstandings.count(), 2)
        statement = self.admin_api().get(f"/api/tally/ledgers/{self.ledger.pk}/statement/", **headers(self.brand))
        self.assertEqual(statement.data["count"], 3)
        self.assertEqual(statement.data["summary"]["debit"], "40.00")
        self.assertEqual(statement.data["summary"]["closing"], "-40.00")
        with transaction.atomic():
            # Park the exact dataset and retain the enabled connector, as in a year switch.
            from apps.business.models import CommercialDataset

            CommercialDataset.objects.filter(pk=self.a.pk).update(status="ARCHIVED", archived_at=timezone.now())
            path = "/api/tally/outstanding/summary/"
            params = {"report": "archive", "company": self.brand.pk, "part": "vouchers",
                      "dataset": self.a.pk, "connection": self.first.pk, "component": actual.HISTORY,
                      "capture": str(cp.publication.sync_id)}
            history = self.admin_api().get(path, params, **headers(self.brand))
            self.assertEqual(history.status_code, 200, history.data)
            self.assertEqual({row["voucher_guid"] for row in history.data["results"]},
                             {initial["voucher_guid"], extra["voucher_guid"], optional["voucher_guid"]})
            retained = next(row for row in history.data["results"] if row["voucher_guid"] == initial["voucher_guid"])
            document_params = {**params, "part": "voucher_document", "version": retained["version_id"]}
            document = self.admin_api().get(path, document_params, **headers(self.brand))
            self.assertEqual(document.status_code, 200, document.data)
            self.assertEqual(document.data["document"]["voucher_number"], initial["voucher_number"])
            self.assertEqual(document.data["document"]["business"]["name"], self.first.name)
            self.assertCountEqual(
                [(row["ledger_name"], row["debit"], row["credit"], row["currency"])
                 for row in document.data["document"]["postings"]],
                [(self.ledger.name, "10.00", "0.00", "INR")] * 2
                + [(self.counter.name, "0.00", "20.00", "INR")],
            )
            self.assertEqual(self.admin_api(self.agent.user).get(path, document_params, **headers(self.brand)).status_code, 403)
            self.assertEqual(self.admin_api().get(path, {**document_params, "version": 999999},
                                                 **headers(self.brand)).status_code, 404)
            self.assertEqual(self.admin_api().get(path, {**params, "from": "2027-04-01", "to": "2028-03-31"},
                                                 **headers(self.brand)).data["count"], 0)
            balances = self.admin_api().get(path, {**params, "part": "balances", "component": actual.LEDGER_BALANCE},
                                           **headers(self.brand))
            self.assertEqual(balances.status_code, 200, balances.data)
            self.assertEqual(balances.data["results"][0]["signed_amount"], "-40.00")
            transaction.set_rollback(True)
        scope, body, batch, url = self.prepare(actual.HISTORY, [extra, optional], movement_currency="INR",
                                              movement_base=base, census_digest=digest, movement_balances=reports)
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(body, batch, url)
            self.assertEqual(self.connector_post(url + "/finalize/").status_code, 409)
        self.assertEqual(TallyFinancialCheckpoint.objects.get().publication_id, cp.publication_id)

        # A later Optional-only delta has no affected-ledger report to replace the witness.
        new_optional = {**optional, "voucher_guid": self.company + "-00000011", "master_id": 17,
                        "alter_id": optional["alter_id"] + 1, "voucher_date": "2026-11-02"}
        rows = [initial, extra, optional, new_optional]
        digest = canonical_hash([[row[field] for field in fields]
                                 for row in sorted(rows, key=lambda row: row["voucher_guid"])])
        scope, body, batch, url = self.prepare(actual.HISTORY, [new_optional], movement_currency="INR",
                                              period_end="2026-11-02", movement_base=cp.publication.sync_id,
                                              census_digest=digest, movement_balances=[])
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(body, batch, url)
            self.assertEqual(self.connector_post(url + "/finalize/").status_code, 200)
        path = f"/api/tally/ledgers/{self.ledger.pk}/statement/"
        statement = self.admin_api().get(path, **headers(self.brand)).data
        self.assertEqual(statement["summary"]["opening"], "0.00")
        self.assertEqual(statement["summary"]["closing"], "-40.00")
        self.assertEqual(statement["summary"]["latest_as_of"], "2026-11-01")
        self.assertEqual({row["balance"] for row in statement["results"] if row["accounting_effect"] == "POSTED"},
                         {"-20.00", "-40.00"})
        overview = self.admin_api().get(f"/api/tally/customers/{self.customer.pk}/outstanding/",
                                        {"report": "financial", "part": "overview"}, **headers(self.brand))
        balance, = overview.data["ledger_balance"]
        self.assertEqual(balance["closing_basis"], "RECONCILED_MOVEMENTS")
        self.assertEqual(balance["closing_amount"], "-40.00")
        self.assertEqual(balance["opening"]["amount"], "0.00")
        self.assertEqual(balance["source"]["accounting_as_of"], "2026-11-01")
        self.assertEqual(overview.data["outstanding"], [])
        unchanged_path = f"/api/tally/ledgers/{unchanged.pk}/statement/"
        unchanged_summary = self.admin_api().get(unchanged_path, **headers(self.brand)).data["summary"]
        self.assertEqual((unchanged_summary["opening"], unchanged_summary["closing"]), ("-125.00", "-125.00"))
        self.assertEqual(unchanged_summary["latest_as_of"], "2026-11-01")

        # A replacement full movement capture is outside the reviewed delta chain.
        scope, body, batch, url = self.prepare(actual.HISTORY, rows, movement_currency="INR", period_end="2026-11-03")
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(body, batch, url)
            self.assertEqual(self.connector_post(url + "/finalize/").status_code, 200)
        summary = self.admin_api().get(path, **headers(self.brand)).data["summary"]
        self.assertIsNone(summary["opening"])
        self.assertIsNone(summary["closing"])
        self.assertEqual(summary["latest_closing"], "-40.00")
        unchanged_summary = self.admin_api().get(unchanged_path, **headers(self.brand)).data["summary"]
        self.assertIsNone(unchanged_summary["opening"])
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

    def test_later_movement_capture_does_not_show_old_reported_closing_as_current(self):
        initial = self.voucher_row()
        changed = deepcopy(initial)
        changed["alter_id"] += 1
        changed["postings"][0]["amount"] = "-15.00"
        changed["postings"][2]["amount"] = "25.00"
        balances = [{"ledger_guid": ledger.external_id, "closing_basis": "REPORTED", "amount": amount}
                    for ledger, amount in ((self.ledger, "-20.00"), (self.counter, "20.00"))]
        path = f"/api/tally/ledgers/{self.ledger.pk}/statement/"
        for kind, records, currency, closing in (
            (actual.LEDGER_BALANCE, balances, None, None),
            (actual.HISTORY, [initial], "INR", "-20.00"),
            (actual.HISTORY, [changed], "INR", None),
        ):
            scope, body, batch, url = self.prepare(kind, records, movement_currency=currency)
            with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
                self.start_batch(body, batch, url, history=kind == actual.HISTORY)
                finalized = self.connector_post(url + "/finalize/")
                self.assertEqual(finalized.status_code, 200, finalized.data)
            if kind == actual.HISTORY:
                statement = self.admin_api().get(path, **headers(self.brand))
                self.assertEqual(statement.data["summary"]["closing"], closing)
                self.assertEqual(statement.data["summary"]["latest_closing"], "-20.00")

    def test_official_outstanding_requires_complete_ledger_census_and_separate_approval(self):
        other, second = self.linked_customer("Explicit zero buyer")
        second.external_id = self.company + "-00000003"
        second.save(update_fields=["external_id"])
        row = {"ledger_guid": self.ledger.external_id, "currency": "INR", "receivable": "80.00", "credit": "25.00",
               "on_account_receivable": "5.00", "on_account_credit": "15.00",
               "bills": [{"bill_reference": "B-1", "bill_date": "2026-03-31", "due_date": "2026-10-15",
                          "side": "RECEIVABLE", "amount": "75.00", "original_amount": "100.00"},
                         {"bill_reference": "OFFSET", "bill_date": "2026-10-01", "due_date": None,
                          "side": "CREDIT", "amount": "10.00"}]}
        scope, body, batch, url = self.prepare(actual.OUTSTANDING, [row])
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(body, batch, url, history=False)
            self.assertEqual(self.connector_post(url + "/finalize/").status_code, 409)
        self.assertEqual(self.summary()["availability"], "UNAVAILABLE")
        zero = {"ledger_guid": second.external_id, "currency": "INR", "receivable": "0.00", "credit": "0.00", "bills": [],
                "on_account_receivable": "0.00", "on_account_credit": "0.00"}
        scope, body, batch, url = self.prepare(actual.OUTSTANDING, [row, zero])
        missing_side = {key: value for key, value in row.items() if key != "on_account_credit"}
        self.assertFalse(OfficialOutstandingBatchInput(data={**batch, "rows": [missing_side, zero]}).is_valid())
        inferred_zero = {key: value for key, value in zero.items() if not key.startswith("on_account_")}
        self.assertFalse(OfficialOutstandingBatchInput(data={**batch, "rows": [row, inferred_zero]}).is_valid())
        mismatched = {**row, "on_account_credit": "14.00"}
        wrong_scope, wrong_body, wrong_batch, wrong_url = self.prepare(actual.OUTSTANDING, [mismatched, zero])
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=wrong_scope):
            self.assertEqual(self.connector_post("/api/tally/sync/start/", wrong_body).status_code, 201)
            self.assertEqual(self.connector_post(wrong_url + "/ledgers/", wrong_batch).status_code, 400)
        with self.settings(TALLY_ACTUAL_MASTER_BASELINE=scope):
            self.start_batch(body, batch, url, history=False)
            publication, order = commit_while_held("official-outstanding fixture and agent order",
                lambda: self.connector_post(url + "/finalize/"), lambda: self.admin_api(self.agent.user).post(
                    "/api/orders/", {"customer": self.customer.pk}, format="json", **headers(self.brand)))
            self.assertEqual(publication.status_code, 200, publication.data)
            self.assertEqual(order.status_code, 201, order.data)
            self.assertTrue(self.connector_post(url + "/ledgers/", batch).data["duplicate"])
        self.assertEqual(self.summary()["total_receivable"], "80.00")
        self.assertEqual(self.summary()["total_credit"], "25.00")
        overview = self.admin_api().get("/api/tally/overview/", **headers(self.brand))
        self.assertEqual(overview.data["total_receivable"], "80.00")
        self.assertEqual(overview.data["receivables_coverage"]["scope"], "COMPLETE")
        admin = self.admin_api().get(f"/api/tally/customers/{other.pk}/outstanding/", **headers(self.brand))
        self.assertEqual(admin.data["receivable_amount"], "0.00")
        self.assertEqual(admin.data["lines"][0]["on_account_credit"], "0.00")
        empty_bills = self.admin_api().get(f"/api/tally/customers/{other.pk}/outstanding/",
            {"report": "financial", "part": "bills"}, **headers(self.brand))
        self.assertEqual(empty_bills.status_code, 200, empty_bills.data)
        self.assertEqual((empty_bills.data["availability"], empty_bills.data["coverage"], empty_bills.data["results"]),
                         ("VERIFIED", "COMPLETE", []))
        self.assertEqual(empty_bills.data["verified_zero_bills"]["accounting_as_of"], "2026-11-01")
        agent = self.admin_api(self.agent.user).get(f"/api/tally/customers/{self.customer.pk}/outstanding/",
                                                   **headers(self.brand))
        self.assertEqual(agent.status_code, 200, agent.data)
        self.assertEqual(agent.data["receivable_amount"], "80.00")
        self.assertEqual(agent.data["lines"][0]["on_account_receivable"], "5.00")
        self.assertEqual(agent.data["lines"][0]["on_account_credit"], "15.00")
        report = self.admin_api(self.agent.user).get(f"/api/tally/customers/{self.customer.pk}/outstanding/",
            {"report": "financial"}, **headers(self.brand))
        self.assertEqual(report.data["outstanding"][0]["on_account_credit"], "15.00")
        statement = self.admin_api().get(f"/api/tally/ledgers/{self.ledger.pk}/statement/", **headers(self.brand))
        totals = statement.data["summary"]["outstanding"]
        self.assertEqual((totals["amount"], totals["credit"], totals["on_account_credit"]), ("80.00", "25.00", "15.00"))
        bills = self.admin_api(self.agent.user).get(f"/api/tally/customers/{self.customer.pk}/outstanding/",
            {"report": "financial", "part": "bills"}, **headers(self.brand))
        self.assertEqual(bills.status_code, 200, bills.data)
        by_side = {row["status"]: row for row in bills.data["results"]}
        self.assertEqual(set(by_side), {"PENDING", "CREDIT"})
        self.assertEqual(by_side["PENDING"]["aging_status"], "OVERDUE")
        self.assertEqual(by_side["PENDING"]["bill_date"], "2026-03-31")
        self.assertEqual(by_side["PENDING"]["original_amount"], "100.00")
        self.assertEqual(by_side["PENDING"]["pending_amount"], "75.00")
        self.assertNotIn("original_amount", by_side["CREDIT"])
        self.assertEqual(by_side["PENDING"]["as_of"], "2026-11-01")
        self.assertIsNone(by_side["PENDING"]["bill_guid"])
        self.assertTrue(by_side["PENDING"]["snapshot_row_id"])
        self.assertFalse(TallyFinancialCheckpoint.objects.exists())
        snapshot = TallyOutstandingSnapshot.objects.get(status="COMPLETE")
        self.assertEqual(snapshot.bills.count(), 2)
        self.assertTrue(all("snapshot_row_id" in bill.source_evidence for bill in snapshot.bills.all()))
        self.assertTrue(all("bill_guid" not in bill.source_evidence for bill in snapshot.bills.all()))
        from apps.business.models import CommercialDataset

        CommercialDataset.objects.filter(pk=self.a.pk).update(status="ARCHIVED", archived_at=timezone.now())
        archive = self.admin_api().get("/api/tally/outstanding/summary/", {
            "report": "archive", "company": self.brand.pk, "part": "bills", "dataset": self.a.pk,
            "connection": self.first.pk, "component": actual.OUTSTANDING, "capture": str(snapshot.sync_run.sync_id),
        }, **headers(self.brand))
        self.assertEqual(archive.status_code, 200, archive.data)
        carried = next(bill for bill in archive.data["results"] if bill["bill_reference"] == "B-1")
        self.assertEqual((carried["bill_date"], carried["due_date"], carried["original_amount"], carried["pending_amount"]),
                         ("2026-03-31", "2026-10-15", "100.00", "75.00"))
