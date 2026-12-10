from decimal import InvalidOperation
from types import SimpleNamespace
from unittest import TestCase, mock

from django.contrib.auth import get_user_model
from django.test import TransactionTestCase
from rest_framework.exceptions import ValidationError

from .invoice_rehearsal import _installed_readback_origin
from .invoice_setup_verification import _sending_requirements, verify_evidence
from .scheduling import active_request_administrator


class InvoiceSetupEvidenceTests(TestCase):
    def test_receipt_recovery_requires_the_qualified_inventory_profile_and_original_provider(self):
        original = {"installation": "device", "data_directory": "copy", "provider_version": "1", "window": "first"}
        recovery = {**original, "window": "recovery"}
        claim = {"claim_attempt": 1}
        job = SimpleNamespace(reconciliation_details={"installed_transport": original, "synthetic_claim": claim})
        current = object()
        snapshot = {"invoice_representation": "INVENTORY", "invoice_tax_mode": "NORMAL_GST"}
        with self.assertRaisesRegex(ValidationError, "verified installed"):
            _installed_readback_origin(job, current, recovery, snapshot)
        snapshot["installed_gst_item_invoice"] = {"recurring_opt_in": True}
        with self.assertRaisesRegex(ValidationError, "original enrolled provider"):
            _installed_readback_origin(job, current, {**recovery, "installation": "other"}, snapshot)
        with mock.patch("apps.tally.invoice_rehearsal._check_claim") as check_claim:
            self.assertEqual(_installed_readback_origin(job, current, recovery, snapshot), (claim, original))
            check_claim.assert_called_once_with(job, current, claim, original)

    def setUp(self):
        self.expected = {
            "date": "2026-12-09",
            "stock": {"id": "stock-guid", "name": "Shirt", "unit": "Nos"},
            "voucher": {"id": "voucher-guid", "name": "GST Sale", "class": "5%"},
            "sales": {"id": "sales-guid", "name": "Sales 5%", "parent": "Sales Accounts"},
            "taxes": [
                {"ledger": f"{kind.lower()}-guid", "name": f"{kind} 2.5%", "parent": "Duties & Taxes",
                 "kind": kind, "rate": "2.5"}
                for kind in ("CGST", "SGST")
            ],
        }
        rates = "".join(
            f"""<RATEDETAILS.LIST><GSTRATEDUTYHEAD>{kind}</GSTRATEDUTYHEAD>
            <GSTRATEVALUATIONTYPE>{'Not Applicable' if kind == 'Cess' else 'Based on Value'}</GSTRATEVALUATIONTYPE>
            <GSTRATE>{rate}</GSTRATE><GSTRATEPERUNIT>0</GSTRATEPERUNIT></RATEDETAILS.LIST>"""
            for kind, rate in (("CGST", "2.5"), ("SGST/UTGST", "2.5"), ("IGST", "5"),
                               ("Cess", "0"), ("State Cess", "0"))
        )
        self.evidence = {
            "stock": f"""<STOCKITEM NAME="Shirt"><GUID>stock-guid</GUID><BASEUNITS>Nos</BASEUNITS>
              <HSNDETAILS.LIST><APPLICABLEFROM>20250819</APPLICABLEFROM><HSNCODE>62052000</HSNCODE>
                <SRCOFHSNDETAILS>Specify Details Here</SRCOFHSNDETAILS></HSNDETAILS.LIST>
              <HSNDETAILS.LIST><APPLICABLEFROM>20270101</APPLICABLEFROM><HSNCODE>62052099</HSNCODE></HSNDETAILS.LIST>
              <GSTDETAILS.LIST><APPLICABLEFROM>20230614</APPLICABLEFROM>
                <SRCOFGSTDETAILS>Specify Details Here</SRCOFGSTDETAILS><TAXABILITY>Taxable</TAXABILITY>
                <CALCULATIONTYPE>On Value</CALCULATIONTYPE><STATEWISEDETAILS.LIST>
                  <STATENAME>Any</STATENAME>{rates}
                </STATEWISEDETAILS.LIST>
              </GSTDETAILS.LIST></STOCKITEM>""",
            "voucher": """<VOUCHERTYPE NAME="GST Sale"><GUID>voucher-guid</GUID>
              <PARENT>Sales</PARENT><NUMBERINGMETHOD>Automatic</NUMBERINGMETHOD>
              <VOUCHERCLASSLIST.LIST><CLASSNAME>5%</CLASSNAME>
                <LEDGERFORINVENTORYLIST.LIST><NAME>Sales 5%</NAME><CLASSRATE>100.00000</CLASSRATE></LEDGERFORINVENTORYLIST.LIST>
                <LEDGERENTRIESLIST.LIST><NAME>CGST 2.5%</NAME><METHODTYPE>GST</METHODTYPE></LEDGERENTRIESLIST.LIST>
                <LEDGERENTRIESLIST.LIST><NAME>SGST 2.5%</NAME><METHODTYPE>GST</METHODTYPE></LEDGERENTRIESLIST.LIST>
              </VOUCHERCLASSLIST.LIST>
            </VOUCHERTYPE>""",
            "ledgers": """<LEDGERS><LEDGER NAME="Sales 5%"><GUID>sales-guid</GUID><PARENT>Sales Accounts</PARENT></LEDGER>
              <LEDGER NAME="CGST 2.5%"><GUID>cgst-guid</GUID><PARENT>Duties &amp; Taxes</PARENT></LEDGER>
              <LEDGER NAME="SGST 2.5%"><GUID>sgst-guid</GUID><PARENT>Duties &amp; Taxes</PARENT></LEDGER></LEDGERS>""",
        }

    def test_matches_exact_effective_stock_and_class(self):
        result = verify_evidence(self.expected, self.evidence)
        self.assertEqual(
            [result[k] for k in ("cgst_rate", "sgst_rate", "igst_rate", "cess_rate", "state_cess_rate")],
            ["2.5", "2.5", "5", "0", "0"],
        )
        self.assertEqual((result["hsn"], result["unit"], result["gst_rate"]), ("62052000", "Nos", "5"))
        self.assertEqual(result["tax_ledgers"], ["CGST 2.5%", "SGST 2.5%"])
        self.assertEqual(result["sha256"].keys(), self.evidence.keys())

    def test_missing_cess_does_not_become_zero(self):
        self.evidence["stock"] = self.evidence["stock"].replace("<GSTRATE>0</GSTRATE>", "", 1)
        with self.assertRaises(InvalidOperation):
            verify_evidence(self.expected, self.evidence)

    def test_same_ledger_name_with_different_identity_is_held(self):
        self.evidence["ledgers"] = self.evidence["ledgers"].replace("sgst-guid", "wrong-guid")
        with self.assertRaisesRegex(ValueError, "group"):
            verify_evidence(self.expected, self.evidence)

    def test_preparation_reads_bill_wise_status_and_builds_one_full_new_reference(self):
        from .invoice_setup_verification import new_bill_allocations

        self.expected.update(
            decision=12,
            party={"id": "party-guid", "name": "Customer", "parent": "Sundry Debtors",
                   "gstin": "party-gstin", "state": "Kerala"},
            group={"id": "group-guid", "name": "Sales Accounts"},
            supplier={"id": "supplier-guid", "name": "GST Registration", "gstin": "supplier-gstin",
                      "state": "Kerala", "effective_from": "2026-04-01"},
        )
        inheritance = """<GSTDETAILS.LIST><APPLICABLEFROM>20260401</APPLICABLEFROM>
          <SRCOFGSTDETAILS>As per Company/Group</SRCOFGSTDETAILS></GSTDETAILS.LIST>
          <HSNDETAILS.LIST><APPLICABLEFROM>20260401</APPLICABLEFROM>
          <SRCOFHSNDETAILS>As per Company/Group</SRCOFHSNDETAILS></HSNDETAILS.LIST>"""
        party = """<LEDGER NAME="Customer"><GUID>party-guid</GUID><PARENT>Sundry Debtors</PARENT>
          <COUNTRYOFRESIDENCE>India</COUNTRYOFRESIDENCE><ISBILLWISEON>{mode}</ISBILLWISEON>
          <LEDGSTREGDETAILS.LIST><APPLICABLEFROM>20260401</APPLICABLEFROM>
          <GSTREGISTRATIONTYPE>Regular</GSTREGISTRATIONTYPE><GSTIN>party-gstin</GSTIN>
          <PLACEOFSUPPLY>Kerala</PLACEOFSUPPLY></LEDGSTREGDETAILS.LIST></LEDGER>"""
        self.evidence.update(
            sales_tax_sources=f"""<SOURCES>
              <LEDGER NAME="Sales 5%"><GUID>sales-guid</GUID><PARENT>Sales Accounts</PARENT>{inheritance}</LEDGER>
              <GROUP NAME="Sales Accounts"><GUID>group-guid</GUID><PARENT>Primary</PARENT>{inheritance}</GROUP>
              </SOURCES>""",
            supplier="""<TAXUNIT NAME="GST Registration"><GUID>supplier-guid</GUID><USEDFOR>GST</USEDFOR>
              <GSTREGNUMBER>supplier-gstin</GSTREGNUMBER><GSTREGISTRATIONDETAILS.LIST><FROMDATE>20260401</FROMDATE>
              <REGISTRATIONTYPE>Regular</REGISTRATIONTYPE><ISINACTIVE>No</ISINACTIVE>
              <STATE>Kerala</STATE><ISSTATECESSON>No</ISSTATECESSON></GSTREGISTRATIONDETAILS.LIST></TAXUNIT>""",
        )
        for mode, expected in (("Yes", [{"name": "INV-10-01", "type": "New Ref", "amount": "-315.00"}]),
                               ("No", [])):
            with self.subTest(mode=mode):
                self.evidence["party"] = party.format(mode=mode)
                verified = verify_evidence(self.expected, self.evidence)
                self.assertIs(verified["bill_wise"], mode == "Yes")
                self.assertEqual(new_bill_allocations({**verified, "invoice_number": "INV-10-01",
                                                       "total": "315.00"}), expected)
        self.evidence["party"] = party.format(mode="Unknown")
        with self.assertRaisesRegex(ValueError, "did not confirm whether"):
            verify_evidence(self.expected, self.evidence)
        observed = party.format(mode="Yes")
        self.evidence["party"] = observed.replace("<PLACEOFSUPPLY>", "<STATE>Tamil Nadu</STATE><PLACEOFSUPPLY>")
        with self.assertRaisesRegex(ValueError, "GST state or place of supply differs"):
            verify_evidence(self.expected, self.evidence)
        self.evidence["party"] = observed.replace("<PLACEOFSUPPLY>Kerala</PLACEOFSUPPLY>", "")
        with self.assertRaisesRegex(ValueError, "GST state or place of supply differs"):
            verify_evidence(self.expected, self.evidence)
        self.evidence["party"] = observed.replace("<COUNTRYOFRESIDENCE>", "<COUNTRYNAME>France</COUNTRYNAME><COUNTRYOFRESIDENCE>")
        with self.assertRaisesRegex(ValueError, "did not confirm India"):
            verify_evidence(self.expected, self.evidence)
        self.expected["party"].update(gstin="", registration_type="Unregistered")
        self.evidence["party"] = observed.replace("<GSTIN>party-gstin</GSTIN>", "").replace("Regular", "Unregistered")
        self.assertTrue(verify_evidence(self.expected, self.evidence)["bill_wise"])
        self.evidence["party"] = self.evidence["party"].replace("</GSTREGISTRATIONTYPE>",
            "</GSTREGISTRATIONTYPE><GSTIN>unexpected-gstin</GSTIN>")
        with self.assertRaisesRegex(ValueError, "GST registration in Tally differs"):
            verify_evidence(self.expected, self.evidence)

    def test_preparation_uses_exact_retained_evidence_for_same_customer(self):
        from apps.orders.models import Order
        from . import invoice_setup_verification as verification

        current = SimpleNamespace(pk=12, customer_id=5)
        prior = SimpleNamespace(pk=11, customer_id=5)
        context = SimpleNamespace(dataset_id=2, brand_id=1)
        state = SimpleNamespace(connection_id=3)
        expected = {"order": 12, "date": "2026-12-11", "party_fingerprint": "customer5"}
        work = SimpleNamespace(pk=40, details={"expected": {**expected, "order": 11}})
        with (mock.patch.object(verification.fleet, "public_scope", return_value={"revision": 6}),
              mock.patch.object(verification.TallyManagementAudit.objects, "filter") as audits,
              mock.patch.object(Order.objects, "filter") as orders,
              mock.patch.object(verification, "read", return_value={"status": "VERIFIED"}) as read):
            audits.return_value.filter.return_value.order_by.return_value.first.return_value = work
            orders.return_value.select_related.return_value.first.return_value = prior
            self.assertEqual(verification._latest_result(current, context, state, "installation", expected,
                                                         for_preparation=True), {"status": "VERIFIED"})
            orders.assert_called_once_with(pk=11, dataset_id=2, customer_id=5)
            read.assert_called_once_with(prior, context, 40, lock=False, for_preparation=True)
            work.details["expected"]["party_fingerprint"] = "other-customer"
            self.assertIsNone(verification._latest_result(current, context, state, "installation", expected,
                                                         for_preparation=True))
            self.assertEqual(read.call_count, 1)

    def test_expired_result_is_for_preparation_only(self):
        from datetime import timedelta
        from django.utils import timezone
        from . import invoice_setup_verification as verification

        order, context = SimpleNamespace(pk=12), SimpleNamespace(dataset_id=2, brand_id=1, provenance=6)
        work = SimpleNamespace(pk=40, actor_id=9, connection=object(),
                               details={"expected": {}, "scope": {}, "installation": "device"})
        old = SimpleNamespace(created_at=timezone.now() - verification.MAX_AGE - timedelta(seconds=1),
                              details={"result": {"status": "VERIFIED"}})
        with (mock.patch.object(verification.TallyManagementAudit.objects, "filter") as audits,
              mock.patch.object(verification, "_expectations_current", return_value=True),
              mock.patch.object(verification, "active_request_administrator", return_value=True),
              mock.patch.object(verification, "_entry", return_value=(object(), "device", {}, {})),
              mock.patch.object(verification.fleet, "public_scope", return_value={})):
            audits.return_value.select_related.return_value.first.return_value = work
            audits.return_value.order_by.return_value.first.return_value = old
            self.assertEqual(verification.read(order, context, work.pk)["status"], "EXPIRED")
            self.assertEqual(verification.read(order, context, work.pk, for_preparation=True)["status"], "VERIFIED")

    def test_reusable_class_detects_changes_to_its_round_off_rule(self):
        from .invoice_setup_verification import verify_class_evidence

        adjustment = """<LEDGERENTRIESLIST.LIST><NAME>Round Off</NAME>
            <METHODTYPE>As Total Amount Rounding</METHODTYPE><ROUNDTYPE>Normal Rounding</ROUNDTYPE>
            <ROUNDLIMIT>1</ROUNDLIMIT><LEDGERFROMITEM>No</LEDGERFROMITEM><REMOVEZEROENTRIES>Yes</REMOVEZEROENTRIES>
            </LEDGERENTRIESLIST.LIST>"""
        self.evidence["voucher"] = self.evidence["voucher"].replace(
            "</VOUCHERCLASSLIST.LIST>", adjustment + "</VOUCHERCLASSLIST.LIST>",
        )
        qualification = verify_class_evidence(self.expected, self.evidence, qualify_adjustments=True)
        self.assertEqual(qualification["adjustments"], [
            {"ledger": "Round Off", "method": "As Total Amount Rounding", "round_limit": 1},
        ])
        self.expected["adjustments"] = qualification["adjustments"]
        self.evidence["voucher"] = self.evidence["voucher"].replace("<NAME>Round Off</NAME>", "<NAME>Other</NAME>")
        with self.assertRaisesRegex(ValueError, "round-off configuration changed"):
            verify_class_evidence(self.expected, self.evidence)

    def test_durable_verification_uses_the_enrollment_key_not_the_local_journal_id(self):
        from types import SimpleNamespace
        from unittest import mock

        from .invoice_setup_verification import _entry
        from .scheduling import WorkBlocked

        entry = {"installation": "local-journal-id", "secret": "protected-digest", "protocol": 1}
        state = SimpleNamespace(installations={"enrollment-id": entry})
        with (
            mock.patch("apps.tally.company_onboarding.enabled", return_value=True),
            mock.patch("apps.tally.invoice_setup_verification.verification_runtime", return_value={"installation": "enrollment-id"}),
            mock.patch("apps.tally.fleet.state_for", return_value=state),
            mock.patch("apps.tally.fleet.current_credential", return_value=True),
        ):
            self.assertEqual(_entry(object())[1:3], ("enrollment-id", entry))
            entry["revoked"] = True
            with self.assertRaises(WorkBlocked):
                _entry(object())

    def test_preview_explains_execution_gates_and_keeps_independent_blockers(self):
        blockers = [
            {"code": "category_mapping_missing", "message": "Missing mapping."},
            {"code": "verification_policy_unavailable", "message": "Missing policy."},
            {"code": "tally_stock_deduction_not_allowed", "message": "Missing stock-effect approval."},
            {"code": "customer_accounting_conflict", "message": "Customer GST details require review."},
        ]
        requirements = _sending_requirements(blockers, execution=None, policy=None)
        self.assertEqual(len(requirements), 4)
        self.assertIn("Customer GST details require review.", requirements)
        self.assertIn("An administrator must approve the effect on Tally stock before sending.", requirements)
        self.assertNotIn("Missing mapping.", requirements)


class InvoiceVerificationPollingTests(TransactionTestCase):
    def test_polling_checks_administrator_access_without_a_write_transaction(self):
        reviewer = get_user_model().objects.create(
            username="invoice-preview-admin", email="invoice-preview-admin@example.invalid", is_superuser=True,
        )
        self.assertTrue(active_request_administrator(reviewer.pk, 1, lock=False))
        reviewer.is_active = False
        reviewer.save(update_fields=["is_active"])
        self.assertFalse(active_request_administrator(reviewer.pk, 1, lock=False))
