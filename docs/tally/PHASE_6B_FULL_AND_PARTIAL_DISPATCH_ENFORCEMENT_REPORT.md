# Phase 6B full and partial dispatch enforcement verification report

## 1. Executive summary

Phase 6B enforces the Phase 6A `dispatch_accounting_readiness` service inside the real full and partial dispatch API action before any dispatch-side stock, order, remainder, invoice, history or notification mutation. Both branches now invoice the exact persisted fully packed sets selected for dispatch, and rejected requests return actionable blocker codes with no observable state change.

The implementation is a **CONDITIONAL PASS** for synthetic development. It is not authorization to enable outbound Tally invoice writes: live company identity, master/GST evidence, Optional Sales behavior, privilege fencing and the production freshness policy still require separate approval.

## 2. Ponytail reuse assessment

The gate reuses the existing readiness service, commercial mixin and locks, `get_piece_count`, `dispatch_invoice_items`, `create_dispatch_invoice`, diagnostics and client error mapping. No second readiness service, duplicate invoice builder, new model, new migration or new dependency was added. The unused `apps/tally/services_local.py` duplicate `create_dispatch_invoice` was left unchanged.

Deliberately skipped: a configurable UI policy editor, client-supplied freshness values, a new dispatch endpoint, generalized readiness abstraction, and unrelated frontend lint cleanup.

## 3. Existing dispatch path and transaction boundary

`POST /api/orders/{pk}/dispatch/` remains the only status-changing dispatch path. `OrderViewSet.dispatch_order` already resolves the order under existing tenant and commercialworkspace controls, validates admin access, validates status and packed quantities, and locks the order in a transaction. Phase 6B adds the readiness call after those checks and before every mutation. Source: `backend/apps/orders/views.py:1184`.

The standalone early-ready path remains unchanged. Integrated Tally-mode dispatch fails closed when required evidence is missing, stale, ambiguous or outside the active workspace.

## 4. Selected packed-set projection

Both branches derive `selected_sets` from persisted `packed_quantity` and the existing `get_piece_count` helper. Only positive fully packed sets are considered. Zero-packed, unpacked and unmapped lines are excluded from readiness and invoice projection; partial dispatch keeps them in the remainder. Full dispatch now invoices only the selected packed sets rather than every ordered set. Source: `backend/apps/orders/views.py:1221`.

## 5. Freshness policy decision

Freshness is server-controlled through `TALLY_DISPATCH_FRESHNESS_POLICY`. `_dispatch_freshness_policy` accepts only a dict of positive `timedelta` values and returns `None` for missing or invalid configuration. Missing policy produces `verification_policy_unavailable`; it never silently allows dispatch. No production default was introduced. Tests override the setting explicitly. Source: `backend/apps/orders/views.py:136`.

This decision keeps the client from negotiating evidence age and leaves the production evidence-age decision with the business owner.

## 6. Readiness gate placement

`dispatch_accounting_readiness` is called with the active commercial context, order ID, exact `selected_sets`, and the server policy. The context is the existing commercial lock when present, otherwise `operating_context(self.commercial_brand(request))`. A false result returns immediately. Source: `backend/apps/orders/views.py:1227`.

## 7. Blocker response contract

`_readiness_blocker_response` returns `code: "accounting_readiness_blocked"`, the first blocker message as `error`, a safe blocker list, and workspace provenance. Only `code`, `message`, `action`, `evidence`, `order_item_id`, `fields` and `gst` are exposed. No credentials, XML payloads, foreign orders or raw internal objects are returned. Status is `400` only for the sole `invalid_dispatch_quantities` case; all other blockers return `409`. Source: `backend/apps/orders/views.py:146`.

## 8. Full dispatch enforcement

Full dispatch passes the same `selected_sets` into `create_dispatch_invoice(order, order.dispatched_at, selected_sets)` after finalizing the order. The response now includes `invoice_id` and `invoice_number`. Source: `backend/apps/orders/views.py:1437`.

A fully packed synthetic case produced one invoice with the exact selected sets and unchanged physical stock. A mapped line with no packed sets is no longer invoiced as though it had shipped.

## 9. Partial dispatch enforcement

Partial dispatch passes `selected_sets` into `create_dispatch_invoice(order, now, selected_sets)` after remainder creation and line adjustment. The response includes the new invoice identity. An unshipped unmapped line remains on the remainder and is absent from the invoice snapshot. Source: `backend/apps/orders/views.py:1359`.

## 10. Customer ledger evidence at dispatch

The gate reuses the Phase 5 two-way ledger checks and Phase 6A customer evidence. Pending import, pending or reverse-only association, conflicting ledger classification, accounting conflict and stale evidence all block dispatch before mutation. The endpoint test `test_unsynchronized_customer_blocks_dispatch` verifies that a pending customer changes nothing.

## 11. Category/item mapping and stock identity at dispatch

Exact item-level or category-level mapping is resolved through the Phase 6A read-only helpers. Conflicting mappings, unresolved categories, ambiguous normalized GUIDs, missing HSN/unit and stale master evidence block dispatch. The endpoint test `test_missing_mapping_blocks_full_dispatch` verifies an unmapped line cannot be swept into a full dispatch.

## 12. GST/HSN/tax/stock deduction at dispatch

GST rate, HSN, tax ledger, Sales ledger/voucher selection and explicit tenant-admin Tally stock-deduction authorization are checked by the same readiness service. The tests already cover these diagnostics at the service level; the new endpoint tests confirm that missing mapping and stale evidence block the real dispatch action before invoice creation. Downstream approval still re-freezes facts on the invoice.

## 13. Invoice creation alignment

`create_dispatch_invoice(order, dispatched_at=None, selected_sets=None)` now accepts an exact selected-set map. When supplied, it projects known positive sets through `dispatch_invoice_items` in sorted order. When omitted, it preserves the previous full-order behavior for existing callers. Source: `backend/apps/tally/services.py:270`.

Existing approved invoice evidence is not rewritten. Duplicate dispatch remains idempotent through the existing invoice lookup.

## 14. Workspace and tenant isolation

The gate uses the active dataset/workspace revision and the commercial context already required by dispatch. A stale workspace revision receives `409 workspace_revision_mismatch` before mutation. Blockers expose workspace provenance only. Cross-brand evidence cannot satisfy readiness through the readiness service's tenant-scoped reads.

## 15. Concurrency and idempotency

`test_concurrent_dispatch_creates_one_invoice_and_no_duplicate_history` releases two dispatch requests through a barrier under the existing locks. One returns `200`; the second returns `400` as an invalid post-transition dispatch. Exactly one `DispatchInvoice` and one `DISPATCHED` `OrderLog` exist. No duplicate outbound job is created.

## 16. Rejection and no-mutation proof

`assert_dispatch_blocked` snapshots orders, order items, stock rows, invoices, logs and sync jobs, asserting exact equality after rejection and asserting no notification. It also asserts the prior approved invoice snapshot is byte-for-byte unchanged. New rejection tests cover missing policy, unsynchronized customer, missing mapping, stale evidence and stale workspace revision.

## 17. Failure injection and rollback

Invoice creation failure and history creation failure are injected with mocks. The API exception handler returns `500`; the full order, item, stock, invoice, log and job state is unchanged. These tests confirm that adding the invoice call did not weaken the existing transaction boundary.

## 18. Standalone and incompatible modes

Standalone dispatch keeps its existing behavior because readiness returns ready with no Tally evidence requirement. Integrated TALLY mode now fails closed when the active workspace cannot supply verified evidence. No mode flag or write hold was changed.

## 19. Browser client compatibility

The admin order status page now calls `toastError(err)` in both status-update and dispatch catch blocks. A blocked dispatch keeps the operator on the page with the server's first blocker message visible; packing selection and dialog state are not cleared on the server. Source: `frontend/app/(admin)/admin/order/status/[id]/page.tsx`.

## 20. Mobile client compatibility

The mobile repository already maps Axios/Dio errors to `ApiClient.mapError`, and the order status screen already displays `AppToast.error(context, ApiClient.mapError(e).message)`. No mobile source change was required for Phase 6B. Selected mobile tests pass.

## 21. Files modified

- `backend/apps/orders/views.py` — freshness helper, blocker response, readiness gate, selected-set invoice calls.
- `backend/apps/tally/services.py` — optional exact `selected_sets` projection in `create_dispatch_invoice`.
- `backend/apps/tally/test_dispatch_readiness.py` — endpoint-level enforcement, rejection, rollback, workspace-race and concurrency tests.
- `backend/apps/tally/test_sync_audit.py` — duplicate-dispatch regression converted to a standalone tenant so it no longer depends on legacy integrated-mode bypass.
- `frontend/app/(admin)/admin/order/status/[id]/page.tsx` — dispatch/status error toast.
- `docs/tally/PHASE_6B_FULL_AND_PARTIAL_DISPATCH_ENFORCEMENT_REPORT.md` — this report.
- `docs/tally/examples/PHASE_6B_SYNTHETIC_DISPATCH_ENFORCEMENT.json` — synthetic fixture example.
- `docs/tally/PHASE_6_CATEGORY_MAPPING_AND_DISPATCH_READINESS_GAP_ANALYSIS.md` — gap status update.

## 22. Migration requirements

No Django migration is required. `makemigrations --check --dry-run` reported `No changes detected`. No new model field, constraint or database state was introduced.

## 23. Defects found and corrections

Initial endpoint fixtures reused an order that already had a `DispatchInvoice`, so `create_dispatch_invoice` returned the existing invoice and lacked the expected selected-set snapshot. The tests now create a fresh order with copied lines.

Initial failure-injection tests expected a raised exception, but the project API exception handler converts it to a `500` response. The tests now assert `500` plus complete state rollback.

The first broad PostgreSQL run failed `test_duplicate_dispatch_has_one_immutable_invoice` with `409 != 200` because the legacy fixture depended on the old integrated-mode bypass. The test was converted to a standalone Brand/admin/customer fixture; the targeted test and both broad reruns pass.

`pnpm lint` fails with 140 pre-existing problems (81 errors, 59 warnings) across unrelated files. The modified dispatch page has no lint finding. No unrelated lint cleanup was performed.

## 24. Exact test commands and results

Disposable runners enforce the Phase 0 write holds, isolate database names and use an in-memory broker.

```powershell
$runner = "C:\Users\Lenovo\AppData\Local\Temp\stockflow-phase3d-phase4a-205fb2688e234248b529ca8216f6ab23"
$apps = "apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification".Split()

& "$runner\broad\test.ps1" -Postgres @apps --verbosity 1 --parallel 1
& "$runner\broad\test.ps1" @apps --verbosity 1 --parallel 1
& "$runner\focus\test.ps1" -Postgres apps.tally.test_dispatch_readiness apps.tally.tests.StockMasterConfigurationTests apps.tally.tests.StockMasterBalanceMappingTests apps.tally.test_accounting_config_save apps.tally.test_stock_master_hsn apps.tally.test_gst apps.tally.test_accounting_safety apps.tally.test_invoice_flow apps.tally.test_approval apps.tally.test_ledger_readback apps.orders.tests.DispatchInvoiceGroupingTests --verbosity 1
& "$runner\focus\makemigrations.ps1" -Postgres --check --dry-run
```

```powershell
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY = "0"
dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore --verbosity quiet
dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore --verbosity quiet
```

```powershell
flutter test --no-pub test/tally_stock_master_config_test.dart test/tally_accounting_screen_test.dart test/tally_imported_masters_test.dart test/tally_rule_configuration_screen_test.dart test/tally_ledger_sync_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/order_packing_test.dart test/order_status_packing_test.dart test/ordered_items_test.dart test/ordered_tab_availability_test.dart
```

```powershell
pnpm exec tsc --noEmit
pnpm test:run -- --maxWorkers=2 --testTimeout=25000
pnpm lint
```

| Suite | Discovered | Passed | Skipped / status |
| --- | ---: | ---: | --- |
| Broad PostgreSQL | 891 | 864 | 27 skipped; `OK` in 303.888s |
| Broad SQLite | 891 | 747 | 144 skipped; `OK` in 50.215s |
| Focused PostgreSQL accounting and grouping | 220 | 220 | `OK` in 80.321s |
| `DispatchAccountingReadinessTests` only | 25 | 25 | `OK` in 34.074s |
| Django migration consistency | — | — | `No changes detected` |
| Windows connector tests | 248 | 247 | 1 skipped |
| Windows desktop build | — | — | 0 warnings, 0 errors |
| Selected Flutter tests | 44 | 44 | `All tests passed!` |
| Browser Vitest | 80 | 80 | 13 files passed |
| Browser TypeScript | — | — | `tsc --noEmit` passed |
| Browser ESLint | — | — | Failed on 81 pre-existing errors and 59 warnings; no finding in modified file |
| `git diff --check` | — | — | Passed |

The suites overlap. Full Flutter tests and a clean frontend lint baseline are outside the executed Phase 6B matrix. Live Tally tests and outbound execution remain held.

## 25. Remaining business decisions and production blockers

Decide maximum evidence age and offline fallback, supported Tally unit symbols, exceptional discount/tax treatment, and operator presentation of stale or incomplete proof. Production still requires live read-only company/master validation, actual numbering and Optional Sales stock-effect verification, privilege fencing for direct database writers, operational drain and sign-off on the freshness setting. [Read-only identity verification plan](TALLY_COMPANY_IDENTITY_READONLY_VERIFICATION_PLAN.md)

## 26. Final verdict and Phase 6C readiness

Phase 6B earns a **CONDITIONAL PASS** for synthetic development: full and partial dispatch enforce readiness before mutation, selected packed sets are invoiced exactly, rejected and failed requests preserve state, concurrent dispatch is idempotent, and clients display actionable errors.

Acceptance evidence: no new migration; no new dependency; no production config default; no production or live Tally writes; no outbound jobs created by rejected requests; prior approved invoice evidence preserved; standalone behavior preserved.

Phase 6C remains NO-GO until the production decisions and live read-only verification above are complete and separately authorized.
