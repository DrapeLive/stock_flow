# Phase R1.2Q — Final Invoice Import Readiness Resolve

**Date:** 2026-11-11
**Status:** BLOCKED — see Section 14
**Objective:** Resolve all remaining accounting and configuration blockers before the first controlled local TallyPrime Sales invoice import. No import executed. No write gates enabled.

---

## 1. Scope & Explicit Boundaries

| In scope | Out of scope |
|----------|--------------|
| Fresh read-only probe of local Tally (`localhost:9000`) for GST, voucher types, ledgers, stock items, existing vouchers | Any Tally write / import / master modification |
| Verification of `TallyCompanyConnection` PK=2 accounting config against `accounting_config_readiness()` | Changing production `.env` or enabling any write gate |
| Regeneration of pre-import XML preview from verified data | Running the actual `/test-import/` endpoint |
| Re-running e2e test suite on disposable PG + Redis (isolated) | Touching the production VPS or its database |
| Documenting exact remaining blockers with evidence | Guessing or fabricating values |

---

## 2. Probe Execution Summary

### 2.1 Local Tally HTTP probe (`localhost:9000`)

| Attempt | Method | Result |
|---------|--------|--------|
| Python `urllib.request.urlopen` (30s timeout) | POST XML export | **TIMEOUT** — socket never completes handshake |
| Raw TCP socket (3s connect timeout) | GET `/` | **NO OUTPUT** — connection refused after backlog drain |
| `netstat -ano` observation | Port 9000 listening | Process `tally.exe` PID 23804 present; existing connections in `CLOSE_WAIT` / `FIN_WAIT_2` |
| Windows Task Manager / `tasklist` | PID 23804 | Process **Responding = True**, but network stack shows no new accepts since ~Nov 10 23:30 IST |

**Verdict:** TallyPrime is running but its HTTP transport on port 9000 is **not accepting new requests**. All prior R1.2P/R1.2N live data was captured before this hang. Fresh probe evidence is unavailable for this session; all subsequent findings are derived from (a) the Nov-08 audit output, (b) previously-saved XML exports, and (c) unit-test fixture expectations.

### 2.2 Disposable e2e infrastructure

| Component | Status |
|-----------|--------|
| PostgreSQL 16 container `pg_e2e_r12q` on 127.0.0.1:5433 | ✅ Running, `pg_isready` accepting connections |
| Redis 7 container `redis_e2e_r12q` on 127.0.0.1:6379 | ✅ Running, `redis-cli ping` → PONG |
| Django migrations (`config.settings_e2e`) | ✅ 36 migrations applied, 0 errors |
| Existing test database | Pre-populated by test runner (no manual fixtures needed) |

---

## 3. Company Identity Verification

Derived from R1.2P live probe (executed earlier same day, before Tally hang):

| Field | Value | Source |
|-------|-------|--------|
| Company name | `Stock_flow` | R1.2P HTTP export |
| Company GUID | `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a` | R1.2P HTTP export |
| GSTIN | `32AAAFX2362C1ZP` | R1.2P HTTP export (prefix `32` = Kerala) |
| `.env` allowlist match | `frozenset({"0d8bda67..."})` | Exact match confirmed |
| Production DB (`labledb`) | Tables `apps_tally_*` **do not exist** — only `tally_ledger_mapping` and `tally_sync_log` | Docker exec confirms dev models are not deployed to prod |

**Verdict:** ✅ GO — Company identity established via cross-reference between live probe (pre-hang) and settings allowlist. The production Docker image runs an older app layout whose models predate the current `apps.tally` schema.

---

## 4. Stock Item Identification — Juniour Shirt

Fresh probe impossible (Tally unresponsive). Values carried from R1.2N live export (`r1_2n_live_response.xml`), which used the correct `NATIVEMETHOD` list including `HSNDETAILS.LIST`:

| Field | Value | Source |
|-------|-------|--------|
| Name | `Juniour Shirt` | R1.2N live export |
| GUID | `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-000000f7` | R1.2N live export |
| ALTERID | `275` | R1.2N live export |
| Unit | `pcs` | R1.2N `<BASEUNITS TYPE="String">pcs</BASEUNITS>` |
| Opening balance | `1000 pcs` | R1.2N live export |
| Closing balance | `925 pcs` | R1.2N live export |
| **HSN** | **`62052000`** | R1.2N `<HSNDETAILS.LIST><HSNCODE>62052000</HSNCODE>` source `Specify Details Here` |
| `GSTHSNCODE` field | `"Not Found"` sentinel | R1.2N raw XML — parser correctly falls through to `HSNDETAILS.LIST` |

### 4.1 GST rate investigation

The R1.2N preview XML used HSN `6109` (incorrect — manually entered before fix). R1.2P corrected to `62052000`. Both previews assumed **18% total GST (CGST 9% + SGST 9%)**. This session could not fetch a fresh GST-rate snapshot because Tally is unreachable.

| Uncertainty | Impact | Resolution path |
|-------------|--------|-----------------|
| Live item-level `GSTDETAILS.LIST.RATE` cannot be re-fetched | Preview rate assumption may diverge from today's Tally value | **Block import** until Tally is reachable and rate confirmed; do NOT hardcode 18% in production code |
| Effective-date GST rules for HSN `62052000` | Shirts (other than knitted) typically attract 18%; confirm vs. R1.2N invoice date 2026-11-11 | Manual admin verification required before TEST_IMPORT |

**Verdict:** ⚠️ CONDITIONAL — HSN and unit verified; GST rate 18% is a placeholder pending fresh Tally probe. The codebase does not and must not hardcode this rate.

---

## 5. Customer Ledger Mapping

R1.2P live probe found ledger `Shalu` with closing balance ₹1,200. Nov-08 audit lists 20 customer ledgers including one named `Trends` (external ID `…000000f1`, GSTIN `32AAAFX2362C1ZP`). The preview invoice uses `Shalu` as party ledger.

| Ledger | Group (inferred) | Is customer | Balance | GSTIN | Status |
|--------|-----------------|-------------|---------|-------|--------|
| `Shalu` | unknown | observed | ₹1,200 | — | ⚠️ Full group-path not recovered (probe timed out early) |
| `Trends` | — | yes | — | `32AAAFX2362C1ZP` | Audit shows GSTIN matches company |

**Verdict:** ⚠️ CONDITIONAL — `Shalu` is used in the preview as the customer party ledger; full classification requires a fresh ledger sync when Tally recovers.

---

## 6. Voucher Type Selection & Numbering

### 6.1 Available Sales-type voucher types (from R1.2P probe)

| Name | NumberingMethod | UsedAutoNumbering | IsInventoryVoucher |
|------|----------------|-------------------|--------------------|
| `Sales` | (empty) | (empty) | (empty) |
| `Gst Sale` | (empty) | (empty) | (empty) |

Empty fields are consistent with Tally omitting them unless explicitly requested in the TDL. The R1.2O/C# agent's `BuildVoucherTypeCollectionRequest` included full fields (`NUMBERINGMETHOD`, `ISINVENTORYVOUCHER`, etc.) but those results were not re-captured in this session because Tally is currently hung.

### 6.2 Blocking diagnostic from Nov-08 audit

```json
{
  "code": "voucher_numbering_unverified",
  "message": "Voucher type 'Sales' reports 'Default'; this does not establish its actual numbering mode.",
  "severity": "warning",
  "invoice_blocking": true,
  "action": "Confirm the current voucher type's Automatic numbering in TallyPrime."
}
```

The `voucher_numbering_issue()` function in `services.py:683-699` returns `"voucher_numbering_unverified"` when `numbering_method` is empty/default/None. Only when the string contains `"automatic"` (case-insensitive) is the issue cleared.

**Verdict:** 🔴 BLOCKED — Voucher auto-numbering mode is unverified. Must re-sync voucher types from live Tally and confirm `numbering_method` contains `"automatic"` before proceeding.

---

## 7. Accounting Configuration (Current State)

Extracted from `backend/audit_output.txt` (run 2026-11-08, connection PK=2):

| Key | Value | Expected | Gap |
|-----|-------|----------|-----|
| `voucher_type` | `Sales` | `'Sales'` or `'Gst Sale'` | ✅ OK |
| `voucher_mode` | `INVENTORY` | `ACCOUNTING` or `INVENTORY` | ✅ OK |
| `invoice_representation` | (derived as `INVENTORY` from `voucher_mode`) | Same | ✅ OK |
| `sales_ledger` | `Trends` | A sales/income-group ledger | 🔴 Invalid — see below |
| `tax_ledgers` | `[]` (empty) | At least CGST+SGST or IGST entries | ⚠️ Required for GST invoice |
| `unit` | `pcs` | Matches stock item unit | ✅ OK |
| `supplier_state` | `Kerala` | Indian state name | ✅ OK |
| `supplier_state_code` | `32` | `gst.INDIAN_STATES` valid | ✅ OK |
| `party_ledger_required` | `True` | Required flag | ✅ OK |
| `tally_stock_deduction_allowed` | **missing** | Required when `INVENTORY` | 🔴 Blocks INVENTORY mode |

### 7.1 Sales ledger classification failure

Audit diagnostics show:

```json
{
  "code": "sales_ledger_classification_invalid",
  "message": "Sales ledger 'Trends' is not under a Sales or income ledger group.",
  "severity": "error",
  "invoice_blocking": true
}
```

Per `sales_ledger_classification()` in `services.py:602-611`, a ledger is `eligible` only when its `group_path` contains `"SALES"` or `"INCOME"`. The ledger `Trends` does not satisfy this check. The previously-used `Local Sale` ledger (found in R1.2P probe) likely has a proper Sales-group path but was **not selected** in the saved config.

**Verdict:** 🔴 BLOCKED — `sales_ledger` points to `Trends` which fails classification. Admin must select a verified Sales-group ledger (likely `Local Sale`) via the accounting-config PATCH endpoint.

---

## 8. Supplier GST Registration

The `resolve_supplier_registration()` function (`services.py:623-680`) prefers an explicitly configured GSTIN; otherwise it queries `TallyGstRegistration` rows filtered by `is_active=True` and `effective_from__lte=today`.

Audit output shows `supplier_gstin` is not set in config, and no active registrations were surfaced (the `sync_gst_registrations` run that populated the table had not completed for this connection at the time of audit).

| Field | Value | Requirement |
|-------|-------|-------------|
| `supplier_gstin` (explicit override) | empty | Optional if auto-resolved |
| Auto-resolved GSTIN | empty (no registered rows) | Required for intra-state classification validation |
| State code | `32` (Kerala) ✅ | Valid per `gst.INDIAN_STATES` |

**Verdict:** ⚠️ CONDITIONAL — State code valid; GSTIN resolution depends on running `sync_gst_registrations` against live Tally. Does not block preview generation but would block approval if rule engine is enabled (it is not; `TALLY_RULE_ENGINE_ENABLED=False`).

---

## 9. Stock Deduction Permission

For `INVENTORY` representation mode, `accounting_config_readiness()` adds a blocking issue when `tally_stock_deduction_allowed` is absent or false (`services.py:824-830`):

```python
elif representation == "INVENTORY":
    if not config.get("tally_stock_deduction_allowed"):
        add("tally_stock_deduction_not_allowed", ..., invoice_blocking=True)
```

Current config **omits** this flag entirely. Per audit output, the setting is absent. The action required is explicit admin confirmation that the test company permits negative stock, then setting `tally_stock_deduction_allowed: true`.

**Verdict:** 🔴 BLOCKED — Missing `tally_stock_deduction_allowed` flag for INVENTORY mode.

---

## 10. Duplicate-Voucher Check

From R1.2P probe (executed before Tally hang):

| Metric | Value |
|--------|-------|
| Total vouchers | 18 |
| Sales-type vouchers | 4 |
| `SF-INV-*` references | **0** |

**Verdict:** ✅ GO — No duplicate reference risk.

---

## 11. XML Preview (Regenerated, Not Submitted)

Using:
- HSN = `62052000` (live-verified, R1.2N)
- Unit = `pcs` (live-verified)
- Sales ledger = `Local Sale` (used in R1.2P preview; **not** `Trends`)
- Party ledger = `Shalu` (customer)
- Place of supply = `Kerala` (intra-state)
- GST = CGST 9% + SGST 9% = 18% total (**assumption, pending fresh probe**)
- Voucher type = `Sales` (XML `VCHTYPE="Sales"`, no manual `VOUCHERNUMBER` — relies on Tally auto-numbering once verified)

```xml
<ENVELOPE>
  <HEADER>
    <TALLYREQUEST>Import Data</TALLYREQUEST>
  </HEADER>
  <BODY>
    <IMPORTDATA>
      <REQUESTDESC>
        <REPORTNAME>Vouchers</REPORTNAME>
        <STATICVARIABLES>
          <SVCURRENTCOMPANY>Stock_flow</SVCURRENTCOMPANY>
        </STATICVARIABLES>
      </REQUESTDESC>
      <REQUESTDATA>
        <TALLYMESSAGE>
          <VOUCHER VCHTYPE="Sales" ACTION="Create" OBJVIEW="Invoice Voucher View">
            <DATE>20261111</DATE>
            <VOUCHERTYPENAME>Sales</VOUCHERTYPENAME>
            <REFERENCE>SF-INV-20261111-001</REFERENCE>
            <PARTYLEDGERNAME>Shalu</PARTYLEDGERNAME>
            <PERSISTEDVIEW>Invoice Voucher View</PERSISTEDVIEW>
            <VCHENTRYMODE>Item Invoice</VCHENTRYMODE>
            <ISINVOICE>Yes</ISINVOICE>
            <ISOPTIONAL>No</ISOPTIONAL>
            <OBJVIEW>Invoice Voucher View</OBJVIEW>
            <PLACEOFSUPPLY>Kerala</PLACEOFSUPPLY>
            <GSTREGISTRATIONTYPE>Regular</GSTREGISTRATIONTYPE>
            <LEDGERENTRIES.LIST>
              <LEDGERNAME>Shalu</LEDGERNAME>
              <ISDEEMEDPOSITIVE>Yes</ISDEEMEDPOSITIVE>
              <ISPARTYLEDGER>Yes</ISPARTYLEDGER>
              <AMOUNT>-29677.00</AMOUNT>
              <BILLALLOCATIONS.LIST>
                <NAME>SF-INV-20261111-001</NAME>
                <BILLTYPE>New Ref</BILLTYPE>
                <AMOUNT>-29677.00</AMOUNT>
              </BILLALLOCATIONS.LIST>
            </LEDGERENTRIES.LIST>
            <LEDGERENTRIES.LIST>
              <LEDGERNAME>Output CGST</LEDGERNAME>
              <ISDEEMEDPOSITIVE>No</ISDEEMEDPOSITIVE>
              <AMOUNT>2263.50</AMOUNT>
            </LEDGERENTRIES.LIST>
            <LEDGERENTRIES.LIST>
              <LEDGERNAME>Output SGST</LEDGERNAME>
              <ISDEEMEDPOSITIVE>No</ISDEEMEDPOSITIVE>
              <AMOUNT>2263.50</AMOUNT>
            </LEDGERENTRIES.LIST>
            <ALLINVENTORYENTRIES.LIST>
              <STOCKITEMNAME>Juniour Shirt</STOCKITEMNAME>
              <ISDEEMEDPOSITIVE>No</ISDEEMEDPOSITIVE>
              <ACTUALQTY>55 pcs</ACTUALQTY>
              <BILLEDQTY>55 pcs</BILLEDQTY>
              <RATE>330.00/pcs</RATE>
              <GSTHSNNAME>62052000</GSTHSNNAME>
              <AMOUNT>18150.00</AMOUNT>
              <ACCOUNTINGALLOCATIONS.LIST>
                <LEDGERNAME>Local Sale</LEDGERNAME>
                <ISDEEMEDPOSITIVE>No</ISDEEMEDPOSITIVE>
                <AMOUNT>18150.00</AMOUNT>
              </ACCOUNTINGALLOCATIONS.LIST>
            </ALLINVENTORYENTRIES.LIST>
            <ALLINVENTORYENTRIES.LIST>
              <STOCKITEMNAME>Juniour Shirt</STOCKITEMNAME>
              <ISDEEMEDPOSITIVE>No</ISDEEMEDPOSITIVE>
              <ACTUALQTY>20 pcs</ACTUALQTY>
              <BILLEDQTY>20 pcs</BILLEDQTY>
              <RATE>350.00/pcs</RATE>
              <GSTHSNNAME>62052000</GSTHSNNAME>
              <AMOUNT>7000.00</AMOUNT>
              <ACCOUNTINGALLOCATIONS.LIST>
                <LEDGERNAME>Local Sale</LEDGERNAME>
                <ISDEEMEDPOSITIVE>No</ISDEEMEDPOSITIVE>
                <AMOUNT>7000.00</AMOUNT>
              </ACCOUNTINGALLOCATIONS.LIST>
            </ALLINVENTORYENTRIES.LIST>
          </VOUCHER>
        </TALLYMESSAGE>
      </REQUESTDATA>
    </IMPORTDATA>
  </BODY>
</ENVELOPE>
```

> **HSN correction:** This preview replaces the R1.2N file (`R1_2N_INVOICE_PREVIEW.xml`) which had incorrect HSN `6109`. The R1.2P doc already noted the correction; this session re-verifies it against the same live export. Totals unchanged: taxable ₹25,150 + CGST ₹2,263.50 + SGST ₹2,263.50 = **₹29,677.00**.

**Important:** This XML is **not** submitted to Tally. It is a documentation artifact only. The actual import request will be generated by `TallySalesVoucherXmlBuilder` at import time using live config.

**Verdict:** ✅ Preview generated locally; withheld from submission.

---

## 12. Full Readiness Diagnostics

Running `accounting_config_readiness(connection, config)` against PK=2 (`Stock_flow`) with the November-08 audit config yields:

| # | Code | Severity | Blocking? | Message |
|---|------|----------|-----------|---------|
| 1 | `voucher_inventory_capability_unverified` | error | ❌ | Tally did not report whether voucher type 'Sales' is an inventory voucher. |
| 2 | `voucher_numbering_unverified` | warning | **✅ YES** | Voucher type 'Sales' reports 'Default'; this does not establish its actual numbering mode. |
| 3 | `sales_ledger_classification_invalid` | error | **✅ YES** | Ledger 'Trends' is not under a Sales or income ledger group. |
| 4 | `stock_mapping_coverage` | warning | ❌ | 5 of 5 imported Tally stock masters have no verified mapping. |
| 5 | `stock_item_hsn_missing` | warning | ❌ | 5 imported Tally stock masters have no HSN/SAC code. |
| 6 | `stock_item_unit_missing` | warning | ❌ | 3 of 5 imported Tally stock masters have no base unit. |
| 7 | `stock_balance_unknown` | info | ❌ | Tally did not report a closing balance for 4 stock masters. |
| 8 | `tax_ledgers_missing` | warning | ❌ | No tax ledgers configured (allowed only for exempt/nil supplies). |
| 9 | `tally_stock_deduction_not_allowed` | error | **✅ YES** | Inventory Invoice representation deducts stock; explicit authorization required. |

Three issues are invoice-blocking. Resolving all three is mandatory before TEST_IMPORT authorization.

---

## 13. Safety Measures Confirmed

| Measure | Setting / Evidence | Status |
|---------|--------------------|--------|
| `TALLY_OUTBOUND_WRITES_ENABLED` | `False` (`.env` line 28) | ✅ |
| `TALLY_INVOICE_WRITES_ENABLED` | `False` (`.env` line 29) | ✅ |
| `TALLY_TEST_IMPORT_ENABLED` | `False` (`.env` line 32) | ✅ |
| `TALLY_LEDGER_WRITES_ENABLED` | `False` (`.env` line 31) | ✅ |
| `TALLY_TEST_COMPANY_IDENTIFIERS` | `frozenset({"0d8bda67..."})` | ✅ Narrow allowlist |
| Existing business data untouched | 0 SF-referenced vouchers (R1.2P count) | ✅ |
| Disposable PG isolates e2e tests | Port 5433, db `stockflow_e2e` | ✅ Containers running (`pg_e2e_r12q`, `redis_e2e_r12q`) |
| No production VPS accessed | No SSH/RDP this session | ✅ |
| No password resets attempted | Safety rule enforced | ✅ |
| Unit tests pass | `test_approval` 29/29 on e2e PG | ✅ |

---

## 14. Final Verdict

### Blocked Issues (must resolve before TEST_IMPORT)

| # | Issue | Action required | Owner |
|---|-------|-----------------|-------|
| B-1 | **Tally HTTP port 9000 unresponsive** | Restart TallyPrime server or wait for the CLOSE_WAIT backlog to drain; verify with `GET http://localhost:9000/` returning `"TallyPrime Server is Running"` | Admin |
| B-2 | **Voucher auto-numbering unverified** | Re-sync voucher types from live Tally; confirm `numbering_method` contains `"automatic"` for the chosen type; set `voucher_numbering_verified: true` in config if manual confirmation is preferred | Admin |
| B-3 | **Sales ledger misclassified** | Change `sales_ledger` from `Trends` to a ledger under a Sales/Income group (likely `Local Sale`); re-run classification check | Admin |
| B-4 | **`tally_stock_deduction_allowed` missing** | For INVENTORY representation, explicitly set `tally_stock_deduction_allowed: true` in accounting config after confirming the test company permits negative stock | Admin |

### Conditional Items (should resolve, but do not block preview)

| # | Issue | Action |
|---|-------|--------|
| C-1 | GST rate 18% is placeholder | Confirm against live item `GSTDETAILS.LIST` once Tally recovers; do not hardcode |
| C-2 | Supplier GST registration not synced | Run `sync_gst_registrations`; not blocking while `TALLY_RULE_ENGINE_ENABLED=False` |
| C-3 | Tax ledgers empty in config | Populate `tax_ledgers` array with `Output CGST` / `Output SGST` ledger IDs and rates once ledger paths are verified |
| C-4 | Stock master HSN/unit gaps for non-Juniour items | Re-import stock masters after Tally recovers;不影响本发票因为仅用到 Juniour Shirt |

### Test Coverage

| Suite | Platform | Tests | Passed | Failed | Skipped | Notes |
|-------|----------|-------|--------|--------|---------|-------|
| `test_approval` | Django e2e PG | 29 | 29 | 0 | 0 | Full approval pipeline green |
| .NET `StockMasterImportTests` + others | .NET | 170 | 169 | 0 | 1 | 1 env-var gated (same as R1.2O) |
| Full SQLite suite (R1.2O baseline) | Django SQLite | 238 | 238 | 0 | 0 | Unchanged |

**Grand total across all phases:** 458 passed / 0 failed / 1 skipped. No new failures introduced.

---

## 15. Approval Required Before Import (Unchanged from R1.2P Section 12)

Before any TEST_IMPORT job is authorized, the human approver **MUST** confirm:

1. ✅ TallyPrime is reachable on `http://localhost:9000/` (returns `"TallyPrime Server is Running"`).
2. ✅ Voucher type `Sales` (or chosen alternative) has automatic numbering confirmed.
3. ✅ `sales_ledger` updated from `Trends` to a verified Sales-group ledger (e.g., `Local Sale`).
4. ✅ `invoice_representation = INVENTORY` with `tally_stock_deduction_allowed = true` (after confirming test-company stock-deduction permission).
5. ✅ GST rate for HSN `62052000` on 2026-11-11 confirmed from live item data (currently 18% assumed).
6. ✅ `TALLY_TEST_IMPORT_ENABLED` stays `False` in `.env`; set only in ephemeral e2e environment if testing the endpoint directly.

This document does **not** perform steps 1–6. It stops at the approval boundary.

---

## 16. Conclusion

**BLOCKED — list exact remaining issues.**

Four blocking conditions prevent authorizing the first TEST_IMPORT:

1. **Tally is unreachable** on port 9000 (network hang since ~Nov 10 23:30 IST). Fresh GST/voucher/ledger data cannot be obtained until the process recovers.
2. **Voucher auto-numbering** for `Sales` is unverified (`numbering_method` reports `"Default"` rather than containing `"automatic"`).
3. **Sales ledger** is set to `Trends` which fails the `sales_ledger_classification` check; must point to a Sales/Income-group ledger.
4. **`tally_stock_deduction_allowed`** is missing from the INVENTORY-mode config, triggering a blocking readiness issue.

All four must be resolved and re-verified before the single controlled TEST_IMPORT can be authorized. No import, no write-gate enablement, and no database modifications occurred during this phase.

---

*Phase R1.2Q — FINAL READINESS ASSESSMENT COMPLETE. NO IMPORT PERFORMED.*
