# StockFlow–Tally Phase 2 — Proposed historical attribution

This is a design for a separately authorized phase. No attribution procedure, permission, production migration, dataset activation or historical assignment was created or executed.

## Scope and prerequisites

Attribute retained commercial rows in place and preserve their primary keys, relationships, business values, invoice snapshots, audit trails and stock quantities. Continue normal operation through legacy scope until an independently approved cutover. Inventory, user, agent, catalog and assignment ownership remain at the Brand level.

Before implementing an execution path, establish a non-erasable per-Brand cutover state. Suggested fields are a first-managed timestamp and a monotonic workspace revision. Treat ARCHIVED history as compatibility evidence until this marker exists. Capture the workspace revision in client drafts, sync tickets and claims before authorizing managed writes. Distinguish historical population from activation so attribution cannot cause a switch.

## Evidence and attribution order

| Record | Deterministic evidence | Manual review |
|---|---|---|
| Connection | Authorized Brand and independently verified company GUID, plus evidence that the connection retained history for that identity | Names, aliases, unmapped credentials, conflicting observations, or histories from a reused connection |
| Tally groups, ledgers, masters and mappings | Same tenant and technical connection as a verified historical root, with consistent related edges | Cross-connection parent, ledger, stock or rule references |
| Outstanding, vouchers and financial history | Connection or verified snapshot/run, with consistent ledger and voucher ancestry | Orphaned results, foreign ledgers, conflicting snapshots or ownership |
| Invoice and ledger jobs, requests and actions | Audited connection plus consistent linked customer, order, invoice and claim/run evidence | Cross-connection jobs, missing source evidence, or shared historical job identities |
| Customer | Explicit Brand ownership and verified import ledger, or corroborated legacy standalone ownership | Missing Brand, conflicting agent/Brand, customer-linked accounting from multiple companies, or apparent duplicate names or GST identifiers |
| Order and splits | Customer attribution agrees with immutable historical evidence and every split is in the same component | Split cycles, missing parents, historical customer transfer, or mismatched invoices |
| Dispatch invoice and audit | Original and dispatch order, customer and frozen accounting evidence agree | Missing or conflicting order ancestry, incorrect customer or contradictory frozen accounting evidence |

Assign inherited ownership through a validated parent. Keep dataset fields on the roots. A standalone candidate needs positive evidence of standalone ownership. A missing Tally reference is insufficient when other records show unresolved integration. Never derive GUID identity from company names, aliases or installation IDs.

## Dry run and approval

1. Collect an immutable manifest per Brand with model and PK, current owners and parents, candidate destination, reason codes, evidence hashes and affected graph components. Include count and hash summaries for untouched inventory, approved invoices, jobs and connection history.
2. Classify each graph component as deterministic, inconsistent or insufficient. Quarantine ambiguous IDs in the review manifest and leave their records and links intact. Scope quarantine reads to authorized reviewers and audit access.
3. Generate an independent consistency check and rehearsal on synthetic data, then authorize any real audit or execution separately. Have reviewers approve the exact manifest digest and evidence references. Changes to rows or verified evidence invalidate approval.
4. Have a second reviewer resolve explicit exceptions with provenance. Names, fuzzy GST searches and later syncs from unrelated connections are insufficient evidence.

## Proposed execution boundary

Use a dedicated NOLOGIN owner for a narrowly scoped database procedure and a separately authorized short-lived executor role. Revoke public execute rights and keep ordinary app, connector, staff and worker credentials outside the executor role. Use a fixed safe search path and avoid arbitrary object names or SQL.

The reviewed procedure should invoke only null-to-target attribution for IDs in an approved manifest. The Phase 1 guards should gain an explicit, transaction-scoped authorization check for that exact role, transaction, tenant, row and target. A custom session flag alone cannot confer authority. Avoid disabling triggers, changing replication role, or granting a general maintenance bypass.

Take the Brand lock, then datasets, validated connections and the affected connected commercial graph in deterministic order. Build a transaction-local staging set. Validate the entire graph before writes, then apply parent and child references in dependency order. Compare business hashes, counts, stocks and invoice values before commit. Preserve the write hold and keep execution separate from lifecycle operations.

## Idempotency and recovery

Key attempts by manifest digest and Brand. A committed retry for the same dataset and rows returns the recorded results. Any unexpected non-null owner or mismatched related row fails atomically. Record the reviewer, executor role, evidence IDs, affected row IDs, input digest, timestamps and outcome in durable append-only audit storage.

Rollback before commit is transactional. After commit, a separately approved inverse manifest must verify that no newer commercial descendants or events depend on the attribution. Export the attribution mappings and evidence before dropping columns. Avoid restoring a database over newer unrelated tenant changes.

## Trusted company observation and restore prerequisites

Bind the observation to the authenticated, active registered connector, authorized Brand and exact technical connection. Issue a short-lived, single-use challenge tied to a request or sync attempt. Observe the GUID from the Company collection in the same Tally XML session as the operation. Record the requested and observed company context, independent observed GUID, exact extraction path, time, challenge ID and payload digest. A UUID-shaped stored external identifier is only an expectation.

Verify freshness using trusted server time, revoke outstanding challenges on credential rotation, and consume the nonce atomically with the binding or evidence registration. On mismatch, reject without writing ownership, retain minimal diagnostic evidence and route to review. Keep aliases unchanged until reconciled by evidence. Treat live restoration as a later lifecycle decision after sufficient verified history and cache and claim cutover controls.
