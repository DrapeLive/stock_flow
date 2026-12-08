# Phase 12D2 — Incremental accounting and financial synchronization

1 December 2026 · **CONDITIONAL PASS for synthetic development** · **Production NO-GO**

StockFlow now publishes verified synthetic full, native incremental and fingerprint-filtered voucher history. The capture retains immutable voucher versions and validates postings, bill allocations and current master evidence before accepting changes. Voucher progress and official balance verification keep separate coverage and freshness. [Executed evidence](examples/PHASE_12D2_SYNTHETIC_INCREMENTAL_ACCOUNTING_SYNCHRONIZATION.json) · [Phase 12 roadmap](PHASE_12_COMPLETE_INTEGRATION_AND_PERFORMANCE_GAP_ANALYSIS.md)

## Source audit and Ponytail reuse

| Existing boundary | Phase 12D2 behavior |
| --- | --- |
| Managed scheduler and fleet | The existing manual and scheduled refresh request leases one provider window to one enrolled installation. The synthetic accounting admission identifies the operation before extraction. The same start, batch, finalize and recovery sequence uses the original lease, installation and window. The Windows worker still uses the protected SQLite mutex and checks both accounting journals before recovery. [Scheduler](../../backend/apps/tally/scheduling.py) · [Fleet](../../backend/apps/tally/fleet.py) · [Connector worker](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/FleetWorker.cs) |
| Master authority | Phase 12D1's complete baseline, company generation and per-component membership gate every posting ledger, its group and the voucher type. The capture validates those dependencies during staging and again during publication. Stable GUIDs bind the relationships. [Master synchronization](../../backend/apps/tally/master_sync.py) · [Readiness](../../backend/apps/tally/stock_mapping.py) |
| Financial capture and reporting | The existing voucher batch receipts, immutable versions, bill observation rows, reconciliation, current reporting selectors and archive views carry the new scope. Reports select the newest eligible evidence by stable identity before applying the accounting date filter. A newer held version suppresses the older eligible version even when its new date falls outside that report. [Financial capture](../../backend/apps/tally/financial_capture.py) · [Voucher publication](../../backend/apps/tally/voucher_history.py) · [Financial reports](../../backend/apps/tally/financial_reporting.py) · [Archive](../../backend/apps/tally/financial_archive.py) |
| Protected invoices | An incremental conflict with the exact protected voucher, party and native master identity holds the financial version and enqueues existing invoice diagnostics. A matching invoice reference by itself cannot establish a link. A material change requires a fresh authorized read-only observation before the projection can accept it. An unresolved review still requires separate settlement authority. [Invoice read-back](../../backend/apps/tally/invoice_rehearsal.py) · [Reconciliation](../../backend/apps/tally/invoice_reconciliation.py) · [Diagnostics](../../backend/apps/tally/admin_health.py) |

The implementation reuses one scheduler and the existing financial publisher, reporting and recovery services. The only schema addition is a financial checkpoint row per connection and workspace revision. Master checkpoint references retain master semantics.

## Provider contract and coverage

The test profile is `SYNTHETIC_VOUCHER_V1`. It requires explicit synthetic settings and the verified disposable loopback PostgreSQL identity. The admitted source is a complete, frozen **company-wide, all-dates history scope** for Sales, Receipt, Payment, Credit Note and Debit Note. Source window positions use a separate lower-exclusive, upper-inclusive marker and GUID tie-breaker. Voucher GUID identifies the object. Source voucher revision records provenance independently of the material fingerprint. Reporting periods filter posting dates after selection of the latest authoritative version. An October report therefore excludes an October receipt that the source subsequently moved to September. The source boundary does not move with the selected reporting period.

- **Full baseline.** Positive terminal count and digest must agree with the received voucher details. A previously known voucher needs an explicit source retirement state if it is no longer active. A successful compatible reset publishes a new baseline in its source epoch.
- **Native incremental.** The change manifest proves the bounded update set, per-page receipts and effective identity count. A zero-change terminal window requires positive metadata and advances only the voucher cursor. Exact retry uses the original batch index and canonical payload hash.
- **Fingerprint-filtered complete extraction.** The connector reads committed fingerprints in pages of at most 500, pinned to one publication. The provider still supplies the entire authorized census. The connector uploads changed details and a final identity-to-fingerprint census digest. The backend reconstructs the same census from committed versions and new details. An omitted identity without explicit retirement cannot produce a complete matching digest. A source revision change can require a new complete detail version even when the accounting fingerprint is unchanged.

Windows validates the source XML fixture, terminal detail count and digest, unique identities, deterministic source page order and byte limits before uploading. A voucher is accepted as one complete representation. No posting or allocation can become authoritative on its own. Installed provider support remains unverified for native bounds, tie ordering, terminal coverage, deletion visibility, reset behavior and stable cross-page reads. The existing XML `fromAlterId` parameter remains unused. Tally's own CID/AID rules establish internal synchronization behavior. The published collection features provide sorting and filters. StockFlow needs separate positive evidence for third-party reads. ODBC company-GUID, voucher and bill allocation extraction remain unsupported. XML transport retains the existing 30-second default deadline, 8 MiB response ceiling and per-endpoint serialization. [TallyPrime synchronization FAQ](https://help.tallysolutions.com/tally-prime/data-management/synchronisation-faq-tally/) · [Tally collection attributes](https://help.tallysolutions.com/collection-definition-attributes/) · [XML adapter](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/XmlTallyDataSource.cs) · [ODBC adapter](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Odbc/OdbcTallyDataSource.cs)

## Accounting, publication and recovery

Each accepted voucher carries all of its postings and allocation evidence. Exact decimal amounts conserve the posting and available base-currency totals. Allocations require the identified party posting and verified bill identity across company, ledger, customer and currency. A reversal must identify one exact opposite original allocation. Replacing a voucher stores a new version with its own child identities. Positively cancelled and deleted versions are retained for history and excluded from regular activity totals. Missing, malformed, duplicate or out-of-window details leave prior authority intact.

Finalization commits voucher versions, current projection, bill evidence, the financial checkpoint and existing sync and diagnostic events within the same Brand transaction. An injected failure before checkpoint advancement rolled back the entire publication. An interrupted staged window remained recoverable by the original installation after positive provider-idle and clear-journal evidence. A failed staged representation remained retained and ineligible; the next admitted capture resumed from the last committed checkpoint. Replaying a successful finalize returned the existing outcome. A late original generation, wrong installation, foreign company or expired ownership cannot obtain new authority.

Official outstanding, opening and closing balances continue through their independent verified captures. Bill-wise outstanding takes independent source evidence under the existing bill scope. The continuous fixture published a new receipt, moved it from October 2026 to September 2025, changed its partial and on-account allocations, observed a USD advance and explicit retirement, and compared the resulting current state against a known complete accounting reference. Injected bill and voucher staging failures left no batch receipt, bill or voucher version visible. A separate failed outstanding observation left official balances unavailable with verified voucher activity already present. A later explicit official zero was verified. The independent opening and closing fixture used 100.00 and 65.00. Reversal and held-version tests exercised exact opposite allocations and suppression across reporting periods.

The protected rehearsal used the original approved invoice and synthetic Optional CREATE receipt, verified the earlier Regular observation, held the new incremental discrepancy, authorized a read-only observation, and required separate settlement before accepting fresh corrected financial evidence. A subsequent incremental conflict reopened a distinct finding and required a second settlement. The restored company rejected the archived financial checkpoint at cursor 7, established fresh current master and financial baselines, and accepted a native receipt at cursor 8 under the original verified CREATE, exact continuation and reciprocal association. Current reporting preserved INR 540.00 receivable, 90.00 in pending bills and 10.00 of receipt activity. Archived capture and protected hashes remained accessible. The authorization probe at 0, 50 and 200 additional unpermitted ledgers took 60.6, 91.6 and 122.4 ms using 2, 1 and 1 SQL statements respectively. [Rehearsal](../../backend/apps/tally/test_compound_lifecycle.py)

## Real Windows loopback

The opt-in regression launched the Windows connector as a separate process, with synthetic XML data, temporary protected SQLite and real loopback HTTP to the Django test server backed by disposable PostgreSQL. It ran a full baseline, a native receipt delta and a fingerprint no-change capture. The test dropped all three genuine finalize responses after the full commit. A fresh Windows process recovered the prior window and read its committed cursor from Django. The independent listener restart exercised durable recovery from database state. The fingerprint capture transferred a coverage declaration without uploading unchanged voucher details. The evidence records provider fixture calls, request and response body bytes, test-process memory and elapsed time separately from the in-process cohorts.

## Schema and migration

Migration `0053_financial_checkpoint` adds one dedicated table with a unique technical connection and workspace revision. It references the verified full baseline and last committed financial publication. It carries company, dataset, epoch, profile, normalization, source scope, cursor, coverage count and manifest digest. Current immutable voucher versions supply the fingerprints, so the checkpoint row does not grow in proportion to history. The migration infers no legacy baselines and its Python reverse guard rejects committed evidence loss. Executing raw reverse SQL bypasses the Python guard and would drop the table. Forward and reverse SQL were inspected on the disposable PostgreSQL harness. [Migration](../../backend/apps/tally/migrations/0053_financial_checkpoint.py) · [Checkpoint](../../backend/apps/tally/accounting_incremental.py)

## Performance and release gates

The accounting cohorts use 100 and 1,000 vouchers with two postings and one allocation per starting voucher. Input and upload columns distinguish a complete source scan from a native delta. Upload bytes are compact request JSON, and staging and publication each include the backend work for those requests. Brand hold measures the first acquisition through commit.

| Vouchers | Strategy | Extracted | Uploaded | Upload bytes | Fingerprint download bytes | Finalization SQL | Stage s | Finalize s | Brand hold s |
| ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 100 | Full | 100 | 100 | 140,289 | 0 | 669 | 1.23 | 1.56 | 1.54 |
| 100 | Native unchanged | 0 | 0 | 1,453 | 0 | 64 | 0.29 | 0.23 | 0.21 |
| 100 | Native 1% | 1 | 1 | 2,527 | 0 | 75 | 0.31 | 0.31 | 0.28 |
| 100 | Native 5% | 5 | 5 | 6,829 | 0 | 95 | 0.29 | 0.31 | 0.29 |
| 100 | Native 10% | 10 | 10 | 12,225 | 0 | 120 | 0.42 | 0.36 | 0.33 |
| 100 | Fingerprint unchanged | 100 | 0 | 1,458 | 11,529 | 64 | 0.29 | 0.27 | 0.24 |
| 100 | Fingerprint 1% | 100 | 1 | 2,551 | 11,529 | 75 | 0.38 | 0.33 | 0.28 |
| 1,000 | Full | 1,000 | 1,000 | 1,393,458 | 0 | 6,069 | 9.49 | 16.48 | 16.46 |
| 1,000 | Native unchanged | 0 | 0 | 1,454 | 0 | 64 | 0.27 | 0.32 | 0.30 |
| 1,000 | Native 1% | 10 | 10 | 12,204 | 0 | 120 | 0.31 | 0.43 | 0.41 |
| 1,000 | Native 5% | 50 | 50 | 55,304 | 0 | 320 | 0.49 | 0.96 | 0.92 |
| 1,000 | Native 10% | 100 | 100 | 109,355 | 0 | 570 | 0.92 | 1.51 | 1.49 |
| 1,000 | Fingerprint unchanged | 1,000 | 0 | 1,459 | 111,094 | 64 | 0.28 | 0.37 | 0.34 |
| 1,000 | Fingerprint 1% | 1,000 | 10 | 12,381 | 111,094 | 120 | 0.27 | 0.53 | 0.50 |

The 1,000-voucher full publication originally executed 7,069 SQL statements. Reusing the posting-ledger set already validated inside the Brand transaction removed exactly 1,000 repeated queries on the matched rerun. At 1,000 records one checkpoint row was 480 bytes. The retained evidence column grew from 1,303,780 bytes to 1,526,110 bytes across the matched sequence. The fingerprint route limited each response to 500 identities and transferred 111,094 bytes across two fingerprint pages. The final current-version selector executed 3 SQL statement in 13.8 ms on the 1,000-voucher fixture. The backend still reconstructs effective evidence and the connector still accumulates a full fingerprint census during fallback.

| Real HTTP loopback | Provider fixture calls | HTTP request body bytes | HTTP response body bytes | Checkpoint response bytes | Peak test process MiB | Elapsed s |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| FULL | 1 | 3,088 | 4,469 | 19 | 82.4 | 3.31 |
| NATIVE | 1 | 3,418 | 4,967 | 498 | 82.1 | 2.14 |
| FINGERPRINT | 1 | 2,097 | 5,698 | 1,245 | 80.3 | 2.10 |

The matched overlap samples were one financial reader at 1011 → 2033 ms, one order at 77 → 893 ms, and one packing request at 94 → 788 ms. Each completed successfully. Installed-provider latency, the 5,000-voucher cohort, absolute process memory at larger cohorts and representative contention remain open.

Phase 12D3 must remediate large full master Brand lock holds, larger incremental publication contention, financial capture and retained-version query costs, financial dashboard concurrency, restored-customer authorization cost, notification claim latency and sustained incident backlog, large fingerprint/manifest memory and transfers, and provider payload/deadline constraints. The Phase 12D1 full master benchmark took up to 145.56 seconds for 2,500 ledgers and 2,500 stock masters, with 25,157 publication SQL statements and Brand holds from 51.60 to 114.85 seconds. The Phase 12A 20-reader and delivery-claim findings remain release blockers. The final representative scale and integration regression require separate authority. [Phase 12D1 report](PHASE_12D1_INCREMENTAL_MASTER_SYNCHRONIZATION_REPORT.md) · [Phase 12A report](PHASE_12A_PERFORMANCE_REMEDIATION_AND_CONCURRENCY_REPORT.md)

## Regression and reproduction

Backend commands ran from `backend` through the `phase0_isolated_settings` disposable harness. PostgreSQL used unique local test database names, with `test_stockflow_phase0` reserved for the signed historical and role fixtures. The runner uses loopback, disabled accounting writes and test imports, a memory broker and `STOCKFLOW_RUN_LOCAL_TALLY_READONLY=0`.

| Check | Reproduction command |
| --- | --- |
| Focused accounting | `test.ps1 -Postgres apps.tally.test_accounting_incremental.IncrementalAccountingTests` |
| Actual Windows loopback | `test.ps1 -Postgres apps.tally.test_accounting_incremental.IncrementalAccountingTests.test_actual_windows_connector_http_loopback` with `STOCKFLOW_PHASE12D2_WINDOWS_ROUNDTRIP=1` after building the .NET test project |
| Accounting cohorts and overlap | `test.ps1 -Postgres apps.tally.test_accounting_incremental.IncrementalAccountingTests.test_matched_financial_workloads` with `STOCKFLOW_PHASE10C_BENCHMARK=phase12` and separate `STOCKFLOW_PHASE12D2_BENCHMARK=100` and `1000` runs |
| Baseline master fixture | `test.ps1 -Postgres apps.tally.test_master_sync` |
| Broad backend | `test.ps1 -Postgres apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 2 --parallel 4`, and the same app list without `-Postgres` or `--parallel` for SQLite |
| Compound lifecycle | `test.ps1 -Postgres apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase12c_populated_company_lifecycle` with `STOCKFLOW_PHASE12C_REHEARSAL=1`. Repeat in separate runs with `STOCKFLOW_PHASE12D1_RESTORATION=1` and `STOCKFLOW_PHASE12D2_RESTORATION=1`. |
| Lifecycle and readiness | `test.ps1 -Postgres apps.tally.test_lifecycle_verification apps.tally.test_activation apps.tally.test_company_lifecycle apps.tally.test_switching_readiness apps.tally.test_operating_modes apps.tally.test_approval apps.tally.test_ledger_readback apps.notification.tests --verbosity 2` |
| Fleet and fifth Windows bridge | `test.ps1 -Postgres apps.tally.test_scheduler_verification apps.tally.test_fleet apps.tally.test_scheduling --verbosity 2` with `STOCKFLOW_PHASE10C_DOTNET_ROUNDTRIP=1` |
| Historical and initial cutover | `test.ps1 -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 2 --reverse` and `test.ps1 -Postgres apps.business.test_initial_cutover --verbosity 2` |
| Financial and protected accounting with four Windows bridges | Phase 12C financial command with `STOCKFLOW_PHASE7B_DOTNET_ROUNDTRIP`, `STOCKFLOW_PHASE7C_DOTNET_ROUNDTRIP`, `STOCKFLOW_PHASE8B_DOTNET_ROUNDTRIP` and `STOCKFLOW_PHASE9B_DOTNET_ROUNDTRIP` set to `1`. [Exact suite selection](PHASE_12C_COMPLETE_LIFECYCLE_AND_SECURITY_VERIFICATION_REPORT.md) |
| Windows, protected recovery and desktop | `dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore`, the same project with `--no-build --filter 'FullyQualifiedName~OptionalInvoiceRecoveryTests|FullyQualifiedName~LedgerSafetyTests'`, and `dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore` |
| Clients and static checks | `npm run test:run -- --maxWorkers=2 --testTimeout=25000`, `npx --no-install tsc --noEmit`, targeted ESLint and the Phase 12C `flutter test --no-pub` and `flutter analyze --no-pub` selections. Model consistency used `makemigrations --check --dry-run`. SQL review used `sqlmigrate tally 0053` forward and with `--backwards`. [Client selections](PHASE_12C_COMPLETE_LIFECYCLE_AND_SECURITY_VERIFICATION_REPORT.md) |

Development reruns corrected a recovery audit action that exceeded the existing 32-character column, the fixture's legacy summary route selection and two fixture errors in the opt-in restored branch. The recovery error initially aborted the transaction. The shorter action and the regression now verify recovery without changing the schema or allowing a partial commit. The protected accounting suites retain their original assertions.

The source-level scope changes are in `accounting_incremental.py`, `financial_capture.py`, `voucher_history.py`, `models.py`, `serializers.py`, `services.py`, `views.py`, `urls.py`, `scheduling.py`, `fleet.py`, `fleet_views.py` and `admin_health.py`. Connector changes are in `SyntheticAccountingSync.cs`, the existing financial parsers and backend HTTP client, `TallySyncService.cs`, `FleetWorker.cs` and the desktop polling call. [Accounting tests](../../backend/apps/tally/test_accounting_incremental.py) · [Windows tests](../../tally-agent/tests/StockFlowTallyAgent.Tests/SyntheticAccountingSyncTests.cs)

### Executed results

Counts apply to each standalone command. Several suites overlap.

| Run | Discovered | Passed | Failed | Skipped |
| --- | ---: | ---: | ---: | ---: | ---: |
| Broad PostgreSQL | 991 | 951 | 0 | 40 |
| Broad SQLite | 991 | 754 | 0 | 237 |
| Focused financial incremental | 6 | 4 | 0 | 2 |
| Previous financial year movement and staging failure injection | 1 | 1 | 0 | 0 |
| New Windows accounting bridge (one Python test, three separate Windows runs) | 1 | 1 | 0 | 0 |
| 100-voucher workload and commercial reader/writer overlap | 1 | 1 | 0 | 0 |
| 1,000-voucher workload | 1 | 1 | 0 | 0 |
| Phase 12D1 focused master | 8 | 7 | 0 | 1 |
| Phase 12D1 restored variant | 1 | 1 | 0 | 0 |
| Phase 12D2 restored and protected lifecycle | 1 | 1 | 0 | 0 |
| Financial lifecycle and protected accounting, four Windows bridges | 40 | 40 | 0 | 0 |
| Fleet and scheduling, fifth Windows bridge | 13 | 13 | 0 | 0 |
| Historical and database roles | 44 | 44 | 0 | 0 |
| Initial cutover | 15 | 15 | 0 | 0 |
| Lifecycle, readiness and notification | 110 | 110 | 0 | 0 |
| Backend equivalence and compatibility | 32 | 32 | 0 | 0 |
| Existing controlled dispatch overlap | 1 | 1 | 0 | 0 |
| Phase 12B workflow | 1 | 1 | 0 | 0 |
| Phase 12C lifecycle | 1 | 1 | 0 | 0 |
| Unknown CREATE retirement rejection | 1 | 1 | 0 | 0 |
| Windows connector ordinary suite | 344 | 342 | 0 | 2 |
| Windows protected recovery | 117 | 117 | 0 | 0 |
| Browser Vitest | 88 | 88 | 0 | 0 |
| Selected Flutter | 73 | 73 | 0 | 0 |

The desktop build, TypeScript, selected Flutter analysis, migration consistency, Graphify rebuild and `git diff --check` passed. Targeted ESLint reported one warning and zero errors. The ordinary Windows suite leaves the opt-in loopback test body idle without the disposable fixture. The separate HTTP rehearsal executed all three Windows processes and restarted the Django listener. The 5,000-voucher, installed-provider and final Phase 12D3 runs remain open.
