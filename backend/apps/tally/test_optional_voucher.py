"""Phase R1.3N — Optional Sales voucher synchronization.

Covers the backend half of the optional-voucher contract: enqueue policy,
OPTIONAL_PENDING reporting, duplicate/claim protection and the guarantee that
an optional voucher is never recorded as a verified regular sale.
"""

from datetime import timedelta
from decimal import Decimal

from django.test import override_settings
from django.utils import timezone
from rest_framework.exceptions import ValidationError

from apps.tally import test_approval
from apps.tally.models import TallyInvoiceSyncJob, TallyVoucher, TallyVoucherType
from apps.tally.services import _outbound_invoice_snapshot, enqueue_dispatch_invoice


@override_settings(
    PASSWORD_HASHERS=["django.contrib.auth.hashers.MD5PasswordHasher"],
    TALLY_OUTBOUND_WRITES_ENABLED=False,
    TALLY_RULE_ENGINE_ENABLED=False,
    TALLY_TEST_IMPORT_ENABLED=True,
    TALLY_OPTIONAL_VOUCHER_ENABLED=True,
    TALLY_TEST_COMPANY_IDENTIFIERS=frozenset({"tally-a"}),
)
class OptionalVoucherSyncTests(test_approval.ApprovalReadinessTests):
    def setUp(self):
        super().setUp()
        self.optional_type = TallyVoucherType.objects.create(
            company=self.company,
            connection=self.connection,
            external_id="vt-optional",
            name="Optional Sales",
            is_inventory_voucher=True,
            numbering_method="Automatic",
        )
        config = dict(self.connection.accounting_config)
        config["optional_voucher_enabled"] = True
        config["optional_voucher_type_id"] = self.optional_type.pk
        self.connection.accounting_config = config
        self.connection.is_test_company = True
        self.connection.verified_company_identifier = self.connection.external_id
        self.connection.test_connector_identifier = str(self.tally_agent.identifier)
        self.connection.save()

    def _approved_invoice(self):
        invoice = self.make_invoice()
        invoice.approved_tally_snapshot = _outbound_invoice_snapshot(
            invoice, self.connection, self.ledger_row
        )
        invoice.review_status = "APPROVED"
        invoice.save(update_fields=["review_status", "approved_tally_snapshot"])
        return invoice

    def _enqueue_optional(self, **overrides):
        invoice = overrides.pop("invoice", None) or self._approved_invoice()
        return invoice, enqueue_dispatch_invoice(
            invoice,
            self.admin,
            "MANUAL",
            self.connection,
            job_type=overrides.pop("job_type", "TEST_IMPORT"),
            confirmed_at=timezone.now(),
            sync_intent=overrides.pop("sync_intent", "OPTIONAL"),
        )

    def _claim(self):
        self.agent_credentials()
        return self.client.get(
            "/api/tally/connector/invoice-sync/",
            {"supports_invoice_reconciliation": "true"},
        )

    def _report(self, job, **overrides):
        body = {
            "status": "OPTIONAL_PENDING",
            "tally_company_identifier": self.connection.external_id,
            "tally_voucher_identifier": "voucher-guid",
            "tally_voucher_number": "OPT-1",
            "tally_voucher_date": "2026-11-12",
            "is_optional": True,
            "voucher_state": "OPTIONAL_PENDING",
        }
        body.update(overrides)
        self.agent_credentials()
        return self.client.post(
            f"/api/tally/connector/invoice-sync/{job.pk}/report/", body, format="json"
        )

    def test_optional_enqueue_freezes_policy_and_intent(self):
        _, job = self._enqueue_optional()

        self.assertIsNotNone(job)
        self.assertEqual(job.status, "QUEUED")
        self.assertEqual(job.sync_intent, "OPTIONAL")
        self.assertEqual(job.voucher_state, "UNKNOWN")
        self.assertEqual(job.invoice_snapshot["sync_intent"], "OPTIONAL")
        self.assertEqual(job.invoice_snapshot["optional_voucher"], "Optional Sales")
        frozen = job.invoice_snapshot["accounting_config"]
        self.assertEqual(frozen["voucher_type"], "Optional Sales")
        self.assertEqual(frozen["voucher_type_id"], self.optional_type.pk)

    def test_optional_pending_report_stores_guid_and_voucher_number(self):
        _, job = self._enqueue_optional()
        job.reconciliation_only = True
        job.save(update_fields=["reconciliation_only"])
        self.assertEqual(self._claim().data["job"]["id"], job.pk)

        response = self._report(job)

        self.assertEqual(response.status_code, 200, response.data)
        job.refresh_from_db()
        self.assertEqual(job.status, "OPTIONAL_PENDING")
        self.assertEqual(job.voucher_state, "OPTIONAL_PENDING")
        self.assertEqual(job.reconciliation_status, "OPTIONAL_PENDING")
        self.assertEqual(job.tally_voucher_identifier, "voucher-guid")
        self.assertEqual(job.tally_voucher_number, "OPT-1")
        self.assertIsNone(job.verified_at)

    def test_optional_pending_requires_optional_readback_evidence(self):
        _, job = self._enqueue_optional()
        job.reconciliation_only = True
        job.save(update_fields=["reconciliation_only"])
        self._claim()

        for bad in (
            {"is_optional": False},
            {"voucher_state": "REGULAR_VERIFIED"},
            {"tally_voucher_identifier": ""},
        ):
            response = self._report(job, **bad)
            self.assertEqual(response.status_code, 400, (bad, response.data))

        job.refresh_from_db()
        self.assertEqual(job.status, "CLAIMED")
        self.assertEqual(job.voucher_state, "UNKNOWN")

    def test_optional_cannot_be_finalized_without_reconciliation(self):
        _, job = self._enqueue_optional()
        self.assertIsNone(self._claim().data["job"])
        job.status = "CLAIMED"
        job.claimed_by = str(self.tally_agent.identifier)
        job.claim_expires_at = timezone.now() + timedelta(minutes=1)
        job.save()

        response = self._report(
            job, status="SYNCED", voucher_state="REGULAR_VERIFIED", is_optional=False
        )

        self.assertEqual(response.status_code, 400, response.data)
        job.refresh_from_db()
        self.assertEqual(job.status, "CLAIMED")
        self.assertIsNone(job.verified_at)

    def test_optional_pending_blocks_duplicate_import_for_same_invoice(self):
        invoice, job = self._enqueue_optional()
        job.reconciliation_only = True
        job.save(update_fields=["reconciliation_only"])
        self._claim()
        self.assertEqual(self._report(job).status_code, 200)

        again = enqueue_dispatch_invoice(
            invoice,
            self.admin,
            "MANUAL",
            self.connection,
            job_type="TEST_IMPORT",
            confirmed_at=timezone.now(),
            sync_intent="OPTIONAL",
        )

        self.assertEqual(again.pk, job.pk)
        self.assertIsNone(self._claim().data["job"])
        again.refresh_from_db()
        self.assertEqual(again.status, "OPTIONAL_PENDING")
        self.assertEqual(TallyInvoiceSyncJob.objects.filter(invoice=invoice).count(), 1)

    def test_optional_pending_records_no_verified_sale_effect(self):
        before = TallyVoucher.objects.count()
        _, job = self._enqueue_optional()
        job.reconciliation_only = True
        job.save(update_fields=["reconciliation_only"])
        self._claim()
        self.assertEqual(self._report(job).status_code, 200)

        job.refresh_from_db()
        self.assertIsNone(job.verified_at)
        self.assertEqual(job.reconciliation_status, "OPTIONAL_PENDING")
        self.assertEqual(TallyVoucher.objects.count(), before)
        self.assertFalse(TallyInvoiceSyncJob.objects.filter(
            pk=job.pk, voucher_state="REGULAR_VERIFIED"
        ).exists())

    def test_optional_requires_authorized_test_connection(self):
        invoice = self._approved_invoice()

        with self.assertRaises(ValidationError):
            enqueue_dispatch_invoice(
                invoice,
                self.admin,
                "MANUAL",
                self.connection,
                job_type="STANDARD",
                confirmed_at=timezone.now(),
                sync_intent="OPTIONAL",
            )

        with self.settings(TALLY_OPTIONAL_VOUCHER_ENABLED=False):
            with self.assertRaises(ValidationError):
                enqueue_dispatch_invoice(
                    invoice,
                    self.admin,
                    "MANUAL",
                    self.connection,
                    job_type="TEST_IMPORT",
                    confirmed_at=timezone.now(),
                    sync_intent="OPTIONAL",
                )

        self.assertFalse(TallyInvoiceSyncJob.objects.filter(invoice=invoice).exists())
