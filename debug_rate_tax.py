import django
import os
os.environ.setdefault('DJANGO_SETTINGS_MODULE', 'config.settings_local_test')
django.setup()

from django.test import override_settings
from django.test.utils import setup_test_environment
from django.db import connection
from django.test.runner import DiscoverRunner

from apps.tally.tests import TallyTestBase
from apps.tally.models import TallyLedger, TallyVoucherType
from apps.tally.services import customer_ledger_classification, invoice_validation_errors, _outbound_invoice_snapshot
from apps.orders.models import Order, DispatchInvoice
from django.utils import timezone
from decimal import Decimal

@override_settings(PASSWORD_HASHERS=["django.contrib.auth.hashers.MD5PasswordHasher"], TALLY_OUTBOUND_WRITES_ENABLED=False)
class DebugCase(TallyTestBase):
    def run_self(self):
        TallyTestBase.setUp(self)
        self.customer.state = "Maharashtra"
        self.customer.state_code = "27"
        self.customer.gst = "27ABCDE1234F1Z5"
        self.customer.gst_registration_type = "REGULAR"
        self.customer.save()
        
        ledgers_before = list(TallyLedger.objects.all())
        self.log(f'LEDGERS_BEFORE: {len(ledgers_before)}')
        for l in ledgers_before:
            self.log(f'  id={l.id} name={l.name!r} group_path={l.group_path!r}')
        
        self.connection.accounting_config = {"voucher_type": "Sales", "sales_ledger": "Sales",
            "voucher_mode": "INVENTORY", "invoice_representation": "INVENTORY",
            "unit": "pcs", "supplier_state": "Maharashtra",
            "supplier_state_code": "27", "supplier_gstin": "27ABCDE1234F1Z5",
            "tax_ledgers": [
                {"ledger": "Output CGST", "rate": "2.5", "kind": "CGST"},
                {"ledger": "Output SGST", "rate": "2.5", "kind": "SGST"}]}
        self.connection.verified_company_identifier = self.connection.external_id
        self.connection.save()
        
        ledger_row = TallyLedger.objects.create(company=self.company, connection=self.connection,
            external_id="party", name="Customer", customer=self.customer, is_customer=True,
            group_path="Sundry Debtors")
        sales_ledger_row = TallyLedger.objects.create(company=self.company, connection=self.connection,
            external_id="sales", name="Sales", group_path="Primary -> Sales Accounts")
        vt = TallyVoucherType.objects.create(company=self.company, connection=self.connection,
            external_id="vt-sales", name="Sales", is_inventory_voucher=True, numbering_method="Automatic")
        
        self.log(f'LEDGER_ROW pk={ledger_row.pk} group_path={ledger_row.group_path!r} parent_group_id={ledger_row.parent_group_id}')
        cls = customer_ledger_classification(ledger_row)
        self.log(f'customer_ledger_classification={cls!r}')
        
        # Check all ledgers for this company
        all_ledgers = list(TallyLedger.objects.filter(company=self.company))
        self.log(f'TOTAL COMPANY LEDGERS: {len(all_ledgers)}')
        for l in all_ledgers:
            self.log(f'  company_ledger id={l.id} name={l.name!r} group_path={l.group_path!r} customer_id={l.customer_id}')
        
        order = Order.objects.create(customer=self.customer, agent=self.agent, status="DISPATCHED")
        invoice = DispatchInvoice.objects.create(original_order=order, dispatch_order=order, customer=self.customer,
            invoice_number="INV-A", sequence=1, subtotal=Decimal("55380"), tax=Decimal("2769"), total=Decimal("58149"),
            review_status="APPROVED", dispatched_at=timezone.now(),
            item_snapshot=[{"item_price":"330","quantity":"9","piece_count":"1","tax":"0","stock_mapping_status":"VERIFIED","verified_tally_stock_identity":"JS","stock_item_description":"JS","hsn":"62052000","unit":"pcs"},
                          {"item_price":"340","quantity":"80","piece_count":"1","tax":"0","stock_mapping_status":"VERIFIED","verified_tally_stock_identity":"JS","stock_item_description":"JS","hsn":"62052000","unit":"pcs"}])
        
        snap = _outbound_invoice_snapshot(invoice, self.connection, ledger_row)
        self.log(f'SNAP ledger_id={snap.get("ledger_id")!r}')
        self.log(f'SNAP rule_diagnostics:')
        for k, v in snap.get("rule_diagnostics", {}).items():
            self.log(f'  {k}: blocking={v.get("invoice_blocking")} classification={v.get("classification")}')
        errs = invoice_validation_errors(snap)
        self.log(f'invoice_validation_errors={errs!r}')


if __name__ == '__main__':
    case = DebugCase('__init__')
    case.run_self()