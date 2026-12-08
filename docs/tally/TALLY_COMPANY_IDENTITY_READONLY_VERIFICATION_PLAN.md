# Tally company identity read-only verification plan

**Status** — Proposed for separate authorization. Phase 1E used synthetic evidence and mocked Tally XML.

## Authorization and setup

1. Obtain authorization for one controlled read-only test of a named disposable or non-production Tally company. Record the operator, test window, Tally release, connector build, backend revision, and target environment.
2. Use a disposable StockFlow tenant and a single registered connector paired to its exact technical connection. Keep the Phase 0 outbound, ledger, invoice, controlled import and optional voucher holds in force. Disable ordinary scheduled sync and unrelated connector workers for this run. Use a connector path that polls only for identity observations.
3. Have the authorized Tally operator supply the expected GUID through a separately approved reference. Record the reference and a second person's confirmation. Select the company explicitly by its configured Tally selector. A connection alias or name alone is insufficient.
4. Record a minimal before-state for the disposable StockFlow fixture and record counts or audit markers for the Tally target using approved read-only tooling. Keep credentials, raw XML and financial records out of the test report.

## Procedure after authorization

1. Confirm Tally has the chosen fixture company open. If authorized for the test, also open a second disposable company to check that the export remains scoped when several companies are loaded. Record the names as fixture labels.
2. As the disposable Brand admin, issue one challenge against the exact technical connection. Record the challenge ID and server expiration time. Have the paired connector retrieve the challenge and send one XML `Export` collection request for `Company` using the exact `SVCURRENTCOMPANY` selector and fields `Name` and `GUID`.
3. Confirm that this specific, bounded response contains exactly one matching Company with exactly one nonzero parsable GUID. Compare the observed GUID with the independent reference. Check that the server stored the corresponding challenge, connection, connector, server observation time, digest and decision. The digest covers normalized response XML.
4. If separately authorized within the same test window, repeat with the second disposable company using a new challenge and compare the two results. Check that an expired challenge and duplicate submission create no additional accepted evidence. Use the disposable backend for these endpoint checks.
5. Compare before and after Tally and StockFlow fixture state. Confirm that the only intended writes were the disposable backend challenge, evidence and technical authentication bookkeeping.

## Expected evidence

Keep the authorized fixture label, release and build versions, test window, expected GUID reference and observed GUID, matching selector result, challenge ID, Brand and connection identifiers, connector registration identifier, server timestamp, evidence digest and disposition. Record the per-request result when multiple companies are open. Publish the results through the approved internal location.

This test assesses whether the actual target Tally release honors the explicit company selection and returns the company GUID within the same export operation. A separate Company export cannot establish the company context of a different ledger or voucher request. An authenticated connector is trusted to report honestly. Further authorization and controls apply if connector host compromise is suspected.

## Stop conditions

- Missing, repeated, malformed or zero GUID, multiple Company records, wrong company, unexpected GUID, authorization errors, timeout or ambiguous output. Stop and record the observed failure or review disposition. Keep the original selector and expected reference.
- A request outside the named non-production target, unexpected transport that could write to Tally, or changes to business records. Stop the connector and follow the environment incident procedure.
- Expired or revoked challenge. Reissue only while the authorized window remains open and the original fixture scope is confirmed.

## Safety boundaries

The permitted Tally operation in this proposal is a read-only Company XML export. Approval for this procedure excludes Tally imports, writes, voucher or ledger actions, broad exports, credential disclosure, production deployment, historical attribution, connection binding, and dataset lifecycle changes. Raw Tally XML is excluded from retained evidence. Acceptance requires an unambiguous match in the authorized live environment and evidence of zero business writes.
