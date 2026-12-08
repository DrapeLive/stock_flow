# Phase 4B.6 First Master Import Result

**Date:** 2026-11-08
**Status:** COMPLETED - SINGLE APPROVED MASTER SYNC
**Backend:** `https://backendtest.xlapparals.in` (local Docker test stack)
**Tally XML:** `http://localhost:9000`
**Company:** `Stock_flow` | **Connection:** `2` | **Agent:** `PC-4B6`

## 1. Safety Verification Results

All checks passed before execution:

| # | Check | Result |
| --- | --- | --- |
| 1 | Backend is the local Docker test stack | `backend-web-1`, `backend-celery-1`, `backend-celery-beat-1`, `backend-db-1`, `backend-redis-1` all up (proven local in Phase 4B.5) |
| 2 | PostgreSQL and Redis healthy | both `(healthy)` in `docker compose ps` |
| 3 | Migration 0028 applied | last tally migration `0028_voucher_inventory_capability_nullable` |
| 4 | Write gates disabled | `TALLY_INVOICE_WRITES_ENABLED=False`, `TALLY_LEDGER_WRITES_ENABLED=False`; connection 2 `auto_invoice_sync_enabled=False` |
| 5 | Connector `AutoSyncEnabled=False` | confirmed in `agent.db` |
| 6 | Tally company GUID | live probe of `http://localhost:9000` returned exactly one company `Stock_flow`, GUID `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a` (matches previously verified GUID) |
| 7 | Registered agent belongs to connection 2 | agent `81d08a59-60c4-4b53-839b-596b1ad6fa2e` (`PC-4B6`): `connection_id=2`, registered, active, not revoked |
| 8 | No sync currently running | `RUNNING` sync runs: `0` |
| 9 | No queued/claimed request for connection 2 | `0` (stale request `id=3` belongs to connection 1) |
| 10 | Baseline recorded | see section 7 |

## 2. Sync Request and Run IDs

```text
sync request id:  17 (created 2026-11-08, requested_by xl_apparals via POST /api/tally/sync-requests/)
sync run id:      104
sync uuid:        88a01d65-729f-4ae8-862e-2c9c7096ef9d
request status:   COMPLETED (claimed_by connector, reported without error)
run status:       COMPLETED, errors []
run window:       started 2026-11-08T05:03:21.5Z, completed 2026-11-08T05:03:23.7Z
```

Exactly one request was created and exactly one connector instance
(`tally-agent\artifacts\desktop\StockFlowTallyAgent.Desktop.exe`) was launched to process it.
The connector was stopped after completion. `AutoSyncEnabled` was never enabled; no
additional requests were created.

## 3. Connection and Agent Attribution

```text
run 104: connection_id=2, agent=PC-4B6
agent identifier: 81d08a59-60c4-4b53-839b-596b1ad6fa2e (registered, active, not revoked)
connection 2:     external_id=Stock_flow, status=CONNECTED, verified_company_identifier=Stock_flow
```

## 4. Imported Master-Data Counts (run 104)

```text
ledgers        31 / 31 received in 1 / 1 batch
vouchers       16 / 16 received in 1 / 1 voucher batch
stock masters  5 imported for connection 2
```

## 5. Stock-Master Verification

All five `TallyStockMaster` rows belong to connection 2:

| name | unit | HSN | external id suffix |
| --- | --- | --- | --- |
| 001 | no. | (empty) | `-000000e2` |
| 002 | (empty) | (empty) | `-000000e3` |
| 003 | (empty) | (empty) | `-000000e4` |
| 004 | (empty) | (empty) | `-000000e5` |
| Juniour Shirt | pcs | (empty) | `-000000f7` |

- Exactly five stock masters for connection 2: PASS.
- `Juniour Shirt` unit `pcs`: PASS.
- Missing HSN remains empty: PASS (Tally returns `GSTHSNCODE = Not Found`; stored as empty string).
- Opening/closing balances: Tally itself reports `1000 pcs` opening and `1000 pcs` closing for
  `Juniour Shirt` (live read-only XML probe confirmed). The backend `TallyStockMaster` model
  has **no opening/closing balance fields**, and the connector does not upload balances, so
  these values are not persisted in StockFlow. Recorded as a gap, not silently repaired.
- Voucher inventory capability: all 24 `TallyVoucherType.is_inventory_voucher` values remain
  `NULL` (Tally provided no explicit value): PASS.

## 6. Errors and Warnings

- Backend run errors: none (`errors []`).
- Connector log (`%LOCALAPPDATA%\StockFlowTallyAgent\logs\agent.log`): no errors during the
  import window.
- Warnings:
  - Stock balances (1000 pcs) are visible in Tally but not modeled by the backend importer.
  - Stock masters `002`-`004` have empty units in Tally.

## 7. Before/After Database Counts

| Model | Before | After | Delta |
| --- | ---: | ---: | ---: |
| `tally_stock_master` | 0 | 5 | +5 (expected) |
| `tally_sync_run` | 103 | 104 | +1 (expected) |
| `tally_sync_request` | 16 | 17 | +1 (expected) |
| `tally_voucher_type` | 24 | 24 | 0 |
| `tally_unit_of_measure` | 2 | 2 | 0 |
| `tally_invoice_sync_job` | 0 | 0 | 0 |
| `tally_ledger_sync_job` | 0 | 0 | 0 |
| `customer` | 259 | 259 | 0 |
| `order` | 262 | 262 | 0 |
| `order_item` | 5,678 | 5,678 | 0 |
| `item` | 592 | 592 | 0 |
| `item_variant` | 1,748 | 1,748 | 0 |
| `item_variant_size` | 6,632 | 6,632 | 0 |
| `dispatch_invoice` | 10 | 10 | 0 |

## 8. Invoice and Ledger Write Verification

- `tally_invoice_sync_job` = 0 and `tally_ledger_sync_job` = 0 before and after.
- Invoice/ledger write gates remained `False`; nothing was written to Tally.
- All Tally interactions during this phase were read-only XML export probes and the
  connector's read pipeline; no Tally masters or vouchers were created or modified
  (company/stock-item probes returned unchanged data consistent with Phase 3C).
- Stale request `id=3` remained untouched: `connection_id=1`, `status=QUEUED`,
  `claimed_at=None`, `requested_at=2026-11-03T16:12:45.996847Z`.
- Connection 1 unchanged: `status=PENDING`, `verified_company_identifier=''`.

## 9. Remaining Accounting Readiness Blockers

1. Stock opening/closing balances are not captured by the connector or backend model
   (Tally shows 1000 pcs for `Juniour Shirt`; StockFlow stores none).
2. Stock masters have no item mapping/verification yet (`TallyStockMasterConfiguration`
   workflow is still the next step); `guid`/`alter_id` fields are empty on imported rows.
3. HSN is missing in Tally for `Juniour Shirt`; GST-compliant invoicing will need the HSN
   supplied through the configuration workflow.
4. Voucher inventory capability is still `NULL` (unverified) for all 24 voucher types.
5. Invoice and ledger write gates remain disabled by design; nothing can post to Tally yet.
6. Units are empty for stock items `002`-`004` in the Tally company itself.

## 10. Recommendation

**GO** for the next phase (stock-master configuration/mapping and item verification),
scoped to connection 2 only. **NO-GO** for any invoice or ledger write enablement:
balances are not yet modeled, HSN data is missing, and voucher capability flags are
unverified. Keep `AutoSyncEnabled=False` and gates `False` until the above blockers are
addressed and fresh approval is granted.
</content>
