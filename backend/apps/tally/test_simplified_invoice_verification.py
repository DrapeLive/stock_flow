"""Regression tests for the opt-in read-only managed invoice setup boundary."""
from types import SimpleNamespace
from unittest import TestCase, mock

from rest_framework.exceptions import PermissionDenied

from . import invoice_setup_verification as verification
from . import company_onboarding, invoice_class_qualification, optional_execution_authority, sales_rules
from .master_sync import ACTUAL_CUSTOMERS, ACTUAL_SETUP


class SimplifiedInvoiceVerificationTests(TestCase):
    def setUp(self):
        self.connection = SimpleNamespace(pk=3, company_id=7, dataset_id=9,
            dataset_observed_guid="company-guid", sales_rules=[{"id": "rule"}])
        self.context = SimpleNamespace(mode="TALLY", brand_id=7, provenance=12)
        self.runtime = {"installation": "owner", "data_directory": "company-dir", "provider_version": "version"}
        self.scope = {"brand": 7, "connection": 3, "dataset": 9, "company_guid": "company-guid",
            "profile": ACTUAL_SETUP, "workspace_revision": 12,
            "data_directory": "company-dir", "provider_version": "version",
            "manual_customer_refresh": self.runtime}

        def patch(target, name, **kwargs):
            handle = mock.patch.object(target, name, **kwargs)
            self.addCleanup(handle.stop)
            return handle.start()

        self.feature = patch(verification, "_simplified_invoice_flow_enabled", return_value=True)
        self.preparation = patch(verification, "_preparation_only", return_value=False)
        self.onboarding = patch(company_onboarding, "enabled", return_value=True)
        self.active_scope = patch(company_onboarding, "active_scope", return_value=self.scope)
        self.legacy_runtime = patch(verification, "installed_optional_runtime", return_value=None)
        self.legacy_review = patch(invoice_class_qualification, "approved_runtime", return_value=None)

    def test_flag_off_retains_original_runtime_and_message(self):
        self.feature.return_value = False
        self.assertFalse(verification.verification_runtime(self.connection))
        self.active_scope.assert_not_called()
        status = verification.refresh_status(None, self.context, self.connection, (1, 2, "class"), online=True)
        self.assertEqual(status["status"], "UNSUPPORTED")
        self.assertIn("no qualified automatic GST class check", status["message"])

    def test_flag_on_accepts_only_current_managed_setup_for_read(self):
        self.assertEqual(verification.verification_runtime(self.connection), self.runtime)
        self.legacy_runtime.assert_not_called()
        self.legacy_review.assert_not_called()
        with mock.patch.object(verification, "_expectations") as expectations, \
                mock.patch.object(verification, "_entry") as entry, mock.patch.object(verification.fleet, "prevent_new"):
            result = verification.refresh_status(None, self.context, self.connection, (1, 2, "class"),
                                                 online=True, sales_rule_id="rule")
            self.assertEqual(result["status"], "REQUIRED")
            self.assertTrue(result["can_refresh"])
            expectations.assert_called_once()
            entry.assert_called_once_with(self.connection, runtime=self.runtime)

    def test_customer_only_profile_has_actionable_reason(self):
        self.active_scope.return_value = {**self.scope, "profile": ACTUAL_CUSTOMERS}
        with mock.patch.object(verification, "_expectations") as expectations:
            result = verification.refresh_status(None, self.context, self.connection, (1, 2, "class"), online=True)
        self.assertEqual(result["status"], "UNSUPPORTED")
        self.assertIn("Complete invoice setup qualification", result["message"])
        expectations.assert_not_called()

    def test_missing_scope_is_not_replaced_with_automatic_approval(self):
        self.active_scope.return_value = None
        result = verification.refresh_status(None, self.context, self.connection, (1, 2, "class"), online=True)
        self.assertEqual(result["status"], "UNSUPPORTED")
        self.assertIn("enrolled Windows connector", result["message"])

    def test_scope_and_runtime_mismatches_fail_closed(self):
        for key, other in (
            ("brand", 8), ("connection", 4), ("dataset", 10),
            ("company_guid", "other-guid"), ("profile", ACTUAL_CUSTOMERS),
            ("data_directory", "other-dir"), ("provider_version", "different"),
            ("manual_customer_refresh", {}),
        ):
            with self.subTest(key=key):
                self.active_scope.return_value = {**self.scope, key: other}
                self.assertFalse(verification.verification_runtime(self.connection))

    def test_unmanaged_company_does_not_get_managed_read_authority(self):
        self.connection.sales_rules = None
        self.assertFalse(verification.verification_runtime(self.connection))

    def test_without_onboarding_read_authority_is_not_created(self):
        self.onboarding.return_value = False
        self.assertFalse(verification.verification_runtime(self.connection))
        self.assertIn("not configured on the server", verification._verification_unavailable_message(self.connection))

    def test_existing_preparation_only_path_remains_available_with_flag_off(self):
        self.preparation.return_value = True
        self.feature.return_value = False
        self.assertEqual(verification.verification_runtime(self.connection), self.runtime)

    def test_legacy_and_stale_workspace_cannot_use_read_only_override(self):
        # Fail before touching any accounting masters.
        with mock.patch.object(sales_rules, "resolve") as resolve:
            with self.assertRaises(PermissionDenied):
                verification._durable_expectations(None, self.connection, self.context, self.scope,
                                                    (1, 2, "class"), legacy=True)
            with self.assertRaises(PermissionDenied):
                verification._durable_expectations(None, self.connection, self.context,
                    {**self.scope, "workspace_revision": 11}, (1, 2, "class"))
            resolve.assert_not_called()

    def test_managed_read_still_enters_current_sales_rule_validation(self):
        order = SimpleNamespace(customer=object())
        # Use a sentinel error to prove the existing resolution is reached,
        # not bypassed by the opt-in capability.
        with mock.patch.object(sales_rules, "resolve", side_effect=PermissionDenied("rule check")) as resolve:
            with self.assertRaisesRegex(PermissionDenied, "rule check"):
                verification._durable_expectations(order, self.connection, self.context, self.scope,
                                                    (1, 2, "class"), sales_rule_id="rule")
        resolve.assert_called_once()

    def test_read_only_override_cannot_fall_back_to_legacy_class(self):
        with mock.patch.object(sales_rules, "resolve", return_value=None):
            with self.assertRaisesRegex(PermissionDenied, "current, enabled Sales Rule"):
                verification._durable_expectations(SimpleNamespace(customer=object()), self.connection,
                    self.context, self.scope, (1, 2, "class"), sales_rule_id="rule")

    def test_new_read_authority_does_not_allow_execution_queue(self):
        with mock.patch.object(verification, "operational_connections") as lookup:
            with self.assertRaises(PermissionDenied):
                verification.queue(SimpleNamespace(status="PACKED"), self.context, None, 1, 2, "class",
                                   sales_rule_id="rule", for_execution=True)
        lookup.assert_not_called()

    def test_ordinary_managed_read_does_not_admit_a_new_execution_runtime(self):
        with mock.patch.object(optional_execution_authority, "_preparation_only", return_value=False):
            self.assertIsNone(optional_execution_authority.runtime(self.connection))

    def test_managed_preparation_requires_automatic_proof(self):
        with mock.patch.object(verification, "operational_connections") as connections, \
                mock.patch.object(verification, "_reusable_shipment_proof", return_value=None) as observed, \
                mock.patch.object(verification, "TallyManagementAudit") as audit:
            connections.return_value.first.return_value = self.connection
            self.assertIsNone(verification.shipment_preparation_snapshot(
                None, self.context, [], None, (1, 2, "class"), sales_rule_id="rule"))
            observed.assert_called_once()
            audit.objects.filter.assert_not_called()
