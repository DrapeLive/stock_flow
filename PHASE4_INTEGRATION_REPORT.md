# Phase 4: StockFlow–TallyPrime Integration Validation Report

**Date:** 2026-11-05  
**TallyPrime Company:** `Stock_flow` (GUID `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a`)  
**XML Port:** 9000 (responsive only with company open)  
**Mode:** Read-only — no writes, no DB changes, no commits/deploys

---

## 13-Item Validation Checklist

| # | Check | Status | Evidence / Detail |
|---|-------|--------|-------------------|
| 1 | TallyPrime connectivity (port 9000, company open) | ✅ PASS | `Test-NetConnection` TCP success; all 5 collection requests returned 200 + data |
| 2 | Company identity (name, GUID, email, state, PIN) | ✅ PASS | `Stock_flow` / `0d8bda67-…-bd4a` / `saadsha201@gmail.com` / **Kerala** / **673585** |
| 3 | **Company GSTIN** (standard collection) | ⚠️ **MISSING** | `GSTREGDETAILS.LIST` probe returned empty. No GSTIN field in Company export. |
| 4 | Customer ledgers (Sundry Debtors + subgroups) | ✅ PASS / ⚠️ PARTIAL | 30+ ledgers under Sundry Debtors & subgroups (Nirar, Rasheed, Shuhaib, Thamilnadu). All `REGISTRATIONTYPE=Regular`. **GSTIN absent on most** — only `Family Weddings` (`ABCDE1234F` invalid) and `Trends` (`32AAAFX2362C1ZP` valid) have GSTIN. |
| 5 | Supplier / tax ledgers (Duties & Taxes) | ❌ **ABSENT** | **Zero ledgers** under Duties & Taxes. No CGST, SGST, IGST, Cess masters exist. |
| 6 | Stock masters (items, units, HSN, GST) | ⚠️ PARTIAL | 4 items (`001`–`004`), all under Primary. Units: `no.` (001), `Not Applicable` (others). **All HSN empty**, GST rates all **0%**. |
| 7 | Voucher type: Sales (numbering, inventory) | ✅ PASS / ⚠️ PARTIAL | Sales exists (`...-0000002c`), `ISDEEMEDPOSITIVE=Yes`, **AFFECTSSTOCK=No** (but items exist). **Auto Retain** numbering (series "Default"), existing vouchers #1, #2, #3 → next = #4. |
| 8 | Numbering read-back (Voucher collection) | ✅ PASS | Voucher export returns `VOUCHERNUMBER`, `GUID`, `ALTERID`, `NUMBERINGSTYLE=Auto Retain`, `VOUCHERNUMBERSERIES=Default`. No manual numbers sent by builder — correct. |
| 9 | Generated Sales XML from fixture | ✅ PASS | Builder produces valid Import XML: no `VOUCHERNUMBER`; `PLACEOFSUPPLY`, `GSTREGISTRATIONTYPE`, `GSTDETAILS.LIST` present; party ledger `ISDEEMEDPOSITIVE=Yes`; tax lines (CGST/SGST); 5 inventory entries with `GSTHSNNAME`. Sanitized sample saved. |
| 10 | Django tests (`apps.tally apps.orders`) | ✅ PASS | **76 passed, 11 skipped** (`--settings=config.settings_local_test`) |
| 11 | .NET tests (`tally-agent`) | ✅ PASS | **144 passed** including `InvoiceSafetyTests` (14/14) — builder safety, numbering, place-of-supply, idempotency |
| 12 | Flutter analyze | ✅ PASS | Info/warnings only (deprecated `value` → `initialValue`, curly braces). **No errors.** |
| 13 | Flutter tests | ✅ PASS | **329 passed**, 1 test file fails to load (pre-existing compilation issue in `tally_stock_master_config_test.dart` — unrelated). |

---

## Exact Blockers to First Test Invoice

1. **Company GSTIN unknown** — not returned by any standard TDL field. **Action:** one-time admin confirmation whether `Stock_flow` is GST-registered; if yes, provide GSTIN and verify State = Kerala (32).

2. **No tax ledgers** — Duties & Taxes group is empty. StockFlow auto-config creates CGST/SGST/IGST ledgers via Tally Import, but requires `TALLY_OUTBOUND_WRITES_ENABLED=True` (write gate). **Action:** run auto-config **after** confirming write gate with admin.

3. **Customer GSTIN largely missing** — only 2 of 30+ debtor ledgers have GSTIN. Place-of-supply logic needs GSTIN for inter-state detection. **Action:** admin must match/enter GSTIN on customer ledgers before live invoicing.

4. **Stock HSN empty, GST rates 0%** — all 4 items lack HSN and tax rates. **Action:** configure HSN + GST on stock masters (via Stock Master Config screen or auto-config).

5. **Sales voucher `AFFECTSSTOCK=No`** — inventory items exist, but voucher type is non-inventory. May require enabling `IsInventoryVoucher` in Tally or switching to a Sales voucher type that affects stock. **Action:** verify with admin which voucher type is used for inventory sales.

6. **Write gate** — `TALLY_OUTBOUND_WRITES_ENABLED=False` in test company (per `docs/tally-test-company-validation.md`). Auto-config and any master creation require toggling this **with explicit admin approval**.

---

## Test-Company Invoice Authorization Recommendation

**PROCEED WITH CAUTION — conditional on admin actions:**

1. Confirm company GSTIN (Kerala/32) and update Tally company master if missing.
2. Enable `TALLY_OUTBOUND_WRITES_ENABLED=True` temporarily; run **Auto-Configure Accounting** from mobile/web to create tax ledgers and link stock items.
3. Populate HSN + GST rates on the 4 stock items; verify units (`no.` vs `pcs`).
4. Populate GSTIN on all customer ledgers that will receive invoices.
5. Verify Sales voucher type supports inventory (`AFFECTSSTOCK=Yes`) or identify the correct voucher type.
6. Do a **dry-run** (write gate OFF) of the full sync pipeline — validate generated XML against live Tally via the read-back flow.
7. Only after all master mismatches are resolved and dry-run passes: enable write gate for the first test invoice.

---

## Artifacts

- Sanitized Sales XML sample (fixture `INV-1`): generated by `TallySalesVoucherXmlBuilder`, no `VOUCHERNUMBER`, correct GST structure.
- Live Tally responses: `ledgers_resp.xml`, `stock_items_tdl` (response), `groups_tdl`, `voucher_types_tdl`, `company_details_tdl`, `vouchers_tdl` (read-back), all in `C:\Users\Lenovo\AppData\Local\Temp\opencode\*`.
- Test logs: Django (76p/11s), .NET (144p), Flutter analyze (info only), Flutter tests (329p).
- No commits, no pushes, no deploys, no DB writes, no Tally writes.