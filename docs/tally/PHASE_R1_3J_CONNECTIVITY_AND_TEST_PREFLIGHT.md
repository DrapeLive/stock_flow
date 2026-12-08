# Phase R1.3J — Connectivity and controlled-import preflight

**Verdict: NO-GO for TEST_IMPORT.** The XML endpoint is reachable, but there is no verified disposable Tally company, eligible voucher date, test customer ledger, recoverable backup or importable test job. The real invoice's two queued jobs have snapshots that **differ from its approved snapshot**. No voucher was imported; neither live job was claimed or modified.

## 1. Tally process, endpoint, and timeout

`Get-CimInstance Win32_Process` found `C:\Program Files\TallyPrime\tally.exe` (PID 13032 at inspection) and `tallyscheduler.exe` (PID 4344). `Get-NetTCPConnection -State Listen` attributed port **9000** to TallyPrime and **10089** to the scheduler. `C:\Program Files\TallyPrime\tally.ini` has `Client Server=Server`, `ServerPort=9000`, `Enable ODBC Server=Yes`, and `Data=C:\Users\Public\TallyPrime\data`. No setting was changed.

Bounded, **read-only XML POST** of the existing `company_request.xml` (`TALLYREQUEST=Export`, collection `Company`, timeout 4 seconds) gave:

| Endpoint | Result |
| --- | --- |
| `http://127.0.0.1:9000/TALLYWS` | HTTP 200; well-formed `ENVELOPE` in ~530 ms; `Stock_flow` GUID `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a` |
| `http://127.0.0.1:9000/` | HTTP 200; same XML in ~17 ms |
| `http://127.0.0.1:10089/TALLYWS` and `/` | HTTP 401; scheduler port, not a proven XML endpoint |

Representative Windows command (run from repository root; read-only request, no import):

```powershell
$body = Get-Content -Raw .\company_request.xml
$response = Invoke-WebRequest -Method Post -Uri http://127.0.0.1:9000/TALLYWS `
  -Body $body -ContentType text/xml -TimeoutSec 4 -UseBasicParsing
$xml = [xml]$response.Content
$xml.SelectNodes('//COMPANY[GUID]') | ForEach-Object {
  '{0} {1}' -f $_.SelectSingleNode('NAME').InnerText, $_.SelectSingleNode('GUID').InnerText
}
```

The earlier GET timeout in R1.3I is not evidence that XML POST is unavailable; XML POST now works. Subsequent read-only collection exports succeeded within a 5-second client timeout. The connector `XmlTallyDataSource` uses a **30-second deadline** and serializes XML requests; no forced timeout or import-outcome behavior was tested against live Tally. No manual port configuration is presently required. If this endpoint stops responding: open TallyPrime, load the intended company, inspect **Help/F1 → Settings → Connectivity** and the `Client Server`/`ServerPort` entries in `tally.ini`, enable the XML server manually if disabled, then repeat the bounded Company export; do not point the connector at 10089 on the basis of the scheduler listener.

## 2. Educational Mode and company period

The read-only Company export returned `STARTINGFROM=20260401` and `BOOKSFROM=20260401`. An attempted `ENDINGAT` export also returned `20260401`; its meaning as an *active period end* was **not** independently established, so do not infer an allowed date range from it. The XML endpoint does not prove the current licence mode or whether a specific date is accepted. Earlier documentation identifies Educational Mode and the 1st/2nd/31st rule, but **no particular date was verified in the current TallyPrime licence/period UI**. `2026-11-02` remains a synthetic fixture candidate, not an actual transaction date or an approved import date. In TallyPrime, manually check **F1 (Help) → Your License** and the loaded `Stock_flow` company's period/books dates, and verify a voucher dated on the proposed day is permitted *without creating/importing one*. Preserve the real invoice's 2026-11-12 date.

## 3. Fresh read-only backend state: protected invoice

Read-only `docker exec backend-web-1 python manage.py shell -c "..."` ORM queries on the running backend reported:

| Record | Status | Attempts | SHA-256 of sorted JSON snapshot (`json.dumps(sort_keys=True, default=str)`) |
| --- | --- | ---: | --- |
| `INV-753-01` / invoice ID 11, approved 2026-11-11 20:38:04 UTC, ₹3,402 | APPROVED | — | `c4251681a10b31c09d4190decf330689515e3a381e79deb3df5a28ffe35f9d21` |
| Job 2, `STANDARD`, invoice 11 | QUEUED | 0 | `a2b374d3ac32b99b40bd5023e253427f9b96404c697904f1d3443f45b5eab493` |
| Job 3, `TEST_IMPORT`, invoice 11 | QUEUED | 0 | `a2b374d3ac32b99b40bd5023e253427f9b96404c697904f1d3443f45b5eab493` |

Both job snapshots differ from the approved snapshot **only in two locations**: top-level `tally_stock_deduction_allowed` and `accounting_config.tally_stock_deduction_allowed` are **false in the approved invoice**, **true in both jobs**. This confirms the post-approval refresh described in R1.3F. Do not silently overwrite or reapprove them. No claimed owner was present. The running backend still has `TALLY_OUTBOUND_WRITES_ENABLED=False`, `TALLY_INVOICE_WRITES_ENABLED=False`, `TALLY_TEST_IMPORT_ENABLED=True`; the connection is test-allowlisted and `auto_invoice_sync_enabled=False`. The `STANDARD` job remains claimable in the **deployed** code regardless of global write gates, and the `TEST_IMPORT` path can write with test authorization. No invoice connector/SyncRunner process was observed during this inspection; that is not permanent isolation. Do not start or poll a connector against this live connection until these jobs are independently isolated and the new source safeguard has been separately approved, deployed and verified.

A fresh, bounded Tally voucher metadata export returned **18 voucher metadata records** and no exact `REFERENCE` match for `stockflow-invoice-11`, `INV-753-01`, or `edu-test-001`. This is not proof that all possible unreferenced duplicates are absent; repeat the readback immediately before any authorized import and reconcile suspicious candidates by date, type and party.

## 4. Duplicate protection on disposable PostgreSQL

The claim endpoint now takes a company-row lock, selects a job ID without a joined `FOR UPDATE`, then locks the selected job row. It excludes jobs whose `invoice_snapshot` differs from the immutable `DispatchInvoice.approved_tally_snapshot`, and prevents another queued job for the same invoice from being claimed when a sibling is `CLAIMED`, `PROCESSING`, `NEEDS_REVIEW`, `SYNCED`, or `OPTIONAL_PENDING`. Legacy jobs with no linked invoice retain their existing handling. No deployment was made.

This **must not be mistaken for protection of the running backend**. The first PostgreSQL test exposed `FOR UPDATE cannot be applied to the nullable side of an outer join`; moving candidate selection before the job-row lock fixed it. The new `test_invoice_http_postgres.py` uses a temporary PostgreSQL 16 database and a Django live HTTP server: two simultaneous authenticated GETs returned exactly one job, a fresh request returned none, and expiry moved the claimed job to `NEEDS_REVIEW`/`OUTCOME_UNKNOWN` while the sibling remained queued. A separate SQLite/PostgreSQL test checks the mismatched snapshot stays unclaimed. Unknown outcomes are readback-only; neither job is automatically retried. These tests do not simulate a production restart of the deployed binary or an actual Tally import. Source changes require their own deployment approval.

## 5. Claimed-state HTTP reporting

Against the disposable PostgreSQL/live HTTP backend, a registered agent bearer token claimed a job, then posted JSON with `status=NEEDS_REVIEW`, `error_code=OUTCOME_UNKNOWN`, empty voucher ID/number/date, `reconciliation_details=null`, `is_optional=null`, `voucher_state=""`, and `tally_company_identifier=test-guid`. The backend returned **HTTP 200**, persisted `NEEDS_REVIEW`/`OUTCOME_UNKNOWN`, and did not return the sibling job on the next claim. Authentication, claim ownership, status transition and backend response were checked over actual HTTP. This matches the connector's `ReportInvoiceJobAsync` JSON field names. The historical **live** `400 {"status":"Invalid invoice job status."}` is **not reproduced and not resolved**: the previous record documents a claimed job with `NEEDS_REVIEW` in both a connector report and an independent JSON request. R1.3E's assertion that it was caused by a nonexistent invoice-11 job is contradicted by that earlier claimed-job evidence. Obtain redacted wire-level request content type/body/status, deployed backend view version, and exact live claim owner on a separately authorized **disposable** job before treating live failure reporting as fixed. Do not report to or mutate Jobs 2/3 to probe it.

## 6. Test company and master preflight

The only company identified by the bounded Company XML export is `Stock_flow` (GUID above), an existing connected test-designated backend company, **not a demonstrated disposable Tally company**. Read-only Tally collection exports found:

| Required item | Current evidence |
| --- | --- |
| `TEST CUSTOMER` ledger | **Absent** in the Tally ledger collection and backend cache; blocker |
| `Gst Sale` voucher type numbering | **`None` in current Tally XML**, while cached backend row says `Automatic` (inventory flag `True`); blocker. Recheck in the TallyPrime voucher-type UI; no master was changed. `Sales` also reports `None` in Tally. |
| `Local Sale`, `Output CGST`, `Output SGST` | Present in Tally ledger collection; `Local Sale` under Sales Accounts, tax ledgers under Duties & Taxes |
| `Juniour Shirt` | Present in Tally, base unit `pcs`, nested `HSNDETAILS.LIST/HSNCODE=62052000`; direct `GSTHSNCODE` says “Not Found,” so the nested code matters |
| Stock balance | Live XML `915 pcs` at inspection, versus **stale backend closing balance `925`**; cause not established, recheck before any write |
| GST configuration | Previously approved invoice has 2.5% CGST + 2.5% SGST, but no validated tax treatment/rate for the absent `TEST CUSTOMER`; ₹700 × 2.5% twice = ₹17.50 + ₹17.50, provisional **₹735** offline fixture total only |
| Recoverable Tally backup | Not confirmed; no `.zip`, `.bak`, `.tbk` or `*backup*` match in the configured Tally data tree and no `.zip` in the installation tree. Search scope is limited and does not prove none exists elsewhere. |

An inventory voucher for the fixture could deduct **2 pcs** of `Juniour Shirt`; the ledger-only fixture does not exist. No live master, tax setting, stock balance or voucher type was changed. Obtain a genuinely disposable company with separate data/backup and validate every master and its GUID before any import. Do not create the missing ledger or change numbering without authorization.

## 7. Test data, commands, changes, results

`EDU-TEST-001` remains the in-memory XML fixture from R1.3I. The *new* `InvoiceHttpPostgresTests` creates an **independent transient synthetic invoice and two jobs inside Django's disposable test database only**; the test runner destroys that test database. This exercises locking and reporting; its intentionally minimal snapshot does **not** constitute an approved accounting-ready invoice or an import job. No persistent test invoice, production order, customer, receivable, master or live sync job was created. Exact future TEST_IMPORT job ID: **none**. Future approved test snapshot hash: **none**.

Representative executed commands:

```text
Get-CimInstance Win32_Process | Where-Object { $_.Name -match 'tally|StockFlow|SyncRunner' }
Get-NetTCPConnection -State Listen | Where-Object { $_.LocalPort -in @(9000,10089) }
docker ps --format "{{.Names}} {{.Ports}} {{.Status}}"
docker exec backend-web-1 python manage.py shell -c "...read-only invoice/job/company/master queries..."
docker run --rm -d --name stockflow-r13j-pg -e POSTGRES_PASSWORD=postgres -e POSTGRES_DB=stockflow_e2e -p 127.0.0.1:5433:5432 postgres:16
python manage.py test apps.tally.test_invoice_flow apps.tally.test_accounting_safety apps.tally.test_invoice_http_postgres --settings=config.settings_e2e --noinput
dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore --no-build
docker stop stockflow-r13j-pg
```

The temporary PostgreSQL container was removed by `--rm`; port **5433** and database `stockflow_e2e` were used only for test records. The business PostgreSQL instance on 5432 was queried only through the backend for read-only checks. Relevant code changes: `backend/apps/tally/views.py` (candidate selection and immutable-snapshot claim guard), `backend/apps/tally/test_invoice_flow.py` (mismatch regression), `backend/apps/tally/test_invoice_http_postgres.py` (real PostgreSQL concurrency + claimed-state HTTP report). No .NET production code or Tally configuration changed.

| Tests | Result |
| --- | --- |
| Disposable PostgreSQL Django: invoice flow, accounting safety, HTTP/concurrency | **69 passed**, 0 failed (after correcting a PostgreSQL-only nullable-join lock defect) |
| .NET connector `--no-restore --no-build` | **184 passed, 1 skipped**, no failures |
| `git diff --check` | Passed |

## 8. Authorization gate and final verdict

**NO-GO.** Confirm current licence mode/eligible synthetic date and complete active company period in the UI; reconcile `Gst Sale` numbering **None vs Automatic**; obtain a genuinely disposable company, verified company GUID, dedicated TEST CUSTOMER ledger, authorized GST treatment, stock effect and recoverable backup; isolate Jobs 2/3 on the **running** backend without changing their accounting history; verify the deployed duplicate guard and failure-report path; and only then seek separate permission to create any persistent isolated test backend records. Recheck snapshot equality and duplicates immediately before authorization. Do not treat successful read-only XML connectivity as permission to write.

Once all fields are filled and independently evidenced, request: **“I authorize exactly one controlled TEST_IMPORT of TEST DATA invoice EDU-TEST-001, test job [ID], approved snapshot SHA-256 [hash], synthetic voucher date [verified eligible date], into disposable Tally company [name, GUID], with TEST CUSTOMER ledger, validated tax [ledgers and amounts], and an agreed 2-pcs Tally stock effect; backup [verified recovery point] is available, Jobs 2/3 are isolated, and no matching voucher exists. Stop on rejection or unknown outcome; ask again before any retry.”** No such approval has been given, and this phase performs **no TEST_IMPORT**.
