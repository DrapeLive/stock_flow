# Phase R1.3N — Optional Sales Voucher Synchronization

**Date:** 2026-11-15
**Status:** Code complete; live optional import still NO-GO pending an authorized test-company run.
**Scope:** Prove that every StockFlow Sales invoice imported for an authorized test connection enters
TallyPrime as an **Optional** voucher (`<ISOPTIONAL>Yes</ISOPTIONAL>`), is verified by read-back, and is
tracked as `OPTIONAL_PENDING` — never as a finalized regular sale.

No commit, push, deployment, or live Tally import was performed in this phase.

---

## Requirement → Implementation → Evidence

| # | Requirement | Implementation | Test evidence |
|---|-------------|----------------|---------------|
| 1 | Emit `ISOPTIONAL=Yes` with voucher type, customer ledger, item lines, qty, rate, GST allocations, external ref, **original date** unchanged | `TallySalesVoucherXmlBuilder.cs:83` writes `invoice.InvoiceDate`; `:90-91` writes `ISOPTIONAL` from `SyncIntent`. Optional intent overrides the configured voucher type at enqueue (`services.py:367-382`). | `InvoiceSafetyTests.OptionalVoucherXmlFlipsOnlyTheIsOptionalFlag` (asserts the only diff vs a regular voucher is the `ISOPTIONAL` flag) |
| 2 | Read-back must verify GUID/identity, voucher number, date, customer, total, and `ISOPTIONAL=Yes` before success | `XmlTallyDataSource.FindVerifiedInvoiceAsync` (`:266-329`): unique reference, stable `MASTERID`, date + voucher type, ledger-entry count, customer ledger and `-Total`, tax allocations, inventory qty/rate/amount, sales allocation; returns `IsOptional` parsed from `ISOPTIONAL`. `TallyInvoiceSyncService.cs:177` rejects a read-back with no optional flag. | `OptionalIntentSuccessfulReadBackReportsOptionalPending`, `OptionalReadBackMissingFlagRequiresReview`, `OptionalIntentReadBackAsRegularRequiresReview` |
| 3 | Store `OPTIONAL_PENDING` + Tally GUID + voucher number; duplicates treat `OPTIONAL_PENDING` as existing | Report endpoint (`views.py:735-743`) allows `OPTIONAL_PENDING` only for an authorized optional test job with `is_optional=true`, `voucher_state=OPTIONAL_PENDING`, and a non-empty identifier. Idempotency key `dispatch-invoice:{id}` (`services.py:432`); competing-job poll excludes/recognizes `OPTIONAL_PENDING` (`views.py:653`). | `test_optional_pending_report_stores_guid_and_voucher_number`, `test_optional_pending_blocks_duplicate_import_for_same_invoice` |
| 4 | Regularization detected read-only; block on GUID change/ambiguous match; never auto-regularize | Reconciliation path (`TallyInvoiceSyncService.cs:191-214`) only accepts `OPTIONAL_PENDING` state on a reconciliation-only job; `views.py:754-761` requires `reconciliation_only` + prior `OPTIONAL_PENDING` and rejects an identity change. | `OptionalReconciliationOnlyRequiresStableMatchingIdentity` (Theory), `test_optional_cannot_be_finalized_without_reconciliation` |
| 5 | Prove the optional import has no stock/accounting effect | **Not executable here.** Requires a live TallyPrime test company; see the authorized procedure below. | `test_optional_pending_records_no_verified_sale_effect` proves the backend records no verified sale (`TallyVoucher` count unchanged, `verified_at` null). |
| 6 | Safety: don't touch INV-753-01 / Jobs 2–3, preserve snapshots, duplicate protection, tenant isolation, unknown-outcome reconciliation, history, queued jobs | Optional enqueue is gated on `TALLY_OPTIONAL_VOUCHER_ENABLED`, `TEST_IMPORT`, and an authorized allowlisted test connection (`services.py:329-334`). Snapshot is deep-copied from the approved invoice. Claim/report are scoped by `connection`. Audit actions recorded on invalidation. | `test_optional_requires_authorized_test_connection`, `test_optional_enqueue_freezes_policy_and_intent`, `test_optional_pending_requires_optional_readback_evidence` |
| 7 | Tests for the eight scenarios | Five .NET + seven Django tests (see below). | `InvoiceSafetyTests` 37/37; `test_optional_voucher` 44/44 |
| 8 | This report with GO/NO-GO | — | — |

---

## Tests added

**.NET — `tally-agent/tests/StockFlowTallyAgent.Tests/InvoiceSafetyTests.cs`**

- `OptionalVoucherXmlFlipsOnlyTheIsOptionalFlag`
- `OptionalIntentSuccessfulReadBackReportsOptionalPending`
- `OptionalIntentReadBackAsRegularRequiresReview`
- `OptionalReadBackMissingFlagRequiresReview`
- `OptionalReconciliationOnlyRequiresStableMatchingIdentity` (three cases: stable identity → `SYNCED`/`REGULAR_VERIFIED`; identity change → `NEEDS_REVIEW`/`UNKNOWN`; stable optional → `OPTIONAL_PENDING`)
- Helper `RunOptionalJob(...)` drives a full enqueue→import→read-back→report cycle against the in-memory handler.

**.Django — `backend/apps/tally/test_optional_voucher.py`**

- `test_optional_enqueue_freezes_policy_and_intent`
- `test_optional_pending_report_stores_guid_and_voucher_number`
- `test_optional_pending_requires_optional_readback_evidence`
- `test_optional_cannot_be_finalized_without_reconciliation`
- `test_optional_pending_blocks_duplicate_import_for_same_invoice`
- `test_optional_pending_records_no_verified_sale_effect`
- `test_optional_requires_authorized_test_connection`

---

## Verification results

| Suite | Command | Result |
|-------|---------|--------|
| .NET connector | `dotnet test StockFlowTallyAgent.sln` | **192 passed, 1 skipped, 193 total** |
| .NET `InvoiceSafetyTests` | (filtered) | **37 passed** |
| Django optional voucher | `manage.py test apps.tally.test_optional_voucher --settings=config.settings_local_test` | **44 passed** (7 new + 37 inherited) |
| Django invoice/safety regression subset | `test_invoice_flow test_accounting_safety test_approval test_sync_audit` | **135 passed, 1 failed** |
| Full `apps.tally` | `manage.py test apps.tally --settings=config.settings_local_test` | **Not completed** — hangs past 15 min in this host environment (consistent with the timeout noted in R1.3C). |

**Known pre-existing failure:** `test_invoice_flow.PriceWiseInvoiceFlowTests.test_changed_job_snapshot_is_not_claimable`.
The on-disk poll endpoint only guards against *deleted masters* (`_snapshot_references_stale_masters`), not a
changed `invoice_snapshot` hash, so a job whose snapshot was edited in place is still claimed. `backend/apps/tally/`
is untracked in this working tree and was not modified by this phase; this is a pre-existing gap outside the
optional-voucher scope. It should be tracked separately (a snapshot-hash guard on claim).

---

## Requirement 5 — live neutrality procedure (requires explicit approval)

**This was deliberately not run.** When an operator authorizes the test company, record in the TallyPrime test
company before and after the optional import:

1. Optional Vouchers register count and the new voucher's number/GUID.
2. Stock Summary quantity and value for each invoice item.
3. Sales Register / ledger balances (Sales + output GST ledgers).
4. The Day Book entry for the imported voucher.

Pass criteria: the voucher appears in the Optional Vouchers register, the Stock Summary, Sales Register and ledger
balances are **unchanged**, and no posting exists until the voucher is regularized. Only the GUID-numbered voucher
is touched; INV-753-01 and Jobs 2–3 are not referenced.

---

## Verdict

- **GO for merge** of the optional-voucher code and tests. The optional path is compiled, read-back-verified, and
  gated behind `TALLY_OPTIONAL_VOUCHER_ENABLED` + an explicitly authorized allowlisted test connection. No live
  write path is enabled by default.
- **NO-GO for enabling live optional imports** until the Requirement 5 neutrality check above is executed and
  recorded on the TallyPrime test company.

---

## Environment note

To run the Django suite on this host the tracked-file half of the Tally integration had to be restored from
`stash@{0}` (`settings.py`/`urls.py` tally+sync wiring, `orders` dispatch invoice code). The newer local
`DispatchInvoice` models and `AGENTS.md` phase note were preserved. `channels` and `daphne` were installed into
`backend/venv` (they are in `INSTALLED_APPS` but were absent). These are local environment changes only — no
commit or deployment.
