# Phase 4C.4 — Accounting Validation Deployment and Configuration Preflight

**Date:** 2026-11-08 21:38 IST (preflight), deployed 21:50 IST  
**Environment:** Local Windows Docker test backend only (`backendtest.xlapparals.in`, health 200)  
**Status:** Stages 1–4 complete. Local image built and `web`/`celery`/`celery-beat` recreated after explicit approval. No code was pushed, no volume was recreated, and no Tally/StockFlow accounting configuration was changed.

## 1. Environment identity

| Item | Verified value |
|------|----------------|
| Docker Compose project | `backend` (`backend\docker-compose.yml`) |
| Compose services | `web`, `celery`, `celery-beat`, `db`, `redis` |
| Database | PostgreSQL 16.15, database `postgres`, user `postgres`, host `db` |
| Database size | 19 MB |
| Persisted volumes | `backend_pgdata`, `backend_redisdata` |
| Company | 1 — `XL APPARALS` |
| Connection | 2 — `Stock_flow` (`external_id=Stock_flow`, status `CONNECTED`, enabled) |
| Verified company identifier | `Stock_flow` |
| Auto invoice sync | disabled (`False`) |

All five running containers were `Up`/`healthy` before preflight. Extra unrelated containers `sf-e2e-pg` and `sf-e2e-redis` are running but are not part of this project.

## 2. Image and source revision

| Item | Value |
|------|-------|
| Previous image (rollback) | `stock-flow-backend:pre-4c3-20261108` = `7a7f29600b1b` |
| Previous image created | 2026-11-08 19:23:27 IST |
| Containers before deploy | `backend-web-1`, `backend-celery-1`, `backend-celery-beat-1` on `7a7f29600b1b` |
| Git branch / HEAD | `main` / `363d75c` |
| Deployed `services.py` SHA-256 | `9621c755cb917d445753af8eba8cc0316a6e32faa080b63a0be889f026c54e0a` |
| Local `services.py` SHA-256 | `77ffa479123cce15ed6a80ff460e0a432b73c81213173635a12a6b4202d57803` |
| Deployed 4C.3 helpers present before deploy? | **No** — `sales_ledger_classification`, `tax_ledger_classification`, `voucher_numbering_issue` were absent |
| New built image | `stock-flow-backend:latest` = `22b3c1f9c54e` (built 2026-11-08 21:50:37 IST, 718 MB) |
| Deployed 4C.3 helpers present after deploy? | **Yes** — all three present |

The previous image (`7a7f29600b1b`) was built before the Phase 4C.3 source changes and did not contain the hardening. The new image built in Stage 3 does. The source tree also contains many files not tracked by Git (`backend/apps/tally/*` are currently untracked), so the deployed revision is the working tree at HEAD `363d75c` plus the Phase 4C.3 edits, not a clean commit. Nothing was pushed.

## 3. Migration status

- `showmigrations --plan`: all listed migrations applied, including `tally.0029_tallystockmaster_balances` and `orders.0023_dispatchinvoice_approved_tally_snapshot`.
- `makemigrations --check --dry-run` **against the updated local source** (mounted into an ephemeral `web` run container): `No changes detected`.
- No pending migrations for the Phase 4C.3 code (it changes no models).

## 4. Tally write gates

Verified inside the running `web` container:

| Setting | Value |
|---------|-------|
| `TALLY_OUTBOUND_WRITES_ENABLED` | `False` |
| `TALLY_LEDGER_WRITES_ENABLED` | `False` |
| `TALLY_INVOICE_WRITES_ENABLED` | `False` |
| `TALLY_TEST_IMPORT_ENABLED` | `False` |
| `DEBUG` | `False` |

All gates remain disabled.

## 5. Backup verification

| Item | Value |
|------|-------|
| Command | `pg_dump -U postgres -d postgres -Fc` (custom format) |
| Inside-container file | `/tmp/phase4c4_backup.dump` |
| Host copy | `C:\Users\Lenovo\AppData\Local\Temp\opencode\stockflow-backups\phase4c4_backup.dump` |
| Size | 597,770 bytes |
| SHA-256 | `de82976a6b45f887b8df2fbb1a96d80361ac5628fcc10dd75d785e81b6ce9d97` |
| Integrity | Container and host hashes match |
| Restore-list check | `pg_restore --list` succeeded; 675 entries; archive reports `dbname: postgres`, created 2026-11-08 16:05:46 UTC |

Backup is valid and independently readable from the host copy.

## 6. Rollback image

- Rollback tag created: `stock-flow-backend:pre-4c3-20261108` → `7a7f29600b1b`.
- Existing `stock-flow-backend:post-4b9d-20261108` also points at `7a7f29600b1b`.
- Rollback is: retag/redeploy `stock-flow-backend:pre-4c3-20261108`, then restore the dump above if data rollback is required.

## 7. Test results

| Suite | Result |
|-------|--------|
| Django `test_approval`, `test_auto_config`, `test_invoice_flow`, `test_gst`, `AdminOverviewTests`, `ImporterDiagnosticsTests` | **87 passed** (47.6 s, `--keepdb`) |
| Flutter `tally_accounting_screen_test.dart` | **2 passed** |

Tests ran in ephemeral containers/processes; no running service was rebuilt or recreated.

## 8. Accounting configuration baseline

Connection 2's persisted configuration was read only and left unchanged.

- `accounting_config` SHA-256: `699e8f70f8fe0c5ba80b6b5289fa06a6385498c25a6ac4485a2bcd40e14cb6e7`
- `accounting_config_state`: `NEEDS_REVIEW`
- Last config update: 2026-11-08 09:19:47 UTC
- Current values:
  - `sales_ledger`: `Trends`
  - `voucher_type`: `Sales`
  - `voucher_mode`: `INVENTORY`
  - `supplier_state` / code: `Kerala` / `32`
  - `unit`: `pcs`
  - `tax_ledgers`: `[]`
  - `party_ledger_required`: `true`
- Current data inventory for connection 2: 31 ledgers, 24 voucher types, 5 stock masters, 0 stock master configurations.
- `DispatchInvoice` #10 (`INV-752-01`): `AWAITING_REVIEW`; `place_of_supply`, `place_of_supply_code`, `supply_classification`, `gst_treatment` empty; `intra_state = NULL`.

This hash is the post-deployment comparison point to prove configuration was not modified.

## 9. Deployment status

**DEPLOYED LOCALLY after explicit approval.** No code was pushed to any remote.

1. `docker compose build web` → new image `stock-flow-backend:latest` `22b3c1f9c54e`.
2. `docker compose up -d --no-deps --force-recreate web celery celery-beat` → only those three containers recreated.
3. PostgreSQL and Redis containers were **not** recreated (still started 2026-11-07 14:50:51 UTC / 14:50:50 UTC); volumes `backend_pgdata` and `backend_redisdata` preserved.
4. `web` migrations: "No migrations to apply"; Daphne listening on `0.0.0.0:8000`.
5. Celery worker: `celery@... ready`; Celery beat: `beat: Starting...`.
6. Health checks: local `/health/` = 200; `https://backendtest.xlapparals.in/health/` = 200; `/api/tally/overview/` = 401 without auth (expected); `/admin/` = 302 to login.
7. Deployed file SHA-256 now matches the local working tree:
   - `services.py` `77ffa479…d57803`
   - `views.py` `f94e027d…b819013`
   - `serializers.py` `977ce53a…b74fd4`
8. Write gates after deploy: `TALLY_OUTBOUND_WRITES_ENABLED=False`, `TALLY_LEDGER_WRITES_ENABLED=False`, `TALLY_INVOICE_WRITES_ENABLED=False`, `TALLY_TEST_IMPORT_ENABLED=False`.
9. Persisted accounting configuration unchanged: SHA-256 `699e8f70…4cb6e7`, state `NEEDS_REVIEW`, still last updated 2026-11-08 09:19:47 UTC.
10. No sync job exists for DispatchInvoice #10 (only the original `INVOICE_GENERATED` audit entry from 2026-11-07 10:14:52 UTC).

## 10. Stage 4 — read-only configuration inspection

All values below were read from the deployed database; nothing was changed or synchronized.

### 10.1 Eligible sales ledgers (connection 2)

| Ledger | Group | Classification |
|--------|-------|----------------|
| `Hello` | Sales Accounts | eligible |
| `Local Sale` | Sales Accounts | eligible |
| `Testtt` | Sales Accounts | eligible |

`Trends` (current configured value) is a customer ledger: `is_customer=True`, `party_type=CUSTOMER`, group `Current Assets/Sundry Debtors/Nirar` → `invalid`. The other 19 Sundry Debtors ledgers are also `invalid`.

### 10.2 Sales voucher numbering

- Imported `TallyVoucherType` `Sales`: `numbering_method='Default'`, `prefix=''`, `starting_number=0`, `width_of_number=0`, `prevent_duplicates=False`, `is_inventory_voucher=NULL`.
- All 24 voucher types report the same `Default`/zero pattern, so the import is not exposing the real numbering mode.
- **Actual numbering remains unverified.** `Default` is inconclusive; it must be checked in TallyPrime and confirmed in StockFlow. No conversion to `Automatic` was made.

### 10.3 GST tax ledgers

- **None exist.** No ledger name contains `CGST`, `SGST`, `IGST`, `UTGST`, or `GST`.
- The `Duties & Taxes` group exists (`Current Liabilities/Duties & Taxes`) but has zero child ledgers.
- Configured `tax_ledgers` is `[]`.

### 10.4 Stock masters and mappings

| ID | Name | HSN | Unit | GST classification | Group |
|----|------|-----|------|--------------------|-------|
| 1 | `001` | empty | `no.` | empty | Primary |
| 2 | `002` | empty | empty | empty | Primary |
| 3 | `003` | empty | empty | empty | Primary |
| 4 | `004` | empty | empty | empty | Primary |
| 5 | `Juniour Shirt` | empty | `pcs` | empty | Primary |

- Verified mappings: **0 of 5**. `TallyStockMasterConfiguration` count for connection 2 = 0.

### 10.5 DispatchInvoice #10 — `INV-752-01`

- Source order 752, customer `Tallys` (id 1569), state `Kerala` / code `32`, GSTIN empty, registration `REGULAR`.
- Status `AWAITING_REVIEW`; `place_of_supply`, `place_of_supply_code`, `supply_classification`, `gst_treatment` empty; `gst_registration_type` empty; `intra_state=NULL`.
- One grouped line:

| Field | Value |
|-------|-------|
| Order item / StockFlow item | #7756 / item #656 `1737` (category Slim Fit, type kids) |
| Variant | 1793 |
| Quantity | 1 unit / 9 pieces |
| Unit price | 360.00 |
| Line total | 3240.00 |
| Tax / discount | 0.00 / 0.00 |
| Size / size group | empty / 20-36 |
| Tally stock mapping | `MAPPING_REQUIRED` (no configuration, no Tally stock master identity) |
| HSN / unit | empty / empty |

### 10.6 Invoice readiness result (read-only)

`invoice_readiness(#10)` → `ready=false`.

Blocking:
1. `voucher_numbering_unverified`
2. `sales_ledger_classification_invalid` (`Trends`)
3. `intra_state_cgst_sgst` (Kerala → Kerala supply; no CGST/SGST ledgers)
4. `stock_mapping_incomplete` (line lacks verified stock master, HSN, unit)

Warnings: `voucher_inventory_capability_unverified`, `stock_mapping_coverage` (5/5 unmapped), `stock_item_hsn_missing` (5), `stock_item_unit_missing` (3), `stock_balance_unknown` (4), `tax_ledgers_missing`.

## 11. Remaining accounting blockers

1. **Sales ledger invalid:** `Trends` must be replaced with one of the eligible Sales Accounts ledgers chosen by the business.
2. **Voucher numbering unverified:** check the Sales voucher type in TallyPrime, then confirm in StockFlow.
3. **No CGST/SGST/IGST ledgers:** create/import them under Duties & Taxes; the invoice is intra-state (Kerala → Kerala).
4. **Stock mapping missing:** map StockFlow item `1737` to the correct Tally stock master and supply verified HSN and unit.
5. **Invoice GST identity empty:** place of supply, supply classification, GST treatment, and intra-state are not set on DispatchInvoice #10.
6. **Inventory capability unverified:** Tally did not report whether `Sales` is an inventory voucher.

## 12. Exact configuration actions required

TallyPrime (manual, by the business):

1. Open the `Sales` voucher type and record its actual numbering method; make it automatic if invoice sync should create vouchers.
2. Confirm the intended sales ledger under Sales Accounts (`Hello`, `Local Sale`, or `Testtt`).
3. Under `Duties & Taxes`, create the GST ledgers used for taxable sales — at minimum CGST and SGST for this Kerala intra-state invoice; IGST if inter-state sales occur.
4. Enter HSN and base unit on the relevant stock items and correct the three missing units.
5. Re-import masters after the Tally edits (this requires an approved master sync; it is not performed here).

StockFlow admin (after deployment, no writes enabled):

1. Replace `Trends` with the chosen eligible sales ledger.
2. Tick the numbering confirmation only after verifying TallyPrime.
3. Add the GST ledgers with correct kind (`CGST`/`SGST`/`IGST`) and actual rate.
4. Map StockFlow item `1737` (order item #7756) to the matching Tally stock master, HSN, and unit.
5. On DispatchInvoice #10 set place of supply `Kerala`/`32`, the correct supply classification and GST treatment, and intra-state; then re-run readiness.
6. Keep all write gates `False` and do not approve or synchronize the invoice until readiness is `true`.

## 13. Recommendation

- **Deployment: GO / COMPLETE (local test only).** New image `22b3c1f9c54e` is live on `web`, `celery`, and `celery-beat`; health is 200 locally and at `backendtest.xlapparals.in`; write gates remain off; accounting configuration hash is unchanged. No code was pushed and no volume was recreated.
- **Configuration remediation: GO** once the business confirms the Tally-side naming, numbering, GST ledgers, and item HSN/units.
- **Invoice approval or Tally synchronization: NO-GO.** `invoice_readiness(#10)` is `false` with four blocking issues, accounting configuration is `NEEDS_REVIEW`, and all outbound write gates stay `False`.

## 14. Rollback

If the deployment must be reverted:

1. `docker tag stock-flow-backend:pre-4c3-20261108 stock-flow-backend:latest`
2. `docker compose up -d --no-deps --force-recreate web celery celery-beat`
3. If data rollback is also required, restore `phase4c4_backup.dump` (custom format) into the `postgres` database. Prefer restoring to a scratch database and comparing before touching the live one.
4. Confirm gates remain `False` and configuration hash returns to the expected baseline.
