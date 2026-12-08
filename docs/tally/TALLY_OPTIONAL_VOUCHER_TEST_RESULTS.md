# Tally Optional Voucher Test Results

**Execution status:** Not executed against TallyPrime; the R1.2B environment identity gate is complete.  
**Date:** 2026-11-09  
**Environment:** Local test workstation only; production VPS untouched.

## Result

No Optional voucher was created, finalized, or reconciled in TallyPrime during this phase. Therefore there is no Tally voucher number/GUID, no actual Optional-to-regular transition evidence, and no inventory/stock-neutrality measurement to report.

## Read-only evidence

- The local XML endpoint at `http://127.0.0.1:9000` was used only for Export. The `Stock_flow` company GUID is `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a`; the separate `Test` company has GUID `a4bc3e90-0425-43b8-99a4-00d8ff1e58c1` and is not allowlisted.
- The local company metadata export does not expose GSTIN/state registration. All 5 stock items report HSN `Not Found`, and voucher inventory capability remains unreported.
- A Stock_flow-scoped voucher export returned HTTP 200 with no voucher nodes. The previous unscoped 17-voucher observation (1 Optional, 15 non-Optional, 1 unreported) cannot be treated as this company's duplicate baseline. R1.2B sent no Import request.

## Automated behavior checks

- The .NET agent test suite passed (162 tests; one opt-in local read-only test is skipped by default). A fixture test verifies Optional XML flag emission; integration fixtures also verify explicit readback-state requirements.
- The Django Tally suite passed (315 tests, 11 skipped), including job-state validation and GUID-based test-company authorization checks.
- These are automated tests, not imports into the installed Tally company.

## Write gate

The Compose connection is marked as a test company, carries the observed `Stock_flow` GUID, and is bound to the existing local connector. `backend/.env` allowlists only that GUID. Runtime verification confirms the identity allowlist, while `TALLY_TEST_IMPORT_ENABLED`, `TALLY_OPTIONAL_VOUCHER_ENABLED`, `TALLY_OUTBOUND_WRITES_ENABLED`, and `TALLY_INVOICE_WRITES_ENABLED` remain false. No write path is authorized.

Further local testing is blocked until all of the following are verified and recorded:

1. Confirm company registration status/state with the owner; provide a genuine GSTIN only if it exists. Do not invent one.
2. Populate valid HSN/base units and verified explicit GST/Cess rates; current stock masters lack HSN.
3. Import the Output CGST/IGST/SGST ledger rows into the local backend and have the accounting owner select exact IDs/rates.
4. Verify voucher type inventory capability and numbering in TallyPrime; current `Sales` reports `Default`, and inventory capability is unreported.
5. Obtain a successful Stock_flow-scoped voucher readback baseline. Only then enable local test-import/Optional gates, capture stock values, and run the one Optional import/finalization sequence.

Until these steps pass, Optional voucher readiness is **NO-GO**.
