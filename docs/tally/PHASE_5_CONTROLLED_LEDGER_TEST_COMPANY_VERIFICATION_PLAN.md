# Proposed controlled Tally ledger verification

This plan records the evidence required for a future disposable Tally test. Actual ledger creation remains **NO-GO**. Each stage requires explicit approval for its own operation and scope. Mock response envelopes, operation-bound identity and stable master correlation may differ in the installed Tally release. [Existing company identity verification plan](TALLY_COMPANY_IDENTITY_READONLY_VERIFICATION_PLAN.md)

## Approval record

| Required before execution | Record in the signed approval |
| --- | --- |
| Targets | Exact disposable Tally company name and stable nonzero GUID, isolated StockFlow Brand and dataset, current connection and workspace revision |
| Versions | Installed Tally release and build, Windows connector build and backend revision |
| Authority | Named Tally operator, named StockFlow approver, time window and contact responsible for recovery |
| Backup and recovery | Authorized disposable-company backup, verified restore procedure and incident stop owner |
| Payload | One exact synthetic customer and ledger approved by primary key, parent group GUID, name, GSTIN or explicit absence, registration type, address, state, country, pincode and PAN |
| Limits | Exact permitted read requests, maximum of one separately authorized CREATE, and zero ALTER, DELETE, invoice, voucher or unrelated accounting operations |
| Expected results | Before and after ledger counts, candidate identities, receipt counters, correlation fields, verified ledger GUID, unchanged unrelated accounting and StockFlow records |

## Stage 1. Separately authorized read-only checks

1. Confirm the named target and current workspace with all Phase 0 holds active. Verify that the exact `SVCURRENTCOMPANY` selection returns its stable GUID during each relevant operation. Repeat against a separately approved negative target if required by the evidence plan. A standalone Company export does not establish the scope of a different response.
2. Verify the exact parent group GUID and current existence, then check for potential name, GSTIN and stable ledger identity collisions without inferring ownership. Record the expected absence of a candidate for the proposed payload.
3. Inspect the installed release's representations for state and country, registration types, address, pincode and PAN. Establish the independent semantics of `PRIMARYGSTTYPE` and `GSTREGISTRATIONTYPE` before proposing either field for an import. Check which readback fields the release actually returns and whether it returns them unambiguously.
4. Confirm the evidence sufficient to correlate a create response to one ledger by the acknowledged master ID and stable ledger GUID. If operation-bound company identity or master correlation is missing, close this stage with the blocker recorded.

## Stage 2. Proposed one-ledger write rehearsal

This stage requires a new explicit write approval after the read-only results are accepted. Confirm a narrowly authorized execution path for the approved company, connector, tenant, workspace, job, claim and exact frozen payload. Keep ordinary write settings and workers held. Demonstrate recovery using the installed connector build, its Windows identity and local SQLite journal. Verify that an approved receiver acknowledges the exact durable report and that rejected, expired and superseded reports leave readable review evidence. Phase 5C exercised journal recovery against mocks. It did not grant an authorized live report receiver. A disposable-company name or a normal connector enrollment alone supplies no write authority.

1. Capture approved before-state and confirm the exact payload and zero candidate collisions. Validate one `CREATE` with the verified parent and no overwrite. Disable unrelated scheduling and confirm there is no unresolved earlier attempt.
2. Send the single approved CREATE. Capture the metered operation count and safe receipt evidence. Require exactly one creation and zero alterations, deletions, exceptions and errors. Treat unknown or contradictory responses as unresolved.
3. Read back only the resulting master in the approved company. Match the acknowledged master ID, stable ledger GUID, parent group and complete approved accounting fields. Confirm the original StockFlow customer primary key and order references, the forward and reverse links and that unrelated objects remain unchanged.
4. Record the authorized final state and leave the test ledger in place. Any future alteration, deletion or recovery requires its own authorization. Retain scrubbed evidence and omit secrets, raw accounting XML and real customer data.

## Immediate stop conditions

Stop on wrong, missing or ambiguous company identity, a collision, an unverified group, unexpected import counters, malformed or empty output, transport ambiguity after a possible send, delayed or conflicting readback, missing claim/report recovery, or unexpected changes to accounting data. Preserve the claim and observable evidence. An unresolved attempt allows zero further CREATE operations. Escalate to the named recovery owner under the approved scope.
