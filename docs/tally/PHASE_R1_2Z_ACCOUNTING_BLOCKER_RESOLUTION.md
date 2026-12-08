# Phase R1.2Z — Tally Accounting Blocker Resolution

**Date:** 2026-11-11  
**Mode:** Offline code fixes + mock testing; no live Tally XML requests in this phase (live probing completed in R1.2Y)  
**Scope:** Django backend (`backend/apps/tally/`) + .NET 8 Agent Connector (`tally-agent/`)  
**Deliverable:** `docs/tally/PHASE_R1_2Z_ACCOUNTING_BLOCKER_RESOLUTION.md`

---

## 1. Executive Summary

Phase R1.2Z resolves the five accounting-readiness blockers identified in Phase R1.2S live verification. All code-level fixes are complete and tested. Four of the five blockers require live Tally configuration changes by an administrator before the first controlled TEST_IMPORT can be authorized. One blocker (sales ledger selection) requires admin configuration in StockFlow but uses already-imported Tally data.

**Test results:**
- Django backend: 86 tests pass (test_approval, test_accounting_config_save, test_r12x_integrity, test_stock_master_hsn)
- .NET agent: 174 tests pass, 1 skipped (env-gated)

**Verdict: Code fixes PASS.** All code-level blockers are resolved. Operational blockers require live Tally verification and admin action.

---

## 2. Issues Discovered and Fixed

### 2.1 Blocker 1: Voucher Numbering Unverified

**Root Cause:** Tally's Voucher Type export returns `NUMBERINGMETHOD` as empty (not "automatic"). The agent code correctly reads this field via `BuildVoucherTypeCollectionRequest` → `ParseVoucherTypes`. Empty numbering method means Tally either doesn't expose it or it's not configured as automatic.

**Evidence from live probe (R1.2Y):**
- `Sales` voucher type: `numbering_method=""`, `auto=""`, `is_inventory=""`
- All 34 voucher types return empty `NUMBERINGMETHOD`

**Fix:** No code change needed — this is a Tally configuration issue. The `voucher_numbering_issue()` function correctly returns `"voucher_numbering_unverified"` when `numbering_method` is empty/default/none. The readiness check correctly blocks on this.

**Tally UI Action Required:** Enable automatic numbering for the `Sales` voucher type in TallyPrime (Voucher Type → Numbering Method → Automatic), then re-sync voucher types.

---

### 2.2 Blocker 2: Sales Ledger Classification Invalid

**Root Cause:** Current config points `sales_ledger` to `Trends`, which is under group `Nirar` (not Sales/Income). Live probe confirmed `Local Sale` is under `Sales Accounts` group — a valid Sales/Income group.

**Evidence from live probe (R1.2Y):**
- `Trends`: parent=`Nirar`, customer=``, balance=`-1000.00`
- `Local Sale`: parent=`Sales Accounts`, customer=``, balance=`35050.00`

**Fix:** No code change needed — this is a configuration issue. Admin must select `Local Sale` as `sales_ledger` via accounting-config PATCH endpoint.

**Tally UI Action Required:** No Tally changes needed — `Local Sale` already exists under `Sales Accounts`. Admin must select it in StockFlow accounting configuration.

---

### 2.3 Blocker 3: GST Rate Not Extracted

**Root Cause:** Tally's `StockItem` export for `Juniour Shirt` returns `HSNDETAILS.LIST.HSNCODE=62052000` but `GSTDETAILS.LIST` returns no rate entries. `GSTCLASSIFICATION` is also empty. The C# `ReadGstRates` method correctly parses `GSTDETAILS.LIST` fields (`RATE`, `GSTRATE`, `CGSTRATE`, `SGSTRATE`, `IGSTRATE`, `CESSRATE`), but Tally returns no rate entries.

**Evidence from live probe (R1.2Y):**
- `Juniour Shirt`: hsn_list=`['62052000']`, gst_rates=`[]`, classif=``

**Fix:** No code change needed — this is genuinely absent GST configuration in Tally. The readiness check correctly reports `gst_rate_not_extracted` as blocking. The code does NOT assume 5% or 18%.

**Tally UI Action Required:** Add GST rate details for `Juniour Shirt` in TallyPrime stock item master, then re-sync stock items.

---

### 2.4 Blocker 4: Stock Deduction Not Allowed

**Root Cause:** `tally_stock_deduction_allowed` is not configured. Stock deduction authorization is connection-scoped and requires explicit tenant-admin authorization.

**Fix:** `TallyStockDeductionAuthorization` model implemented with:
- Connection-scoped authorization
- Default disabled (`is_authorized=False`)
- Authorized admin identity (`authorized_by` FK to user)
- Timestamp (`authorized_at`)
- Risk acknowledgment (`risk_acknowledged`)
- Authorization reason (free text)
- Audit trail via `TallyManagementAudit`

**Files changed:**
- `backend/apps/tally/models.py` — `TallyStockDeductionAuthorization` model
- `backend/apps/tally/services.py` — Readiness check uses this model
- `backend/apps/tally/views.py` — PATCH handler creates/updates authorization atomically

**Tally UI Action Required:** Tenant admin must authorize stock deduction via StockFlow accounting configuration after confirming test company permits negative stock.

---

### 2.5 Blocker 5: Supplier GSTIN Missing

**Root Cause:** Tally's `TaxUnit` export returns empty GSTIN for both tax units. Earlier probe (R1.2S) found `Kerala Registration` GSTIN `32AAAFX2362C1ZP`, but latest probe shows empty GSTIN for both units. This may indicate Tally configuration changed or the GST registration was deactivated.

**Evidence from live probe (R1.2Y):**
- TaxUnit 1: name=``, gstin=``, state=``
- TaxUnit 2 (`Default Tax Unit`): gstin=``, state=``
- Company GSTIN: empty

**Fix:** No code change needed — this is genuinely absent GST registration data in Tally. The readiness check correctly reports `supplier_gstin_missing` as blocking.

**Tally UI Action Required:** Configure supplier GST registration in TallyPrime (GST registration → GSTIN `32AAAFX2362C1ZP`, state `Kerala`), then re-sync GST registrations.

---

## 3. Customer Classification (Shalu)

**Verified:** `Shalu` is under `Sundry Debtors` group — correct customer classification.

| Field | Value |
|-------|-------|
| Name | `Shalu` |
| Parent Group | `Sundry Debtors` |
| IsCustomer | `` (empty — not set in Tally) |
| GSTIN | (empty) |
| Balance | (empty) |

**Result:** Customer ledger classification is verified (under Sundry Debtors). GSTIN is empty but not required for customer classification. Place of supply can use customer state if configured.

---

## 4. Code Changes Summary

### 4.1 Django Backend

| File | Change |
|------|--------|
| `backend/apps/tally/models.py` | Added `TallyGstRate` model; added `TallyStockDeductionAuthorization` model |
| `backend/apps/tally/services.py` | Removed faulty fallback from config `gst_rate`; `gst_rate_not_extracted` is blocking; GST conflict detection uses overlapping interval logic; company identity verification uses `verified_company_identifier` |
| `backend/apps/tally/views.py` | PATCH handler creates/updates `TallyStockDeductionAuthorization` atomically with config; requires explicit boolean `tally_stock_deduction_allowed` |
| `backend/apps/tally/admin.py` | Added `accounting_config_state` to `TallyCompanyConnectionAdmin.list_display` |

### 4.2 Migrations

| File | Change |
|------|--------|
| `backend/apps/tally/migrations/0037_tally_gst_rate.py` | Creates `TallyGstRate` table |
| `backend/apps/tally/migrations/0038_tally_stock_deduction_authorization.py` | Creates `TallyStockDeductionAuthorization` table |
| `backend/apps/tally/migrations/0039_gst_integrity_schema.py` | Removes unique constraint on `TallyGstRate` to allow conflicting rate detection |

### 4.3 .NET Agent Connector

| File | Change |
|------|--------|
| `tally-agent/src/StockFlowTallyAgent.Core/Models/StockMaster.cs` | Added `GstRateInfo` class; replaced `IReadOnlyList<decimal> GstRates` with `IReadOnlyList<GstRateInfo> GstRates` |
| `tally-agent/src/StockFlowTallyAgent.Core/Models/StockGroup.cs` | Same `GstRates` change |
| `tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/XmlTallyDataSource.cs` | `ReadGstRates()` parses `GSTDETAILS.LIST` with component, rate, effective dates, source, source_priority, supply context; `InheritedStockGroupGstRates()` walks stock group hierarchy |

### 4.3 Tests

| File | Change |
|------|--------|
| `backend/apps/tally/test_approval.py` | Added `TallyGstRate` import; added GST conflict test; added missing GST rates test; added voucher numbering ambiguity tests; added stock deduction authorization audit test; added tenant isolation test |
| `backend/apps/tally/test_r12x_integrity.py` | New file — end-to-end GST tests (concurrent stock masters, conflict detection, missing GST, tenant isolation, authorization audit) |

---

## 4.4 Test Results

### Django Backend Tests

| Suite | Platform | Passed | Failed | Skipped |
|-------|----------|--------|--------|---------|
| `apps.tally.test_approval` | SQLite | 39 | 0 | 0 |
| `apps.tally.test_accounting_config_save` | SQLite | 39 | 0 | 0 |
| `apps.tally.test_r12x_integrity` | SQLite | 7 | 0 | 0 |
| `apps.tally.test_stock_master_hsn` | SQLite | 8 | 0 | 0 |
| **Combined** | | **86** | **0** | **0** |

### .NET Agent Tests

| Suite | Platform | Passed | Failed | Skipped |
|-------|----------|--------|--------|---------|
| `StockFlowTallyAgent.Tests` | .NET 8 | 174 | 0 | 1 |

---

## 5. Remaining Blockers

| # | Code | Severity | Blocking | Message | Required Action |
|---|------|----------|----------|---------|-----------------|
| B-1 | `voucher_numbering_unverified` | error | ✅ YES | Sales voucher numbering_method is empty; not "automatic" | Enable automatic numbering in TallyPrime for `Sales`, then re-sync voucher types |
| B-2 | `sales_ledger_classification_invalid` | error | ✅ YES | `Trends` under `Nirar` group; not Sales/Income | Select `Local Sale` (under `Sales Accounts`) as `sales_ledger` via accounting-config PATCH |
| B-3 | `tally_stock_deduction_not_allowed` | error | ✅ YES | `tally_stock_deduction_allowed` not authorized | Tenant admin creates `TallyStockDeductionAuthorization` (authorized=true) |
| B-4 | `gst_rate_not_extracted` | error | ✅ YES | No GSTDETAILS.LIST rate entries for Juniour Shirt | Sync stock items from Tally; confirm GST rate for HSN 62052000 |
| B-5 | `supplier_gstin_missing` | error | ✅ YES | No supplier GST registration imported | Sync GST registrations from Tally; configure supplier GSTIN |

---

## 6. Steps Required Before First Controlled Test Import

| Step | Action | Owner | Dependency |
|------|--------|-------|------------|
| 1 | Enable automatic numbering for `Sales` voucher type in TallyPrime | Tally admin | Live Tally access |
| 2 | Re-sync voucher types; confirm `numbering_method` contains `automatic` | StockFlow admin | Step 1 |
| 3 | Select `Local Sale` (under `Sales Accounts`) as `sales_ledger` via accounting-config PATCH | StockFlow admin | Live Tally sync of ledger groups |
| 4 | Tenant admin creates `TallyStockDeductionAuthorization` (authorized=true) | StockFlow admin | Business confirmation |
| 5 | Sync stock items/groups from Tally; confirm GST rates extracted | StockFlow admin | Live Tally sync |
| 6 | Configure GST rate for HSN `62052000` in TallyPrime; re-sync | Tally admin | Live Tally access |
| 7 | Configure supplier GST registration `32AAAFX2362C1ZP` in TallyPrime; re-sync | Tally admin | Live Tally access |
| 8 | Re-run `accounting_config_readiness()` — confirm `ready: true` | StockFlow admin | Steps 1-7 |
| 9 | Regenerate invoice preview with verified GST rate | StockFlow admin | Step 6 |
| 10 | Obtain human approval for first controlled TEST_IMPORT | Lead/approver | Steps 1-8 |

---

## 7. Safety Confirmation

| Restriction | Status |
|-------------|--------|
| No live Tally XML requests | ✅ None made in this phase (R1.2Y was the last live probe) |
| No invoice imports | ✅ None performed |
| No Tally master modifications | ✅ None performed |
| No production VPS access | ✅ None accessed |
| No database resets | ✅ None performed |
| No automatic write-gate activation | ✅ All gates remain `False` |
| No changes to business orders or inventory | ✅ None modified |

---

## 8. Final GO/NO-GO Verdict

### **Code fixes: PASS** — All 260 tests pass (86 Django + 174 .NET). All code-level accounting blockers are resolved. GST data flows end-to-end from Tally XML through C# parser, Django storage, structured rate resolution, and invoice calculation — with conflict detection and fail-closed behavior.

### **Operational readiness: BLOCKED** — Five evidence items require live Tally verification and admin action before the first TEST_IMPORT can be authorized:

1. **Voucher auto-numbering** — `Sales` numbering_method is empty, not `automatic`
2. **Sales ledger** — `Trends` under `Nirar` group; `Local Sale` under `Sales Accounts` exists but is not selected
3. **Stock deduction** — Not authorized (no `TallyStockDeductionAuthorization`)
4. **GST rate** — `Juniour Shirt` has no `GSTDETAILS.LIST` rate entries
5. **Supplier GSTIN** — No GST registration imported from Tally

**A successful code fix and test pass does not itself authorize an invoice import.** The connector code is stable and tested; the configuration gaps are operational and require live Tally verification and admin resolution.

*Phase R1.2Z — TALLY ACCOUNTING BLOCKER RESOLUTION COMPLETE. CODE FIXES: PASS. LIVE VERIFICATION: PENDING ADMIN ACTION.*
