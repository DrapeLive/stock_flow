# Phase 6C complete category mapping and dispatch verification report

## 1. Executive summary

Phase 6C independently verified the Phase 6A/6B chain from pre-dispatch readiness, through exact selected packed sets and `DispatchInvoice` creation, into invoice review/approval and the frozen outbound snapshot. The verification found three real defects and fixed them in the shared services: dispatch-time evidence was not carried into approval, approval could re-resolve against changed current configuration, and approved snapshots could silently regenerate from stale masters.

The corrected implementation is a **CONDITIONAL PASS** for synthetic development only. It is not authorization to enable outbound Tally invoice writes, change live stock, or proceed to Phase 7 execution; live company identity, master/GST evidence, Optional Sales behavior, privilege fencing and the production freshness policy still require separate approval.

## 2. Scope and exclusions

Scope: synthetic fixtures, mocked transports, disposable PostgreSQL/SQLite runners, source-level verification, and targeted corrections.

Excluded: live Tally reads/writes, outbound job execution, voucher creation, Regular Sales, Receipt, Payment, Purchase, Journal, voucher deletion, automatic regularization, historical resubmission, production data changes, write-flag enablement, migration changes, and Phase 7 implementation. No commit, push or deploy was made.

## 3. Ponytail reuse assessment

The corrections reuse the existing `DispatchInvoice.item_snapshot` JSON, `dispatch_accounting_readiness`, `resolve_invoice_stock_mappings`, `group_invoice_items`, invoice readiness, GST classification, outbound snapshot builder, diagnostics, and existing approval locks.

Deliberately skipped: a new evidence model, a new endpoint, a new readiness engine, a config evidence allowlist, historical backfill, a UI policy editor, client-supplied freshness values, and unrelated frontend lint cleanup.

## 4. Verification method

The graph was queried first per repository rules, then source audits were scoped to the dispatch gate, invoice creation, approval snapshot, stock mapping, grouping, readiness diagnostics, and existing tests. Read-only explore agents inspected the stock/reservation model, operating-mode workspace behavior, notification publication, frontend/mobile blocker presentation, and Phase 7 source evidence. Later focused reads confirmed exact line-level behavior.

Three independently audited areas were combined: mapping/stock arithmetic, customer/accounting readiness, and full/partial dispatch enforcement.

## 5. Pre-dispatch readiness verification

`dispatch_accounting_readiness(context, order_id, selected_sets, *, freshness=None)` remains read-only and is called inside the dispatch mutation transaction before stock, line, remainder, invoice, history or notification writes. Its result now initializes `accounting_config` alongside `accounting`, `freshness`, `lines`, `grouped_lines`, `tax_allocations`, `blocking` and `warnings` at `backend/apps/tally/dispatch_readiness.py:40`.

After config validation it stores a deep copy of the verified config at `backend/apps/tally/dispatch_readiness.py:195`, so the exact evidence used to approve dispatch can be frozen on the invoice.

## 6. Selected packed-set projection and arithmetic

The readiness service and dispatch action use the same exact `{order_item_id: packed sets}` map derived from persisted `packed_quantity` and `get_piece_count`. Unselected, zero-packed and unpacked lines are excluded from readiness and invoice projection; partial dispatch keeps them on the remainder.

The representative synthetic fixture remains Design A 10×₹330, Design B 20×₹330, Design C 5 sets of 3 pieces×₹350, and Design D 5×₹370. The expected grouped result is 30×₹330 = ₹9,900, 15×₹350 = ₹5,250, 5×₹370 = ₹1,850; 50 pieces; taxable ₹17,000; CGST ₹425; SGST ₹425; total GST ₹850; invoice total ₹17,850.

## 7. Full and partial dispatch enforcement

Both dispatch branches pass the readiness result into `create_dispatch_invoice(order, dispatched_at, selected_sets, readiness)` at `backend/apps/orders/views.py:1359` and `backend/apps/orders/views.py:1437`. Full dispatch invoices only selected fully packed sets; partial dispatch creates the remainder before invoicing the same selected sets. Blocked dispatch creates no invoice, no notification and no outbound job.

## 8. Customer ledger evidence at dispatch

The readiness gate reuses the Phase 5 two-way ledger checks and adds current classification, evidence age, GST and accounting conflict checks. Pending import, pending/reverse-only association, conflicting ledger classification, accounting conflict and stale evidence block dispatch before mutation. Blocker responses expose safe codes/messages/actions and workspace provenance only.

## 9. Category/item mapping and stock identity

Strict read-only resolution requires exact item or category scope, verified active mapping, current stable master identity, matching HSN/unit, compatible piece unit, and no conflicting GST evidence. Cross-company, ambiguous, unverified, renamed-without-resync, missing-HSN and missing-unit cases fail closed.

`resolve_invoice_stock_mappings` now persists `stock_master_id` in both the strict verified mapping and the shared-stock override at `backend/apps/tally/services.py:2118` and `backend/apps/tally/services.py:2141`. Grouped lines also carry `stock_master_id` from `backend/apps/tally/invoicing.py:52`, so stale-master detection can inspect real invoice lines.

## 10. Units, HSN and GST verification

HSN must be valid and equal the verified master HSN. Units must be compatible with piece counting. GST rate conflicts and ambiguous rate evidence block dispatch and approval. Tax allocations are recomputed from the frozen selected-set snapshot, not from current order state. The GST rate and Sales/voucher state are revalidated before approval through the same frozen mapped items.

## 11. Accounting configuration, Sales ledger and voucher

Readiness requires explicit Sales ledger, tax ledgers, voucher type/numbering, and verified accounting configuration. It now copies the exact `accounting_config` into the dispatch result so later approval can compare it with the connection's current config. The config is part of the frozen dispatch evidence at `backend/apps/tally/services.py:299`.

## 12. Stock deduction and physical stock

Inventory invoice representation still requires current explicit tenant-admin `tally_stock_deduction_allowed` authorization. Physical inventory remains StockFlow-owned; Tally stock effects are a separate, explicitly authorized concern. Synthetic dispatch tests assert physical stock and outbound job counts are unchanged.

## 13. Dispatch-time evidence freeze

`create_dispatch_invoice` now stores one `dispatch_evidence` object per invoice line at `backend/apps/tally/services.py:294`. It contains `connection_id`, `accounting`, `accounting_config`, `freshness`, `grouped_lines`, `tax_allocations`, `subtotal`, `total` and the exact readiness `line` for that `order_item_id`. This reuses the existing JSON snapshot field without a schema change.

## 14. Approval-time evidence enforcement

`_dispatch_evidence_rows` and `_dispatch_mapped_items` at `backend/apps/tally/services.py:2151` and `backend/apps/tally/services.py:2163` validate that stored evidence exists, belongs to the same connection, matches the current `accounting_config` JSON, and matches each line's `order_item_id`. Disagreement raises `dispatch_evidence_connection_changed`, `dispatch_evidence_config_changed` or `dispatch_evidence_line_changed` and leaves the invoice awaiting review.

`freeze_invoice_stock_mappings` uses the frozen line evidence instead of current re-resolution when present, and `freeze_invoice_gst` passes those mapped items into `_outbound_invoice_snapshot`. The approval path threads `mapped_items` through mapping freeze, GST freeze, readiness and snapshot build at `backend/apps/orders/views.py:1945`.

## 15. Approved snapshot staleness behavior

`_outbound_invoice_snapshot` no longer regenerates an approved snapshot from current config when referenced masters are stale. At `backend/apps/tally/services.py:591` it returns a deep copy, appends `approved_snapshot_masters_missing` to `rule_diagnostics`, and preserves the originally frozen identity and amounts. Approval rejects the stale case explicitly at `backend/apps/orders/views.py:1956`; enqueue-side stale snapshot invalidation remains in force.

## 16. Legacy invoices and no historical migration

Invoices without complete `dispatch_evidence` fall back to `resolve_invoice_stock_mappings(invoice, connection)` in `freeze_invoice_stock_mappings`. This preserves legacy behavior without backfilling historical records. The known limit is that legacy invoices do not gain dispatch-time immutability; no historical migration was introduced.

## 17. Workspace and tenant isolation

Dispatch and approval both operate through existing commercial workspace locks and tenant-scoped reads. Evidence from another company, connection or stale dataset revision cannot satisfy readiness. Blocked requests return before mutation, and a stale workspace revision still receives `409 workspace_revision_mismatch`.

## 18. Concurrency, idempotency and race coverage

Existing dispatch locks and duplicate-invoice lookup remain unchanged. Phase 6B barrier/idempotency coverage passed again in both broad suites. Phase 6C did not add a new race window: evidence is written inside invoice creation, and approval reads the locked invoice before freezing the snapshot. Full-remainder, partial-remainder and duplicate-dispatch regressions passed in the broad runs.

## 19. Blocker contract and client impact

Blocker codes remain safe and actionable. Representative dispatch blockers include `verification_policy_unavailable`, `customer_ledger_not_verified`, `category_mapping_missing`, `stock_mapping_ambiguous`, `stock_mapping_unverified`, `stock_master_identity_changed`, `stock_master_hsn_invalid`, `stock_master_unit_incompatible`, `stock_master_gst_conflict`, `gst_rate_not_extracted`, `tax_ledger_missing_name`, `tally_stock_deduction_not_allowed`, `sales_ledger_missing`, `voucher_numbering_ambiguous`, `verification_stale`, `workspace_changed` and `workspace_revision_mismatch`.

Browser and mobile display the server's first blocker message. Neither client exposes `blocking[].action` as a dedicated control or navigates to the correction screen; that product gap was reviewed but not changed in Phase 6C.

## 20. Defects found and corrections

1. Dispatch readiness evidence was discarded at approval; approval re-resolved with current configuration. Fixed by storing `dispatch_evidence` on invoice lines and freezing from it.
2. `accounting_config` was absent from the readiness result, so config equality could not be checked. Fixed by deep-copying validated config into readiness and dispatch evidence.
3. Approved snapshots could regenerate from current config when referenced masters were stale. Fixed by returning the frozen snapshot with a blocking diagnostic and rejecting approval.
4. `stock_master_id` was missing from grouped lines and non-strict shared-stock resolution, so stale-master diagnostics missed real invoice references. Fixed in both paths.
5. Test fixture deletion hit a protected FK and missing `stock_master_id` assertions initially failed; tests were corrected to null the config FK and assert the new frozen fields.

## 21. Files modified

- `backend/apps/tally/dispatch_readiness.py` — config evidence in readiness result.
- `backend/apps/tally/services.py` — dispatch evidence, approval evidence validation, frozen snapshot behavior, and `stock_master_id` persistence.
- `backend/apps/tally/invoicing.py` — grouped-line `stock_master_id`.
- `backend/apps/orders/views.py` — readiness passed to invoice creation; mapped items passed through approval and stale snapshot rejection.
- `backend/apps/tally/test_dispatch_readiness.py` — dispatch-evidence freeze and config-change rejection regressions.
- `backend/apps/tally/test_accounting_safety.py` — stale-master frozen snapshot regression.
- `docs/tally/PHASE_6C_COMPLETE_CATEGORY_MAPPING_AND_DISPATCH_VERIFICATION_REPORT.md` — this report.
- `docs/tally/PHASE_7_OPTIONAL_SALES_SYNCHRONIZATION_GAP_ANALYSIS.md` — source-only Phase 7 assessment.
- `docs/tally/examples/PHASE_6C_FULL_DISPATCH_VERIFICATION.json` — synthetic example.
- `docs/tally/PHASE_6_CATEGORY_MAPPING_AND_DISPATCH_READINESS_GAP_ANALYSIS.md` — status update.

## 22. Migration, dependency and configuration requirements

No Django migration is required: `makemigrations --check --dry-run` reported `No changes detected`. No dependency was added. No production default was introduced. `TALLY_DISPATCH_FRESHNESS_POLICY` remains server-controlled and unset by default; tests override it explicitly.

The known limit of whole-config JSON equality is deliberate: any current config change after dispatch requires revalidation or a fresh dispatch rather than silently reusing stale approval evidence.

## 23. Business decisions, production blockers and Phase 7 readiness

Decisions: reuse existing JSON snapshots; do not backfill legacy invoices; fail closed on connection/config/line evidence mismatch; keep approved snapshots immutable with a blocking diagnostic; preserve standalone behavior; keep all Phase 0 write holds.

Production blockers: approve evidence-age limits and offline behavior; verify live read-only company identity, category/master extraction, GST rates, ledger associations, voucher types and numbering; verify Optional Sales stock effect and regularization; approve supported unit symbols and discount/tax treatment; fence direct SQL writers and review privileges; complete operational drain and sign-off. No outbound flag may be enabled from this phase.

Phase 7 is source-supported but not execution-ready. The same readiness, mapping, customer ledger, accounting, workspace and evidence chain must gate any future StockFlow-to-Tally Sales invoice flow; no Phase 7 code was added.

## 24. Exact commands and results

Disposable runners enforce Phase 0 write holds, isolate database names, and use an in-memory broker.

```powershell
$runner = "C:\Users\Lenovo\AppData\Local\Temp\stockflow-phase3d-phase4a-205fb2688e234248b529ca8216f6ab23"
$apps = "apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification".Split()
& "$runner\broad\test.ps1" -Postgres @apps --verbosity 1 --parallel 1
& "$runner\broad\test.ps1" @apps --verbosity 1 --parallel 1
& "$runner\focus\test.ps1" -Postgres apps.tally.test_dispatch_readiness apps.tally.tests.StockMasterConfigurationTests apps.tally.tests.StockMasterBalanceMappingTests apps.tally.test_accounting_config_save apps.tally.test_stock_master_hsn apps.tally.test_gst apps.tally.test_accounting_safety apps.tally.test_invoice_flow apps.tally.test_approval apps.tally.test_ledger_readback apps.orders.tests.DispatchInvoiceGroupingTests --verbosity 1
& "$runner\focus\test.ps1" apps.tally.test_dispatch_readiness apps.tally.tests.StockMasterConfigurationTests apps.tally.tests.StockMasterBalanceMappingTests apps.tally.test_accounting_config_save apps.tally.test_stock_master_hsn apps.tally.test_gst apps.tally.test_accounting_safety apps.tally.test_invoice_flow apps.tally.test_approval apps.tally.test_ledger_readback apps.orders.tests.DispatchInvoiceGroupingTests --verbosity 1
& "$runner\focus\makemigrations.ps1" -Postgres --check --dry-run
dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore --verbosity quiet
dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore --verbosity quiet
flutter test --no-pub test/tally_stock_master_config_test.dart test/tally_accounting_screen_test.dart test/tally_imported_masters_test.dart test/tally_rule_configuration_screen_test.dart test/tally_ledger_sync_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/order_packing_test.dart test/order_status_packing_test.dart test/ordered_items_test.dart test/ordered_tab_availability_test.dart
pnpm exec tsc --noEmit
pnpm test:run -- --maxWorkers=2 --testTimeout=25000
pnpm lint
git diff --check
```

| Suite | Discovered / run | Passed | Skipped / status |
| --- | ---: | ---: | --- |
| Broad PostgreSQL | 893 | 893 | 27 skipped; `OK` in 514.295s |
| Broad SQLite | 893 | 893 | 146 skipped; `OK` in 43.796s |
| Focused PostgreSQL accounting and grouping | 222 | 222 | `OK` in 139.918s |
| Focused SQLite accounting and grouping | 222 | 222 | 36 skipped; `OK` in 24.281s |
| Django migration consistency | — | — | `No changes detected` |
| Windows connector tests | 248 | 247 | 1 skipped |
| Windows desktop build | — | — | 0 warnings, 0 errors |
| Selected Flutter tests | 44 | 44 | `All tests passed!` |
| Browser Vitest | 80 | 80 | 13 files passed |
| Browser TypeScript | — | — | `tsc --noEmit` passed |
| Browser ESLint | — | — | Failed on 81 pre-existing errors and 59 warnings; no Phase 6C frontend file modified |
| `git diff --check` | — | — | Passed |

The suites overlap. Full Flutter tests and a clean frontend lint baseline are outside this matrix. Live Tally tests and outbound execution remain held.
