# Phase 6 category mapping and dispatch readiness gap analysis

Phase 6A implemented the read-only readiness foundation. Phase 6B enforced it inside full and partial dispatch before any dispatch-side mutation, and invoiced the exact selected packed sets. Phase 6C carried the frozen dispatch evidence into approval, prevented re-resolution against changed configuration, and kept approved snapshots immutable when referenced masters become stale. Actual outbound writes remain held. [Phase 6A report](PHASE_6A_CATEGORY_MAPPING_AND_ACCOUNTING_READINESS_REPORT.md) · [Phase 6B report](PHASE_6B_FULL_AND_PARTIAL_DISPATCH_ENFORCEMENT_REPORT.md) · [Phase 6C report](PHASE_6C_COMPLETE_CATEGORY_MAPPING_AND_DISPATCH_VERIFICATION_REPORT.md) · [Synthetic example](examples/PHASE_6C_FULL_DISPATCH_VERIFICATION.json)

## Current dispatch path

`OrderViewSet.dispatch_order` handles full and partial dispatch in the same POST action. The commercial mixin validates the workspace and locks the Brand. The action checks admin access, locks the order, checks status and calculates fully packed sets. Under that transaction it calls `dispatch_accounting_readiness` with the exact selected sets and the server-controlled freshness policy. A blocked result returns an actionable `409` before the remainder, stock, order lines, invoice, history or notification changes. A valid result creates a dispatch invoice from the same selected sets. [Dispatch action](../../backend/apps/orders/views.py:1184) · [Gate](../../backend/apps/orders/views.py:1227) · [Invoice creation](../../backend/apps/tally/services.py:270)

Stock is reserved or deducted through placement and order-item editing paths. Dispatch can return unshipped stock and create or alter reservations through splitting. Those mutations now occur only after readiness succeeds. Placement and packing behavior remain separate. [Stock helpers](../../backend/apps/orders/views.py:681) · [Order-item mutations](../../backend/apps/orders/views.py:1963)

## Implemented foundation and remaining gaps

| Area | Phase 6A and 6B implementation | Remaining gap before outbound execution |
| --- | --- | --- |
| Customer ledger | Shared Phase 5 checks require exact forward and reverse associations. Readiness adds current classification, evidence, GST and accounting conflict checks; dispatch now consumes them under the commercial and order locks | Confirm real company ledger behavior and operational reconnect/fresh-evidence procedure |
| Category and item mapping | Multiple categories can share one stock master. Strict read-only resolution uses exact item or category scope, detects conflicting evidence and requires current stable master identity. Dispatch excludes unselected and unpacked lines; Phase 6C freezes those facts and their config evidence through approval | Validate the frozen payload against a controlled Tally company |
| Units and HSN | Exact selected packed sets convert through the existing piece-count helper. Current HSN and compatible count units must agree | Confirm supported unit symbols and exceptional piece conversions |
| GST and accounting | Reuses invoice projection, GST, grouping, tax allocations, explicit Sales/voucher selections, numbering and exact configuration audit. Blocked dispatch creates no invoice | Decide treatment of unsupported discount and tax combinations and validate the real company master projection |
| Tally stock deduction | Requires current explicit risk-acknowledged authorization for inventory representation. Negative Tally stock does not affect physical inventory | Verify actual Optional Sales stock effect and regularization in a separately authorized environment |
| Freshness | Server setting supplies evidence age limits; missing or invalid policy fails closed; client cannot override | Business approval of production limits and offline fallback |
| Operator response | Browser displays the server's first blocker message; mobile already maps and displays server errors | Product review of wording and support runbook |

## Closed Phase 6B items

1. Full and partial dispatch now re-run Phase 6A readiness inside the existing mutation transaction before any stock, line, remainder, invoice, event or notification write.
2. Both branches pass the same exact selected-set map to invoice creation. Unshipped and unpacked lines are excluded from the invoice; partial dispatch keeps them in the remainder.
3. Blockers expose safe diagnostic fields and workspace provenance; invalid quantities return `400`, all other readiness blockers return `409`.
4. Endpoint tests prove full success, partial success, missing policy, unsynchronized customer, missing mapping, stale evidence, invoice failure rollback, history failure rollback, stale workspace revision, and concurrent dispatch idempotency.
5. The duplicate-dispatch audit test now uses a standalone tenant and no longer depends on the legacy integrated-mode bypass.

## Closed Phase 6C items

1. Dispatch stores exact line-level evidence, including the verified accounting config and freshness, in the existing `DispatchInvoice.item_snapshot` JSON.
2. Approval reuses that evidence instead of re-resolving against current configuration, and blocks on connection, config or line mismatch.
3. Grouped lines and shared-stock overrides preserve `stock_master_id`, so stale master references are detected on real invoice snapshots.
4. Approved snapshots are never regenerated from current config when referenced masters are stale; approval receives `approved_snapshot_masters_missing`.
5. Focused and broad PostgreSQL/SQLite suites, migration check, connector tests and selected browser/mobile suites pass; see the Phase 6C report for exact counts.

## Remaining production work

1. Approve production evidence-age policy and offline behavior; keep `TALLY_DISPATCH_FRESHNESS_POLICY` unset until that decision is made.
2. Verify live read-only company identity, category/master extraction, GST rates, ledger associations, voucher types and numbering.
3. Confirm Optional Sales stock behavior and the exact StockFlow-to-Tally payload representation.
4. Review SQL privileges, direct writer fencing and operational drain before enabling any outbound write flag.
5. Keep Phase 0 write holds in force; Phase 6C is a conditional pass for synthetic development only.
