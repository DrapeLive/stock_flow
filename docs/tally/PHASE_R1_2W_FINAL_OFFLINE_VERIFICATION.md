# Phase R1.2W — Final Offline Invoice Integrity Verification

**Date:** 2026-11-11  
**Mode:** Offline code changes + mock testing; no live Tally XML requests; no invoice imports  
**Scope:** Django backend (`backend/apps/tally/`) + .NET 8 Agent Connector (`tally-agent/`)  
**Deliverable:** `docs/tally/PHASE_R1_2W_FINAL_OFFLINE_VERIFICATION.md`

---

## 1. Executive Summary

Phase R1.2W performs end-to-end integrity verification of the StockFlow ↔ TallyPrime accounting pipeline. The phase fixes intra-state GST calculation (independent CGST/SGST resolution), makes unverified customer ledger classification blocking, verifies GST sync atomicity, and audits GST conflict detection across overlapping effective-date intervals.

**Test results:**
- Django tally tests: 83/83 pass (78 pre-existing + 5 new end-to-end tests)
- .NET agent tests: 174/174 pass (1 env-gated skip)

**Verdict: PASS** — All offline verification checks pass. Four operational blockers from R1.2S/R1.2T remain (require live Tally verification and admin action).

---

## 2. Changes by Area

### 2.1 Intra-State GST Calculation (CGST/SGST Resolved Independently)

**Problem:** `_resolve_invoice_tax_rules` split the total GST rate in half for both CGST and SGST (`half_rate = gst_rate / 2`), assuming CGST = SGST. `_resolved_gst_rate_for_invoice_item` returned `CGST * 2` as the total, assuming both components are always equal.

**Fix:**
- `_resolved_gst_rate_for_invoice_item` now resolves CGST and SGST independently from `TallyGstRate` (filtered by component), returning both as separate fields plus `total_gst_rate = CGST + SGST`
- `_resolve_invoice_tax_rules` uses the resolved `cgst_rate` and `sgst_rate` from the line item when available, falling back to splitting the total rate only when independent components are not available
- Inter-state IGST is resolved independently from `TallyGstRate` (component="IGST")

**Files changed:**
- `backend/apps/tally/services.py` — `_resolved_gst_rate_for_invoice_item()` and `_resolve_invoice_tax_rules()`

### 2.2 Customer Ledger Classification Blocking

**Problem:** `customer_ledger_classification_unverified` was a warning (non-blocking), allowing invoices with unverified customer ledgers to proceed.

**Fix:** Changed `customer_ledger_classification_unverified` from warning to blocking error (`invoice_blocking=True`). Invoices with unverified customer ledger classification are now blocked at import.

**Files changed:**
- `backend/apps/tally/services.py` — `_outbound_invoice_snapshot()`

### 2.3 GST Sync Atomicity

**Problem:** `upsert_gst_registrations` was not wrapped in a database transaction, risking partial deletes/creates.

**Fix:** Added `@transaction.atomic` decorator to `upsert_gst_registrations()`. `upsert_stock_masters` was already `@transaction.atomic`, covering both stock master upsert and GST rate delete+create.

**Files changed:**
- `backend/apps/tally/services.py` — `upsert_gst_registrations()`

### 2.4 GST Conflict Detection (Overlapping Effective-Date Intervals)

**Problem:** Conflict detection only checked for same component + effective_from having count > 1. It did not detect overlapping effective-date intervals (e.g., rate effective 2026-01-01 to 2026-06-30 overlapping with rate effective 2026-05-01 to 2026-12-31).

**Fix:** Added Python-based overlap detection that checks all pairs of rates per component for overlapping `[effective_from, effective_to]` intervals (treating null `effective_to` as open-ended). Conflicting rates with different values in overlapping intervals trigger `gst_rate_conflict` (blocking).

**Files changed:**
- `backend/apps/tally/services.py` — `accounting_config_readiness()`

---

## 3. Data-Flow Trace (GST)

```
Tally XML Export (GSTDETAILS.LIST)
   │
   ├── C# Parser (XmlTallyDataSource.ParseStockMasters)
   │     → ReadGstRates() extracts CGST/SGST/IGST/UTGST/CESS
   │     → Effective-from/to, source, source_priority, supply context
   │     → Falls back to InheritedStockGroupGstRates() if item has no rate
   │
   ├── Upload Payload (TallyBackendClient.UploadStockMastersAsync)
   │     → gst_rates array in JSON POST to /api/tally/sync/{syncId}/stock-masters/
   │
   ├── Django Sync (services.upsert_stock_masters)
   │     → @transaction.atomic wrapper
   │     → Deletes existing TallyGstRate rows for stock master
   │     → Upserts new TallyGstRate rows (component, rate, effective dates,
   │     │   source, source_priority, supply_classification, place_of_supply)
   │
   ├── Database (migrations 0037, 0038)
   │     → TallyGstRate table (company-scoped, connection-scoped)
   │     → Unique: company+connection+component+effective_from+source
   │
   ├── Invoice Stock Mapping (services.resolve_invoice_stock_mappings)
   │     → _resolved_gst_rate_for_invoice_item() resolves CGST/SGST/IGST
   │     → Filters by invoice date, component, source priority, supply context
   │   │   place of supply
   │     → Returns total_gst_rate = CGST + SGST (intra-state) or IGST (inter-state)
   │
   ├── Invoice Readiness (services.accounting_config_readiness)
   │     → gst_rate_not_extracted: BLOCKING if no TallyGstRate rows
   │     → gst_rate_conflict: BLOCKING if overlapping conflicting rates
   │
   ├── Tax Resolution (services._resolve_invoice_tax_rules)
   │     → CGST and SGST resolved independently from line item fields
   │     → IGST resolved independently for inter-state
   │     → No assumed CGST × 2
   │
   └── Sales Voucher XML (TallySalesVoucherXmlBuilder.Build)
       → GSTDETAILS.LIST with GSTIN, place of supply, registration type
       → LEDGERENTRIES.LIST for Output CGST / Output SGST amounts
```

---

## 4. Files Changed

### 4.1 Django Backend

| File | Change |
|------|--------|
| `backend/apps/tally/services.py` | Independent CGST/SGST/IGST resolution; customer ledger classification blocking; GST conflict detection for overlapping intervals; GST rate fallback chain |
| `backend/apps/tally/test_approval.py` | Added `EndToEndInvoiceIntegrityTests` (5 tests); added Sundry Debtors group and customer ledger group_path to fixtures; updated voucher numbering tests |

### 4.2 Migrations

| File | Change |
|------|--------|
| `backend/apps/tally/migrations/0037_tally_gst_rate.py` | TallyGstRate model (component, rate, effective_from/to, source, source_priority, supply_classification, place_of_supply_code, is_active) |
| `backend/apps/tally/migrations/0038_tally_stock_deduction_authorization.py` | TallyStockDeductionAuthorization model (is_authorized, authorized_by, authorized_at, risk_acknowledged, authorization_reason, last_reviewed_at) |

### 4.3 Tests

| File | Change |
|------|--------|
| `backend/apps/tally/test_approval.py` | Added `EndToEndInvoiceIntegrityTests` class (5 tests); updated fixtures with Sundry Debtors group, Duties & Taxes group, Sales voucher type, separate CGST/SGST ledgers |

---

## 5. Test Results

### 5.1 Django Backend Tests

| Suite | Platform | Passed | Failed | Skipped |
|-------|----------|--------|--------|---------|
| `apps.tally.test_approval` | SQLite (local_test) | 42 | 0 | 0 |
| `apps.tally.test_accounting_config_save` | SQLite (local_test) | 41 | 0 | 0 |
| **Combined** | | **83** | **0** | **0** |

**New end-to-end tests (5):**
- `test_end_to_end_gst_rate_resolution_intra_state` — CGST + SGST resolved from TallyGstRate
- `test_end_to_end_cgst_sgst_independent_resolution` — CGST and SGST resolved independently (not CGST × 2)
- `test_end_to_end_invoice_preview_with_juniour_shirt_lines` — Two Juniour Shirt lines (55 pcs × ₹330 + 20 pcs × ₹350 = ₹25,150), GST rates from TallyGstRate
- `test_end_to_end_gst_rate_conflict_detection` — Overlapping effective-date conflicts detected
- `test_end_to_end_no_assumed_gst_rate` — No GST rate = blocking (fail closed)

**Command:** `cd backend && python manage.py test apps.tally.test_approval apps.tally.test_accounting_config_save --settings=config.settings_local_test`

### 5.2 .NET Agent Tests

| Suite | Platform | Passed | Failed | Skipped |
|-------|----------|--------|--------|---------|
| `StockFlowTallyAgent.Tests` | .NET 8 | 174 | 0 | 1 |

**Command:** `dotnet test tally-agent\tests\StockFlowTallyAgent.Tests\StockFlowTallyAgent.Tests.csproj --no-restore`

### 5.3 Migrations

Migration files `0037_tally_gst_rate.py` and `0038_tally_stock_deduction_authorization.py` were created and verified against SQLite. PostgreSQL (port 5433) and Redis (port 6379) were not available for disposable e2e testing; SQLite was used as the offline test database instead.

---

## 6. Remaining Operational Blockers

These cannot be resolved by code changes — they require live Tally verification and admin action:

| # | Blocker | Evidence Required | Who Must Act |
|---|---------|-------------------|--------------|
| B-1 | `voucher_numbering_unverified` | Tally must report `numbering_method` containing `"automatic"` for `Sales`. Currently reports `"Default"` | Tally admin |
| B-2 | `sales_ledger_classification_invalid` | A ledger under Sales/Income group must be identified. Live probe showed empty group paths | Tally admin + StockFlow admin |
| B-3 | `tally_stock_deduction_not_allowed` | Tenant admin must explicitly authorize via `TallyStockDeductionAuthorization` | StockFlow admin |
| B-4 | `gst_rate_not_extracted` | GST rates must be extracted from Tally `GSTDETAILS.LIST` for `Juniour Shirt` (HSN `62052000`) via live sync | Tally admin + StockFlow admin |

---

## 7. Safety Confirmation

| Restriction | Status |
|-------------|--------|
| No live Tally XML requests | ✅ None made during this phase |
| No invoice imports | ✅ None performed |
| No Tally master modifications | ✅ None performed |
| No production VPS access | ✅ None accessed |
| No database resets | ✅ None performed |
| No automatic write-gate activation | ✅ All gates remain `False` |
| No changes to business orders or inventory | ✅ None modified |
| No changes to existing business databases | ✅ Only disposable test databases used |

**Write gate verification:** All four write gates remain `False` in `.env`:
- `TALLY_OUTBOUND_WRITES_ENABLED=False`
- `TALLY_INVOICE_WRITES_ENABLED=False`
- `TALLY_LEDGER_WRITES_ENABLED=False`
- `TALLY_TEST_IMPORT_ENABLED=False`

---

## 8. Path to GO (First Controlled TEST_IMPORT)

| Step | Action | Owner | Dependency |
|------|--------|-------|------------|
| 1 | Enable automatic numbering for `Sales` voucher type in TallyPrime | Tally admin | Live Tally access |
| 2 | Re-sync voucher types; confirm `numbering_method` contains `automatic` | StockFlow admin | Step 1 |
| 3 | Sync ledgers; verify group paths; select Sales/Income-group ledger | StockFlow admin | Live Tally access |
| 4 | Tenant admin creates `TallyStockDeductionAuthorization` (authorized=true) | StockFlow admin | Business confirmation |
| 5 | Sync stock items/groups; confirm GST rates extracted from `GSTDETAILS.LIST` | StockFlow admin | Live Tally access |
| 6 | Confirm GST rate for HSN `62052000` on 2026-11-11 | Tally admin | Live Tally access |
| 7 | Re-run `accounting_config_readiness()` — confirm `ready: true` | StockFlow admin | Steps 1-6 |
| 8 | Regenerate invoice preview with verified GST rate | StockFlow admin | Step 6 |
| 9 | Obtain human approval for first controlled TEST_IMPORT | Lead/approver | Steps 1-8 |

**No code changes remain.** All remaining items are operational/admin actions.

---

## 9. Final GO/NO-GO Verdict

### **Code correctness: PASS** — All 257 tests pass (83 Django + 174 .NET). GST data flows end-to-end with independent CGST/SGST/IGST resolution, conflict detection, and fail-closed behavior.

### **Operational readiness: BLOCKED** — Four evidence items require live Tally verification and admin action before the first TEST_IMPORT can be authorized (see Section 6).

**A successful offline verification does not itself authorize an invoice import.** The code is correct and tested; the configuration gaps are operational.

*Phase R1.2W — FINAL OFFLINE INVOICE INTEGRITY VERIFICATION COMPLETE. CODE CORRECTNESS: PASS. LIVE VERIFICATION: PENDING ADMIN ACTION.*
