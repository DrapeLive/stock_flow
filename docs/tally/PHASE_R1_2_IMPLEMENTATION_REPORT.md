# Phase R1.2 Implementation Report

**Status:** Implemented and locally tested; R1.2B identity verification complete, invoice import blocked by missing verified accounting configuration.  
**Date:** 2026-11-09  
**Production VPS:** Not accessed. No production deployment or production database operation was performed.

## Scope delivered

- Added migration `0034_r12_rule_types_gst_optional_state` for typed mapping references, GST/Cess rates, place-of-supply tax rules, and Optional-voucher state/readback fields.
- Applied migrations `0032`–`0034` to the owner-authorized local Compose PostgreSQL 16.15 database and local Windows PostgreSQL 17.9 database. The separate E2E PostgreSQL database was not used.
- Created and verified pre-migration backups:
  - `backend/backups/stockflow_local_r1_2_pre_migration_20261109.dump`
  - `backend/backups/stockflow_windows_postgres_r1_2_pre_migration_20261109.dump`
- Changed Docker startup so migrations run only through the explicit Compose `migrate` service; documented the default-off integration flags in `backend/.env.example`.
- Integrated explicit, connection-scoped master resolution and GST/Cess calculation into invoice readiness and frozen snapshots. Free-text master identities do not verify stock mappings. Supplier GSTIN, line rates, HSN/unit, ledger references, and invoice representation are validated before readiness.
- Added the test-company authorization API and audit path. The local `Stock_flow` connection now stores the GUID verified from the read-only Tally XML export, and a local-only allowlist contains that one GUID. The matching local connector is bound by identifier. `TALLY_TEST_IMPORT_ENABLED` remains false, so test writes remain denied.
- Extended the .NET agent to carry `sync_intent`, distinguish Optional/regular voucher readback, require explicit `ISOPTIONAL` state, preserve the voucher identifier during reconciliation, and report `OPTIONAL_PENDING` versus `REGULAR_VERIFIED` states.
- Extended Flutter accounting setup, imported-stock mapping, invoice sync details, and administration of typed stock/tax rules. Rule forms select imported master/ledger IDs; verified stock mapping uses the verification endpoint.

## Verification

| Check | Result |
|---|---|
| `python manage.py check` | Passed; no issues |
| `python manage.py makemigrations tally --check --dry-run` | Passed; no model changes detected |
| `python manage.py test --settings=config.test_settings_sqlite apps.tally --verbosity 0` | Passed: 315 tests, 11 skipped |
| `dotnet test tally-agent/StockFlowTallyAgent.sln` | Passed: 162 tests; one opt-in live-read test is skipped by default |
| `flutter test` | Passed: 364 tests |
| `flutter analyze` | No compile errors; reported 33 lint notices (mostly existing deprecations/style; one unused test import). A touched style notice was fixed afterward; analyzer was not rerun after that fix. |
| `graphify update .` | Completed after code changes |

The backend test run used the repository's in-memory SQLite test settings. A regular PostgreSQL test run initially encountered an already-existing `test_postgres` database; it was not dropped or modified. No cleanup or restore was attempted against it.

## Local Tally findings and limits

- Read-only company export to `http://127.0.0.1:9000` returned two named companies: `Stock_flow` (`0d8bda67-9326-4c3a-8ce4-8c60862bbd4a`) and `Test` (`a4bc3e90-0425-43b8-99a4-00d8ff1e58c1`). Only `Stock_flow` is allowlisted. The collection does not identify the Tally UI's current company selection; scoped exports explicitly used `SVCURRENTCOMPANY=Stock_flow`. Company state/country/GSTIN/registration fields were blank.
- A company-scoped master export returned 34 ledgers, 5 stock items, 2 units, and 25 voucher types. Sales candidates are `Hello` (`…-000000ed`), `Local Sale` (`…-000000ea`), and `Testtt` (`…-000000ec`), all under Sales Accounts. Output CGST/SGST/IGST GUIDs are `…-000000f8`, `…-000000f9`, `…-000000fa`; those tax-ledger rows are absent from the local backend import. Customer candidates include `Shalu` (`…-000000ee`) and `Tesst` (`…-000000ce`). All 5 stock items return HSN `Not Found`; 3 also return `Not Applicable` units. `001` reports `-30 no.` closing stock; `Juniour Shirt` reports 1000 pcs opening/closing. Standard `Sales` has `Default` numbering and no inventory-capability value; custom `Gst Sale` has `None` numbering and no capability value.
- R1.2C re-imported only Junior Shirt from its GUID-scoped read-only export. Its HSN remains empty with source `NONE`; raw GST details are stored. See `PHASE_R1_2C_READINESS_REPORT.md`.
- Backend connection 2 matches the company name and now stores the verified company GUID. Runtime checks confirm exactly that GUID is allowlisted; the other backend connection is not allowlisted. Test import, Optional, outbound, and invoice write flags remain false.
- A Stock_flow-scoped voucher export returned HTTP 200 but no voucher nodes. The prior unscoped 17-voucher observation is not accepted as this company's duplicate baseline. No XML import, voucher creation, Optional finalization, or other Tally write was sent. No R1.2B invoice identifier or stock-neutrality result exists.

## Readiness decision

The code/schema integration, exact local company identity, and local-only allowlist are verified. R1.2 is **not validated for live Tally writes**: company GST registration/state are not exposed by the export, all stock HSNs are missing, some units are invalid, the configured sales ledger is a customer ledger, tax-ledger imports are absent, and voucher inventory capability/numbering are unverified. Keep test-import and all write flags disabled until those inputs are verified and R1.2B live tests can safely proceed.
