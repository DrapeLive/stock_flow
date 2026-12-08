# StockFlow–Tally Phase 1E cutover safety report

## 1. Executive summary

Phase 1E adds durable Brand workspace state, server-side revision preconditions, registered connector identity challenges, and cutover fencing for drafts, accounting jobs and realtime activity. The implementation and tests use local synthetic data. The verification of actual Tally XML and coordinated client deployment remain pending. Phase 1E and overall Phase 1 are **CONDITIONAL PASS**. The source and synthetic fixtures can support authorized Phase 2 development. Actual historical attribution remains **NO-GO**.

## 2. Initial repository state

The working tree was already dirty at HEAD `363d75c`. Phase 1D provided dataset-scoped reads, Phase 1B PostgreSQL ownership guards, optional commercial preconditions, scoped realtime, and synthetic Tally attestation and binding. Phase 0's outbound holds were in effect. Prior work is documented in the [integration audit](TALLY_INTEGRATION_COMPLETE_AUDIT.md), [Phase 0 security report](PHASE_0_SECURITY_AND_TENANT_ISOLATION_REPORT.md), [Phase 0B report](PHASE_0B_REGRESSION_STABILIZATION_REPORT.md), [Phase 1A foundation](PHASE_1A_COMMERCIAL_DATASET_FOUNDATION_REPORT.md), [Phase 1B relationships](PHASE_1B_COMMERCIAL_RECORD_RELATIONSHIPS_REPORT.md), [Phase 1C queries and authorization](PHASE_1C_DATASET_QUERY_AUTHORIZATION_REPORT.md), [Phase 1D verification](PHASE_1D_ARCHITECTURE_VERIFICATION_REPORT.md) and [Phase 2 design](PHASE_2_HISTORICAL_ATTRIBUTION_DESIGN.md).

## 3. Durable workspace state design

`Brand.first_managed_at` and `Brand.workspace_revision` use the tenant row already locked by commercial mutations. They are excluded from ordinary writes and non-editable in Django. `advance_workspace_revision` is an internal compare-and-advance service. It stamps first entry or increments the expected generation. The service has no public lifecycle route. Workspace generation persists through connector outages, reconnects, revocations and replacements.

## 4. Database integrity protections

PostgreSQL enforces the marker and revision pair, immutable first-managed time, monotonic consecutive increments, and retention of the managed Brand row. A managed Brand availability change or transition across a dataset's ACTIVE boundary advances its revision. Guards reject stale draft and draft-line changes, preserve queued work provenance, and constrain challenge/evidence creation and retention. The existing dataset ownership and accounting projection triggers remain in place. PostgreSQL is the integrity boundary for guarded SQL. SQLite is for compatibility testing of application paths.

## 5. Operating-context compatibility rules

| State | Operational scope |
| --- | --- |
| Untouched Brand, no ACTIVE or ARCHIVED dataset | Authorized null-dataset records, including while a dataset is PREPARING |
| Unmarked Brand with existing ACTIVE fixture or ARCHIVED history | Active dataset scope or closed workspace, as in Phase 1D |
| Managed with ACTIVE standalone dataset | Current commercial dataset. Standalone mode excludes Tally accounting. |
| Managed with ACTIVE Tally dataset | Current commercial dataset and eligible bound technical connection |
| Managed without ACTIVE dataset or with disabled Brand | Commercial access fails closed |

Permanent inventory still uses its existing Brand scope and permissions. The single operating-context SQL statement resolves Brand state and active or archived dataset evidence from one database snapshot.

## 6. Workspace revision contract

Authenticated sync state, tickets and connector workspace discovery provide Brand, dataset, workspace, revision, managed state and protocol metadata. A managed client sends `X-StockFlow-Workspace` as `<brand>:dataset:<dataset>@<revision>` or `<brand>:closed@<revision>`. The legacy marker is `<brand>:legacy`. The server checks the authenticated marker after locking Brand and dataset rows, before performing the mutation. A mismatch returns HTTP 409 with `workspace_revision_mismatch` and authorized `current_workspace` metadata.

## 7. Managed client protocol requirements

Managed commercial requests require `X-StockFlow-Commercial-Protocol: 2` as well as the expected workspace header. An absent or unsupported protocol produces `commercial_protocol_required`. Existing untouched clients can omit both headers. The headers supply preconditions. Customer, agent, Brand, dataset and connector authorization still derive from server-side membership and credentials.

## 8. Trusted Tally observation architecture

The admin request creates an auditable nonce tied to the exact Brand, technical connection, registered connector, credential fingerprint and workspace revision. Its evidence captures the observed GUID, selector, canonical XML digest, server observation time and decision. A bound dataset's verified GUID or a valid technical-connection UUID supplies the expected value for comparison. A legacy alias leaves the expected identity unresolved.

## 9. Challenge issuance and verification

A Brand-authorized admin can issue a three-minute challenge to an enabled, paired connection. The polling and submission routes require the registered connector bearer credential. Consumption uses server time and row locks to recheck credential rotation, revocation, workspace, connector identity, expiry and consumption. One evidence row is saved with the consumed timestamp. A replay returns 404. A mismatch is retained as `MISMATCH` and an unknown alias as `REVIEW`. The nonce is the associated identity request ID.

## 10. Connector implementation

The Windows desktop connector polls for pending challenges using its registered agent token. The observation service sends a bounded `Company` export with explicit `SVCURRENTCOMPANY`. Exactly one Company, name and nonzero GUID are required. The parser reports only the necessary parsed evidence and SHA-256 of normalized XML. There is no configured GUID fallback or installed TDL dependency. The authentication and XML tests exercise mocks. The actual behavior of target Tally releases remains subject to separate live read-only verification.

## 11. Verification evidence model

`CompanyIdentityChallenge` and `CompanyIdentityEvidence` retain exact foreign-key ownership and audit data. The challenge can only be consumed once. Evidence is immutable in PostgreSQL and retained after credential rotation. The internal resolver produces a Phase 1B evidence object for a verified challenge and its exact Brand and connection. Recording evidence does not change ownership or activate a dataset. The Phase 1B guards against implicit attribution and moving historical connections still apply.

## 12. Flutter changes

The Dio client uses the authenticated marker and protocol. Customer forms and order creation capture provenance before submission. Order draft and edit provenance is retained in the existing preferences store and reused by draft, item and edit calls. A form opened before authenticated discovery retains its original absent marker and a managed submission fails closed. The existing sync client quarantines commercial mirrors until refresh completes, guards against stale in-flight responses, and keeps inventory separate. Auth reset clears the live marker. The local preference entry and server draft survive ordinary commercial cache invalidation.

## 13. PWA changes

Axios receives workspace provenance from the authenticated realtime ticket or sync-state fallback. Customer forms, bulk import, customer selection and order drafts keep the original marker. Draft and edit requests use per-order local storage alongside the existing draft pointer. The customer selection cache requires matching user and workspace, drops responses received after a marker change, and refreshes on resync. Logout and login reset the realtime session. The service worker configuration was reviewed with the browser API and does not provide a commercial offline write queue. Typed form fields remain in the current view following a rejection. In-browser interaction across an installed PWA upgrade still requires rollout testing.

## 14. Connector claim and realtime fencing

Invoice and ledger claims, master sync requests and runs carry immutable revision provenance. The connector pins authorization to one generation for each claim or extraction. Fresh credentials and a fresh marker cannot finish old work. Current accounting queries exclude old jobs, while their underlying rows and outcomes remain available for future authorized reconciliation. Realtime tickets, commercial events, authenticated snapshots, replay and active socket membership use the workspace generation. Queued commercial notifications recheck provenance before delivery. Permanent inventory events retain tenant-level routing.

## 15. Migration files and SQL review

| Migration | Schema change |
| --- | --- |
| `business.0007_workspace_provenance` | Brand timestamp and revision. Existing rows read as null and zero. |
| `orders.0025_draft_workspace_provenance` | Nullable draft revision |
| `tally.0041_workspace_provenance` | Nullable request, run and job revisions, and the challenge and evidence tables |
| `sync.0003_workspace_provenance` | Widens the realtime scope column from 32 to 64 characters |
| `business.0008_workspace_guards` | Reversible PostgreSQL functions and triggers following the Brand, order and Tally schema migrations |

Django CLI commands were run in `backend/` using isolated settings. Both SQL directions were generated for all five migrations. The new schema contains no data migration. DDL takes table locks and the existing application transaction locks Brand before dataset rows. Raw competing updates using another lock order can be aborted by PostgreSQL. Rehearse lock duration on representative data before separately authorized deployment.

Source changes span `backend/apps/business` (Brand, contexts, protocol and triggers), `backend/apps/orders` (drafts and notices), `backend/apps/tally` (observations, requests, job/report fencing), `backend/apps/sync` and `backend/apps/notification` (replay, tickets and delivery), and `backend/config/settings.py` (allowed request header). Client changes are in the Flutter API, repositories and customer/order screens, the PWA API, realtime client, session context and commercial screens, and the Windows connector's settings, HTTP, sync and desktop startup code. The new tests sit with their respective components. The repository code graph was regenerated.

## 16. Existing record preservation evidence

The local PostgreSQL rehearsal migrated from Phase 1D to 1E, entered managed state on one synthetic tenant, reversed 1E and reapplied it. It compared existing business rows including primary keys, dataset and split-order relationships, customer and agent records, approved invoice snapshots, connection identifiers, historical jobs and replay evidence. The preservation fixture held two Brands, two datasets, four customers and orders, two approved invoices and stock quantities of 13 and 26. The migration created no business records. Reversing 1E removed the newly introduced synthetic managed marker while preserving existing business rows.

The broad run emitted a preservation row-set SHA-256 of `a1609fc29b83a6818de01a218be690a4a5a12ee35834718e83c2dbed54d33e53`. The test compared complete rows and ownership values across the rehearsal.

## 17. New automated tests

The Django tests cover legacy and closed behavior, permanent inventory, same-dataset stale and missing preconditions, quarantined drafts, ticket revocation, stale connector reports and master publication, credential rotation and revocation, bad/mismatched GUIDs, expiry, replay, cross-tenant access, PostgreSQL concurrent consumption and migration preservation. Windows tests exercise successful isolated XML export and reject invalid, ambiguous, incomplete and different-company responses. Flutter and PWA tests pin form provenance across a same-dataset revision change. Prior tests continue covering interrupted mirrors, cache authorization, realtime replay, claim attempts and Phase 0 holds.

## 18. Exact regression test results

| Suite | Phase 1D baseline | Phase 1E result |
| --- | ---: | ---: |
| Django broad on PostgreSQL | 765 passed | 773 passed |
| Django broad on SQLite | 725 passed, 40 skipped | 728 passed, 45 skipped |
| Focused PostgreSQL workspace and dataset suite | — | 15 passed |
| Windows connector | 206 passed, 1 skipped | 213 passed, 1 skipped |
| Windows desktop build | Succeeded | Succeeded, zero warnings and errors |
| Flutter Phase 1D file set | 27 passed | 28 passed in the targeted run |
| Final Flutter run including draft and repository suites | — | 82 passed |
| Browser realtime | 6 passed | 7 passed and TypeScript check passed |

The isolated PowerShell test and migration runners were stored in `%TEMP%/stockflow-phase1e-local`. The Django test runner invokes `manage.py test --settings=phase0_isolated_settings --noinput` and explicitly disables write and import flags. The final commands were as follows.

```powershell
# backend
$runner = "$env:TEMP/stockflow-phase1e-local"
& "$runner/test.ps1" -Postgres apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1
& "$runner/test.ps1" apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1
& "$runner/test.ps1" -Postgres apps.business.test_phase_one_cutover apps.business.test_dataset_operating_context --verbosity 2
& "$runner/makemigrations.ps1" -Postgres --check --dry-run
foreach ($migration in @(@('business','0007'), @('orders','0025'), @('tally','0041'), @('sync','0003'), @('business','0008'))) {
    & "$runner/sqlmigrate.ps1" -Postgres @migration
    & "$runner/sqlmigrate.ps1" -Postgres @migration --backwards
}

# repository root
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY = '0'
dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore --verbosity quiet
dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore --verbosity quiet
graphify update .
git diff --check

# mobile
flutter test --no-pub test/sync_test.dart test/tally_sync_control_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/tally_invoice_status_test.dart test/tally_ledger_sync_test.dart test/admin_abandoned_drafts_test.dart test/repositories_test.dart --reporter expanded

# frontend
npx tsc --noEmit
npm run test:run -- tests/lib/syncClient.test.ts
```

The .NET suite skips the opt-in live Tally test. SQLite skips PostgreSQL-specific trigger, concurrency, migration and planner checks. The disposable PostgreSQL server used version 18.6, loopback and synthetic data. The production database version and configuration were outside this rehearsal. Django reported no missing migrations.

## 19. Remaining live-verification requirements

Run the separately authorized non-production procedure on the target Tally and connector versions. Verify exact Company scoping when more than one company is open, compare the observed GUID to an independent reference, and check that there are zero Tally business writes. A Company export does not attest to the scope of a different XML operation. [Read-only verification plan](TALLY_COMPANY_IDENTITY_READONLY_VERIFICATION_PLAN.md)

## 20. Client rollout prerequisites

Validate managed protocol 2 interoperability against the intended builds in a coordinated pre-production rehearsal. Cover app restart, session and tenant change, PWA upgrade, offline forms and reconciliation after a revision transition with work in flight. Bring clients and the connector up to the floor before the first explicitly authorized entry into managed mode. Keep the Phase 0 holds and plan how to drain or review pending sync work.

## 21. Security and performance risks

An authenticated connector can report a forged result if its host or credential is compromised. The application retains only the fields and digest needed for audit. Expired or mismatched evidence requires explicit review. Company selectors and credentials must be maintained by authorized operators. Phase 1D's order-list sorting and serializer N+1 findings remain for the optimization phase. The initial Phase 1E telemetry added a query to dashboard analytics. The final operating-context query combines the lookups and the existing query-budget assertion verifies the result.

## 22. Rollback considerations

Before an authorized rollback after managed use, retain Brand timestamps and revisions, per-draft and queued revisions, the replay scope fields and consumed challenge/evidence rows. Reverse schema changes would drop those columns and tables. Narrowing realtime scope after managed markers have been stored may fail for long values. Treat a forward fix with commercial operations paused as the safer default after managed entry. A destructive downgrade would require a separately reviewed preservation and restoration plan.

## 23. Phase 1E acceptance checklist

| Requirement | Disposition |
| --- | --- |
| Durable marker and managed mutation fencing | Implemented and tested locally with synthetic fixtures |
| Existing record preservation, legacy access and permanent inventory | Exercised in PostgreSQL and SQLite compatibility paths |
| Exact authenticated identity observation and replay protection | Verified with mocks and real PostgreSQL transactions |
| Browser and Flutter stale-draft protection | Automated provenance and cache coverage. Installed client rollout remains unverified. |
| Actual vendor identity and target XML semantics | Pending separately authorized live read-only verification |
| Phase 0 outbound write hold and production safety | Existing controls retained. Verification used disposable data and mocked Tally transport. |

## 24. Phase 2 readiness recommendation

| Readiness class | Disposition |
| --- | --- |
| Implemented and locally verified | Workspace revision contract, additive schema, draft and connector fencing, replay protections |
| Mock-verified with live work pending | Scoped Tally Company export and GUID extraction |
| Coordinated rollout required | PWA, Flutter and Windows connector protocol 2 and operational handling of stale drafts |
| Later attribution required | Historical owner attribution, manifest execution and approved review of ambiguous records |
| Later lifecycle work required | Dataset activation and switching, retirement, restoration, and operational review of old uncertain jobs or stale edits |
| Separate production authorization required | Deployment, migrations against production and any real attribution |

**Phase 1E** — CONDITIONAL PASS. **Overall Phase 1** — CONDITIONAL PASS. **Synthetic Phase 2 development** — Ready when explicitly authorized. **Actual historical attribution** — NO-GO. The authorized Phase 1E work ends with local source, verification and this report.
