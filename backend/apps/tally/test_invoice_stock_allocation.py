from unittest import TestCase
from uuid import uuid4
from xml.etree import ElementTree

from rest_framework.exceptions import ValidationError

from .invoice_stock_allocation import observed_invoice_layout, sole_location_layout, verify_allocation
from .invoice_setup_verification import verify_current_stock_location


class InvoiceStockAllocationTests(TestCase):
    def setUp(self):
        company = str(uuid4())
        stock = {"id": f"{company}-00000001", "name": "Test Shirt", "unit": "Nos"}
        self.location = f"{company}-00000002"
        self.scope = dict(company=company, stock=stock, voucher_type="Local GST", voucher_class="Item 5%")
        self.packet = {
            "stock": f'<STOCKITEM NAME="Test Shirt"><GUID>{stock["id"]}</GUID><BASEUNITS>Nos</BASEUNITS>'
                     '<ISBATCHWISEON>No</ISBATCHWISEON></STOCKITEM>',
            "location": f'<GODOWN NAME="Test Depot"><GUID>{self.location}</GUID></GODOWN>',
            "optional": self.witness(f"{company}-00000003", "Yes"),
            "independent": self.witness(f"{company}-00000004", "No"),
        }

    @staticmethod
    def witness(guid, optional):
        return f"""<VOUCHER><GUID>{guid}</GUID><VOUCHERTYPENAME>Local GST</VOUCHERTYPENAME>
          <CLASSNAME>Item 5%</CLASSNAME><VCHENTRYMODE>Item Invoice</VCHENTRYMODE><ISINVOICE>Yes</ISINVOICE>
          <ISOPTIONAL>{optional}</ISOPTIONAL><ISCANCELLED>No</ISCANCELLED><ISDELETED>No</ISDELETED>
          <ALLINVENTORYENTRIES.LIST><STOCKITEMNAME>Test Shirt</STOCKITEMNAME>
            <ACTUALQTY>3 Nos</ACTUALQTY><BILLEDQTY>3 Nos</BILLEDQTY><AMOUNT>60.00</AMOUNT>
            <BATCHALLOCATIONS.LIST><GODOWNNAME>Test Depot</GODOWNNAME><BATCHNAME>Test Batch</BATCHNAME>
              <TRACKINGNUMBER>Not Applicable</TRACKINGNUMBER><ACTUALQTY>3 Nos</ACTUALQTY>
              <BILLEDQTY>3 Nos</BILLEDQTY><AMOUNT>60.00</AMOUNT></BATCHALLOCATIONS.LIST>
          </ALLINVENTORYENTRIES.LIST></VOUCHER>"""

    def test_matches_explicit_allocation_and_company_owned_location(self):
        allocation = verify_allocation(self.packet, **self.scope)
        self.assertEqual((allocation["godown"], allocation["batch"], allocation["tracking"], allocation["godown_identity"]),
                         ("Test Depot", "Test Batch", "Not Applicable", self.location))

    def test_holds_missing_or_different_allocations(self):
        original = self.packet["optional"]
        for bad in (original.replace("Test Batch", "Other Batch"),
                    original.replace("<TRACKINGNUMBER>Not Applicable</TRACKINGNUMBER>", ""),
                    original.replace("<ACTUALQTY>3 Nos</ACTUALQTY>", "<ACTUALQTY>4 Nos</ACTUALQTY>", 1)):
            with self.subTest(bad=bad), self.assertRaises(ValidationError):
                verify_allocation({**self.packet, "optional": bad}, **self.scope)

    def test_live_stock_and_location_must_match_the_review(self):
        allocation = verify_allocation(self.packet, **self.scope)
        stock = ElementTree.fromstring(self.packet["stock"])
        evidence = {"stock_location": self.packet["location"]}
        verify_current_stock_location(stock, evidence, allocation)
        with self.assertRaisesRegex(ValueError, "identity or name"):
            verify_current_stock_location(stock, {"stock_location": evidence["stock_location"].replace(
                self.location, f"{self.scope['company']}-00000007")}, allocation)
        stock.find("ISBATCHWISEON").text = "Yes"
        with self.assertRaisesRegex(ValueError, "batch-management"):
            verify_current_stock_location(stock, evidence, allocation)

    def test_live_layout_uses_same_company_regular_voucher_without_an_approval(self):
        stock = ElementTree.fromstring(self.packet["stock"])
        expected = {"stock": self.scope["stock"], "date": "2026-12-11",
                    "voucher": {"name": self.scope["voucher_type"], "class": self.scope["voucher_class"]}}
        voucher = self.packet["independent"].replace("</VOUCHER>",
            "<DATE>20261210</DATE><MASTERID>4</MASTERID></VOUCHER>")
        evidence = {"item_invoice_example": voucher, "example_stock_location": self.packet["location"]}
        layout = observed_invoice_layout(stock, evidence, expected)
        self.assertEqual(layout["allocation"]["godown_identity"], self.location)
        self.assertEqual(layout["reference"]["reference_master_id"], 4)
        with self.assertRaisesRegex(ValueError, "does not match"):
            observed_invoice_layout(stock, {**evidence, "item_invoice_example": voucher.replace("Item 5%", "Other")}, expected)
        with self.assertRaisesRegex(ValueError, "company-owned"):
            observed_invoice_layout(stock, {**evidence, "example_stock_location": self.packet["location"].replace(
                self.location, f"{uuid4()}-00000002")}, expected)
        stock.find("ISBATCHWISEON").text = "Yes"
        self.assertIsNone(observed_invoice_layout(stock, evidence, expected))

    def test_live_layout_can_use_the_selected_item_from_a_mixed_voucher(self):
        stock = ElementTree.fromstring(self.packet["stock"])
        expected = {"stock": self.scope["stock"], "date": "2026-12-11",
                    "voucher": {"name": self.scope["voucher_type"], "class": self.scope["voucher_class"]}}
        voucher = self.packet["independent"].replace("</VOUCHER>", """
            <ALLINVENTORYENTRIES.LIST><STOCKITEMNAME>Unrelated shoe</STOCKITEMNAME></ALLINVENTORYENTRIES.LIST>
            <DATE>20261210</DATE><MASTERID>4</MASTERID></VOUCHER>""")
        evidence = {"item_invoice_example": voucher, "example_stock_location": self.packet["location"]}
        self.assertEqual(observed_invoice_layout(stock, evidence, expected)["allocation"]["godown"], "Test Depot")
        with self.assertRaisesRegex(ValueError, "bounded"):
            observed_invoice_layout(stock, {**evidence, "item_invoice_example": voucher.replace("Test Shirt", "Other")}, expected)

    def test_new_item_can_use_sole_verified_storage_without_historical_voucher(self):
        stock = ElementTree.fromstring(self.packet["stock"])
        expected = {"stock": self.scope["stock"], "voucher": {"class": "Item 5%"}}
        location = self.packet["location"].replace("</GODOWN>", "<HASNOSPACE>No</HASNOSPACE>"
            "<ISINTERNAL>No</ISINTERNAL><ISEXTERNAL>No</ISEXTERNAL></GODOWN>")
        evidence = {"invoice_godowns": f"<GODOWNS>{location}</GODOWNS>"}
        layout = sole_location_layout(stock, evidence, expected)
        self.assertEqual(layout["reference"], {"location_basis": "SOLE_COMPANY_GODOWN"})
        self.assertEqual(layout["allocation"], {"godown": "Test Depot", "godown_identity": self.location,
            "stock_identity": self.scope["stock"]["id"], "batch": "Primary Batch", "tracking": "Not Applicable"})
        for unsafe in (f"{location}{location}", location.replace("<HASNOSPACE>No", "<HASNOSPACE>Yes"),
                       location.replace("<ISEXTERNAL>No</ISEXTERNAL>", "")):
            self.assertIsNone(sole_location_layout(stock, {"invoice_godowns": f"<GODOWNS>{unsafe}</GODOWNS>"}, expected))
