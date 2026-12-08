# Phase 7 optional Sales synchronization gap analysis

## Scope

Phase 7A implements synthetic Optional Sales approval and held job preparation. Phase 7B adds isolated mocked execution, correlated readback and durable recovery. Phase 7C verifies accountant-performed regularization through isolated read-only observation. The Phase 0 write holds remain active. [Phase 7A report](PHASE_7A_OPTIONAL_SALES_APPROVAL_AND_JOB_PREPARATION_REPORT.md) · [Phase 7B report](PHASE_7B_OPTIONAL_SALES_EXECUTION_AND_VERIFIED_READBACK_REPORT.md) · [Phase 7C report](PHASE_7C_OPTIONAL_REGULARIZATION_AND_COMPLETE_INVOICE_SYNC_REPORT.md)

## Foundation carried forward

Phase 6C established the required pre-outbound chain: strict workspace-scoped category/item mapping, verified stock master identity/HSN/unit/GST, customer ledger evidence, accounting config and Sales ledger/voucher checks, exact packed-set projection, full/partial dispatch enforcement, and frozen dispatch/approval evidence. Outbound job creation, invoice sync, connector reporting, read-only verification and browser/mobile status presentation already exist and were exercised by regression tests.

## Source-supported Phase 7 requirements

- StockFlow sends Sales invoices only. Receipts, Payments, Purchases, Journals, voucher deletion and automatic regularization are out of scope.
- The first outbound voucher type is initially Optional Sales. Manual and automatic modes must share the same authorization and readiness chain; no weaker path is acceptable.
- Tally generates the voucher number. StockFlow must not invent or reserve one.
- IRN/e-invoice handling is not present or supported by this design.
- An accountant regularizes the Optional voucher in Tally. The StockFlow connector observes the result through verified read-only synchronization.
- StockFlow must not automatically regularize, retry unknown outcomes, or resubmit historical invoices.
- StockFlow owns physical inventory and selling rates. Tally stock effects require separate explicit authorization and evidence.
- Live Optional voucher stock-effect behavior requires separate verification before any production decision.

## Implemented in Phase 7A

- Managed invoice approval requires complete dispatch-time evidence and rechecks current accounting and freshness. Incomplete historical evidence remains held.
- Optional status is separate from the selected Sales voucher type. Brand, dataset, connection, workspace revision, ledger/master facts, exact lines and tax allocations are tied to the approval digest.
- Manual and automatic approval share the same checks. The independent import policy controls local preparation only. The exact approved snapshot is stored on one held job.
- Expired claims, historical Regular and test jobs, and uncertain external outcomes remain within existing review and read-back controls. StockFlow shipment and stock are independent of these actions.

## Implemented and corrected in Phase 7C

- Scoped read-only capture verifies the same company and voucher GUID and corroborates the original master. Verified accounting contents and a positive Regular flag update the existing invoice state and voucher projection in the same transaction as the observation audit.
- The reported voucher number can stay the same, change, or be unavailable. The original receipt, initial provider number, local invoice number and approval remain independently retained.
- Material changes, unexpected Optional status, and confirmed missing, cancelled, deleted or duplicate evidence enter review. Incomplete captures preserve the existing state. Expired windows cannot overwrite newer results. Replays return the original accepted observation.
- Generic uploads lack the evidence needed to replace the verified projection. A prepared managed invoice and unresolved observations remain switching blockers. Verified Regular status clears the invoice-specific blocker when no review is outstanding.
- The Windows and PostgreSQL tests exercise both invoice representations. The accounting-only capture returns a consolidated allocation without inventory entries. StockFlow retains the separately approved grouped shipment.

## Deferred work and live verification

1. Live Tally connector identity, company GUID and workspace-to-company mapping are not verified here.
2. Live read-only extraction and verification of Sales ledger, tax ledgers, voucher types, GST rates, unit symbols and stock masters are not approved.
3. Tally-generated voucher numbering and Optional-to-Regular regularization semantics need live evidence before connector readback rules are finalized.
4. Discount, tax-inclusive pricing and currency behavior are not covered by the Phase 6C synthetic fixture.
5. Evidence age limits, offline behavior and the server-controlled `TALLY_DISPATCH_FRESHNESS_POLICY` need business approval; no default was introduced.
6. Phase 8 needs an authorized review decision and verification of accountant-performed corrections. Phase 9 owns complete financial synchronization. Current outstanding projections use completed Tally snapshots. [Phase 8 gap assessment](PHASE_8_INVOICE_RECONCILIATION_GAP_ANALYSIS.md)
7. Live execution requires independent proof that the installed release can bind the exact company and master to each relevant reply. The synthetic response contract itself grants no live authority.
8. Direct SQL writer fencing, privilege review, operational drain and sign-off remain production controls outside application code.
9. Outbound write flags must stay disabled; Phase 7 implementation must not enable them as part of this work.

## Readiness status

Phase 7B verifies one first-claim Optional CREATE with mocked exchanges. It records the possible-send checkpoint in the existing DPAPI-protected SQLite journal and commits the job, voucher projection and audit together only after correlated readback. Exact reports can be replayed. Ambiguous or expired outcomes remain held with zero additional blind CREATE.

Phase 7C verifies synthetic Regular observation. Phase 7 earns a **CONDITIONAL PASS** for synthetic development, and Phase 8 is ready for separately authorized synthetic work. Live reads and writes, automatic regularization and historical resubmission remain NO-GO. [Test-captured lifecycle](examples/PHASE_7C_COMPLETE_OPTIONAL_TO_REGULAR_LIFECYCLE.json) · [Proposed live plan](PHASE_7_CONTROLLED_OPTIONAL_SALES_TEST_COMPANY_VERIFICATION_PLAN.md)
