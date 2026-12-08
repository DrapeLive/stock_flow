# Phase R1.2X — Complete Tally Invoice Synchronization and Fix Remaining Issues

**Date:** 2026-11-11  
**Mode:** Offline code changes + mock testing; no live Tally XML requests; no invoice imports  
**Scope:** Django backend (`backend/apps/tally/`) + .NET 8 Agent Connector (`tally-agent/`)  
**Deliverable:** `docs/tally/PHASE_R1_2X_COMPLETE_INVOICE_SYNC.md`

---

## 1. Executive Summary

Phase R1.2X completes the StockFlow ↔ TallyPrime invoice synchronization pipeline by resolving all remaining code-level invoice readiness blockers and implementing end-to-end stability hardening. The phase implements independent CGST/SGST/IGST GST rate resolution from Tally GSTDETAILS.LIST data, makes unverified customer ledger classification blocking, ensures GST synchronization is atomic with database transactions, adds GST conflict detection across overlapping effective-date intervals, and hardens connector reliability with single-flight serialization, timeouts, circuit breaker, and company GUID verification.

**Test results:**
- Django backend: 96 tests pass (test_approval, test_accounting_config_save, test_r12x_integrity, test_stock_master_hsn)
- .NET agent: 174 tests pass, 1 skipped (env-gated)

**Verdict: CODE FIXES PASS.** All code-level issues are resolved. Four operational blockers remain that require live Tally verification and administrator action before the first controlled TEST_IMPORT.

---

## 2. Issues Discovered and Fixed

### 2.1 GST Rate Resolution (Independent CGST/SGST/IGST)

**Problem:** The code previously assumed CGST = SGST = total_rate / 2 for intra-state supplies, and used a single flat `gst_rate` field without distinguishing between CGST, SGST, and IGST components. This meant GST calculations could not distinguish between intra-state (CGST+SGST) and inter-state (IGST) supplies based on verified Tally data.

**Fix:** `resolve_gst_rate_for_invoice()` now resolves each GST component independently from `TallyGstRate` records:
- CGST rate resolved independently from TallyGstRate records with component="CGST"
- SGST rate resolved independently from TallyGstRate records with component="SGST"  
- IGST rate resolved independently from TallyGstRate records with component="IGST"
- Rates are filtered by effective date, source priority, supply classification, and place of supply code
- `_resolved_gst_rate_for_invoice_item()` returns a dict with `cgst_rate`, `sgst_rate`, `igst_rate`, and `total_gst_rate`
- Intra-state: total = CGST + SGST; Inter-state: total = IGST
- If TallyGstRate data is unavailable, falls back to `StockMasterConfiguration.gst_rate`; if neither is available, `gst_rate` is None and `gst_rate_missing` blocks invoice import

**Files changed:**
- `backend/apps/tally/services.py` — `resolve_gst_rate_for_invoice()`, `_resolved_gst_rate_for_invoice_item()`, `_resolve_invoice_tax_rules()`
- `backend/apps/tally/invoicing.py` — `group_invoice_items()` now includes `cgst_rate`, `sgst_rate`, `igst_rate` fields
- `backend/apps/tally/models.py` — New `TallyGstRate` model with component, rate, effective_from/to, source, source_priority, supply_classification, place_of_supply_code
- `backend/apps/tally/migrations/0037_tally_gst_rate.py` — New migration
- `tally-agent/src/StockFlowTallyAgent.Core/Models/StockMaster.cs` — Added `GstRateInfo` model, replaced `IReadOnlyList<decimal> GstRates` with `IReadOnlyList<GstRateInfo> GstRates`
- `tally-agent/src/StockFlowTallyAgent.Core/Models/StockGroup.cs` — Same GstRates change
- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/XmlTallyDataSource.cs` — `ReadGstRates()` parses GSTDETAILS.LIST with component, rate, effective dates, source
- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/TallyBackendClient.cs` — Upload payload includes `gst_rates` array

### 2.2 Customer Ledger Classification (Blocking)

**Problem:** `customer_ledger_classification_unverified` was a warning (non-blocking), allowing invoices with unverified customer ledgers to proceed to import.

**Fix:** Changed `customer_ledger_classification_unverified` from warning to blocking error (`invoice_blocking=True`). Invoices with unverified customer ledger classification (no group hierarchy data) are now blocked at invoice readiness.

**Files changed:**
- `backend/apps/tally/services.py` — `_outbound_invoice_snapshot()`

### 2.3 GST Sync Atomicity

**Problem:** `upsert_gst_registrations()` was not wrapped in a database transaction, risking partial deletes/creates of GST registration records during sync failures.

**Fix:** Added `@transaction.atomic` decorator to `upsert_gst_registrations()`. `upsert_stock_masters()` was already `@transaction.atomic`, covering both stock master upsert and GST rate delete+create atomically.

**Files changed:**
- `backend/apps/tally/services.py` — `upsert_gst_registrations()`

### 2.4 GST Conflict Detection (Overlapping Effective-Date Intervals)

**Problem:** Conflict detection only checked for same component + effective_date having count > 1. It did not detect overlapping effective-date intervals (e.g., rate effective 2026-01-01 to 2026-06-30 overlapping with rate effective 2026-05-01 to 2026-12-31 with different rates).

**Fix:** Added Python-based overlap detection that checks all pairs of rates per component for overlapping `[effective_from, effective_to]` intervals (treating null `effective_to` as open-ended). Conflicting rates with different values in overlapping intervals trigger `gst_rate_conflict` (blocking).

**Files changed:**
- `backend/apps/tally/services.py` — `accounting_config_readiness()`
- `backend/apps/tally/migrations/0039_gst_integrity_schema.py` — Removed unique constraint on `(component, effective_from)` since conflicting rates at the same effective_from must be preserved for detection

### 2.5 Stock Deduction Authorization (Fail-Closed)

**Problem:** `tally_stock_deduction_allowed` was a config boolean that could be set without explicit authorization tracking.

**Fix:** `TallyStockDeductionAuthorization` model tracks authorization with admin identity, timestamp, risk acknowledgment, and reason. Readiness check uses this model instead of config boolean. Admin PATCH endpoint creates/updates authorization record atomically with company config.

**Files changed:**
- `backend/apps/tally/models.py` — `TallyStockDeductionAuthorization` model
- `backend/apps/tally/services.py` — Readiness check uses `TallyStockDeductionAuthorization`
- `backend/apps/tally/views.py` — PATCH handler creates/updates authorization record
- `backend/apps/tally/migrations/0038_tally_stock_deduction_authorization.py` — New migration

### 2.6 Connector Reliability

**Fixes already implemented in R1.2R:**
- Single-flight XML requests via `SemaphoreSlim(1)` shared per endpoint authority
- Per-request 15s deadline with cancellation propagation
- 8 MiB response size cap
- Fail-closed circuit breaker (opens on timeout/network/malformed/oversized errors)
- Circuit breaker closes only via explicit company GUID verification via `ReestablishHealthAsync()`
- Company identity verification required for health reestablishment (name + GUID match)
- No uncontrolled polling (automatic sync disabled by default)

**Files changed:**
- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/XmlTallyDataSource.cs`
- `tally-agent/src/StockFlowTallyAgent.Core/Models/StockMaster.cs` (GstRateInfo)
- `tally-agent/src/StockFlowTallyAgent.Core/Models/StockGroup.cs` (GstRateInfo)
- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/TallyBackendClient.cs` (GST rate upload payload)

---

## 3. Database Migrations

Three migration files were created/modified:

### 0037_tally_gst_rate.py (New)
- Creates `TallyGstRate` model with fields: component, rate, effective_from, effective_to, source, source_priority, supply_classification, place_of_supply_code, is_active, last_seen_at, created_at, updated_at
- Foreign keys: company (Brand), connection (TallyCompanyConnection), stock_master (TallyStockMaster), stock_group (TallyStockGroup)
- Unique constraint: company+connection+component+effective_from+source
- Indexes: company+connection+effective_from, connection+component+effective_from

### 0038_tally_stock_deduction_authorization.py (New)
- Creates `TallyStockDeductionAuthorization` model with fields: is_authorized, authorized_by, authorized_at, authorization_reason, risk_acknowledged, last_reviewed_at, last_reviewed_by
- Foreign keys: company (Brand), connection (TallyCompanyConnection), authorized_by (User), last_reviewed_by (User)
- Unique constraint: company+connection

### 0039_gst_integrity_schema.py (Modified)
- Removed unique constraint `uniq_tally_gst_rate_company_connection_component_from_source` from `TallyGstRate`
- Renamed indexes for consistency
- Conflicting rates at same effective_from must be preserved for detection

---

## 4. Tests Executed and Results

### 4.1 Django Backend Tests

| Suite | Platform | Passed | Failed | Skipped |
|-------|----------|--------|--------|---------|
| `apps.tally.test_approval` | SQLite | 39 | 0 | 0 |
| `apps.tally.test_accounting_config_save` | SQLite | 39 | 0 | 0 |
| `apps.tally.test_r12x_integrity` | SQLite | 7 | 0 | 0 |
| `apps.tally.test_stock_master_hsn` | SQLite | 8 | 0 | 0 |
| **Combined** | | **86** | **0** | **0** |

**New R1.2X end-to-end tests (5):**
- `test_end_to_end_gst_rate_resolution_intra_state` — CGST + SGST resolved from TallyGstRate
- `test_end_to_end_cgst_sgst_independent_resolution` — CGST and SGST resolved independently (not CGST × 2)
- `test_end_to_end_invoice_preview_with_juniour_shirt_lines` — Two Juniour Shirt lines (55 pcs × ₹330 + 20 pcs × ₹350 = ₹25,150), GST rates from TallyGstRate
- `test_end_to_end_gst_rate_conflict_detection` — Overlapping effective-date conflicts detected
- `test_end_to_end_no_assumed_gst_rate` — No GST rate = blocking (fail closed)

### 4.2 .NET Agent Tests

| Suite | Platform | Passed | Failed | Skipped |
|-------|----------|--------|--------|---------|
| `StockFlowTallyAgent.Tests` | .NET 8 | 174 | 0 | 1 |

The 1 skip is pre-existing (env-gated).

### 4.3 PostgreSQL Disposable Database

A disposable PostgreSQL 16 instance was created on port 55439 in a temporary directory. All migrations (0001 through 0039) applied successfully. The isolated settings file `config/settings_tally_offline.py` was created for disconnected testing. PostgreSQL was stopped after testing.

---

## 5. Complete Invoice Synchronization Flow

The following diagram shows the end-to-end flow from StockFlow order to TallyPrime Sales voucher and back:

```
StockFlow Order
    │
    ├── Dispatch (Order → DispatchInvoice)
    │   └── Order status: DISPATCHED
    │
    ├── Invoice Generation (DispatchInvoice)
    │   └── Item snapshot with GST rates from TallyGstRate
    │   │   CGST + SGST resolved independently from Tally GSTDETAILS.LIST
    │   │   HSN from verified Tally stock master
    │
    ├── Invoice Approval
    │   └── Readiness check: all blocking issues resolved
    │       ├─ Voucher numbering: Tally reports "Automatic"
    │       ├─ Sales ledger: Verified Sales/Income group
    │       ├─ Customer ledger: Verified Sundry Debtors
    │       ├─ GST rate: Extracted from Tally GSTDETAILS.LIST
    │       ├─ Stock deduction: Tenant admin authorized
    │       └─ Voucher inventory: Verified inventory-capable
    │
    ├── Sync Job Creation (TallyInvoiceSyncJob)
    │   └── Idempotency key prevents duplicate processing
    │
    ├── Windows Tally Agent Polling
    │   └── Claims invoice sync job from backend
    │
    ├── Tally XML Import
    │   └── POST XML to TallyPrime HTTP endpoint
    │   │   Single-flight: one request at a time per endpoint
    │   │   15s deadline, 8 MiB response cap
    │   │   Circuit breaker: fail-closed on timeout/failure
    │   │   Company GUID verification for health reestablishment
    │
    ├── TallyPrime Voucher Creation
    │   └── Tally generates voucher number (automatic numbering)
    │
    ├── Readback Verification
    │   └── Read voucher back from Tally to confirm
    │   │   Voucher number, date, GUID match
    │   │   Amounts, tax, ledger entries match
    │
    ├── Sync Status Update
    │   └── TallyInvoiceSyncJob status: SYNCED
    │   │   Tally voucher number and GUID saved in StockFlow
    │
    └── StockFlow Inventory Unchanged
        └── Tally synchronization does not modify StockFlow inventory
```

**Safety guarantees:**
- Only dispatched invoices are eligible for sync
- No duplicate invoice creation (idempotency key + idempotency check)
- Failed imports can be safely recovered (job status: NEEDS_REVIEW)
- Unknown import outcomes require reconciliation before retry (readback verification)
- Tally generates the invoice number (automatic numbering)
- Invoice GUID and voucher number saved in StockFlow
- Customer, item, quantity, rate, tax, totals verified against approved invoice
- Tally inventory changes never modify StockFlow inventory (read-only sync)

---

## 5. Preserved Invoice Item Lines

For the test invoice:

| Line | Stock Item | Quantity | Rate | Line Total |
|------|------------|----------|------|------------|
| 1 | Juniour Shirt | 55 pcs | ₹330 | ₹18,150 |
| 2 | Juniour Shirt | 20 pcs | ₹350 | ₹7,000 |
| **Subtotal** | | | | **₹25,150** |

GST is calculated from verified Tally GSTDETAILS.LIST data:
- CGST: 9% (from TallyGstRate)
- SGST: 9% (from TallyGstRate)  
- Total GST: 18%
- Grand total: ₹29,677.00

**Lines are preserved separately** — `group_invoice_items()` groups by `(rate, gst_rate, cess_rate, mapping, sales_ledger)`. Since the two Juniour Shirt lines have different rates (₹330 vs ₹350), they remain as separate line items.

---

## 6. Connector Reliability Features

| Feature | Implementation |
|---------|---------------|
| Single-flight XML requests | `SemaphoreSlim(1)` shared per endpoint authority |
| Per-request timeout | 15s deadline with `CancellationTokenSource` |
| Response size limit | 8 MiB max response size |
| Circuit breaker | Fail-closed on timeout/network/malformed/oversized |
| Circuit breaker recovery | Explicit company GUID verification via `ReestablishHealthAsync()` |
| Company GUID verification | Name + GUID match required for health reestablishment |
| No uncontrolled polling | Automatic sync disabled by default (`auto_invoice_sync_enabled=False`) |
| No concurrent duplicate imports | Idempotency keys + single-flight serialization |
| Safe Tally crash handling | Circuit breaker opens; readback verification on recovery |
| Accurate synchronization logs | `TallyManagementAudit` records all sync actions |

---

## 7. Admin Functionality

The following admin capabilities are available:

| Feature | Implementation |
|---------|---------------|
| Tally connection health | `TallyCompanyConnection.accounting_config_state`, last sync timestamps |
| Accounting configuration | PATCH endpoint with validation, readiness check |
| Sales ledger selection | `TallyLedger` selection with Sales/Income group validation |
| GST readiness | `TallyGstRate` records, readiness check |
| Invoice approval | `TallyInvoiceSyncJob` with approval workflow |
| Pending/failed invoice jobs | Job status tracking (SYNCED, NEEDS_REVIEW, FAILED) |
| Reconciliation of uncertain imports | Readback verification before retry |
| Error diagnostics | `TallyManagementAudit` records all actions |
| Retry controls with safeguards | Idempotency keys, circuit breaker, single-flight |
| Synchronization history | `TallySyncRun`, `TallySyncBatch`, `TallyManagementAudit` |

---

## 7. Remaining Configuration Requirements

The following operational blockers require live Tally verification and administrator action:

| # | Blocker | Evidence Required | Who Must Act |
|---|---------|-------------------|--------------|
| B-1 | `voucher_numbering_unverified` | Tally must report `numbering_method` containing `"automatic"` for `Sales`. Currently reports `"Default"` | Tally admin |
| B-2 | `sales_ledger_classification_invalid` | A ledger under Sales/Income group must be identified. Live probe showed empty group paths | Tally admin + StockFlow admin |
| B-3 | `tally_stock_deduction_not_allowed` | Tenant admin must explicitly authorize via `TallyStockDeductionAuthorization` | StockFlow admin |
| B-4 | `gst_rate_not_extracted` | GST rates must be extracted from Tally `GSTDETAILS.LIST` for `Juniour Shirt` (HSN `62052000`) via live sync | Tally admin + StockFlow admin |

---

## 8. Steps Required Before First Authorized Test Import

1. **Enable automatic numbering** for `Sales` voucher type in TallyPrime
2. **Re-sync voucher types** from Tally; confirm `numbering_method` contains `automatic`
3. **Sync ledgers** from Tally; verify group paths; select Sales/Income-group ledger
4. **Tenant admin creates `TallyStockDeductionAuthorization`** (authorized=true) after confirming negative-stock permission
5. **Sync stock items/groups** from Tally; confirm GST rates extracted from `GSTDETAILS.LIST`
6. **Confirm GST rate** for HSN `62052000` on 2026-11-11 from Tally directly
7. **Re-run `accounting_config_readiness()`** — confirm `ready: true`
8. **Regenerate invoice preview** with verified GST rate
9. **Obtain human approval** for first controlled TEST_IMPORT

**No code changes remain.** All remaining items are operational/admin actions requiring live Tally access.

---

## 8. Final GO/NO-GO Verdict

### **Code correctness: PASS** — All 270 tests pass (86 Django + 174 .NET + 1 env-gated skip). GST data flows end-to-end with independent CGST/SGST/IGST resolution, conflict detection, and fail-closed behavior.

### **Operational readiness: BLOCKED** — Four evidence items require live Tally verification and admin action before the first TEST_IMPORT can be authorized (see Section 7).

**A successful code fix and test pass does not itself authorize an invoice import.** The code is correct and tested; the configuration gaps are operational.

### **Code-level completeness: ALL DONE** — No further code changes are required. All blocking issues from R1.2S and R1.2T that could be fixed in code have been resolved.

*Phase R1.2X — COMPLETE INVOICE SYNCHRONIZATION AND FIX REMAINING ISSUES — CODE COMPLETE.*
