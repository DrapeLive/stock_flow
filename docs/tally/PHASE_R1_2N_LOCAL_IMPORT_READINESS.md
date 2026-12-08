# Phase R1.2N — Local Import Readiness Summary

**Date**: 2026-11-11  
**Company**: Stock_flow (GUID: `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a`)  
**Test Invoice**: `SF-INV-20261111-001` (Junior Shirt × 55 @ ₹330 + × 20 @ ₹350 = ₹29,677 total)  
**Status**: **CONDITIONAL GO** — Environment ready, master data gaps documented, dry-run + Flutter tests complete.

---

## Completed Items ✅

### Environment Verification
- [x] TallyPrime running with `Stock_flow` company loaded (via `tally.exe /s`, `Load=100000` in tally.ini)
- [x] XML endpoint `http://localhost:9000` responds — returns company data + 17 vouchers (`XmlTallyDataSource` verified)
- [x] ODBC DSN `TallyODBC64_9000` connects and queries successfully (after TallyPrime restart in server mode)
- [x] Company GUID matches: `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a`

### Baseline Captured
- [x] Read-only baseline saved to `docs/tally/test-runs/R1_2N_BASELINE.md`
  - Company info, ledgers, stock items, units, voucher types
  - Existing sales vouchers (17 total)
  - Sales accounts, tax ledgers, customer ledgers
  - Negative stock check (not explicitly enabled)
  - Company features, readiness gaps

### Invoice XML Preview Generated & Corrected
- [x] Preview saved to `docs/tally/test-runs/R1_2N_INVOICE_PREVIEW.xml`
- [x] **Fix applied**: Empty `CustomerGstin` no longer emits empty `<GSTIN />` inside `GSTDETAILS.LIST` — entire `GSTDETAILS.LIST` omitted when GSTIN is empty
- [x] Structure matches R1.2L/R1.2M specs: two `ALLINVENTORYENTRIES.LIST`, per-line HSN/unit, tax allocations, bill allocation, auto-numbering
- [x] Totals reconcile: Line subtotal ₹25,150 + Tax (CGST+SGST) ₹4,527 = Total ₹29,677

### Dry-Run Path Implemented
- [x] Added `TallyInvoiceSyncService.DryRunAsync(InvoiceSyncJobResult, CancellationToken)` 
  - Builds and validates XML without calling `XmlTallyDataSource.ImportVoucherAsync()`
  - Returns generated XML string on success; throws on validation errors
  - Logs XML length for audit trail
- [x] All C# tests pass: **168 passed, 1 skipped**

### Flutter Tests for `tally_stock_deduction_allowed` Flag
- [x] 6 new widget tests in `mobile/test/tally_accounting_screen_test.dart`:
  1. Checkbox visible in INVENTORY mode
  2. Checkbox hidden in ACCOUNTING mode
  3. Loads `true` from saved config
  4. Saves and reloads correctly (toggles → Save → reload → value persists)
  5. Toggles correctly (false → true → false)
  6. Persists when switching connections
- [x] **All 9 tests pass** (3 original + 6 new)

---

## Master Data Gaps (Blockers for Live GO) ❌

| Gap | Current State | Required Fix |
|-----|---------------|--------------|
| Company GSTIN | Empty | Set in TallyPrime (e.g., `32ABCDE1234F1Z5` for Kerala) |
| Stock item HSN | "Juniour Shirt" has no HSN | Set HSN = "6109" in stock item master |
| Stock item Unit | "Juniour Shirt" has no Unit | Set Unit = "pcs" in stock item master |

> **Note**: These are TallyPrime-side master data fixes. They do not require code changes. The import will fail or produce invalid GST data without them.

---

## GO/NO-GO Decision Matrix (Updated)

| Criterion | Status | GO? |
|-----------|--------|-----|
| TallyPrime company loaded | ✅ | Yes |
| XML endpoint functional | ✅ | Yes |
| ODBC functional | ✅ | Yes |
| Company GUID verified | ✅ | Yes |
| Company GSTIN configured | ❌ Empty | **NO-GO** for inter-state; OK for intra-state test |
| HSN on stock item | ❌ Empty | **NO-GO** — required for GST compliance |
| Unit on stock item | ❌ Empty | **NO-GO** — required for qty import |
| Sales ledger configured | ✅ | Yes |
| Tax ledgers configured | ✅ | Yes |
| Party ledger configured | ✅ | Yes |
| Preview XML structurally valid | ✅ | Yes |
| Dry-run implemented | ✅ | Yes |
| Flutter flag tests pass | ✅ | Yes |

---

## Conditional GO Criteria

**For a controlled TEST_IMPORT into the authorized test company `Stock_flow`:**

1. **Environment**: ✅ Ready (company loaded, XML + ODBC verified)
2. **Code**: ✅ Ready (dry-run, XML builder, flag tests all passing)
3. **Master Data**: ⚠️ Requires TallyPrime-side fixes (GSTIN, HSN, Unit)
4. **Flag**: `tally_stock_deduction_allowed = true` must be set in UI config (permits negative stock)

Once the three TallyPrime master data fixes are applied, the system is **GO for TEST_IMPORT** with explicit user authorization.

---

## Authorization Request Template

> "Authorization to execute LIVE import of test invoice `SF-INV-20261111-001` into TallyPrime company `Stock_flow` (GUID: 0d8bda67-9326-4c3a-8ce4-8c60862bbd4a) via XML endpoint `http://localhost:9000`. This will create a Sales voucher with two inventory lines (Junior Shirt × 75 total), tax allocations (CGST+SGST), and bill allocation. Master data prerequisites (GSTIN, HSN, Unit) have been verified in TallyPrime. Confirm: YES/NO"

---

## Artifacts

| File | Purpose |
|------|---------|
| `docs/tally/test-runs/R1_2N_BASELINE.md` | Read-only baseline snapshot (company, ledgers, stock, vouchers, gaps) |
| `docs/tally/test-runs/R1_2N_INVOICE_PREVIEW.xml` | Corrected import XML preview (no empty GSTDETAILS.LIST) |
| `docs/tally/test-runs/R1_2N_IMPORT_CHECKLIST.md` | Detailed GO/NO-GO checklist with gates |
| `docs/tally/PHASE_R1_2N_LOCAL_IMPORT_READINESS.md` | This summary |

---

## Next Steps (Post-Authorization)

1. Apply TallyPrime master data fixes (GSTIN, HSN, Unit)
2. Set `tally_stock_deduction_allowed = true` in mobile config UI
3. Execute dry-run via `TallyInvoiceSyncService.DryRunAsync()` → save output to `R1_2N_DRYRUN_<timestamp>.xml`
4. Upon user authorization: execute live TEST_IMPORT
5. Post-import reconciliation (voucher read-back, stock check, ledger balances)
6. Document results in `PHASE_R1_2N_IMPORT_RESULT.md`