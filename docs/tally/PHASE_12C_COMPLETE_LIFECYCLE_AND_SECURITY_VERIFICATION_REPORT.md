# Phase 12C complete lifecycle and security verification

Rehearsal date is 1 December 2026. The fixtures use a verified disposable loopback PostgreSQL instance, temporary Windows SQLite journals and mocked transports. Phase 0 outbound holds continue to apply.

**CONDITIONAL PASS for synthetic development.** The negative branch held the unknown CREATE and rejected retirement. The eligible branch completed A → B → restored A → standalone with exact fleet drain, archive isolation and stock preservation. The restored StockFlow customer can receive fresh financial evidence under its new generation. Phase 12D is ready for separately authorized synthetic development. Physical-device and installed-provider scenarios remain release gates. Production remains **NO-GO**.

## Independent audit and reuse

| Boundary | Source contract |
| --- | --- |
| Historical ownership | The read-only manifest records evidence and exact relationship roots. The signed execution uses independent reviewer and executor logins, a frozen checkpoint, exact source/destination and operation IDs, and a per-transaction permit. Unknown and conflicting legacy roots remain unassigned. [Historical analysis](../../backend/apps/business/historical_ownership.py) · [Execution](../../backend/apps/business/historical_execution.py) · [Initial cutover](../../backend/apps/business/initial_cutover.py) |
| Retirement | Readiness classifies commercial work and distinguishes outstanding balance information from unresolved accounting work. The signed synthetic grant binds the actor, current dataset/connection/revision, fresh identity challenge, readiness fingerprint and the exact fleet pause and digest. The executor rechecks the protected state under the Brand lock. [Readiness](../../backend/apps/tally/switching_readiness.py) · [Retirement](../../backend/apps/tally/company_lifecycle.py) |
| Preparation and reactivation | Preparation credentials supply identity observation only. Activation checks the sealed projection, creates or restores the exact dataset, publishes customer and group evidence, and advances workspace provenance. Restored customer ledger pointers use a new generation while historical ledgers and their references remain retained. [Activation](../../backend/apps/tally/activation.py) · [Operating scope](../../backend/apps/tally/operating_scope.py) · [Commercial datasets](../../backend/apps/business/datasets.py) |
| Fleet and recovery | Server census, pause, per-installation acknowledgments and provider windows jointly gate drain. Started work and possible sends stay held until positive evidence clears them. An original report or authoritative publication can recover within its exact protected boundary. [Fleet](../../backend/apps/tally/fleet.py) · [Scheduling](../../backend/apps/tally/scheduling.py) · [Windows protected journal](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Data/SqliteLedgerJournal.cs) |
| Accounting, finance and history | Historic approvals, original claim/receipt, voucher versions and bill rows retain the original connection. Current financial selection requires the new generation and shared-read/writer ordering from 12A. Archived reports and diagnostic detail have read-only access scoped by current membership and exact preserved identity. [Execution](../../backend/apps/tally/invoice_rehearsal.py) · [Reconciliation](../../backend/apps/tally/invoice_reconciliation.py) · [Financial archive](../../backend/apps/tally/financial_archive.py) · [Incident authorization](../../backend/apps/tally/incident_delivery.py) |
| Database integrity | Protected relationship triggers fence commercial roots and ownership. Lifecycle permits use authenticated `session_user`, exact transaction and backend PID, plus approved context and replay identifiers. The verification concerns ordinary and delegated fixture roles. Protection against a privileged database administrator is outside this contract. [Relationship guards](../../backend/apps/business/migrations/0005_commercial_relationship_guards.py) · [Lifecycle writer guard](../../backend/apps/tally/migrations/0045_lifecycle_authority.py) |

Ponytail reuse keeps the existing Phase 12B customer, stock, order, two-shipment and sealed Windows invoice fixture. The new compound test calls existing lifecycle, fleet and archive entry points. Existing historical SQL and database role fixtures cover deliberate rejection without bypassing integrity constraints. The actor on a lifecycle grant authorizes and executes the synthetic operation. Phase 2 historical execution separately enforces two independent reviewer logins and a third executor role.

### Confirmed restoration defect

The StockFlow-originated buyer retained the same customer, verified ledger GUID and original CREATE receipt after restoration. Its reciprocal ledger row correctly moved to the new technical connection. An actual fresh complete master publication marked the association active, and the balance upload still returned HTTP 400 with `ledger_attribution_unverified`. The capture check and the report, balance, bill and voucher selectors independently required a verified CREATE job in the current connection. Such a job would conflict with retaining the original execution in the archived connection.

The corrected path verifies the original positive CREATE against the same tenant, commercial dataset, customer and company GUID from the retired connection. It also requires the exact signed activation and protected per-ledger continuation evidence, reciprocal current links and a fresh matching ledger and group from the current completed master run. Capture additionally checks the current run's connector against the master publisher. The active report and detail selectors reuse that scope. Existing imported-customer and directly verified CREATE paths retain their original checks. Original jobs, authorizations, snapshots and receipts stay archived. The change does not enqueue any CREATE or enable any provider operation. The added SQL proof applies inside the existing publication transaction or read fence. Its cost on representative restored populations remains a Phase 12D measurement. [Capture and scoped proof](../../backend/apps/tally/financial_capture.py) · [Report selector](../../backend/apps/tally/financial_reporting.py) · [Bills and voucher history](../../backend/apps/tally/voucher_history.py)

## Historical attribution and initial cutover

The historical analyzer rerun covered verified, corroborated, insufficient and conflicting ownership. It retained the exact customer, orders, split shipments and invoice graph. Names, GSTIN and current ledger mapping could not supply missing historical authority. The unanchored legacy customer remained present and unassigned.

Two authenticated reviewer sessions sealed the same source/destination scope and hashes. The dedicated executor attributed five synthetic roots. Its before and after preservation digests matched. A changed-evidence request was rejected. Separate disposable tests covered cross-tenant relationships, immutable historical ownership, wrong execution identity, fabricated audit evidence, ordinary SQL writers, and rollback and downgrade guards. Exact execution replay follows the existing audit contract for the operation. The captured evidence contains actual analysis, role-bound execution, same-company and different-company initial cutovers, unanchored-source refusal and rollback followed by forward recovery. [Historical evidence](examples/PHASE_12C_COMPLETE_LIFECYCLE_AND_SECURITY_VERIFICATION.json) · [Phase 2D verification](PHASE_2D_COMPLETE_MIGRATION_VERIFICATION_REPORT.md) · [Role tests](../../backend/apps/business/test_synthetic_attribution.py)

## Negative retirement branch and exact drain

The negative branch recreates the Phase 12B unknown second invoice through its protected possible-send checkpoint. The outcome stays at `NEEDS_REVIEW`, `OUTCOME_UNKNOWN`, attempt one, with the same claim digest and no voucher identity. A separate order placed and packed through the API also blocks retirement. The fleet records a possible send, one unreachable enrolled installation and an unredeemed invitation. The resulting refusal includes `UNKNOWN_VOUCHER_OUTCOME`, `UNRESOLVED_INVOICE_JOB`, `PACKED_UNDISPATCHED_ORDER` and `FLEET_DRAIN_REQUIRED`. Company A remains active at revision 1.

The independent eligible branch uses positive accounting reports. It retains the original Optional CREATE and Regular observation, records and settles the later material discrepancy via separate authorization, and publishes original outstanding, opening/closing and voucher/bill history before retirement. Financial balances are historical information. Retiring a populated source exercises scope-locked authorization, rollback after an injected audit failure, and idempotent recovery of the exact retired result.

The eligible branch enrolled three independent installations. One was idle, one had an admitted master run and an open provider window, and one had no acknowledgment. Retirement authority was refused until the original installer completed its staged run, the committed publication recovered its lost acknowledgment, and all three installations acknowledged the exact pause. A different installation could not finalize the run. Stale and conflicting acknowledgments and a stale grant from a cancelled pause were rejected. The fresh signed grant rejected the wrong actor, purpose and expired signature. An audit write failure rolled back retirement, including source authorization and workspace revision. The exact successful grant replay returned the same outcome.

Companion Windows and backend fixtures cover lost master claims, expired unstarted recovery with positive idle proof, started windows remaining held, retained accounting reports, and approved credential replacement. Both an unredeemed invitation and a missing acknowledgment block drain. Enrollment and DPAPI alone supply no evidence of physical machine uniqueness. [Fleet exercises](../../backend/apps/tally/test_fleet.py) · [Phase 10B limitations](PHASE_10B_FLEET_PAUSE_DRAIN_AND_RECOVERY_REPORT.md)

## Compound A → B → A → standalone

| Transition | Workspace revision | Verified result |
| --- | ---: | --- |
| Retire Company A | 2 | A's dataset is archived, connector revoked and workspace unavailable. Three exact fleet acknowledgments bind to the retirement grant. |
| Activate Company B | 3 | B has A's display name and a distinct verified GUID, dataset and technical connection. A's customers, orders, assignments and balances stay outside current scope. B needs its own operational identity and accounting setup before dispatch. |
| Retire Company B | 4 | B's own fleet drains and its data is archived under its verified company. |
| Restore Company A | 5 | A's original dataset, customer, order, two shipments and invoices retain their identities. The new technical connection and operational ledger are distinct. Current finance remains unavailable until the new complete master and financial captures pass. |
| Retire restored A | 6 | A's second technical connection retires through a new exact drain. Both generations retain independent archive evidence. |
| Activate standalone | 7 | Explicit signed preparation and activation create the standalone workspace. Customer, order, packing and dispatch APIs work and create standalone invoices. The workspace has no active Tally authority. |

B's ordinary sale consumes one shared three-piece set. The opening size availability after A's sales is eight sets, B reduces it to seven, restoration leaves it at seven, and standalone dispatch consumes two more sets. Other sizes, variant and QR identities, product images, selling prices and permanent agents remain unchanged. The evidence records exact protected customer, order, shipment, invoice, job, original receipt, reconciliation, balance, bill and voucher-version hashes. Those hashes match through restore and the final standalone operation. [Compound evidence](examples/PHASE_12C_COMPLETE_LIFECYCLE_AND_SECURITY_VERIFICATION.json)

Archived A holds INR 680.00 outstanding and INR 700.00 closing, a USD zero, INR 639.50 pending and the original voucher and executed receipt. B publishes INR 220.00 only in its own workspace. A's restored StockFlow buyer receives HTTP 400 before a fresh master run even though its restored reciprocal association is active. After verification it receives INR 540.00 outstanding, INR 123.00 opening, INR 580.00 closing, INR 90.00 pending and an INR 10.00 receipt. The authorized assigned agent and tenant administrator see equal current currency results.

## Archived authority and delayed work

While B is active, the tenant administrator reads A's archive by exact dataset, connection, capture and record ID. The archive retains two independent acknowledgments of the original incident revision and the original settlement and execution evidence. The current agent receives 403 and the unrelated tenant receives 404. The scoped platform administrator, prior/unassigned agent, and membership revocation during archive readers run in the companion financial lifecycle matrix. Archived action and acknowledgment routes retain their denial. Historical reads do not create work.

The stale draft receives 409. Retired credentials, invoice and ledger reports, master batches, financial finalization, provider window completion and fleet acknowledgment receive 401. A current enrolled installation sending an old capture ID receives 404. The exact original completed accounting replay is denied at the current connector check. The old realtime ticket and event lose visibility. Superseded notification work cannot make a new delivery or expose actionable archive navigation. Unrelated tenant creation progresses while the original tenant's retirement lock is held.

The compound fixture uses distinct mock Windows processes for the original receipt and a read-only Regular observation, plus persisted fleet publication, backend retry and audit rollback boundaries. Lifecycle replay is exercised through fresh requests and existing service transactions. Process termination at every backend lifecycle step was outside the combined run. The other journal crash and replacement cases are separate protected regressions. The clients used widget and browser test fixtures with workspace change and stale response handling. Physical-device, full fleet final verification and installed provider rehearsals remain open.

## Regression and reproduction

| Suite | Discovered | Passed | Failed | Skipped |
| --- | ---: | ---: | ---: | ---: |
| Phase 12C compound lifecycle | 1 | 1 | 0 | 0 |
| Phase 12C unknown CREATE retirement rejection | 1 | 1 | 0 | 0 |
| Historical ownership, binding, migrations and reviewer/executor roles | 44 | 44 | 0 | 0 |
| Populated initial cutover | 15 | 15 | 0 | 0 |
| Historical evidence export rerun | 14 | 14 | 0 | 0 |
| Initial cutover evidence export rerun | 4 | 4 | 0 | 0 |
| Lifecycle, protected writer, accounting readiness and notifications | 110 | 110 | 0 | 0 |
| Financial lifecycle, protected accounting, reconciliation and four Windows bridges | 40 | 40 | 0 | 0 |
| Scheduler and fleet including the fifth Windows bridge | 13 | 13 | 0 | 0 |
| Phase 12B continuous fixture | 1 | 1 | 0 | 0 |
| Phase 12A financial equivalence, authorization and incident fences | 32 | 32 | 0 | 0 |
| Phase 12A shared report with dispatch and packing overlap | 1 | 1 | 0 | 0 |
| Phase 12A mixed-workload compatibility | 1 | 1 | 0 | 0 |
| Broad PostgreSQL | 977 | 940 | 0 | 37 |
| Broad SQLite | 977 | 754 | 0 | 223 |
| Windows ordinary connector | 339 | 337 | 0 | 2 |
| Windows invoice recovery | 69 | 69 | 0 | 0 |
| Windows ledger recovery | 48 | 48 | 0 | 0 |
| Flutter widget and API-client checks | 73 | 73 | 0 | 0 |
| Browser Vitest | 88 | 88 | 0 | 0 |

The broad runs discover two additional opt-in Phase 12C tests. They skip both, and the standalone opt-in verification runs them. SQLite also skips PostgreSQL-specific roles and locking. The broad PostgreSQL run uses no Phase 2 role-provision flags and leaves Windows and benchmark opt-ins off. Separate runs exercise all five Windows bridges and all applicable role rehearsals. The ordinary Windows run skips its opt-in loopback fleet bridge and live provider test. Counts overlap across runs.

Django reported no migration changes. The code change consolidates existing financial ledger authorization across capture and current reads, including bill and voucher history. The desktop build, TypeScript and Flutter targeted analysis passed. Targeted ESLint returned zero errors and the existing unused-argument warning in the browser incident test. Browser and Flutter scenarios used fixture API responses. The Windows worker and backend used the same A invoice from the compound fixture. Physical-device, installed-provider and production checks remain open.

The mixed-workload rerun overlapped the regression workload on the same workstation. Its three waves took 8.98 s, 7.51 s and 7.56 s. Agent financial reads used 14, 15 and 15 SQL executions. The waves left 5, 7 and 9 pending diagnostic work rows. These observations verify the shared reader and writer paths under local contention. A matched capacity run with restored ledgers is still required.

Exploratory runs corrected fixture assumptions. The Phase 2 SQL installer correctly refused a new scratch alias because it requires an exact database name. A test alias also overlapped a previous teardown and was replaced with its own scratch namespace. The readiness fixture reused a legacy shipment in other tests, so the compound fixture now retains the original shipment and creates a separate packed order via the API for the negative branch. The new company needs positive current enrollment evidence and the existing administrator recorded GUID before accounting configuration can authorize dispatch. A preparation credential can inspect workspace status while invoice work remains held. Restoration builds its verified projection from linked customer identities and their exact group ancestry. Historical accounting and local group labels are retained separately from that verified projection.

Run the commands against the verified temporary cluster used by Phase 12A and Phase 12B. The existing harness uses a loopback database, the memory broker, empty notification credentials and outbound write flags set to false. Use the original approved scratch database name for Phase 2 role provision. Dedicated test namespaces isolate the newer non-role runs.

```powershell
# From backend/
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY='0'
$env:PYTHONUNBUFFERED='1'
$env:STOCKFLOW_PHASE12C_REHEARSAL='1'
$env:STOCKFLOW_PHASE10C_BENCHMARK='phase12'
$suite='apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests'
& "$r/12c-core/test.ps1" -Postgres "$suite.test_phase12c_populated_company_lifecycle" --verbosity 1 --keepdb
& "$r/12c-negative-proof/test.ps1" -Postgres "$suite.test_phase12c_unknown_second_invoice_prevents_retirement" --verbosity 1 --keepdb
```

The full applicable suite labels, four accounting bridge flags, fleet loopback flag, native connector filters, Flutter checks and browser switches follow the prior verified commands. The Phase 12C test flags apply to the two opt-in compound cases only. [Phase 12B commands](PHASE_12B_COMPLETE_COMMERCIAL_WORKFLOW_AND_RECOVERY_REPORT.md#commands-and-regression-results) · [Phase 12A commands](PHASE_12A_PERFORMANCE_REMEDIATION_AND_CONCURRENCY_REPORT.md#exact-commands)

```powershell
# From backend/ in a separate shell with the opt-in compound flag unset
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY='0'
$env:PYTHONUNBUFFERED='1'
$apps='apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification'.Split()
& "$r/12c-pg/test.ps1" -Postgres @apps --verbosity 2 --parallel 4
& "$r/11b-final-sqlite/test.ps1" @apps --verbosity 1
& "$r/12c-lifecycle/test.ps1" -Postgres apps.tally.test_lifecycle_verification apps.tally.test_activation apps.tally.test_company_lifecycle apps.tally.test_switching_readiness apps.tally.test_operating_modes apps.tally.test_approval apps.tally.test_ledger_readback apps.notification.tests --verbosity 2
& "$r/11b-acceptance/makemigrations.ps1" -Postgres --check --dry-run
$env:STOCKFLOW_PHASE10C_BENCHMARK='phase12'
& "$r/12c-measure/test.ps1" -Postgres apps.tally.test_scheduler_performance.SchedulerPerformanceTests.test_phase12_mixed_commercial_workload --verbosity 2
Remove-Item Env:STOCKFLOW_PHASE10C_BENCHMARK

# The exact approved disposable alias is test_stockflow_phase0.
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY="$r/db"
$env:STOCKFLOW_PHASE2C_REHEARSAL='1'
& "$r/history/test.ps1" -Postgres apps.business.test_initial_cutover --verbosity 2
Remove-Item Env:STOCKFLOW_PHASE2C_REHEARSAL
& "$r/history/test.ps1" -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 2 --reverse

$env:STOCKFLOW_PHASE2C_REHEARSAL='1'
$env:STOCKFLOW_PHASE2C_EXPORT_EXAMPLE='1'
$env:STOCKFLOW_PHASE2D_EXPORT_EXAMPLE='1'
$initial='apps.business.test_initial_cutover.InitialCutoverTests'
& "$r/history/test.ps1" -Postgres "$initial.test_atomic_same_company_cutover_preserves_customer_identity" "$initial.test_preparing_mock_destination_only_appears_at_commit" "$initial.test_ambiguous_legacy_population_remains_visible_and_blocks_review" "$initial.test_lifecycle_failure_audit_rollback_and_forward_recovery_pause" --verbosity 1
$env:STOCKFLOW_PHASE2A_EXPORT_EXAMPLE='1'
$env:STOCKFLOW_PHASE2B_EXPORT_EXAMPLE='1'
$attribution='apps.business.test_synthetic_attribution.SyntheticAttributionTests'
& "$r/history/test.ps1" -Postgres apps.business.test_historical_ownership "$attribution.test_committed_five_roots_preserve_history_and_replay" "$attribution.test_new_order_evidence_stock_or_workspace_invalidates_checkpoint" --verbosity 1
```

## Remaining release gates

Phase 12D remains mandatory. Native incremental XML extraction is unimplemented. The current marker argument is unused, and provider ordering, pagination, deletion coverage and completeness need positive verification per supported profile. The next plan covers component-specific checkpoints, exact replay, atomic publication, complete fallback and independent financial balance verification, including the default 30-second XML deadline and 8 MiB response ceiling. Benchmarks must report achieved scales and practical limits, plus financial capture and retained-version plans, concurrent report performance and sustained incident queues. [Phase 12D prerequisites](PHASE_12_COMPLETE_INTEGRATION_AND_PERFORMANCE_GAP_ANALYSIS.md#phase-12d-implementation-sequence-and-transport-limits)

Installed-provider proof, actual fleet enrollment and drain, migration and backup/recovery approvals, eligible production writer and credential policy, installed client and device verification, and the Phase 12A capacity blockers remain open. A final combined lifecycle, security, accounting, commercial, reporting and capacity regression after Phase 12D is mandatory. Production remains **NO-GO**.
