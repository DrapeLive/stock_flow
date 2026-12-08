# Phase 5C complete customer synchronization verification

29 November 2026 · Disposable PostgreSQL, temporary Windows SQLite databases and mocked Tally exchanges

## 1. Executive summary

Phase 5C and overall Phase 5 earn a **CONDITIONAL PASS** for synthetic development. The Windows journal records an attempt before a possible CREATE, preserves verified readback before reporting, and replays the report after restart. The verified customer retains its original order and operational contacts. Phase 6 is ready for separately authorized synthetic development. Actual ledger creation remains **NO-GO**. [Synthetic evidence](examples/PHASE_5C_CUSTOMER_SYNC_AND_CRASH_RECOVERY.json)

## 2. Ponytail reuse assessment

The installed Ponytail skill and Graphify located the ledger worker and parser, existing connector settings database and DPAPI protection, job gates, commercial locks, customer publication and readiness views. The implementation extends those components with one local journal and a ledger-poll pause. There is no backend model, endpoint, generalized queue, second database or new dependency.

Reviewed the [Phase 0B regression](PHASE_0B_REGRESSION_STABILIZATION_REPORT.md), [Phase 1E safety](PHASE_1E_CUTOVER_SAFETY_REPORT.md), [Phase 3D lifecycle](PHASE_3D_COMPLETE_LIFECYCLE_VERIFICATION_REPORT.md), [Phase 4B mode verification](PHASE_4B_COMPLETE_OPERATING_MODE_VERIFICATION_REPORT.md), [Phase 5 gaps](PHASE_5_CUSTOMER_SYNCHRONIZATION_GAP_ANALYSIS.md), [Phase 5A intent](PHASE_5A_CUSTOMER_CREATION_AND_LEDGER_SNAPSHOT_REPORT.md), [Phase 5B readback](PHASE_5B_LEDGER_CREATION_AND_VERIFIED_READBACK_REPORT.md), [Phase 5B evidence](examples/PHASE_5B_SYNTHETIC_LEDGER_CREATION_READBACK.json) and both [live ledger](PHASE_5_CONTROLLED_LEDGER_TEST_COMPANY_VERIFICATION_PLAN.md) and [identity](TALLY_COMPANY_IDENTITY_READONLY_VERIFICATION_PLAN.md) plans.

## 3. Independent customer synchronization audit

| Classification | Finding |
| --- | --- |
| Implemented and verified | Standalone customers remain ledger-free. Managed and legacy Tally customers use the existing reviewable CREATE job. Current workspace and tenant fences apply to claims, inbound publication and association |
| Previously incomplete coverage | Bulk transaction failure, concurrent inbound publication against association, and combining the offline order workflow with later readback now have PostgreSQL coverage |
| Confirmed defects | The worker held receipts and reports in process memory. Inbound refresh overwrote operational contacts. A local edit could mutate the imported ledger projection. Customer readiness used a fabricated group and could omit observed discrepancies |
| Deferred dependency | Fleet-wide drain, durable invoice and other worker reporting, and live verified report authorization |
| Live provider requirement | Installed-release operation-bound company evidence, master correlation, and GST and address representations |

## 4. Confirmed defects and corrections

The worker now persists the claim and every relevant transition, then recovers reports ahead of new claims. The public validation report validates the supplied approved snapshot digest. Customer contact and email survive later publication and local edits leave the Tally projection intact. Verified ledger identity and retained-versus-observed field differences drive the customer detail status. [Worker](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyLedgerSyncService.cs) · [Backend customer view](../../backend/apps/customers/views.py)

## 5. Customer creation and approval verification

Agent, admin and bulk paths use the existing commercial transaction. A synthetic audit insertion failure rolls customer and intent back. Bulk name checking preserves the existing per-dataset duplicate rule. Concurrent enqueue has one effective CREATE intent. The ordinary single-customer POST has no request identity, so independent identical requests cannot be deduplicated safely from name, GSTIN or phone. An immutable accounting snapshot covers the customer, accounting fields, parent group, company, workspace and operation. Material edits require fresh approval, preserve old snapshots and are held when a prior attempt is uncertain. [Create and claim tests](../../backend/apps/tally/test_ledger_readback.py)

## 6. CREATE-only enforcement

Existing linked customers, unsupported requested operations, historical UPDATE approvals, stale snapshots and invalid claims do not authorize CREATE or ALTER. Windows XML uses CREATE without overwrite. Ordinary connector reports remain validation, failed or review dispositions and do not accept a synchronized ledger. [Backend ledger paths](../../backend/apps/tally/views.py:860) · [XML builder](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyLedgerXmlBuilder.cs)

## 7. Company identity and duplicate prevention

The mock XML contract proves the exact selected company in parent validation, candidate search, creation receipt and readback. Same name with a different GUID, missing or multiple companies, changing company selection, missing group and duplicate ledger candidates are rejected. Matching names or GSTINs indicate candidates for review. They do not identify the created ledger. Active registered credentials and exact operational connection scope still apply on the backend.

## 8. Verified readback and association

The import parser requires one creation, zero conflicting counts or error evidence and a positive acknowledged master ID. Verified readback matches company, group, master ID, stable nonzero ledger GUID and frozen accounting fields. Backend association uses the existing current Brand, connector, claim, dataset and commercial transaction. Exact replay returns the existing result. A failed verification audit rolls back both association directions. Order/customer IDs, stock and approved historical invoices are preserved.

## 9. Durable connector execution architecture

The Windows worker writes the scoped claim and snapshot digest, commits preflight, and commits the possible-send stage before calling the mock exchange. Successful parsing records the acknowledged master ID. Verified readback stores the stable ledger GUID and master ID before building the durable report. A pending report is recovered before a new claim. Interprocess file sharing prevents another worker in the same installation from taking over an in-flight attempt. The ordinary worker has no execution transport and only validates. The explicit mock constructor rejects the actual backend client. [Journal](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Data/SqliteLedgerJournal.cs)

## 10. SQLite persistence and upgrade behavior

One table and an indexed open-attempt constraint are installed in the existing `agent.db` transaction. The stable installation ID is first written with the first journaled attempt. Existing connection settings, credential migration and sync progress survive upgrade. A conflicting schema fixture fails and rolls the upgrade back. Stage changes use atomic compare-and-update and SQLite `synchronous=FULL`. Indexed stage, attempt and job identifiers and a scope hash support recovery. DPAPI `CurrentUser` protects the evidence, including the receipt and report. No authentication credential or raw accounting payload is written to the journal. The desktop database and lock file inherit the user's LocalAppData permissions. The application applies no additional ACL. Acknowledged and unresolved evidence is retained without automatic pruning. An older build cannot honor journal recovery. Downgrades with outstanding evidence require a separately approved preservation and recovery procedure.

## 11. Crash recovery matrix

Each row restarts with a new worker and repository pointed at the same temporary SQLite file. No recovery row sends another CREATE.

| Loss or failure | Durable stage at restart | Send possible | Recovery and backend disposition |
| --- | --- | --- | --- |
| Claim response lost before local recording | No row | No | No local report. The server lease governs outcome and can expire into review |
| After claim recording | Claimed | No | Send review disposition when the original lease allows it |
| After preflight or possible-send persistence failure | Preflight | No | Send review disposition. Failed persistence prevented an import |
| After possible-send recording before transport | Possible send | Yes | Keep uncertainty and report review. No retry |
| After transport before response or before receipt persists | Possible send | Yes | Keep uncertainty and report review |
| After import receipt persists without readback | Receipt | Yes | Retain master receipt and report review |
| After verified readback before queueing a report | Verified | Yes | Recover exact verified report through the mock receiver |
| Report pending, acknowledgment lost, or acknowledgment persistence fails | Report pending | Yes | Replay the same report. The receiver applies it once |
| Expired or stale report rejects recovery | Report pending | Yes | Retain evidence for separately authorized reconciliation. The journal stays pending |

The synthetic case after possible send with acknowledged review holds new claims for that scope. Retention of an expired or superseded report grants no authority to retry.

## 12. Report replay verification

Reports use the current credential and the exact recorded job, attempt, workspace and approved snapshot digest. Verified synthetic reports also carry the same stable ledger GUID and acknowledged master ID. Scope changes isolate old local evidence. The backend rejects different digest, mismatched claimant, stale generation, and contradictory reported identity. Legacy validation clients can omit the added digest field. Public synchronized results remain held. The isolated PostgreSQL verification path checks exact receipt replay, preserves one ledger association and one verification audit, and rejects conflicting evidence.

## 13. Scheduler and drain limitations

The WPF settings checkbox pauses new ledger claims. The next poll recovers existing reports ahead of this acquisition check. The installation lock also excludes a competing worker while an attempt is active. This covers ledger acquisition on this installation. An in-flight poll can finish. The journal does not coordinate Celery, invoice workers, notifications or other installations. Backend pending and unknown jobs still block switching. Installation-scoped unresolved evidence must be reconciled before a production drain can be attested. Phase 10 still needs fleet acknowledgment and an authorized historical report path.

## 14. Inbound publication verification

Finalized synthetic captures exercise new and repeated imports, equivalent GUID spelling, exact returned ledger reuse, candidate quarantine for an uncertain outbound job, hierarchy changes, missing and conflicting assignments, absent ledgers and generation fences. Managed inbound publication rejects conflicting link ownership and does not create outbound jobs. Existing Brand locking serializes publication and association, keeping one customer even if master publication commits first. Restored identities retain historical ledgers and their original operational assignment policy.

## 15. Accounting field authority

Local initial accounting fields remain editable before a verified link or uncertain attempt. Once verified, ordinary local edits cannot replace those fields. Contact, email and other ordinary operational edits do not mutate the ledger mirror. Managed new imports leave contact and email local. Legacy imported profiles can retain initially seeded contact information from the old behavior, and later refresh preserves any edits. Verified Tally-origin name, address and GSTIN follow the owned provider mirror. Supplementary state, country, registration, PAN and pincode propagation fills eligible blanks. Nonempty local differences are exposed by field and suppress ledger eligibility. Local-origin verified customers keep their initial values when observed data differs and show review until resolved. No automatic ALTER was added.

## 16. Pending-customer workflow

Ordinary endpoints created the offline customer, placed an order with a real reservation and packed it. After the synthetic connection returned, the original customer acquired a reviewable CREATE intent and a verified ledger. The order retains its original customer ID. Local pending work remains selectable, while imported ownership review retains its authorization restrictions. [Offline test](../../backend/apps/tally/test_ledger_readback.py)

## 17. Client compatibility

Existing Flutter and browser customer detail views display a server-derived ledger status. Order selectors continue to use existing access rules. Flutter ledger job review offers no ordinary retry for an unknown outcome and no approval or retry for historical UPDATE jobs. Archived records remain outside ordinary customer lists and continue through the existing history boundary. The WPF pause covers ledger acquisition only.

## 18. Lifecycle and historical preservation

Retired credentials, past revisions, archived ledgers and foreign relationships remain outside the ordinary claim and report boundary. Retired evidence is retained and same-company restoration reuses the original customer. The PostgreSQL fixtures verify old ledger and job relationships, order links, inventory and approved invoice snapshot hashes. Trigger and role checks remain active.

## 19. Test inventory reconciliation

Phase 5A's report labels `856` as passed on both backends and also reports 27 PostgreSQL and 110 SQLite skips. Its displayed commands invoke generic wrappers with no app labels. The retained `postgres-phase5a.log` is a server log and does not contain the Django result. Reading 856 as the discovery total is consistent with the six Phase 5B additions and would imply 829 PostgreSQL passes and 746 SQLite passes. This is a reconstruction, not a recovered Phase 5A test summary. The published Phase 5A totals cannot be used as verified pass counts.

Phase 5B logs independently show 862 discovered on both backends, with 26 and 116 skips respectively. The same explicit app list now discovers 865 test IDs. Django `DiscoverRunner.build_suite` returned the identical 865 IDs for an unlabeled discovery in the current checkout, with no IDs added or omitted by the explicit labels. There are three new PostgreSQL workflow tests in Phase 5C. PostgreSQL guards and concurrency classes skip under SQLite. Independent PostgreSQL role coverage requires the disposable role flag, and initial cutover and historical SQL acceptance use separate opt-in runs. Those suite counts overlap the broad population. The workspace is dirty, so the original Phase 5A inventory and historical removals cannot be established conclusively from current Git status. No existing security tests were removed for Phase 5C.

## 20. Files modified

- Customer serializers and views, Tally publication/GST helpers, ledger serializer, claim and report views, and PostgreSQL readback tests.
- Windows SQLite settings initialization and ledger journal, connection settings, ledger claim/report client, XML mock checkpoints, ledger worker, WPF pause and durable recovery tests.
- Flutter customer model and detail, browser customer type and both customer detail pages, controlled verification plan, this report, Phase 6 gap report, synthetic evidence and generated Graphify artifacts.

## 21. Migration requirements

No Django migration or backfill. The connector adds one SQLite table and its index in the existing settings initialization transaction. Fresh installation, existing synthetic local database upgrade, failure rollback and reopening were exercised. The existing DPAPI profile is required for recovery. Unresolved rows cannot be downgraded into an older runtime that ignores them.

## 22. Exact test commands and results

Backend commands run from `backend` using the existing disposable runners and a loopback PostgreSQL cluster verified by its data directory. `$runner` identifies the disposable root. All Tally write flags and controlled import are held.

```powershell
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY = "$runner/db"
& "$runner/5c-focus/test.ps1" -Postgres apps.tally.test_ledger_readback apps.tally.tests.LedgerSyncJobTests apps.tally.test_operating_modes apps.tally.test_customer_workflow apps.tally.test_activation apps.tally.test_lifecycle_verification apps.tally.test_switching_readiness apps.business.test_phase_one_cutover --verbosity 2 --parallel 3
& "$runner/5c-broad/test.ps1" -Postgres apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1 --parallel 4
& "$runner/5c-sqlite/test.ps1" apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY = "$runner/db"
$env:STOCKFLOW_PHASE2C_REHEARSAL = "1"
& "$runner/history/test.ps1" -Postgres apps.business.test_initial_cutover --verbosity 2
Remove-Item Env:STOCKFLOW_PHASE2C_REHEARSAL
& "$runner/history/test.ps1" -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 2
& "$runner/5c-focus/makemigrations.ps1" -Postgres --check --dry-run
```

```powershell
# Repository root
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY = "0"
dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore --verbosity quiet --filter FullyQualifiedName~LedgerSafetyTests
dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore --verbosity quiet
dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore --verbosity quiet
graphify update .
git diff --check
# From mobile
flutter test --no-pub test/tally_customer_administration_test.dart test/tally_imported_masters_test.dart test/tally_ledger_sync_test.dart test/dispatch_invoice_review_test.dart test/admin_abandoned_drafts_test.dart test/repositories_test.dart --reporter expanded
# From frontend
npm run test:run -- --maxWorkers=2 --testTimeout=25000
npx tsc --noEmit
```

| Suite | Final result |
| --- | --- |
| Focused PostgreSQL customer, ledger, lifecycle and authority | 92 passed, including the independent database-role rehearsal |
| Broad PostgreSQL | 839 passed, 26 skipped out of 865 discovered |
| Broad SQLite backend | 746 passed, 119 skipped out of 865 discovered |
| Initial cutover and historical acceptance | 15 and 43 passed, respectively |
| Windows ledger safety and actual SQLite recovery | 48 passed |
| Full Windows connector | 247 passed, one opt-in live test skipped |
| Windows desktop build, TypeScript and Django migration check | Passed. Django reported no model drift |
| Selected Flutter and full browser Vitest | 65 and 80 passed, respectively |
| Repository checks | Graphify refreshed and `git diff --check` passed |

An early Windows compile exposed a missing test namespace import. The complete Windows run then caught the eager installation-ID write during legacy credential migration. The ID is now committed with the first attempt, and the original security assertion passes. The browser QR parity test exceeded its five-second deadline twice while running alongside other suites. The final run passed with two workers and a 25-second CLI deadline. No QR source or test assertions were changed. Counts overlap. Live Tally, installed-client rollout testing, frontend lint and Flutter suites outside the listed selection were outside this run.

## 23. Remaining live verification requirements

The proposed plan starts with separately approved read-only checks. It requires the exact disposable company, GUID, connector build, release, payload, authority and recovery evidence. Actual company scope and response shape, master correlation and exact GST, address and other field semantics remain unverified. A missing readback stops the rehearsal. [Controlled verification plan](PHASE_5_CONTROLLED_LEDGER_TEST_COMPANY_VERIFICATION_PLAN.md)

## 24. Production blockers

Actual ledger creation, real historical migration, production switching and deployment remain **NO-GO**. Live operation authorization and trusted receipt intake, provider verification, fleet drain, installed connector journal permissions/recovery and separately authorized reconciliation for declined or expired reports remain open. Phase 0 Sales, Optional Sales, ledger and unrelated accounting writes stay held.

## 25. Phase 6 prerequisites

Use the verified customer identity and accounting discrepancy findings together with current category/item mappings, tax and voucher configuration in one check before either dispatch branch mutates stock, lines or invoices. Standalone workflows keep their existing behavior. Approve a freshness and offline-use policy before designing that gate. [Phase 6 source assessment](PHASE_6_CATEGORY_MAPPING_AND_DISPATCH_READINESS_GAP_ANALYSIS.md)

## 26. Final Phase 5 acceptance checklist

- Verified customer intent and exact approval across standalone, Tally and unavailable-connector operation.
- Verified synthetic provider readback and association, with the original customer and order references intact.
- Persisted the possible-send checkpoint and recovered exact reports without another CREATE.
- Verified publication, restoration, immutable invoice data and warehouse stock using actual PostgreSQL and mocked transports.
- Phase 5C and overall Phase 5 earn a **CONDITIONAL PASS** for synthetic development. Phase 6 and any live verification require separate authorization. Actual outbound operations remain held.
