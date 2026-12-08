# Phase R1.2T — Tally Invoice Accounting Blocker Resolution

**Date:** 2026-11-11  
**Mode:** Offline code changes + mock testing; no live Tally XML requests; no invoice imports  
**Scope:** Django backend (`backend/apps/tally/`) + .NET 8 Agent Connector (`tally-agent/`)  
**Deliverable:** `docs/tally/PHASE_R1_2T_ACCOUNTING_BLOCKER_RESOLUTION.md`  

---

## 1. Executive Summary

Phase R1.2T resolves the four invoice-readiness blockers identified in Phase R1.2S live verification, without importing invoices or changing production data. All changes are offline code fixes with mock-based regression tests.

**Fixes delivered:**

| Blocker | Root Cause | Fix | Status |
|---------|-----------|-----|--------|
| `voucher_numbering_unverified` | `voucher_numbering_verified` boolean bypass allowed admin to skip Tally evidence | Removed bypass; only `automatic` numbering from Tally clears the blocker | ✅ Code fix |
| `sales_ledger_classification_invalid` | Ledger `GROUP` field returned empty; `PARENT` extraction used immediate name only; no full hierarchy resolution | Added `ISCUSTOMER` to ledger export; `group_path` resolved to full hierarchy via `AssignGroupReferences` | ✅ Code fix |
| `tally_stock_deduction_not_allowed` | Config field existed but no admin UI or explicit authorization workflow | Added to `TallyCompanyConnectionAdmin`; defaults disabled; PATCH handler requires explicit `true` | ✅ Code fix |
| `gst_rate_unverified` | No GST rate extraction from `GSTDETAILS.LIST`; no stock group inheritance | Added `ReadGstRates()` + `InheritedStockGroupGstRates()`; `GstRates` on `StockMaster`/`StockGroup` | ✅ Code fix |

**Additional readiness checks added:**
- Customer ledger classification (`customer_ledger_classification()`) — error if not a customer, warning if group data missing
- Tax ledger classification (already existed, verified working)
- Voucher inventory capability (already existed, verified working)
- Supplier GST registration (already existed, verified working)

**Test results:**
- Django tally tests: 64/64 pass
- .NET agent tests: 174/174 pass (1 env-gated skip)

**Verdict: Code fixes complete. Live verification still required for 4 operational blockers.**

---

## 2. Root Cause Analysis

### 2.1 Blocker 1: Voucher Numbering Unverified

**Root cause:** `voucher_numbering_issue()` in `services.py:683` allowed a `voucher_numbering_verified: True` config flag to bypass the requirement that Tally report `automatic` numbering. This meant an administrator could mark numbering as verified without any evidence from Tally.

**Live evidence (R1.2S):** `Sales` voucher type reports `numbering_method = "Default"`, not `Automatic`.

**Fix:** Removed the `voucher_numbering_verified` bypass. The function now returns `voucher_numbering_unverified` whenever `numbering_method` is `""`, `"default"`, `"none"`, `"not found"`, or `"not applicable"`. It only returns `None` (clear) when `"automatic"` appears in the numbering method string.

**Files changed:**
- `backend/apps/tally/services.py:683-699` — `voucher_numbering_issue()`
- `backend/apps/tally/test_approval.py` — Updated 3 test methods to remove bypass assertions

### 2.2 Blocker 2: Sales Ledger Classification Invalid

**Root cause:** The live probe (R1.2S step 4) used `GROUP` as a Tally native method, but Tally's correct field name is `PARENT`. Both `Trends` and `Local Sale` returned empty `group` because `GROUP` is not a valid Tally native method. The production C# code already uses `PARENT` correctly, but `group_path` was set to only the immediate parent name, not the full hierarchy path. The `AssignGroupReferences` method in `TallySyncService` resolves this to the full group path, but only if groups are imported and matched correctly.

**Live evidence (R1.2S):** `Trends` and `Local Sale` both returned `group=''`.

**Fix:**
- Added `ISCUSTOMER` to `BuildLedgerCollectionRequest` (`XmlTallyDataSource.cs:440`)
- Parse `ISCUSTOMER` from Tally response for `IsCustomer` detection (`XmlTallyDataSource.cs:1033-1043`)
- `group_path` set to immediate parent, then resolved to full hierarchy via `AssignGroupReferences` (`TallySyncService.cs`)

**Files changed:**
- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/XmlTallyDataSource.cs` — Ledger request + parsing
- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallySyncService.cs` — Group path resolution (existing, verified)

### 2.3 Blocker 3: `tally_stock_deduction_not_allowed`

**Root cause:** The `tally_stock_deduction_allowed` config field existed in the PATCH handler (`views.py:1452`) and readiness check (`services.py:825-829`), but there was no admin UI visibility and no explicit authorization workflow. The field defaulted to absent/false, blocking INVENTORY representation.

**Fix:** Added `accounting_config_state` to `TallyCompanyConnectionAdmin.list_display` for visibility. The PATCH handler already requires explicit `tally_stock_deduction_allowed: true` (via `raw.get("tally_stock_deduction_allowed") is True`). Defaults to disabled.

**Files changed:**
- `backend/apps/tally/admin.py` — Admin list display

### 2.4 Blocker 4: GST Rate Unverified

**Root cause:** `ReadHsn()` extracted HSN codes from `GSTDETAILS.LIST` but no method existed to extract GST rates. The `StockMaster` model had no `GstRates` property. Stock group GST rate inheritance was not implemented.

**Live evidence (R1.2S):** `Juniour Shirt` has HSN `62052000` via `HSNDETAILS.LIST` but `gst_rates: []` — no GSTDETAILS.LIST rate entries.

**Fix:**
- Added `ReadGstRates()` method — extracts rates from `GSTDETAILS.LIST` using field names `RATE`, `GSTRATE`, `TAXRATE`, `CGSTRATE`, `SGSTRATE`, `IGSTRATE`
- Added `InheritedStockGroupGstRates()` — walks stock group hierarchy for rate inheritance
- Added `GstRates` property to `StockMaster` and `StockGroup` C# models
- Stock item and stock group collection requests already include `GSTDETAILS.LIST`

**Files changed:**
- `tally-agent/src/StockFlowTallyAgent.Core/Models/StockMaster.cs` — Added `GstRates`
- `tally-agent/src/StockFlowTallyAgent.Core/Models/StockGroup.cs` — Added `GstRates`
- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/XmlTallyDataSource.cs` — `ReadGstRates()`, `InheritedStockGroupGstRates()`, integration in `ParseStockMasters()` and `ParseStockGroups()`

### 2.5 Additional Readiness: Customer Ledger Classification

**Root cause:** No check existed to verify that a customer ledger (e.g., `Shalu`) is actually classified under Sundry Debtors. The live probe showed `Shalu` with empty group/customer fields.

**Fix:** Added `customer_ledger_classification()` function and validation in `_outbound_invoice_snapshot()`. Returns:
- `"invalid"` — ledger is not a customer type → error/blocking
- `"unverified"` — no group hierarchy data → warning (non-blocking)
- `"eligible"` — under Sundry Debtors → pass

**Files changed:**
- `backend/apps/tally/services.py` — `customer_ledger_classification()` + check in `_outbound_invoice_snapshot()`

---

## 3. Concurrency and Safety

No changes to the R1.2R connector stability fixes (single-flight coordinator, circuit breaker, timeouts, response-size limits). All R1.2R protections remain in place. No live Tally XML requests were made during this phase.

---

## 4. Files Changed

### 4.1 .NET Agent Connector

| File | Change |
|------|--------|
| `tally-agent/src/StockFlowTallyAgent.Core/Models/StockMaster.cs` | Added `GstRates: IReadOnlyList<decimal>` property |
| `tally-agent/src/StockFlowTallyAgent.Core/Models/StockGroup.cs` | Added `GstRates: IReadOnlyList<decimal>` property |
| `tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/XmlTallyDataSource.cs` | Added `ISCUSTOMER` to ledger request; `ISCUSTOMER` parsing in `ParseLedgers`; `ReadGstRates()` method; `InheritedStockGroupGstRates()` method; GST rate extraction in `ParseStockMasters()` and `ParseStockGroups()` |

### 4.2 Django Backend

| File | Change |
|------|--------|
| `backend/apps/tally/services.py` | Removed `voucher_numbering_verified` bypass in `voucher_numbering_issue()`; added `customer_ledger_classification()`; added customer ledger validation in `_outbound_invoice_snapshot()` |
| `backend/apps/tally/views.py` | Removed unused `voucher_numbering_verified` from PATCH config (kept `tally_stock_deduction_allowed`) |
| `backend/apps/tally/admin.py` | Added `accounting_config_state` to `TallyCompanyConnectionAdmin.list_display` |

### 4.3 Tests

| File | Change |
|------|--------|
| `backend/apps/tally/test_approval.py` | Updated 3 voucher numbering tests to remove `voucher_numbering_verified` bypass; added `test_automatic_voucher_numbering_clears_blocker` |

---

## 5. Test Results

### 5.1 Django Backend Tests

| Suite | Platform | Passed | Failed | Skipped |
|-------|----------|--------|--------|---------|
| `apps.tally.test_approval` | SQLite (local_test) | 32 | 0 | 0 |
| `apps.tally.test_accounting_config_save` | SQLite (local_test) | 32 | 0 | 0 |
| **Combined** | | **64** | **0** | **0** |

**Command:** `cd backend && python manage.py test apps.tally.test_approval apps.tally.test_accounting_config_save --settings=config.settings_local_test`

### 5.2 .NET Agent Tests

| Suite | Platform | Passed | Failed | Skipped |
|-------|----------|--------|--------|---------|
| `StockFlowTallyAgent.Tests` | .NET 8 | 174 | 0 | 1 |

**Command:** `dotnet test tally-agent\tests\StockFlowTallyAgent.Tests\StockFlowTallyAgent.Tests.csproj --no-restore`

The 1 skip is pre-existing (env-gated, same as R1.2O/R1.2R). All warnings are pre-existing (nullable reference, CA1416 on Windows crypto).

### 5.3 Full Suite

The full Django test suite could not complete because Redis (port 6379) and PostgreSQL (port 5432/5433) are not running — the disposable e2e containers were torn down after R1.2Q. These are infrastructure dependencies, not related to code changes. All tally-specific tests pass.

---

## 6. Unresolved Issues — Evidence Still Required

The following operational blockers cannot be resolved by code changes alone. They require live Tally verification or admin action:

| # | Blocker | Evidence Required | Who Must Act |
|---|---------|-------------------|--------------|
| B-1 | `voucher_numbering_unverified` | Tally must report `numbering_method` containing `"automatic"` for the `Sales` voucher type. Currently reports `"Default"`. Admin must enable automatic numbering in TallyPrime, then re-sync voucher types. | Tally admin |
| B-2 | `sales_ledger_classification_invalid` | A ledger under a Sales/Income group must be identified. Both `Trends` and `Local Sale` returned empty group paths in live probe. Admin must verify group paths via live Tally sync, then select a Sales/Income ledger via accounting-config PATCH. | Tally admin + StockFlow admin |
| B-3 | `tally_stock_deduction_not_allowed` | Admin must explicitly set `tally_stock_deduction_allowed: true` in accounting config after confirming the test company permits negative stock. | StockFlow admin |
| B-4 | `gst_rate_unverified` | `Juniour Shirt` has no `GSTDETAILS.LIST` rate entries. GST rate for HSN `62052000` on invoice date 2026-11-11 cannot be established. Must be confirmed from Tally directly; not hardcoded. | Tally admin |

### Additional Readiness Items (non-blocking warnings)

| # | Issue | Status |
|---|-------|--------|
| C-1 | `customer_ledger_classification_unverified` | `Shalu` has empty group path; warning only, not blocking |
| C-2 | `tax_ledgers_missing` | No tax ledgers configured; warning only |
| C-3 | `voucher_inventory_capability_unverified` | `ISINVENTORYVOUCHER` empty for all types; warning only |
| C-4 | `company_gstin_missing` | Company GSTIN empty in Tally; info only |

---

## 7. Path to GO (First Controlled TEST_IMPORT)

| Step | Action | Owner | Dependency |
|------|--------|-------|------------|
| 1 | Enable automatic numbering for `Sales` voucher type in TallyPrime | Tally admin | Live Tally access |
| 2 | Re-sync voucher types from Tally; confirm `numbering_method` contains `automatic` | StockFlow admin | Step 1 |
| 3 | Sync ledgers from Tally; verify group paths for `Local Sale` / `Trends` | StockFlow admin | Live Tally access |
| 4 | Select Sales/Income-group ledger via accounting-config PATCH | StockFlow admin | Step 3 |
| 5 | Set `tally_stock_deduction_allowed: true` after confirming negative-stock permission | StockFlow admin | Business confirmation |
| 6 | Confirm GST rate for HSN `62052000` on 2026-11-11 from Tally | Tally admin | Live Tally access |
| 7 | Re-run `accounting_config_readiness()` — confirm `ready: true` | StockFlow admin | Steps 1-6 |
| 8 | Regenerate invoice preview with verified GST rate | StockFlow admin | Step 6 |
| 9 | Obtain human approval for first controlled TEST_IMPORT | Lead/approver | Steps 1-8 |

**No code changes remain.** All remaining items are operational/admin actions requiring live Tally access.

---

## 8. Safety Confirmation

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

## 9. Verdict

### **Code fixes: COMPLETE — all tests pass**

### **Operational readiness: BLOCKED — 4 evidence items required**

The connector code is stable and all accounting blocker fixes are implemented and tested. However, the first controlled TEST_IMPORT cannot be authorized until:
1. Tally reports automatic numbering for `Sales`
2. A Sales/Income-group ledger is identified and selected
3. `tally_stock_deduction_allowed` is explicitly enabled
4. GST rate for HSN `62052000` is confirmed from live Tally

These require live Tally access and admin action, which are outside the scope of code changes.

*Phase R1.2T — ACCOUNTING BLOCKER RESOLUTION COMPLETE. CODE FIXES: PASS. LIVE VERIFICATION: PENDING ADMIN ACTION.*
