# Phase 4B.3 - Test Deployment Preflight

Date: 2026-11-08
Scope: read-only verification of the Windows Tally host, local/test backend stack, agent identity, migration `0028`, and diagnostics contract. No migration was applied, no live sync was started, no Tally data was written, and no running service was recreated.

## Verdict

| Area | Current state | Verdict |
|---|---|---|
| Tally XML endpoint | Reachable; exact company and 5 stock items returned | GO |
| Backend test host | `backendtest.xlapparals.in` reachable (401), but running image predates 4B.2 | NO-GO as-is |
| Migration `0028` | Safe SQL/data change, still unapplied; latest applied is `0027` | GO after backend deploy |
| Windows connector | Not running; `artifacts`/Release build is stale; only Debug build contains 4B.2 | NO-GO as-is |
| Agent identity | Local identifier is not registered; no auth token; provisioning endpoint is ambiguous for this company | NO-GO as-is |
| Diagnostics contract | Corrected to independent `invoice_blocking`; tests pass | GO |
| Controlled sync | Required prerequisites not met; no approval to run | NO-GO |
| Production invoice writes | Unchanged safety gate | NO-GO |

**Bottom line:** do not run the controlled sync against the current stack. Rebuild/deploy the backend and connector, apply `0028` with approval, and reconcile the agent identity first.

## Tally read-only probe

Two read-only XML requests were sent to `http://127.0.0.1:9000`; both returned HTTP 200.

Company collection:

- Exactly one company: `Stock_flow`
- GUID: `0d8bda67-9326-4c3a-8ce4-8c60862bbd4a`

Stock item collection (`SVCURRENTCOMPANY=Stock_flow`, methods `Name,GUID,BASEUNITS,PARENT,GSTHSNCODE,OPENINGBALANCE,CLOSINGBALANCE`):

| Item | GUID suffix | Unit | Opening | Closing | HSN |
|---|---|---|---|---|---|
| `001` | `000000e2` | `no.` | empty | `-30.00 no.` | `Not Found` |
| `002` | `000000e3` | `Not Applicable` | empty | empty | `Not Found` |
| `003` | `000000e4` | `Not Applicable` | empty | empty | `Not Found` |
| `004` | `000000e5` | `Not Applicable` | empty | empty | `Not Found` |
| `Juniour Shirt` | `000000f7` | `pcs` | `1000 pcs` | `1000 pcs` | `Not Found` |

The 4B.2 collection request is confirmed against the real Tally host. HSN is genuinely absent for all five items; `Not Found` must remain empty, not invented.

Captured responses: `%TEMP%\opencode\p4b3_stockitems_response.xml`, `%TEMP%\opencode\p4b3_companies_response.xml`.

## Backend deployment state

- `https://backendtest.xlapparals.in/api/tally/connector/context/` returns HTTP 401 in under a second. The previous DNS failure is resolved.
- Cloudflare resolves the host; the local `Cloudflared` service is running (`cloudflared tunnel run --token-file C:\ProgramData\cloudflared\token`). The local compose stack is the expected origin.
- Running `web` image: `stock-flow-backend:latest`, created `2026-11-07T14:50:43Z`.
- The running container does not contain `apps.tally.diagnostics`:
  `ModuleNotFoundError: No module named 'apps.tally.diagnostics'`.
- The running image only knows migrations through `0027`; `0028` is absent from the image and unapplied in Postgres.
- Local `http://127.0.0.1:8000/...` redirects to HTTPS (`301`), as expected from production settings.

Conclusion: the test host currently serves pre-4B.2 code. The importer fixes and diagnostics are source-only until the image is rebuilt and redeployed.

## Database state

Read via the compose Postgres container only. No rows were modified.

Connections:

| ID | External ID | Name | Status | Accounting state | Verified identifier |
|---|---|---|---|---|---|
| 1 | `xlapparals` | empty | `PENDING` | `INCOMPLETE` | empty |
| 2 | `Stock_flow` | `Stock_flow` | `CONNECTED` | `NEEDS_REVIEW` | empty |

- No duplicate `(company_id, external_id)` and no duplicate lowercase external IDs.
- Two connections belong to the same brand/company. Connection 1 is a stale `xlapparals` connection; connection 2 is the live `Stock_flow` connection.
- Agents: one row, identifier `3b298685-dfc5-4fd3-b8a7-db10a278a405`, attached to connection 1, never registered, token empty.
- Sync runs: 103 total, all 103 have `agent_id=NULL`.
- Invoice jobs: 0. Ledger jobs: 0.
- Stock masters: 0. Voucher types: 24, all `is_inventory_voucher=false`. Units: 2 (`no.`, `pcs`).
- Connection 2 config: `voucher_type=Sales`, `voucher_mode=INVENTORY`, `unit=pcs`, `sales_ledger=Trends`, supplier state `Kerala/32`, no tax ledgers.
- `Sales` voucher type: numbering method `Default`, inventory flag `false`.
- `verified_company_identifier` is empty for connection 2 and no application code path assigns it. It must be verified explicitly; otherwise readiness keeps reporting `company_identity_not_verified`.

## Migration `0028` preflight

File: `backend/apps/tally/migrations/0028_voucher_inventory_capability_nullable.py`

- Depends on `0027_tallyinvoicesyncjob_reconciliation_only`.
- Planned operation: only `0028`.
- SQL: `ALTER TABLE "tally_tallyvouchertype" ALTER COLUMN "is_inventory_voucher" DROP NOT NULL;`
- Data step: every `false` becomes `null`; reverse step turns `null` back into `false`.
- Current data: 24 `false` rows, 0 `null` rows. These are old fabricated flags, so clearing them is correct.
- No duplicate `(connection_id, external_id)` rows; the unique constraint and FKs are unaffected.
- `makemigrations --check --dry-run`: no changes detected.
- Rollback note: reversing loses the distinction between "unknown" and explicit `false`.

Postgres execution was not performed. `sqlmigrate` and `migrate --plan` were used only; the actual apply remains an approval-gated deployment step.

## Connector state

Processes observed:

- `tally.exe` PID `32328`
- `tallyscheduler` PID `18212`
- `cloudflared` PID `16744`
- No StockFlow connector/agent process.

Local agent database (`%LOCALAPPDATA%\StockFlowTallyAgent\agent.db`):

```json
{
  "TallyXmlUrl": "http://localhost:9000",
  "CompanyName": "Stock_flow",
  "TallyCompanyIdentifier": "Stock_flow",
  "BackendUrl": "https://backendtest.xlapparals.in",
  "AgentIdentifier": "fdf9b07a-3fbc-4a82-839c-890210d0cd8b",
  "AuthToken": null,
  "AutoSyncEnabled": false,
  "LastSyncAt": "2026-11-07T10:25:06.6658519Z"
}
```

Build/artifact state:

| Binary | Modified | Contains `StockFlowStockItems` / `GSTHSNCODE` |
|---|---|---|
| `artifacts\desktop\StockFlowTallyAgent.Infrastructure.dll` | 2026-11-07 15:54 | no / no |
| `src\...\bin\Release\net8.0\...Infrastructure.dll` | 2026-11-07 16:16 | no / no |
| `src\...\Desktop\bin\Release\net8.0-windows\...Infrastructure.dll` | 2026-11-07 15:54 | no / no |
| `src\...\bin\Debug\net8.0\...Infrastructure.dll` | 2026-11-08 01:06 | yes / yes |
| `src\...\Desktop\bin\Debug\net8.0-windows\...Infrastructure.dll` | 2026-11-08 01:02 | yes / yes |

The distributable artifact and Release output are stale. Do not launch `artifacts\desktop` and expect 4B.2 behavior. Rebuild/publish from the current source, verify the new strings, then launch one connector instance.

## Agent identity reconciliation

Current mismatch:

- Local `AgentIdentifier`: `fdf9b07a-3fbc-4a82-839c-890210d0cd8b`
- Backend active agent: `3b298685-dfc5-4fd3-b8a7-db10a278a405` on connection 1 only
- Local `AuthToken` is `null`; prior runs used the connector API key and supplied an unattributed/unknown agent identifier.
- With the 4B.2 attribution check, an API-key sync that supplies `fdf9b07a-...` now returns `400 agent_identifier` because no active agent with that identifier exists on connection 2.

Safe reconciliation path:

1. Provision a registration key for `external_id=Stock_flow` through the existing admin flow, obtain its returned `agent_identifier` and `registration_key`.
2. Update the local agent settings with the returned identifier and registration key.
3. Register through `/api/tally/agents/register/`; store the issued `sfat_...` token as `AuthToken`.
4. Verify a new `TallyAgent` row is attached to connection 2 and has `registered_at`/`token_prefix`.
5. Do not overwrite `TallyAgent.identifier` or `TallyCompanyConnection` identifiers directly in the database.

Blocker in the existing flow: `TallyRegistrationKeyView.post` uses
`TallyCompanyConnection.objects.get_or_create(company=company, defaults=...)`.
This company already has two connections, so `get_or_create` raises `MultipleObjectsReturned` instead of selecting `Stock_flow`.

Minimal required fix before provisioning: scope the lookup by both company and `external_id`, for example `get_or_create(company=company, external_id=data["external_id"], defaults=...)`, and add a multi-connection regression test. This fix was not applied in 4B.3.

## Diagnostics correction

The contract previously derived `invoice_blocking` from `severity == "error"`, which made the documented `connector_run_unattributed` row (`error`, non-blocking) impossible to represent.

Changed:

- `apps/tally/diagnostics.py`: `diagnostic(..., invoice_blocking=None)`; when omitted it still defaults to `severity == "error"`, but callers can set it independently.
- `apps/tally/services.py`:
  - `accounting_config_readiness` gates `ready` on `invoice_blocking`, not severity.
  - `invoice_readiness` preserves config issue blocking flags and partitions `blocking` / non-blocking `warnings` by `invoice_blocking`.
  - Auto-configuration issue payloads now include `invoice_blocking`.
- `apps/tally/tests.py`: added `test_invoice_blocking_is_independent_of_severity`.

Verification:

- Full `apps.tally` suite: **225 passed, 11 skipped, 0 failed**.
- `makemigrations --check --dry-run`: no changes detected.
- `graphify update .`: 7895 nodes, 18511 edges.

Note: `connector_run_unattributed` is still only a reserved contract code; no current code emits it. All 103 historical runs are unattributed, but no readiness response currently includes that diagnostic.

## Required deployment sequence

1. **Approve deployment.** Rebuild the backend image from the current source, deploy it, and apply migration `0028` to the test database. Take a database snapshot first and record the 24 `false` rows.
2. **Verify the deploy.** Confirm `apps.tally.diagnostics` imports in the running container, `showmigrations tally` includes `0028`, and readiness payloads contain independent `invoice_blocking`.
3. **Fix and provision identity.** Apply the `external_id` lookup fix to the registration-key endpoint, provision `Stock_flow`, register the local agent, and verify the new agent is on connection 2.
4. **Rebuild the connector.** Publish from current source to a fresh artifact directory, confirm the new collection/HSN strings, and launch one instance. Do not use the stale `artifacts\desktop` output.
5. **Verify company identity.** Set the connection's verified company identifier through the approved admin path; otherwise readiness remains blocked by `company_identity_not_verified`.
6. **Controlled sync, only after explicit approval.** Run one sync and assert:
   - 5 stock masters imported;
   - `Juniour Shirt` has unit `pcs`, opening/closing `1000 pcs`, and an empty HSN;
   - 24 voucher types import with `is_inventory_voucher=NULL`;
   - the sync run has `agent_id` equal to the registered agent;
   - no invoice or ledger jobs are created.
7. **Readiness check after sync.** Expect genuine blockers to remain: missing HSN, `Sales` numbering `Default`, missing stock mapping/config, and company identity if step 5 is skipped.

## Rollback

- Backend: redeploy the previous image; migration `0028` has a reverse operation (`NULL -> false`) but reverting it after new honest `NULL` data would restore fabricated `false` values. Prefer rolling forward.
- Connector: stop the new build and restore the previous executable only if needed; the previous executable does not contain 4B.2 and will resume silent-empty stock imports.
- Database: restore the pre-deployment snapshot if migration or deploy fails.

## Residual risks

- No live sync was run, so end-to-end attribution and stock import are still unproven.
- Test host deployment and connector release are both stale; current source tests do not prove the running services.
- Registration-key provisioning is not usable for this two-connection company until the lookup is fixed.
- `verified_company_identifier` has no automatic writer; readiness will stay blocked without an explicit admin verification.
- HSN is absent in Tally for all five stock items, so invoice readiness cannot become green until Tally data or stock mapping changes.
- `Sales` numbering is `Default`; readiness treats that as blocking.
