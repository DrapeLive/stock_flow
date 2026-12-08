# Phase R1.3 Production Readiness Plan

**Current decision:** NO-GO. No production VPS access, deployment, or production database changes have occurred.

## Exit gates

### 1. Complete local test-company setup

- Confirm the exact local test-company identity and configure `TALLY_TEST_COMPANY_IDENTIFIERS` in the local runtime environment.
- Verify the database connection's verified identifier and test connector identifier agree with the allowlist.
- Confirm supplier GSTIN/state with the company owner; populate only verified data.
- Complete stock HSN/base-unit mappings and explicit GST/Cess rates using imported stock-master IDs.
- Import/read back voucher types and verify inventory capability and numbering behavior.
- Confirm Duties & Taxes and Sales ledgers using imported IDs; create explicit typed tax rules for kind, rate range, and place of supply.

### 2. Prove local end-to-end test behavior

- Keep all tests on the dedicated local Tally test company and the isolated local application databases.
- Run one authorized regular test invoice and reconcile company identity, voucher identity/number/date, totals, line details, tax ledger allocations, and duplicate-delivery behavior.
- Run one Optional test invoice only after Optional policy and readback are verified. Confirm the voucher is marked Optional, verify stock quantities/value are unchanged, finalize the same voucher manually, and reconcile the same voucher identity as regular.
- Capture connector/application audit records and before/after stock and voucher exports. No fallback second voucher is permitted.
- Produce completed evidence in the Optional results and XML verification reports.

### 3. Release engineering review

- Review migration `0034` and the prior migration-history/recovery evidence. Keep both local pre-migration dumps with the change record.
- Run PostgreSQL clean-install and upgrade tests on disposable databases. The existing `test_postgres` database was not dropped or reused; identify its owner before any further use.
- Confirm Compose migration execution is explicit and review the production deployment procedure separately.
- Review default-off feature flags, test-company allowlist behavior, authorization/audit events, retry/uncertain-result handling, and tenant/connection scoping.
- Obtain code review and accounting-owner sign-off for tax, voucher, and stock evidence.

### 4. Production preflight (separate approval required)

- Identify the exact production host, database, application image, and deployment owner; use read-only inspection first.
- Capture and verify a production backup under the production data owner's process.
- Confirm a staged release and rollback plan. Validate migration state and schema against the approved backup on staging before production.
- Obtain explicit approval for production access, migration, feature flag changes, and deployment. Keep writes disabled until production capability testing has been separately authorized and passed.

## Current blockers

- Supplier GST registration/state and complete stock HSN/base-unit/rate data are not verified.
- Voucher inventory capability and Optional finalization behavior are unverified in the local Tally company.
- The local allowlist contains only the verified `Stock_flow` GUID, but `TALLY_TEST_IMPORT_ENABLED` remains false and the accounting prerequisites are incomplete.
- No live invoice XML import or Optional stock-neutrality test has been performed.
- A Stock_flow-scoped voucher export returned no voucher nodes; a valid pre-import duplicate baseline remains outstanding.
- The corrected rule-semantics specification referenced in the R1.2 execution plan remains unavailable.

**Release gate:** Do not start R1.3 production deployment until the local end-to-end evidence above is complete and the production access/migration/deployment approvals are explicitly recorded.
