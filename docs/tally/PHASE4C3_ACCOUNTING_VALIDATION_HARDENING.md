# Phase 4C.3 — Accounting Configuration Validation Hardening

**Date:** 2026-11-08  
**Scope:** Source implementation and isolated tests only. No TallyPrime, accounting-config, invoice, synchronization, write-gate, deployment, or production changes were made.

## Files changed

- `backend/apps/tally/services.py`
- `backend/apps/tally/views.py`
- `backend/apps/tally/serializers.py`
- `backend/apps/tally/test_approval.py`
- `backend/apps/tally/tests.py`
- `mobile/lib/features/tally/tally_accounting_screen.dart`
- `mobile/lib/features/tally/tally_ui.dart`
- `mobile/test/tally_accounting_screen_test.dart`

## Validation rules

### Sales ledger

- PATCH accepts a sales ledger only if its exact name uniquely resolves to a ledger owned by the selected company and Tally connection.
- Existing names found only on another connection/company are rejected with a cross-connection error; unknown names are rejected as not imported for this connection.
- Customer-associated ledgers, customer party types, Sundry Debtors ancestry, and ledgers outside Sales/Income ancestry are rejected.
- The shared `sales_ledger_classification()` helper is used by both API validation and `accounting_config_readiness()`, so save-time and readiness classification agree.
- The persisted `Trends` config was left untouched. Its readiness remains invalid until an admin selects a valid ledger.

### Status distinctions

- `configuration_present`: required voucher and sales-ledger values are populated.
- `accounting_config_valid` and backward-compatible `accounting_configured`: configuration passes `accounting_config_readiness()`; mere name presence is insufficient.
- `invoice_ready`: `null` for a connection-only view because readiness depends on a specific invoice and its lines. Invoice job serialization computes invoice-specific readiness when an invoice is available.
- The accounting-readiness API returns these statuses alongside the authoritative issue list.

### Tax ledgers and GST

- Each configured tax ledger needs a supported kind (`CGST`, `SGST`, `UTGST`, or `IGST`), a finite rate greater than 0 and no greater than 100, and a unique imported ledger belonging to this company and connection.
- Customer-associated/Sundry Debtors ledgers and ledgers outside Duties & Taxes are rejected.
- Readiness independently reports malformed, duplicate, missing, unimported, misclassified, or invalid-rate tax ledger configuration.
- No tax rates are supplied or inferred. Existing intra-state CGST/SGST and inter-state IGST validation remains in place; missing tax ledgers are surfaced as diagnostics, while invoice-specific GST classification determines whether they block that invoice.

### Voucher numbering

- `numbering_method="Default"` is treated as **unknown**, not evidence that automatic numbering is disabled. It produces a warning that remains invoice-blocking until verified.
- The connector’s standard XML extraction requests and parses `NUMBERINGMETHOD`; a literal `Default` is inconclusive. An admin must inspect the voucher type’s numbering settings in TallyPrime and confirm automatic numbering using the new audited `voucher_numbering_verified` flag in StockFlow.
- Known non-automatic methods remain blocking and cannot be overridden by that confirmation. No automatic conversion to `Automatic` occurs.
- Invoice approval/readiness and enqueue validation keep numbering-unverified invoices out of the outbound queue. Existing global write gates remain closed.

## Mobile UI changes

- Sales dropdown contains only non-customer ledgers classified under Sales/Income; customer ledgers are listed separately as ineligible.
- A saved invalid selection such as `Trends` remains visible with a correction message instead of disappearing from the form.
- GST dropdown is limited to non-customer ledgers under Duties & Taxes, and an existing saved value remains visible for correction.
- Readiness displays diagnostics and their recommended actions regardless of whether the aggregate check is ready, including voucher numbering/inventory capability, missing tax ledgers, and stock-mapping coverage.
- The numbering confirmation explicitly explains that `NUMBERINGMETHOD=Default` is inconclusive and requires checking TallyPrime first.
- Wrapped interactive card contents in a transparent `Material` to preserve dropdown ink behavior. Updated the shared connection dropdown to Flutter’s `initialValue` API.

## Tests

- Django: **87 passed** across `test_approval`, `test_auto_config`, `test_invoice_flow`, `test_gst`, `AdminOverviewTests`, and `ImporterDiagnosticsTests`.
- Flutter: **2 passed** in `tally_accounting_screen_test.dart`.
- Flutter analyze: targeted accounting screen, shared Tally UI, and test files — **no issues found**.
- Regression coverage includes customer and cross-connection sales ledgers, nonexistent sales ledger, valid Sales Accounts ledger, invalid existing config status without mutation, missing GST ledgers, `Default` numbering plus explicit confirmation, invalid tax classification, and invalid tax rate.

## Remaining Tally-side configuration

- `Trends` is still the current sales-ledger value and is a Sundry Debtors/customer ledger. Select an imported ledger under Sales Accounts, such as `Local Sale`, `Hello`, or `Testtt`, after confirming the correct ledger for the books.
- Configure the Sales voucher’s numbering in TallyPrime and verify the actual setting before checking the StockFlow confirmation.
- Create/import appropriate GST ledgers under Duties & Taxes for taxable supplies and set their actual rate/kind in StockFlow; no rate is presumed by this change.
- Import complete stock masters and verify required item mappings, HSN, and units before invoice-specific readiness can pass.
- No master sync or live configuration changes were performed.

## Recommendation

**GO** to the next admin configuration-remediation stage: current invalid values are visible, invalid ledger choices are blocked at save, and numbering requires explicit verification.  
**NO-GO** for test invoice approval or payload validation until Tally-side numbering is verified and the selected sales ledger, applicable GST ledgers, and invoice stock mappings pass invoice-specific readiness. The invoice/ledger write gates remain closed.
