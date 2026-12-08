# Phase 13A.1 — Commercial and accounting concurrency

2 December 2026 · **CONDITIONAL PASS for synthetic development** · **Production NO-GO**

Phase 13A.1 separates physical commercial mutations from atomic Tally publication and financial reporting in the existing database. The independent-session tests deliberately hold the actual transaction after its writes. Order creation, edit, reservation, packing, inventory management and valid dispatch must commit before the holder releases. [Executed evidence](examples/PHASE_13A1_COMMERCIAL_WRITER_CONTENTION.json) · [Production gates](PHASE_13_PRODUCTION_MIGRATION_AND_PROVIDER_VERIFICATION_GAP_ANALYSIS.md)

The held-transaction scenarios, continuous 20-reader rehearsal, burst rehearsal and synchronized control passed. Conditional status reflects the remaining legacy master staging boundary, installed-provider qualification, and the larger capacity gate.

## Recovered work and test inventory

| Recovered item | Disposition |
| --- | --- |
| Phase 13A reporting, Windows recovery and paged checkpoint work | Verified by the previous phase. Its source and evidence remain in the working tree. |
| Unpaced starvation trace | Recovered a PostgreSQL blocking chain, HTTP arrivals, unrelated tenant requests and the post-stop drain. |
| Report admission, cross-process revocation and voucher archival optimization | Recovered implementation and focused passing evidence. Reverification accompanies the new transaction boundaries. |
| Interrupted continuous workloads | Retained the failed after-admission and burst runs. Stack samples show waits in the synthetic realtime channel callback after the database committed. A later intermediate run completed the business workflow after the 300-second demand bound and failed the continuous progress gate. |
| Held-transaction commercial and accounting separation | Completed changes to order, inventory, accounting transport, publication and report boundaries. Added durable publication event recovery and deterministic conflict cases. |
| Roadmap, release gaps and final acceptance | Added Phase 13A.1 and repeated concurrency verification to the Phase 13 and Phase 14 gates. Production remains subject to separate authorization. |

The interrupted working tree is on `main`. The original Phase 13A results, raw scratch logs, existing client changes and untracked project work were preserved. The first resumed retirement test exposed a closed-workspace 500 while the new order fence built an empty SQL query. The fence now checks workspace availability before locking customer rows, allowing the existing stale-workspace 409 to reach the caller.

## Root cause

Phase 13A reported two order writers waiting approximately 223 and 218 seconds before the continuous workload timed out at 330 seconds. A bounded Phase 13A.1 reproduction captured a lead writer waiting on a shared reader's transaction ID while it held a granted tuple-level `AccessExclusiveLock` on the Brand row. A second writer queued on that tuple. New `FOR SHARE` report transactions continued to obtain compatible row locks while the lead writer waited. The probe observed 25.213 seconds of waiting, then stopped reader arrivals. Both order writers completed after waiting about 27 seconds. [Captured session, query and lock samples](examples/PHASE_13A1_COMMERCIAL_WRITER_CONTENTION.json)

The original 30,000-master full publication held the exclusive Brand transaction for 79.508 seconds. An unrelated physical operation could also wait at `sync_sequence` even after removing the Brand conflict. Order and publication signals both allocated the same tenant's feed cursor inside their source transactions. PostgreSQL triggers independently lock workspace, dataset, customer, agent and accounting relationship rows. Connection and sync-run joins could accidentally expand an explicit row lock. The source review and held-transaction tests cover these indirect dependencies.

## Transaction boundaries

The implementation reuses the workspace context, lifecycle row locks, physical stock locks, synchronization runs, checkpoint transactions and client change feed. A per-process reader limit would coordinate only requests inside that worker. Splitting an authoritative publication across commits would expose incomplete accounting. Report admission is retained for genuine exclusive workspace writers. Independent physical mutations use a different operation lane, and publication defers shared cursor allocation until commit.

| Scope | Protection and reason |
| --- | --- |
| Order creation, edits, reservations, packing and catalog changes | PostgreSQL shares the workspace Brand and dataset locks and serializes physical mutations within the Brand's order lane. The existing Order and `ItemVariantSize` locks preserve reservation arithmetic and dispatch idempotency. Same-tenant catalog changes share this lane because bulk inventory edits can touch the variants orders reserve. |
| Customer authority | Commercial requests lock the relevant, scoped customer rows before reading final authorization. Master changes lock their affected customer rows. Assignment and membership mutations that change authorization across the workspace retain their exclusive Brand boundary. |
| Accounting transport and publication | The verified master and financial transports serialize accounting operations in their own Brand lane. Publish locks the actual run and snapshot. Scope, credential, connection, fleet admission, staged batch evidence, financial projection and checkpoints retain their transactional checks. |
| Financial reports | Reports take shared workspace and accounting lane locks. A publisher and a report cannot change or mix the set of authoritative rows used by a response. Membership and agent locks retain their existing current-authorization behavior. The existing writer-aware admission probe gives a waiting exclusive Brand transaction a turn before additional reports take shared locks. |
| Legacy mutable master staging | Generic groups, ledgers, stock masters and extraction endpoints retain their exclusive Brand boundary. These routes modify live accounting master projections during an upload, including group authorization and dispatch evidence. Keep this boundary until those routes use a verified atomic staging contract. |
| Physical dispatch and approval | The readiness check uses committed evidence and rechecks the completed master publication ID across materialization. An intervening master commit yields a recoverable 409 before any shipment changes. Automatic approval attempts to lock the exact ledger and connection immediately. If either row is locked by a conflicting operation, physical dispatch can commit while the invoice records a held auto-approval. Manual approval retains its existing separate authority and immutable snapshot verification. |
| Client change feed | Publication invalidations are staged in the same transaction as the accounting changes. The existing per-tenant sequencer appends committed batches in a short transaction. The next change, feed request, or scheduled retention task recovers committed events after an interrupted callback. Allocation and removal are atomic. A rolled-back publication leaves neither authority nor pending events. |
| Diagnostics, fleet and lifecycle | Diagnostic evaluation retains the exclusive workspace boundary for its bounded evaluations and durable notice decisions. Fleet transitions, revocations, retirement, restoration, workspace advances and accounting authorization retain their exclusive Brand boundary. This coordinates genuine changes in tenant, workspace and execution authority. |

The in-process locks used by the test barriers are fixture coordination. Application exclusion uses PostgreSQL row locks and transaction advisory locks, which work across database sessions and worker processes. SQLite retains its existing transactional fallback and exercises sequential equivalence.

## Publication profile

The 5,000-existing-voucher refresh previously executed 10,081 SQL statements in 30.41 seconds. Reusing a retained-version existence annotation reduced the matched scratch refresh to **5,081 statements in 16.71 seconds**. Existing voucher updates, historical retention and original protected receipts remain on their original paths. The 500-ledger and 500-stock-master profile recorded 14.281 seconds cumulative in finalization over the captured waves, 6.193 seconds in customer publication and 2.205 seconds in ledger uploads. The profile still identifies customer signals and associations as material work. Master projections and checkpoints publish in one transaction.

The financial report comparison evaluated the reference and current implementation against the same 750-customer, 1,000-voucher fixture. Both returned the same response SHA-256. The profiled request executed 18 SQL statements compared with 19 in the reference. The financial regression suite also preserved exact official and independent balances, opening and closing values, bill allocations, receipts, payments, advances, reversals, currencies, missing due dates and explicit zero versus unavailable values. [Profile and financial references](examples/PHASE_13A1_COMMERCIAL_WRITER_CONTENTION.json)

Previously verified capacity is 10,000 ledgers, 20,000 stock masters, 50,000 vouchers, 112,500 postings and 62,500 allocations. The revised financial path was measured at 5,000 vouchers. The 100,000-voucher and 500,000-entry rehearsal remains open. The workstation had roughly 2.7 GB of available disk before the final suites. Use the existing larger-environment procedure with capacity to retain the scratch records and histories. [Capacity procedure](PHASE_12D3_LARGE_SCALE_PERFORMANCE_AND_FINAL_INTEGRATION_REPORT.md)

## Deterministic verification and sustained load

The evidence records independent backend PIDs and the holder's `idle in transaction` state at the commercial commit. For conflicts, the witness queries `pg_blocking_pids()` before releasing the holder. Tests retain exact responses, stock and reservation assertions, the preserved financial result after rollback, and master checkpoint digest and cursor checks through exact retry. Sustained and synchronized runs are recorded separately from ordinary regressions in the benchmark JSON. [Scenario evidence and counts](examples/PHASE_13A1_COMMERCIAL_WRITER_CONTENTION.json)

The revised implementation completed four order creations, three packing requests, two successful dispatches and nine authorized publications within the 540-second steady rehearsal while readers kept arriving. The last deliberately rejected publication ran after the arrival cutoff, so the full rehearsal failed its deadline. The maximum observed commercial lock wait was 14.01 seconds, and the slowest successful dispatch was 34.49 seconds. The 660-second attempt advanced through the injected rollback and incident acknowledgment while all 20 readers were active. It recorded 3,109 successful financial reads, a 10.86-second maximum commercial lock wait and a 36.05-second maximum successful dispatch. Tail reconciliation and delivery crossed that attempt's overall deadline. Both attempts drained to zero open transactions.

The final steady rehearsal passed in 708.40 seconds with a predeclared 810-second overall bound. The 25-second commercial lock and 60-second commercial HTTP bounds stayed fixed. All 20 readers reissued requests independently throughout the commercial, accounting and notification steps. The burst run kept four readers continuous and independently resumed the other 16 during each burst. Both runs completed all four orders, three packing requests, two successful dispatches, nine publications and one mocked notification delivery. Only the deliberate 400, 403 and 409 requests were rejected. Official outstanding recovered to INR 680.00 after the injected failure and drain, with zero residual database transactions. The 20-reader synchronized control also passed. [Workload and lock evidence](examples/PHASE_13A1_COMMERCIAL_WRITER_CONTENTION.json)

| Measurement | 20-reader steady | Burst |
| --- | ---: | ---: |
| Successful financial requests | 3,325 | 1,684 |
| Financial throughput | 4.69/s | 4.46/s |
| Financial response p95 | 7.04 s | 5.60 s |
| Unrelated tenant reads | 1,527 | 1,267 |
| Maximum commercial lock wait | 12.36 s | 3.15 s |
| Order creation median / maximum | 7.56 / 14.86 s | 3.17 / 4.17 s |
| Packing median / maximum | 3.83 / 5.79 s | 1.35 / 1.92 s |
| Dispatch median / maximum | 18.82 / 34.78 s | 17.86 / 19.75 s |
| Successful publication median / maximum | 5.20 / 8.89 s | 3.57 / 5.52 s |
| Application process CPU time | 691.22 s | 368.13 s |

The steady run sampled 23 sessions and reached 20 simultaneously waiting sessions. Commercial and accounting transactions continued completing while waiters were present. The sustained rehearsal ran inside a single application test process. The separate-process membership-revocation test exercised database coordination across application processes. The JSON retains all HTTP arrivals and timings, the original blocking chain and representative database samples. The aggregates use every raw database observation.

| Held transaction and competing action | PostgreSQL result | Commercial request |
| --- | --- | ---: |
| Voucher publication and agent order | Order committed first, HTTP 201 | 119 ms |
| Official balance publication and administrator order | Order committed first, HTTP 201 | 97 ms |
| Financial report and agent edit | Edit committed first, notes persisted | 158 ms |
| Verified full master publication and packing | Packed quantity committed first | 132 ms |
| Balance publication and reservation | One set reserved before publication released | 109 ms |
| Financial report and inventory administration | Catalog price committed first | 53 ms |
| Balance publication and valid dispatch | Shipment and one invoice committed first | 398 ms |
| Two orders for the last set | PostgreSQL showed a blocker. One reservation succeeded and the other received HTTP 400. | 105 ms |
| Reassignment and affected agent order | Order waited, rechecked authority and received HTTP 400 | 95 ms |
| Retirement and stale commercial order | Order waited, then received HTTP 409 | 47 ms |
| Workspace revision advance and stale order | Order waited, then received HTTP 409 | 61 ms |
| Balance and native master rollback | Order and packing committed before rollback. Prior balance and checkpoint survived. Exact master retry advanced the checkpoint. | 115 / 128 ms |
| Financial report and automatic approval | Shipment and immutable approval committed before the report released | 643 ms |
| Locked customer ledger and automatic approval | Shipment committed while the invoice recorded a held approval with no approved snapshot | 402 ms |

## Regression results

| Suite | Discovered | Passed | Failed | Skipped |
| --- | ---: | ---: | ---: | ---: |
| PostgreSQL core and business apps | 321 | 295 | 0 | 26 |
| PostgreSQL Tally and sync apps | 685 | 668 | 0 | 17 |
| PostgreSQL total | 1,006 | 963 | 0 | 43 |
| SQLite | 1,006 | 756 | 0 | 250 |
| PostgreSQL deterministic scenarios and durable change log | 15 | 15 | 0 | 0 |
| Protected accounting, authorization, lifecycle, incidents, fleet and scheduling | 73 | 71 | 0 | 2 |
| Historical ownership and protected roles | 44 | 44 | 0 | 0 |
| Initial cutover | 15 | 15 | 0 | 0 |
| Continuous commercial workflow | 1 | 1 | 0 | 0 |
| Unknown accounting outcome prevents retirement | 1 | 1 | 0 | 0 |
| Browser Vitest | 89 | 89 | 0 | 0 |
| Flutter | 394 | 394 | 0 | 0 |
| PostgreSQL order, approval, dispatch and reporting rerun after the final approval fix | 243 | 236 | 0 | 7 |
| SQLite order, approval, dispatch and reporting rerun after the final approval fix | 243 | 175 | 0 | 68 |

The PostgreSQL broad tests ran in two separate databases because Django's Windows parallel runner returned closed connections and could not serialize tracebacks. The combined opt-in lifecycle fixture mixed incompatible flags for the negative and commercial cases. Each passed when run with its own flags. The compound restoration case verified cursor 9 on the archived generation, a fresh cursor 7, continuation at cursor 8, and rejection of work from the retired generation.

Migration consistency reported no model changes. PostgreSQL generated the forward table and index SQL and the reverse SQL on the disposable cluster. TypeScript, Graphify and `git diff --check` passed. Phase 13A supplies the Windows connector and synthetic bridge baseline. The Phase 13A.1 server preserves the connector's request and response schemas. [Exact commands and regression counts](examples/PHASE_13A1_COMMERCIAL_WRITER_CONTENTION.json)

## Acceptance gates

Phase 13B requires separate authorization and exact installed-release evidence for GUID scope, AlterID ordering, tie and deletion visibility, pagination, completeness and restore behavior. The Phase 13 and Phase 14 release acceptance gates also require representative sustained workloads, retained evidence and migration rehearsal with the additive sync event table present before the updated application begins publication. Production remains **NO-GO**. [Phase 13 release gaps](PHASE_13_PRODUCTION_MIGRATION_AND_PROVIDER_VERIFICATION_GAP_ANALYSIS.md)

The installed XML adapter's marker argument remains unused. The ODBC adapter lacks verified GUID lookup, voucher and allocation extraction for this contract. Managed synthetic staging and checkpoint verification establish StockFlow's expected behavior for those capabilities. Installed providers require separate qualification for both complete extraction and native incremental claims. [Provider capability matrix](PHASE_13_PRODUCTION_MIGRATION_AND_PROVIDER_VERIFICATION_GAP_ANALYSIS.md#phase-13b--separately-authorized-installed-provider-read-only-qualification)
