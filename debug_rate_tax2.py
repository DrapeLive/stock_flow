import sys
import os
os.environ.setdefault('DJANGO_SETTINGS_MODULE', 'config.settings_local_test')

import django
django.setup()

from django.test import TestCase, override_settings
from django.core.management import call_command
from django.test.utils import setup_test_environment
from django.db import connection

# Create test database tables
from django.apps import apps
from django.db import connections
from django.test.runner import DiscoverRunner

class TestRunner(DiscoverRunner):
    def setup_test_environment(self, **kwargs):
        super().setup_test_environment(**kwargs)
    def teardown_test_environment(self, **kwargs):
        super().teardown_test_environment(**kwargs)
    def setup_databases(self, **kwargs):
        result = super().setup_databases(**kwargs)
        return result

# Run migrations manually for sqlite in-memory
from django.core.management import call_command
call_command('migrate', '--run-syncdb', verbosity=0, settings='config.settings_local_test')

from apps.tally.tests import TallyTestBase
from apps.tally.models import TallyLedger, TallyVoucherType
from apps.tally.services import customer_ledger_classification, invoice_validation_errors, _outbound_invoice_snapshot
from apps.orders.models import Order, DispatchInvoice
from django.utils import timezone
from decimal import Decimal
from django.test import override_settings as os_override

@os_override(PASSWORD_HASHERS=["django.contrib.auth.hashers.MD5PasswordHasher"], TALLY_OUTBOUND_WRITES_ENABLED=False)
class DebugCase(TallyTestBase):
    def run_self(self):
        TallyTestBase.setUp(self)
        self.customer.state = "Maharashtra"
        self.customer.state_code = "27"
        self.customer.gst = "27ABCDE1234F1Z5"
        self.customer.gst_registration_type = "REGULAR"
        self.customer.save()
        
        ledgers_before = list(TallyLedger.objects.all())
        with open('/tmp/debug_out.txt', 'a') as f:
            f.write(f'LEDGERS_BEFORE: {len(ledgers_before)}\n')
            for l in ledgers_before:
                f.write(f'  id={l.id} name={l.name!r} group_path={l.group_path!r}\n')
        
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
        
        # Refresh from db
        ledger_row.refresh_from_db()
        
        with open('/tmp/debug_out.txt', 'a') as f:
            f.write(f'LEDGER_ROW pk={ledger_row.pk} group_path={ledger_row.group_path!r} parent_group_id={ledger_row.parent_group_id}\n')
            cls = customer_ledger_classification(ledger_row)
            f.write(f'customer_ledger_classification={cls!r}\n')
            
            order = Order.objects.create(customer=self.customer, agent=self.agent, status="DISPATCHED")
            invoice = DispatchInvoice.objects.create(original_order=order, dispatch_order=order, customer=self.customer,
                invoice_number="INV-A", sequence=1, subtotal=Decimal("55380"), tax=Decimal("2769"), total=Decimal("58149"),
                review_status="APPROVED", dispatched_at=timezone.now(),
                item_snapshot=[{"item_price":"330","quantity":"9","piece_count":"1","tax":"0","stock_mapping_status":"VERIFIED","verified_tally_stock_identity":"Junior Shirt - Size 20 x 36",
                              "stock_item_description":"Junior Shirt - Size 20 x 36","hsn":"62052000","unit":"pcs"},
                             {"item_price":"340","quantity":"80","piece_count":"1","tax":"0","stock_mapping_status":"VERIFIED","verified_tally_stock_identity":"Junior Shirt - Size 20 x 36",
                              "stock_item_description":"Junior Shirt - Size 20 x 36","hsn":"62052000","unit":"pcs"},
                             {"item_price":"350","quantity":"53","piece_count":"1","tax":"0","stock_mapping_status":"VERIFIED","verified_tally_stock_identity":"Junior Shirt - Size 20 x 36",
                              "stock_item_description":"Junior Shirt - Size 20 x 36","hsn":"62052000","unit":"pcs"},
                             {"item_price":"360","quantity":"9","piece_count":"1","tax":"0","stock_mapping_status":"VERIFIED","verified_tally_stock_identity":"Junior Shirt - Size 20 x 36",
                              "stock_item_description":"Junior Shirt - Size 20 x 36","hsn":"62052000","unit":"pcs"},
                             {"item_price":"380","quantity":"9","piece_count":"1","tax":"0","stock_mapping_status":"VERIFIED","verified_tally_stock_identity":"Junior Shirt - Size 20 x 36",
                              "stock_item_description":"Junior Shirt - Size 20 x 36","hsn":"62052000","unit":"pcs"}])
            
            snap = _outbound_invoice_snapshot(invoice, self.connection, ledger_row)
            f.write(f'SNAP ledger_id={snap.get("ledger_id")!r}\n')
            diagnostics = snap.get("rule_diagnostics", [])
            f.write(f'DIAGNOSTICS count={len(diagnostics)}\n')
            for d in diagnostics:
                f.write(f'  {d.get("code")} blocking={d.get("invoice_blocking")} severity={d.get("severity")}\n')
            errs = invoice_validation_errors(snap)
            f.write(f'invoice_validation_errors={errs!r}\n')

# Clear file
with open('/tmp/debug_out.txt', 'w') as f:
    f.write('START\n')

case = DebugCase('__init__')
case.run_self()

with open('/tmp/debug_out.txt', 'r') as f:
    print(f.read())