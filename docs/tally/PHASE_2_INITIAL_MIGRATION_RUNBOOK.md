# Proposed initial commercial migration runbook

**Actual historical migration remains NO-GO.** Phase 2C validates this sequence with synthetic fixtures in disposable PostgreSQL. The lifecycle procedure is installed only by that test harness.

## Authorize and prepare

1. Obtain separate authorization for the Brand, environment, data review, maintenance window and roles. Confirm Phase 0 outbound holds, reviewer separation, client protocol support, connector rollout, recovery ownership and the approved verification plan. Live Tally read-only checks require their own authorization.
2. Resolve tenant ownership and the unanchored census before sealing the review. Preserve unresolved or uncertain records and explicitly record blockers. Existing customers who demonstrably belong to the intended Tally company retain their original IDs and relationships. A different company uses its own verified dataset. A standalone archive needs positive ownership evidence.
3. Prepare verified destination and historical datasets without changing legacy visibility. Stage source projections and customer assignments in the corresponding PREPARING dataset through a separately reviewed preparation path. The rehearsal uses fixtures. Operational publishing remains restricted to the operational connection.

## Pause and approve

1. Have the authorized orchestration operator register the operation, then set the Brand pause marker while locking that Brand. The marker is tied to the operation UUID and keeps workspace revision unchanged. Confirm target mutations return `commercial_maintenance` and legacy reads remain available.
2. Stop scheduling new commercial jobs. Drain or account for active master runs, outstanding claims, buffered connector reports and notifications. Preserve draft data, shipping and financial outcomes. Treat unknown outcomes, open split remainders and pending Optional vouchers as blockers. Outstanding balances alone are informational.
3. Generate the Phase 2A manifest, tenant checkpoint and readiness assessment. Resolve drift or outstanding blockers before review. Require two separate reviewer logins to seal the same source scope, target and archive IDs, preservation checkpoint, client protocol, expected revision, purpose, expiry and execution identity. The attribution-only contract grants no lifecycle authority.

## Execute and verify

In the disposable rehearsal, retain the Phase 2B database-wide fence. Revalidate the protected approval and physical source checkpoint under locks. Apply historical ownership in place, validate the final graph, archive the approved sets and activate one destination. Record the first managed marker and revision 1 after the ACTIVE boundary, and commit the audit and visibility changes together. Do not interpolate customer identities from names, GSTINs or aliases.

Verify current workspace and protocol, active customer and order scope, archived record retention, valid invoice snapshots, physical stock and agent assignments. Verify that archived records cannot be mutated through ordinary routes and that stale client and connector provenance is rejected. Confirm permanent inventory reads and realtime refresh stay available. Verify the connector hold state and preserve uncertain jobs for review.

## Recover

Before commit, let the transaction roll back. Keep the approved pause intact until an authorized operator reviews the failure. Reissue approval for changed source, destination, expiry or checkpoint. An identical committed retry returns its stored audit.

After commit, a failed verification requires an independently authorized recovery pause. Preserve the marker and monotonic revision. Compare the stored checkpoint, audit and newer records before deciding on a forward correction. A compensating lifecycle transition requires a new plan and approval. Do not replay integration work, restore the whole database over newer unrelated writes, or clear historical workspace state.

A real run requires separately demonstrated tenant SQL fences or an approved isolation boundary with known availability impact, authorized role restructuring, backup and rollback rehearsal, genuine client and connector drain evidence, and review of unanchored records. [Read-only verification proposal](TALLY_COMPANY_IDENTITY_READONLY_VERIFICATION_PLAN.md)

## Production decision gates

All gates below require documented evidence and explicit authority for the real environment. A synthetic pass cannot satisfy a production gate.

| Gate | What must be independently verified |
| --- | --- |
| Tenant and census | Name the authorized Brand, review anchored and unanchored records, resolve conflicting ownership and retain supporting evidence. Null dataset or absent ledger linkage supplies no positive standalone evidence. |
| Company and destination | Complete separately authorized live read-only GUID verification, verify the prepared destination and staged population, and retain existing same-company customer identities. Confirm how same-company order history should appear before altering its visibility. |
| Fleet and drain | Validate installed Flutter, PWA and Windows connector compatibility. Stop new scheduling, reconcile open orders and remainders, drain notifications and master work, and resolve invoice, ledger and pending Optional outcomes. Keep Phase 0 outbound holds. Outstanding balances alone are informational. |
| Roles and write fence | Transfer database object ownership away from ordinary application identities as needed. Independently prove a tenant-scoped SQL fence, or obtain explicit approval for a global maintenance window and its cross-tenant interruption. Review database lock and heartbeat effects before sealing. |
| Evidence and approvals | Rebuild the manifest and scoped and physical checkpoints after drain. Require two independent approvals for the complete scope, lifecycle, revision, pause operation, executor identity and expiry. An attribution-only contract cannot execute against a paused Brand. |
| Readiness and recovery | Rehearse backup recovery against synthetic data and test incident response. Name an authorized recovery operator, agree a verification deadline, assign go/no-go sign-off, and record how to pause again if post-commit verification fails. |
| Post-commit verification | Confirm active scope, archived retention, invoice hashes, preservation of permanent data and protocol generation. Keep the committed audit and any newer descendants if recovery is needed. Use a reviewed forward correction under new authority when required. |

The implemented controls are the read-only analyzer, protected synthetic approval, application pause, exact lifecycle transaction and audit. The tested recovery action is a separately authorized pause that retains the committed revision and newer drafts. Production authorization, live verification, global or tenant-specific write-fence approval, and any compensating lifecycle change remain **NO-GO**.
