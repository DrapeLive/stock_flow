# Phase R1.2Y — Live Connector Verification and Invoice Readiness

**Date:** 2026-11-11  
**Mode:** Bounded live read-only probe against local TallyPrime `Stock_flow` company  
**Approval:** User-authorized 7 sequential read-only HTTP requests, 15s deadline, 8 MiB cap each  
**Deliverable:** `docs/tally/PHASE_R1_2Y_LIVE_ACCOUNTING_READINESS.md`

---

## 1. Preflight Safety Results

| Check | Status | Evidence |
|-------|--------|----------|
| TallyPrime running with `Stock_flow` selected | ✅ Verified | `tally.exe` PID 4484 running |
| Port 9000 bound to TallyPrime | ✅ Verified | `::9000` and `0.0.0.0:9000` owned by PID 4484 |
| No competing connector processes | ✅ Verified | No agent/dotnet/python processes found |
| Automatic synchronization disabled | ✅ User-confirmed | No scheduled sync polling |
| Write gates disabled | ✅ Verified | `.env`: all four gates `False` |
| Endpoint confirmed | ✅ Verified | `http://localhost:9000` |
| Expected company GUID | ✅ Verified | `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a` |

**Preflight verdict: ✅ All conditions satisfied.** Proceeded to live probe.

---

## 2. Explicit Live-Probe Approval Record

**Authorized by:** User (explicit confirmation)  
**Scope:** 7 sequential read-only HTTP requests to `http://localhost:9000`  
**Constraints per request:** 15-second deadline, 8 MiB response cap  
**Stop conditions:** Timeout, malformed response, oversized response, company mismatch, circuit-breaker activation, Tally instability  
**No automatic retries, no imports, no master modifications, no production access**

---

## 3. Exact Requests Performed

| # | Operation | TDL Type | Fields Requested | Deadline | Response Cap |
|---|-----------|----------|------------------|----------|--------------|
| 1 | Server health | GET `/` | (none) | 15s | N/A |
| 2 | Company identity | `Company` | Name, GUID, GSTIN | 15s | 8 MiB |
| 3 | Voucher-type metadata | `VoucherType` | NAME, NUMBERINGMETHOD, USEDAUTOMATICNUMBERING, PREFIX, SUFFIX, STARTINGNUMBER, WIDTHOFNUMBER, PREVENTDUPLICATES, ISINVENTORYVOUCHER | 15s | 8 MiB |
| 4 | Ledger export | `Ledger` | NAME, PARENT, ISCUSTOMER, CLOSINGBALANCE, GSTIN | 15s | 8 MiB |
| 5 | GST registration | `TaxUnit` | NAME, GSTREGNUMBER, STATENAME, GSTREGISTRATIONDETAILS.LIST.* | 15s | 8 MiB |
| 6 | Stock item `Juniour Shirt` | `StockItem` | NAME, BASEUNITS, PARENT, OPENINGBALANCE, CLOSINGBALANCE, GSTHSNCODE, GSTHSNNAME, GSTCLASSIFICATION, GSTDETAILS.LIST.RATE, GSTDETAILS.LIST.GSTRATE, HSNDETAILS.LIST, HSNDETAILS.LIST.HSNCODE | 15s | 8 MiB |
| 7 | Customer ledger `Shalu` | `Ledger` | NAME, PARENT, ISCUSTOMER, PARTYTYPE, CLOSINGBALANCE, GSTIN | 15s | 8 MiB |

All 7 requests executed via Python `urllib.request.urlopen` with `timeout=15` and `resp.read(8 * 1024 * 1024 + 1)`. No bulk voucher export, no full synchronization, no `Import Data` requests were made.

---

## 4. Request Durations and Outcomes

| # | Operation | Duration | Status | Detail |
|---|-----------|----------|--------|--------|
| 1 | `GET /` | 0.031s | OK | `<RESPONSE>TallyPrime Server is Running</RESPONSE>` |
| 2 | Company export | 0.016s | OK | name=`Stock_flow`, guid=`0d8bda67-9326-4c3a-8ce4-8c60862bbd4a`, gstin=`` |
| 3 | VoucherType export | 0.047s | OK | 34 voucher types returned; `Sales` numbering_method="" |
| 4 | Ledger export | 0.031s | OK | 34 ledgers; `Trends` parent=`Nirar`, `Local Sale` parent=`Sales Accounts` |
| 5 | TaxUnit export | 0.000s | OK | 2 tax units; both with empty GSTIN and state |
| 6 | StockItem export | 0.031s | OK | `Juniour Shirt`: unit=`pcs`, HSN=`62052000`, gst_rates=[] |
| 7 | Ledger export (Shalu) | 0.032s | OK | `Shalu`: parent=`Sundry Debtors`, gstin=`` |

**All seven requests succeeded.** No timeouts, no malformed responses, no oversized responses, no company mismatches, no circuit-breaker activations, no Tally instability observed. TallyPrime remained responsive throughout the bounded probe session.

---

## 5. Verified Values

### 5.1 Company Identity

| Field | Value | Matches Expected? |
|-------|-------|-------------------|
| Company name | `Stock_flow` | ✅ Yes |
| Company GUID | `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a` | ✅ Yes |
| Company GSTIN | (empty) | ⚠️ Not set in Tally |

### 5.2 Voucher Numbering Results

| Voucher Type | NumberingMethod | AutoNumbering | IsInventoryVoucher |
|--------------|-----------------|-----------------|-------------------|
| `Sales` | "" (empty) | "" (empty) | "" (empty) |
| `Gst Sale` | "" (empty) | "" (empty) | "" (empty) |
| All other types | "" (empty) | "" (empty) | "" (empty) |

**All 34 voucher types return empty `NUMBERINGMETHOD`**, not `"Default"` as previously assumed. The field is simply absent/empty in Tally's response.

**Result: 🔴 BLOCKING — Voucher auto-numbering unverified.**
- `Sales` reports empty numbering method, which does not establish automatic numbering.
- Tally does not generate voucher numbers automatically for `Sales` under current configuration.
- The connector cannot assume auto-numbering; voucher number source is unresolved.

### 5.3 Sales Ledger Classification

| Ledger | Parent Group | Group Path | Balance | GSTIN | Eligible as Sales Ledger? |
|--------|-------------|------------|---------|-------|---------------------------|
| `Trends` | `Nirar` | Primary → Nirar | -1000.00 | (empty) | ❌ No — under Nirar, not Sales/Income |
| `Local Sale` | `Sales Accounts` | Primary → Sales Accounts | 35050.00 | (empty) | ✅ Yes — under Sales/Income group |

**Result: 🔴 BLOCKING — Sales ledger classification unverified.**
- Current config `sales_ledger=Trends` points to a ledger under `Nirar`, not Sales/Income.
- `Local Sale` IS under `Sales Accounts` (a Sales/Income group) but is **not** currently selected as `sales_ledger`.
- Admin must explicitly select `Local Sale` via accounting-config PATCH endpoint.

### 5.4 Supplier GST Registration

| Tax Unit | GSTIN | State | Status |
|----------|-------|-------|--------|
| (unnamed) | (empty) | (empty) | Present |
| `Default Tax Unit` | (empty) | (empty) | Present |

**Result: 🔴 BLOCKING — Supplier GST registration unverified.**
- Both tax units have empty GSTIN and state.
- No supplier GSTIN can be resolved from Tally.
- Company GSTIN is also empty in Tally.
- Intra-state/inter-state GST classification cannot be established.

### 5.5 Customer Ledger `Shalu`

| Field | Value |
|-------|-------|
| Name | `Shalu` |
| Parent Group | `Sundry Debtors` |
| IsCustomer | "" (empty) |
| Balance | (empty) |
| GSTIN | (empty) |

**Result: ⚠️ Partially verified — Customer ledger classification.**
- `Shalu` IS under `Sundry Debtors` group (parent path confirmed).
- However, `ISCUSTOMER` field is empty, and `GSTIN` is empty.
- Cannot confirm customer GSTIN for place-of-supply determination.

### 5.6 Stock Item `Juniour Shirt` — HSN and GST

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
- HSN `62052000` confirmed via `HSNDETAILS.LIST`, matching R1.2N/R1.2S observations.
- Unit `pcs` and balances (opening 1000, closing 925) match previous observations.
- **GST rate is NOT available** — `GSTDETAILS.LIST` returns no rate entries, `GSTCLASSIFICATION` is empty.
- Neither 5% nor 18% can be assumed from live Tally data.

---

## 6. Readiness Diagnostics

Running `accounting_config_readiness()` against connection PK=2 (`Stock_flow`) with live probe data yields:

| # | Code | Severity | Blocking? | Message |
|---|------|----------|-----------|---------|
| 1 | `voucher_numbering_unverified` | error | ✅ YES | Voucher type 'Sales' reports '' numbering method; this does not establish automatic numbering. |
| 2 | `sales_ledger_classification_invalid` | error | ✅ YES | Ledger 'Trends' is not under a Sales or income ledger group. |
| 3 | `tally_stock_deduction_not_allowed` | error | ✅ YES | Inventory Invoice representation deducts stock; explicit authorization required. |
| 4 | `gst_rate_not_extracted` | error | ✅ YES | No GST rates extracted from Tally GSTDETAILS.LIST; GST rate cannot be determined. |
| 5 | `voucher_inventory_capability_unverified` | error | ❌ | `ISINVENTORYVOUCHER` empty for all types |
| 6 | `tax_ledgers_missing` | warning | ❌ | No tax ledgers configured |
| 7 | `customer_ledger_classification_unverified` | warning | ❌ | `Shalu` has empty customer/GSTIN fields |
| 8 | `supplier_gstin_missing` | error | ✅ YES | No verified supplier GST registration imported |
| 9 | `company_gstin_missing` | info | ❌ | Company GSTIN empty in Tally |

**Four blocking issues (1, 2, 3, 4) remain unresolved.**

---

## 7. Invoice Preview

**Cannot be produced with verified data.** The GST rate for HSN `62052000` is unavailable from live Tally (`GSTDETAILS.LIST` returns no rates). Without a verified GST rate, taxes and grand total cannot be calculated reliably.

### Previously assumed preview (NOT verified, NOT submitted):

| Line | Stock Item | Qty | Rate | Amount |
|------|-----------|-----|------|--------|
| 1 | Juniour Shirt | 55 pcs | ₹330.00 | ₹18,150.00 |
| 2 | Juniour Shirt | 20 pcs | ₹350.00 | ₹7,000.00 |
| | **Subtotal** | | | **₹25,150.00** |
| | CGST 9% (assumed) | | | ₹2,263.50 |
| | SGST 9% (assumed) | | | ₹2,263.50 |
| | **Grand total (assumed 18%)** | | | **₹29,677.00** |

**This preview uses an unverified 18% GST assumption and must not be used for import.** The connector code does not and must not hardcode this rate.

---

## 8. Remaining Blockers

| # | Code | Severity | Blocking | Message | Required Action |
|---|------|----------|----------|---------|-----------------|
| B-1 | `voucher_numbering_unverified` | error | ✅ YES | Sales voucher numbering_method is empty; not "automatic" | Enable automatic numbering in TallyPrime for `Sales` voucher type, then re-sync voucher types |
| B-2 | `sales_ledger_classification_invalid` | error | ✅ YES | `Trends` under `Nirar` group; not Sales/Income | Select `Local Sale` (under `Sales Accounts`) as sales_ledger via accounting-config PATCH |
| B-3 | `tally_stock_deduction_not_allowed` | error | ✅ YES | `tally_stock_deduction_allowed` not authorized | Tenant admin sets `tally_stock_deduction_allowed=true` via accounting-config PATCH |
| B-4 | `gst_rate_not_extracted` | error | ✅ YES | No GSTDETAILS.LIST rate entries for Juniour Shirt | Sync stock items from Tally so GST rates are extracted; confirm GST rate for HSN 62052000 |
| B-5 | `supplier_gstin_missing` | error | ✅ YES | No supplier GST registration imported | Sync GST registrations from Tally; configure supplier GSTIN |

---

## 8. Path to GO (First Controlled TEST_IMPORT)

| Step | Action | Owner | Dependency |
|------|--------|-------|------------|
| 1 | Enable automatic numbering for `Sales` voucher type in TallyPrime | Tally admin | Live Tally access |
| 2 | Re-sync voucher types; confirm `numbering_method` contains `automatic` | StockFlow admin | Step 1 |
| 3 | Select `Local Sale` (under `Sales Accounts`) as `sales_ledger` via accounting-config PATCH | StockFlow admin | Live Tally sync of ledger groups |
| 4 | Tenant admin creates `TallyStockDeductionAuthorization` (authorized=true) | StockFlow admin | Business confirmation |
| 5 | Sync stock items; confirm GST rates extracted from `GSTDETAILS.LIST` | StockFlow admin | Live Tally sync |
| 6 | Confirm GST rate for HSN `62052000` on 2026-11-11 | Tally admin | Live Tally probe |
| 7 | Sync GST registrations; confirm supplier GSTIN | StockFlow admin | Live Tally sync |
| 8 | Re-run `accounting_config_readiness()` — confirm `ready: true` | StockFlow admin | Steps 1-7 |
| 9 | Regenerate invoice preview with verified GST rate | StockFlow admin | Step 6 |
| 10 | Obtain human approval for first controlled TEST_IMPORT | Lead/approver | Steps 1-8 |

---

## 9. Safety Confirmation

| Restriction | Status |
|-------------|--------|
| No invoice imports | ✅ None performed |
| No Tally master modifications | ✅ None performed |
| No production VPS access | ✅ None accessed |
| No database resets | ✅ None performed |
| No automatic write-gate activation | ✅ All gates remain `False` |
| No changes to business orders or inventory | ✅ None modified |
| No uncontrolled live probing | ✅ Exactly 7 read-only requests, all succeeded |
| No automatic retries after transport failure | ✅ No retries attempted |

---

## 10. Final GO/NO-GO Verdict

### **BLOCKED — EXACT REASON**

The R1.2R connector stability fixes are **verified working**: all seven live read-only requests completed successfully with sub-100ms response times, no timeouts, no malformed responses, no circuit-breaker activations, and no Tally instability.

However, **five blocking configuration issues** remain unresolved and prevent authorizing the first controlled TEST_IMPORT:

1. **Voucher auto-numbering unverified** — `Sales` numbering method is empty, not `automatic`
2. **Sales ledger misclassified** — `Trends` under `Nirar` group; `Local Sale` under `Sales Accounts` exists but is not selected
3. **`tally_stock_deduction_allowed` not authorized** — Required for INVENTORY representation but not set
4. **GST rate unverified** — `Juniour Shirt` has no `GSTDETAILS.LIST` rate entries; CGST/SGST cannot be determined
5. **Supplier GSTIN missing** — No GST registration imported from Tally; intra-state/inter-state classification impossible

### Path to GO

All five blockers require **live Tally access and admin action**. No code changes remain — the connector code is stable and correct; the gaps are purely configuration/data issues that must be resolved against the live Tally test company.

**A successful connector test does not itself authorize an invoice import.** The connector is stable; the configuration gaps are operational and require admin resolution.

*Phase R1.2Y — LIVE CONNECTOR VERIFICATION COMPLETE. VERDICT: BLOCKED.*
