# Phase 12B complete commercial workflow and recovery

Rehearsal date is 1 December 2026. The integrated fixture uses disposable loopback PostgreSQL, Django API requests, the Windows test worker with a temporary SQLite journal and a mocked provider, and a mocked notification transport. All Phase 0 accounting write holds apply.

**CONDITIONAL PASS for synthetic development.** One continuous fixture passed from customer verification through two shipments, Windows Optional execution, Regular readback, financial reporting, reconciliation and incident recovery. Phase 12C is ready for a separately authorized synthetic rehearsal. Provider faults, GST/configuration variants and client behavior also have separate regression evidence. A combined physical-device or installed-provider run remains open. Production remains **NO-GO**.

## Independent source audit

| Boundary | Existing behavior exercised |
| --- | --- |
| Workspace and commercial access | The active dataset and workspace revision determine mode and scope. Customer and order actions revalidate ownership. Agent product access is scoped independently. The same order, packing and dispatch endpoints also serve standalone. [Commercial context](../../backend/apps/business/datasets.py) · [Customer scope](../../backend/apps/tally/customer_workflow.py) · [Order endpoints](../../backend/apps/orders/views.py) |
| Master publication and readiness | Phase 12A prefetches customer associations by exact ledger and batches ordered sync-event records within publication. The original customer model saves, strict incident invalidation, and fallback after a failed event batch remain in the path. Readiness requires a current master projection with the customer, groups, mapped stock, Sales/tax ledgers and voucher type in the matching connection. [Customer publication](../../backend/apps/tally/customer_workflow.py) · [Batched events](../../backend/apps/sync/events.py) · [Readiness](../../backend/apps/tally/dispatch_readiness.py) |
| Dispatch and approval | Draft or legacy placement reserves stock. Dispatch consumes reserved sets and retains the unshipped remainder after a partial dispatch. Approved representation binds the original customer and dispatch, grouped goods, verified mapping and accounting setup. [Dispatch operations](../../backend/apps/orders/views.py) · [Approval and invoice staging](../../backend/apps/tally/services.py) |
| Optional and discrepancy | The protected claim and possible-send checkpoint require the immutable approved snapshot and an exact active technical authority. Windows persists the stages independently of the backend. The original receipt and voucher identity survive regular readback, correction and authorization for settlement. [Backend execution](../../backend/apps/tally/invoice_rehearsal.py) · [Windows recovery](../../tally-agent/tests/StockFlowTallyAgent.Tests/OptionalInvoiceRecoveryTests.cs) · [Reconciliation](../../backend/apps/tally/invoice_reconciliation.py) |
| Financial publication and reads | Outstanding, balance and voucher/bill history have distinct publication and provenance. Phase 12A shares the PostgreSQL report locks between readers, checks actor and datasets in the original order, and materializes under the fence. The retained copy of a voucher can correlate to an invoice through its exact protected job. [Capture](../../backend/apps/tally/financial_capture.py) · [Versions](../../backend/apps/tally/voucher_history.py) · [Report service](../../backend/apps/tally/financial_reporting.py) |
| Fleet, incidents and notification authorization | The durable incident queue retries work when broker publication fails. Source assessment can resolve an incident, and separate acknowledgments bind an administrator to a specific revision. Phase 12A reuses the verified connection and batches the eligible initial endpoint lookups. Claim and preparation independently authorize the exact endpoint, membership and current scope. [Fleet](../../backend/apps/tally/fleet.py) · [Diagnostics](../../backend/apps/tally/admin_health.py) · [Incidents](../../backend/apps/tally/incidents.py) · [Delivery](../../backend/apps/tally/incident_delivery.py) |

Ponytail reuse keeps the existing entry points and model constraints. The new fixture composes readiness, ledger creation, voucher history, financial reporting, incident delivery, fleet and standalone helpers. The Windows contract test reads expected quantities and total from the supplied sealed approval so it accepts the smaller integrated order while keeping its fixed reference case. A ledger-only capture superseded the fixture's master projection and correctly blocked dispatch. The fixture now publishes the required groups, ledger, unit, stock and voucher-type data through the staged connector endpoints. The rehearsal found no defect requiring a production code change. Changes are limited to tests and verification evidence.

## Continuous workflow and exact evidence

The fixture creates a StockFlow buyer by API. The agent creates, reserves and places an order. The warehouse packs part of one line while ledger verification is pending. Dispatch returns 409 and preserves the order, packed quantities, logs, inventory and jobs. The ledger claim rejects inconsistent master evidence, accepts an exact synthetic readback and replays without a second action. A complete staged master publication observes the same GUID and imports a second buyer in a nested group. Two overlapping paths for the same agent converge on one owner. A subsequent attempt to assign the same nested path to a different agent must resolve the existing overlap.

The first shipment covers three pieces at 330.00 each. Its accounting-only invoice has a subtotal of 990.00 and a total of 1,039.50. Two independent PostgreSQL requests compete for dispatch. One succeeds and the other returns 400. The remainder retains eight pieces. Final dispatch requires an explicitly verified second category and stock-effect authority. Its inventory invoice has a subtotal of 3,340.00 and a total of 3,507.00. Manual approval prepares the first import intent automatically. Automatic approval leaves the second intent for manual preparation.

| Order boundary | Available pieces | Reserved pieces | Physical pieces |
| --- | ---: | ---: | ---: |
| Opening | 80 | 0 | 80 |
| Placed and reserved | 69 | 11 | 80 |
| Partial shipment | 69 | 8 | 77 |
| Final shipment | 69 | 0 | 69 |

The per-size availability, quantities, prices, two shipment IDs and two approval fingerprints are captured in the evidence. Physical units reconstruct availability plus pending reservations for these fixtures. Later provider observations, failed financial publication and incident work leave the dispatched stock and protected approvals intact. [Executed workflow evidence](examples/PHASE_12B_COMPLETE_COMMERCIAL_WORKFLOW_AND_RECOVERY.json)

### Accounting, reconciliation and finance

The Django fixture hands the actual sealed first invoice to the Windows worker. XML uses one mocked Optional CREATE with a provider-generated number. The backend records the receipt and exact readback, rejects a competing identity and accepts replay after acknowledgment loss. A separate Windows invocation reads the same voucher as Regular and emits zero additional CREATE, ALTER or DELETE requests. The second invoice stops after its synthetic possible-send checkpoint. Its unknown outcome remains held on attempt one and cannot take another CREATE claim.

The first invoice's regular voucher becomes retained financial evidence under the original protected job. The fixture independently publishes INR 680.00 outstanding, 120.00 opening, 700.00 closing and 639.50 bill pending. The reports show 475.00 receipts, 400.00 payments and reversal, 50.00 advance, 25.00 on-account, 20.00 credit notes and 10.00 debit notes. The second buyer has an explicit USD zero. The bill has an unavailable due date. Cancelled and deleted vouchers are retained as observations. An incomplete voucher capture and a fault during outstanding publication preserve the previous report values.

A rounding discrepancy opens review on that same Regular voucher. The workflow keeps the original approved and observed accounting, records investigation and a correction request, receives newer matching evidence, denies settlement without separate authority, and exercises authorized settlement and exact replay. The source incident resolves with the settlement audit ID. A later adverse observation creates a new incident occurrence. The invoice, original claim, receipt and accounting projection retain their identities.

### Administrator, sibling and tenant isolation

Successful replay and acknowledgments remain independent of accounting state. Two administrators acknowledge the original discrepancy individually. Materially changed evidence produces a new revision with independent acknowledgment. Authoritative settlement resolves the original occurrence and a later material discrepancy opens a fresh occurrence. The second invoice's unknown CREATE and a failed financial capture remain independently visible.

The broker failure retains durable source work. The worker reclaims a delivery after interruption before preparation and marks ambiguity after a second interruption following preparation. A stale delivery result cannot mark it accepted. Revoking a recipient after claim prevents send and incident access. Recovery processes 11 queued work items and accepts the primary delivery through a mock. A separately scheduled reminder for the unacknowledged recurrence supplies the second mocked dispatch. The unrelated tenant receives zero intents.

The fleet phase enrolls two journal identities independently and verifies the original Windows journal against its distinct server enrollment. A maintenance pause blocks a window, and the absent acknowledgment for the second installation creates a fleet incident. The matching pause resumes, while a stale pause reference returns 409. The fixture rejects a stale financial finalization with 403, a stale workspace order with 409, and both expired and revoked credentials with 401. The delayed accounting report with the former connector object is rejected and the second invoice retains its single held attempt.

The standalone sibling uses normal customer/order/packing APIs with partial and final dispatch. Inventory changes from 12 to 10 sets and no accounting job is created. A third tenant and the standalone sibling cannot load the integrated order, finance or historical scope. The integrated workspace retains Tally mode when fleet work is paused. [Operating mode implementation](../../backend/apps/business/datasets.py) · [Standalone fixture](../../backend/apps/tally/test_operating_modes.py)

## Recovery and concurrency evidence

| Operation | Elapsed ms | SQL executions | Brand acquisition ms | Lock return to commit ms |
| --- | ---: | ---: | ---: | ---: |
| Agent order | 161.15 | 24 | 57.62 | 63.46 |
| Administrative order | 101.78 | 25 | 0.56 | 58.43 |
| Master publication | 203.17 | 89 | 0.88 | Outer race transaction |
| Readiness after waiting for master publication | 150.29 | 51 | 2.43 | 124.54 |
| Partial dispatch | 189.83 | 145 | 0.27 | Outer race transaction |
| Competing dispatch | 74.25 | 11 | 7.63 | Outer race transaction |
| Final dispatch | 191.10 | 200 | 1.67 | 183.52 |
| Agent financial detail | 153.94 | 19 | 0.28 | 149.72 |

These are single-request samples. Race samples marked “Outer race transaction” record the endpoint before the harness commits. The Phase 12A mixed workload completed three new waves at 1,527, 1,184 and 1,311 ms. Pending diagnostic source work ended at 5, 7 and 9 items. The small fixture recovered its eligible work independently. The mixed waves leave sustained queue capacity unverified. [Measurements and exact SQL groups](examples/PHASE_12B_COMPLETE_COMMERCIAL_WORKFLOW_AND_RECOVERY.json)

The integrated case uses independent database sessions for concurrent orders by two agents, concurrent agent and administrator order creation, duplicate dispatch and reassignment versus financial access. Dispatch readiness waits behind the admitted master publisher and reads the exact newly committed run. Companion regressions cover current financial publication versus reporting, approval versus configuration change, incident revision versus acknowledgment, and tenant progress under contention.

| Fault or race | Evidence source |
| --- | --- |
| Commercial authority, placement/packing and duplicate dispatch | The integrated fixture uses current request headers and independent sessions. The readiness and operating mode suites also exercise HSN, units, GST, tax ledger configuration, voucher numbering, freshness and stock-effect eligibility. [Readiness regressions](../../backend/apps/tally/test_dispatch_readiness.py) |
| Timeout before/after possible send, claim response loss, restart and retained report | Windows recovery suites reopen SQLite journals across Claim, Preflight, PossibleSend, Receipt, Verified, ReportPending and Acknowledged. Mock transport scenarios include the preflight timeout, possible-send timeout, contradictory receipts and backend unavailability. A replacement installation can only read the exact original voucher. [Invoice recovery](../../tally-agent/tests/StockFlowTallyAgent.Tests/OptionalInvoiceRecoveryTests.cs) · [Ledger recovery](../../tally-agent/tests/StockFlowTallyAgent.Tests/LedgerSafetyTests.cs) |
| Delayed credentials and stale workspace | Supported loopback connector routes and backend service tests cover generation, realm, claim and fresh credential ownership checks. An uncertain write remains held, and retry of eligible exact evidence does not authorize a new CREATE. [Financial lifecycle tests](../../backend/apps/tally/test_financial_lifecycle.py) · [Lifecycle tests](../../backend/apps/tally/test_lifecycle_verification.py) |
| Incomplete capture and rollback | The integrated case stages a failed voucher period and injects a financial finalization exception. Existing master cases exercise incomplete ledger batches and publication rollback independently. [Capture regressions](../../backend/apps/tally/test_financial_capture.py) · [Master regressions](../../backend/apps/tally/tests.py) |
| Broker and notification worker interruptions | Durable work is processed through the existing recovery task. Separate incident tests exercise scheduled notices, stale acknowledgment, recurrence, endpoint replacement, transport ambiguity and cancellation. [Incident regressions](../../backend/apps/tally/test_incidents.py) |

## Client boundaries

Django requests, the Windows accounting worker, retained backend records and diagnostic triggers share the integrated fixture. Browser Vitest covers agent financial details, workspace changes and stale updates, incident detail, notification navigation and acknowledgment with mocked APIs. Flutter tests exercise dashboard and financial detail, accounting readiness and configuration, customer administration, packing, dispatch invoice review, incidents and connector controls with fixture APIs. There was no shared browser-to-Windows or Flutter-to-Windows end-to-end run and no physical-device proof. [Browser tests](../../frontend/tests/lib/tallyIncidentAdministration.test.tsx) · [Flutter packing tests](../../mobile/test/order_packing_test.dart) · [Flutter invoice review tests](../../mobile/test/dispatch_invoice_review_test.dart)

## Commands and regression results

| Suite | Discovered | Passed | Failed | Skipped |
| --- | ---: | ---: | ---: | ---: |
| Continuous workflow in disposable PostgreSQL | 1 | 1 | 0 | 0 |
| Broad PostgreSQL | 975 | 940 | 0 | 35 |
| Broad SQLite | 975 | 754 | 0 | 221 |
| Protected accounting, financial capture, reporting, migrations and four Windows bridges | 40 | 40 | 0 | 0 |
| Scheduling, fleet and fifth Windows bridge | 13 | 13 | 0 | 0 |
| Approval, operating mode, customer ledger, notification and lifecycle compatibility | 87 | 87 | 0 | 0 |
| Phase 12A exact-result, scope, incident, publication and rollback checks | 32 | 32 | 0 | 0 |
| Phase 12A mixed benchmark and shared report/dispatch overlap | 2 separate runs | 1 each | 0 | 0 |
| Windows connector ordinary suite | 339 | 337 | 0 | 2 |
| Windows invoice recovery | 69 | 69 | 0 | 0 |
| Windows ledger recovery | 48 | 48 | 0 | 0 |
| Flutter widget and API-client checks | 73 | 73 | 0 | 0 |
| Browser Vitest | 88 | 88 | 0 | 0 |

Counts overlap. One new opt-in PostgreSQL rehearsal explains the discovery increase and one additional skip in each broad run. SQLite skips PostgreSQL-only constraints and concurrency cases. The broad PostgreSQL run also skips tests that require explicit Windows bridge, performance, historical rehearsal or role-provisioning settings. All five bridges ran under their dedicated switches. The opt-in historical attribution and privilege-provisioning rehearsals were outside this phase. The Windows ordinary suite skips the loopback fleet bridge and live provider check. The dedicated fleet run includes the loopback bridge.

Migration consistency, TypeScript, Flutter analysis and the desktop build passed. Targeted ESLint returned zero errors and the existing unused-argument warning in the browser incident test. The first exploratory runs corrected fixture problems including incomplete master evidence, missing allocation rows for cancelled/deleted receipts, the API status for an incomplete capture and the distinction between enrollment and local journal IDs. One retry shared a disposable test database name during teardown and was moved to a dedicated alias. The final suite table counts the independent verification runs.

The commands use the Phase 12A disposable PowerShell harness and its loopback settings. Verify the configured port against the temporary cluster's postmaster file. Copy the Phase 12A harness into a new test namespace and replace only the explicit TEST database name. The ordinary Windows test invocation disables the live check. The dedicated bridge invocations explicitly enable their synthetic fixtures. [Harness settings and client/bridge commands](PHASE_12A_PERFORMANCE_REMEDIATION_AND_CONCURRENCY_REPORT.md#exact-commands)

```powershell
# Run from backend/. Use 12b-active as the explicit temporary TEST namespace.
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY='0'
$env:PYTHONUNBUFFERED='1'
$env:STOCKFLOW_PHASE12B_REHEARSAL='1'
$env:STOCKFLOW_PHASE10C_BENCHMARK='phase12'
& "$r/12b-active/test.ps1" -Postgres apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase12b_continuous_commercial_workflow --verbosity 1 --keepdb
```

```powershell
# Run broad suites in fresh shells with the Phase 12B rehearsal flag unset.
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY='0'
$env:PYTHONUNBUFFERED='1'
$apps='apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification'.Split()
& "$r/12b-pg/test.ps1" -Postgres @apps --verbosity 2 --parallel 4
& "$r/11b-final-sqlite/test.ps1" @apps --verbosity 1
& "$r/12b-approval/test.ps1" -Postgres apps.tally.test_approval apps.tally.test_operating_modes apps.tally.test_lifecycle_verification apps.tally.test_ledger_readback apps.notification.tests --verbosity 1
& "$r/11b-acceptance/makemigrations.ps1" -Postgres --check --dry-run
```

```powershell
# Reuse the four bridge switches and label list in the Phase 12A commands.
$r=Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY="$r/db"
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY='0'
$env:STOCKFLOW_PHASE11A_REHEARSAL='1'
$env:STOCKFLOW_PHASE11B_REHEARSAL='1'
& "$r/12b-compatibility/test.ps1" -Postgres apps.tally.test_financial_reporting apps.tally.tests.SyncFlowTests apps.tally.test_incidents apps.tally.test_admin_health apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase8c_reconciliation_journal_and_new_cycle --verbosity 2
$env:STOCKFLOW_PHASE10C_BENCHMARK='phase12'
& "$r/12b-compatibility/test.ps1" -Postgres apps.tally.test_scheduler_performance.SchedulerPerformanceTests.test_phase12_mixed_commercial_workload --verbosity 2
$env:STOCKFLOW_PHASE10C_BENCHMARK='phase12-overlap'
& "$r/12b-compatibility/test.ps1" -Postgres apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_concurrent_dispatch_creates_one_invoice_and_no_duplicate_history --verbosity 2
$env:STOCKFLOW_PHASE10C_DOTNET_ROUNDTRIP='1'
& "$r/12b-fleet/test.ps1" -Postgres apps.tally.test_scheduler_verification apps.tally.test_fleet apps.tally.test_scheduling --verbosity 2
```

Code changes are limited to the [continuous rehearsal](../../backend/apps/tally/test_commercial_workflow.py), the [readiness fixture](../../backend/apps/tally/test_dispatch_readiness.py) that hosts it and the [Windows test contract](../../tally-agent/tests/StockFlowTallyAgent.Tests/OptionalInvoiceRecoveryTests.cs). No migrations are required.

From the repository root, the final Windows and patch checks used the installed toolchain.

```powershell
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY='0'
$project='tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj'
dotnet test $project --no-restore --filter 'FullyQualifiedName~ActualBackendContractRoundTrip' --verbosity normal
dotnet test $project --no-build --logger 'console;verbosity=normal'
dotnet test $project --no-build --filter 'FullyQualifiedName~OptionalInvoiceRecoveryTests' --verbosity quiet
dotnet test $project --no-build --filter 'FullyQualifiedName~LedgerSafetyTests' --verbosity quiet
dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore --verbosity quiet
graphify update .
git diff --check
```

## Phase 12C and production gates

Phase 12C owns the complete compound lifecycle rehearsal, including populated A → B → A → standalone, old-generation replay, exact positive drain and authorization across current and archived datasets. A separate authorization is required.

Phase 12A's 20-reader median, retained-version processing, notification claim latency and sustained queue capacity remain release blockers. The Phase 12B timings establish local fixture behavior without new matched capacity evidence. Installed-provider capability, protected migration and rollback approval, production writer and credential policies, physical-device verification and approved notification settings remain open. Phase 12D remains mandatory. Native third-party ordering, deletion visibility, paging and completeness remain unverified, and the current XML adapter leaves its marker argument unused. Require a final integrated commercial, financial and lifecycle regression after Phase 12D before production acceptance. [Phase 12 gap analysis](PHASE_12_COMPLETE_INTEGRATION_AND_PERFORMANCE_GAP_ANALYSIS.md)
