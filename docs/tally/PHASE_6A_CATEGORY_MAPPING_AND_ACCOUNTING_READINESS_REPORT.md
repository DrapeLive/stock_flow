# Phase 6A — Category mapping and accounting readiness

## 1. Executive summary

Phase 6A adds an internal, read-only accounting check for the exact sets selected for dispatch. Multiple designs and separate categories may share a verified Tally stock master. The synthetic scenario groups 50 pieces into three selling rates and reconciles ₹17,000 before GST and ₹17,850 after GST. The check creates no dispatch, invoice, reservation change or outbound job.

## 2. Ponytail reuse assessment

The existing configuration table, partial uniqueness constraints, write mutex, customer ledger verification, invoice line projection, GST resolution, accounting checklist and grouping cover most of the requirement. The missing piece was checking those inputs before an invoice existed. Confirmed defects were the one-mapping-per-master restriction, a server error on a competing mapping request, retained HSN/unit when current-generation import withdraws them, and grouping that ignored allocation IDs. The stricter check also detects when the company-wide fallback would override a line-specific choice.

| Before Phase 6A | Assessment |
| --- | --- |
| Mapping models, active uniqueness, category and item scope, item precedence, admin routes and picker | Implemented |
| Shared stock targets, competing admin saves, retention on delete and per-master GST overlap detection | Defective |
| Exact current master identity, map conflict handling and conservation across accounting allocations | Insufficiently tested |
| Pre-invoice input, explicit offline evidence policy and same-company mapping proof for dispatch | Missing |
| Phase 3 retained connection and customer restoration, Phase 4 standalone paths and Phase 5 verified customer readback | Implemented with synthetic evidence |

## 3. Existing mapping architecture

`TallyStockMasterConfiguration` scopes an optional item or an exact category label to a Brand and technical connection. `Item.category` is text and the shared category picker supplies labels. Tenant ownership comes from the selected StockFlow item, the operational connection and the dataset bound to it. No catalog or tenant structure changed. The database permits one active mapping per item, category or company default on each connection and retains inactive rows.

## 4. Category mapping implementation and verification

The existing admin configuration, verify and auto-match routes support many mappings to one stock item. Exact-name auto-match only proposes unverified candidates. Explicit verification for managed workspaces requires the current synced master, matching GUID evidence, a valid HSN and a piece-compatible unit. Retiring a mapping disables the row and retains its existing ID and evidence.

## 5. Existing item-specific precedence

The read-only check resolves an active item override before the exact item category. An active invalid override requires correction. Ambiguous evidence blocks resolution. Company defaults and rule-only stock matches cannot substitute for explicit mapping. A conflicting company-wide setting or a competing stock rule blocks readiness. Older invoice generation keeps its existing fallback behavior and approved snapshots retain their frozen contents.

## 6. Stable stock master identity

The current master row must belong to the operational connection and Brand. Its positive UUID must match both the imported GUID and the mapping's recorded identity. Multiple spellings of the same GUID are treated as one identity, with multiple rows considered ambiguous. The check requires the master to have been seen within the latest completed run for the active workspace revision. A retained row omitted from the run is insufficient current evidence. The importer clears withdrawn material fields in managed generations. [Stock evidence](../../backend/apps/tally/stock_mapping.py)

## 7. Customer ledger readiness

Shares the Phase 5C verified association and accounting discrepancy helpers. Requires active customer and ledger status, an exact forward and reverse association, a uniquely identifiable ledger and group, customer classification, current ownership and validated GST facts. Accepts latest completed projection evidence or a later verified CREATE receipt tied to the current revision. Pending and review customers produce blockers in the internal check. Existing order placement and packing use their existing routes. [Customer synchronization verification](PHASE_5C_COMPLETE_CUSTOMER_SYNCHRONIZATION_REPORT.md)

## 8. Pre-invoice readiness input

`dispatch_accounting_readiness(context, order_id, selected_sets, freshness=...)` accepts the caller's authorized current context and a map of persisted order-item IDs to fully packed sets. It reloads the order in authorized scope and uses the existing line projection and invoice readiness logic with an in-memory invoice input. The result includes the current workspace identifiers, connection, ledger readiness, exact lines, grouped lines, allocations, totals, evidence and blockers. [Read-only service](../../backend/apps/tally/dispatch_readiness.py)

## 9. Pack, piece and unit handling

Uses the same `get_piece_count` used by dispatch and invoice creation. A partial dispatch of two `M,L,XL` sets is six pieces. Units must retain identical configured and imported symbols apart from case and surrounding whitespace and be recognizable as counts of pieces. Compound, weight, pack and unknown units require separate verified conversion support. This phase provides no conversion.

## 10. HSN and GST validation

Mapping HSN must match the imported 4-, 6- or 8-digit code. Current GST helpers validate supplier and customer registration, states and place of supply and resolve stock GST components for the invoice date. Imported contradictory rates are reported. The existing tax rule engine resolves applicable per-line ledgers when enabled. The legacy single-rate allocation must reconcile with each line, including independent GST components where available. Allocation cases the current engine cannot represent block readiness. Production tax treatment and rate decisions remain configurable.

## 11. Sales ledger and voucher type configuration

Explicitly selected current master IDs and names must agree with the imported Sales ledger and voucher type. Sales and tax ledger classification, voucher capability and numbering reuse the existing accounting checks. A customer ledger is ineligible as the Sales ledger. The existing test-company-only non-GST controls retain their scope.

## 12. Tally stock deduction authorization

Inventory accounting requires the current connection's explicit, risk-acknowledged authorization record. A saved boolean alone is insufficient for the new check. Accounting representation follows the existing accounting verification checks. Tally closing balance is ignored for physical readiness, including the synthetic negative balance. StockFlow inventory remains authoritative.

## 13. Invoice line grouping

| Pieces | Selling rate | Taxable amount |
| ---: | ---: | ---: |
| 30 | ₹330 | ₹9,900 |
| 15 | ₹350 | ₹5,250 |
| 5 | ₹370 | ₹1,850 |
| **50** | | **₹17,000** |

The fixture allocates ₹425 CGST and ₹425 SGST for ₹17,850 total. Independent grouping tests conserve quantity, base amount, discount and tax when accounting attributes differ. The order lines have no discount field. Existing invoice validation blocks discounts without supported allocation. [Synthetic evidence](examples/PHASE_6A_SYNTHETIC_CATEGORY_MAPPING_AND_GROUPING.json)

## 14. Offline and freshness policy options

The caller supplies positive maximum ages separately for company identity, successful master sync, customer ledger evidence, stock mapping and accounting setup. The latest read-only identity challenge for the current credential and revision can refresh the original binding evidence or block a contradictory observation. The stock check uses the older of mapping and master verification times. Accounting setup requires a verified configuration and the most recent exact configuration audit. The existing stock-list staleness flag remains a display warning and supplies no freshness limit to this service.

The synthetic test supplies 24 hours per evidence class. Alternatives for business review are independent maximum ages, a common approved window, or requiring a successful refresh before dispatch. Missing, stale, contradictory or unapproved evidence blocks. Connector status and heartbeat are informational. Current enrollment and authorization are mandatory. A completed run gives conservative local evidence based on the current revision, credential and observed row timestamps. The schema does not carry individual stock batch completeness receipts for every master.

## 15. Same-company restoration

The Phase 3 lifecycle retains the same dataset for the same company GUID and creates a fresh technical connection. Historical mapping rows and deduction authorizations remain attached to the retired connection. Restoration requires a current enrollment, fresh masters and explicit verification of a new mapping. No names, old technical IDs, GST assumptions or stock-effect permissions are carried forward. A missing, changed or incompatible master requires review. [Lifecycle design](PHASE_3_COMPANY_LIFECYCLE_DESIGN.md)

## 16. Readiness reason codes

| Finding | Representative code |
| --- | --- |
| Order, workspace or connection is outside current scope | `order_outside_workspace`, `workspace_changed`, `operational_connection_unavailable` |
| Connector lacks authority or company proof disagrees | `connector_enrollment_missing`, `connector_authorization_revoked`, `company_identity_mismatch` |
| Customer association, GUID or accounting issue | `customer_ledger_not_verified`, `customer_ledger_identity_ambiguous`, `customer_accounting_conflict` |
| Missing or conflicting mapping evidence | `category_mapping_missing`, `stock_mapping_unverified`, `stock_master_identity_ambiguous`, `invoice_shared_stock_conflict` |
| Invalid line or master accounting data | `invalid_dispatch_quantities`, `stock_master_hsn_invalid`, `stock_master_unit_incompatible`, `gst_allocation_mismatch` |
| Configuration or authorization needs review | `sales_ledger_unverified`, `voucher_type_unverified`, `tax_ledger_unverified`, `tally_stock_deduction_not_allowed` |
| Missing or outdated evidence | `verification_missing`, `verification_stale`, `verification_contradictory`, `verification_policy_unavailable` |

## 17. PostgreSQL integrity and concurrency

Competing creates on the same category serialize through the existing Brand lock and database uniqueness constraint. The second admin request receives a validation error. Readiness tests exercise workspace revision, edits to the mapping, customer ledger, stock master and accounting setup across independent sessions and a concurrent mapping in another Brand. An unlocked read can go stale. Phase 6B must re-read the full selection and all evidence in its mutation transaction under the Brand and order locks. Direct SQL and writers outside those services need separate privilege and fencing review. [Regression fixtures](../../backend/apps/tally/test_dispatch_readiness.py)

## 18. Client compatibility

The existing Flutter editor continues to select the category and imported master. It displays an existing stock sync staleness warning and indicates missing HSN or unit in the verifier. Retired mapping rows retain their status and stop offering edit/verify actions. Sales ledger and voucher selection still use the current accounting screen. The browser has no category-mapping client and the Windows connector payload is unchanged.

## 19. Files modified

- `backend/apps/tally/` includes `dispatch_readiness.py`, `stock_mapping.py`, `connection_lifecycle.py`, `customer_workflow.py`, `invoicing.py`, `serializers.py`, `services.py`, `views.py`, `test_dispatch_readiness.py` and `tests.py`.
- `backend/apps/customers/serializers.py` uses the shared verified association check.
- Flutter changes are in `mobile/lib/features/tally/tally_stock_master_configuration_screen.dart` and `mobile/test/tally_stock_master_config_test.dart`.
- Documentation changes include this report, the Phase 6 gap analysis, the synthetic JSON and refreshed Graphify artifacts.

## 20. Migration requirements

No Django schema migration. Existing mapping scope, uniqueness, verification fields and history retention are sufficient for the synthetic implementation.

## 21. Exact test commands and results

The disposable runners enforce the Phase 0 write holds, isolate database names and use an in-memory broker. The PostgreSQL server's data directory was verified before any test. Commands are grouped by working directory.

```powershell
# backend
$runner = Get-Content "$env:TEMP/stockflow-phase4a-current.txt"
$apps = "apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification".Split()
$env:STOCKFLOW_PHASE3D_ISOLATED_DIRECTORY = "$runner/db"
& "$runner/6a-release/test.ps1" -Postgres @apps --verbosity 1 --parallel 1
& "$runner/6a-sqlite/test.ps1" @apps --verbosity 1
& "$runner/6a-focus/test.ps1" -Postgres apps.tally.test_dispatch_readiness apps.tally.tests.StockMasterConfigurationTests apps.tally.tests.StockMasterBalanceMappingTests apps.tally.test_accounting_config_save apps.tally.test_stock_master_hsn apps.tally.test_gst apps.tally.test_accounting_safety apps.tally.test_invoice_flow apps.tally.test_approval apps.tally.test_ledger_readback apps.orders.tests.DispatchInvoiceGroupingTests --verbosity 1
& "$runner/6a-evidence/test.ps1" -Postgres apps.tally.test_dispatch_readiness --verbosity 2
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY = "$runner/db"
$env:STOCKFLOW_PHASE2C_REHEARSAL = "1"
& "$runner/history/test.ps1" -Postgres apps.business.test_initial_cutover --verbosity 1
Remove-Item Env:STOCKFLOW_PHASE2C_REHEARSAL
& "$runner/history/test.ps1" -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 1
& "$runner/6a-focus/makemigrations.ps1" -Postgres --check --dry-run
```

```powershell
# Repository root
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY = "0"
dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore --verbosity quiet
dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore --verbosity quiet
graphify update .
git diff --check
# mobile
flutter test --no-pub test/tally_stock_master_config_test.dart test/tally_accounting_screen_test.dart test/tally_imported_masters_test.dart test/tally_rule_configuration_screen_test.dart test/tally_ledger_sync_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/order_packing_test.dart test/order_status_packing_test.dart test/ordered_items_test.dart test/ordered_tab_availability_test.dart
# frontend
npm run test:run -- --maxWorkers=2 --testTimeout=25000
npx tsc --noEmit
```

| Suite | Discovered | Passed | Skipped |
| --- | ---: | ---: | ---: |
| Broad PostgreSQL | 881 | 855 | 26 |
| Focused PostgreSQL mapping, accounting and customer ledger | 210 | 210 | 0 |
| Final Phase 6A PostgreSQL readiness and grouping | 16 | 16 | 0 |
| Broad SQLite | 881 | 747 | 134 |
| Initial cutover acceptance | 15 | 15 | 0 |
| Historical and workspace acceptance | 43 | 43 | 0 |
| Windows connector | 248 | 247 | 1 |
| Selected Flutter | 44 | 44 | 0 |
| Browser Vitest | 80 | 80 | 0 |

The suites overlap. An initial four-worker PostgreSQL run stopped when a replacement Windows worker could not find its database clone. The reported broad PostgreSQL result uses a serial run. Windows desktop build, TypeScript, Django migration consistency, JSON conservation, Graphify rebuild and `git diff --check` passed. The live Tally test was skipped. Full Flutter tests and frontend lint were outside the executed matrix.

## 22. Remaining business decisions

Decide evidence age limits, required connectivity when fresh evidence is unavailable, supported Tally unit symbols and exceptional tax or discount treatments. Choose how to present stale or incomplete evidence to dispatch operators. Review the interpretation of a completed run and exact accounting audit as evidence before production use.

## 23. Remaining production blockers

Live read-only validation of company and master extraction, actual automatic numbering and Optional Sales stock behavior, production readiness policy approval, locked dispatch enforcement, operational drain and SQL privilege review are still required. The Phase 0 write holds remain in force. [Read-only identity verification plan](TALLY_COMPANY_IDENTITY_READONLY_VERIFICATION_PLAN.md)

## 24. Phase 6B prerequisites

Use the same function in the full and partial branches after authorization and packing checks and before any stock, order, invoice or event writes. Evaluate the exact packed selection under the transaction locks and carry compatible mapping and GST facts into downstream approval. Add endpoint-level negative tests for every affected mutation and define the operator response for unavailable policy or stale proof.

## 25. Acceptance checklist

- Reuses category and item configuration, tenant scope, two-way ledger checks, accounting validation and grouping.
- Exercises exact quantities, mapped identity, explicit stock-effect authorization, grouping and current evidence using disposable fixtures.
- Preserves existing physical stock, prior invoice evidence and standalone operation in the regression paths.
- Phase 6A earns a conditional pass for synthetic development. Phase 6B has a tested foundation for separately authorized development. Production execution and outbound Tally writes remain NO-GO.
