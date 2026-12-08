# Phase 4C.2 — Tally Accounting Configuration Investigation Report

**Date:** 2026-11-08  
**Environment:** Local Docker test (`stock_flow/backend`)  
**Scope:** Company 1 (XL APPARALS), Connection 2 (Stock_flow, verified identifier `Stock_flow`)  
**Phase constraint applied:** Read-only investigation; no Tally writes, no database config changes, no invoice sync.

---

## 1. Summary

Investigation confirms that Connection 2 has a valid Tally link but an **invalid accounting configuration**. One local dispatch invoice (`DispatchInvoice #10`) was examined through the same readiness pipeline used by admin and mobile UIs. The invoice fails readiness with four blocking errors and five warnings. No code defects were introduced in this phase; failures are data/configuration-driven.

### Verdict
**NO-GO for live/test invoice payload validation** until configuration issues are corrected in Tally and re-imported.

---

## 2. Environment & Write Gates (Recap)

| Gate | Value | Status |
|------|-------|--------|
| `TALLY_OUTBOUND_WRITES_ENABLED` | OFF | ✅ |
| `TALLY_LEDGER_WRITES_ENABLED` | OFF | ✅ |
| `TALLY_INVOICE_WRITES_ENABLED` | OFF | ✅ |
| `TALLY_TEST_IMPORT_ENABLED` | OFF | ✅ |
| Auto-invoice sync enabled | False | ✅ |

Connection 2 remains CONNECTED and verified.

---

## 3. Current Configuration (Connection 2)

| Setting | Present value | Expected valid pattern |
|---------|---------------|------------------------|
| `sales_ledger` | `Trends` | Non-customer ledger under `Sales Accounts` (e.g., `Local Sale`, `Hello`, `Testtt`) |
| `voucher_type` | `Sales` | Imported voucher type present |
| `voucher_mode` | `INVENTORY` | `INVENTORY` |
| `supplier_state` | `Kerala` | Valid Indian state |
| `supplier_state_code` | `32` | Matching Kerala code |
| `unit` | `pcs` | Required when inventory mode active |
| `tax_ledgers` | `[]` (empty) | At minimum `[{"ledger":"Output CGST","rate":"9","kind":"CGST"}, {"ledger":"Output SGST","rate":"9","kind":"SGST"}]` for intra-state |
| `party_ledger_required` | True | Matches invoice workflow requirement |

---

## 4. Root-Cause Findings

### 4.1 Misclassified sales ledger — BLOCKER

The current sales ledger `Trends` is a **customer/sundry-debtor ledger**, not a sales/income ledger:

```
Trends   is_cust=True  grp_path=Current Assets/Sundry Debtors/Nirar
```

Valid sales-ledger candidates imported for this connection:

| Ledger name | Group path |
|-------------|-----------|
| Hello | Sales Accounts |
| Local Sale | Sales Accounts |
| Testtt | Sales Accounts |

Readiness correctly flags this as:
- `sales_ledger_classification_invalid`: "Sales ledger 'Trends' is not under a Sales or income ledger group."

### 4.2 Voucher numbering reports `Default` — BLOCKER

All 24 imported `TallyVoucherType` rows show `numbering_method="Default"`. This is the value reported by Tally's XML endpoint (`NUMBERINGMETHOD`). Backend validation expects automatic/manual-assigned numbering; `"Default"` triggers:
- `voucher_numbering_unverified`: "Voucher type 'Sales' must use automatic invoice numbering."
- `voucher_inventory_capability_unverified`: Tally did not report whether `Sales` is an inventory voucher (the agent omits `ISINVENTORYVOUCHER` for standard voucher types).

To fix: configure the `Sales` voucher type in TallyPrime itself (enable auto-numbering in the voucher type definition), then re-run the master import sync.

### 4.3 No GST tax ledgers configured — BLOCKER

- `tax_ledgers` array is empty.
- `Duties & Taxes` parent group exists in Connection 2, but **no child ledgers** were imported under it.
- With supplier state = Kerala and customer state = Kerala (`state_code=32`), the supply is intra-state and requires CGST/SGST.
- Invoice readiness blocks with `intra_state_cgst_sgst`.

### 4.4 Zero verified stock-master mappings — BLOCKER

Connection 2 carries 5 imported `TallyStockMaster` rows but **zero** `TallyStockMasterConfiguration` entries. Backends resolve line-level mapping in this priority order:

1. item-specific active mapping.
2. category fallback mapping.
3. connection/default fallback mapping.

All paths fail here, yielding `stock_mapping_incomplete` per line.

Additionally:
- HSN missing on 5 stock masters.
- Base unit missing on 3 stock masters.
- Warnings also surface:
  - `stock_mapping_coverage: 5 of 5 imported Tally stock masters have no verified mapping.`
  - `stock_item_hsn_missing`
  - `stock_item_unit_missing`

### 4.5 Dispatch invoice remains AWAITING_REVIEW

`DispatchInvoice #10` (originating from Order #752, customer `Tallys`) stays at `review_status=AWAITING_REVIEW` because the readiness pipeline returns `ready=False`. The customer *does* have a linked Tally ledger (`Tallys`, pk=31, Sundry Debtors), so the earlier false negative observed during probe was a script artifact — passing the correct ledger removes only the `customer_ledger_missing` warning.

---

## 5. Admin / API / UI Diagnostics

### 5.1 Backend save path does not validate sales-ledger group (`views.py`)

`AdminConnectionDetailView.patch()` (lines ~1346-1421) persists any sales-ledger string that references an existing imported ledger. It validates tax-ledger kind/rate and Indian state codes, but **does not enforce that the selected sales ledger belongs to a Sales Accounts–type parent group**.

Helper `_is_accounting_configured()` (line ~130) similarly checks only name-existence against `TallyLedger` and `TallyVoucherType` objects.

Consequence: admins can save a misclassified ledger and receive `accounting_configured=True` even though readiness later rejects it.

### 5.2 Mobile admin screen lacks hard block

`mobile/lib/features/tally/tally_accounting_screen.dart`:
- Loads vouchers and ledgers from the backend.
- Stores selections into config JSON.
- Classifies tax-ledger kinds via heuristic names (`IGST`/`CGST`/`SGST`/`UTGST`).
- Does not disable/save-protect invalid combinations server-side.

### 5.3 Readiness endpoints work correctly

- `accounting_config_readiness(connection, config)` in `services.py:312` classifies ledger group and emits `sales_ledger_classification_invalid`.
- `invoice_readiness(invoice, connection, ledger)` in `services.py:667` combines accounting-readiness with line-level validations (`invoice_validation_errors`) and GST classification logic.
- Both produce accurate issues once supplied the correct ledger object.

---

## 6. Existing Capabilities vs Missing Functionality

| Capability | Present? | Notes |
|------------|----------|-------|
| Accounting-config persistence via admin PATCH | ✅ | Accepts broad inputs |
| Pre-save sales-ledger-group classification check | ❌ | Only warns after save via readiness |
| Auto-detect eligible sales-ledger dropdown options | ❌ | Frontend receives unfiltered ledger list |
| Validate invoice-ready prerequisites before approval | ✅ | Enforcement occurs at `invoice_readiness` and enqueue paths |
| Tax-ledger kind + rate validation | ✅ | Hard-blocks invalid kinds (>100% rates) |
| Enforce `INVENTORY` voucher mode | ✅ | Block in `patch()` |
| Supplier/state GST consistency checks | ✅ | Backfilled safely in prior phases |
| Customer-ledger linkage inference | ✅ | Works when ledger explicitly passed; safe fallback in views |
| Stock-mapping resolution across three tiers | ✅ | Tiered resolver works; currently empty due data |
| Re-import flows to refresh masters | ✅ | Connector endpoints exist |
| Voucher-type number-method normalization | ⚠️ | Passes Tally-reported value verbatim (`Default` becomes literal) |

---

## 7. Test Results

### 7.1 Django backend tests

- `apps.tally.test_approval` — **12 OK**
- `apps.tally.test_auto_config` — **13 OK**
- Full suite `test_gst + test_invoice_flow + test_customer_workflow` — **69 OK**
- Total confirmed passing: **81 tests** in ~34 s.

No regressions introduced by current code.

### 7.2 .NET tally-agent tests

- Project: `tests/StockFlowTallyAgent.Tests` (net8.0)
- Result: **154 PASSED**, 0 FAILED, duration ~5 s
- Relevant coverage: voucher parsing (`XmlTallyDataSourceTests`), ledger safety, invoice safety, stock-master import.

### 7.3 Probe verification

Corrected probe using real `ledger` object confirmed:

```
Invoice 10, Customer Tallys, Ledger Tallys
ready: False
  [error] voucher_numbering_unverified
  [error] sales_ledger_classification_invalid
  [error] intra_state_cgst_sgst
  [error] stock_mapping_incomplete
  [warning] voucher_inventory_capability_unverified
  [warning] stock_mapping_coverage
  [warning] stock_item_hsn_missing
  [warning] stock_item_unit_missing
  [info] stock_balance_unknown
  [warning] tax_ledgers_missing
```

Note: initial probe without ledger parameter produced a false-positive `customer_ledger_missing` error; this was resolved before final diagnosis.

---

## 8. Safe Implementation Plan

All actions below are **read-and-diagnose-safe**; they do not require code changes unless desired.

### Option A — Fix data only (quickest path to GO)

1. In TallyPrime, open the `Sales` voucher type and change its numbering method from Default to Manual/Auto-numbered as appropriate.
2. Create/import CGST and SGST output tax ledgers under `Duties & Taxes`.
3. Select `Local Sale` (or another Sales Accounts ledger) as the new `sales_ledger` in StockFlow admin.
4. Run connector master import again to refresh voucher types, ledgers, and stock masters.
5. Configure stock mappings for at least one active brand-1 StockFlow item matching an imported Tally stock master (HSN + unit required).
6. Refresh invoice readiness view; confirm blocking issues clear.

### Option B — Strengthen backend validation (optional hardening)

- In `views.py` `AdminConnectionDetailView.patch()`: reject `sales_ledger` values whose `parent_group.group_path` does not contain `Sales` or an equivalent income/group marker.
- In `serializers` / frontend `tally_accounting_screen.dart`: pre-filter ledger list to display only sales-groupledgers for the `sales_ledger` control.
- Document accepted group-path patterns so future misclassifications cannot slip through.

Option B is defensive and recommended before any production ramp-up, but is **not required** to reach GO for a single validated test invoice.

---

## 9. Final Recommendation

**Verdict: NO-GO** for test invoice payload generation/validation under current configuration.

Root causes are purely configurative (wrong sales ledger, default voucher numbering, absent GST ledgers, missing stock mappings). Existing backend/microservice/validation code behaves as designed and all relevant tests pass. Once Option A actions are taken locally in TallyPrime and the connector is re-synced, the accounting-config readiness will clear and a controlled local invoice payload can be generated for Phase 4C.3-style inspection.