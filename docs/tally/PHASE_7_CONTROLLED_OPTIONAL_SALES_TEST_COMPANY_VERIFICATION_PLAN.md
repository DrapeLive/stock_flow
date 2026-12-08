# Proposed controlled Optional Sales verification

This plan is for a future disposable environment. Live read-only verification, a one-voucher CREATE, accountant regularization and subsequent connector observation each require separate explicit approval. Phase 7B and Phase 7C establish synthetic behavior. The installed Tally release has yet to prove the response scope, receipt correlation and post-regularization evidence.

## Approval record

Complete this record before scheduling any stage. Exact disposable company details remain required.

| Approval field | Required value |
| --- | --- |
| Tally target | Exact disposable company name and independently confirmed nonzero company GUID |
| StockFlow target | Isolated Brand ID, dataset ID, technical connection ID, workspace revision and registered connector ID |
| Versions | Tally release and build, connector build, backend revision and schema version |
| People and time | Named operator, independent approver and authorized time window in the agreed timezone |
| Payload | Exact synthetic StockFlow invoice and shipment IDs, approval SHA-256, selected Sales voucher type, representation and approved stock-effect authority |
| Accounting inputs | Verified party, stock, Sales and tax ledger identities, selected voucher type, HSN, units and approved fixture allocations |
| Recovery | Confirm disposable backups, restore procedure, access controls, audit location and recovery owner before any operation |
| Operation limit | A later connector write authorization may allow one Optional Sales CREATE. The connector limit for Regular Sales, ALTER, DELETE, regularization and unrelated voucher operations is zero |

## Proposed read-only stage

1. Verify the exact company name and GUID with independent operator and connector evidence. Check whether the installed release can positively prove the company in each preflight, candidate, receipt and read-back exchange. A standalone company response does not prove another operation.
2. Verify the ledger and stock identities, units, HSN and tax representation and the selected Sales voucher type. Record evidence of the numbering configuration and how the release represents Optional vouchers and assigns numbers.
3. Inspect the release's supported receipt and read-back identifiers and fields, including the stable voucher GUID, master ID and actual voucher number. Establish whether those fields can be correlated with a created voucher and full approved accounting content. Exercise duplicate evidence using existing disposable records within the read-only authorization.
4. Record and compare the Tally and StockFlow before and after state for the read-only stage. Keep Phase 0 write holds in effect. Stop if the required scope or fields cannot be established.

## Proposed, separately authorized one-voucher stage

This stage depends on approved read-only results, a separately reviewed execution mechanism, an independently signed payload, a verified safe recovery workflow and a separate write authorization. The synthetic seam is not a live execution mechanism.

1. Recheck the exact frozen approval, workspace, credential, company, master facts and absence of conflicting candidates. Record stock and balances in both systems and the exact prior shipment and invoice state.
2. Apply the one-voucher limit to the approved Optional intent. The selected Sales voucher type remains independent from the Optional flag. The provider assigns its actual voucher number, where supported, and StockFlow retains the local invoice number as a reference.
3. Verify a receipt for exactly one new Optional voucher and correlate it to read-back for the same company, master ID and stable voucher GUID. Confirm the exact reference, party, date, representation and accounting allocations. Record whether the actual inventories or ledgers were affected and compare StockFlow's stock, reservations and shipment records to the before-state.
4. Exercise durable report recovery with the original claim and approved digest. Prove exact replay, a single committed association and zero additional CREATE requests. Keep any uncertain result held for operator review.

A wrong or missing company or voucher identity, duplicate candidate, unexpected side effect, ambiguous receipt, missing response or accounting discrepancy stops the stage. The original attempt and evidence remain held. Any accountant regularization or subsequent read-only observation needs separate authorization. [Company identity verification plan](TALLY_COMPANY_IDENTITY_READONLY_VERIFICATION_PLAN.md)

## Proposed accountant regularization and separately authorized read-only observation

1. Record acceptance of the read-only company and master verification and the one-voucher Optional CREATE. Identify the exact disposable company and voucher GUID, original master, Optional receipt and voucher number, approved snapshot digest, registered connector, workspace revision and named authorized accountant. Obtain distinct approvals for one accountant-performed regularization and one subsequent connector read-only observation.
2. Record the Optional voucher status, actual provider number, exact approved accounting contents, StockFlow stock and shipment, Tally accounting stock and the selected financial balances before the accountant acts. Record the accountant's action and time from Tally separately.
3. Use the separately authorized read-only connector to verify the same company and stable voucher GUID in the operation response. Record the source and time of the complete capture, master continuity, observed Regular flag and provider number. Verify that the installed release can distinguish a complete scoped capture, partial data, cancellation and actual deletion. Establish ordering independently before trusting overlapping captures or any provider sequence.
4. Compare the date, party and classification, voucher type, representation, inventory lines where applicable, units, HSN and GST, rates, discounts, rounding, ledgers and final amounts. Verify the consolidated entry and absence of inventory lines for accounting-only vouchers. Record the new number separately from the local invoice number, original provider number and master ID.
5. Record both systems' after-state. Verify unchanged StockFlow physical stock, reservation, selling prices, approved snapshot and shipment. Record actual effects on Tally accounting stock and financial balances. Measure zero additional connector CREATE, ALTER or DELETE requests and one idempotent observation audit.

Stop on an unexpected GUID or master change, conflicting candidates, missing company proof, incomplete accounting evidence or unexplained stock or balance movement. Keep the original record and both observation versions for review. Provider numbering, chronological markers and stock effects depend on this future verification. This proposal grants no live authorization.

## Proposed accountant correction and separately authorized read-only verification

1. Obtain separate approval for a named accountant to make one bounded correction in the exact disposable company and for a named operator to verify it through read-only synchronization. Record the exact voucher GUID, master, workspace, first receipt, approved digest, current finding and prior review decision. An independent synthetic settlement approver is separate from the reviewer. Production roles require their own approval.
2. Preserve before-state evidence for the discrepant accounting and the original invoice, stock, reservations, shipment and financial balances. Specify the exact accounting differences to correct and allowable evidence. Record the accountant's action in Tally and its source time independently.
3. Verify through a bounded, read-only collection for the original GUID, master and StockFlow reference. Establish operation-bound company proof, result completeness, reliable ordering, state, numbering and exact normalized accounting contents. Confirm the installed version rejects or exposes unexpected results and same-reference identity conflicts. For a new installation, separately attest its current credential and current-company proof. The replacement may observe only the verified same-connection association.
4. Compare before and after values, including actual Tally stock and accounting balances and unchanged StockFlow inventory and shipment. Confirm that the connector issued zero CREATE, ALTER or DELETE requests. Keep the finding open until an explicit signed settlement references this exact correction and the current workspace. Record which switching blocker cleared and which remain.

Stop if the original identity or verified receipt cannot be correlated, if capture source chronology is uncertain, if the result is partial or contradictory, or if any unexpected posting, stock or balance change occurs. Preserve all evidence for review. This proposed stage grants no authority to correct a live voucher, observe live Tally, or accept an accounting difference.

Phase 8C adds synthetic evidence for same-reference conflicting GUIDs, missing posting rows, superseding observation windows, exact settlement replay and reopening. Any future authorized installed-release rehearsal must verify that the bounded query returns every candidate under the original GUID, master or exact reference, and distinguish partial capture from a verified empty result. Reuse of a display number outside those keys is beyond this query. Any additional lookup requires its own bounded scope and authorization. Preserve the separate read, accountant correction and write approvals above. [Phase 8C report](PHASE_8C_COMPLETE_INVOICE_RECONCILIATION_VERIFICATION_REPORT.md)
