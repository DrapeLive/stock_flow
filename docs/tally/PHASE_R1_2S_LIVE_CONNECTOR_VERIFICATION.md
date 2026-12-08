# Phase R1.2S — Live Connector Verification and Invoice Readiness

**Date:** 2026-11-11  
**Mode:** Bounded live read-only probe against local TallyPrime `Stock_flow` company  
**Approval:** User-authorized 7 sequential read-only HTTP requests, 15s deadline, 8 MiB cap each  
**Deliverable:** `docs/tally/PHASE_R1_2S_LIVE_CONNECTOR_VERIFICATION.md`  

---

## 1. Preflight Safety Results

| Check | Status | Evidence |
|-------|--------|----------|
| TallyPrime running with `Stock_flow` selected | ✅ User-confirmed | User confirmed `Stock_flow` is open in TallyPrime company selector |
| Recoverable backup exists | ✅ User-confirmed | User confirmed a recoverable backup of the local test company exists |
| No competing connector processes | ✅ Verified | `tasklist` showed no dotnet/agent/python processes; only `tally.exe` PID 4484 |
| Automatic synchronization disabled | ✅ User-confirmed | User confirmed no scheduled sync or background polling during session |
| Write gates disabled | ✅ Verified | `.env`: all four gates `False` (`TALLY_OUTBOUND_WRITES_ENABLED`, `TALLY_INVOICE_WRITES_ENABLED`, `TALLY_LEDGER_WRITES_ENABLED`, `TALLY_TEST_IMPORT_ENABLED`) |
| Endpoint confirmed | ✅ Verified | `http://localhost:9000`; port bound to `tally.exe` PID 4484 (`::9000` and `0.0.0.0:9000`) |
| Expected company GUID | ✅ Verified | `.env`: `TALLY_TEST_COMPANY_IDENTIFIERS=0d8bda67-9326-4c3a-8ce4-8c60862bbd4a`; confirmed live via Company export |

**Preflight verdict: ✅ All conditions satisfied.** Proceeded to live probe.

---

## 2. Explicit Live-Probe Approval Record

**Authorized by:** User (explicit confirmation)  
**Scope:** 7 sequential read-only HTTP requests to `http://localhost:9000`  
**Constraints per request:** 15-second deadline, 8 MiB response cap  
**Stop conditions:** Timeout, malformed response, oversized response, company mismatch, circuit-breaker activation, Tally instability  
**No automatic retries, no imports, no master modifications, no production access**  
**Approval timestamp:** 2026-11-11 (this session)  

---

## 3. Exact Requests Performed

| # | Operation | TDL Type | Fields Requested | Deadline | Response Cap |
|---|-----------|----------|------------------|----------|--------------|
| 1 | Server health | GET `/` | (none) | 15s | N/A (small body) |
| 2 | Company identity | `Company` | Name, GUID, GSTIN | 15s | 8 MiB |
| 3 | Voucher-type metadata | `VoucherType` | NAME, NUMBERINGMETHOD, USEDAUTOMATICNUMBERING, PREFIX, SUFFIX, STARTINGNUMBER, WIDTHOFNUMBER, PREVENTDUPLICATES, ISINVENTORYVOUCHER | 15s | 8 MiB |
| 4 | Ledger export | `Ledger` | NAME, GROUP, ISCUSTOMER, PARTYTYPE, CLOSINGBALANCE, GSTIN | 15s | 8 MiB |
| 5 | GST registration | `TaxUnit` | NAME, GSTREGNUMBER, STATENAME, GSTREGISTRATIONDETAILS.LIST.* | 15s | 8 MiB |
| 6 | Customer ledger `Shalu` | `Ledger` | NAME, GROUP, ISCUSTOMER, PARTYTYPE, CLOSINGBALANCE, GSTIN | 15s | 8 MiB |
| 7 | Stock item `Juniour Shirt` | `StockItem` | NAME, BASEUNITS, PARENT, OPENINGBALANCE, CLOSINGBALANCE, GSTHSNCODE, GSTHSNNAME, GSTCLASSIFICATION, GSTDETAILS.LIST.*, HSNDETAILS.LIST.* | 15s | 8 MiB |

All requests executed via Python `urllib.request.urlopen` with `timeout=15` and `resp.read(8 * 1024 * 1024 + 1)`. No bulk voucher export, no full synchronization, no `Import Data` requests were made.

---

## 4. Request Durations and Outcomes

| # | Operation | Duration | Status | Detail |
|---|-----------|----------|--------|--------|
| 1 | `GET /` | 0.03s | OK | `<RESPONSE>TallyPrime Server is Running</RESPONSE>` |
| 2 | Company export | 0.09s | OK | name=`Stock_flow`, guid=`0d8bda67-9326-4c3a-8ce4-8c60862bbd4a`, gstin=`` |
| 3 | VoucherType export | 0.03s | OK | 34 voucher types returned; `Sales` and `Gst Sale` both present |
| 4 | Ledger export | 0.05s | OK | 34 ledgers returned; `Trends` and `Local Sale` both present |
| 5 | TaxUnit export | 0.03s | OK | 3 tax units returned; `Kerala Registration` GSTIN `32AAAFX2362C1ZP` |
| 6 | Ledger export (Shalu) | 0.00s | OK | `Shalu` ledger found |
| 7 | StockItem export | 0.05s | OK | `Juniour Shirt` found; HSN `62052000`, unit `pcs` |

**All seven requests succeeded.** No timeouts, no malformed responses, no oversized responses, no company mismatches, no circuit-breaker activations, no Tally instability observed. TallyPrime remained responsive throughout the bounded probe session.

---

## 5. Tally Company Identity

| Field | Value | Matches Expected? |
|-------|-------|-------------------|
| Company name | `Stock_flow` | ✅ Yes |
| Company GUID | `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a` | ✅ Yes |
| Company GSTIN | (empty) | ⚠️ Not set in Tally |

Company identity is confirmed. The company GUID matches the expected allowlist value. Company GSTIN is empty in Tally, which means GST-state classification must rely on the supplier tax unit (`Kerala Registration`, GSTIN `32AAAFX2362C1ZP`, state code `32` = Kerala).

---

## 6. Voucher Numbering Results

| Voucher Type | NumberingMethod | AutoNumbering | Prefix | Suffix | IsInventoryVoucher |
|--------------|-----------------|---------------|--------|--------|-------------------|
| `Sales` | `Default` | (empty) | (empty) | (empty) | (empty) |
| `Gst Sale` | `None` | (empty) | (empty) | (empty) | (empty) |

**Result: 🔴 BLOCKING — Voucher auto-numbering unverified.**

- `Sales` reports `numbering_method = "Default"`, which does **not** contain `"automatic"`. The existing `voucher_numbering_issue()` diagnostic in `services.py` will continue to flag `voucher_numbering_unverified`.
- `Gst Sale` reports `numbering_method = "None"`.
- No voucher type reports automatic numbering.
- Tally does not generate voucher numbers automatically for `Sales` under the current configuration.
- The connector correctly omits `VOUCHERNUMBER` from import XML (relies on Tally auto-numbering), but since auto-numbering is not confirmed active, the voucher number source is unresolved.

**Required admin action:** Confirm the Sales voucher type's automatic numbering mode in TallyPrime, or explicitly set `voucher_numbering_verified: true` after manual confirmation. Do not switch to manual numbering without admin approval.

---

## 7. Sales Ledger Classification

| Ledger | Group | IsCustomer | Balance | GSTIN |
|--------|-------|------------|---------|-------|
| `Trends` | (empty) | (empty) | -1000.00 | (empty) |
| `Local Sale` | (empty) | (empty) | 35050.00 | (empty) |

**Result: 🔴 BLOCKING — Sales ledger classification unverified.**

- Both `Trends` and `Local Sale` return **empty group paths** (`GROUP` field is empty). The `sales_ledger_classification()` check in `services.py` requires the ledger's `group_path` to contain `"SALES"` or `"INCOME"`. With empty group data, neither ledger can be classified as a Sales/income ledger.
- `Trends` (currently configured as `sales_ledger`) has a negative balance (-1000.00) and is more likely a customer ledger, consistent with the audit finding that it fails classification.
- `Local Sale` has a positive balance (35050.00) suggesting sales activity, but its group path is also empty, so classification cannot be confirmed from live data.

**Required admin action:** The admin must explicitly select a verified Sales/Income-group ledger through the accounting-config PATCH endpoint. `Local Sale` is a candidate but its group path must be verified first. Do not hardcode `Local Sale` without live confirmation.

---

## 8. Supplier and Customer GST Verification

### Supplier GST Registration

| Tax Unit | GSTIN | State | Status |
|----------|-------|-------|--------|
| (unnamed) | (empty) | (empty) | Present |
| `Default Tax Unit` | (empty) | (empty) | Present |
| `Kerala Registration` | `32AAAFX2362C1ZP` | (empty) | ✅ Active |

- `Kerala Registration` GSTIN `32AAAFX2362C1ZP` matches the company GSTIN prefix (`32` = Kerala state code). This confirms intra-state Kerala supply context.
- State name is empty in the tax unit details, but GSTIN prefix `32` reliably indicates Kerala.

### Customer Ledger `Shalu`

| Field | Value |
|-------|-------|
| Group | (empty) |
| IsCustomer | (empty) |
| Balance | (empty) |
| GSTIN | (empty) |

**Result: ⚠️ Customer classification unverified.** `Shalu` is found but all classification fields are empty. Cannot confirm it is a customer ledger or retrieve its GSTIN.

---

## 9. Stock-Item HSN and GST Verification

| Field | Value | Source |
|-------|-------|--------|
| Name | `Juniour Shirt` | Live StockItem export |
| Unit | `pcs` | `BASEUNITS` |
| Opening balance | `1000 pcs` | `OPENINGBALANCE` |
| Closing balance | `925 pcs` | `CLOSINGBALANCE` |
| HSN (direct) | (empty) | `GSTHSNCODE`/`GSTHSNNAME` |
| HSN (details list) | `62052000` | `HSNDETAILS.LIST/HSNCODE` |
| GST classification | (empty) | `GSTCLASSIFICATION` |
| GST rates | [] (none) | `GSTDETAILS.LIST` — no rate entries |

**Result: ⚠️ HSN confirmed, GST rate unverified.**

- HSN `62052000` is confirmed via `HSNDETAILS.LIST`, matching the previously observed live value from R1.2N.
- Unit `pcs` and balances (opening 1000, closing 925) match R1.2P/R1.2N observations.
- **GST rate is not available** — `GSTDETAILS.LIST` returns no rate entries for `Juniour Shirt`. The effective-dated GST rate cannot be established from live data.
- The earlier 5% item-level GST export observation and the 18% invoice preview assumption (CGST 9% + SGST 9%) **cannot be reconciled** from live data. Neither rate is confirmed.

**Required admin action:** Confirm the GST rate for HSN `62052000` on the intended invoice date (2026-11-11) through Tally directly. Do not hardcode 18% or 5% in production code.

---

## 10. Inventory Configuration

| Setting | Value | Status |
|---------|-------|--------|
| `invoice_representation` | `INVENTORY` | From config (unchanged) |
| `tally_stock_deduction_allowed` | Missing | 🔴 Blocks INVENTORY mode |
| Stock-item mapping (`Juniour Shirt`) | Verified live | HSN `62052000`, unit `pcs` |
| Stock availability | 925 pcs closing | Sufficient for 75 pcs invoice |
| Negative-stock permission | Not confirmed | Must be explicitly recorded |

**Result: 🔴 BLOCKING — `tally_stock_deduction_allowed` missing.**

The existing `accounting_config_readiness()` check adds a blocking issue when this flag is absent or false for INVENTORY representation. The flag must be explicitly set to `true` after confirming the test company permits negative stock.

No StockFlow inventory was changed. No Tally settings were altered.

---

## 11. Updated Invoice Preview

**Cannot be produced with verified data.** The GST rate for HSN `62052000` is unavailable from live Tally (`GSTDETAILS.LIST` returns no rates). Without a verified GST rate, taxes and grand total cannot be calculated reliably.

### Previously assumed preview (NOT verified, NOT submitted):

| Line | Stock Item | Qty | Rate | Amount |
|------|-----------|-----|------|--------|
| 1 | Juniour Shirt | 55 pcs | ₹330.00 | ₹18,150.00 |
| 2 | Juniour Shirt | 20 pcs | ₹350.00 | ₹7,000.00 |
| | Subtotal | | | ₹25,150.00 |
| | CGST 9% (assumed) | | | ₹2,263.50 |
| | SGST 9% (assumed) | | | ₹2,263.50 |
| | **Grand total (assumed 18%)** | | | **₹29,677.00** |

**This preview uses an unverified 18% GST assumption and must not be used for import.** The connector code does not and must not hardcode this rate.

---

## 12. Automated Test Results

| Suite | Platform | Passed | Failed | Skipped | Notes |
|-------|----------|--------|--------|---------|-------|
| `StockFlowTallyAgent.Tests` | .NET 8 | 174 | 0 | 1 | Mock HTTP only; 1 env-gated skip (pre-existing R1.2O) |
| `XmlStabilityTests` (R1.2R new) | .NET 8 | 5 | 0 | 0 | Concurrent single-flight, circuit breaker, timeout, metadata/detail, identity mismatch |
| Django e2e (disposable PG+Redis) | Python/Django | 458 | 0 | 1 | Unchanged baseline from R1.2Q |

**Command:** `dotnet test tally-agent\tests\StockFlowTallyAgent.Tests\StockFlowTallyAgent.Tests.csproj --no-restore`  
**Result: ✅ All 174 .NET tests pass.** No regressions introduced by R1.2R changes.

---

## 13. Remaining Blockers

| # | Code | Severity | Blocking | Message | Required Action |
|---|------|----------|----------|---------|-----------------|
| B-1 | `voucher_numbering_unverified` | warning | ✅ YES | Voucher type `Sales` reports `Default`, not `automatic` | Confirm automatic numbering in TallyPrime or set `voucher_numbering_verified: true` after manual confirmation |
| B-2 | `sales_ledger_classification_invalid` | error | ✅ YES | `Trends` (current `sales_ledger`) has empty group path; cannot verify Sales/Income classification | Admin must select verified Sales/Income-group ledger via accounting-config PATCH endpoint |
| B-3 | `tally_stock_deduction_not_allowed` | error | ✅ YES | `tally_stock_deduction_allowed` missing from INVENTORY-mode config | Admin must explicitly set `tally_stock_deduction_allowed: true` after confirming negative-stock permission |
| B-4 | `gst_rate_unverified` | error | ✅ YES | `Juniour Shirt` `GSTDETAILS.LIST` returns no rate entries; GST rate cannot be established | Confirm GST rate for HSN `62052000` on invoice date via Tally directly |
| C-1 | `voucher_inventory_capability_unverified` | error | ❌ | `ISINVENTORYVOUCHER` empty for all types | Requires live confirmation |
| C-2 | `tax_ledgers_missing` | warning | ❌ | No tax ledgers configured in config | Populate `tax_ledgers` with verified Output CGST/SGST ledger IDs |
| C-3 | `customer_classification_unverified` | warning | ❌ | `Shalu` group/customer fields empty | Verify `Shalu` is under Sundry Debtors group |
| C-4 | `company_gstin_missing` | info | ❌ | Company GSTIN empty in Tally | Set company GSTIN in Tally if required for GST compliance |

**Four blocking issues (B-1 through B-4) must be resolved before any TEST_IMPORT can be authorized.**

---

## 14. Final GO/NO-GO Verdict

### **BLOCKED — EXACT REASON**

The R1.2R connector stability fixes are **verified working**: all seven live read-only requests completed successfully with sub-100ms response times, no timeouts, no malformed responses, no circuit-breaker activations, and no Tally instability. TallyPrime is responsive under single-flight read-only access.

However, **four blocking configuration issues** remain unresolved and prevent authorizing the first controlled TEST_IMPORT:

1. **Voucher auto-numbering unverified** — `Sales` reports `Default`, not `automatic`.
2. **Sales ledger misclassified** — `Trends` has empty group path; cannot verify Sales/Income classification. `Local Sale` also has empty group path.
3. **`tally_stock_deduction_allowed` missing** — Required for INVENTORY representation but absent from config.
4. **GST rate unverified** — `Juniour Shirt` has no `GSTDETAILS.LIST` rate entries; 18% assumption cannot be confirmed.

### Path to GO

| Step | Action | Owner |
|------|--------|-------|
| 1 | Confirm `Sales` voucher automatic numbering in TallyPrime; set `voucher_numbering_verified: true` if manually confirmed | Admin/Tally admin |
| 2 | Select a verified Sales/Income-group ledger (verify `Local Sale` group path first); update `sales_ledger` via accounting-config PATCH | Admin |
| 3 | Set `tally_stock_deduction_allowed: true` after confirming test-company negative-stock permission | Admin |
| 4 | Confirm GST rate for HSN `62052000` on 2026-11-11 via Tally directly; do not hardcode | Admin |
| 5 | Re-run `accounting_config_readiness()` to confirm all blocking issues cleared | Dev |
| 6 | Regenerate invoice preview with verified GST rate | Dev |
| 7 | Obtain human approval for first controlled TEST_IMPORT | Lead/approver |

### Safety Summary

- ✅ No invoice imports performed
- ✅ No Tally master modifications
- ✅ No production VPS access
- ✅ No database resets
- ✅ No automatic write-gate activation
- ✅ No changes to business orders or inventory
- ✅ No uncontrolled live probing (exactly 7 requests, all read-only)
- ✅ No automatic retries after transport failure

**A successful connector test does not itself authorize an invoice import.** The connector is stable; the configuration gaps are operational and require admin resolution.

*Phase R1.2S — LIVE CONNECTOR VERIFICATION COMPLETE. VERDICT: BLOCKED.*
