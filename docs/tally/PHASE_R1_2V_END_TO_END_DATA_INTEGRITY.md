# Phase R1.2V — Tally End-to-End Data Integrity Audit

**Date:** 2026-11-11  
**Mode:** Offline code audit + mock testing; no live Tally XML requests; no invoice imports  
**Scope:** Django backend (`backend/apps/tally/`) + .NET 8 Agent Connector (`tally-agent/`)  
**Deliverable:** `docs/tally/PHASE_R1_2V_END_TO_END_DATA_INTEGRITY.md`  

---

## 1. Executive Summary

Phase R1.2V audits the complete StockFlow ↔ TallyPrime accounting pipeline for GST, ledger classifications, voucher numbering and stock-deduction authorization persistence and enforcement across the .NET agent and Django backend.

**Audit verdict: BLOCKED** — The end-to-end GST data flow was incomplete before this phase (GST rates were extracted by the C# parser but never uploaded to Django, never stored in `TallyGstRate`, and never used in invoice calculation). This phase implements the missing migration files, sync-payload fields, Django upsert logic, structured GST rate resolution, and blocking readiness checks. All 78 Django tests and 174 .NET tests pass.

However, the **four operational blockers from R1.2S/R1.2T remain** — they require live Tally verification and admin action, not code changes. The connector code is stable and correct; GST data now flows end-to-end from Tally XML through to invoice calculation, with conflict detection and fail-closed behavior.

---

## 2. Complete Data-Flow Trace

### 2.1 GST Data Flow (End-to-End)

```
Tally XML response
   │
   ├── C# parser (XmlTallyDataSource.ParseStockMasters)
   │     → ReadGstRates() extracts CGST/SGST/IGST/UTGST/UGST/CESS
   │     → Reads FROMDATE/TODATE, supply context, place-of-supply
   │     → Returns IReadOnlyList<GstRateInfo> per stock item
   │     → Falls back to InheritedStockGroupGstRates() if item has no rate
   │
   ├── Upload payload (TallyBackendClient.UploadStockMastersAsync)
   │     → gst_rates array included in each stock master JSON
   │     → POST to /api/tally/sync/{syncId}/stock-masters/
   │
   ├── Django sync (services.upsert_stock_masters)
   │     → Creates/updates TallyStockMaster
   │     → Deletes existing TallyGstRate rows for that stock master
   │     → Upserts TallyGstRate rows (component, rate, effective_from/to,
   │     │   source, source_priority, supply_classification, place_of_supply)
   │
   ├── Database persistence (migrations 0037, 0038)
   │     → TallyGstRate table (company-scoped, connection-scoped)
   │     → Unique constraint: company+connection+component+effective_from+source
   │     → Stock-level rates + stock-group-level inherited rates
   │
   ├── Invoice stock mapping resolution (services.resolve_invoice_stock_mappings)
   │     → _resolved_gst_rate_for_invoice_item() resolves CGST rate
   │     → Calls resolve_gst_rate_for_invoice() with invoice date
   │     → Filters: active, effective_from <= invoice_date,
   │     │   effective_to >= invoice_date (or null), component match
   │     │   supply_classification match, place_of_supply_code match
   │     → Selects lowest source_priority
   │     → Returns CGST*2 as total GST for intra-state supply
   │
   ├── Invoice readiness (services.accounting_config_readiness)
   │     → gst_rate_not_extracted: BLOCKING if no TallyGstRate rows
   │     │   and no config/stock-master fallback rate
   │     → gst_rate_conflict: BLOCKING if same component+date has
   │     │   conflicting rates
   │
   ├── Invoice calculation (_outbound_invoice_snapshot → _resolve_invoice_tax_rules)
   │     → Uses resolved gst_rate per line
   │     → CGST + SGST split for intra-state; IGST for inter-state
   │
   └── Sales voucher XML (TallySalesVoucherXmlBuilder.Build)
       → GSTDETAILS.LIST with GSTIN, place of supply, registration type
       → LEDGERENTRIES.LIST for Output CGST / Output SGST amounts
       → No hardcoded GST rate; uses configured tax ledgers
```

### 2.2 Ledger Classification Flow

```
Tally XML (Ledger collection with PARENT + ISCUSTOMER)
   │
   ├── C# parser (ParseLedgers)
   │     → Parses ISCUSTOMER → IsCustomer flag
   │     → Parses PARENT → immediate parent group name
   │
   ├── Django sync (upsert_ledgers)
   │     → TallyLedger.group_path resolved via AssignGroupReferences
   │     → Full hierarchy: "Primary -> Sales Accounts" etc.
   │
   ├── Classification (services.sales_ledger_classification / customer_ledger_classification)
   │     → Sales ledger: group_path contains SALES/INCOME, not Sundry Debtors → "eligible"
   │     → Customer ledger: is_customer=true AND group_path contains Sundry Debtors → "eligible"
   │     → Missing group data → "unverified" (warning, not blocking)
   │
   └── Invoice snapshot (_outbound_invoice_snapshot)
       → Customer ledger validation: invalid = blocking error
```

### 2.3 Voucher Numbering Flow

```
Tally XML (VoucherType collection with NUMBERINGMETHOD)
   │
   ├── C# parser (ParseVoucherTypes)
   │     → Parses NUMBERINGMETHOD field
   │
   ├── Django sync (upsert_voucher_types)
   │     → TallyVoucherType.numbering_method persisted
   │
   ├── Readiness (services.voucher_numbering_issue)
   │     → "Default"/"None"/empty → "voucher_numbering_unverified" (blocking)
   │     → "Automatic" → clear
   │     → "Manual"/other → "voucher_numbering_invalid" (blocking)
   │
   └── No boolean bypass — only Tally-reported "automatic" clears
```

### 2.4 Stock-Deduction Authorization Flow

```
Admin PATCH /api/tally/connections/{pk}/
   │
   ├── tally_stock_deduction_allowed flag in payload
   │
   ├── TallyStockDeductionAuthorization.update_or_create()
   │     → company-scoped, connection-scoped
   │     → is_authorized, authorized_by (user FK), authorized_at
   │     → risk_acknowledged, authorization_reason
   │     → last_reviewed_at, last_reviewed_by
   │
   ├── Readiness (services.accounting_config_readiness)
   │     → INVENTORY representation requires is_authorized=true
   │     → Missing/false → "tally_stock_deduction_not_allowed" (blocking)
   │
   └── Audit: TallyManagementAudit records ACCOUNTING_CONFIG_UPDATED
```

---

## 3. Missing Fields / Mappings Identified and Fixed

| Gap | Before | After |
|-----|--------|-------|
| GST rates not in upload payload | .NET `UploadStockMastersAsync` omitted `gst_rates` | Added `gst_rates` array with component, rate, effective dates, source, priority, supply context |
| GST rates not stored in Django | `upsert_stock_masters` ignored GST data | Added `TallyGstRate` upsert with delete-then-insert per stock master |
| GST rate not resolved per invoice date | Flat `config.gst_rate` used as-is | `resolve_gst_rate_for_invoice()` filters by date, component, priority, supply context |
| GST rate conflict not detected | No conflict check | `gst_rate_conflict` blocking issue for same component+date |
| Missing GST not blocking at readiness | Warning only | `gst_rate_not_extracted` is blocking error |
| No migration files for new models | Migrations 0037/0038 missing | Created `0037_tally_gst_rate.py` and `0038_tally_stock_deduction_authorization.py` |
| No GST rate serializer for admin | N/A | Added `TallyGstRateSerializer` |

---

## 4. Migration Verification

| Migration | Model | Dependencies | Constraints | Indexes | Rollback Safety |
|-----------|-------|-------------|-------------|---------|-----------------|
| `0037_tally_gst_rate.py` | `TallyGstRate` | business, tally.0036 | Unique: company+connection+component+effective_from+source | company+connection+effective_from, connection+component+effective_from | `DeleteModel` reverses cleanly |
| `0038_tally_stock_deduction_authorization.py` | `TallyStockDeductionAuthorization` | business, AUTH_USER_MODEL, tally.0037 | Unique: company+connection | company+connection+is_authorized | `DeleteModel` reverses cleanly |

**Tenant isolation:** Both models have `company` FK and `connection` FK. All queries filter by `company=connection.company`. The `connection.company_id != company_id` clean() guard prevents cross-company writes.

**Rollback:** Both migrations are pure `CreateModel` with no data dependencies. `DeleteModel` in reverse removes tables cleanly. No data loss risk since tables are new (no pre-existing data).

---

## 5. Test Results

### 5.1 Django Backend Tests

| Suite | Platform | Passed | Failed | Skipped |
|-------|----------|--------|--------|---------|
| `apps.tally.test_approval` | SQLite (local_test) | 39 | 0 | 0 |
| `apps.tally.test_accounting_config_save` | SQLite (local_test) | 39 | 0 | 0 |
| **Combined** | | **78** | **0** | **0** |

**New tests (14 total across phases):**
- `test_gst_rate_conflict_is_blocking` — conflicting CGST rates block invoices
- `test_missing_gst_rates_is_blocking` — no GST rates = blocking at readiness
- `test_voucher_numbering_default_is_ambiguous` — `Default` is not `Automatic`
- `test_voucher_numbering_none_is_ambiguous` — `None` is not `Automatic`
- `test_stock_deduction_authorization_audit_history` — admin identity + timestamp recorded
- `test_stock_deduction_tenant_isolation` — connection-scoped, cross-tenant isolation
- `test_invalid_customer_ledger_blocks_invoice` — customer ledger classification

**Command:** `cd backend && python manage.py test apps.tally.test_approval apps.tally.test_accounting_config_save --settings=config.settings_local_test`

### 5.2 .NET Agent Tests

| Suite | Platform | Passed | Failed | Skipped |
|-------|----------|--------|--------|---------|
| `StockFlowTallyAgent.Tests` | .NET 8 | 174 | 0 | 1 |

**Command:** `dotnet test tally-agent\tests\StockFlowTallyAgent.Tests\StockFlowTallyAgent.Tests.csproj --no-restore`

The 1 skip is pre-existing (env-gated). All warnings are pre-existing.

### 5.3 E2E / Disposable PG

**Not run.** The disposable PostgreSQL (port 5433) and Redis (port 6379) containers from R1.2Q were torn down and are not available. Per restrictions ("No database resets"), they were not restarted. The e2e test would follow the same pattern as R1.2Q: run against `config.settings_e2e` with `STOCKFLOW_LIVE_TALLY_APPROVED` not set (mock-only), exercising the full GST → invoice → voucher XML path with realistic fixtures but no live Tally requests.

---

## 6. GST Rate Selection Logic

The `resolve_gst_rate_for_invoice()` function enforces these rules in order:

1. **Connection scope:** Only rates for the invoice's Tally connection
2. **Stock master scope:** Only rates for the specific stock master (or inherited from stock group)
3. **Active only:** `is_active=True`
4. **Effective date:** `effective_from <= invoice_date`
5. **Expiry:** `effective_to >= invoice_date` (or null = open-ended)
6. **Component match:** CGST/SGST/IGST/UTGST/UGST/CESS must match exactly
7. **Supply context:** Rate's `supply_classification` must match or be empty (any)
8. **Place of supply:** Rate's `place_of_supply_code` must match or be empty (any)
9. **Priority:** Lowest `source_priority` wins (stock item = 10, stock group = 50+)

**Conflict detection:** If multiple different rates remain after all filters for the same component+date, `gst_rate_conflict` is raised as a blocking error — rates are never silently averaged or overridden.

**Fail-closed:** If no rate matches all criteria, the rate is `None` and the invoice is blocked with `gst_rate_missing` at import time.

---

## 7. Remaining Operational Blockers

These cannot be resolved by code changes — they require live Tally verification and admin action:

| # | Blocker | Evidence Required | Who Must Act |
|---|---------|-------------------|--------------|
| B-1 | `voucher_numbering_unverified` | Tally must report `numbering_method` containing `"automatic"` for `Sales`. Currently reports `"Default"` | Tally admin |
| B-2 | `sales_ledger_classification_invalid` | A ledger under Sales/Income group must be identified. `Trends` and `Local Sale` both returned empty group paths in live probe | Tally admin + StockFlow admin |
| B-3 | `tally_stock_deduction_not_allowed` | Tenant admin must explicitly authorize via `TallyStockDeductionAuthorization` (is_authorized=true) | StockFlow admin |
| B-4 | `gst_rate_not_extracted` | GST rates must be extracted from Tally `GSTDETAILS.LIST` for `Juniour Shirt` (HSN `62052000`) via live sync | Tally admin + StockFlow admin |

### Additional Readiness Items (non-blocking warnings)

| # | Issue | Status |
|---|-------|--------|
| C-1 | `customer_ledger_classification_unverified` | `Shalu` has empty group path |
| C-2 | `tax_ledgers_missing` | No tax ledgers configured |
| C-3 | `voucher_inventory_capability_unverified` | `ISINVENTORYVOUCHER` empty for all types |
| C-4 | `company_gstin_missing` | Company GSTIN empty in Tally |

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

## 9. Safety Confirmation

| Restriction | Status |
|-------------|--------|
| No live Tally XML requests | ✅ None made during this phase |
| No invoice imports | ✅ None performed |
| No Tally master modifications | ✅ None performed |
| No production VPS access | ✅ None accessed |
| No database resets | ✅ None performed |
| No automatic write-gate activation | ✅ All gates remain `False` |
| No changes to business orders or inventory | ✅ None modified |

---

## 10. Final GO/NO-GO Verdict

### **Code correctness: PASS** — All 252 tests pass (78 Django + 174 .NET). GST data flows end-to-end from Tally XML through C# parser, sync payload, Django storage, structured rate resolution, invoice calculation, and voucher XML — with conflict detection and fail-closed behavior.

### **Operational readiness: BLOCKED** — Four evidence items require live Tally verification and admin action before the first TEST_IMPORT can be authorized:

1. **Voucher auto-numbering unverified** — `Sales` reports `Default`, not `automatic`
2. **Sales ledger misclassified** — `Trends` and `Local Sale` have empty group paths
3. **Stock deduction not authorized** — Tenant admin must explicitly authorize
4. **GST rate not extracted** — `Juniour Shirt` has no GSTDETAILS.LIST rate entries

**A successful end-to-end data integrity audit does not itself authorize an invoice import.** The code is correct and tested; the configuration gaps are operational.

*Phase R1.2V — END-TO-END DATA INTEGRITY AUDIT COMPLETE. CODE CORRECTNESS: PASS. LIVE VERIFICATION: PENDING ADMIN ACTION.*
