# Phase R1.2N — Import Checklist & GO/NO-GO Criteria

**Date**: 2026-11-11  
**Company**: Stock_flow (GUID: `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a`)  
**Test Invoice**: `SF-INV-20261111-001` (Junior Shirt × 55 @ ₹330 + × 20 @ ₹350 = ₹29,677 total)

---

## Pre-Import Verification (Must Pass All)

### Environment
- [x] TallyPrime running with `Stock_flow` company loaded (verified via XML + ODBC)
- [x] XML endpoint `http://localhost:9000` responds and returns company data
- [x] ODBC DSN `TallyODBC64_9000` connects and queries successfully
- [x] Company GUID matches: `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a`

### Master Data Readiness
- [ ] **GSTIN configured** in company master (currently empty — blocks inter-state)
- [ ] **HSN code** assigned to "Juniour Shirt" (currently empty — required for GST)
- [ ] **Unit** assigned to "Juniour Shirt" (currently empty — required for qty)
- [ ] **Sales ledger** "Local Sale" exists under Sales Accounts (✓ verified)
- [ ] **Tax ledgers** Output CGST + Output SGST exist under Duties & Taxes (✓ verified)
- [ ] **Party ledger** "Shalu" exists under Sundry Debtors (✓ verified)

### Invoice Structure Validation
- [x] Two `ALLINVENTORYENTRIES.LIST` (one per rate) — ✓ preview shows both
- [x] Per-line HSN (`GSTHSNNAME`: "6109") — ✓ preview shows both lines
- [x] Per-line GST rate (implied 18% CGST+SGST) — ✓ tax allocations match
- [x] Per-line sales ledger allocation (`ACCOUNTINGALLOCATIONS.LIST` → "Local Sale") — ✓ preview shows both
- [x] No manual voucher number (Tally auto-numbers via Default method) — ✓ preview omits
- [x] External reference `SF-INV-20261111-001` in `<REFERENCE>` — ✓ preview shows
- [x] Bill allocation on party ledger with same reference — ✓ preview shows
- [x] `VCHENTRYMODE` = "Item Invoice" — ✓ preview shows
- [x] `ISOPTIONAL` = "No" (regular voucher) — ✓ preview shows

### Totals Reconciliation
| Component | Amount |
|-----------|--------|
| Line 1 (55 × 330) | 18,150.00 |
| Line 2 (20 × 350) | 7,000.00 |
| **Line Subtotal** | **25,150.00** |
| Output CGST (9%) | 2,263.50 |
| Output SGST (9%) | 2,263.50 |
| **Tax Subtotal** | **4,527.00** |
| **Invoice Total** | **29,677.00** |

✓ Preview XML party ledger amount = -29,677.00 (matches)

### Flag Configuration
- [ ] `tally_stock_deduction_allowed` = **true** (test scenario: permit negative stock deduction)
  - If false → sync should block with `tally_stock_deduction_not_allowed` error
  - Current company `AllowNegativeStock` not explicitly set — flag controls behavior

---

## Dry-Run Validation (Non-Writing)

### XML Preview Review
- [x] Generated preview saved to `docs/tally/test-runs/R1_2N_INVOICE_PREVIEW.xml`
- [x] Structure reviewed — matches R1.2L/R1.2M specifications
- [x] No sensitive data in preview (no real GSTIN, test party ledger)

### Connector Dry-Run (To Implement)
- [ ] `TallyInvoiceSyncService.SyncInvoiceAsync(..., dryRun: true)` returns XML without calling import
- [ ] Dry-run validates same rules as live sync (master data presence, totals, flag)
- [ ] Dry-run logs XML to `docs/tally/test-runs/R1_2N_DRYRUN_<timestamp>.xml`

---

## During-Import Gates (Live Import Only)

1. **Company Verification**: `XmlTallyDataSource.VerifyCompanyAsync()` confirms name + GUID match
2. **Idempotency Check**: `FindVerifiedInvoiceAsync()` confirms no existing voucher with same `ExternalReference`
3. **Master Data Re-Verification**: Ledgers, stock items, tax units still exist at import time
4. **Import Call**: `XmlTallyDataSource.ImportVoucherAsync()` with generated XML
5. **Response Validation**: Tally returns `<CREATED>1</CREATED>`, `<EXCEPTIONS>0</EXCEPTIONS>`, `<ERRORS>0</ERRORS>`
6. **Read-Back**: `FindVerifiedInvoiceAsync()` retrieves created voucher, verifies:
   - Date matches
   - Voucher type = "Sales"
   - Party ledger = "Shalu"
   - Total = -29,677.00
   - Two inventory entries with correct item, qty, rate, HSN, sales ledger
   - Tax allocations match CGST + SGST amounts

---

## Post-Import Reconciliation

- [ ] Voucher appears in TallyPrime UI under Sales register
- [ ] Voucher number auto-assigned (e.g., 4, 5, etc.)
- [ ] Stock report shows -75 qty for "Juniour Shirt" (if `tally_stock_deduction_allowed=true`)
- [ ] Party ledger "Shalu" shows -29,677.00 balance
- [ ] Sales ledger "Local Sale" shows +25,150.00 credit
- [ ] Tax ledgers CGST/SGST show correct credits
- [ ] GST returns (GSTR-1) include this invoice

---

## Rollback Plan

If import fails or produces incorrect data:
1. **Delete voucher in TallyPrime**: Gateway of Tally → Display → Day Book → Locate voucher → Alt+D (Delete)
2. **Verify deletion**: Re-run read-back query, confirm no match
3. **No reverse sync**: StockFlow never reads back to modify its data (by design)

---

## GO/NO-GO Decision Matrix

| Criterion | Status | GO? |
|-----------|--------|-----|
| TallyPrime company loaded | ✅ | Yes |
| XML endpoint functional | ✅ | Yes |
| ODBC functional | ✅ | Yes |
| Company GUID verified | ✅ | Yes |
| GSTIN configured | ❌ Empty | **NO-GO** for inter-state; OK for intra-state test |
| HSN on stock item | ❌ Empty | **NO-GO** — required for GST compliance |
| Unit on stock item | ❌ Empty | **NO-GO** — required for qty import |
| Sales ledger configured | ✅ | Yes |
| Tax ledgers configured | ✅ | Yes |
| Party ledger configured | ✅ | Yes |
| Preview XML structurally valid | ✅ | Yes |
| Dry-run implemented | ⏳ Pending | **NO-GO** until done |
| Flutter flag tests pass | ⏳ Pending | **NO-GO** until done |
| Idempotency/readback audited | ⏳ Pending | **NO-GO** until done |

---

## Required Fixes Before GO

1. **In TallyPrime UI**: 
   - Set company GSTIN (e.g., `32ABCDE1234F1Z5` for Kerala)
   - Edit "Juniour Shirt" stock item → set HSN = "6109", Unit = "pcs"
   - Verify `AllowNegativeStock` setting (optional, flag overrides)

2. **In Code**:
   - Implement dry-run mode in `TallyInvoiceSyncService`
   - Add Flutter widget tests for `tally_stock_deduction_allowed` checkbox
   - Fix `GSTDETAILS.LIST` empty GSTIN emission (omit if empty)

3. **Verification**:
   - Re-run baseline capture after master data fixes
   - Re-generate XML preview with corrected data
   - Execute dry-run end-to-end

---

## Authorization Request

**Current Status**: **NO-GO** — Master data gaps (GSTIN, HSN, Unit) + dry-run not implemented + Flutter tests incomplete.

**Request**: Once above fixes are complete and dry-run passes, request explicit user authorization:

> "Authorization to execute LIVE import of test invoice `SF-INV-20261111-001` into TallyPrime company `Stock_flow` (GUID: 0d8bda67-9326-4c3a-8ce4-8c60862bbd4a) via XML endpoint `http://localhost:9000`. This will create a Sales voucher with two inventory lines (Junior Shirt × 75 total), tax allocations (CGST+SGST), and bill allocation. Confirm: YES/NO"

---

## Artifacts

| File | Purpose |
|------|---------|
| `docs/tally/test-runs/R1_2N_BASELINE.md` | Read-only baseline snapshot |
| `docs/tally/test-runs/R1_2N_INVOICE_PREVIEW.xml` | Generated import XML preview |
| `docs/tally/test-runs/R1_2N_IMPORT_CHECKLIST.md` | This document |
| `docs/tally/test-runs/R1_2N_DRYRUN_<timestamp>.xml` | Dry-run output (to be generated) |