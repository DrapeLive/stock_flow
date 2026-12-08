# Phase 4C.1 — Invoice Readiness Audit

**Date:** 2026-11-08  
**Environment:** Local Docker test (stock_flow / backend)  
**Scope:** Company 1 (XL APPARALS), Connection 2 (Stock_flow)

---

## 1. Environment Identity

| ID | Name |
|----|------|
| 1 | XL APPARALS |
| 2 | BN CLOTHING |
| 3 | test |

### Connections

| ID | External ID | Name | Status | Configured Keys | AutoInvoice Enabled | Verified ID |
|----|-------------|------|--------|-----------------|---------------------|-------------|
| 1 | xlapparals | | PENDING | `tax_ledgers, voucher_mode, party_ledger_required` | False | |
| 2 | Stock_flow | Stock_flow | CONNECTED | `unit, tax_ledgers, sales_ledger, voucher_mode, voucher_type, supplier_state, supplier_state_code, party_ledger_required` | False | Stock_flow |

---

## 2. Write Gate Status

| Gate | Value |
|------|-------|
| TALLY_OUTBOUND_WRITES_ENABLED | OFF ✅ |
| TALLY_LEDGER_WRITES_ENABLED | OFF ✅ |
| TALLY_INVOICE_WRITES_ENABLED | OFF ✅ |
| TALLY_TEST_IMPORT_ENABLED | OFF ✅ |

---

## 3. Current Configuration (Connection 2)

| Setting | Value |
|---------|-------|
| **sales_ledger** | Trends |
| **voucher_type** | Sales |
| **voucher_mode** | INVENTORY |
| **supplier_state** | Kerala |
| **supplier_state_code** | 32 |
| **unit** | pcs |
| **tax_ledgers** | `[] (empty)` |
| **party_ledger_required** | True |

---

## 4. Blocking Errors from accounting_config_readiness()

| Code | Message | Action |
|------|---------|--------|
| **voucher_numbering_unverified** | Voucher type 'Sales' must use automatic invoice numbering. | Re-import Tally voucher types after confirming automatic numbering. |
| **sales_ledger_classification_invalid** | Sales ledger 'Trends' is not under a Sales or income ledger group. | Select a sales ledger classified under Sales accounts. |

---

## 5. Warnings from accounting_config_readiness()

| Code | Message | Action |
|------|---------|--------|
| voucher_inventory_capability_unverified | Tally did not report whether voucher type 'Sales' is an inventory voucher. | Confirm the voucher type is inventory-capable in Tally. |
| stock_mapping_coverage | 5 of 5 imported Tally stock masters have no verified mapping. | Verify stock master mappings before syncing inventory invoices. |
| stock_item_hsn_missing | 5 imported Tally stock masters have no HSN/SAC code. | Enter HSN codes in Tally and re-import stock masters. |
| stock_item_unit_missing | 3 imported Tally stock masters have no base unit. | Fix base units in Tally and re-import stock masters. |
| stock_balance_unknown | Tally did not report a closing balance for 4 stock masters. | Confirm opening/closing balances; not required for invoice sync. |
| tax_ledgers_missing | No tax ledgers are configured. | Add CGST/SGST or IGST tax ledgers when GST applies. |

---

## 6. Ledgers (Connection 2)

- Total ledgers: **31**
- Sales/Income ledgers (non-customer): **11**
- Customer ledgers: **20**
- GST ledgers: **2** (with GSTIN)

**GST Ledgers:**
- Family Weddings — `32AAAFX2362C1ZP`
- Trends — `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-000000f1`
  > Customer 1567 ( Trends) uses this ledger

---

## 7. Voucher Types (Connection 2)

All 24 voucher types have numbering method **"Default"** (not "Automatic"). This blocks inventory invoice creation.

| PK | Name | Inventory? | Numbering |
|----|------|------------|-----------|
| 1 | Attendance | Default | |
| ... | ... | ... | |
| 22 | Sales | Default | |
| 23 | Sales Order | Default | |

---

## 8. Stock Masters & Mappings

- Total TallyStockMaster: **5**
- Missing HSN: **5**
- Missing Unit: **3**
- Mapped items (conn 2): **0**

**Root Cause:** None of the 5 Tally stock masters have a verified Item mapping.

**Required Stock Master Fixes:**
1. Items need to be linked to TallyStockMasterConfiguration records
2. HSN codes must be entered in Tally
3. Base units must be defined in Tally

---

## 9. Customer GST State Summary (Company 1, Conn 2)

| Metric | Count |
|--------|-------|
| Total TALLY customers | 20 |
| Valid GST state | 19 |
| Missing/invalid GST state | 1 |

**Invalid Customer:**
- **#1567 (Trends)**: `state="kerela"` (misspelled), `state_code="32"`, empty POS

---

## 10. Existing Orders

| Order ID | Customer | Status |
|----------|----------|--------|
| 752 | 1569 (Tallys) | DISPATCHED |
| 751 | 1567 (Trends) | DISPATCHED |
| 749 | 1567 (Trends) | DISPATCHED |
| 748 | 1567 (Trends) | DISPATCHED |
| 747 | 1567 (Trends) | DISPATCHED |
| 744 | 1567 (Trends) | DISPATCHED |

**No approved dispatch invoices exist** — `invoice_readiness` cannot run on `Order` objects (it expects `DispatchInvoice`).

---

## 11. Backup & Image Status

- **Pre-audit backup:** `/tmp/pre_4c1_backup.dump` (SHA-256 matches host copy)
- **Rollback tag:** `stock-flow-backend:pre-backfill-20261108`
- **Current image:** `7a7f29600b1b`

---

## 12. GO/NO-GO for Test Invoice Write

### NO-GO Reasons (Blocking Errors)

| # | Issue | Why Blocking |
|---|-------|--------------|
| 1 | **Voucher numbering is Default, not Automatic** | Tally requires automatic numbering for sync'd invoices. |
| 2 | **Sales ledger 'Trends' has no group classification** | Not under Sales/Income group; cannot be used for GST-compliant invoices. |
| 3 | **No tax ledgers configured** | IGST required for inter-state supply; CGST+SGST for intra-state. |
| 4 | **No verified stock master mappings** | Items cannot be mapped to Tally stock masters. |
| 5 | **Customer 1567 has invalid state "kerela"** | Will block GST classification until corrected. |

### Requirements Before Test Invoice

1. **Tally Configuration:**
   - Re-import voucher types with **Automatic** numbering method enabled
   - Verify Sales voucher type is inventory-capable
   - Select a sales ledger under Sales/Income group (not a customer ledger)

2. **GST Tax Ledgers:**
   - Add CGST and SGST ledgers for intra-Kerala supply (state code 32)
   - Or configure IGST if inter-state supplies exist

3. **Stock Master Sync:**
   - Sync Tally stock masters and verify `is_inventory_voucher=True`
   - Enter HSN codes in Tally
   - Set base units (e.g., pcs, kg, etc.)

4. **Customer Data:**
   - Correct customer #1567 state: `kerela` → `Kerala` (admin UI)

5. **Item Mapping:**
   - Link each Item to a verified TallyStockMasterConfiguration

---

**Recommendation:** **NO-GO** — Multiple blocking errors. Address all four categories above before attempting test invoice export.