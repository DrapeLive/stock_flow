from unittest import TestCase
from uuid import uuid4
from xml.etree import ElementTree

from rest_framework.exceptions import ValidationError

from .invoice_stock_allocation import verify_allocation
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
