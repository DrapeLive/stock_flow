# Phase 4B.5 Controlled Local Test Deployment Report

**Date:** 2026-11-08  
**Status:** COMPLETED THROUGH CONNECTOR RELEASE BUILD  
**Deployment scope:** Local Docker test backend only  
**Target backend:** `https://backendtest.xlapparals.in`  
**Git HEAD:** `363d75c`  
**Explicit deployment approval:** Received for backend rebuild, service recreation, migration `0028`, and connector Release build/publish.

## Result

The following actions were executed successfully:

1. Timestamped PostgreSQL backup created and verified.
2. Previous backend image tagged for rollback.
3. Local backend image rebuilt from the current working tree.
4. `web`, `celery`, and `celery-beat` recreated from the rebuilt image.
5. Migration `0028_voucher_inventory_capability_nullable` applied by the rebuilt web service.
6. Connector Release built and published to `tally-agent\artifacts\desktop`.
7. Connector importer marker verified in the published Infrastructure DLL.

The connector was **not launched**, no credential was generated, and no live synchronization was run.

## Stage 1 - Local Target Verification

Confirmed local Docker stack:

```text
backend-web-1          stock-flow-backend:latest    web          running   127.0.0.1:8000->8000/tcp
backend-celery-1       stock-flow-backend:latest    celery       running
backend-celery-beat-1  stock-flow-backend:latest    celery-beat  running
backend-db-1           postgres:16-alpine           db           healthy
backend-redis-1        redis:7-alpine               redis        healthy
```

Django settings inside the backend reported the local Docker DB host:

```text
DB_HOST=db
```

`backendtest.xlapparals.in` was proven to route to this local stack because an HTTPS request to:

```text
https://backendtest.xlapparals.in/api/tally/connector/context/
```

returned HTTP `401`, and the local `backend-web-1` log immediately recorded the same request:

```text
web-1 | 172.18.0.1:... "GET /api/tally/connector/context/" 401 58
```

## Stage 2 - Backup And Rollback

### PostgreSQL Backup

Backup file:

```text
backend/backups/pre_phase4b5_20261108_034144.dump
```

Verification:

```text
pg_restore --list exit code: 0
listing lines: 675
host file bytes: 592,739
SHA256: ad663b91d7262446ad40202475d73797dca0df4495a2d77b8d11f13ee202a722
```

The temporary backup file inside `backend-db-1` was removed after copying to the host.

### Image Rollback

Pre-deployment image:

```text
stock-flow-backend:pre-phase4b5-20261108-034144
ID: sha256:0f0604876221395165de5b13ff629adb4d2fcfc4213a8ff653450cb07a1b6d90
```

New backend image:

```text
stock-flow-backend:latest
ID: sha256:b7c1925ce1ce3ecccb023a28fa5fa680e4a3c0ec0f46978996f6915b8dfdd853
```

`backend/.dockerignore` was updated to exclude `backups/` from the Docker build context.

## Stage 3 - Backend Deployment

Rebuild command:

```bat
docker compose build
```

Recreation command:

```bat
docker compose up -d web celery celery-beat
```

The rebuilt web container applied the pending migration automatically:

```text
Applying tally.0028_voucher_inventory_capability_nullable... OK
```

### Post-Deployment Migration State

```text
[X] 0027_tallyinvoicesyncjob_reconciliation_only
[X] 0028_voucher_inventory_capability_nullable
```

`makemigrations` check:

```text
No changes detected
```

`TallyVoucherType.is_inventory_voucher` database state:

```text
nullable=YES
distinct values=[None]
```

All 24 voucher-type rows are now `NULL`, meaning "not verified" instead of false-negative `False`.

### Current Backend Live Code Check

The rebuilt container can import the Phase 4B.2 diagnostics module:

```text
from apps.tally.diagnostics import DIAGNOSTIC_CODES
DIAGNOSTIC_CODES count: 9
```

The target backend still responds as expected:

```text
https://backendtest.xlapparals.in/api/tally/connector/context/ -> 401
```

Live settings:

```text
TALLY_INVOICE_WRITES_ENABLED=False
TALLY_LEDGER_WRITES_ENABLED=False
ALLOWED_HOSTS=['backendtest.xlapparals.in', 'localhost', '127.0.0.1']
```

Celery and Celery Beat started normally.

## Stage 4 - Connector Release Build

Build/publish command:

```bat
dotnet publish tally-agent\src\StockFlowTallyAgent.Desktop\StockFlowTallyAgent.Desktop.csproj -c Release -o tally-agent\artifacts\desktop
```

Build succeeded with existing compiler warnings and no errors.

Published importer marker artifact:

```text
tally-agent\artifacts\desktop\StockFlowTallyAgent.Infrastructure.dll
bytes=243,712
SHA256=58B608CE393E047B36D573CA0C7820E2992E9E917E63E5ADB7A13F9411DD7D9D
modified=2026-11-08 04:46:20
```

Marker check:

```text
StockFlowStockItems found in published DLL
```

Note: the marker string is stored in .NET user-string metadata at an odd UTF-16 offset; plain `findstr` can return a false negative. The verified scan checked both UTF-16 alignments.

The connector process was not started:

```text
StockFlowTallyAgent.Desktop.exe: not running
```

## Connector Settings Preservation

The existing connector database remains at:

```text
C:\Users\Lenovo\AppData\Local\StockFlowTallyAgent\agent.db
```

Read-only inspection confirmed the existing settings are preserved:

```text
BackendUrl=https://backendtest.xlapparals.in
TallyXmlUrl=http://localhost:9000
CompanyName=Stock_flow
TallyCompanyIdentifier=Stock_flow
AutoSyncEnabled=False
LastSyncAt=2026-11-07T10:25:06.6658519Z
```

No credential value was printed and the connector state file was not modified.

## Current Database State After Deployment

Application and Tally row counts remain unchanged from baseline:

| Table/model | Rows |
|---|---:|
| `customer` | 259 |
| `order` | 262 |
| `order_item` | 5,678 |
| `dispatch_invoice` | 10 |
| `item` | 592 |
| `item_variant` | 1,748 |
| `item_variant_size` | 6,632 |
| `tally_stock_master` | 0 |
| `tally_voucher_type` | 24 |
| `tally_sync_run` | 103 |
| `tally_invoice_sync_job` | 0 |
| `tally_ledger_sync_job` | 0 |
| `tally_sync_request` | 16 |

Connection state after deployment:

```text
id=1 external_id=xlapparals status=PENDING auto_invoice_sync_enabled=False verified_company_identifier=''
id=2 external_id=Stock_flow status=CONNECTED auto_invoice_sync_enabled=False verified_company_identifier=''
```

Sync state:

```text
RUNNING sync runs: 0
sync run statuses: COMPLETED 1, FAILED 25, SUPERSEDED 77
sync request statuses: COMPLETED 13, FAILED 2, QUEUED 1
stale queued request: id=3 connection_id=1 claimed_at=None
```

## Tests

The relevant Phase 4B.2-4B.4 backend suite passed using the local test settings:

```bat
docker compose run --rm --no-deps -v "%CD%:/app" -e DJANGO_SETTINGS_MODULE=config.settings_local_test web python manage.py test apps.tally --verbosity 1
```

Result:

```text
Ran 230 tests
OK (skipped=11)
```

A bare `manage.py test` run using the normal production-style settings was rejected as a verification signal because `SECURE_SSL_REDIRECT=True` makes Django test-client HTTP requests return `301`. The correct suite is the local-settings `apps.tally` run above.

## Still Not Executed

The following were not executed:

- connector launch;
- connector registration;
- credential generation;
- live synchronization;
- master import;
- invoice writes;
- ledger writes;
- database restore;
- production deployment.

## Next Allowed Steps

When explicitly approved, the next operational step is:

1. Start the newly published connector Release.
2. Confirm it still targets `http://localhost:9000` and `https://backendtest.xlapparals.in`.
3. Complete registration using the existing local registration flow.
4. Confirm `verified_company_identifier` becomes `Stock_flow` for connection `2`.
5. Allow one read-only live sync.
6. Verify importer attribution and voucher capability state after the sync.
