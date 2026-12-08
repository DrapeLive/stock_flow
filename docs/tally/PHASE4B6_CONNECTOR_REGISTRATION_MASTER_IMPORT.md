# Phase 4B.6 Connector Registration and First Master-Data Import

**Date:** 2026-11-08
**Status:** COMPLETED (see `PHASE4B6_FIRST_MASTER_IMPORT_RESULT.md`)
**Backend:** `https://backendtest.xlapparals.in` (local Docker stack only)
**Connector:** Release build `tally-agent\artifacts\desktop` (Infrastructure DLL `58B608CE...DD7D9D`, marker verified)

## Scope and Safety

- Register the rebuilt Windows connector against test connection `2` (`Stock_flow`).
- Run one controlled read-only master-data import, then verify.
- No invoice or ledger writes to Tally. No automatic synchronization. No production access.
- Stale queued sync request `id=3` (connection 1) left untouched.
- Registration keys, connector keys and agent tokens are never recorded in this document.

## Stage 1 - Preflight (COMPLETED)

| Check | Result |
| --- | --- |
| Backend containers healthy | web, celery, celery-beat, db, redis all healthy |
| Migration applied | `0028_voucher_inventory_capability_nullable` `[X]` |
| Connector importer marker | present in published Infrastructure DLL (UTF-16, odd alignment) |
| Write gates | `TALLY_INVOICE_WRITES_ENABLED=False`, `TALLY_LEDGER_WRITES_ENABLED=False` |
| Auto sync flag | `AutoSyncEnabled=False` on the connector |
| Connector process | `StockFlowTallyAgent.Desktop.exe` not running |
| Tally company | exactly one company `Stock_flow`, GUID `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a` (matches previously verified GUID) |
| Backend baseline | `tally_stock_master=0`, `tally_stock_group=0`, `tally_unit_of_measure=0`, `tally_voucher_type=24` (all `is_inventory_voucher` NULL) |

## Stage 2 - Provision and Register (COMPLETED)

Provisioned through the authenticated admin provisioning flow and registered
the connector for company `Stock_flow`:

- Admin user: `xl_apparals` (brand 1 `XL APPARALS`), same brand as both connections.
- Connection used: existing row `id=2`, `external_id=Stock_flow`, `company_id=1`. No new connection was created.
- Agent: new `TallyAgent` row, identifier `81d08a59-60c4-4b53-839b-596b1ad6fa2e`, name `PC-4B6`.
- Registration: `POST /api/tally/registration-keys/` (201) then `POST /api/tally/agents/register/` (200).
- Agent token issued (`sfat_` bearer, stored server-side as hash + prefix only) and persisted
  locally in `%LOCALAPPDATA%\StockFlowTallyAgent\agent.db` (`AuthToken`), together with
  `AgentIdentifier`. `AutoSyncEnabled` remains `False`.
- `TallyCompanyConnection id=2`: `status=CONNECTED`, `verified_company_identifier=Stock_flow`.

## Stage 3 - Scope Verification (COMPLETED)

Verified with the issued agent token against the connector polling endpoint:

- `GET /api/tally/connector/sync-requests/` -> 200 `{"request": None}`.
  The token authenticates as connection 2 and sees no work; stale request `id=3`
  belongs to connection 1 and is never visible to this agent (claims are scoped to
  `request.auth.connection`, `apps/tally/views.py` `ConnectorSyncRequestView`).
- Connection 1 unchanged: `status=PENDING`, `verified_company_identifier=''`, its
  unregistered agent untouched, request `id=3` still `QUEUED`, never claimed.
- Temporary provisioning user created for the flow was deleted afterwards.
- Connector token property names match `ConnectionSettings` (`AgentIdentifier`, `AuthToken`).

## Stage 4 - Controlled Master-Data Import (COMPLETED)

Executed with explicit approval: request `17` -> run `104` -> `COMPLETED`, 5 stock
masters imported for connection 2, `Juniour Shirt` unit `pcs` (balances confirmed in
Tally only; see result doc for the modeled-data gap). Full evidence:
`PHASE4B6_FIRST_MASTER_IMPORT_RESULT.md`.

## Rollback

- Revoke the agent (`revoked_at`) and clear `AuthToken` from `agent.db` if the
  registration must be undone.
- Database rollback point from Phase 4B.5: `backend/backups/pre_phase4b5_20261108_034144.dump`.
</content>
