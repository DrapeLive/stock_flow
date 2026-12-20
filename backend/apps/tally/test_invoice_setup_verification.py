from datetime import date, timedelta
from decimal import Decimal, InvalidOperation
from types import SimpleNamespace
from unittest import TestCase, mock
from xml.etree.ElementTree import SubElement, fromstring, tostring

from django.contrib.auth import get_user_model
from django.test import TransactionTestCase
from django.utils import timezone
from rest_framework.exceptions import ValidationError

from .invoice_rehearsal import _installed_readback_origin
from .invoice_setup_verification import (CustomerLedgerConflict, _sending_requirements,
    _verify_domestic_party_registration, shipment_execution_message, shipment_rounding, verify_evidence)
from .scheduling import active_request_administrator


class InvoiceSetupEvidenceTests(TestCase):
    def test_rule_dependencies_track_selected_records_and_provider(self):
        from .invoice_setup_verification import _rule_dependencies

        unit = SimpleNamespace(digest="all-units", evidence={"records": {}, "usable": {}})
        records = {"sale": {"transport": "first"}, "other": {"transport": "second"}}
        ledger = SimpleNamespace(digest="all-ledgers", evidence={"records": records, "usable": {"sale": True}})
        checkpoints = {"units": unit, "ledgers": ledger}

        def digest(provider="provider"):
            return _rule_dependencies(checkpoints, {"ledgers": ["sale"]}, provider, None)

        saved = digest()
        ledger.digest = "new-ledgers"
        records["other"]["transport"] = "renamed"
        self.assertEqual(digest(), saved)
        self.assertNotEqual(digest("upgraded"), saved)
        records["sale"]["transport"] = "changed"
        self.assertNotEqual(digest(), saved)
        del records["sale"]
        self.assertNotEqual(digest(), saved)

    def test_unchanged_master_uses_the_new_checkpoint_only_when_retained_transport_matches(self):
        from .master_sync import _hash
        from .stock_mapping import checkpoint_observed_at

        older = timezone.now() - timedelta(hours=3)
        publication = SimpleNamespace(completed_at=timezone.now(), source_snapshot_at=timezone.now())
        master = SimpleNamespace(last_seen_at=older)
        identity, data = "voucher-guid", {"name": "GST Sale"}
        checkpoint = SimpleNamespace(connection_id=3, workspace_revision=8, component="voucher_types",
            baseline=SimpleNamespace(started_at=older + timedelta(hours=1)), publication=publication,
            evidence={"records": {identity: {"transport": _hash(data)}}, "usable": {"voucherguid": True}},
            source={"company_guid": "company-guid", "epoch": "source-epoch"})
        retained = {"identity": identity, "operation": "UPSERT", "data": data}
        with mock.patch("apps.tally.stock_mapping.TallySyncBatch.objects.filter") as lookup:
            lookup.return_value.values_list.return_value = [{"records": [retained]}]
            self.assertEqual(checkpoint_observed_at(master, checkpoint, identity), publication.source_snapshot_at)
            self.assertEqual(lookup.call_args.kwargs["run__workspace_revision"], 8)
            self.assertEqual(lookup.call_args.kwargs["run__snapshot__reconciliation__master_capture__source__epoch"], "source-epoch")
            self.assertEqual(lookup.call_args.kwargs["master_page__records__contains"], [
                {"identity": identity, "operation": "UPSERT"},
            ])
            retained["data"] = {"name": "Changed Sale"}
            self.assertIsNone(checkpoint_observed_at(master, checkpoint, identity))

    def test_verified_round_off_uses_the_signed_difference_and_configured_increment(self):
        adjustments = [{"ledger": "Rounding", "round_limit": 1}]
        self.assertEqual(shipment_rounding(Decimal("78.75"), adjustments), {"ledger": "Rounding", "amount": "0.25"})
        self.assertEqual(shipment_rounding(Decimal("26.25"), adjustments), {"ledger": "Rounding", "amount": "-0.25"})
        self.assertEqual(shipment_rounding(Decimal("52.50"), adjustments), {"ledger": "Rounding", "amount": "0.50"})
        self.assertEqual(shipment_rounding(Decimal("79.00"), adjustments), {})
        self.assertEqual(shipment_rounding(Decimal("79.00"), [{"ledger": "Totals", "round_limit": 5}]),
                         {"ledger": "Totals", "amount": "1.00"})
        self.assertEqual(shipment_rounding(Decimal("1.16"), [{"ledger": "Payments", "round_limit": "0.10"}]),
                         {"ledger": "Payments", "amount": "0.04"})
        with self.assertRaises(ValidationError):
            shipment_rounding(Decimal("78.75"), adjustments + adjustments)

    def test_approved_round_off_reconciles_and_remains_part_of_readback(self):
        from .invoice_rehearsal import approved_accounting, observation_accounting
        from .services import invoice_validation_errors

        snapshot = {"invoice_representation": "INVENTORY", "invoice_tax_mode": "NO_GST_TEST",
            "ledger_id": 1, "ledger_name": "Buyer", "invoice_date": "2026-12-19", "external_reference": "fixture",
            "subtotal": "26.25", "discount": "0.00", "tax": "0.00", "total": "26.00",
            "grouped_lines": [{"quantity_pieces": 1, "rate": "26.25", "amount": "26.25", "unit": "pcs",
                "hsn": "1234", "stock_mapping_status": "VERIFIED", "verified_tally_stock_identity": "stock"}],
            "tax_allocations": [], "accounting_config": {
                "invoice_representation": "INVENTORY", "sales_ledger": "Sales", "voucher_type": "Sales", "tax_ledgers": []},
            "approval_facts": {"ledger_id": 1, "ledger_guid": "party", "tax_and_party": {},
                "ledgers": [{"id": 1, "group_guid": "40cb87eb-3088-49a5-9f05-0736e3170b10", "group_path": "Debtors"}],
                "voucher": {"guid": "a78052af-0054-4684-a433-9eeb649bbf19"}},
            "execution_setup_check": 42, "round_off": {"ledger": "Invoice adjustment", "amount": "-0.25"}}
        self.assertEqual(invoice_validation_errors(snapshot), [])
        self.assertEqual(approved_accounting(snapshot)["round_off"], snapshot["round_off"])
        self.assertEqual(observation_accounting(snapshot)["rounding"], "-0.25")
        wrong_sign = {**snapshot, "round_off": {**snapshot["round_off"], "amount": "0.25"}}
        self.assertIn("invoice_total_reconciliation", invoice_validation_errors(wrong_sign))
        invalid_amount = {**snapshot, "round_off": {**snapshot["round_off"], "amount": "NaN"}}
        self.assertIn("round_off_allocation_invalid", invoice_validation_errors(invalid_amount))
        snapshot.pop("execution_setup_check")
        self.assertIn("round_off_allocation_invalid", invoice_validation_errors(snapshot))

    def test_party_readback_accepts_explicit_registration_state_when_supply_is_blank(self):
        party = fromstring("""<LEDGER><COUNTRYNAME>India</COUNTRYNAME><LEDGSTREGDETAILS.LIST>
            <APPLICABLEFROM>20260401</APPLICABLEFROM><GSTREGISTRATIONTYPE>Regular</GSTREGISTRATIONTYPE>
            <GSTIN>32ABCDE1234F1Z5</GSTIN><STATE>Kerala</STATE></LEDGSTREGDETAILS.LIST></LEDGER>""")
        args = (party, "32ABCDE1234F1Z5", "Kerala", date(2026, 12, 12))
        self.assertEqual(_verify_domestic_party_registration(*args), {"country": "India", "state": "Kerala"})
        party.find("LEDGSTREGDETAILS.LIST/STATE").text = ""
        with self.assertRaises(CustomerLedgerConflict):
            _verify_domestic_party_registration(*args)

    def test_invoice_party_state_does_not_default_to_place_of_supply(self):
        party = fromstring("""<LEDGER><COUNTRYNAME>India</COUNTRYNAME><LEDSTATENAME>Tamil Nadu</LEDSTATENAME>
            <LEDGSTREGDETAILS.LIST><APPLICABLEFROM>20260401</APPLICABLEFROM>
            <GSTREGISTRATIONTYPE>Consumer</GSTREGISTRATIONTYPE><PLACEOFSUPPLY>Kerala</PLACEOFSUPPLY>
            </LEDGSTREGDETAILS.LIST></LEDGER>""")
        args = (party, "", "Kerala", date(2026, 12, 12))
        self.assertEqual(_verify_domestic_party_registration(*args, registration_type="Consumer"),
                         {"country": "India", "state": "Tamil Nadu"})
        party.remove(party.find("LEDSTATENAME"))
        self.assertIsNone(_verify_domestic_party_registration(*args, registration_type="Consumer"))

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

    def test_uses_the_default_voucher_numbering_series(self):
        series = ("<VOUCHERNUMBERSERIES.LIST><NAME>Default</NAME>"
                  "<NUMBERINGMETHOD>Automatic</NUMBERINGMETHOD></VOUCHERNUMBERSERIES.LIST>")
        self.evidence["voucher"] = self.evidence["voucher"].replace(
            "<NUMBERINGMETHOD>Automatic</NUMBERINGMETHOD>",
            "<NUMBERINGMETHOD>None</NUMBERINGMETHOD>" + series,
        )
        self.assertEqual(verify_evidence(self.expected, self.evidence)["gst_rate"], "5")
        self.evidence["voucher"] = self.evidence["voucher"].replace(series, series * 2)
        with self.assertRaisesRegex(ValueError, "Sales type or GST class changed"):
            verify_evidence(self.expected, self.evidence)

    def test_nil_rated_rule_identifies_the_taxable_tally_item(self):
        expected = {**self.expected, "sales_rule": {"treatment": "NIL"}, "taxes": []}
        with self.assertRaisesRegex(
            ValueError, "mapped stock item as Taxable.*requires Nil Rated",
        ):
            verify_evidence(expected, {**self.evidence, "party": "", "sales_tax_sources": "", "supplier": ""})

    def test_ledger_based_nil_rate_requires_confirmed_distinct_sources(self):
        from .invoice_setup_verification import _verified_nil_rate_source

        expected = {**self.expected, "date": "2026-12-20"}
        rate_fields = "".join(f"<TEMPGST{name}RATE>0</TEMPGST{name}RATE>"
                              for name in ("CGST", "SGST", "IGST", "STATECESS", "CESS", "CESSQTY"))
        voucher = f"""<VOUCHER><DATE>20261219</DATE><ISOPTIONAL>No</ISOPTIONAL>
           <VCHGSTSTATUSISINCLUDED>Yes</VCHGSTSTATUSISINCLUDED><VCHGSTSTATUSISUNCERTAIN>No</VCHGSTSTATUSISUNCERTAIN>
           <ALLINVENTORYENTRIES.LIST><STOCKITEMNAME>Shirt</STOCKITEMNAME><GSTOVRDNTAXABILITY>Nil Rated</GSTOVRDNTAXABILITY>
           <GSTOVRDNTYPEOFSUPPLY>Goods</GSTOVRDNTYPEOFSUPPLY><GSTSOURCETYPE>Ledger</GSTSOURCETYPE>
           <GSTLEDGERSOURCE>Sales 5%</GSTLEDGERSOURCE><HSNSOURCETYPE>Stock Item</HSNSOURCETYPE>
           <HSNITEMSOURCE>Shirt</HSNITEMSOURCE><GSTHSNNAME>62052000</GSTHSNNAME>
           <GSTOVRDNSTOREDNATURE>System Inferred</GSTOVRDNSTOREDNATURE>
           <GSTRATEINFERAPPLICABILITY>As per Masters/Company</GSTRATEINFERAPPLICABILITY>
           <GSTHSNINFERAPPLICABILITY>As per Masters/Company</GSTHSNINFERAPPLICABILITY>{rate_fields}
           <ACCOUNTINGALLOCATIONS.LIST><LEDGERNAME>Sales 5%</LEDGERNAME></ACCOUNTINGALLOCATIONS.LIST>
           </ALLINVENTORYENTRIES.LIST></VOUCHER>"""
        ledger = """<SOURCES><LEDGER><GSTTYPEOFSUPPLY>Goods</GSTTYPEOFSUPPLY>
          <GSTDETAILS.LIST><APPLICABLEFROM>20261218</APPLICABLEFROM></GSTDETAILS.LIST></LEDGER></SOURCES>"""
        evidence = {"item_invoice_example": voucher, "sales_tax_sources": ledger}
        until = date(2026, 12, 20)
        self.assertTrue(_verified_nil_rate_source(expected, evidence, until, "62052000"))
        for original, replacement in (
            ("<VCHGSTSTATUSISUNCERTAIN>No", "<VCHGSTSTATUSISUNCERTAIN>Yes"),
            ("<GSTLEDGERSOURCE>Sales 5%", "<GSTLEDGERSOURCE>Other sales"),
            ("<HSNSOURCETYPE>Stock Item", "<HSNSOURCETYPE>Ledger"),
            ("<TEMPGSTCGSTRATE>0", "<TEMPGSTCGSTRATE>5"),
            ("<GSTOVRDNSTOREDNATURE>System Inferred", "<GSTOVRDNSTOREDNATURE>Override"),
        ):
            with self.subTest(field=original):
                self.assertFalse(_verified_nil_rate_source(expected, {
                    **evidence, "item_invoice_example": voucher.replace(original, replacement),
                }, until, "62052000"))
        self.assertFalse(_verified_nil_rate_source(expected, {
            **evidence, "sales_tax_sources": ledger.replace("20261218", "20261220"),
        }, until, "62052000"))

    def test_missing_cess_does_not_become_zero(self):
        self.evidence["stock"] = self.evidence["stock"].replace("<GSTRATE>0</GSTRATE>", "", 1)
        with self.assertRaises(InvalidOperation):
            verify_evidence(self.expected, self.evidence)

    def test_non_taxable_treatments_require_distinct_explicit_tally_evidence(self):
        from .invoice_setup_verification import _verified_gst_rates

        until = date(2026, 12, 9)
        for treatment, source in (
            ("NIL", "<GSTDETAILS.LIST><APPLICABLEFROM>20260401</APPLICABLEFROM>"
                    "<TAXABILITY>Nil Rated</TAXABILITY><SRCOFGSTDETAILS>Specify Details Here</SRCOFGSTDETAILS></GSTDETAILS.LIST>"),
            ("EXEMPT", "<GSTDETAILS.LIST><APPLICABLEFROM>20260401</APPLICABLEFROM>"
                       "<TAXABILITY>Exempt</TAXABILITY><SRCOFGSTDETAILS>Specify Details Here</SRCOFGSTDETAILS></GSTDETAILS.LIST>"),
            ("NON_GST", "<GSTAPPLICABLE>Not Applicable</GSTAPPLICABLE>"),
        ):
            with self.subTest(treatment=treatment):
                master = fromstring(f"<STOCKITEM>{source}</STOCKITEM>")
                self.assertEqual(set(_verified_gst_rates(master, until, treatment, []).values()), {Decimal(0)})
                with self.assertRaisesRegex(ValueError, "Remove GST tax ledgers"):
                    _verified_gst_rates(master, until, treatment, [{"kind": "IGST", "rate": 0}])
                with self.assertRaisesRegex(ValueError, "requires|did not confirm"):
                    _verified_gst_rates(master, until, "NIL" if treatment != "NIL" else "EXEMPT", [])
        taxable = fromstring(self.evidence["stock"].replace("<BASEUNITS>",
            "<GSTAPPLICABLE>Not Applicable</GSTAPPLICABLE><BASEUNITS>"))
        with self.assertRaisesRegex(ValueError, "as Taxable.*requires Non-GST"):
            _verified_gst_rates(taxable, until, "NON_GST", [])
        with self.assertRaisesRegex(ValueError, "did not confirm Non-GST"):
            _verified_gst_rates(fromstring("<STOCKITEM/>"), until, "NON_GST", [])
        flagged = fromstring("""<STOCKITEM><GSTDETAILS.LIST><APPLICABLEFROM>20260401</APPLICABLEFROM>
            <STATEWISEDETAILS.LIST><ISNONGSTGOODS>Yes</ISNONGSTGOODS></STATEWISEDETAILS.LIST>
            </GSTDETAILS.LIST></STOCKITEM>""")
        self.assertEqual(_verified_gst_rates(flagged, until, "NON_GST", [])["IGST"], 0)
        SubElement(flagged, "ISNONGSTGOODS").text = "No"
        with self.assertRaisesRegex(ValueError, "did not confirm Non-GST"):
            _verified_gst_rates(flagged, until, "NON_GST", [])

    def test_accounting_invoice_uses_live_sales_ledger_rates_without_stock_evidence(self):
        ledger = fromstring(self.evidence.pop("stock"))
        ledger.tag = "LEDGER"
        ledger.set("NAME", self.expected["sales"]["name"])
        ledger.find("GUID").text = self.expected["sales"]["id"]
        ledger.remove(ledger.find("BASEUNITS"))
        SubElement(ledger, "PARENT").text = "Sales Accounts"
        SubElement(ledger, "AFFECTSSTOCK").text = "No"
        self.expected.pop("stock")
        self.expected.update(accounting_invoice=True, sales_rule={"treatment": "TAXABLE"},
            group={"id": "sales-group", "name": "Sales Accounts"},
            party={"id": "party-ledger", "name": "Retail", "parent": "Sundry Debtors", "state": "Kerala",
                   "gstin": "", "registration_type": "Consumer"},
            supplier={"id": "tax-unit", "name": "Registered supplier", "gstin": "32AAAAA0000A1ZB",
                      "state": "Kerala", "effective_from": "2026-04-01"})
        self.expected["voucher"]["class"] = None
        self.evidence["ledgers"] = self.evidence["ledgers"].replace("<GUID>cgst-guid</GUID>",
            "<GUID>cgst-guid</GUID><TAXTYPE>GST</TAXTYPE><GSTDUTYHEAD>Central Tax</GSTDUTYHEAD>").replace(
            "<GUID>sgst-guid</GUID>", "<GUID>sgst-guid</GUID><TAXTYPE>GST</TAXTYPE><GSTDUTYHEAD>State Tax</GSTDUTYHEAD>")
        self.evidence.update(
            party="""<LEDGER NAME="Retail"><GUID>party-ledger</GUID><PARENT>Sundry Debtors</PARENT>
                <ISBILLWISEON>No</ISBILLWISEON><COUNTRYNAME>India</COUNTRYNAME><LEDGSTREGDETAILS.LIST>
                <APPLICABLEFROM>20260401</APPLICABLEFROM><GSTREGISTRATIONTYPE>Consumer</GSTREGISTRATIONTYPE>
                <STATE>Kerala</STATE></LEDGSTREGDETAILS.LIST></LEDGER>""",
            supplier="""<TAXUNIT NAME="Registered supplier"><GUID>tax-unit</GUID><USEDFOR>GST</USEDFOR>
                <GSTREGNUMBER>32AAAAA0000A1ZB</GSTREGNUMBER><GSTREGISTRATIONDETAILS.LIST><FROMDATE>20260401</FROMDATE>
                <REGISTRATIONTYPE>Regular</REGISTRATIONTYPE><ISINACTIVE>No</ISINACTIVE><STATE>Kerala</STATE>
                <ISSTATECESSON>No</ISSTATECESSON></GSTREGISTRATIONDETAILS.LIST></TAXUNIT>""",
            sales_tax_sources=f"""<SOURCES>{tostring(ledger, encoding='unicode')}<GROUP NAME="Sales Accounts">
                <GUID>sales-group</GUID><PARENT>Primary</PARENT><GSTDETAILS.LIST><APPLICABLEFROM>20260401</APPLICABLEFROM>
                <SRCOFGSTDETAILS>As per Company/Group</SRCOFGSTDETAILS></GSTDETAILS.LIST><HSNDETAILS.LIST>
                <APPLICABLEFROM>20260401</APPLICABLEFROM><SRCOFHSNDETAILS>As per Company/Group</SRCOFHSNDETAILS>
                </HSNDETAILS.LIST></GROUP></SOURCES>""",
        )
        verified = verify_evidence(self.expected, self.evidence)
        self.assertTrue(verified["accounting_invoice_verified"])
        self.assertEqual((verified["gst_rate"], verified["item"], verified["unit"]), ("5", "", ""))
        self.assertEqual(verified["tax_ledgers"], ["CGST 2.5%", "SGST 2.5%"])
        ledgers = self.evidence["ledgers"]
        self.evidence["ledgers"] = ledgers.replace("<GSTDUTYHEAD>State Tax", "<GSTDUTYHEAD>Integrated Tax")
        with self.assertRaisesRegex(ValueError, "GST duty type"):
            verify_evidence(self.expected, self.evidence)
        self.evidence["ledgers"] = ledgers
        self.evidence["sales_tax_sources"] = self.evidence["sales_tax_sources"].replace(
            "<AFFECTSSTOCK>No</AFFECTSSTOCK>", "<AFFECTSSTOCK>Yes</AFFECTSSTOCK>")
        with self.assertRaisesRegex(ValueError, "leaves stock unaffected"):
            verify_evidence(self.expected, self.evidence)

    def test_same_ledger_name_with_different_identity_is_held(self):
        self.evidence["ledgers"] = self.evidence["ledgers"].replace("sgst-guid", "wrong-guid")
        with self.assertRaisesRegex(ValueError, "group"):
            verify_evidence(self.expected, self.evidence)

    def test_connector_reuses_reviewed_layout_only_after_live_stock_location_check(self):
        from apps.orders.models import Order
        from . import invoice_setup_verification as verification, optional_execution_authority as authority

        location = {"godown": "Test Depot", "batch": "Primary Batch", "tracking": "Not Applicable",
                    "godown_identity": "location-guid", "stock_identity": "stock-guid"}
        reference = {"reference_voucher_guid": "reviewed-guid", "reference_master_id": 3,
                     "reference_voucher_date": "2026-11-01"}
        expected = {**self.expected, "order": 25, "epoch": 1, "sales_rule": {"name": "Local GST"},
                    "stock_allocation": {**location, "optional_witness": reference["reference_voucher_guid"]},
                    "allocation_review": 7, "discover_item_invoice": True}
        window = {}
        state = mock.Mock(installations={"device": {verification.SLOT: 18, "window": window}})
        request = mock.Mock(data={"action": "claim_invoice_setup_check", "stock_location_check": True})
        work = SimpleNamespace(details={"expected": expected, "installation": "device"},
                               created_at=verification.timezone.now(), actor_id=1)
        approved = {"epoch": 1, "company": "Fixture", "company_guid": "company-id", "endpoint": "localhost"}
        with (mock.patch.object(verification, "require_actual", return_value=approved),
              mock.patch.object(verification, "verification_runtime", return_value={"installation": "device",
                  "data_directory": "fixture", "provider_version": "1"}),
              mock.patch.object(verification.fleet, "require_window"),
              mock.patch.object(verification, "active_provider_work", return_value=False),
              mock.patch.object(verification, "claimed_work", return_value=False),
              mock.patch.object(verification, "_request", return_value=work),
              mock.patch.object(verification, "_expectations_current", return_value=True),
              mock.patch.object(verification, "active_request_administrator", return_value=True),
              mock.patch("apps.business.datasets.operating_context"), mock.patch.object(Order.objects, "filter"),
              mock.patch("apps.tally.invoice_stock_allocation.layout_candidates", return_value=[{"master": 23}]) as candidates,
              mock.patch.object(authority, "_reviews") as reviews,
              mock.patch.object(verification, "verify_evidence") as verify,
              mock.patch.object(verification, "_finish") as finish):
            found = reviews.return_value.filter.return_value.order_by.return_value.values_list.return_value.first
            found.return_value = reference
            check = verification.connector_action(state, "device", request)["check"]
            self.assertFalse(check["discover_item_invoice"])
            self.assertEqual(check["stock_allocation"], expected["stock_allocation"])
            candidates.assert_not_called()
            reviews.return_value.filter.assert_called_with(details__allocation_review=7,
                details__reference_voucher_guid="reviewed-guid", details__reference_voucher_date__lte=expected["date"])
            request.data = {"action": "report_invoice_setup_check", "request": 18, "evidence": self.evidence}
            for bill_wise in (False, True):
                verify.return_value = {"stock_allocation_review": 7, "bill_wise": bill_wise}
                verification.connector_action(state, "device", request)
                verify.assert_called_with(expected, self.evidence, check_stock_location=True)
                self.assertEqual(finish.call_args.args[-1], {"status": "VERIFIED", "stock_allocation_review": 7,
                    "bill_wise": bill_wise, "item_invoice_layout": {"allocation": location, "reference": reference}})
            verify.side_effect = ValueError("The live location changed.")
            verification.connector_action(state, "device", request)
            self.assertEqual(finish.call_args.args[-1], {"status": "FAILED", "message": "The live location changed."})
            window.pop(verification.SLOT)
            request.data = {"action": "claim_invoice_setup_check", "stock_location_check": True}
            found.return_value = None
            check = verification.connector_action(state, "device", request)["check"]
            self.assertTrue(check["discover_item_invoice"])
            self.assertEqual(check["invoice_layout_candidates"], [{"master": 23}])
            candidates.assert_called_once_with(state.connection, expected)
            window.pop(verification.SLOT)
            request.data["reuse_setup"] = True
            checked_at = verification.timezone.now()
            facts = {"item_invoice_layout": {"allocation": location, "reference": reference}}
            with (mock.patch.object(verification, "_shared_invoice_setup", return_value=(facts, checked_at)),
                  mock.patch.object(verification, "verify_invoice_party", return_value={"bill_wise": True}) as party):
                self.assertTrue(verification.connector_action(state, "device", request)["check"]["party_only"])
                request.data = {"action": "report_invoice_setup_check", "request": 18, "evidence": {"party": "test"}}
                verification.connector_action(state, "device", request)
                party.assert_called_once()
                result = finish.call_args.args[-1]
                self.assertEqual(result["status"], "VERIFIED")
                self.assertTrue(result["bill_wise"])
                self.assertEqual(result["setup_checked_at"], checked_at.isoformat())
                self.assertEqual(result["item_invoice_layout"], facts["item_invoice_layout"])

    def test_interrupted_read_reuses_the_same_request_once_after_provider_recovery(self):
        from . import invoice_setup_verification as verification

        window = {verification.SLOT: 18}
        state = mock.Mock(pause=None, installations={"device": {verification.SLOT: 18, "window": window}})
        request = mock.Mock(data={"action": "report_invoice_setup_check", "request": 18, "evidence": None,
                                  "provider_busy": True, "provider_read_only": True})
        work = SimpleNamespace(created_at=verification.timezone.now())
        with (mock.patch.object(verification, "require_actual"),
              mock.patch.object(verification, "verification_runtime", return_value={"installation": "device"}),
              mock.patch.object(verification.fleet, "require_window"),
              mock.patch.object(verification.fleet, "audit") as audit,
              mock.patch.object(verification, "_request", return_value=work),
              mock.patch.object(verification, "_finish") as finish,
              mock.patch.object(verification.TallyManagementAudit.objects, "filter") as prior):
            prior.return_value.exists.return_value = False
            self.assertEqual(verification.connector_action(state, "device", request), {"status": "READING"})
            self.assertEqual(verification.connector_action(state, "device", request), {"status": "READING"})
            audit.assert_called_once_with(state, verification.READ_RETRY, request=18, installation="device")
            verification.close_interrupted(state, "device", window)
            finish.assert_not_called()
            state.pause = {"id": "pause"}
            verification.close_interrupted(state, "device", window)
            finish.assert_called_once()
            state.pause = None
            finish.reset_mock()
            window.pop("retry_invoice_setup_read")
            prior.return_value.exists.return_value = True
            self.assertEqual(verification.connector_action(state, "device", request), {"status": "PROVIDER_BUSY"})
            finish.assert_called_once()
            self.assertNotIn("retry_invoice_setup_read", window)

    def test_shared_setup_preserves_original_expiry_and_excludes_customer_facts(self):
        from datetime import timedelta
        from . import invoice_setup_verification as verification

        now = verification.timezone.now()
        common = {**self.expected, "epoch": "epoch", "sales_rule": {"name": "Local"}, "checkpoints": {"units": "digest"}}
        old = {**common, "party": {"name": "First"}, "order": 1, "party_fingerprint": "first"}
        new = {**common, "party": {"name": "Second"}, "order": 2, "party_fingerprint": "second"}
        result = {"status": "VERIFIED", "checked_at": now.isoformat(), "bill_wise": True, "bill_credit_period": "30 Days",
                  "setup_checked_at": (now - timedelta(minutes=2)).isoformat(), "item_invoice_layout": {"allocation": {}},
                  "class_calculation": {"gst_ledgers": [{"ledger": "Local tax", "remove_zero": True}], "rounding": None}}
        state = SimpleNamespace(connection_id=4, scope={"brand": 5})
        with (mock.patch.object(verification, "TallyManagementAudit") as audits,
              mock.patch.object(verification.fleet, "public_scope", return_value={"revision": 3})):
            requests = mock.Mock()
            requests.values_list.return_value = [(23, old)]
            outcomes = mock.Mock()
            observations = outcomes.order_by.return_value
            observations.values_list.return_value = [result]
            audits.objects.filter.side_effect = [requests, outcomes] * 3
            facts, checked_at = verification._shared_invoice_setup(state, "paired", new)
            self.assertEqual(audits.objects.filter.call_args_list[1].kwargs["details__request__in"], [23])
            self.assertEqual(facts, {"item_invoice_layout": {"allocation": {}}, "class_calculation": result["class_calculation"]})
            self.assertEqual(checked_at.isoformat(), result["setup_checked_at"])
            observations.values_list.return_value = [{**result, "setup_checked_at": (now - timedelta(minutes=6)).isoformat()}]
            self.assertIsNone(verification._shared_invoice_setup(state, "paired", new))
            observations.values_list.return_value = []
            self.assertIsNone(verification._shared_invoice_setup(state, "paired", {**new, "checkpoints": {"units": "changed"}}))
            self.assertEqual(audits.objects.filter.call_args.kwargs["details__request__in"], [])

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
        self.evidence["party"] = observed.replace("<ISBILLWISEON>",
            "<BILLCREDITPERIOD>30 Days</BILLCREDITPERIOD><ISBILLWISEON>")
        self.assertEqual(verify_evidence(self.expected, self.evidence)["bill_credit_period"], "30 Days")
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
        ).replace("<METHODTYPE>GST</METHODTYPE>",
                  "<METHODTYPE>GST</METHODTYPE><LEDGERFROMITEM>No</LEDGERFROMITEM><REMOVEZEROENTRIES>Yes</REMOVEZEROENTRIES>")
        qualification = verify_class_evidence(self.expected, self.evidence, qualify_adjustments=True)
        self.assertEqual(qualification["adjustments"], [
            {"ledger": "Round Off", "method": "As Total Amount Rounding", "round_limit": 1},
        ])
        self.assertEqual(qualification["class_calculation"], {
            "gst_ledgers": [{"ledger": "CGST 2.5%", "remove_zero": True}, {"ledger": "SGST 2.5%", "remove_zero": True}],
            "rounding": {"ledger": "Round Off", "increment": 1},
        })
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


class InvoiceSetupCustomerRegistrationTests(TestCase):
    def setUp(self):
        self.stock = "11111111-1111-4111-8111-111111111111"
        self.party = SimpleNamespace(external_id="party-guid", name="Consumer customer",
                                     parent_group=SimpleNamespace(name="Sundry Debtors"),
                                     gst_registration_type="", gstin="", country="India")
        self.customer = SimpleNamespace(pk=5, tally_ledger_id=6, tally_ledger=self.party,
            gst="", gst_registration_type="CONSUMER", country="IN", state="Kerala", state_code="32",
            place_of_supply="Kerala", place_of_supply_code="32", supply_classification="DOMESTIC")
        self.supplier = SimpleNamespace(external_id="supplier-guid", name="Supplier GST", gstin="32AAAAA0000A1ZB",
            registration_type="Regular", state="Kerala", effective_from=date(2026, 4, 1))
        self.connection = SimpleNamespace(pk=3, dataset_observed_guid="company-guid", sales_rules=None,
            accounting_config={"invoice_stock_catalog_id": self.stock, "unit": "pcs", "gst_registration_id": 9,
                               "supplier_gstin": self.supplier.gstin, "supplier_state_code": "32"})
        records = {"stock_masters": {self.stock: {"name": "Shirts", "unit": "pcs"}},
                   "units": {"unit-guid": {"name": "pcs"}}, "gst_registrations": {"supplier-guid": {"name": "Supplier GST"}}}
        self.checkpoints = {component: SimpleNamespace(digest=component, evidence={"records": rows,
                            "usable": {key.replace("-", ""): True for key in rows}})
                            for component, rows in records.items()}

    def expectations(self, kinds=("CGST", "SGST")):
        from . import invoice_setup_verification as verification
        from .models import TallyGstRegistration

        facts = {"decision": 1, "voucher": {"id": "voucher-guid"}, "taxes": [{"kind": kind} for kind in kinds]}
        with (mock.patch.object(verification, "_preparation_only", return_value=True),
              mock.patch("apps.tally.invoice_class_qualification.current", return_value=facts),
              mock.patch("apps.tally.invoice_stock_allocation.current", return_value=None),
              mock.patch("apps.tally.dispatch_readiness._partial_dispatch_checkpoints", return_value=self.checkpoints),
              mock.patch("apps.tally.dispatch_readiness.customer_association_ready", return_value=True),
              mock.patch("apps.tally.dispatch_readiness._checkpoint_ledger_observed_at", return_value=True),
              mock.patch.object(TallyGstRegistration.objects, "filter") as registrations):
            registrations.return_value.first.return_value = self.supplier
            return verification._durable_expectations(SimpleNamespace(pk=7, customer=self.customer), self.connection,
                SimpleNamespace(provenance="dataset:2@1"), {"epoch": 1}, (11, 12, "5%"), voucher_date=date(2026, 12, 16))

    def test_blank_gstin_is_accepted_for_explicit_consumer_and_unregistered_with_correct_tax_kinds(self):
        for registration, wire_type in (("CONSUMER", "Consumer"), ("UNREGISTERED", "Unregistered")):
            for state, code, kinds in (("Kerala", "32", ("CGST", "SGST")), ("Tamil Nadu", "33", ("IGST",))):
                with self.subTest(registration=registration, state=state):
                    self.customer.gst_registration_type = registration
                    self.customer.state = self.customer.place_of_supply = state
                    self.customer.state_code = self.customer.place_of_supply_code = code
                    expected = self.expectations(kinds)
                    self.assertEqual(expected["party"]["gstin"], "")
                    self.assertEqual(expected["party"]["registration_type"], wire_type)
                    self.assertEqual(expected["party"]["state"], state)
                    self.assertEqual({row["kind"] for row in expected["taxes"]}, set(kinds))

    def test_registered_missing_or_invalid_gstin_and_unknown_registration_still_fail(self):
        for registration, gstin in (("REGULAR", ""), ("REGULAR", "invalid"), ("", ""),
                                    ("OTHER", ""), ("UNREGISTERED", "32AAAAA0000A1ZB"),
                                    ("CONSUMER", "32AAAAA0000A1ZB")):
            with self.subTest(registration=registration, gstin=gstin):
                self.customer.gst_registration_type, self.customer.gst = registration, gstin
                with self.assertRaises(ValidationError):
                    self.expectations()
        self.customer.gst_registration_type, self.customer.gst = "REGULAR", "32AAAAA0000A1ZB"
        self.assertEqual(self.expectations()["party"]["gstin"], self.customer.gst)

    def test_registered_buyer_and_destination_have_distinct_verified_states(self):
        self.customer.gst_registration_type, self.customer.gst = "REGULAR", "32AAAAA0000A1ZB"
        self.customer.place_of_supply, self.customer.place_of_supply_code = "Tamil Nadu", "33"
        expected = self.expectations(("IGST",))["party"]
        self.assertEqual((expected["buyer_state"], expected["state"]), ("Kerala", "Tamil Nadu"))
        party = fromstring("""<LEDGER><COUNTRYNAME>India</COUNTRYNAME><LEDGSTREGDETAILS.LIST>
            <APPLICABLEFROM>20260401</APPLICABLEFROM><GSTREGISTRATIONTYPE>Regular</GSTREGISTRATIONTYPE>
            <GSTIN>32AAAAA0000A1ZB</GSTIN><STATE>Kerala</STATE><PLACEOFSUPPLY>Tamil Nadu</PLACEOFSUPPLY>
            </LEDGSTREGDETAILS.LIST></LEDGER>""")
        args = (party, expected["gstin"], expected["state"], date(2026, 12, 16))
        self.assertEqual(_verify_domestic_party_registration(*args, buyer_state=expected["buyer_state"])["state"], "Kerala")
        with self.assertRaises(CustomerLedgerConflict):
            _verify_domestic_party_registration(*args, buyer_state="Tamil Nadu")

    def test_blank_legacy_customer_registration_uses_confirmed_imported_unregistered_ledger(self):
        self.customer.gst_registration_type = ""
        self.party.gst_registration_type = "Unregistered/Consumer"
        expected = self.expectations()
        self.assertEqual(expected["customer_registration_type"], "UNREGISTERED")
        self.assertEqual(expected["party"]["registration_type"], "Unregistered")
        party = fromstring("""<LEDGER><COUNTRYNAME>India</COUNTRYNAME><LEDGSTREGDETAILS.LIST>
            <APPLICABLEFROM>20260401</APPLICABLEFROM><GSTREGISTRATIONTYPE>Unregistered/Consumer</GSTREGISTRATIONTYPE>
            <STATE>Kerala</STATE></LEDGSTREGDETAILS.LIST></LEDGER>""")
        _verify_domestic_party_registration(party, "", "Kerala", date(2026, 12, 16), registration_type="Unregistered")
        self.party.gstin = "32AAAAA0000A1ZB"
        with self.assertRaises(ValidationError):
            self.expectations()

    def test_no_gstin_does_not_bypass_place_of_supply_supplier_or_tax_ledger_checks(self):
        self.customer.state = self.customer.state_code = self.customer.place_of_supply = self.customer.place_of_supply_code = ""
        with self.assertRaises(ValidationError):
            self.expectations()
        self.customer.state = self.customer.place_of_supply = "Kerala"
        self.customer.state_code = self.customer.place_of_supply_code = "32"
        with self.assertRaises(ValidationError):
            self.expectations(("IGST",))
        self.supplier.gstin = ""
        with self.assertRaisesRegex(ValidationError, "supplier GST registration"):
            self.expectations()

    def test_native_readback_preserves_consumer_identity_and_rejects_conflicting_gstin(self):
        expected = self.expectations()
        party = fromstring("""<LEDGER><COUNTRYNAME>India</COUNTRYNAME><LEDGSTREGDETAILS.LIST>
            <APPLICABLEFROM>20260401</APPLICABLEFROM><GSTREGISTRATIONTYPE>Consumer</GSTREGISTRATIONTYPE>
            <STATE>Kerala</STATE></LEDGSTREGDETAILS.LIST></LEDGER>""")
        args = (party, expected["party"]["gstin"], expected["party"]["state"], date(2026, 12, 16))
        _verify_domestic_party_registration(*args, registration_type=expected["party"]["registration_type"])
        party.find("LEDGSTREGDETAILS.LIST/GSTREGISTRATIONTYPE").text = "Unregistered"
        with self.assertRaises(CustomerLedgerConflict):
            _verify_domestic_party_registration(*args, registration_type="Consumer")
        party.find("LEDGSTREGDETAILS.LIST/GSTREGISTRATIONTYPE").text = "Consumer"
        from xml.etree.ElementTree import SubElement
        SubElement(party.find("LEDGSTREGDETAILS.LIST"), "GSTIN").text = "32AAAAA0000A1ZB"
        with self.assertRaises(CustomerLedgerConflict):
            _verify_domestic_party_registration(*args, registration_type="Consumer")


class InvoiceVerificationPollingTests(TransactionTestCase):
    def test_pending_setup_is_visible_at_a_busy_provider_boundary(self):
        from .invoice_setup_verification import SLOT, pending

        state = SimpleNamespace(pause={}, installations={"paired": {SLOT: 9, "window": {"master_request": 4}}})
        self.assertFalse(pending(state, "paired"))
        self.assertTrue(pending(state, "paired", include_busy=True))
        state.pause = {"id": "held"}
        self.assertFalse(pending(state, "paired", include_busy=True))

    def test_new_tally_managed_draft_never_generates_a_bill_reference(self):
        from .invoice_setup_verification import new_bill_allocations

        draft = {"invoice_number": "INV-1", "total": "42.00", "bill_wise": True}
        self.assertEqual(new_bill_allocations(draft), [{"name": "INV-1", "type": "New Ref", "amount": "-42.00"}])
        for tracking in (True, False, None):
            self.assertEqual(new_bill_allocations({**draft, "bill_wise": tracking, "bill_allocation_policy": "TALLY"}), [])

    def test_poll_reads_result_committed_while_the_request_slot_clears(self):
        from apps.business.models import Brand
        from . import invoice_setup_verification as verification
        from .models import TallyCompanyConnection, TallyManagementAudit

        brand = Brand.objects.create(name="Invoice polling fixture")
        company = TallyCompanyConnection.objects.create(company=brand, external_id="invoice-polling")
        context = SimpleNamespace(brand_id=brand.pk, dataset_id=None, provenance=3)
        scope = {"brand": brand.pk, "revision": 3}
        work = TallyManagementAudit.objects.create(company=brand, connection=company, action=verification.REQUEST,
            details={"scope": scope, "expected": {"order": 1, "revision": 3}, "installation": "paired"})
        evidence = {"status": "VERIFIED", "bill_wise": True}

        def connector_finishes(_):
            TallyManagementAudit.objects.get_or_create(company=brand, connection=company, action=verification.RESULT,
                details={"request": work.pk, "result": evidence})
            return SimpleNamespace(), "paired", {}, None

        with (mock.patch.object(verification, "_entry", side_effect=connector_finishes),
              mock.patch.object(verification.fleet, "public_scope", return_value=scope),
              mock.patch.object(verification, "_expectations_current", return_value=True),
              mock.patch.object(verification, "active_request_administrator", return_value=True)):
            self.assertEqual(verification.read(SimpleNamespace(pk=1), context, work.pk), {"request": work.pk, **evidence})

    def test_draft_reuses_saved_setup_across_parties_and_preserves_unknown_bill_tracking(self):
        from apps.business.models import Brand
        from django.db import connection
        from . import invoice_setup_verification as verification
        from .models import TallyCompanyConnection, TallyManagementAudit

        if connection.vendor != "postgresql":
            self.skipTest("PostgreSQL is required for JSON containment.")
        brand = Brand.objects.create(name="Fleet draft fixture")
        company = TallyCompanyConnection.objects.create(company=brand, external_id="fleet-draft")
        state = SimpleNamespace(connection_id=company.pk)
        scope = {"brand": brand.pk, "revision": 3}
        common = {"sales_rule": {"rate": "5"}, "revision": 3, "config": "old-config"}
        first = {**common, "order": 1, "party": {"id": "first"}, "date": "2026-12-12",
                 "checkpoints": {"units": "current-units", "ledgers": "old-ledgers"}}
        second = {**first, "order": 2, "party": {"id": "second"}, "date": "2026-12-13",
                  "checkpoints": {**first["checkpoints"], "ledgers": "current-ledgers"}}
        evidence = {"status": "VERIFIED", "bill_wise": True, "item_invoice_layout": {"allocation": {}},
                    "checked_at": verification.timezone.now().isoformat(), "item": "Shirt", "unit": "Nos",
                    "hsn": "6105", "gst_rate": "5", "cgst_rate": "2.5", "sgst_rate": "2.5", "igst_rate": "5",
                    "cess_rate": "0", "state_cess_rate": "0", "tax_ledgers": [], "adjustments": []}
        request = TallyManagementAudit.objects.create(company=brand, connection=company, action=verification.REQUEST,
            details={"scope": scope, "expected": first, "installation": "paired"})
        TallyManagementAudit.objects.create(company=brand, connection=company, action=verification.RESULT,
            details={"request": request.pk, "result": evidence})

        with mock.patch.object(verification.fleet, "public_scope", return_value=scope):
            result = verification._saved_shipment_setup(state, "paired", second)
            self.assertTrue(result["saved_setup"])
            self.assertEqual(result["date"], second["date"])
            self.assertIsNone(result["bill_wise"])
            self.assertNotIn("item_invoice_layout", result)
            self.assertIsNone(verification._saved_shipment_setup(state, "paired", {**second, "config": "changed"}))
            self.assertIsNone(verification._saved_shipment_setup(state, "paired", {**second,
                "checkpoints": {"units": "changed"}}))
            TallyManagementAudit.objects.create(company=brand, connection=company, action=verification.RESULT,
                details={"request": request.pk, "result": {"status": "FAILED", "issue": "CUSTOMER_LEDGER"}})
            self.assertTrue(verification._saved_shipment_setup(state, "paired", second)["saved_setup"])
            TallyManagementAudit.objects.create(company=brand, connection=company, action=verification.RESULT,
                details={"request": request.pk, "result": {"status": "FAILED"}})
            self.assertIsNone(verification._saved_shipment_setup(state, "paired", second))

    def test_postgresql_reuses_setup_across_customers_only_for_exact_scope(self):
        from apps.business.models import Brand
        from django.db import connection
        from . import invoice_setup_verification as verification
        from .models import TallyCompanyConnection, TallyManagementAudit

        if connection.vendor != "postgresql":
            self.skipTest("PostgreSQL is required for JSON containment.")
        brand = Brand.objects.create(name="Invoice setup reuse fixture")
        company = TallyCompanyConnection.objects.create(company=brand, external_id="reuse-fixture")
        state = SimpleNamespace(connection_id=company.pk, scope={"brand": brand.pk})
        scope = {"brand": brand.pk, "revision": 3, "epoch": "source"}
        common = {"sales_rule": {"id": 1}, "checkpoints": {"units": "current"}, "date": "2026-12-12"}
        first = {**common, "order": 1, "party": {"name": "First"}, "party_fingerprint": "first"}
        second = {**common, "order": 2, "party": {"name": "Second"}, "party_fingerprint": "second",
                  "customer_registration_type": "UNREGISTERED"}
        evidence = {"item_invoice_layout": {"allocation": {"batch": "Primary Batch"}}}
        checked_at = verification.timezone.now()

        def request_result(expected, result, *, installation="paired"):
            request = TallyManagementAudit.objects.create(company=brand, connection=company, action=verification.REQUEST,
                details={"scope": scope, "expected": expected, "installation": installation})
            TallyManagementAudit.objects.create(company=brand, connection=company, action=verification.RESULT,
                details={"request": request.pk, "result": result})

        request_result(first, {"status": "VERIFIED", "bill_wise": True, "checked_at": checked_at.isoformat(), **evidence})
        request_result(second, {"status": "FAILED", "issue": "CUSTOMER_LEDGER"})
        request_result({**first, "stock_allocation": {"batch": "Other"}}, {"status": "FAILED"})
        request_result(first, {"status": "FAILED"}, installation="other")
        with mock.patch.object(verification.fleet, "public_scope", return_value=scope):
            self.assertEqual(verification._shared_invoice_setup(state, "paired", second), (evidence, checked_at))
            self.assertIsNone(verification._shared_invoice_setup(state, "paired", {**second, "date": "2026-12-13"}))
            request_result(first, {"status": "FAILED"})
            self.assertIsNone(verification._shared_invoice_setup(state, "paired", second))

    def test_rule_reuse_survives_unrelated_master_changes_without_renewing_expiry(self):
        from apps.business.models import Brand
        from django.db import connection
        from . import invoice_setup_verification as verification
        from .models import TallyCompanyConnection, TallyManagementAudit

        if connection.vendor != "postgresql":
            self.skipTest("PostgreSQL is required for JSON containment.")
        brand = Brand.objects.create(name="Rule revision fixture")
        company = TallyCompanyConnection.objects.create(company=brand, external_id="rule-revision")
        scope = {"brand": brand.pk, "revision": 3}
        state = SimpleNamespace(connection_id=company.pk, scope=scope)
        first = {"order": 1, "party": {"id": "first"}, "sales_rule": {"id": 7},
                 "checkpoints": {"ledgers": "old"}, "rule_dependencies": "selected", "date": "2026-12-13"}
        second = {**first, "order": 2, "party": {"id": "second"}, "checkpoints": {"ledgers": "new"}}
        work = TallyManagementAudit.objects.create(company=brand, connection=company, action=verification.REQUEST,
            details={"scope": scope, "expected": first, "installation": "paired"})
        now = timezone.now()
        evidence = {"status": "VERIFIED", "party_location": {"state": "Kerala"}, "bill_wise": True,
                    "checked_at": now.isoformat(), "accounting_invoice_verified": True}
        def result(**fields):
            TallyManagementAudit.objects.create(company=brand, connection=company, action=verification.RESULT,
                details={"request": work.pk, "result": {**evidence, **fields}})

        result()
        with mock.patch.object(verification.fleet, "public_scope", return_value=scope):
            self.assertEqual(verification._shared_invoice_setup(state, "paired", second),
                             ({"accounting_invoice_verified": True}, now))
            self.assertIsNone(verification._shared_invoice_setup(state, "paired", {**second, "rule_dependencies": "changed"}))
            result(adjustments=[{"ledger": "Adjustment"}], adjustment_digest="old")
            with mock.patch.object(verification, "_adjustment_digest", return_value="new"):
                self.assertIsNone(verification._shared_invoice_setup(state, "paired", second))
            result(setup_checked_at=(now - verification.MAX_AGE).isoformat())
            self.assertIsNone(verification._shared_invoice_setup(state, "paired", second))

    def test_polling_checks_administrator_access_without_a_write_transaction(self):
        reviewer = get_user_model().objects.create(
            username="invoice-preview-admin", email="invoice-preview-admin@example.invalid", is_superuser=True,
        )
        self.assertTrue(active_request_administrator(reviewer.pk, 1, lock=False))
        reviewer.is_active = False
        reviewer.save(update_fields=["is_active"])
        self.assertFalse(active_request_administrator(reviewer.pk, 1, lock=False))
