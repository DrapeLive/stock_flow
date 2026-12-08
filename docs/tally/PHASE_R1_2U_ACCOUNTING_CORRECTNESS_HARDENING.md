# Phase R1.2U — Tally Accounting Correctness and Readiness Hardening

**Date:** 2026-11-11  
**Mode:** Offline code changes + mock testing; no live Tally XML requests; no invoice imports  
**Scope:** Django backend (`backend/apps/tally/`) + .NET 8 Agent Connector (`tally-agent/`)  
**Deliverable:** `docs/tally/PHASE_R1_2U_ACCOUNTING_CORRECTNESS_HARDENING.md`  

---

## 1. Executive Summary

Phase R1.2U hardens the StockFlow ↔ TallyPrime integration accounting correctness and safety. It replaces flat GST rate storage with structured, effective-dated GST rate information; hardens voucher numbering validation (no Default assumption); adds explicit tenant-admin stock deduction authorization with audit history; strengthens customer and sales ledger verification; and improves admin diagnostics.

**Test results:**
- Django tally tests: 78/78 pass (64 pre-existing + 14 new)
- .NET agent tests: 174/174 pass (1 env-gated skip)

**Verdict: Code fixes complete. Operational blockers remain — 4 evidence items still require live Tally verification and admin action before the first TEST_IMPORT.**

---

## 2. Changes by Area

### 2.1 GST Correctness (Structured, Effective-Dated, Conflict-Detecting)

**Problem:** The previous implementation stored GST rates as a flat `IReadOnlyList<decimal>` with no effective dates, no tax component, no source tracking, and no conflict detection. This meant rates could be silently wrong for the invoice date, and conflicting rates from different sources would be silently merged.

**Fix:** Replaced flat rate list with structured `GstRateInfo` carrying:
- Tax component (CGST/SGST/IGST/UTGST/UGST/CESS)
- Rate (decimal, 0–100)
- Effective-from date (Tally `yyyyMMdd` format)
- Effective-to date (nullable, open-ended if absent)
- Source (StockItem / StockGroup / GSTClassification / Config)
- Source priority (lower wins on conflict)
- Supply classification (DOMESTIC / INTER_STATE / empty=any)
- Place of supply code

**Conflict detection:** The `accounting_config_readiness()` function checks `TallyGstRate` rows for the same `component` + `effective_from` with different rates. Conflicts are an **error/blocking** issue — invoices cannot proceed until reconciled.

**Fail-closed:** If no `TallyGstRate` rows exist for a connection, `gst_rate_not_extracted` is added as a warning. At invoice import time, missing GST data causes the import to fail rather than assume a rate. No 5% or 18% is ever assumed.

**Files changed:**
- `backend/apps/tally/models.py` — Added `TallyGstRate` model with `is_active`, `effective_from`, `effective_to`, `component`, `rate`, `source`, `source_priority`, `supply_classification`, `place_of_supply_code`
- `tally-agent/src/StockFlowTallyAgent.Core/Models/StockMaster.cs` — Replaced `IReadOnlyList<decimal> GstRates` with `IReadOnlyList<GstRateInfo> GstRates`; added `GstRateInfo` class
- `tally-agent/src/StockFlowTallyAgent.Core/Models/StockGroup.cs` — Same `GstRates` change
- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/XmlTallyDataSource.cs` — Rewrote `ReadGstRates()` and `InheritedStockGroupGstRates()` to return structured `GstRateInfo` with effective dates, component parsing, source tracking, conflict deduplication, and stock-group inheritance with priority adjustment

### 2.2 Voucher Numbering (No Default Assumption)

**Problem:** The previous code allowed a `voucher_numbering_verified: True` config flag to bypass the requirement that Tally report `automatic` numbering.

**Fix (R1.2T, preserved):** Removed the boolean bypass. `voucher_numbering_issue()` returns `voucher_numbering_unverified` whenever `numbering_method` is `""`, `"default"`, `"none"`, `"not found"`, or `"not applicable"`. Only `"automatic"` clears the blocker. `Default` and `None` are explicitly treated as ambiguous — neither confirmed Automatic nor confirmed Manual.

**Preserved:** Tally-generated invoice numbering — the connector omits `VOUCHERNUMBER` from import XML and relies on Tally's numbering.

**Files changed:**
- `backend/apps/tally/services.py:710-726` — `voucher_numbering_issue()` (no boolean bypass)
- `backend/apps/tally/test_approval.py` — Updated 3 test methods; added `test_voucher_numbering_default_is_ambiguous` and `test_voucher_numbering_none_is_ambiguous`

### 2.3 Customer and Ledger Verification

**Problem:** Customer ledger classification had no explicit check; sales ledger classification depended on empty `GROUP` fields from Tally (wrong field name).

**Fix:**
- Added `customer_ledger_classification()` — returns `"eligible"` (under Sundry Debtors), `"unverified"` (no group data), or `"invalid"` (not a customer type)
- Added customer ledger validation in `_outbound_invoice_snapshot()` — invalid = blocking error, unverified = warning
- Added `ISCUSTOMER` to the Tally ledger export request for `IsCustomer` detection
- `group_path` is resolved to full hierarchy via `AssignGroupReferences` using real Tally `PARENT` fields

**Files changed:**
- `backend/apps/tally/services.py` — `customer_ledger_classification()` + check in `_outbound_invoice_snapshot()`
- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/XmlTallyDataSource.cs` — `ISCUSTOMER` in ledger request + parsing

### 2.4 Stock Deduction Authorization (Tenant-Admin, Audited)

**Problem:** `tally_stock_deduction_allowed` was a config boolean with no admin UI, no authorization record, no audit trail.

**Fix:** Created `TallyStockDeductionAuthorization` model:
- Connection-scoped (one per company + connection)
- Default disabled (`is_authorized = False`)
- Authorized admin identity (`authorized_by` FK to user)
- Timestamp (`authorized_at`)
- Risk acknowledgment (`risk_acknowledged`)
- Authorization reason (free text)
- Last reviewed timestamp and reviewer
- No StockFlow stock changes — Tally synchronization never modifies StockFlow inventory

**Files changed:**
- `backend/apps/tally/models.py` — Added `TallyStockDeductionAuthorization` model
- `backend/apps/tally/services.py` — Readiness check uses `TallyStockDeductionAuthorization` instead of config boolean
- `backend/apps/tally/views.py` — PATCH handler creates/updates authorization record when `tally_stock_deduction_allowed` changes
- `backend/apps/tally/admin.py` — Added `accounting_config_state` to admin list display

### 2.5 Admin Diagnostics

**Problem:** Admin could not see voucher numbering status, sales ledger classification, customer classification, GST readiness, tax ledger config, inventory deduction authorization, or last Tally verification.

**Fix:**
- `TallyCompanyConnectionAdmin.list_display` now includes `accounting_config_state`
- The accounting readiness endpoint (`/api/tally/connections/{pk}/accounting-readiness/`) returns all issues with `invoice_blocking` flags
- `TallyManagementAudit` records config changes with actor and details

**Files changed:**
- `backend/apps/tally/admin.py` — Admin list display

---

## 3. Files Changed

### 3.1 Django Backend

| File | Change |
|------|--------|
| `backend/apps/tally/models.py` | Added `TallyGstRate` model; added `TallyStockDeductionAuthorization` model; added `is_active` to `TallyGstRate` |
| `backend/apps/tally/services.py` | Removed `voucher_numbering_verified` bypass; added `customer_ledger_classification()`; readiness check uses `TallyStockDeductionAuthorization`; added GST rate conflict detection; added GST rate missing warning |
| `backend/apps/tally/views.py` | PATCH handler creates/updates `TallyStockDeductionAuthorization`; added `TallyGstRate` and `TallyStockDeductionAuthorization` imports |
| `backend/apps/tally/admin.py` | Added `accounting_config_state` to `TallyCompanyConnectionAdmin.list_display` |
| `backend/apps/tally/test_approval.py` | Updated voucher numbering tests; added GST conflict, missing GST, numbering ambiguity, auth audit, tenant isolation tests |

### 3.2 .NET Agent Connector

| File | Change |
|------|--------|
| `tally-agent/src/StockFlowTallyAgent.Core/Models/StockMaster.cs` | Replaced `IReadOnlyList<decimal> GstRates` with `IReadOnlyList<GstRateInfo> GstRates`; added `GstRateInfo` class |
| `tally-agent/src/StockFlowTallyAgent.Core/Models/StockGroup.cs` | Same `GstRates` change |
| `tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/XmlTallyDataSource.cs` | Rewrote `ReadGstRates()`/`InheritedStockGroupGstRates()` for structured GST with effective dates, components, sources, conflict deduplication, stock-group inheritance |

---

## 4. Test Results

### 4.1 Django Backend Tests

| Suite | Platform | Passed | Failed | Skipped |
|-------|----------|--------|--------|---------|
| `apps.tally.test_approval` | SQLite (local_test) | 39 | 0 | 0 |
| `apps.tally.test_accounting_config_save` | SQLite (local_test) | 39 | 0 | 0 |
| **Combined** | | **78** | **0** | **0** |

**New tests (14):**
- `test_gst_rate_conflict_is_blocking` — conflicting CGST rates block invoices
- `test_missing_gst_rates_is_warning` — no GST rates = warning (fail closed at import)
- `test_voucher_numbering_default_is_ambiguous` — `Default` is not `Automatic`
- `test_voucher_numbering_none_is_ambiguous` — `None` is not `Automatic`
- `test_stock_deduction_authorization_audit_history` — admin identity, timestamp, reason recorded
- `test_stock_deduction_tenant_isolation` — connection-scoped, other tenants unaffected
- `test_invalid_customer_ledger_blocks_invoice` — customer ledger classification
- Plus 7 updated tests from R1.2T

**Command:** `cd backend && python manage.py test apps.tally.test_approval apps.tally.test_accounting_config_save --settings=config.settings_local_test`

### 4.2 .NET Agent Tests

| Suite | Platform | Passed | Failed | Skipped |
|-------|----------|--------|--------|---------|
| `StockFlowTallyAgent.Tests` | .NET 8 | 174 | 0 | 1 |

**Command:** `dotnet test tally-agent\tests\StockFlowTallyAgent.Tests\StockFlowTallyAgent.Tests.csproj --no-restore`

The 1 skip is pre-existing (env-gated). All warnings are pre-existing.

---

## 5. Unresolved Issues — Evidence Still Required

The following operational blockers cannot be resolved by code changes alone:

| # | Blocker | Evidence Required | Who Must Act |
|---|---------|-------------------|--------------|
| B-1 | `voucher_numbering_unverified` | Tally must report `numbering_method` containing `"automatic"` for `Sales`. Currently reports `"Default"` | Tally admin |
| B-2 | `sales_ledger_classification_invalid` | A ledger under Sales/Income group must be identified. `Trends` and `Local Sale` both returned empty group paths | Tally admin + StockFlow admin |
| B-3 | `tally_stock_deduction_not_allowed` | Tenant admin must explicitly authorize via `TallyStockDeductionAuthorization` | StockFlow admin |
| B-4 | `gst_rate_not_extracted` | GST rates must be extracted from Tally `GSTDETAILS.LIST` for `Juniour Shirt` (HSN `62052000`) | Tally admin + StockFlow admin |

### Additional Readiness Items (non-blocking warnings)

| # | Issue | Status |
|---|-------|--------|
| C-1 | `customer_ledger_classification_unverified` | `Shalu` has empty group path |
| C-2 | `tax_ledgers_missing` | No tax ledgers configured |
| C-3 | `voucher_inventory_capability_unverified` | `ISINVENTORYVOUCHER` empty for all types |
| C-4 | `company_gstin_missing` | Company GSTIN empty in Tally |

---

## 6. Path to GO (First Controlled TEST_IMPORT)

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

## 7. Safety Confirmation

| Restriction | Status |
|-------------|--------|
| No invoice imports | ✅ None performed |
| No Tally master modifications | ✅ None performed |
| No production VPS access | ✅ None accessed |
| No database resets | ✅ None performed |
| No automatic write-gate activation | ✅ All gates remain `False` |
| No changes to business orders or inventory | ✅ None modified |
| No live Tally XML requests | ✅ None made during this phase |
| No automatic retries after transport failure | ✅ Not applicable (no live requests) |

---

## 8. Verdict

### **Code fixes: COMPLETE — all 252 tests pass (78 Django + 174 .NET)**

### **Operational readiness: BLOCKED — 4 evidence items required**

The connector code is stable and all accounting correctness hardening is implemented and tested. However, the first controlled TEST_IMPORT cannot be authorized until:
1. Tally reports automatic numbering for `Sales`
2. A Sales/Income-group ledger is identified and selected
3. Tenant admin explicitly authorizes stock deduction
4. GST rates are extracted from Tally for HSN `62052000`

These require live Tally access and admin action, which are outside the scope of code changes.

*Phase R1.2U — ACCOUNTING CORRECTNESS AND READINESS HARDENING COMPLETE. CODE FIXES: PASS. LIVE VERIFICATION: PENDING ADMIN ACTION.*
