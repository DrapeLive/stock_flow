# Phase 12D1 — Incremental master synchronization

1 December 2026 · **CONDITIONAL PASS for synthetic development** · **Production NO-GO**

The disposable provider exercised verified full baseline publication, bounded native master changes, fingerprint-filtered complete extraction, explicit retirement and interrupted-window recovery. The installed XML and ODBC adapters retain their existing capabilities. Phase 12D2 may proceed as separately authorized synthetic work. Production remains gated on installed-provider verification, unresolved Phase 12A capacity findings, Phase 12D3 scale and the final integration and lifecycle regression. [Executed evidence](examples/PHASE_12D1_SYNTHETIC_INCREMENTAL_MASTER_SYNCHRONIZATION.json) · [Phase 12 roadmap](PHASE_12_COMPLETE_INTEGRATION_AND_PERFORMANCE_GAP_ANALYSIS.md)

## Source audit and reuse

Ponytail review led to one additive checkpoint table and one nullable field on the existing batch receipt. The existing worker, scheduler, fleet claim, backend services and recovery model carry the new protocol. The dependency and capacity measurements use the same master publishers as the established refresh path.

| Area | Existing behavior and Phase 12D1 integration |
| --- | --- |
| Windows extraction | `ITallyDataSource` already exposes ordinary complete groups, ledgers, stock, units, voucher types and GST registrations. Production implementations keep those existing paths. The XML adapter verifies the company separately, uses MasterID for exact voucher detail, and compares GUID and AlterID across voucher metadata/detail. A successful transport or a fallback identity supplies insufficient evidence for a master checkpoint. [XML adapter](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/XmlTallyDataSource.cs) · [ODBC adapter](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Odbc/OdbcTallyDataSource.cs) |
| Scheduler and recovery | The connector claims the existing managed master request, uses the original fleet installation and window, and reuses HTTP retries. The fixture path runs under the existing SQLite fleet-worker mutex and respects the protected ledger and invoice journals. A confirmed restart uses the server's original request and window to close a committed publication or fail an uncommitted attempt. The next claim reads committed checkpoints from the backend. Expiry or loss of heartbeat alone leaves the window held. [Connector sync](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallySyncService.cs) · [Fleet worker](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/FleetWorker.cs) · [Fleet fences](../../backend/apps/tally/fleet.py) |
| Runs and publication | Legacy master upload endpoints write groups, masters and ledger snapshots during upload. The synthetic protocol stages isolated payloads in the existing batch receipts and blocks their use through the legacy endpoints. Finalization reuses the existing Brand transaction, run lock, master upserts, customer association, configuration refresh and incident enqueue. The run holds master evidence and carries no financial snapshot authority. [Existing synchronization services](../../backend/apps/tally/services.py) · [Verified master publication](../../backend/apps/tally/master_sync.py) |
| Readiness and history | The latest completed full master run remains the projection anchor. Each component supplies its own source observation time and tested identity membership. Customer and account checks include ledger and group evidence. Stock checks include the unit and, where relevant, the stock group. Missing or cyclic ancestry and contradictory inherited HSN hold dependent records. Current GST registration selection observes the same evidence. Protected approvals, original receipts, archive access and physical inventory retain their existing safeguards. [Readiness](../../backend/apps/tally/dispatch_readiness.py) · [Stock mapping](../../backend/apps/tally/stock_mapping.py) · [Customer publication](../../backend/apps/tally/customer_workflow.py) |

## Provider contract

The enabled test profile is **StockFlow isolated fixture, version 1, synthetic transport**. The backend gate requires both explicit test settings and the verified loopback disposable PostgreSQL identity. The exact observed company GUID, source component, epoch and normalization version bind every capture. A native window is lower-exclusive and upper-inclusive. Each object has a GUID and changes are strictly sorted by marker and GUID. A frozen window supplies an independent detail count and terminal digest. Upload pages carry the original window, fixed bounds and their position. The backend verifies manifest, page and terminal counts, hashes, identity uniqueness and order. Empty terminal pages are valid. A cancellation or deletion requires an explicit provider event. A lower cursor or reset requires a new compatible full baseline.

Installed Tally edition, build, transport, company and per-object guarantees remain **unverified** for native incremental extraction and verified complete pagination. Tally documents Creation ID and Alteration ID for its internal synchronization, and Edit Log records some deletions. Third-party ordinary XML still needs independent ordering, deletion, snapshot, reset and pagination verification. The current voucher `fromAlterId` parameter is unused in the XML request builders. ODBC explicitly rejects company-GUID verification, vouchers and bill allocations. XML keeps its existing per-endpoint serialization, 30-second default deadline and 8 MiB response limit. Backend upload pages are capped at 500 records and 8 MiB. Upload batching does not increase the provider export ceiling. [Tally synchronization FAQ](https://help.tallysolutions.com/tally-prime/data-management/synchronisation-faq-tally/) · [Tally Edit Log](https://help.tallysolutions.com/edit-log-activities/) · [Tally collection attributes](https://help.tallysolutions.com/collection-definition-attributes/) · [XML transport](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/XmlTallyDataSource.cs)

## Strategies and checkpoint invariants

- **Full.** All seven master components declare complete coverage. A verified baseline starts in the current Brand, dataset, technical generation, verified GUID and workspace revision. Old unverified master rows cannot create a checkpoint. Known omitted records require explicit retirement evidence before a replacement baseline can commit.
- **Native.** Only covered components advance. Exact prior publication, source epoch, normalization and cursor are required. Groups, stock groups and units apply before ledgers and stock. Changed group ancestry is re-evaluated for dependent customer associations. Held and explicitly retired records remain in storage for history and mapping review.
- **Fingerprint.** A complete authorized extraction computes a deterministic digest of the active GUID-to-record-fingerprint map. Only changed details and explicit retirement events accompany its coverage count and digest. The backend reconstructs and compares the result before commit. Ordinary observation timestamps, raw XML containers and AlterID are excluded from the material comparison. Decimal DTOs retain their specified precision and GST child rates are canonicalized. Fallback still extracts every record. It reads committed transport fingerprints to avoid redundant upload and requires an independently complete source scope.

The additive `0052_master_checkpoints` migration retains the existing batch identity and adds nullable staged payload plus one checkpoint row per connection, workspace revision and component. Baseline and last publication references retain the full and incremental times, while the checkpoint stores provider/epoch scope, cursor, manifest digest, canonical evidence and a recovery reason when a legacy refresh invalidates proof. Both the delta and checkpoint commit in one transaction. A failed or interrupted publication leaves the preceding projection and checkpoint intact. The migration adds no inferred evidence and refuses a downgrade with retained checkpoint or staged page evidence. [Migration](../../backend/apps/tally/migrations/0052_master_checkpoints.py)

Same-company restoration was rehearsed through the Phase 12C compound lifecycle. The old generation had its own verified checkpoint at cursor 3. The new generation rejected that exact run and cursor, rejected a mismatched company GUID, completed a fresh full baseline, and accepted a synthetic change on the restored ledger. The original verified CREATE job and historical hashes were preserved. Current financial capture and restored voucher/bill reporting passed with the exact continuation proof. The scoped authorization probe returned the single permitted ledger with 0, 50 and 200 additional unpermitted ledgers. Its elapsed times were 62.6, 72.2 and 83.3 ms, with 2, 1 and 1 SQL executions respectively. These are single synthetic timings, with extra rows lacking a qualifying customer association. [Restored financial authority](../../backend/apps/tally/financial_capture.py) · [Lifecycle experiment](../../backend/apps/tally/test_compound_lifecycle.py)

## Matched PostgreSQL master workloads

Two fixtures used 500 and 2,500 ledgers **and** stock masters. Both had six additional prerequisite records in the full capture. Each wave used the same evolving set. The figures cover start, page uploads and finalization. Fixture extracted records and JSON bytes count the generated source data. Lock hold measures the first Brand lock acquisition through commit. The JSON artifact has stage timings, upload pages and bytes, SQL writes and full per-wave results.

| Size per component | Strategy | Extracted rows | Uploaded DTO rows | Upload bytes | Finalization SQL | Total | Brand lock through commit |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 500 | Full | 1,006 | 1,006 | 234,082 | 5,150 | 30.02 s | 22.05 s |
| 500 | Native unchanged | 0 | 0 | 1,103 | 46 | 0.85 s | 0.33 s |
| 500 | Native 1% | 10 | 10 | 3,538 | 107 | 1.55 s | 0.86 s |
| 500 | Native 5% | 50 | 50 | 13,208 | 247 | 2.39 s | 1.40 s |
| 500 | Native 10% | 100 | 100 | 25,783 | 422 | 4.81 s | 2.77 s |
| 500 | Fingerprint unchanged | 1,000 | 0 | 1,325 | 46 | 1.65 s | 0.54 s |
| 500 | Fingerprint 1% | 1,000 | 10 | 4,110 | 107 | 1.90 s | 0.83 s |
| 500 | Fingerprint 5% | 1,000 | 50 | 14,820 | 247 | 3.92 s | 1.89 s |
| 500 | Fingerprint 10% | 1,000 | 100 | 28,345 | 422 | 4.58 s | 2.86 s |
| 2,500 | Full | 5,006 | 5,006 | 1,160,139 | 25,157 | 145.56 s | 114.85 s |
| 2,500 | Native unchanged | 0 | 0 | 1,103 | 46 | 1.12 s | 0.61 s |
| 2,500 | Native 1% | 50 | 50 | 13,108 | 247 | 2.80 s | 1.88 s |
| 2,500 | Native 5% | 250 | 250 | 61,558 | 947 | 7.02 s | 5.50 s |
| 2,500 | Native 10% | 500 | 500 | 124,683 | 1,822 | 14.04 s | 10.46 s |
| 2,500 | Fingerprint unchanged | 5,000 | 0 | 1,327 | 46 | 1.66 s | 0.94 s |
| 2,500 | Fingerprint 1% | 5,000 | 50 | 15,082 | 247 | 2.85 s | 1.96 s |
| 2,500 | Fingerprint 5% | 5,000 | 250 | 68,732 | 947 | 6.93 s | 4.91 s |
| 2,500 | Fingerprint 10% | 5,000 | 500 | 136,607 | 1,822 | 14.01 s | 9.94 s |

No-change native and fingerprint publications updated two checkpoint rows and issued zero ledger or stock master writes. The same publisher performed the master mutations at both sizes. Across two 2,500-per-component measurements the full Brand hold ranged from 51.60 s to 114.85 s while other verification jobs used the same workstation. The full and larger-delta holds remain capacity blockers. In single synchronized overlap samples, order creation rose from 71 ms to 730 ms and packing from 117 ms to 1,101 ms. Both requests succeeded and the protected stock remained unchanged. Provider deadlines and peak connector memory at these population sizes, provider call latency, checkpoint disk footprint, sustained queue behavior, and 5,000+ master sizes remain open. The test generates source windows in-process. The pre-change 500-ledger batch sweep also passed and covers the legacy import. [Executable benchmark](../../backend/apps/tally/test_master_sync.py) · [Existing Phase 12A benchmark](examples/PHASE_12A_SYNTHETIC_PERFORMANCE_AND_CONCURRENCY.json)

## Files and regression scope

- Master persistence and protocol changes are in `models.py`, migration `0052_master_checkpoints.py`, `master_sync.py`, `serializers.py`, `services.py`, `views.py`, `urls.py`, `scheduling.py`, `fleet.py` and `fleet_views.py`.
- Current master consumers are `stock_mapping.py`, `dispatch_readiness.py`, `admin_health.py`, `customer_workflow.py` and `financial_capture.py`.
- Windows changes are in `SyntheticMasterSync.cs`, `TallySyncService.cs`, `FleetWorker.cs`, `TallyBackendClient.cs` and the desktop's existing polling entry point. Tests are in `test_master_sync.py`, the opt-in `test_compound_lifecycle.py` branch and `SyntheticMasterSyncTests.cs`.
- Tests used disposable PostgreSQL or SQLite and mocked Windows provider and financial transports. The Phase 12C compound rehearsal recorded zero unauthorized accounting operations and zero real pushes. Phase 0 holds remained in force. No commit, push or deployment was performed.

### Executed commands

Run the backend commands from `backend` with the disposable `phase0_isolated_settings` harness. Each PostgreSQL workload used its own test database in the verified loopback cluster. The harness uses a memory broker, disables test imports and accounting writes, and sets `STOCKFLOW_RUN_LOCAL_TALLY_READONLY=0`. The historical guarded runner uses the exact isolated `test_stockflow_phase0` database name.

| Check | Command or exact suite selection |
| --- | --- |
| Master correctness, locking, migration and recovery | `test.ps1 -Postgres apps.tally.test_master_sync` |
| Matched master workloads | `test.ps1 -Postgres apps.tally.test_master_sync.MasterSyncTests.test_matched_master_workloads` with `STOCKFLOW_PHASE10C_BENCHMARK=phase12` and separate runs of `STOCKFLOW_PHASE12D1_BENCHMARK=500` and `2500` |
| Legacy 500-ledger baseline | `test.ps1 -Postgres apps.tally.test_scheduler_performance.SchedulerPerformanceTests.test_master_batch_sizes` with `STOCKFLOW_PHASE10C_BENCHMARK=phase12` |
| Broad backend | `test.ps1 -Postgres apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 2 --parallel 4`, and the same app list without `-Postgres` or `--parallel` for SQLite |
| Historical and cutover | `test.ps1 -Postgres apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover apps.business.test_synthetic_attribution` and `test.ps1 -Postgres apps.business.test_initial_cutover` |
| Lifecycle and notification | `test.ps1 -Postgres apps.tally.test_lifecycle_verification apps.tally.test_activation apps.tally.test_company_lifecycle apps.tally.test_switching_readiness apps.tally.test_operating_modes apps.tally.test_approval apps.tally.test_ledger_readback apps.notification.tests` |
| Fleet and fifth Windows bridge | `test.ps1 -Postgres apps.tally.test_scheduler_verification apps.tally.test_fleet apps.tally.test_scheduling` with `STOCKFLOW_PHASE10C_DOTNET_ROUNDTRIP=1` |
| Financial publication, accounting recovery and four Windows bridges | Repeat the Phase 12C financial and protected-accounting command with the Phase 7B, 7C, 8B and 9B bridge flags. [Exact suite labels and flags](PHASE_12C_COMPLETE_LIFECYCLE_AND_SECURITY_VERIFICATION_REPORT.md) |
| Commercial and compound lifecycle | `test.ps1 -Postgres apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase12b_continuous_commercial_workflow` with the Phase 12B rehearsal flag. Separately run `.test_phase12c_unknown_second_invoice_prevents_retirement` and `.test_phase12c_populated_company_lifecycle` with the same class prefix and the Phase 12C rehearsal flag. The restored incremental variant sets `STOCKFLOW_PHASE12D1_RESTORATION=1`. |
| Model and schema shape | `makemigrations --check --dry-run` and `sqlmigrate tally 0052` with and without `--backwards`. The PostgreSQL migration test exercises the populated upgrade and the recorded-evidence downgrade refusal. |
| Windows | `dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore`, `dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-build --filter 'FullyQualifiedName~OptionalInvoiceRecoveryTests|FullyQualifiedName~LedgerSafetyTests'`, and `dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore` |
| Browser and Flutter | `npm run test:run -- --maxWorkers=2 --testTimeout=25000`, `npx --no-install tsc --noEmit`, targeted ESLint, and the Phase 12C `flutter test --no-pub` and `flutter analyze --no-pub` file selections. [Exact client selections](PHASE_12C_COMPLETE_LIFECYCLE_AND_SECURITY_VERIFICATION_REPORT.md) |

### Regression results

Suites below ran separately and overlap. The discovery totals should be read per row.

| Run | Discovered | Passed | Failed | Skipped |
| --- | ---: | ---: | ---: | ---: |
| Focused PostgreSQL master suite | 8 | 7 | 0 | 1 |
| Interrupted-window timing rerun | 1 | 1 | 0 | 0 |
| Matched PostgreSQL benchmark at 500 per component | 1 | 1 | 0 | 0 |
| Matched PostgreSQL benchmark at 2,500 per component | 1 | 1 | 0 | 0 |
| Legacy master batch-size sweep | 1 | 1 | 0 | 0 |
| Broad PostgreSQL | 985 | 947 | 0 | 38 |
| Broad SQLite | 985 | 754 | 0 | 231 |
| Historical and database role | 44 | 44 | 0 | 0 |
| Initial cutover | 15 | 15 | 0 | 0 |
| Lifecycle, readiness and notification | 110 | 110 | 0 | 0 |
| Financial and protected accounting with four Windows bridges | 40 | 40 | 0 | 0 |
| Scheduling and fleet with fifth Windows bridge | 13 | 13 | 0 | 0 |
| Backend equivalence and compatibility | 32 | 32 | 0 | 0 |
| Existing dispatch overlap | 1 | 1 | 0 | 0 |
| Phase 12B continuous workflow | 1 | 1 | 0 | 0 |
| Phase 12C lifecycle | 1 | 1 | 0 | 0 |
| Phase 12C lifecycle with prior and restored 12D1 checkpoints | 1 | 1 | 0 | 0 |
| Phase 12C unknown CREATE retirement rejection | 1 | 1 | 0 | 0 |
| Windows connector | 342 | 340 | 0 | 2 |
| Windows invoice and ledger recovery, filtered rerun | 117 | 117 | 0 | 0 |
| Browser Vitest | 88 | 88 | 0 | 0 |
| Selected Flutter tests | 73 | 73 | 0 | 0 |

The desktop build and targeted Flutter analysis passed. TypeScript checking passed and targeted ESLint returned one warning and zero errors. Model consistency reported no pending migrations. PostgreSQL forward SQL adds a nullable JSONB batch column, the checkpoint table, its unique scope and foreign keys. Reverse SQL removes those objects after the migration's data-retention check. The executed migration test preserved the populated legacy rows and refused rollback after a verified checkpoint was committed. Graphify was refreshed and `git diff --check` passed.

## Phase 12D2 prerequisites and plan

1. Obtain separate synthetic implementation authorization. Extend the existing managed work and financial capture envelope only for a frozen, exact-company voucher history stream. Treat voucher GUID as the stable voucher identity and verify source versions, cancellation and deletions independently. Require stable entry/allocation identity evidence within each voucher version before accepting removals or replacement entries.
2. Reuse staged financial batches, voucher history publication and reporting selectors. Produce immutable voucher versions with entries and bill allocations. Keep protected original execution receipts, approved snapshots, reconciliation decisions, retained versions and authorized archives independent of the latest version. Commit the exact version set and covered checkpoint together under the established workspace and fleet fence.
3. Reconcile independently captured outstanding and ledger balances by company, ledger, currency and as-of boundary. Exercise exact replay, late recovery from the last committed window, resets, a full reference comparison, and same-company restore. Keep mismatched or unsupported accounting evidence held. Follow with Phase 12D3 capacity measurements and the mandatory final integration and lifecycle regression. [Financial capture](../../backend/apps/tally/financial_capture.py) · [Voucher history](../../backend/apps/tally/voucher_history.py) · [Financial reporting](../../backend/apps/tally/financial_reporting.py)
