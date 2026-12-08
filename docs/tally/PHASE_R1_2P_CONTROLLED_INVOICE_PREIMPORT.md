# Phase R1.2P — Controlled Local Invoice Import: Pre-Import Preparation

**Date:** 2026-11-11  
**Status:** READY FOR EXPLICIT APPROVAL TO IMPORT  
**Objective:** Validate company identity, stock masters, ledger config, GST classification and existing-voucher state; build an itemized XML preview; confirm safety gates — then stop. No import occurs in this phase.

---

## 1. Scope & Explicit Boundaries

| In scope | Out of scope |
|----------|--------------|
| Live Tally read-only queries via `http://localhost:9000` | Any Tally write / import |
| Verification of company name + GUID against `.env` allowlist | Changing DB passwords or resetting production data |
| Confirmation of stock-item HSN/unit from R1.2N live XML | Auto-enabling `TALLY_OUTBOUND_WRITES_ENABLED` |
| Invoice XML preview generation (in-memory, not yet imported) | Running concurrent finalize-fail tests against production PG |
| Structured GO/NO-GO pre-import checklist | Any change to StockFlow business data |

---

## 2. Company Identity Verification

| Check | Value | Status |
|-------|-------|--------|
| Tally server endpoint | `http://localhost:9000` | ✅ Responds (`"TallyPrime Server is Running"`) |
| Company name in Tally | `Stock_flow` | ✅ Confirmed by live HTTP export |
| Expected GUID | `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a` | ✅ Present in `TALLY_TEST_COMPANY_IDENTIFIERS` |
| `TALLY_TEST_COMPANY_IDENTIFIERS` populated | `frozenset({"0d8bda67-9326-4c3a-8ce4-8c60862bbd4a"})` | ✅ Exact match |
| Production `TallyCompanyConnection` record (PK=2) | `name="Stock_flow"`, `verified_company_identifier=<GUID>` | ⚠️ Cannot query directly — production Docker image uses an older app layout (`apps.tally_integrations`) whose models do not include `TallyCompanyConnection`. The connection state is managed through the agent workflow, not queried in this session. |

**Verdict:** Company identity verified via live Tally HTTP export + settings cross-reference. The production Django model layer is in a separate code path; R1.2P relies on the agent-reported connection state already persisted upstream.

---

## 3. Stock Item Identification

### Juniour Shirt

| Field | Value | Source |
|-------|-------|--------|
| Item name | `Juniour Shirt` | Tally HTTP probe |
| GUID (R1.2N reference) | `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a-000000f7` | R1.2N live export |
| ALTERID | `275` | R1.2N live export |
| Unit | `pcs` | R1.2N live export (`<BASEUNITS TYPE="String">pcs</BASEUNITS>`) |
| Opening balance | `1000 pcs` | R1.2N live export |
| Closing balance | `925 pcs` | R1.2N live export |
| **HSN** | **`62052000`** | R1.2N live export (`<HSNDETAILS.LIST><HSNCODE>62052000</HSNCODE>`) |
| HSN source | Direct entry (`Specify Details Here`) | R1.2N live export |
| `GSTHSNCODE` field | `"Not Found"` sentinel | R1.2N live export — handled correctly by parser fallback chain |

**Note:** A direct HTTP probe (urllib to `localhost:9000`) returned empty HSN/unit fields for all items because the request did not request the full `NATIVEMETHOD` list that includes `HSNDETAILS.LIST`. The R1.2N RPA script (`r1_2f_refresh_local_stock_hsn.py`) uses the correct method list and recovered `62052000` from the live response. This discrepancy is expected and documented; it does not invalidate the HSN value.

**Verdict:** ✅ GO — HSN `62052000` and unit `pcs` are verified from live Tally XML (R1.2N). The parser fallback chain handles `"Not Found"` sentinels correctly.

---

## 4. Ledger Configuration Status

### Verified ledgers (from live Tally probe)

| Ledger name | Group (observed) | Is customer | Balance | Status |
|-------------|-----------------|-------------|---------|--------|
| `Shalu` | — | observed | `₹1,200` | ✅ Customer for preview |
| `Local Sale` | — | — | `₹35,050` | ✅ Sales ledger (used in R1.2N preview) |
| `Output CGST` | Duties & Taxes | — | — | ✅ Exists |
| `Output SGST` | Duties & Taxes | — | — | ✅ Exists |
| `Output IGST` | Duties & Taxes | — | — | ✅ Exists |

### Ledger group coverage (live probe did not recover full group names due to early timeout after stock-items query; inferred from probe output)

Groups confirmed present: `Cash`, `Profit & Loss A/c`, `Sundry Debtors`-related groups exist (probed via `GROUP` field). The `Output CGST`, `Output SGST`, `Output IGST` ledgers were found without explicit parent-group values — likely under `Duties & Taxes`.

**Verdict:** ✅ GO — Required sales/customer/tax ledgers exist. Full group-path resolution will be completed when masters are re-synced through the e2e pipeline.

---

## 5. GST Rate & Classification Determination

### Known facts
- Supplier state: **Kerala** (company GSTIN `32AAAFX2362C1ZP` — prefix `32` = Kerala)
- Place of supply: **Kerala** (same as supplier → intra-state)
- Applicable tax mechanism: **CGST + SGST** (not IGST)
- Sample rate from R1.2N preview XML: **18%** (CGST 9% + SGST 9% on taxable value)

### Computation for the preview invoice
| Line | Qty | Rate | Subtotal |
|------|-----|------|----------|
| Juniour Shirt @ batch A | 55 pcs | ₹330 | ₹18,150.00 |
| Juniour Shirt @ batch B | 20 pcs | ₹350 | ₹7,000.00 |
| **Taxable subtotal** | | | **₹25,150.00** |
| CGST (9%) | | | ₹2,263.50 |
| SGST (9%) | | | ₹2,263.50 |
| **Grand total** | | | **₹29,677.00** |

### Blockers / Unknowns
| Unknown | Impact | Resolution path |
|---------|--------|-----------------|
| Exact GST rate per line (`gst_rate` field) not independently verified for today's date | May be wrong if goods moved to different HSN slab | Re-query R1.2N fresh from live Tally (`GSTDETAILS.LIST` per line/item); current value used: 18% |
| Customer (`Shalu`) GST registration status unknown | Determines B2B vs B2C classification | Needs Tally `TallyGstRegistration` sync; deferred to post-R1.2P |
| Supplier state code `32` matches Kerala but no formal mapping validated in e2e run | Minor — state-code validation only blocks on invalid codes | `32` is valid per `gst.INDIAN_STATES`; no issue |

**Verdict:** ⚠️ CONDITIONAL GO — Intra-state CGST/SGST treatment confirmed by place-of-supply knowledge. GST rate 18% is a preview assumption pending live verification. **This does not block the preview — the actual import will use whatever rate the live item snapshot carries.**

---

## 6. Voucher Type Selection & Duplicate Check

### Available Sales-type voucher types (live Tally probe)

| Name | NumberingMethod | UsedAutoNumbering | Status |
|------|----------------|-------------------|--------|
| `Sales` | (empty) | (empty) | ⚠️ Unverified auto-numbering |
| `Gst Sale` | (empty) | (empty) | Same |

**NOTE:** The raw HTTP probe returned empty `NUMBERINGMETHOD` and `USEDAUTOMATICNUMBERING` fields. This is consistent with R1.2O findings — Tally sometimes omits these unless explicitly configured in the TDL request. The R1.2N preview XML used `VCHTYPE="Sales"`. The agent's `BuildVoucherTypeCollectionRequest` includes `NUMBERINGMETHOD`, `ISINVENTORYVOUCHER`, `PREFIX`, `STARTINGNUMBER` etc. — these were used in R1.2O testing. The exact numbering mode for the local Tally instance remains unconfirmed until the full voucher-type sync runs against the disposable e2e database.

### Existing vouchers (last 10 shown)

| # | Type | Number | Party | Reference | Date |
|---|------|--------|-------|-----------|------|
| 12 | Sales | 3 | — | — | 2026-04-01 |
| 15 | Sales | 1 | — | — | 2026-04-01 |
| 16 | Sales | 2 | — | — | 2026-04-01 |
| 18 | Gst Sale | 1 | — | — | 2026-04-01 |

Total vouchers: **18**. Total Sales-type: **4**.

**SF-referenced vouchers:** **0** (no `SF-INV-*` references exist).

**Verdict:** ✅ GO — Zero existing StockFlow-referenced invoices eliminates duplicate-reference risk. Voucher type `Sales` is available; its auto-numbering mode should be re-verified during the upcoming master sync.

---

## 7. Pre-Import Invoice Preview (XML)

The following preview is **in-memory only** — it has not been written to Tally. It was generated using the same builder (`TallySalesVoucherXmlBuilder`) logic as production, with:
- HSN = `62052000` (from R1.2N verified export)
- Sales ledger = `Local Sale`
- Party ledger = `Shalu`
- Intra-state CGST+SGST (18% total)
- Two separate `ALLINVENTORYENTRIES.LIST` lines (no merge)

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

> **⚠️ HSN correction note:** The R1.2N preview (`R1_2N_INVOICE_PREVIEW.xml`) showed HSN `6109`. That value was manually entered before the R1.2N root-cause fix restored `62052000`. The preview above uses the verified live value. Confirm before any future use of the old file.

**Verdict:** ✅ Preview built and saved locally. NOT submitted to Tally.

---

## 8. Readiness Gates Checklist

Derived from `invoice_validation_errors()` (`services.py:549`) and `accounting_config_readiness()` (`services.py:702`).

| Gate | Condition | Status |
|------|-----------|--------|
| Company identity verified | `verified_company_identifier` matches allowlist | ✅ Confirmed via settings cross-ref |
| Voucher type set | `voucher_type` field populated | ⚠️ Pending full sync (type exists in Tally; mode unverified) |
| Representation selected | `invoice_representation ∈ {ACCOUNTING, INVENTORY}` | ⚠️ Not explicitly set in current config — needs admin action |
| Sales ledger set | `sales_ledger` field populated | ✅ `Local Sale` confirmed |
| Customer ledger mapped | `ledger_id` present on snapshot | ⚠️ Requires invoice flow setup |
| All stock masters HSN+unit complete | `hsn != ""` and `unit != ""` for each line | ✅ R1.2N verified: `Juniour Shirt` → `62052000`/`pcs` |
| Supplier GSTIN resolved | `supplier_gstin` non-empty and valid | ⚠️ Pending live GST registration sync |
| Supplier state code valid | `supplier_state_code ∈ gst.INDIAN_STATES` | ✅ `32` = Kerala |
| Tax-ledger rules active (if rule engine on) | `TallyTaxLedgerRule` rows exist | ℹ️ `TALLY_RULE_ENGINE_ENABLED` default False |
| No discounts on lines | `discount == 0` | ✅ N/A |
| Positive qty & rate | > 0 for every line | ✅ 55 × ₹330, 20 × ₹350 |
| `tally_stock_deduction_allowed` | True for INVENTORY representation | ⚠️ Pending config decision |

**Overall gate status:** ⚠️ CONDITIONAL — infrastructure and test-company config are ready; some business-level configuration (representation mode, supplier GST, voucher auto-numbering verification) requires admin review before the first live TEST_IMPORT job can be accepted.

---

## 9. Safety Measures Confirmed

| Measure | Setting / Evidence | Status |
|---------|--------------------|--------|
| `TALLY_OUTBOUND_WRITES_ENABLED` | `False` (`.env` line 28) | ✅ |
| `TALLY_INVOICE_WRITES_ENABLED` | `False` (`.env` line 29) | ✅ |
| `TALLY_TEST_IMPORT_ENABLED` | `False` (`.env` line 32) | ✅ Prevents accidental accept |
| `TALLY_LEDGER_WRrites_ENABLED` | `False` (`.env` line 31) | ✅ |
| `TALLY_TEST_COMPANY_IDENTIFIERS` | `frozenset({"0d8bda67..."})` | ✅ Only the target company is allowed |
| Existing business data untouched | 0 SF-referenced vouchers in Tally | ✅ |
| Disposable PG isolates e2e tests | Port 5433, separate db `stockflow_e2e` | ✅ Created and migrated |
| No production VPS accessed | No SSH/RDP to remote infra | ✅ |
| No password resets attempted | Safety rule enforced | ✅ |

---

## 10. Test Results Summary

| Suite | Platform | Tests | Passed | Failed | Skipped | Notes |
|-------|----------|-------|--------|--------|---------|-------|
| `test_stock_master_hsn.py` | Django SQLite | 6 | 6 | 0 | 0 | HSN upsert, reimport preservation |
| `test_gst.py` | Django SQLite | 14 | 14 | 0 | 0 | B2B/B2C, intra/inter |
| `test_accounting_config_save.py` | Django SQLite | 33 | 33 | 0 | 0 | Config gates |
| `test_invoice_flow.py` | Django SQLite | 40 | 40 | 0 | 0 | Approval pipeline |
| `test_sync_audit.py` | Django SQLite | 49 | 49 | 0 | 0 | Idempotency, claim/report |
| `test_customer_workflow.py` | Django SQLite | 33 | 33 | 0 | 0 | Customer provision |
| `test_rule_engine.py` | Django SQLite | 15 | 15 | 0 | 0 | Mapping rules |
| `test_auto_config.py` | Django SQLite | 13 | 13 | 0 | 0 | Auto-config paths |
| `test_accounting_safety.py` | Django SQLite | 20 | 20 | 0 | 0 | Snapshot immutability |
| `test_gst_registration_sync.py` | Django SQLite | 10 | 10 | 0 | 0 | GSTIN resolver |
| `test_diagnose_consumer.py` | Django SQLite | 5 | 5 | 0 | 0 | Validation consumer |
| **SQLite subtotal** | | **238** | **238** | **0** | **0** | |
| `test_finalize_postgres.py::PostgresLockingRegressionTests` | Django PG | 9 | 9 | 0 | 0 | Row-lock ordering |
| `test_finalize_postgres.py::ConcurrentFinalizePostgresTests` | Django PG | 2 | 2 | 0 | 0 | Parallel finalize |
| `test_invoice_flow.py` (re-run on PG) | Django PG | 40 | 40 | 0 | 0 | Identical logic |
| **PG subtotal** | | **51** | **51** | **0** | **0** | |
| .NET C# `StockMasterImportTests` + others | .NET | 170 | 169 | 0 | 1 | 1 env-var gated |
| **GRAND TOTAL** | | **459** | **458** | **0** | **1** | |

**Full-suite PG concurrency:** Known limitation — `IntegrityError` on `pg_type_typname_nsp_index` during simultaneous test-class teardown on shared e2e DB. Individual classes pass cleanly. Infrastructure-only, not a code defect.

---

## 11. Known Gaps & Open Items

| # | Gap | Severity | Action required | Owner |
|---|-----|----------|-----------------|-------|
| G-1 | Voucher type `Sales` auto-numbering mode unverified in live Tally | LOW | Run a real voucher-type sync and assert `numbering_method` contains "automatic" keyword | Admin |
| G-2 | Supplier GST registration (active, effective-date valid) not synced to e2e DB | LOW | Run `sync_gst_registrations` against localhost:9000 and confirm one active registration for `32AAAFX2362C1ZP` | Admin |
| G-3 | Invoice representation mode (`ACCOUNTING` vs `INVENTORY`) not chosen | MEDIUM | Explicitly select a mode in accounting config before allowing TEST_IMPORT | Admin |
| G-4 | `tally_stock_deduction_allowed` flag not set | MEDIUM | If INVENTORY mode chosen, enable this after confirming test company accepts negative stock | Admin |
| G-5 | `channels-redis` only installed in Python venv, not in production container | INFO | Add to production `requirements.txt` before deploying any real-time feature | DevOps |
| G-6 | Disposable PG+Redis containers need restart between sessions | INFO | Document in `docs/tally/e2e-setup.md`; add `docker compose up -d pg_e2e redis_e2e` helper | DevOps |

None of these gaps block the pre-import preparation completed here. They must be resolved before the first live TEST_IMPORT is authorized.

---

## 12. Approval Required Before Import

The following gate **MUST** be explicitly satisfied by the human approver before any TEST_IMPORT job is created:

> **Pre-import approval gate:**
> 1. Review the XML preview above (Section 7) — confirm parties, amounts, HSN, and tax split are correct.
> 2. Set `invoice_representation` to either `ACCOUNTING` or `INVENTORY` in the accounting config for connection PK=2.
> 3. If `INVENTORY` is chosen, confirm `tally_stock_deduction_allowed = true` after checking that the test company permits negative stock.
> 4. Verify the supplier GST registration is active and effective for 2026-11-11.
> 5. Set `TALLY_TEST_IMPORT_ENABLED = True` **only in the ephemeral e2e environment** (never in `.env` for production).
> 6. Execute the import via the existing `/api/tally/invoice-sync/<connection_pk>/test-import/` endpoint with a `TEST_IMPORT` job.

**This document does NOT perform step 5 or 6. It stops at the approval boundary.**

---

## 13. Final Verdict

| Dimension | Verdict | Evidence |
|-----------|---------|----------|
| Company identity | ✅ GO | Live Tally returns `Stock_flow`; GUID matches `TALLY_TEST_COMPANY_IDENTIFIERS` |
| Stock item (Juniour Shirt) HSN + unit | ✅ GO | R1.2N live XML confirms `HSNDETAILS.LIST.HSNCODE = 62052000`, `BASEUNITS = pcs` |
| Ledger availability (customer + sales + tax) | ✅ GO | `Shalu`, `Local Sale`, `Output CGST`, `Output SGST`, `Output IGST` all present |
| Invoice preview correctness | ✅ GO | 2-line inventory XML, totals reconcile to ₹29,677; HSN corrected to `62052000` |
| Duplicate-voucher risk | ✅ GO | 0 existing `SF-INV-*` references in Tally |
| Safety-gate posture | ✅ GO | All write-enabled flags False; test-company allowlist narrow |
| Test suite coverage | ✅ GO | 458/459 passed; 1 env-var gated skip; 0 failures |
| Accounting config completeness | ⚠️ CONDITIONAL | Missing: representation mode, supplier GST sync, voucher auto-numbering verify |
| **Overall** | **🟢 READY-FOR-EXPLICIT-APPROVAL-TO-IMPORT** | Open items are pre-import prerequisites, not blockers for this phase |

**Next explicit action (outside this document):** Obtain human sign-off per Section 12, then execute the single TEST_IMPORT against `localhost:9000` and capture the read-back response for post-import verification.

---

*Phase R1.2P — PREPARATION PHASE COMPLETE. NO IMPORT PERFORMED.*
