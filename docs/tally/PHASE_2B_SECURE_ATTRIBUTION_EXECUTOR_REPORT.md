# StockFlow–Tally Phase 2B secure historical attribution executor

## 1. Executive summary

Phase 2B implements a restricted, opt-in PostgreSQL executor for synthetic fixtures. Two independent reviewer logins seal a plan using the existing Phase 2A analyzer. The executor accepts the approval and execution UUIDs, checks the locked state and applies exact null-to-target ownership transitions. Historical attribution against actual data remains **NO-GO**.

## 2. Initial repository state

The tree was dirty at `363d75c` and already contained the previous phases. Existing changes were preserved. The review used the Phase 1B, 1D and 1E reports, the Phase 2 attribution design and read-only Tally plan, and the Phase 2A report, synthetic manifest and Phase 2B design. [Phase 2A report](PHASE_2A_HISTORICAL_OWNERSHIP_ANALYSIS_REPORT.md) · [Phase 2B design](PHASE_2B_SECURE_ATTRIBUTION_EXECUTOR_DESIGN.md)

## 3. Source verification

The four nullable protected roots and Phase 1B guards match the source schema. Phase 1D projection guards and Phase 1E workspace, draft, claim and evidence guards remain active. The Phase 2A analyzer still opens a top-level PostgreSQL read-only repeatable-read transaction. The shared query and graph build moved into an internal snapshot function also used by reviewers in their locked read-write transactions.

## 4. Direct and inherited attribution scope

Direct updates cover Customer, Order, DispatchInvoice and TallyCompanyConnection. The sample assigns five roots. The ledger inherits ownership through its technical connection. Challenge, observation and connector registration remain technical records. Already assigned roots are excluded, and unresolved or conflicting commercial ownership fails the review. Technical evidence with an inherited-only disposition remains retained.

## 5. Approval architecture

The protected contract seals purpose, Brand, workspace revision, schema and analyzer versions, expiry, approval and execution IDs, execution login, both Phase 2A digests, a physical source checkpoint, exact roots, destinations, components and approved evidence IDs. Destinations must already exist and be PREPARING, with the corresponding mode, Brand and verified GUID. The plan builder has no override for unknown or conflicting ownership.

## 6. Reviewer and executor separation

Each reviewer generates the same contract under an independent authenticated database login. A repeated vote from the same login or any changed contract is refused. The executor cannot vote, read protected tables, create staging records or submit a root list. The reviewers are trusted for the exact scope they independently approve. The disposable design does not provide a cryptographic verifier for a deliberately colluding pair of reviewers.

## 7. Database role architecture

NOLOGIN roles own the execution functions, captured source tables and audit table. Dedicated reviewer and executor logins have disjoint privileges. The setup uses the disposable PostgreSQL bootstrap owner for provisioning and test fault injection. Ordinary execution uses a restricted login without superuser privileges.

## 8. Exact privilege matrix

The matrix records ownership, privileges, source access and grant boundaries. The ordinary app identity in the fixture can exercise a raw guarded dataset UPDATE to show that the trigger provides a separate barrier. [Privilege matrix](PHASE_2B_DATABASE_PRIVILEGE_MATRIX.md)

## 9. Transaction-specific authorization design

Staging is private and indexed by PostgreSQL transaction ID, root table and primary key. Each entry also carries backend PID, authenticated login, Brand, execution ID, target and exact connection evidence. Guard authorization compares the old and new row images. The old dataset must be null and only listed fields may change. Staging is consumed within the procedure, and transaction aborts remove it.

## 10. PostgreSQL trigger integration

Disposable installation extends the original four Phase 1B trigger function bodies, keeping the trigger definitions enabled. For an exact approved transition, the normal forward ownership, Brand and evidence checks still run. Order split checks can read the protected staged target of a parent before the parent update finishes. Existing non-null reassignment, approved snapshot immutability and ordinary history binding restrictions remain enforced.

## 11. Final graph validation

The procedure compares each applied dataset and the exact approved connection evidence with the staging row. A final check verifies order/customer/split edges, invoice/customer/original/dispatch edges, forward and reverse linked ledger ownership, and job ownership for affected roots. The reviewed Phase 2A graph supplies full ancestry and projection classification. A failed final check aborts the transaction.

## 12. Historical connection evidence requirements

The reviewer requires a deterministic connection history with verified observations and historical invoice corroboration. The database independently requires a matching frozen approved invoice, eligible connector, consumed approved challenge, exact Brand, connection and GUID, and observation within the Phase 1B freshness window. Unsupported connection history is refused. The only connection fields beyond `dataset_id` are `dataset_observed_guid`, `dataset_verified_at`, `dataset_verification_connector` and `dataset_verification_source`. The original server observation time is copied.

## 13. Manifest revalidation

Independent reviewers compute the Phase 2A manifest and preservation digest from the shared policy while holding a table-wide write fence. At execution PostgreSQL rechecks the revision and table-level fingerprints covering the analyzer and preservation inputs. Exact source equality preserves the two reviewer computations. The executor does not embed Python or run a second attribution policy. Any changed captured source row invalidates the approval, including unrelated synthetic changes.

## 14. Atomic execution workflow

Under READ COMMITTED, the executor acquires the same sorted SHARE ROW EXCLUSIVE table locks used by the reviewers, then locks the approval row and Brand. The table fence excludes phantom inserts and concurrent stock, accounting and business writes during execution. It also serializes attempts across tenants in the disposable database. The executor validates all targets and current root ownership, stages the exact plan, updates connections, customers, orders and invoices in that order, and validates and audits before commit.

## 15. Preservation verification

The physical checkpoint digests complete captured rows in deterministic primary-key order. Pre-commit comparison removes only the approved dataset fields and the four approved connection verification fields, only on staged rows. The final graph validates the omitted fields against their expected values. The preserved data includes primary keys, ancestry, line and packing quantities, invoice values and snapshots, accounting projections, voucher identities, stock, assignments, job states and balances. The digest output contains no raw customer or accounting values.

## 16. Idempotency

The audit has unique approval and execution IDs. An exact replay returns that completed result, including after approval expiry. A different execution identity, different approved scope or unsealed approval is rejected. Source changes after a committed operation do not duplicate its assignments. The stored result describes the already committed operation. Concurrent identical attempts are serialized.

## 17. Audit evidence

The independent audit owner protects the result table. The execution owner can insert and select. Results record the approval and execution IDs, both reviewers, authenticated login, transaction identity, Brand and revision, both approval digests, exact assignments and evidence references, timestamps and preservation comparison. Audit and assignment commit together. A failed transaction leaves neither assignments nor a success audit. An authorized observer can retain a separate failure envelope containing the approval ID, timestamp and sanitized reason from the rejected call. Phase 2B example records use this mechanism.

## 18. Failure and rollback behavior

Approvals that fail authorization or source checks leave business values untouched. Fixture-only triggers inject errors during a later root update and audit creation. A sealed contract omitting a connected invoice exercises final graph failure after intermediate writes. An explicit rollback after a successful procedure return tests the commit boundary. The prepared target remains available in the disposable database. Any future inverse execution requires new approval, dependency review and preservation of the workspace marker and revision.

## 19. Unanchored and ambiguous-record handling

Phase 2A cannot safely associate fully unanchored records with a Brand. They remain outside tenant scope. Incomplete history, ambiguous ownership, unknown standalone provenance and cross-connection identity conflict prevent review approval. A separately authorized reconciliation census is needed for unanchored rows.

## 20. Legacy visibility safeguards

The committed demonstration runs only in the disposable database. Its PREPARING target remains PREPARING. Real attribution into a preparing dataset would remove those roots from legacy screens, so an actual operation needs a separately approved atomic visibility boundary with the first managed-state transition, including pause, drain and archive sequencing.

## 21. Migration and role provisioning requirements

There is no Django migration or startup registration. The synthetic harness verifies the exact cluster path, database name and loopback address before installing schemas and roles. Test teardown destroys the disposable database. Any future deployment must separately authorize role and schema ownership, source write fences and operational cutover. Reversing guard definitions alone after attribution cannot restore legacy visibility or undo committed ownership.

## 22. Files modified

The implementation adds `historical_execution.py`, `synthetic_attribution_sql.py` and `test_synthetic_attribution.py`, and extracts the shared snapshot logic in `historical_ownership.py`. Documentation includes this report, the privilege matrix and a synthetic execution result. The repository code graph is regenerated.

## 23. Exact test commands and results

| Suite | Result |
| --- | --- |
| Opt-in PostgreSQL acceptance | 42 passed, including 14 executor tests and the Phase 2A, dataset migration and concurrency suites |
| Broad PostgreSQL | 784 passed, 14 opt-in executor tests skipped. Those 14 passed in the acceptance run. |
| Broad SQLite | 737 passed, 61 skipped. The skips include the 14 opt-in executor tests and 47 other PostgreSQL-specific tests. |
| Django migration drift check | No changes detected |
| Windows connector, Flutter, PWA, TypeScript and desktop build | Unchanged production code. These suites were outside this run. |

Runs used PostgreSQL 18.6 and SQLite in the local isolated settings. The broad PostgreSQL run used a separate database on the disposable cluster with privilege provisioning disabled. The runners call `manage.py test --settings=phase0_isolated_settings --noinput` with the existing outbound and controlled-import flags off.

```powershell
# From backend/
$runner = (Get-Content "$env:TEMP/stockflow-phase2b-current.txt" -Raw).Trim()
$env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY = "$runner/db"
$env:STOCKFLOW_PHASE2B_EXPORT_EXAMPLE = '1'
& "$runner/test.ps1" -Postgres apps.business.test_synthetic_attribution apps.business.test_historical_ownership apps.business.test_dataset_migration apps.business.test_commercial_relationship_migration apps.business.test_dataset_operating_context apps.business.test_phase_one_cutover --verbosity 2
Remove-Item Env:STOCKFLOW_PHASE2B_ISOLATED_DIRECTORY
Remove-Item Env:STOCKFLOW_PHASE2B_EXPORT_EXAMPLE
& "$runner/regression/test.ps1" -Postgres apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1
& "$runner/test.ps1" apps.accounts apps.business apps.customers apps.agents apps.items apps.orders apps.dashboard apps.tally apps.sync apps.notification --verbosity 1
& "$runner/makemigrations.ps1" -Postgres --check --dry-run

# From the repository root
graphify update .
git diff --check
```

## 24. Database security test results

Independent logins exercise same-reviewer rejection, exact-contract checks, executor privilege separation, ordinary write guards, fixed schema resolution and audience restrictions. SQLite provides compatibility coverage only. The PostgreSQL role boundary is exercised in the opt-in test database.

## 25. Concurrency test results

Tests hold the successful transaction open while a second execution and an independently authenticated stock update wait. After commit, the replay returns the same result and the stock update is independent of the attribution checkpoint. A committed pre-execution source change instead invalidates the checkpoint.

## 26. Synthetic attribution examples

The example includes a committed five-root result and a rejected approval after new historical evidence changed its sealed checkpoint. Both are from the disposable test environment. [Synthetic execution result](examples/PHASE_2B_SYNTHETIC_EXECUTION_RESULT.json)

## 27. Performance measurements

| Fixture | Two review votes | Execution call and commit | Client SQL statements |
| --- | ---: | ---: | --- |
| Five direct roots | 1.142 s | 0.396 s | — |
| 2,005 direct roots | 1.677 s | 1.360 s | 102 for review, 3 for execution including transaction boundaries |

These measurements include the respective reconstruction, lock and validation work at the client boundary. Internal SQL statements, lock acquisition time on its own, individual preservation scan time and memory were not profiled. The concurrent-writer tests exercised lock contention separately. The disposable timing is not a production duration estimate.

## 28. Remaining risks and blockers

Table-wide locking and hashing are deliberately conservative and need redesign or an approved maintenance boundary for a real database. Review roles have broad synthetic read grants. A real role design requires data minimization and organizational provisioning. Existing unanchored data and legacy historical sources require review. Live Tally identity and coordinated client verification remain pending. Production database administrators retain privileged control of audit and ownership.

## 29. Phase 2C prerequisites

Authorize synthetic Phase 2C separately. Design and rehearse the commercial pause, client and connector drain, target preparation and atomic visibility boundary. Establish a safe production role and audit plan, verify vendor identity separately and resolve historical ownership conflicts before any actual attribution.

## 30. Phase 2B acceptance checklist

- Protected contract, independent votes, restricted executor and staging exist in the disposable harness.
- The shared Phase 2A policy and locked state comparison constrain approved scope.
- Only the four approved root models receive direct ownership. The existing lifecycle and Tally write gates are unchanged.
- PostgreSQL role, rollback, preservation and idempotency checks are reported separately from compatibility checks.
- Actual historical attribution remains **NO-GO**.

**Phase 2B** — CONDITIONAL PASS for synthetic execution. Source equality replaces execution-time Python digest reconstruction, and database-wide write fencing and reviewer reads are disposable-environment choices. **Phase 2C development** — Ready for separately authorized synthetic design and rehearsal. **Actual historical attribution** — NO-GO.
