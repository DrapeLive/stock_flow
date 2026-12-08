# Phase 0B regression stabilization

28 November 2026 · Local implementation

## 1. Executive summary

Phase 0B keeps Sales, Optional voucher, and customer ledger creation held in Django and the Windows connector. It separates historical read-back evidence from create attempts, repairs ledger validation reporting, and makes the write hold visible in Flutter and on the desktop. No approved invoice snapshots were converted or rewritten.

## 2. Initial test results

The dirty working tree was preserved. Re-running the Phase 0 inputs reproduced **661 passed, 22 assertions failed, 6 errors, and 14 skipped out of 703 Django tests** and **176 passed, 23 failed, and 1 skipped out of 200 connector tests**. The starting commit does not include all working-tree code that was present before Phase 0. An exact pre-Phase-0 baseline was unavailable and the failures below are attributed using reproduced results and current source. [Integration audit](TALLY_INTEGRATION_COMPLETE_AUDIT.md) · [Phase 0 report](PHASE_0_SECURITY_AND_TENANT_ISOLATION_REPORT.md)

## 3. Complete failure classification matrix

Django reproduced cases. Identifiers refer to the original failing tests, including renamed tests.

| Test file and method | Expected | Actual | Cause | Correction and source |
|---|---|---|---|---|
| [apps/tally/test_invoice_flow.py](../../backend/apps/tally/test_invoice_flow.py) test_claimed_invoice_accepts_connector_needs_review_report | Claim and report uncertain evidence | Null job dereferenced | Write hold | Claim read-back and require NEEDS_REVIEW without voucher identity. [Source](../../backend/apps/tally/views.py) |
| [apps/tally/test_invoice_flow.py](../../backend/apps/tally/test_invoice_flow.py) test_other_job_for_same_invoice_cannot_be_claimed_after_first_claim | Claim one job and block second | Null write claim dereferenced | Write hold | Claim first eligible read-back and prove competing job remains unclaimed. [Source](../../backend/apps/tally/views.py) |
| [apps/tally/test_optional_voucher.py](../../backend/apps/tally/test_optional_voucher.py) test_optional_pending_report_stores_guid_and_voucher_number | Store identity, number and nonfinal state | Null create claim dereferenced | Write hold | Use historical voucher read-back with the same evidence checks. [Source](../../backend/apps/tally/views.py) |
| [apps/tally/test_sync_audit.py](../../backend/apps/tally/test_sync_audit.py) test_api_key_connector_can_claim_and_report_invoice_job | Brand key claims and reports own job | Null write claim dereferenced | Write hold | Exercise authenticated read-back claim and scoped report. [Source](../../backend/apps/tally/views.py) |
| [apps/tally/test_sync_audit.py](../../backend/apps/tally/test_sync_audit.py) test_connector_failure_and_wrong_tenant | Foreign report denied and owned failure stored | Own fixture had no holder/expiry. expected raw provider error | Fixture and assertion | Use a valid active claim and assert sanitized failure and foreign denial. [Source](../../backend/apps/tally/views.py) |
| [apps/tally/test_sync_audit.py](../../backend/apps/tally/test_sync_audit.py) test_synced_cannot_be_reported_when_writes_are_disabled | Claim job and reject create result | Null job dereferenced | Write hold | Assert no new claim. model existing live legacy claim and deny create success without mutation. [Source](../../backend/apps/tally/views.py) |
| [apps/orders/tests.py](../../backend/apps/orders/tests.py) test_accept_empty_draft_rejected | Same-tenant admin reaches empty draft check | Brandless admin received 404 | Fixture | Give admin tenant membership and keep empty-order assertion. [Source](../../backend/apps/orders/views.py) |
| [apps/orders/tests.py](../../backend/apps/orders/tests.py) test_admin_can_create_order_for_legacy_agent_without_brand | Unattributed agent and customer accepted | 400 ownership denial | Outdated assertion | Require denial and independently cover owned legacy creation. [Source](../../backend/apps/orders/views.py) |
| [apps/orders/tests.py](../../backend/apps/orders/tests.py) test_admin_order_list_includes_legacy_order_without_company | Order without attribution listed | Order excluded | Outdated assertion | Require exclusion. separately cover identifiable legacy records. [Source](../../backend/apps/orders/views.py) |
| [apps/orders/tests.py](../../backend/apps/orders/tests.py) test_same_rate_incompatible_stock_masters_flag_one_price_group | One merged line with conflicting masters | Two lines | Outdated assertion | Require both master identities and verify monetary and quantity conservation. [Source](../../backend/apps/tally/invoicing.py) |
| [apps/orders/tests.py](../../backend/apps/orders/tests.py) test_agent_without_item_assignment_cannot_add_to_another_agents_edit | Same-tenant item assignment guard rejects edit | 404 before guard because requester had no tenant | Fixture | Use an owned agent and retain item authorization assertion. [Source](../../backend/apps/orders/views.py) |
| [apps/orders/tests.py](../../backend/apps/orders/tests.py) test_agent_cannot_start_edit_another_agents_order | Same-tenant non-owner receives 403 | 404 because order agent was unowned | Fixture | Use a same-tenant agent and keep 403 and unchanged order. [Source](../../backend/apps/orders/views.py) |
| [apps/tally/test_invoice_flow.py](../../backend/apps/tally/test_invoice_flow.py) test_claim_owner_and_duplicate_report_delivery | Only owner reports and duplicate is idempotent | Write job had no valid claimant | Write hold | Use authorized read-back and preserve claimant, replay and one-audit assertions. [Source](../../backend/apps/tally/views.py) |
| [apps/tally/test_optional_voucher.py](../../backend/apps/tally/test_optional_voucher.py) test_optional_cannot_be_finalized_without_reconciliation | Live write claim cannot finalize as regular | Unclaimed fixture never reached specific policy | Fixture under hold | Assert no new claim and use a synthetic existing claim to verify no finalization. [Source](../../backend/apps/tally/views.py) |
| [apps/tally/test_optional_voucher.py](../../backend/apps/tally/test_optional_voucher.py) test_optional_pending_blocks_duplicate_import_for_same_invoice | Optional result followed by no duplicate | No active write claim | Write hold | Attest an existing Optional voucher and require exactly one retained job. [Source](../../backend/apps/tally/views.py) |
| [apps/tally/test_optional_voucher.py](../../backend/apps/tally/test_optional_voucher.py) test_optional_pending_records_no_verified_sale_effect | Optional result has no verified sale | No active write claim | Write hold | Attest Optional read-back and assert no sale or verified state. [Source](../../backend/apps/tally/views.py) |
| [apps/tally/test_optional_voucher.py](../../backend/apps/tally/test_optional_voucher.py) test_optional_pending_requires_optional_readback_evidence | Invalid optional flag, state and identity rejected | No active claim before evidence checks | Fixture under hold | Use active read-back and retain malformed evidence variants. [Source](../../backend/apps/tally/views.py) |
| [apps/tally/test_sync_audit.py](../../backend/apps/tally/test_sync_audit.py) test_connector_report_400_on_malformed_inputs | Malformed report rejected | Rejected before payload validation due to absent write claim | Fixture under hold | Use authorized read-back and exercise status and identity payload checks. [Source](../../backend/apps/tally/views.py) |
| [apps/tally/test_sync_audit.py](../../backend/apps/tally/test_sync_audit.py) test_invoice_report_needs_review_without_voucher_number | Uncertain report records NEEDS_REVIEW | No active claim | Write hold | Use read-back and preserve uncertain result without a number. [Source](../../backend/apps/tally/views.py) |
| [apps/tally/test_sync_audit.py](../../backend/apps/tally/test_sync_audit.py) test_invoice_report_requires_verified_readback_and_rejects_duplicates | Verify evidence and permit safe replay | Write job never claimed | Write hold | Run evidence and replay assertions on read-back. [Source](../../backend/apps/tally/views.py) |
| [apps/tally/test_sync_audit.py](../../backend/apps/tally/test_sync_audit.py) test_poll_returns_none_when_snapshot_is_stale | Polling invalidates stale write snapshot | Queued job held | Outdated assertion | Verify no claim or attempt and retain direct master-staleness predicate tests. [Source](../../backend/apps/tally/views.py) |
| [apps/tally/tests.py](../../backend/apps/tally/tests.py) test_assignment_allows_unowned_agent | Brandless agent assignable | Agent hidden and assignment denied | Outdated assertion | Require no assignment row and retain nested valid coverage. [Source](../../backend/apps/tally/views.py) |
| [apps/tally/tests.py](../../backend/apps/tally/tests.py) test_production_connection_cannot_be_test_import_target | 404 during lookup | 400 explicit hold before target lookup | Write hold | Check fail-closed rejection with the test flag enabled. [Source](../../backend/apps/tally/views.py) |
| [apps/tally/tests.py](../../backend/apps/tally/tests.py) test_test_import_is_disabled_by_default | 400 disabled text | 400 hold text | Outdated assertion | Require the hold reason. [Source](../../backend/apps/tally/views.py) |
| [apps/tally/tests.py](../../backend/apps/tally/tests.py) test_claim_requires_approval_and_report_enforces_readback_gate | Approved ledger validates while write rejected | Old error text first. 500 exposed when validating | Assertion and genuine regression | Assert hold and repair undefined audit identifier so validation-only commits. [Source](../../backend/apps/tally/views.py) |
| [apps/tally/tests.py](../../backend/apps/tally/tests.py) test_ledger_test_import_disabled_by_default | 400 disabled message | 400 explicit hold | Outdated assertion | Assert hold message. [Source](../../backend/apps/tally/views.py) |
| [apps/tally/tests.py](../../backend/apps/tally/tests.py) test_malformed_and_duplicate_reports_are_rejected | Malformed and duplicate rejected and valid result succeeds | SYNCED rejected. valid validation raised audit error | Write hold and genuine regression | Accept exactly one validation-only result, reject duplicate and fix audit identifier. [Source](../../backend/apps/tally/views.py) |
| [apps/tally/tests.py](../../backend/apps/tally/tests.py) test_synced_report_links_verified_ledger | Create report links ledger | SYNCED result rejected by hold | Write hold | Assert no link on rejected create and verify manual authorized read-back linkage. [Source](../../backend/apps/tally/views.py) |

Windows reproduced cases. Parameter variants are recorded separately.

| Test file and case | Expected | Actual | Cause | Correction and source |
|---|---|---|---|---|
| [UnitTest1.cs](../../tally-agent/tests/StockFlowTallyAgent.Tests/UnitTest1.cs) WritesInvoiceToTallyAndReportsVoucherIdentifier | SYNCED with identifier and number after create | VALIDATION_ONLY before write transport | Write hold | Return a prior synthetic voucher and verify identity and zero create requests. [Source](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyInvoiceSyncService.cs) |
| [InvoiceSafetyTests.cs](../../tally-agent/tests/StockFlowTallyAgent.Tests/InvoiceSafetyTests.cs) OptionalReadBackMissingFlagRequiresReview | NEEDS_REVIEW for incomplete or inconsistent evidence | VALIDATION_ONLY before write transport | Write hold | Use existing evidence in reconciliation-only mode and verify review and zero imports. [Source](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyInvoiceSyncService.cs) |
| [InvoiceSafetyTests.cs](../../tally-agent/tests/StockFlowTallyAgent.Tests/InvoiceSafetyTests.cs) ImportRequiresMatchingReadbackAndNeverBlindlyRecreates(exists: True, omitReadback: False, wrongTotal: False, lostResponse: False, expected: "SYNCED", writes: 0) | SYNCED and 0 imports | VALIDATION_ONLY before write transport | Write hold | Verify present, missing or mismatched voucher by reconciliation only, with zero imports. [Source](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyInvoiceSyncService.cs) |
| [InvoiceSafetyTests.cs](../../tally-agent/tests/StockFlowTallyAgent.Tests/InvoiceSafetyTests.cs) ImportRequiresMatchingReadbackAndNeverBlindlyRecreates(exists: False, omitReadback: False, wrongTotal: False, lostResponse: True, expected: "NEEDS_REVIEW", writes: 1) | NEEDS_REVIEW and 1 imports | VALIDATION_ONLY before write transport | Write hold | Verify present, missing or mismatched voucher by reconciliation only, with zero imports. [Source](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyInvoiceSyncService.cs) |
| [InvoiceSafetyTests.cs](../../tally-agent/tests/StockFlowTallyAgent.Tests/InvoiceSafetyTests.cs) ImportRequiresMatchingReadbackAndNeverBlindlyRecreates(exists: False, omitReadback: False, wrongTotal: False, lostResponse: False, expected: "SYNCED", writes: 1) | SYNCED and 1 imports | VALIDATION_ONLY before write transport | Write hold | Verify present, missing or mismatched voucher by reconciliation only, with zero imports. [Source](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyInvoiceSyncService.cs) |
| [InvoiceSafetyTests.cs](../../tally-agent/tests/StockFlowTallyAgent.Tests/InvoiceSafetyTests.cs) ImportRequiresMatchingReadbackAndNeverBlindlyRecreates(exists: False, omitReadback: True, wrongTotal: False, lostResponse: False, expected: "NEEDS_REVIEW", writes: 1) | NEEDS_REVIEW and 1 imports | VALIDATION_ONLY before write transport | Write hold | Verify present, missing or mismatched voucher by reconciliation only, with zero imports. [Source](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyInvoiceSyncService.cs) |
| [InvoiceSafetyTests.cs](../../tally-agent/tests/StockFlowTallyAgent.Tests/InvoiceSafetyTests.cs) ImportRequiresMatchingReadbackAndNeverBlindlyRecreates(exists: True, omitReadback: False, wrongTotal: True, lostResponse: False, expected: "NEEDS_REVIEW", writes: 0) | NEEDS_REVIEW and 0 imports | VALIDATION_ONLY before write transport | Write hold | Verify present, missing or mismatched voucher by reconciliation only, with zero imports. [Source](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyInvoiceSyncService.cs) |
| [InvoiceSafetyTests.cs](../../tally-agent/tests/StockFlowTallyAgent.Tests/InvoiceSafetyTests.cs) MissingTallyVoucherNumberReadBackRequiresReview | NEEDS_REVIEW for incomplete or inconsistent evidence | VALIDATION_ONLY before write transport | Write hold | Use existing evidence in reconciliation-only mode and verify review and zero imports. [Source](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyInvoiceSyncService.cs) |
| [InvoiceSafetyTests.cs](../../tally-agent/tests/StockFlowTallyAgent.Tests/InvoiceSafetyTests.cs) MalformedOrTimedOutImportIsNeverRetriedBlindly(mode: "garbage") | One import then NEEDS_REVIEW with no retry | VALIDATION_ONLY before write transport | Write hold | Inject synthetic read-back failures and require NEEDS_REVIEW and zero imports. [Source](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyInvoiceSyncService.cs) |
| [InvoiceSafetyTests.cs](../../tally-agent/tests/StockFlowTallyAgent.Tests/InvoiceSafetyTests.cs) MalformedOrTimedOutImportIsNeverRetriedBlindly(mode: "timeout") | One import then NEEDS_REVIEW with no retry | VALIDATION_ONLY before write transport | Write hold | Inject synthetic read-back failures and require NEEDS_REVIEW and zero imports. [Source](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyInvoiceSyncService.cs) |
| [InvoiceSafetyTests.cs](../../tally-agent/tests/StockFlowTallyAgent.Tests/InvoiceSafetyTests.cs) MalformedOrTimedOutImportIsNeverRetriedBlindly(mode: "http-503") | One import then NEEDS_REVIEW with no retry | VALIDATION_ONLY before write transport | Write hold | Inject synthetic read-back failures and require NEEDS_REVIEW and zero imports. [Source](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyInvoiceSyncService.cs) |
| [InvoiceSafetyTests.cs](../../tally-agent/tests/StockFlowTallyAgent.Tests/InvoiceSafetyTests.cs) MalformedOrTimedOutImportIsNeverRetriedBlindly(mode: "no-created") | One import then NEEDS_REVIEW with no retry | VALIDATION_ONLY before write transport | Write hold | Inject synthetic read-back failures and require NEEDS_REVIEW and zero imports. [Source](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyInvoiceSyncService.cs) |
| [InvoiceSafetyTests.cs](../../tally-agent/tests/StockFlowTallyAgent.Tests/InvoiceSafetyTests.cs) OptionalIntentReadBackAsRegularRequiresReview | NEEDS_REVIEW for incomplete or inconsistent evidence | VALIDATION_ONLY before write transport | Write hold | Use existing evidence in reconciliation-only mode and verify review and zero imports. [Source](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyInvoiceSyncService.cs) |
| [InvoiceSafetyTests.cs](../../tally-agent/tests/StockFlowTallyAgent.Tests/InvoiceSafetyTests.cs) OptionalIntentSuccessfulReadBackReportsOptionalPending | Verified OPTIONAL_PENDING with known number | VALIDATION_ONLY before write transport | Write hold | Read an existing Optional voucher and assert state and number, without creation. [Source](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyInvoiceSyncService.cs) |
| [LedgerSafetyTests.cs](../../tally-agent/tests/StockFlowTallyAgent.Tests/LedgerSafetyTests.cs) ImportRequiresMatchingReadbackAndNeverBlindlyRecreates(exists: False, omitReadback: False, wrongGroup: False, lostResponse: True, expected: "NEEDS_REVIEW", writes: 1) | NEEDS_REVIEW and 1 imports | VALIDATION_ONLY before write transport | Write hold | Verify ledger identity/group or missing evidence through read-back with zero imports. [Source](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyLedgerSyncService.cs) |
| [LedgerSafetyTests.cs](../../tally-agent/tests/StockFlowTallyAgent.Tests/LedgerSafetyTests.cs) ImportRequiresMatchingReadbackAndNeverBlindlyRecreates(exists: True, omitReadback: True, wrongGroup: False, lostResponse: False, expected: "NEEDS_REVIEW", writes: 1) | NEEDS_REVIEW and 1 imports | VALIDATION_ONLY before write transport | Write hold | Verify ledger identity/group or missing evidence through read-back with zero imports. [Source](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyLedgerSyncService.cs) |
| [LedgerSafetyTests.cs](../../tally-agent/tests/StockFlowTallyAgent.Tests/LedgerSafetyTests.cs) ImportRequiresMatchingReadbackAndNeverBlindlyRecreates(exists: True, omitReadback: False, wrongGroup: False, lostResponse: False, expected: "SYNCED", writes: 0) | SYNCED and 0 imports | VALIDATION_ONLY before write transport | Write hold | Verify ledger identity/group or missing evidence through read-back with zero imports. [Source](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyLedgerSyncService.cs) |
| [LedgerSafetyTests.cs](../../tally-agent/tests/StockFlowTallyAgent.Tests/LedgerSafetyTests.cs) ImportRequiresMatchingReadbackAndNeverBlindlyRecreates(exists: True, omitReadback: False, wrongGroup: True, lostResponse: False, expected: "NEEDS_REVIEW", writes: 0) | NEEDS_REVIEW and 0 imports | VALIDATION_ONLY before write transport | Write hold | Verify ledger identity/group or missing evidence through read-back with zero imports. [Source](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyLedgerSyncService.cs) |
| [LedgerSafetyTests.cs](../../tally-agent/tests/StockFlowTallyAgent.Tests/LedgerSafetyTests.cs) ImportRequiresMatchingReadbackAndNeverBlindlyRecreates(exists: False, omitReadback: False, wrongGroup: False, lostResponse: False, expected: "SYNCED", writes: 1) | SYNCED and 1 imports | VALIDATION_ONLY before write transport | Write hold | Verify ledger identity/group or missing evidence through read-back with zero imports. [Source](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyLedgerSyncService.cs) |
| [LedgerSafetyTests.cs](../../tally-agent/tests/StockFlowTallyAgent.Tests/LedgerSafetyTests.cs) MalformedOrTimedOutImportIsNeverRetriedBlindly(mode: "timeout") | One import then NEEDS_REVIEW with no retry | VALIDATION_ONLY before write transport | Write hold | Require zero initial or retry imports even with old write flags. [Source](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyLedgerSyncService.cs) |
| [LedgerSafetyTests.cs](../../tally-agent/tests/StockFlowTallyAgent.Tests/LedgerSafetyTests.cs) MalformedOrTimedOutImportIsNeverRetriedBlindly(mode: "garbage") | One import then NEEDS_REVIEW with no retry | VALIDATION_ONLY before write transport | Write hold | Require zero initial or retry imports even with old write flags. [Source](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyLedgerSyncService.cs) |
| [LedgerSafetyTests.cs](../../tally-agent/tests/StockFlowTallyAgent.Tests/LedgerSafetyTests.cs) MalformedOrTimedOutImportIsNeverRetriedBlindly(mode: "no-created") | One import then NEEDS_REVIEW with no retry | VALIDATION_ONLY before write transport | Write hold | Require zero initial or retry imports even with old write flags. [Source](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyLedgerSyncService.cs) |
| [LedgerSafetyTests.cs](../../tally-agent/tests/StockFlowTallyAgent.Tests/LedgerSafetyTests.cs) MalformedOrTimedOutImportIsNeverRetriedBlindly(mode: "http-503") | One import then NEEDS_REVIEW with no retry | VALIDATION_ONLY before write transport | Write hold | Require zero initial or retry imports even with old write flags. [Source](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyLedgerSyncService.cs) |

## 4. Genuine regressions discovered

- The ledger result handler referenced an undefined identifier during audit creation, rolling back valid validation-only results. This remained after decoupling legacy create assertions from the supported path. The event now references the stored ledger identifier. [Ledger report](../../backend/apps/tally/views.py)
- The job detail serializer could replace a newer claim with a timeout based on an older result. The timeout update now matches the observed lease expiration. An old invoice or ledger report cannot finish a newer attempt. [Detail serializer](../../backend/apps/orders/serializers.py) · [Claim attempt check](../../backend/apps/tally/views.py)
- A master job could be reclaimed under the same ID and associated with any recent completed run. Expired requests now close, and completion requires the exact run bound when that request started. [Sync start and report](../../backend/apps/tally/views.py)
- The legacy service linked new runs to every claimed request on the connection and could return an existing run when another tenant supplied its ID. The service now leaves request binding to the authenticated start transaction and rejects foreign ID reuse without returning the run. [Sync service](../../backend/apps/tally/services.py#L2006)
- Dispatch detail advertised invoice write capability from environment flags even though the API held those writes. Invoice reconciliation in the Flutter list also sent a manual match result instead of requesting authorized read-back. Both paths now reflect the server contract. [Dispatch serializer](../../backend/apps/orders/serializers.py) · [Flutter invoice screen](../../mobile/lib/features/tally/tally_invoice_sync_screen.dart)
- Invoice grouping already separated different Tally stock identities. The old one-line assertion was inaccurate. The key now also separates incompatible GST or discount treatment, stock names and explicit accounting or tax allocation data. [Grouping](../../backend/apps/tally/invoicing.py)

## 5. Implementation fixes

- Invoice and ledger reports check the current claim attempt while holding the job lock. The connector captures the attempt per job and sends it in a request-local header.
- Master sync start binds a claimed request to a newly created run in one database transaction. Standalone export still works without a request ID. An unbound or unfinished run cannot complete the request.
- Ledger validation reports retain sterile status metadata and commit their state and audit together. Historical ledger linking remains available through the authorized reconciliation path, without invoking a write transport.
- Invoice and ledger list responses expose the hold even when there are zero jobs. The invoice detail response also reports the hold regardless of global write flags.

## 6. Test changes and justification

The previous write-success tests now exercise read-back of a known simulated pre-existing voucher or ledger, negative and conflicting evidence, or blocked transport with permissive legacy flags. No test bypass was added. Direct creation endpoints and all connector import HTTP calls remain denied. Same-tenant fixtures now reach the intended order-edit and packing rules. Fixtures with unmatched ownership instead assert denial. The legacy HTTP report tests now demonstrate sanitized diagnostic storage.

## 7. Preserved invoice and ledger test coverage

Pure XML builders still cover quantity, rates, independent Sales lines, GST, voucher references and numbering, Optional intent, ledger shape and invalid input. The amended tests cover legitimate and malformed readback, wrong amounts and parties, Optional status and voucher identity, ambiguous and missing evidence, duplicate report behavior, and held transport. The grouping tests verify supported master identity, comparable rate and quantity, gross and taxable amounts, tax, and invoice total. No actual import outcome was simulated by enabling a write.

## 8. Customer ownership verification

Tests cover direct ownership with no agent, legacy ownership from a same-tenant agent, refusal of unowned or conflicting rows, and valid and cross-tenant forward ledger links. Existing tests exercise nested group assignment, order and invoice access, standalone customers, and packing. A new fixture confirms that an admin may create an order for a customer of one agent and assign it to a different agent in the same tenant. Financial filtering cannot return values for a foreign connection.

Later commercial dataset work should classify ambiguous records from verified tenant and accounting evidence, preserve stable customer/order identifiers and old ledger links, and require review before attributing conflicting ownership. Phase 0B did not backfill or modify historical data.

## 9. Connector authorization and stale-report verification

Existing tenant, credential and connection checks still apply before state changes. On a renewed invoice or ledger job, the active attempt is required, so an omitted or old attempt cannot update the newer claim. A superseded master request remains closed under its old ID. The master report cannot choose a new run in the request body. Tests include wrong-company access, expired claims, stale and duplicate reports, revoked credentials, exact run binding and concurrent PostgreSQL reconciliation. [Security tests](../../backend/apps/tally/test_phase0_security.py) · [Sync tests](../../backend/apps/tally/test_sync_audit.py)

## 10. Credential and logging verification

Windows tests use synthetic legacy settings and disposable SQLite databases. They check the same Windows user can read migrated credentials, partial persistence rolls back, invalid stored protection does not erase the legacy record, and overlapping settings operations do not mix generations. Mock HTTP asserts request-local credentials, targeted claim attempt, rejection of unsafe origins before send, and no follow-up to a redirect response. Runtime HTTP handlers disable automatic redirects. Review of backend, worker and connector diagnostics used source and synthetic fixtures. Displayed connector logs suppress raw historical text on read, and the dashboard no longer echoes its ODBC configuration string.

## 11. UI compatibility changes

Flutter invoice screens disable creation, test import and write retry when the server reports a hold. Historical jobs, validation and authorized read-back stay accessible. Ledger validation is explicitly labeled. The desktop dashboard explains the hold and retains its data sync action. Flutter fixtures cover the empty invoice list and the ledger hold banner.

## 12. Files modified

| Area | Files |
|---|---|
| Django source | [Order serializers](../../backend/apps/orders/serializers.py), [Tally views](../../backend/apps/tally/views.py), [Tally serializers](../../backend/apps/tally/serializers.py), [Tally services](../../backend/apps/tally/services.py), [invoice grouping](../../backend/apps/tally/invoicing.py) |
| Django tests | [Order tests](../../backend/apps/orders/tests.py), [Tally common tests](../../backend/apps/tally/tests.py), [invoice flow](../../backend/apps/tally/test_invoice_flow.py), [Optional vouchers](../../backend/apps/tally/test_optional_voucher.py), [sync audit](../../backend/apps/tally/test_sync_audit.py), [Phase 0 security](../../backend/apps/tally/test_phase0_security.py) |
| Connector source | [Settings DTO](../../tally-agent/src/StockFlowTallyAgent.Core/Models/ConnectionSettings.cs), [client interfaces](../../tally-agent/src/StockFlowTallyAgent.Core/Interfaces/ITallySyncClient.cs), [backend client](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Http/TallyBackendClient.cs), [SQLite repository](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Data/SqliteSettingsRepository.cs), [invoice sync](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyInvoiceSyncService.cs), [ledger sync](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallyLedgerSyncService.cs), [master sync](../../tally-agent/src/StockFlowTallyAgent.Infrastructure/Sync/TallySyncService.cs), [desktop window](../../tally-agent/src/StockFlowTallyAgent.Desktop/MainWindow.xaml.cs), [dashboard markup](../../tally-agent/src/StockFlowTallyAgent.Desktop/Views/DashboardView.xaml), [dashboard code](../../tally-agent/src/StockFlowTallyAgent.Desktop/Views/DashboardView.xaml.cs) |
| Connector tests | [Invoice safety](../../tally-agent/tests/StockFlowTallyAgent.Tests/InvoiceSafetyTests.cs), [ledger safety](../../tally-agent/tests/StockFlowTallyAgent.Tests/LedgerSafetyTests.cs), [sync fixtures](../../tally-agent/tests/StockFlowTallyAgent.Tests/UnitTest1.cs), [security fixtures](../../tally-agent/tests/StockFlowTallyAgent.Tests/PhaseZeroSecurityTests.cs) |
| Flutter | [Invoice list](../../mobile/lib/features/tally/tally_invoice_sync_screen.dart), [ledger list](../../mobile/lib/features/tally/tally_ledger_sync_screen.dart), [dispatch review](../../mobile/lib/features/orders/dispatch_invoice_review_screen.dart), [invoice widget fixtures](../../mobile/test/tally_invoice_status_test.dart), [ledger widget fixtures](../../mobile/test/tally_ledger_sync_test.dart) |
| Documentation and graph | This report and the regenerated code graph in `graphify-out/`. |

## 13. Database and protocol changes

There is no schema or business-data migration. The protocol changes reuse the existing job attempt count and existing request-to-run relationship. The connector sends `X-Tally-Claim-Attempt` on invoice and ledger reports and `sync_request_id` when starting a claimed master request. Legacy connectors can report first-attempt invoice or ledger claims, but cannot report a later attempt without an attempt header. Legacy master sync can still run independently. An older connector cannot close an admin master request as completed without the new binding. Any later rollout must update both ends together and account for in-flight claims.

## 14. Exact test commands

The isolated Phase 0 wrapper was reused from the OS temp directory. It invokes `./.venv/Scripts/python.exe manage.py test --settings=phase0_isolated_settings --noinput`. SQLite runs use in-memory storage. PostgreSQL runs use actual migrations in a disposable PostgreSQL 18 cluster bound to loopback on an allocated port. Its data directory was verified using a local query before Django ran. The wrapper redirects mail, channels, Celery and media to isolated stores and disables live Tally access.

```powershell
# From backend/
$p = Join-Path ([IO.Path]::GetTempPath()) 'stockflow-phase0-8fae20'
& (Join-Path $p 'test.ps1') apps.customers apps.agents apps.items apps.orders apps.tally apps.sync --verbosity=2
& (Join-Path $p 'test.ps1') -Postgres apps.customers apps.agents apps.items apps.orders apps.tally apps.sync --verbosity=2
& (Join-Path $p 'test.ps1') -Postgres apps.tally.test_phase0_security apps.tally.test_finalize_postgres apps.tally.test_invoice_http_postgres

# From repository root
$env:STOCKFLOW_RUN_LOCAL_TALLY_READONLY = '0'
dotnet test tally-agent/tests/StockFlowTallyAgent.Tests/StockFlowTallyAgent.Tests.csproj --no-restore --verbosity normal
dotnet build tally-agent/src/StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj --no-restore --verbosity quiet
graphify update .

# From mobile/
flutter test --no-pub test/tally_sync_control_test.dart test/tally_customer_administration_test.dart test/dispatch_invoice_review_test.dart test/tally_invoice_status_test.dart test/tally_ledger_sync_test.dart
```

## 15. Final Django results

Broad SQLite moved from 661 passed, 22 failed assertions, 6 errors and 14 skipped out of 703 to **694 passed, 0 failed, 0 errors and 14 skipped out of 708**. The focused customer, agent, packing, dispatch and customer publication cases previously reported as 66 passing were covered by the broad run.

## 16. Final PostgreSQL results

The full relevant PostgreSQL 18 suite with actual migrations passed **708 tests**, with 0 failures and 0 skips. It executed all 14 tests skipped by SQLite. The initial Phase 0 report recorded 21 passing tests for the narrower PostgreSQL suite.

The separate focused PostgreSQL command passed **24 tests**, with 0 failures and 0 skips. It covers SQL row locks, concurrent reconciliation and report handling, rollback after audit failure, expired claims, and correct treatment of uncertain outcomes. The disposable PostgreSQL server was stopped after the tests.

## 17. Final Windows connector results

The complete suite moved from 176 passed, 23 failed and 1 skipped out of 200 to **206 passed, 0 failed and 1 skipped out of 207**. The Windows desktop build succeeded with 0 errors and 0 warnings. The full run includes the original seven focused security cases and the new credential, endpoint and claim coverage.

## 18. Final Flutter results

The targeted suite expanded from 14 to **17 passing** tests, with 0 failures and 0 skips. It covers the invoice write hold for an empty job list, ledger validation messaging and the existing reconciliation flow.

## 19. Remaining skipped tests and reasons

SQLite cannot verify PostgreSQL row locking. The PostgreSQL suites exercise each replacement below.

- Finalize and fail lifecycle — `test_fail_after_completion_does_not_downgrade_run_or_connection`, `test_fail_endpoint_executes_without_lock_error`, `test_failed_run_cannot_be_completed_later`, `test_finalize_endpoint_executes_without_lock_error`, `test_finalize_of_superseded_run_returns_success`, `test_finalize_with_missing_snapshot_returns_conflict_not_500`, `test_finalize_without_any_outstanding_lines`, `test_postgres_rejects_locking_nullable_join_side`, `test_repeated_finalize_is_idempotent_on_postgres`, `test_concurrent_finalize_and_fail_leave_consistent_state`, `test_concurrent_finalize_serializes_without_corruption`. [PostgreSQL finalize tests](../../backend/apps/tally/test_finalize_postgres.py)
- Connector HTTP — `test_claimed_state_failure_report_over_http` and `test_simultaneous_claims_and_unknown_outcome_block_second_job`. [PostgreSQL HTTP tests](../../backend/apps/tally/test_invoice_http_postgres.py)
- Invoice read-back — `test_reconcile_serializes_concurrent_requests_and_reports_are_safe`. [Phase 0 security tests](../../backend/apps/tally/test_phase0_security.py)
- Windows connector — The opt-in live local Tally read-only export test was disabled to satisfy isolation. Fixture tests cover XML parsing and export responses. Actual Tally connectivity remains unverified. [Export test](../../tally-agent/tests/StockFlowTallyAgent.Tests/StockMasterImportTests.cs)

## 20. Remaining security risks

Credential revocation protects new authenticated requests. An in-flight exchange authenticated before revocation can still complete within its allowed request. A Brand credential intentionally spans that Brand's authorized connections. Reconciliation accepts connector attestations and there is no independent backend connection to Tally. Legacy ambiguous ownership needs authorized attribution. Actual edge logging and production credential stores were not inspected. Any future operation that permits creation still needs reliable business idempotency, deployed version enforcement and verified Tally capabilities.

## 21. Phase 0 acceptance checklist

- [x] Customer, order and financial routes deny cross-tenant access in the tested contract.
- [x] Unauthorized bulk import and cross-tenant assignments are denied.
- [x] Connector claim, report, revocation, generation and exact run binding checks pass.
- [x] Regular, Optional and ledger creation remain held with approved snapshots intact.
- [x] PostgreSQL transaction and reconciliation tests pass.
- [x] Windows credential migration, rollback, concurrent settings and request isolation checks pass.
- [x] Standalone customer, agent, inventory, order, packing, dispatch and invoice regressions pass.
- [x] Broad regressions pass on both supported test database paths and in the connector.
- [x] Rollout compatibility and future work are documented.

## 22. Phase 1 readiness

**Phase 0B acceptance is PASS. Phase 1 readiness is GO for a separately authorized development phase.** Keep the current write hold in effect. Working-tree verification does not authorize installations, deployment or any Tally write. Coordinate connector and backend rollout for the new report protocol when deployment is separately approved.

No production access, deployment, production migration, actual Tally write, business-record change, commit or push occurred. Phase 1 implementation did not start.
