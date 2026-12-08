# Phase 0 security and tenant isolation

**28 November 2026 · Local implementation · Phase 0 acceptance FAIL · Phase 1 NO-GO**

## 1. Executive summary

Phase 0 adds tenant-scoped customer access, authenticated bulk import, connector claim and report checks, transaction-safe invoice reconciliation, Windows credential protection, and safer diagnostics. Django and the Windows connector hold all Tally voucher and ledger creation, including controlled test creates. Existing jobs and financial snapshots are retained. Eligible invoice reconciliation can still request readback.

The focused checks passed. The broad Django and connector suites still fail and Phase 0 has not met full regression acceptance.

## 2. Initial repository state

The working tree was already dirty at `363d75c`. Customer and order files had tracked changes. The Tally Django app, Windows connector, and audit were present as working-tree additions. This implementation used the files on disk and retained existing changes. Git HEAD alone does not reproduce the starting implementation. [Initial audit](TALLY_INTEGRATION_COMPLETE_AUDIT.md)

## 3. Source verification and finding dispositions

| Audit finding | Starting behavior and Phase 0 disposition |
|---|---|
| T-01 · Customer tenant scope | **PARTIALLY FIXED.** The initial admin customer query could start from the full table. Customer list, search, detail, edit, deactivate, customer-related agent transfer, realtime snapshot and order/invoice reads now apply ownership at entry. The two-tenant regression exercises the customer, order and assignment boundary. Broader regression and historical-data attribution remain open. [Customer view](../../backend/apps/customers/views.py#L40) · [Ownership](../../backend/apps/tally/customer_workflow.py#L15) · [Orders](../../backend/apps/orders/views.py#L76) |
| T-02 · Standard regular Sales | **FIXED AND VERIFIED for write containment.** The previous standard flow produced regular intent. Public standard and test creation, sales write retry, normal claims, success reports for write claims, and the two connector import transports are now gated. Mock transport tests cover Sales, Receipt, Payment, Purchase and Journal. Production Optional creation remains a later deliverable. [Claims and reporting](../../backend/apps/tally/views.py#L630) · [Connector write boundary](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/XmlTallyDataSource.cs#L252) |
| T-03, T-06, T-17 · Stale job refresh, approved master versions and durable enqueue | **DEFERRED WITH JUSTIFICATION.** Approval revisions, replacement policy and outbox work belong with the future Optional lifecycle. The Phase 0 hold prevents automatic writes with prior payloads. [Historical findings](TALLY_INTEGRATION_COMPLETE_AUDIT.md#17-confirmed-findings) |
| T-04, T-05, T-07–T-09, T-16, T-20–T-22 · Company lifecycle, publication behavior, billing and performance | **DEFERRED WITH JUSTIFICATION.** No dataset, archival, field ownership, financial extraction or scheduling redesign. Tenant and connection checks were added where those paths touch authorization. [Business alternatives](TALLY_INTEGRATION_COMPLETE_AUDIT.md#20-architecture-alternatives) |
| T-10 · Customer-level outstanding ownership | **PARTIALLY FIXED.** The implementation now resolves a customer and ledger within Brand and connection ownership. Legacy reverse links require an unambiguous match. The phase did not verify live finance or authoritative balance correctness. [Outstanding](../../backend/apps/tally/views.py#L3273) |
| T-11 · Reconciliation transaction | **FIXED AND VERIFIED** on isolated PostgreSQL. Dedicated and generic invoice requests serialize on the job row, repeated requests do not duplicate the audit action, and a failed audit rolls back job state. Ledger retry also locks its row within a transaction. [Reconcile](../../backend/apps/tally/views.py#L2420) · [Regression](../../backend/apps/tally/test_phase0_security.py#L27) |
| T-12 · Credential scope and revocation | **PARTIALLY FIXED.** Existing key and registered-agent authentication already checked active/revoked credentials. Claims now distinguish API key records and connection agents. Brand API keys retain their authorized tenant-wide scope, and revocation does not retroactively interrupt an executing request. [Authentication](../../backend/apps/tally/authentication.py) · [Claimant and target checks](../../backend/apps/tally/views.py#L280) |
| T-13 · Sensitive diagnostics | **PARTIALLY FIXED.** Server job failure text, API exception diagnostics, notification logs, connector HTTP/XML failures and local activity/error logs no longer copy the reviewed arbitrary payloads into new messages. Existing logs, backups, and proxy/worker log configuration were outside the local test scope. [API diagnostics](../../backend/config/api_exception_handler.py#L18) · [Connector HTTP](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/TallyBackendClient.cs) · [Local logging](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Logging/FileLogger.cs) |
| T-14 · Legacy bulk import | **FIXED AND VERIFIED.** The existing URL used by Flutter and the web now authenticates through DRF, requires an admin tenant, validates rows and resolves agent assignments within that tenant. The mixed-authorization batch test confirms zero inserts. [Import](../../backend/apps/customers/views.py#L135) |
| T-15 · Plaintext registered connector token | **FIXED AND VERIFIED** on a disposable Windows SQLite database. CurrentUser DPAPI protects the token and related connection settings, and migration of a synthetic legacy row retained readable credentials without keeping them in the JSON row. Historical copies and workstation rollout remain outside the test. [Storage](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Data/SqliteSettingsRepository.cs) · [Fixture](../../tally-agent/tests/StockFlowTallyAgent.Tests/PhaseZeroSecurityTests.cs) |
| T-18 · Shared HTTP auth state | **FIXED AND VERIFIED.** Each request receives its own authentication headers. Concurrent mocked requests verified that the two credential modes stayed independent. [HTTP client](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/TallyBackendClient.cs) |
| T-19 · Duplicate outcome across dates and connections | **PARTIALLY FIXED.** Readback-only requests and write holds prevent a new create from these paths in Phase 0. Cross-date and cross-connection reconciliation and the future create idempotency design still need validation. [Connector invoice service](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyInvoiceSyncService.cs) |
| T-23 · Master sync request claim result | **PARTIALLY FIXED.** Reports check authenticated claimant, connection and active lease. The request still associates a completed run by connection and time. An exact request-to-run identifier and per-lease generation would further distinguish a re-claim by the same connector. [Request report](../../backend/apps/tally/views.py#L598) |
| T-24 · Default test backend | **FIXED AND VERIFIED** at source/build level. The Windows desktop requires an explicit HTTPS backend or HTTP loopback for local development. The production HTTP client rejects redirects. Deployment configuration verification is separate. [URL and client selection](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/TallyBackendClient.cs#L43) · [HTTP handlers](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/ServiceCollectionExtensions.cs#L24) |

## 4. Confirmed vulnerabilities and safety failures

The initial code contained the customer queryset exposure, unauthenticated bulk customer operation, plaintext registered connector token, regular Sales write path, and an invoice reconciliation row lock outside an explicit transaction. The Phase 0 review also found that the agent profile route lacked an authentication requirement and the agent deactivation transfer did not scope its target to a tenant. Both were changed. No live application or Tally instance was used to reproduce these conditions. [Agent operations](../../backend/apps/agents/views.py)

## 5. Guards present before Phase 0

Several Tally admin routes already scoped connection and record lookups via `admin_company`. Registered connector authentication already rejected a disabled connection, and API key authentication already rejected revoked or expired keys. Invoice polling already used row/connection locks and regular success required voucher readback evidence. Those existing checks were retained where compatible with the hold. [Tally admin and connector permissions](../../backend/apps/tally/permissions.py) · [Authentication](../../backend/apps/tally/authentication.py)

## 6. Changed files

| Files | Change |
|---|---|
| [Customer views](../../backend/apps/customers/views.py), [serializer](../../backend/apps/customers/serializers.py), [tests](../../backend/apps/customers/tests.py) | Server-owned scope, safe agent assignment, authenticated import, tenant-local notifications and contract coverage. |
| [Agent views](../../backend/apps/agents/views.py), [serializer](../../backend/apps/agents/serializers.py), [tests](../../backend/apps/agents/tests.py) | Tenant-specific profile, CRUD and customer-transfer paths, plus branded fixtures. |
| [Order views](../../backend/apps/orders/views.py), [serializer](../../backend/apps/orders/serializers.py), [realtime snapshot](../../backend/apps/sync/views.py), [inventory tests](../../backend/apps/items/tests.py) | Scope customer-related order and invoice access, validate assignment, preserve local dispatch invoices, and verify historical order snapshots with tenant-owned fixtures after item purge. |
| [Tally customer workflow](../../backend/apps/tally/customer_workflow.py), [customer admin views](../../backend/apps/tally/customer_workflow_views.py), [Tally REST views](../../backend/apps/tally/views.py), [services](../../backend/apps/tally/services.py), [serializers](../../backend/apps/tally/serializers.py) | Ownership chain, related metadata and assignments, report state and lease checks, write holds and readback transactions. |
| [API exception handler](../../backend/config/api_exception_handler.py), [notification utilities](../../backend/apps/notification/utils.py), [worker tasks](../../backend/apps/notification/tasks.py) | Bounded diagnostics without exception or provider payloads. |
| [Connector settings DTO](../../tally-agent/src/StockFlowTallyAgent.Core/Models/ConnectionSettings.cs), [SQLite](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Data/SqliteSettingsRepository.cs), [HTTP factories](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/ServiceCollectionExtensions.cs), [backend client](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/TallyBackendClient.cs), [XML transport](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/XmlTallyDataSource.cs) | DPAPI migration, explicit backend, per-request authorization, transport hold and safe error metadata. |
| [Connector invoice](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyInvoiceSyncService.cs), [ledger](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyLedgerSyncService.cs), [master sync](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallySyncService.cs), [file logger](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Logging/FileLogger.cs) | Independent readback-only/validation behavior and diagnostic sanitization. |
| [Window](../../tally-agent/src/StockFlowTallyAgent.Desktop/MainWindow.xaml.cs), [settings](../../tally-agent/src/StockFlowTallyAgent.Desktop/Views/SettingsView.xaml.cs), [dashboard](../../tally-agent/src/StockFlowTallyAgent.Desktop/Views/DashboardView.xaml.cs), [history](../../tally-agent/src/StockFlowTallyAgent.Desktop/Views/HistoryView.xaml.cs) | Explicit endpoint UI and sanitized exceptions. |
| [New Django tests](../../backend/apps/tally/test_phase0_security.py), [PostgreSQL finalize tests](../../backend/apps/tally/test_finalize_postgres.py), [PostgreSQL HTTP tests](../../backend/apps/tally/test_invoice_http_postgres.py) | Add security and transaction tests and align existing PostgreSQL tests with readback and sanitized reporting. |
| [New connector tests](../../tally-agent/tests/StockFlowTallyAgent.Tests/PhaseZeroSecurityTests.cs), [HTTP fixtures](../../tally-agent/tests/StockFlowTallyAgent.Tests/TallyBackendClientTests.cs), [SQLite fixtures](../../tally-agent/tests/StockFlowTallyAgent.Tests/SqliteSettingsRepositoryTests.cs), [invoice fixtures](../../tally-agent/tests/StockFlowTallyAgent.Tests/InvoiceSafetyTests.cs), [stock fixtures](../../tally-agent/tests/StockFlowTallyAgent.Tests/StockMasterImportTests.cs), [sync fixtures](../../tally-agent/tests/StockFlowTallyAgent.Tests/UnitTest1.cs) | Mock write holds, request isolation, Windows storage migration and sanitized diagnostic assertions. |
| `graphify-out/` | Regenerated code graph under the repository instruction. |

## 7. Authorization and tenant isolation

The server derives ordinary admin and agent customer scope from the authenticated user's Brand. An explicitly selected tenant remains available to a super-admin through the existing Tally admin resolver. For an older customer without a direct company, a same-tenant agent supplies ownership. Conflicting or unattributed ownership is denied. Existing tenant-owned legacy forward ledger links remain readable when both ledger and connection match the owner. Standalone tenants can create, assign and manage their customers without Tally or group assignments. Group-derived agent access additionally checks Brand, group connection and agent membership.

The existing JSON route for bulk customer import remains registered as a DRF function view. Unknown or foreign agent references produce the same safe validation response. A rejected agent assignment prevents the whole batch from persisting. Non-ownership row validation errors preserve the existing partial-import behavior. Bulk imported names and arbitrary provider text are omitted from error bodies.

Connector operations verify authenticated connection and tenant where applicable. Agent and API-key claimants cannot report each other's jobs. Existing revocation remains enforced. Associated stock and financial reads keep tenant and connection predicates. There is no customer payment write API in scope. Tally voucher and outstanding reads remain available to authorized users.

## 8. Outbound Tally write containment

The server rejects standard and test invoice create requests, removes automatic enqueue from dispatch and approval, and rejects Sales write retries. It advertises outbound writes as disabled regardless of environment flags. A legacy queued invoice is excluded from connector claiming unless an operator explicitly requests readback on a supported historical state and the connector advertises support. That operation retains the previously approved snapshot and original connection. A previous write claim cannot report new write success through the Phase 0 report route.

Standard ledger jobs can still be validated, and the existing admin reconciliation infrastructure remains in place. Test ledger creation and connector ledger write success are held. The desktop separately blocks voucher and ledger import calls before HTTP dispatch, including when a mock server supplies permissive flags. No fallback to regular vouchers and no automatic Tally regularization is possible through the held import paths.

## 9. Reconciliation transactions

Reconciliation uses `transaction.atomic()` and locks the specific job row, including on joins with nullable relations. Scope, claim identity, lease and transition checks occur in the locked operation. An already queued readback request returns the same state without adding another audit event. Requesting a readback does not make an external call inside the database transaction. A failed audit write rolls back the transition. Uncertain results do not schedule a new create.

## 10. Credentials and logging

SQLite upgrades settings on first read under a write transaction. It re-reads the legacy settings while locked, encrypts credentials/settings with Windows CurrentUser DPAPI, verifies decryption, then removes plaintext JSON keys and commits. SQLite secure deletion is enabled on the repository connection. The upgrade does not erase historical backups, exported configuration or every possible pre-existing filesystem copy. The same Windows user profile remains necessary to decrypt the records.

Backend HTTP authentication is request-local. Settings and error paths use status, operation, job/run IDs and exception types where appropriate. Provider exception text and unrestricted XML are omitted from new runtime failures. Legacy on-disk logs and previously captured diagnostics were not opened or rewritten.

## 11. Migration requirements

No PostgreSQL schema or data migration is required for these changes. The local SQLite key-value upgrade is performed by the connector, with no table migration. The isolated PostgreSQL test cluster applied repository migrations to its disposable test database only.

## 12. New automated tests

The Django security suite uses two fixture Brands, independent agent/admin accounts and separate Tally connections. It covers tenant customer CRUD and search authorization, assignment rejection, standalone creation, atomic bulk authorization, wrong-company claims, token revocation, legacy-job and snapshot preservation, rollback on reconciliation failure, and serialized/repeated reconciliation. PostgreSQL-backed tests cover actual row locks and HTTP claim behavior.

The Windows test suite uses a fake Tally HTTP transport and temp SQLite. It covers five voucher classes and ledger import being held before any HTTP call, concurrent authentication contexts, DPAPI conversion and non-retention of arbitrary diagnostics.

## 13. Exact test commands

The backend commands below ran from `backend/` with a temporary PowerShell wrapper outside the repository. It invokes `./.venv/Scripts/python.exe manage.py test --settings=phase0_isolated_settings --noinput`. Without `-Postgres` it uses in-memory SQLite. With `-Postgres` it uses the test cluster initialized in a new temp directory, bound only to `127.0.0.1` on a dynamically chosen port, with the test database name `test_stockflow_phase0`. Its data directory and PostgreSQL role were verified before Django testing. The harness used an in-memory broker/channel layer, local-memory mail, synthetic secrets, no Firebase credentials, and a temporary media directory. The test settings turn normal Tally flags off and fixtures independently turn them on to test the hold.

```powershell
$p = Join-Path ([IO.Path]::GetTempPath()) 'stockflow-phase0-8fae20'
& (Join-Path $p 'test.ps1') -Postgres apps.tally.test_phase0_security apps.tally.test_finalize_postgres apps.tally.test_invoice_http_postgres
& (Join-Path $p 'test.ps1') apps.tally.test_customer_workflow apps.customers apps.agents apps.orders.tests.UnpackedOrderItemsSuccessTests apps.orders.tests.NotifyFailureResilienceTests apps.orders.tests.PartialDispatchNotificationTests apps.tally.test_sync_audit.SyncAuditTests.test_duplicate_dispatch_has_one_immutable_invoice
& (Join-Path $p 'test.ps1') apps.customers apps.agents apps.items apps.orders apps.tally apps.sync
```

From the repository root:

```powershell
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY = '0'
dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore --filter FullyQualifiedName~PhaseZeroSecurityTests --verbosity quiet
dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore --verbosity quiet
dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore --verbosity quiet
graphify update .
```

From `mobile/`:

```powershell
flutter test --no-pub test/tally_sync_control_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/tally_invoice_status_test.dart
```

## 14. PostgreSQL verification

The initial PostgreSQL harness inherited SQLite migration skipping, which failed before tests ran. The PostgreSQL harness was corrected to use actual migrations. An early executed run found a nullable-join row-lock error. Restricting the lock to the invoice job row fixed that error. The final result is recorded with the suite totals below.

## 15. Regression results

| Run | Result |
|---|---|
| PostgreSQL 18 with real migrations, HTTP and row locking | **21 passed**, 0 failed, 0 skipped. The temporary cluster was stopped after verification. |
| Focused Django SQLite regression | **66 passed**, 0 failed, 0 skipped. Covers customer and agent management, Tally customer/group workflow, order packing and dispatch, notification failure handling and idempotent invoice generation. |
| Broad Django SQLite regression | **661 passed**, 22 failed assertions, 6 errors, 14 skipped, 703 total. The isolated PostgreSQL run independently covered locking tests skipped by SQLite. |
| Focused Windows connector tests | **7 passed**, 0 failed, 0 skipped. |
| Broad Windows connector tests | **176 passed**, 23 failed, 1 skipped, 200 total. The skip was the opt-in local Tally read-only test. |
| Windows desktop build | **Succeeded** with 10 warnings in connector nullable-reference and ODBC async code, 0 errors. |
| Flutter sync, customer admin and invoice widgets | **14 passed**, 0 failed, 0 skipped using fixture responses. |

**Failure attribution.** All 23 remaining .NET failures are in legacy invoice or ledger write suites that expect the service to proceed with write-enabled execution. The old Django claim tests that dereference a now-held job account for all six errors. Other Django tests still expect controlled or standard writes, unowned legacy visibility, or the old error/status contract. The grouping assertion expects one line even for incompatible stock masters, while the grouping implementation includes stock identity in its grouping key. The grouping implementation was unchanged in Phase 0. The dirty starting tree was not run as a test baseline, so a pre-existing failure is not claimed where it was not observed directly. [Grouping implementation](../../backend/apps/tally/invoicing.py#L12) · [Legacy claim assertions](../../backend/apps/tally/test_sync_audit.py)

## 16. Remaining security risks

- Brand keys retain their tenant-wide operation scope. In-flight activity that started before revocation or before a connector update requires outcome tracking. Deploying the server and connector at different times would require care to preserve the write hold.
- Synchronization request reports have a claimant and expiry check. Exact per-lease tokens and request-to-run binding are still open. Reconciliation metadata is a connector assertion rather than a second independent server query to Tally.
- Ownership is enforced in application queries, with no new database-wide cross-table invariants. Ambiguous legacy rows require later authorized attribution. Some unrelated agent inventory endpoints were outside the customer/ERP changes.
- Prior SQLite backups, workstation profile migrations, deployment logs, historical diagnostics and external infrastructure were unverified.

## 17. Implementation limits and blockers

The phase did not change company lifecycle, datasets, customer or order archival, dispatch eligibility, category mapping, financial calculations, invoice versioning, or synchronization scheduling. No actual Tally export or import was used. Standard and Optional creates are held pending an approved production policy. Current Flutter screens can still show historical job states or offer a blocked action, which the backend rejects.

## 18. Rollback considerations

The server-side write hold must remain in effect during any rollback. Reverting to pre-Phase-0 server code with old write flags enabled would reintroduce regular voucher risk. Keep approved snapshots, existing jobs and reconciliation history. Older connector binaries cannot read newly DPAPI-protected token keys. Prefer a credential-aware connector rollback or explicit re-pairing under the original authorized Windows profile. Do not restore a plaintext settings backup as a routine recovery step.

## 19. Actions performed and excluded

Work took place in the existing local working tree and isolated test resources. There were no commits, pushes, deployments, production access, production service restarts, production migrations, business-record updates, or live Tally master/voucher writes. Phase 1 did not start.

## 20. Acceptance checklist

- [x] Tenant-scoped customer APIs and authenticated, tenant-bound bulk import implemented.
- [x] Phase 0 holds server and connector outbound writes without rewriting approved snapshots.
- [x] Readback transitions use transactional row locks and preserve uncertain outcomes.
- [x] DPAPI migration and per-request HTTP authorization exercised on Windows with synthetic credentials.
- [x] No PostgreSQL production schema migration required.
- [ ] Complete regression acceptance and verify the legacy/standalone cases listed above.

## 21. Phase 1 readiness

**Phase 0 acceptance is FAIL. Phase 1 readiness is NO-GO.** Complete regression acceptance against the Phase 0 contract, including legacy ownership fixtures and held jobs, before approving Phase 1 or rollout. Keep the write hold active during that work.
