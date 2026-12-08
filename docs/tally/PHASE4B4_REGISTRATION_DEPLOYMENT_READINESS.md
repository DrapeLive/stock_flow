# StockFlow ↔ TallyPrime — Phase 4B.4: Registration Fix and Deployment Readiness

Date: 2026-11-08  
Scope: local test environment only  
Production changes executed: **None**  
Live synchronization executed: **None**  
Invoice writes executed: **None**  
Tally master/voucher writes executed: **None**  
Migrations executed: **None**  
Live credentials generated: **None**

## 1. Files changed

Source files changed in this phase:

| File | Purpose |
|---|---|
| `backend/apps/tally/views.py` | Deterministic registration-key connection selection and authenticated company-identity verification |
| `backend/apps/tally/tests.py` | Regression coverage for multiple connections, provisioning, registration, API-key attribution and cross-tenant behavior |
| `docs/tally/PHASE4B4_REGISTRATION_DEPLOYMENT_READINESS.md` | This readiness report |

Generated knowledge-graph output was refreshed separately and is not part of the production code change.

## 2. Registration bug fix

### Problem addressed

A company can have multiple `TallyCompanyConnection` rows. Selecting a connection using only the authenticated company is ambiguous and can silently select the wrong connection or create/reuse a connection other than the requested Tally company.

The local test database currently contains:

| Connection ID | External ID | Name | Status | Verified identifier |
|---:|---|---|---|---|
| 1 | `xlapparals` | *(empty)* | `PENDING` | *(empty)* |
| 2 | `Stock_flow` | `Stock_flow` | `CONNECTED` | *(empty)* |

Therefore, requesting a registration key for `Stock_flow` must select connection 2 and must not touch the stale `xlapparals` connection.

### Database constraint verified before implementation

The existing unique constraint was checked in both Django and PostgreSQL:

```text
uniq_tally_connection_company_external
UNIQUE (company_id, external_id)
```

This constraint makes the requested `(company, external_id)` pair deterministic.

### Implemented behavior

`TallyRegistrationKeyView.post` now selects within the authenticated company using:

```python
company=company
external_id=data["external_id"]
```

The requested external ID is required, trimmed and limited to 200 characters. The behavior is:

- Missing or whitespace-only external ID: rejected by the serializer.
- Existing connection for the authenticated company: that connection is selected.
- New external ID for the authenticated company: a new `PENDING` connection is created.
- No connection belonging to another company can be selected because the queryset is scoped to `admin_company(request)`.
- Existing connections are not deleted, merged or reassigned.
- A stale connection is not overwritten merely because it belongs to the same company.
- One-time agent provisioning is bound to the selected connection.

### Target-company safety checks

The new regression flow provisions:

```text
external_id = Stock_flow
```

It verifies that:

- the returned connection is the requested `Stock_flow` connection;
- the stale `xlapparals` connection remains untouched;
- the agent created for registration belongs to `Stock_flow`;
- registration verifies the requested company;
- an API-key sync supplies the registered agent identifier;
- the resulting sync run is attributed to the `Stock_flow` connection and registered agent.

No live credential was generated. Tests use the test database only.

## 3. Company identity verification design

`verified_company_identifier` is now populated only by the successful authenticated registration flow.

The sequence is:

1. An administrator provisions a one-time registration key for a specific connection.
2. The connector authenticates using the agent identifier and registration key.
3. The connector sends the claimed Tally company identifier and company name.
4. The backend compares the claimed identifier against the connection's stored external ID and expected name.
5. If a claimed company name is supplied and does not match the expected name or expected external ID, registration is rejected.
6. Only after all checks pass:
   - the agent receives its auth token;
   - the connection becomes `CONNECTED`;
   - `connection.verified_company_identifier` is set.

The stored value is the server-side expected external identifier, not the raw client-submitted string:

```python
connection.verified_company_identifier = expected_ext
```

This prevents a successful caller from causing the backend to store arbitrary attacker-supplied identity text.

### Failed registration behavior

The following leave `verified_company_identifier` unchanged:

- invalid agent identifier;
- invalid or consumed registration key;
- wrong Tally company identifier;
- wrong Tally company name;
- disabled connection;
- cross-tenant registration attempt.

### Tally GUID boundary

The connector's verified XML extraction path can compare the expected company GUID with the GUID returned by Tally. The backend registration endpoint does not accept or store a client-supplied GUID, so a GUID cannot be asserted without connector verification.

Current connector settings and registration identify the company by its configured name/identifier. The XML endpoint remains the path where GUID verification is performed locally before extraction and registration.

### Current database state

The existing `Stock_flow` connection is still unverified because no connector has been registered through the corrected flow. This phase deliberately did not register it or create live credentials.

## 4. Test results

### Backend

Command, run from `backend`:

```bat
docker compose run --rm --no-deps -v "%CD%:/app" -e DJANGO_SETTINGS_MODULE=config.settings_local_test web python manage.py test apps.tally --verbosity 1
```

Result:

```text
Ran 230 tests
OK
Skipped: 11
```

### Tally connector

Command, run from the repository root:

```bat
dotnet test tally-agent\StockFlowTallyAgent.sln
```

Result:

```text
Failed: 0
Passed: 154
Skipped: 0
```

### Covered areas

The relevant regression coverage includes:

- registration issues one token and verifies the selected company;
- wrong company identifier is rejected;
- wrong company name is rejected;
- cross-tenant registration cannot verify another tenant's connection;
- registration-key provisioning is scoped to the administrator's company;
- multiple connections for one company select the requested external ID;
- provisioning a new external ID does not reuse a stale connection;
- provision → register → API-key sync attributes the run to the requested connection and registered agent;
- API-key sync rejects an unknown agent identifier;
- API-key authentication, revocation, expiry and rotation;
- stock-master import and inventory-capability handling;
- voucher metadata and unknown inventory capability;
- readiness diagnostics and `invoice_blocking` classification;
- approval readiness and company-identity verification failures.

## 5. Exact test-deployment commands

Run commands from the stated directory. Do not execute them as part of this phase.

### 5.1 Re-run the current verification suite

From the repository root:

```bat
dotnet test tally-agent\StockFlowTallyAgent.sln
```

Then run backend tests from `backend`:

```bat
cd backend
docker compose run --rm --no-deps -v "%CD%:/app" -e DJANGO_SETTINGS_MODULE=config.settings_local_test web python manage.py test apps.tally --verbosity 1
```

Expected:

```text
Backend: 230 tests, OK, 11 skipped
Connector: 154 tests, 0 failed
```

### 5.2 Back up the local PostgreSQL volume

From `backend`, after creating or confirming `backend\backups`:

```bat
if not exist backups mkdir backups
docker compose exec -T db sh -c "pg_dump -U \"$POSTGRES_USER\" -d \"$POSTGRES_DB\" -Fc -f /tmp/pre_phase4b4.dump"
docker compose cp db:/tmp/pre_phase4b4.dump backups\pre_phase4b4.dump
```

Confirm the backup exists and is non-zero:

```bat
dir backups\pre_phase4b4.dump
```

### 5.3 Preserve a rollback image tag

From `backend`:

```bat
docker tag stock-flow-backend:latest stock-flow-backend:pre-phase4b4-20261108
```

### 5.4 Rebuild the shared backend image

From `backend`:

```bat
docker compose build web celery celery-beat
```

All three services use:

```text
stock-flow-backend:latest
```

### 5.5 Inspect migration state before applying

From `backend`:

```bat
docker compose run --rm --no-deps web python manage.py showmigrations tally
docker compose run --rm --no-deps web python manage.py migrate --plan
```

Expected pending target:

```text
tally.0028_voucher_inventory_capability_nullable
```

### 5.6 Apply only the reviewed migration

From `backend`:

```bat
docker compose run --rm --no-deps web python manage.py migrate tally 0028 --noinput
```

Migration `0028`:

- depends on `0027`;
- makes `TallyVoucherType.is_inventory_voucher` nullable;
- converts existing `False` records to `None` to represent unknown capability;
- has an explicit reverse operation.

### 5.7 Recreate the backend test services

From `backend`:

```bat
docker compose up -d --force-recreate web celery celery-beat
```

The image `CMD` also runs Django migrations on startup. The explicit migration command above is used so that migration output is inspected before service recreation.

### 5.8 Verify the rebuilt deployment

From `backend`:

```bat
docker compose ps
docker compose exec web python -c "import apps.tally.views, apps.tally.serializers; print('code-loaded-ok')"
docker compose exec web python manage.py showmigrations tally
docker compose logs --tail=100 web celery celery-beat
```

Expected migration line:

```text
[X] 0028_voucher_inventory_capability_nullable
```

### 5.9 Rebuild the Windows connector

Close any running connector executable first.

From the repository root:

```bat
taskkill /IM StockFlowTallyAgent.Desktop.exe /F 2>nul
dotnet publish tally-agent\src\StockFlowTallyAgent.Desktop\StockFlowTallyAgent.Desktop.csproj -c Release -o tally-agent\artifacts\desktop
```

### 5.10 Verify the connector artifact contains the 4B.2 importer fix

```bat
findstr /M /C:"StockFlowStockItems" "tally-agent\artifacts\desktop\StockFlowTallyAgent.Infrastructure.dll"
```

Expected output:

```text
tally-agent\artifacts\desktop\StockFlowTallyAgent.Infrastructure.dll
```

Before this rebuild, the current published artifact did **not** contain this marker, confirming that it is stale.

## 6. Database backup procedure

Use the backup in section 5.2 before rebuilding or migrating.

Backup characteristics:

- custom PostgreSQL format (`-Fc`);
- logical backup of the configured test database;
- stored outside the Docker volume at `backend\backups\pre_phase4b4.dump`;
- taken while the application is available, so synchronize connector activity before restoring.

The backup name should include the date if more than one deployment attempt is made.

## 7. Rollback procedure

Rollback requires stopping application writers and restoring both:

1. the `stock-flow-backend:latest` image; and
2. the PostgreSQL database.

From `backend`:

```bat
docker compose stop web celery celery-beat
docker tag stock-flow-backend:pre-phase4b4-20261108 stock-flow-backend:latest
docker compose cp backups\pre_phase4b4.dump db:/tmp/pre_phase4b4.dump
docker compose exec db sh -c "pg_restore -U \"$POSTGRES_USER\" -d \"$POSTGRES_DB\" --clean --if-exists --no-owner /tmp/pre_phase4b4.dump"
docker compose up -d web celery celery-beat
```

Verify:

```bat
docker compose ps
docker compose exec web python manage.py showmigrations tally
docker compose logs --tail=100 web celery celery-beat
```

Expected migration state after rollback:

```text
[ ] 0028_voucher_inventory_capability_nullable
```

Note: the application image `CMD` runs migrations whenever a web container starts. Restore the old database and restore the old image together; restoring only the image will not undo migration `0028`, and restoring only the database may be migrated again by a newer image.

## 8. Remaining blockers

Code-level blockers are resolved. Deployment blockers remain:

1. The current backend image is older than the 4B.2/4B.4 source tree.
2. Migration `0028` is pending in the local database:

   ```text
   [X] 0027_tallyinvoicesyncjob_reconciliation_only
   [ ] 0028_voucher_inventory_capability_nullable
   ```

3. The current connector artifact does not contain the `StockFlowStockItems` importer marker.
4. The active registered agent belongs to connection 1, `xlapparals`:

   ```text
   Agent ID 1 -> connection ID 1
   Registration key: present
   Auth token: absent
   ```

5. The intended `Stock_flow` connection has no registered agent.
6. The intended `Stock_flow` connection remains unverified until a connector is registered through the corrected flow.
7. Stock items currently lack usable HSN values. This does not block a read-only master/voucher sync but must be resolved before invoice generation.

## 9. GO/NO-GO recommendation

**NO-GO for deployment until the documented commands are executed and verified.**

**GO for controlled local deployment after:**

- PostgreSQL backup is created;
- previous image is tagged;
- backend image is rebuilt;
- migration `0028` is applied explicitly;
- backend services are recreated;
- connector is rebuilt in Release and its importer marker is verified.

**GO for a read-only test sync only after:**

- a registration key is provisioned explicitly for `Stock_flow`;
- the connector registers successfully;
- the `Stock_flow` connection becomes verified;
- the new sync run is attributed to connection 2 and its registered agent.

**NO-GO for invoice writes.** Inventory readiness remains incomplete until stock-master HSN and mapping requirements are satisfied and approval diagnostics pass.
