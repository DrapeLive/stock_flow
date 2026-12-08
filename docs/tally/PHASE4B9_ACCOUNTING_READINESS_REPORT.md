# Phase 4B.9: Accounting Configuration & Stock-Master Mapping Readiness

**Environment**: Local Windows Docker test  
**Target**: connection 2 (Stock_flow) / Brand "XL APPARALS" (id=1)  
**Date**: 2026-11-08  
**Scope**: Source inspection + isolated tests only. No Tally writes, no live sync, no migration execution.

---

## 1. Accounting Config State

| Field | Value |
|-------|-------|
| `accounting_config_state` | `NEEDS_REVIEW` |
| `auto_invoice_sync_enabled` | `False` |
| `verified_company_identifier` | `Stock_flow` ✓ (matches external_id) |

**Current `accounting_config` JSON**:
```json
{
  "unit": "pcs",
  "sales_ledger": "Trends",
  "voucher_type": "Sales",
  "voucher_mode": "INVENTORY",
  "supplier_state": "Kerala",
  "supplier_state_code": "32",
  "party_ledger_required": true,
  "tax_ledgers": []
}
```

**Brand GSTIN**: empty (`Brand.gst = ''`). The `Brand` model has no `state` field.

---

## 2. Voucher Types (count = 24)

All 24 imported voucher types:
- `is_inventory_voucher = NULL` — **Tally did not report the `ISINVENTORYVOUCHER` flag** for any of them
- `numbering_method = "Default"` — Tally has not assigned an explicit automatic or manual numbering
- `prefix = ""`, `suffix = ""`, `starting_number = 0`, `prevent_duplicates = False`

**Root cause of `voucher_inventory_capability_unverified` and `voucher_numbering_unverified`**:
The standard Tally.ERP 9 / Tally Prime XML export does **not** emit `ISINVENTORYVOUCHER` for the built-in "Sales" voucher type unless it was explicitly configured in Tally's F11 configuration (Company Features → Inventory Voucher Types). All 24 types show the same `Default` numbering, meaning Tally's own numbering config was not inspected or not exported.

**Tally-side action required**:
1. In Tally: **Gateway of Tally → Company Features → Voucher Types → Sales** → set numbering to **Automatic** (e.g. `INV-` prefix, start 1, width 4, prevent duplicates = Yes)
2. Confirm **Inventory Voucher** is ticked for the Sales voucher type
3. Re-run master sync — the XML export will then include `ISINVENTORYVOUCHER` and the actual numbering method

**Alternative (StockFlow-side)**: If Tally does not expose `ISINVENTORYVOUCHER` in XML, admin can manually verify inventory capability through the `AdminMasterSyncStatusView` flow; the backend already supports `is_inventory_voucher` being set to `True` manually via the verification endpoint.

---

## 3. Sales Ledger

**Configured**: `sales_ledger = "Trends"` (ledger id present in `TallyLedger`)

**`Trends` ledger attributes**:
- `group_path = "Current Assets/Sundry Debtors/Nirar"`
- `party_type = CUSTOMER`, `is_customer = True`
- `gstin = 32AAAFX2362C1ZP`, `state = Kerala`
- `mapping_status = AUTO_LINKED`

**Finding — `sales_ledger_classification_invalid` (invoice-blocking)**:
The configured sales ledger "Trends" is a **customer ledger** under Sundry Debtors, not a Sales Accounts ledger. Invoice sync requires the sales ledger to be under a group whose path contains "SALES" or "INCOME".

**Sales-eligible ledgers available** (group_path contains "Sales"):

| Name | group_path | party_type | is_customer |
|------|------------|------------|-------------|
| Hello | Sales Accounts | OTHER | False |
| Local Sale | Sales Accounts | OTHER | False |
| Testtt | Sales Accounts | OTHER | False |

**Tally-side action**: Choose one of the three "Sales Accounts" ledgers (e.g. "Local Sale") and update `accounting_config.sales_ledger` in the StockFlow admin. Alternatively, in Tally, create/rename a proper sales ledger under Sales Accounts and re-sync.

**StockFlow-side action**: After Tally-side change, an admin updates the sales ledger selection in the connection's accounting config. No code change needed — `auto_configure_accounting` would auto-select if there were exactly 1 eligible sales ledger.

---

## 4. Tax Ledgers (CGST/SGST/IGST)

**Configured**: `tax_ledgers = []` (empty)

**Finding — `tax_ledgers_missing` (warning, non-blocking for nil/exempt) + `intra_state_cgst_sgst` (blocking for intra-state)**:
No tax ledgers are configured. For a GST-registered supplier (Kerala, state code 32), intra-state supplies require CGST + SGST ledgers; inter-state requires IGST.

**Ledger groups present in Tally**:
- Current Assets / Sundry Debtors / (Shuhaib, Nirar, Thamilnadu)
- Capital Account
- Sales Accounts
- Current Liabilities / Sundry Creditors
- Primary

**No "Duties & Taxes" or "Tax" group exists** in the imported ledgers.

**Tally-side action**:
1. In Tally: **Gateway → Company Features → Duties & Taxes** → enable GST
2. Under **Duties & Taxes**, create:
   - **CGST @ [rate]%** (e.g. CGST 5%, CGST 12%, etc.)
   - **SGST @ [rate]%**
   - **IGST @ [rate]%**
3. Re-run master sync

**StockFlow-side action**: After re-sync, admin adds tax ledgers to `accounting_config.tax_ledgers` with `ledger`, `kind` (CGST/SGST/IGST), and `rate`.

---

## 5. Stock Masters & Mapping

**5 stock masters imported** (connection 2):

| id | name | guid | alter_id | HSN | unit | op_bal | cl_bal |
|----|------|------|----------|-----|------|--------|--------|
| 1 | 001 | 0d8bda67…e2 | 242 | '' | no. | NULL | NULL |
| 2 | 002 | 0d8bda67…e3 | 231 | '' | '' | NULL | NULL |
| 3 | 003 | 0d8bda67…e4 | 232 | '' | '' | NULL | NULL |
| 4 | 004 | 0d8bda67…e5 | 233 | '' | '' | NULL | NULL |
| 5 | Juniour Shirt | 0d8bda67…f7 | 268 | '' | pcs | 1000 | 1000 |

**All 5 have empty HSN** → `stock_item_hsn_missing` (warning)  
**4 of 5 have empty unit** → `stock_item_unit_missing` (warning)  
**0 TallyStockMasterConfiguration records exist** → `stock_mapping_incomplete` (invoice-blocking)

**Zero name-based mapping candidates**: None of the 437 active StockFlow items (style codes like `01025-26`, `1011-15`) match any of the 5 stock master names (`001`, `002`, `003`, `004`, `Juniour Shirt`) by exact name (case-insensitive).

**Root cause**: The Tally stock masters are test/junk records. Real inventory items in Tally have not been created. StockFlow items use style-number naming; Tally items would need to be named to match or a `category`-based mapping must be used.

**Tally-side action**:
1. In Tally: **Gateway → Inventory → Items** → create stock items matching the real product names (or style codes) that appear in StockFlow
2. Set **HSN/SAC code** and **base unit** for each item
3. Re-run master sync

**StockFlow-side action**:
- **Option A (item-level)**: After re-sync, admin uses the stock-master mapping UI to link each Tally item → StockFlow item. `TallyStockMasterConfiguration` supports `item` FK + `verified_stock_master` FK with `mapping_status=VERIFIED`.
- **Option B (category-level)**: If Tally items are organised by category (e.g. "Shirts", "Pants"), admin can create category-based config rows (`item=NULL, category="Shirts"`) as a fallback for unmapped items.

---

## 6. Customer Ledgers

**20 customers** in StockFlow, all source=TALLY, all `import_status=ACTIVE`.

**Ledger mapping status** (31 ledgers):
- **18 linked** (`mapping_status=AUTO_LINKED`) — customer↔ledger pairs
- **6 UNMATCHED customer-type ledgers** (Podaaa, Tallys) — no StockFlow customer linked
- **2 customers with GSTIN**: Family Weddings (`ABCDE1234F`), Trends (`32AAAFX2362C1ZP`)
- **All 20 customers have empty `state`/`state_code`** in StockFlow's `Customer` model

**Finding — `gst_state_missing` (invoice-blocking)**:
The supplier state is configured (Kerala / 32), but **customer state is empty for all 20 customers**. The `Customer` model has `state` and `state_code` fields but they were not populated during Tally import (Tally ledgers carry `state=Kerala` but the Customer record has `state=''`).

**StockFlow-side action** (code gap):
The Tally→Customer import (in `upsert_ledgers` / `import_customers` service) should copy `TallyLedger.state` → `Customer.state` and derive `state_code` from the state name. This is a **known gap** — the ledger carries the state but the customer record does not.

**Quick fix (data)**: Populate `Customer.state` and `Customer.state_code` from the linked `TallyLedger.state` for all linked customers:
```python
# One-off data fix (run in manage.py shell or migration)
for customer in Customer.objects.filter(tally_ledger__isnull=False):
    ledger = customer.tally_ledger
    if ledger.state and not customer.state:
        customer.state = ledger.state
        customer.state_code = gst.INDIAN_STATES.get(ledger.state, '')
        customer.save()
```

---

## 7. Blocking Summary — Invoice Readiness for Connection 2

| # | Code | Source | Fix |
|---|------|--------|-----|
| 1 | `stock_mapping_incomplete` | 0 verified mappings; all 5 masters lack HSN/unit | Create real Tally items + HSN/unit, re-sync, admin verifies mappings |
| 2 | `sales_ledger_classification_invalid` | "Trends" is a customer ledger, not Sales Accounts | Change `accounting_config.sales_ledger` to "Local Sale" (or "Hello"/"Testtt") |
| 3 | `voucher_numbering_unverified` | All 24 types: `numbering_method="Default"` | Tally: set Sales voucher numbering to Automatic, re-sync |
| 4 | `voucher_inventory_capability_unverified` | All 24 types: `is_inventory_voucher=None` | Tally: confirm Sales is inventory-capable, re-sync (or admin manual verify) |
| 5 | `gst_state_missing` | All 20 customers: `state=''`, `state_code=''` | Populate Customer.state from linked TallyLedger.state (data fix + import fix) |
| 6 | `intra_state_cgst_sgst` | `tax_ledgers=[]`, supplier Kerala / customer Kerala | Tally: create CGST/SGST tax ledgers, re-sync, admin configures tax_ledgers |
| 7 | `customer_ledger_missing` | 6 customer ledgers UNMATCHED | Link or create missing StockFlow customer records |

**Non-blocking warnings**:
- `stock_item_hsn_missing` (5/5 masters)
- `stock_item_unit_missing` (4/5 masters)
- `stock_mapping_coverage` (5/5 unmapped)
- `stock_balance_unknown` (4/5 NULL balances)
- `tax_ledgers_missing` (allowed for nil/exempt)

---

## 8. Actions by System

### Tally-side (manual, in Tally)
1. Enable GST: Gateway → Company Features → Duties & Taxes
2. Create tax ledgers: CGST 5%, SGST 5%, IGST 12% (or rates that apply)
3. Set Sales voucher numbering to Automatic (prefix, start, width, prevent duplicates)
4. Create real stock items with HSN/SAC and base unit
5. Create proper sales ledger under Sales Accounts if not already present
6. Re-run connector sync

### StockFlow backend (code changes)
1. **Customer state import fix**: When `upsert_ledgers` creates/updates a linked `Customer`, copy `TallyLedger.state` → `Customer.state` and derive `state_code`
2. **Data fix (one-off)**: Populate existing `Customer.state`/`state_code` from linked ledgers

### StockFlow admin (data entry, no code)
1. Update `accounting_config.sales_ledger` = "Local Sale"
2. After re-sync: add tax ledgers to `accounting_config.tax_ledgers`
3. Verify stock master mappings for each Tally item → StockFlow item
4. Link remaining 6 UNMATCHED customer ledgers to StockFlow customers

---

## 9. GO/NO-GO for Phase 4B.10 (Invoice Sync)

**Current state: NO-GO**

Minimum work to reach GO:
1. Tally-side items 1–5 above (GST, tax ledgers, voucher numbering, real stock items, sales ledger)
2. Re-run master sync (connector)
3. StockFlow admin: sales ledger + tax ledger config
4. StockFlow code fix: Customer.state import (small patch)
5. Admin: verify ≥1 stock master mapping for a real item
6. All 6 blocking codes resolved

No structural code changes are required — all blocking issues are data/configuration gaps.
