from decimal import InvalidOperation
from unittest import TestCase

from .invoice_setup_verification import _sending_requirements, verify_evidence


class InvoiceSetupEvidenceTests(TestCase):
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
