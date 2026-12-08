# StockFlow–Tally Phase 4B complete operating-mode verification

29 November 2026 · Synthetic fixtures, disposable PostgreSQL, mocked connector and client regression evidence

## 1. Executive summary

Phase 4B is a **CONDITIONAL PASS** for synthetic development. The existing standalone, Tally-unavailable and managed round-trip behavior holds under the full backend suites. Phase 4B adds test-only hardening: exact approval tenant-isolation status, no ledger-sync job for untouched local work, and a distinct current-zero-snapshot assertion. No product source, schema, endpoint, business rule or live Tally behavior was changed. Actual migration, production switching and outbound Tally writes remain **NO-GO**.

The condition is the frontend lint gate: Vitest and TypeScript pass, but `pnpm lint` reports 81 errors and 59 warnings from pre-existing `react-hooks/set-state-in-effect` rules in untouched pages. Those errors were not introduced by this phase and were not fixed here.

## 2. Scope and constraints

This phase verified operating modes and the safety boundaries carried forward from Phase 4A. It used synthetic fixtures, disposable loopback PostgreSQL 18, SQLite, mocked Windows connector tests, Flutter widget tests and browser unit tests. It did not use production data, live Tally reads or writes, installed-client checks, real hardware, privilege changes, business-data changes, migration application, deploy or commit.

## 3. Ponytail reuse assessment

The installed Ponytail skill, Graphify and repository instructions were applied. The work reused the existing focused, broad, SQLite and history runners, existing backend test fixtures, existing approval tests, existing Flutter tests, existing connector tests and existing migration dry-run. No dependency, abstraction, wrapper, service, endpoint, XML format, migration or production fixture was added. The only additions are assertions and one focused regression test.

## 4. Test-only hardening

`backend/apps/tally/test_approval.py` now expects the exact `status.HTTP_403_FORBIDDEN` response for cross-company invoice approval. `backend/apps/orders/views.py:1809` `_check_access()` raises `PermissionDenied` at `:1822` before the invoice mapping checks at `:1855-L1866`, so HTTP 403 is the correct contract.

`backend/apps/tally/test_operating_modes.py` now asserts that the standalone sale fixture creates no `TallyLedgerSyncJob` for its buyer. The same no-ledger-job assertion was added to the Tally-unavailable local customer case. `TallySyncRun` is imported for the snapshot fixture.

A new regression test, `test_current_zero_snapshot_is_distinct_from_missing_snapshot`, verifies that a current `COMPLETE` snapshot with zero outstanding rows still reports `has_current_snapshot=True` and `is_stale=False`. Changing the snapshot to `PENDING` and deleting the balance rows then reports `has_current_snapshot=False` and `is_stale=True`. The initial fixture amount was deliberately not asserted because it is not stable across the working tree; the test only proves the zero-versus-missing distinction.

## 5. Standalone operation verification

The untouched legacy and managed standalone paths continue through customer create/edit, agent assignment, order create/item edit, placement, partial packing and dispatch, remainder packing and dispatch, invoice detail, dashboard and analytics. The invoices report `STANDALONE` mode with no Tally mapping and no sync jobs. Stock deduction and split-order identity are retained. The added ledger-job assertion closes the gap where local work could pass without proving it stayed free of ledger publication.

## 6. Tally-unavailable local work

The fixture covers failed master synchronization, expired Brand keys, revoked connector registration and simulated Tally/network interruption. The workspace remains in `TALLY` mode, authorization is rejected for expired or revoked connector credentials, local customer and order creation remain available, and the new customer has no ledger identity or ledger-sync job. An old outstanding snapshot is still current by identity but is correctly marked stale.

## 7. Dashboard and outstanding snapshot boundary

`AdminOutstandingSummaryView` at `backend/apps/tally/views.py:2876` uses current snapshots from `current_snapshots()` at `backend/apps/tally/services.py:3112`. `has_current_snapshot` is snapshot existence at `backend/apps/tally/views.py:2894`; `is_stale` at `:2901-L2905` combines age with that existence check. The new test confirms that a zero-row `COMPLETE` snapshot is a real current result and is not confused with a missing or `PENDING` snapshot. No source change was needed.

## 8. Approval isolation

The approval isolation test now locks the public API contract to HTTP 403 for an administrator of another company. This is an access-control failure, not a readiness or mapping validation failure. The focused suite including `apps.tally.test_approval` passed after the tightening.

## 9. No Phase 5 implementation

No Phase 5 customer creation synchronization, GST field propagation into outbound ledger jobs, connector parser extension, new migration, new endpoint or business-data change was made. The separate Phase 5 gap analysis is assessment-only.

## 10. Backend regression results

The Windows runners rebuild test schemas. `$runner` identifies the disposable loopback PostgreSQL 18 cluster directory. Its databases use the existing isolated settings, in-memory broker and disabled write/import flags. Backend commands ran from `backend`.

```powershell
$runner = "C:\Users\Lenovo\AppData\Local\Temp\stockflow-phase3d-phase4a-205fb2688e234248b529ca8216f6ab23"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY = "$runner\db"
& "$runner\focus\test.ps1" -Postgres [Phase 4A focused modules plus apps.tally.test_approval] --verbosity 2 --parallel 4
& "$runner\broad\test.ps1" -Postgres --verbosity 1 --parallel 4
& "$runner\sqlite\test.ps1" --verbosity 1
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY = "$runner\db"
& "$runner\history\test.ps1" -Postgres apps.business.test_historical_ownership apps.business.test_phase_one_cutover --verbosity 1 --parallel 1
& "$runner\focus\makemigrations.ps1" -Postgres --check --dry-run
```

| Suite | Final result |
| --- | --- |
| Changed tests | 4 passed, 0 failed |
| Focused PostgreSQL before adding `apps.tally.test_approval` | 73 passed, 0 failed |
| Focused PostgreSQL after adding `apps.tally.test_approval` | 121 passed, 0 failed |
| Broad PostgreSQL | 853 passed, 26 skipped, 0 failed |
| Broad SQLite | 853 passed, 107 skipped, 0 failed |
| Historical and Phase 1 cutover targeted run | 20 passed, 0 failed |
| Migration dry-run | `No changes detected` |

The broad counts include tests present in the current dirty tree, so they are not equal to the Phase 4A counts. The historical/cutover command is a combined selection rather than the two separate Phase 4A selections. Failures were zero in every backend suite.

## 11. Client and connector regression results

```powershell
# From mobile
flutter test test/dispatch_invoice_review_test.dart test/tally_invoice_status_test.dart test/order_status_packing_test.dart test/tally_ledger_sync_test.dart test/admin_abandoned_drafts_test.dart --reporter compact

# From repository root
dotnet test "C:\Users\Lenovo\OneDrive\Desktop\xlclt_beta\stock_flow\tally-agent\tests\StockFlowTallyAgent.Tests\StockFlowTallyAgent.Tests.csproj" --nologo
dotnet build "C:\Users\Lenovo\OneDrive\Desktop\xlclt_beta\stock_flow\tally-agent\src\StockFlowTallyAgent.Desktop\StockFlowTallyAgent.Desktop.csproj" --nologo

# From frontend, after setting CI=true for non-interactive dependency cleanup
pnpm test:run
pnpm exec tsc --noEmit
pnpm lint
```

| Suite | Final result |
| --- | --- |
| Flutter selected tests | 28 passed, 0 failed |
| Windows connector | 213 passed, 1 skipped, 0 failed |
| Skipped connector test | `StockFlowTallyAgent.Tests.LocalTallyStockHsnReadbackTests.JuniorShirtReadsVerifiedCompanyUnitAndRawGstDetails` |
| Windows desktop build | Build succeeded, 0 warnings, 0 errors |
| Browser Vitest | 13 files passed, 80 tests passed, 0 failed |
| TypeScript | `pnpm exec tsc --noEmit` passed |
| Browser lint | Failed: 81 errors, 59 warnings |

The lint failure is `react-hooks/set-state-in-effect`: `Calling setState synchronously within an effect can trigger cascading renders`. Examples are `app\(admin)\admin\analytics\page.tsx:43:5`, `app\(agent-order)\agent\order\new\[id]\page.tsx:205:5` and `app\(agent-order)\agent\order\orderform\page.tsx:69:9`. No frontend source file was changed in this phase. No separate browser realtime suite was rerun in this pass; the Phase 4A baseline had 7 realtime passes, and the current browser evidence is the complete 80-test Vitest run.

## 12. Files added or changed

- [Approval test](../../backend/apps/tally/test_approval.py): exact cross-company approval status.
- [Operating-mode tests](../../backend/apps/tally/test_operating_modes.py): no ledger job for local work and current-zero versus missing snapshot regression.
- This report and the separate Phase 5 gap analysis.

No product source file was changed for Phase 4B. Generated Graphify artifacts are expected to be dirty and are refreshed after the final edits.

## 13. Acceptance checklist

- Verified standalone local sale, split dispatch, invoice detail, dashboard and analytics remain Tally-free.
- Verified local work continues while Tally synchronization and connector credentials are unavailable.
- Verified a zero-row current snapshot is distinct from a missing or pending snapshot.
- Verified cross-company approval returns HTTP 403.
- Verified full PostgreSQL, SQLite, focused, historical/cutover, Flutter, connector, desktop, Vitest and TypeScript checks.
- Frontend lint remains failed by pre-existing errors.
- Phase 4B is a **CONDITIONAL PASS** for synthetic development. Production switching, actual migration, live Tally reads and outbound writes remain on hold.
