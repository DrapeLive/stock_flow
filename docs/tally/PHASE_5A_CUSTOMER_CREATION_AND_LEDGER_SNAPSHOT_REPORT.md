# StockFlow–Tally Phase 5A customer creation and ledger snapshot report

29 November 2026 · Synthetic fixtures, disposable PostgreSQL, SQLite, mocked connector and client regression evidence

## 1. Executive summary

Phase 5A is a **CONDITIONAL PASS** for synthetic development. Customer creation in `TALLY` operating mode now queues the existing reviewable ledger `CREATE` intent job. The outbound ledger snapshot now carries state, country, pincode, PAN and normalized GST registration type, and the connector claim parser and XML builder consume those fields.

No model, migration, endpoint family, queue state, XML format or write gate was added. The connector still cannot write to Tally under Phase 0. Production remains **NO-GO** until controlled test-company GST/address tag verification and readback evidence are complete.

## 2. Scope and constraints

This phase changed only source and tests needed for customer-create ledger intent and outbound ledger snapshot completeness. It used synthetic fixtures, loopback PostgreSQL 18, SQLite, mocked Windows connector tests and selected Flutter tests.

No production data, live Tally read or write, business-data change, deploy, migration application, write-flag enablement, privilege change, commit or production database access was performed.

## 3. Ponytail and reuse assessment

The smallest complete change was used. Existing `enqueue_ledger_sync_job()`, `TallyLedgerSyncJob`, admin ledger-sync endpoint, approval flow, connector claim/report pipeline, GST normalizer and XML builder were reused. No dependency, abstraction, wrapper, new service, new endpoint or new job model was introduced.

The root cause was fixed once in shared service code, not duplicated at the caller.

## 4. Existing architecture reused

`enqueue_ledger_sync_job()` at `backend/apps/tally/services.py:1646` already owns dataset, tenant, duplicate, validation, idempotency, workspace-revision and status handling. `backend/apps/tally/views.py` already exposes explicit review/retry through `/api/tally/ledger-sync/`.

`Customer.import_status` and the existing `AWAITING_APPROVAL` / `VALIDATION_REQUIRED` job states were reused instead of adding new customer or job state.

## 5. Corrected customer-create requirement

The prior gap analysis recommended enqueueing only for already-linked or explicitly published Tally customers. That recommendation was corrected during implementation: an already-linked customer is not the Phase 5A gap.

The implemented rule is that every StockFlow-origin customer created in `TALLY` mode enters the existing reviewable ledger `CREATE` workflow, even with no ledger identity. Standalone customers remain ledger-free.

## 6. Customer create implementation

`CustomerViewSet.perform_create()` at `backend/apps/customers/views.py:71` now calls `enqueue_ledger_sync_job(customer, self.request.user)` when `workspace.mode == "TALLY"`. A returned job is left for existing approval review; a `None` result sets `customer.import_status = "REVIEW"` with `save(update_fields=["import_status"])` at `:91-L95`.

Customer creation succeeds while Tally is unavailable, while a Tally connector failure is simulated, and while the destination ledger group is missing.

## 7. Standalone and local-work behavior

Standalone mode does not call the ledger service. Existing standalone sale, order placement, packing, dispatch, invoice and dashboard paths continue without ledger-sync jobs.

The previously updated `test_available_local_work_keeps_tally_mode_during_connector_failure` now proves TALLY-mode local order work still succeeds while the newly created customer has a reviewable ledger intent.

## 8. Offline creation and recovery

When no operational connection resolves, `_enqueue_ledger_sync_job()` at `backend/apps/tally/services.py:1658-L1667` returns `None`. The caller records explicit `import_status = "REVIEW"` instead of silently losing the intent.

`test_tally_mode_offline_customer_create_is_explicit_and_recoverable` at `backend/apps/tally/test_operating_modes.py:152` verifies deterministic recovery by posting the existing `POST /api/tally/ledger-sync/` endpoint after the connector becomes available.

## 9. Missing destination group behavior

The snapshot no longer falls back to a hardcoded `"Sundry Debtors"` group. It reads `connection.accounting_config.ledger_group` at `backend/apps/tally/services.py:1691`.

A missing group produces `VALIDATION_REQUIRED` with `ledger_group` in `error_message`, verified at `backend/apps/tally/test_operating_modes.py:168`. This keeps the missing configuration visible for review.

## 10. Workspace revision, tenant and dataset guards

The shared service still refuses customers outside `commercial_operation()` or with a mismatched dataset at `backend/apps/tally/services.py:1649-L1653`. It still requires the connection and customer to share company and dataset at `:1668-L1673`, and returns `None` when the job workspace revision no longer matches at `:1734-L1735`.

The customer caller does not duplicate these guards.

## 11. Ledger snapshot extension

The snapshot at `backend/apps/tally/services.py:1680-L1694` now includes `state`, `country`, `pincode`, `pan` and `gst_registration_type`. Registration type uses the existing `tally_gst_registration_type()` helper from `backend/apps/tally/gst.py`.

`contact`, `state_code`, `place_of_supply_code`, `supply_classification` and `gst_treatment` were deliberately left out of the ledger snapshot. The latter fields are invoice classification fields, not customer ledger fields.

## 12. Connector parser changes

`OutboundLedger` gained `Pincode`. `ParseOutboundLedger()` at `tally-agent/src/StockFlowTallyAgent.Infrastructure.Http/TallyBackendClient.cs:396` now parses `state`, `country`, `pincode`, `pan` and `gst_registration_type`.

`ClaimLedgerJobParsesFullOutboundSnapshot` at `tally-agent/tests/StockFlowTallyAgent.Tests/TallyBackendClientTests.cs:246` locks this behavior.

## 13. XML builder changes

`TallyLedgerXmlBuilder.cs` now emits one `ADDRESS.LIST`, adds `PINCODE`, and uses the parsed registration type for both `PRIMARYGSTTYPE` and `GSTREGISTRATIONTYPE` at `tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyLedgerXmlBuilder.cs:46-L70`.

The pre-existing verification shortcut comment remains: GST/address tags must be verified against the controlled test company before writes are enabled.

## 14. Contact and deferred fields

Phone/mobile contact remains StockFlow-only because the outbound ledger model and Tally ledger XML path have no verified customer-phone tag in this scope. No contact tag was invented.

No new customer field, migration, invoice-classification field, endpoint or mobile UI was added.

## 15. Phase 0 write-hold and status semantics

All write flags remained false in test settings. The connector still only claims, builds and reports synthetic intent; it performs no live Tally write.

Job status `AWAITING_APPROVAL` is review state only. Creating a customer or job does not mark the customer synchronized: `source` remains `LEGACY`, `tally_ledger_id` remains `None`, and `tally_synced_at` remains `None`.

## 16. Idempotency and duplicate safeguards

Existing create/update idempotency keys, duplicate name/GSTIN detection, approval guards and report paths were unchanged. A repeated explicit ledger-sync request still reuses the existing job instead of resetting an uncertain or completed write.

No duplicate ledger was created in the synthetic fixtures.

## 17. Files changed

- `backend/apps/customers/views.py`: TALLY-mode create enqueue and offline `REVIEW`.
- `backend/apps/tally/services.py`: operational connection fallback, snapshot fields, configured ledger group.
- `backend/apps/tally/tests.py`: fixture ledger group.
- `backend/apps/tally/test_operating_modes.py`: three new tests and one updated assertion.
- `tally-agent/src/StockFlowTallyAgent.Core/Models/OutboundLedger.cs`: `Pincode`.
- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/TallyBackendClient.cs`: snapshot parser fields.
- `tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyLedgerXmlBuilder.cs`: address/GST/PINCODE XML fixes.
- `tally-agent/tests/StockFlowTallyAgent.Tests/TallyBackendClientTests.cs`: parser regression test.
- `tally-agent/tests/StockFlowTallyAgent.Tests/LedgerSafetyTests.cs`: XML regression tests.
- `docs/tally/PHASE_5_CUSTOMER_SYNCHRONIZATION_GAP_ANALYSIS.md`: implementation-status update.
- This report.

## 18. Tests added or updated

Added:

- `test_tally_mode_customer_create_queues_reviewable_ledger_intent`.
- `test_tally_mode_offline_customer_create_is_explicit_and_recoverable`.
- `test_tally_mode_missing_destination_group_requires_review`.
- `ClaimLedgerJobParsesFullOutboundSnapshot`.
- XML assertions for one `ADDRESS.LIST`, `PINCODE`, `PRIMARYGSTTYPE` and `GSTREGISTRATIONTYPE`.

Updated:

- `test_available_local_work_keeps_tally_mode_during_connector_failure` now expects a ledger intent because TALLY-mode creation enqueues one.
- `TallyTestBase` now supplies `ledger_group` in the fixture accounting config.

## 19. Client compatibility

`import_status` is read-only in `CustomerSerializer` and is already displayed/searched by mobile Tally screens. No client request can set it, so the new `REVIEW` value is compatible.

`ledgerSyncEligible` remains `false` until an owned ledger identity exists. No frontend reference to `import_status`, `tally_ledger_id` or `tally_synced_at` was found. No client source change was needed.

Selected mobile customer/ledger tests passed after the backend change.

## 20. Exact test commands and results

```powershell
$runner = "C:\Users\Lenovo\AppData\Local\Temp\stockflow-phase3d-phase4a-205fb2688e234248b529ca8216f6ab23"

& "C:\Program Files\PostgreSQL\18\bin\pg_ctl.exe" -D "$runner\db" -l "$runner\postgres-phase5a.log" -o "-p 64332" start
& "$runner\focus\test.ps1" -Postgres apps.tally.test_operating_modes apps.tally.tests.LedgerSyncJobTests
& "$runner\broad\test.ps1" -Postgres
& "$runner\sqlite\test.ps1"
& "$runner\focus\makemigrations.ps1"

dotnet test "tally-agent\tests\StockFlowTallyAgent.Tests\StockFlowTallyAgent.Tests.csproj" --no-restore
dotnet build "tally-agent\src\StockFlowTallyAgent.Desktop\StockFlowTallyAgent.Desktop.csproj" --nologo --no-restore

# From mobile
flutter test test/tally_customer_administration_test.dart test/tally_imported_masters_test.dart test/tally_ledger_sync_test.dart
```

| Suite | Final result |
| --- | --- |
| Focused PostgreSQL | 20 passed, 0 failed |
| Broad PostgreSQL | 856 passed, 27 skipped, 0 failed |
| Broad SQLite | 856 passed, 110 skipped, 0 failed |
| Migration dry-run | `No changes detected` |
| Windows connector | 215 passed, 1 skipped, 0 failed |
| Windows desktop build | Build succeeded, 0 warnings, 0 errors |
| Selected Flutter customer/ledger tests | 6 passed, 0 failed |

The skipped connector test remains the opt-in live readback test `JuniorShirtReadsVerifiedCompanyUnitAndRawGstDetails`.

## 21. Migration requirements

No migration is required. All persisted values use existing `Customer.import_status` and `TallyLedgerSyncJob.ledger_snapshot` / `status` fields. The isolated `makemigrations` check reported `No changes detected`.

## 22. Remaining limitations and risks

No live Tally readback was performed, so the exact acceptance of `PINCODE`, `PRIMARYGSTTYPE` and `GSTREGISTRATIONTYPE` tags remains unverified. Registration-type values still need controlled test-company confirmation.

Customer edits do not create a ledger-sync `UPDATE` job. The pre-existing local mirror refresh for already-linked Tally-sourced customers remains unchanged and performs no outbound write.

Frontend Vitest, TypeScript and lint were not rerun because no frontend source changed in Phase 5A. The Phase 4B frontend lint failure remains pre-existing.

## 23. Acceptance checklist

- TALLY-mode customer creation queues exactly one reviewable `CREATE` job when an operational connection and ledger group exist.
- Standalone customer creation remains ledger-free.
- Offline TALLY-mode creation remains available and is explicitly marked `REVIEW`.
- Missing ledger group produces `VALIDATION_REQUIRED`, not a silent default.
- Snapshot includes state, country, pincode, PAN and normalized GST registration type.
- Connector claim parser carries all new snapshot fields.
- XML builder emits one address block and the new GST/PINCODE tags.
- No customer is marked synchronized merely because a job exists.
- Broad PostgreSQL, broad SQLite, focused backend, connector, desktop build, selected Flutter tests and migration check passed.

## 24. Phase 5B readiness recommendation

Phase 5A is **GO for synthetic continuation** and **NO-GO for live ledger writes**. Phase 5B must first verify the new address/GST tags and registration-type mapping against the controlled test company, capture readback evidence, and preserve the existing approval boundary before any write flag is enabled.
