from django.test import SimpleTestCase

from .customer_ledger import _imported_invoice
from .serializers import VoucherInvoiceInput


class TallyEInvoiceImportTests(SimpleTestCase):
    def test_native_irn_is_optional_and_retained_on_imported_document(self):
        source = {"source_observed": True, "item_lines": [], "ledger_lines": [],
                  "entry_mode": "Accounting Invoice", "voucher_class": "", "narration": "",
                  "party_name": "Buyer", "party_address": "", "party_gstin": ""}
        serializer = VoucherInvoiceInput(data=source)
        self.assertTrue(serializer.is_valid(), serializer.errors)
        self.assertNotIn("e_invoice", _imported_invoice(serializer.validated_data, "Tally", "Buyer"))
        metadata = {"irn": "a" * 64, "acknowledgement_number": "12345",
                    "acknowledgement_date": "16-Dec-2026"}
        serializer = VoucherInvoiceInput(data={**source, "e_invoice": metadata})
        self.assertTrue(serializer.is_valid(), serializer.errors)
        self.assertEqual(_imported_invoice(serializer.validated_data, "Tally", "Buyer")["e_invoice"], metadata)
        serializer = VoucherInvoiceInput(data={**source, "e_invoice": {**metadata, "irn": "invalid"}})
        self.assertFalse(serializer.is_valid())
