# Phase 2B secure attribution executor design

**Design only. Actual historical attribution remains NO-GO.**

## Authorization prerequisites

- Authorize the data environment, the Brand, the limited review team and the migration window separately. Phase 2A's internal analyzer, synthetic fixtures and manifest digest convey no execution authority.
- Complete the separately authorized Tally read-only company identity check and establish historical corroboration for every accounting population in scope. A current GUID observation cannot cover earlier runs, vouchers or snapshots by itself.
- Require independent reviewers to approve the exact manifest schema and analyzer version, Brand, workspace revision, manifest digest, preservation checkpoint, eligible target dataset identities, and exact root IDs. Resolve quarantined components and verify the application and connector compatibility requirements before scheduling a cutover.

## Database authorization boundary

Use a dedicated NOLOGIN database owner for a narrowly scoped procedure and short-lived executor privileges for a separately approved operator. Revoke execution from PUBLIC. Ordinary application, reporting, agent, worker and staff credentials cannot execute it, inherit its role, modify its metadata or create objects in its schemas. Use a fixed search path containing only trusted schemas and explicitly qualify referenced objects. Prohibit caller-supplied SQL, table names and expressions.

Future trigger integration must check the authenticated database identity, approved digest, Brand, row model and primary key, destination, transaction identity and exact permitted transition. Use an executor-only transaction-local authorization relation or equivalent enforceable design bound to the current transaction and owner. Restrict creation, contents, consumption and scope of the authorization relation. A session setting, UI flag, elevated Django role, disabled trigger or replication setting cannot substitute for authorization. Add independent negative tests for role membership, spoofed settings, cross-session use, unauthorized rows and stale source.

## Atomic execution and graph validation

1. Keep the legacy workspace available during dry runs. Before a separately authorized cutover, pause new commercial work for the Brand and coordinate clients, registered connectors, claims, sync runs and outbox work. Keep permanent inventory available under its existing tenant permissions where compatible with the approved preservation checkpoint.
2. In one database transaction, lock Brand first, then candidate datasets and connections, then affected Customers, Orders with their split ancestry, DispatchInvoices and relevant accounting descendants in an explicit deterministic order. Include appropriate locks or write fences against phantom records. Reconfirm current workspace generation after locking.
3. Rebuild ownership evidence in the transaction using the same reviewed rules, including pending work, every related root and relevant projections. A digest error, source drift, changed approval, hidden conflict, unexpected owner, competing write or invalid destination fails closed.
4. Stage the exact approved null-to-target root assignments transaction-locally. Validate all intended final edges before applying changes. Existing guards compare immediate rows and would reject certain multi-root intermediate states. Design targeted guard integration that consults the validated transaction-local graph for those exact edges and verifies the completed graph before commit. Do not grant a general allowance for transient inconsistency.
5. Change only the approved ownership fields. Verify inherited ownership, row and relationship counts, invoice hashes, job states, inventory quantities and primary keys against the preservation checkpoint. No financial sync or write hold change is part of this process.
6. If separately approved, perform coordinated visibility and initial managed-state cutover at the same commit boundary as operational legacy-root attribution. The active dataset and workspace revision must be consistent. Allocation to a PREPARING or ARCHIVED target cannot temporarily hide operational customer or order records. An attribution-only exercise must be rolled back or confined to an isolated environment.

## Idempotency, evidence and recovery

An approved exact digest and Brand identify an execution attempt. A committed retry returns an audited outcome after verifying the same approved IDs and destination. A changed digest requires a new approval. An unexpected existing non-null owner fails atomically. Record approval, execution role, transaction identity, record and destination scope, evidence references, counts, hashes and outcome in append-only audit storage administered separately from ordinary writers.

Before commit, roll back the entire transaction on any error. After commit, keep ordinary apps and connector gates closed until validation completes. Treat reversal as a separately approved operation. Verify there are no newer dependent rows, drafts, job claims, observations or externally visible events that would lose provenance. Preserve managed history and monotonic revision even during recovery. Account for permanent stock changes and unrelated tenant activity before any restoration.
