# Phase 13B.0 — Manual testing environment and provider qualification preparation

2 December 2026 · **PASS for isolated manual testing preparation** · **Production NO-GO**

The Windows connector is ready for manual interface testing against the synthetic API at `http://127.0.0.1:8013`. The Phase 13B.0 build limits its backend HTTP client to that exact origin, disables redirects and proxies in that client, and keeps provider inputs, background polling, and manual synchronization held. The fixture API accepts synthetic credential validation, workspace/status reads and installation enrollment or status. Provider work remains held. [Phase 13A.1 report](PHASE_13A1_COMMERCIAL_WRITER_CONTENTION_REPORT.md) · [Release plan](PHASE_13_PRODUCTION_MIGRATION_AND_PROVIDER_VERIFICATION_GAP_ANALYSIS.md)

## Launch the isolated backend

Use PowerShell from the repository root. The launcher verifies a running Phase 3D scratch cluster under the current user's temp folder. It checks the data directory, loopback address and port against the server before creating or using its marked, dedicated database.

```powershell
$scratch = Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$pg = Join-Path $scratch 'db'
$fixture = Join-Path $scratch 'manual13b0'
& './backend/.venv/Scripts/python.exe' backend/scripts/tally_manual_test.py prepare --cluster $pg
& './backend/.venv/Scripts/python.exe' backend/scripts/tally_manual_test.py serve --cluster $pg
```

In a second PowerShell terminal, check the API and issue an invitation immediately before enrollment.

```powershell
$scratch = Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$fixture = Join-Path $scratch 'manual13b0'
Invoke-RestMethod http://127.0.0.1:8013/health/
& './backend/.venv/Scripts/python.exe' backend/scripts/tally_manual_test.py invite --cluster "$scratch/db"
notepad.exe "$fixture/manual-credentials.json"
notepad.exe "$fixture/manual-invitation.txt"
```

The prepared endpoint was verified on this workstation. If it is already listening on port 8013, use the verified running fixture and skip starting a second copy. Keep the synthetic credential files local. **Prepare** preserves the existing fixture credentials. **Invite** supplies a new one-time invitation for the fixture. Credentials are generated locally and absent from the published package.

| Setting | Verified value |
| --- | --- |
| PostgreSQL | 18.6, `127.0.0.1:64332`, database `test_stockflow_phase3d_9b_manual13b0`, cluster directory from the checked Phase 3D pointer |
| Django and ASGI | Django 5.2.14 and Daphne. The server listens at `127.0.0.1:8013`. |
| Migrations | Applied the current graph, including `sync.0004_pendingpublicationchanges` after `sync.0003_workspace_provenance`, and Tally leaves 0052 and 0053. Model consistency returned `No changes detected`. |
| Business records | StockFlow 13B.0 Synthetic Business and Synthetic Company, a synthetic buyer, a synthetic item and a scoped test registration |
| Redis and Celery | In-memory Channels and Celery broker, memory result backend, no Beat schedule or worker launched |
| Notifications | Local-memory email, empty VAPID keys and unavailable Firebase credentials |
| Data and storage | The settings load shared defaults with explicit fixture values. They use local filesystem paths inside the scratch directory. |
| Application configuration | [Isolated settings](../../backend/config/settings_tally_manual.py) · [Guarded launcher](../../backend/scripts/tally_manual_test.py) |

## Launch or rebuild the desktop

The latest Release package is [the Windows x64 Phase 13B.0 ZIP](../../tally-agent/artifacts/desktop/phase13b0-20261202-143103.zip). Its executable is `tally-agent/artifacts/desktop/phase13b0-20261202-143103/StockFlowTallyAgent.Desktop.exe`. Preserve the package's accompanying files. The workstation uses .NET SDK 8.0.427 and .NET 8 Windows Desktop Runtime x64 8.0.33. The solution is `tally-agent/StockFlowTallyAgent.sln`, and the build targets the WPF desktop project.

```powershell
$desktop = Resolve-Path './tally-agent/artifacts/desktop/phase13b0-20261202-143103'
& (Join-Path $desktop 'StockFlowTallyAgent.Desktop.exe')
```

Use a fresh folder for each new extraction. Reopen the same executable folder to test a restart. The test build keeps settings, the protected execution journal, history and logs in `test-profile` beside the executable. SQLite is `test-profile/agent.db` and the text log is `test-profile/logs/agent.log`. Windows DPAPI protects saved credentials for the current user. The standard build uses `%LOCALAPPDATA%/StockFlowTallyAgent`. Keep each existing profile and its journal intact.

```powershell
$project = 'tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj'
dotnet build $project -c Release --no-restore
$out = Join-Path (Resolve-Path 'tally-agent/artifacts/desktop') ('phase13b0-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
dotnet publish $project -c Release --no-restore --self-contained false -p:StockFlowTestBuild=true -o $out
& (Join-Path $out 'StockFlowTallyAgent.Desktop.exe')
```

The smoke test opened the published executable from a fresh ZIP extraction, observed **[Phase 13B.0 Test Build]** in the window title and checked that its new SQLite settings table was empty. The ZIP integrity check confirmed the executable was present and the archive excluded fixture credentials and journals.

## Operator checklist

1. Open the Phase 13B.0 executable. The Dashboard shows the unconfigured connection, no initial sync activity and unavailable synchronization evidence.
2. Open **Tally Settings**, **Sync History**, and **About**, then return to **Tally Settings**.
3. Set **Backend URL** to `http://127.0.0.1:8013`. Paste `api_key` into **Tally API Key** and `test_connector_token` into **Test connector token** from `manual-credentials.json`. Enter the file's `company` in **Tally company name**. The provider inputs and the two enabled claim holds are fixed by this build.
4. Click **Validate key**. The business must be **StockFlow 13B.0 Synthetic Business**. Paste the complete contents of a fresh `manual-invitation.txt` into **Managed fleet invitation**, then click **Enroll installation**. The app reports **This installation is enrolled**. The API key validates the business. The separate bearer token and one-time invitation bind the installation to the synthetic registration.
5. Return to Dashboard and refresh. Check **Agent: registered** and the synchronization evidence, including unavailable or missing captures where applicable. Click **Sync Now** to confirm the test build reports that provider synchronization is unavailable.
6. Review **Sync History** and `test-profile/logs/agent.log`. Review messages by operation and outcome. Keep credentials in the local files.
7. In the terminal that started the fixture, stop the server with Ctrl+C. For a background start, confirm the process owns the exact fixture listener before stopping it with the guarded command below. Refresh Dashboard and try **Validate key** to exercise the disconnected status. Restart with the exact **serve** command and verify validation and Dashboard status recover.
8. Close and reopen the connector from the same folder. Open **Tally Settings** and verify the saved backend, company and API-key hint. Refresh Dashboard to verify the registered status and authenticated sync evidence without a second invitation. Confirm the same SQLite file and history are still present. Keep the fixture identity and SQLite journal for subsequent test sessions.
9. With the provider fields held, exercise **Test Connection** and **Map Tally company** to see the unavailable-target guidance. Use the synthetic HTTP bridge evidence for mock master and accounting flows. Installed provider identity, driver behavior and actual ledger/voucher reads require Phase 13B.1 authorization.

```powershell
$listener = Get-NetTCPConnection -LocalAddress 127.0.0.1 -LocalPort 8013 -State Listen
$fixtureProcess = Get-CimInstance Win32_Process -Filter "ProcessId=$($listener.OwningProcess)"
if ($fixtureProcess.CommandLine -notlike '*tally_manual_test.py*serve*stockflow-phase3d-*') {
    throw 'The listener does not belong to the isolated fixture.'
}
Stop-Process -Id $listener.OwningProcess
```

### Write-hold evidence

The existing Phase 0 and optional accounting flags are held independently of the desktop checkboxes. The background timer is inactive and **Sync Now** returns a local message in the test build. The API holds provider-window admission, ledger and invoice claims, capture start and finalize, rechecks or recoveries that could start provider work, reconciliation/settlement, and identity observation. The marked database check is shared by prepare, serve and invite. Synthetic fleet setup enables enrollment and status only through the fixture's allowed HTTP routes. [Phase 0 accounting holds](PHASE_0_SECURITY_AND_TENANT_ISOLATION_REPORT.md)

Authenticated loopback verification covered health, valid and invalid API keys, the registered bearer and workspace, API-key-only enrollment rejection, a signed enrollment and invitation replay rejection, sync status, fleet status, and denial of held operation routes. Verification used a disposable installation identity and left the operator's own desktop profile for manual testing. A separate database check found no jobs, runs, sync requests or open provider windows.

## Installed provider qualification worksheet

Complete one worksheet for each installed profile after separate authorization. Record the actual TallyPrime release, edition, build and bitness, installed plugins or TDL, XML availability, exact local endpoint/port, ODBC driver version and bitness if applicable, operator and authorization record, and the independent reviewer. Record the explicitly isolated test-company selector and expected GUID, accounting period and time zone, tested restoration and backup checksum, isolation method, and baseline counts of groups, ledgers, stock masters and vouchers per period/type/state. Include the count and normalized checksum of each independent reference. Prior local profiles and company names require fresh confirmation.

### Phase 13B.1 read-only protocol

1. Confirm authorization for the exact isolated company/profile. Open only that company on the isolated provider, verify the reference backup and restoration, and retain an independent export and company GUID. Use the held backend and avoid running the automatic operational connector.
2. Use the dedicated qualification desktop and verify the exact company GUID before extracting masters. Follow the current Phase 13B.1 scope and runbook for the approved endpoint, master evidence and database. [Phase 13B.1 report](PHASE_13B1_ACTUAL_TALLY_READONLY_SYNCHRONIZATION_REPORT.md)

3. For each component capture query version, company scope, period/as-of time, counts, bytes and normalized digest. Exercise malformed/truncated responses, one oversized object, response timeout, missing rows and duplicate rows against the same independent reference. Preserve the XML **30-second deadline** and **8 MiB ceiling** for declared and streamed bytes. Keep the last authoritative evidence through any failed capture.

| Component | Independent reference and comparison |
| --- | --- |
| Companies, groups and subgroups | Compare the isolated company inventory/GUID evidence and a complete Chart of Accounts export including group parents and subgroup counts. |
| Customer ledgers | Complete Chart of Accounts ledger exports with Sundry Debtors and approved descendants. Compare GUID, parent, identity, currency and customer classification. |
| Stock masters, units and voucher types | Chart of Accounts stock items, stock groups, units and voucher types. Compare identities, parent links, alternate units, precision, numbering and stock quantities against Stock Summary at the same cutoff. |
| GST and HSN | Compare registration master details and effective dates, item/ledger HSN and tax setup, and GSTR-1 HSN Summary where applicable. Track inheritance, rates, exemption and missing evidence. |
| Sales, receipts, payments, credit notes and debit notes | Export full Day Book and type-filtered registers over the same inclusive period, company and state filters. Reconcile exact keys, types, dates, statuses, counts and signed totals. Record cancelled or optional vouchers separately. |
| Ledger entries | Ledger Vouchers drill-down for the same dates and a complete voucher reference. Compare posting by posting, including party and contra ledgers, signs, currency, quantity and balance. |
| Bill allocations | Voucher bill-wise details plus Ledger Outstandings bill report. Compare every allocation, reference, advance and on-account line, amounts, due dates and open/closed state. |
| Official outstanding | Independently export official Receivables, Payables and Ledger Outstandings as of the requested date. Compare directional totals by currency and per bill, and preserve unavailable due dates as such. |
| Opening and closing balances | Export ledger-wise Trial Balance and reconcile opening and closing amounts to ledger detail and the prior period's closing. Use the same cutoff and separate currencies. |

Classify each component as **verified** when the exact scoped reference and complete terminal evidence agree, **unsupported** when the tested provider lacks the operation, **unavailable** when configured evidence cannot be obtained, or **incomplete** when a partial result arrives or fails the comparison. Record a zero only when the verified reference supplies one. These are reference reports for the authorized operator. [Chart of Accounts](https://help.tallysolutions.com/charts-of-accounts/) · [Ledger and Group reports](https://help.tallysolutions.com/ledgers-and-groups-in-tallyprime/) · [HSN Summary](https://help.tallysolutions.com/tally/india-gst-hsn-sac-summary-tally/) · [Outstandings](https://help.tallysolutions.com/tally-prime/accounting-financial-reports/manage-receivables-outstanding-tally/) · [Trial Balance](https://help.tallysolutions.com/tally/trial-balance-tally/)

### Phase 13B.2 native capability and controlled changes

The installed XML overloads currently accept `fromAlterId` without applying it to selection. The verified full voucher reader checks company identity, enumerates metadata and reads full detail by identity. ODBC vendor-independent verification can use the company name. The current ODBC GUID, voucher and allocation paths raise unsupported errors. Official independent financial reference coverage requires its own provider proof. [XML adapter](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/XmlTallyDataSource.cs) · [ODBC adapter](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Odbc/OdbcTallyDataSource.cs)

| Read-only work on existing records | Controlled change evidence requiring separate authorization |
| --- | --- |
| Enumerate stable GUIDs by company and component. Compare repeated reads across equal-marker rows, empty ranges, lower-exclusive and upper-inclusive bounds, and pagination with a fixed upper anchor. Compare terminal coverage to the independent census. | Create objects that share or cross a page boundary, change ordering during traversal, repeat edits on one object, and verify the fixed window and exact replay. |
| Inspect existing cancelled and deleted records if visible, check same GUID and markers across pages, and compare whole vouchers and every allocation to the reference. | Cancel and delete explicitly authorized copies. Measure tombstone coverage and distinguish omission from deletion. Amend postings and replace bill allocations, then verify whole-object replacement. |
| Compare old and current-period observations, scope from backup metadata, and any already captured restore/reset evidence. | Perform an approved backdated edit, period change, restore/split and source reset. Verify epoch change, retention, GUID continuity or retirement, marker regression rejection and full re-baseline. |

The smallest candidate change is a profile-scoped XML adapter that can prove a fixed upper marker, a stable tie-breaker and total terminal coverage, then hand those bounded windows to the existing checkpoint protocol. Require identity and whole-version proof for each change or a positive tombstone. A full extraction with an independently verified complete reference can use fingerprint filtering. Keep the installed native flags held pending that evidence and approval.

### Phase 13B.3 integration and concurrency gates

The installed-provider worker selects `SyncCoreAsync` because the real adapter does not implement either synthetic source interface. That path first resolves an ODBC target and reads the company and ledger data. It supplements extraction through verified XML where available and sends the generic sync start, groups, ledgers, stock masters, master-extraction and voucher endpoints. Groups, generic ledgers, stock master upload and master-extraction modify live projections under an exclusive Brand scope. The generic finalize is only the final publication step. [Connector worker](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallySyncService.cs) · [Backend transport routes](../../backend/apps/tally/views.py)

Progress the authorized provider profiles into the existing Phase 12D staged master pages and atomic accounting voucher paths. Reuse the current scheduler, registered company/workspace, independent official balances, staged receipts, lease/fleet admission, retained versions and checkpoints. A verified full baseline must precede further changes. Apply native bounds only to qualified capabilities and keep accounting failure/replay and positive fleet drain covered. With the real approved provider path, repeat the held-transaction agent/admin order, edits, packing, reservation, independent inventory and valid dispatch tests, continuous readers across application workers, checkpoint/publication atomicity, and rejection or serialization of true customer, stock and lifecycle conflicts.

## Verification and remaining gates

| Verification | Passed | Failed | Skipped |
| --- | ---: | ---: | ---: |
| Connector xUnit suite | 348 | 0 | 2 |
| PostgreSQL focused suite with both Windows-to-HTTP fixture bridges | 38 | 0 | 0 |
| Live loopback fixture API assertions | 23 | 0 | 0 |
| Standard desktop build, Release test package, startup and archive check | Passed | | |

The two xUnit opt-ins were disabled for the ordinary suite. Both Windows bridge tests were run separately inside the 38-test PostgreSQL selection with synthetic loopback provider responses. The selection includes registration, API-key authorization and revocation, Phase 0 write holds, and deferred publication event recovery and replay.

The verified scratch folder contains `manual13b0/http-verification.json`, `manual13b0/safety-verification.json`, the backend log, and the preparation, build and regression logs. The ZIP SHA-256 is `DAC85DDC87E4CFADBE35943406B3BE87026F4D14304C0237A2FC7E5AC93CE9C3`.

`graphify update .` and `git diff --check` completed. A repeat of the prepare command found the migrated graph current and preserved the credential file byte-for-byte.

```powershell
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY = '0'
dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore --logger 'console;verbosity=normal'
$scratch = Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY = "$scratch/db"
$env:STOCKFLOW_PHASE13A_WINDOWS_ROUNDTRIP = '1'
$env:STOCKFLOW_PHASE12D2_WINDOWS_ROUNDTRIP = '1'
$env:STOCKFLOW_PHASE12D3_WINDOWS_VOUCHERS = '250'
Push-Location backend
& "$scratch/a131-13b0-regression/test.ps1" -Postgres apps.tally.test_phase0_security apps.tally.tests.AgentRegistrationTests apps.tally.tests.TallyConnectorKeyTests apps.tally.tests.ControlledTestImportTests apps.tally.tests.LedgerSyncJobTests.test_ledger_test_import_disabled_by_default apps.sync.tests.ChangeLogTests apps.tally.tests.SyncFlowTests.test_phase12_master_publication_keeps_sequence_and_rolls_back_customer_mutations apps.tally.test_master_sync.MasterSyncTests.test_actual_windows_master_loopback apps.tally.test_accounting_incremental.IncrementalAccountingTests.test_actual_windows_connector_http_loopback
Pop-Location
```

Phase 13B.1 is procedurally ready once the owner signs the exact provider, company and read-only scope. Installed XML/ODBC capability, native windows, legacy staging risk, representative multi-worker latency, 100,000 vouchers and 500,000 postings/allocations, production backup migration rehearsal, physical-device acceptance and actual accounting operation authorization remain open. This phase exercised synthetic data and local services only.
