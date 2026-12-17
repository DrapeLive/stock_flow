# P01 financial report latency

**17 December 2026 · PASS · Disposable PostgreSQL 18 · `tally-integration`**

## Cause and scope

The newer four-slot trace at `b675dc31` recorded a 10.112 s report p95 and a 9.188 s admission p95. The previous eight-slot trial moved report p95 to 9.624 s and raised commercial mutation p95 to 5.647 s. The fresh four-slot control had a queue-depth p95 of 27. All 30 reader tokens differed, and the sharing key included the complete raw bearer. No responses shared an execution although the fixture had only two authorized request scopes. The projection took 1.053 s p95, including SQL, and normal authentication took 0.056 s p95. PostgreSQL sampled accounting advisory waits and Brand tuple/transaction waits while admitted reports occupied slots.

The implementation extends existing opt-in, in-flight sharing to independently verified bearer credentials with matching authorization claims. The key also requires the same workspace revision, route, query and other request headers. Eligible bearer requests can join a cohort while its leader waits for the publisher. The cohort seals before the view rereads membership or report data. Its next cohort waits outside the admission slots and starts a fresh read. Each bearer follower revalidates its own token and session before accepting the result. Browser requests keep their existing exact envelope. The response is discarded after delivery.

The repeatable-read overview trial returned the earlier committed balance of INR 30,000 while a publication was in progress. The existing regression requires the later report to wait and return INR 31,000 after that publication. The trial was discarded. The report retains the existing workspace, membership and accounting publication locks and their ordering.

A slow-fetch probe isolated the latest-voucher-version projection. It could take 3.475 seconds even when the SQL execution timer recorded only the cursor declaration. The projection now uses the exact authorized run IDs from the verified snapshots already read in the report transaction. This removes the second join to the snapshot table, including in the held-version check. The selection still picks the latest authorized version before applying the report's accounting dates. The run with original publication ordering had 25 fetches above 0.250 s. The locked cohort run had 12, with a longest fetch of 3.839 s. Publisher waits and expensive fetches still occur within individual requests. Sharing one pre-read wait removes the need for a second cohort to repeat that work.

## Controlled results

All timings are seconds. All four-slot trials completed 164 successful commercial mutations and the additional 25 orders, reconciled INR 680.00 in receivables and INR 639.50 in pending bills, and drained to zero open transactions.

| Implementation | Report p95 | Admission p95 | Admitted p95 | SQL execute p95 | Reports 200 / 503 | Reused reads | Commercial p95 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Fresh control at `b675dc31` | 13.069 | 11.844 | 1.907 | 0.912 | 1,387 / 2 | 0 | 3.155 |
| Verified bearer cohorts | 3.787 | 1.579 | 2.587 | 0.832 | 6,999 / 0 | 5,872 | 4.110 |
| One read per verified scope | 3.472 | 1.094 | 1.116 | 0.320 | 5,294 / 0 | 4,639 | 1.481 |
| Committed overview snapshot, discarded | 1.975 | 0.937 | 0.918 | 0.246 | 6,723 / 0 | 5,885 | 1.656 |
| Full-cursor planner assumption, discarded | 2.841 | 0.766 | 1.259 | 0.223 | 6,470 / 0 | 5,663 | 1.256 |
| Run IDs with discarded committed snapshot | 1.067 | 0.547 | 0.585 | 0.194 | 7,073 / 0 | 6,187 | 1.242 |
| Repeat with discarded committed snapshot | 1.062 | 0.594 | 0.563 | 0.189 | 7,106 / 0 | 6,216 | 1.314 |
| Run IDs with original publication ordering | 2.564 | 0.813 | 0.747 | 0.223 | 5,328 / 0 | 4,660 | 1.267 |
| Materialized version selection, discarded | 2.305 | 1.140 | 1.106 | 0.259 | 5,218 / 0 | 4,565 | 1.878 |
| Cohorts formed through publication wait | 1.109 | 0.000 | 1.082 | 0.222 | 10,202 / 0 | 9,518 | 1.608 |
| Fresh repeat of the final implementation | 0.855 | 0.000 | 0.855 | 0.169 | 10,112 / 0 | 9,436 | 1.308 |

Admission measures time before the leader holds a slot. Followers that join a leader already waiting on publication have zero admission time. Their wait still contributes to admitted and end-to-end latency.

The final implementation passed all 27 PostgreSQL regression tests across report admission, financial reporting and voucher history. Coverage includes a revoked follower, cancellation, the queued-writer and newest-publication guarantees, workspace isolation, unchanged report materialization, and commercial commits overlapping financial work. The read-during-publication experiment failed one of 28 tests before it was discarded. The freshness regression and all existing guards passed with the original ordering restored.

Both final runs met the 2.000 s gate at four slots with in-flight sharing enabled. The final repeat reconciled the same balances and stock and had no overload, stop or residual open transaction. The runtime defaults stayed at their existing values.

## Reproduction

Use the repository's guarded `apps.tally.test_dispatch_readiness.DispatchAccountingReadinessTests.test_phase12c_release_mixed_workload` with a fresh database in the existing `stockflow_phase3d_9b_` rehearsal family. The prerequisite is the loopback-only disposable PostgreSQL listener on port 19631, the existing isolated data-directory check and the non-superuser rehearsal role. Use local-memory Django cache, channel and task transport as in the existing commercial driver. Outbound Tally writes and fixture import flags are disabled before the test's synthetic facilities enter scope.

| Harness setting | Value |
| --- | --- |
| `STOCKFLOW_PHASE12C_REHEARSAL` and `STOCKFLOW_PHASE12D3_COMMERCIAL_REHEARSAL` | `1` |
| `STOCKFLOW_PHASE13A_MIXED` | `30` |
| `STOCKFLOW_PHASE13A1_HTTP_AUTH` | `separate` |
| `STOCKFLOW_PHASE13A1_EXTRA_ORDER_ROUNDS` | `25` |
| `STOCKFLOW_PHASE13A1_EXPECT_PROGRESS` and `STOCKFLOW_PHASE13A1_OBSERVE_OVERLOAD` | `1` |
| `STOCKFLOW_PHASE13A1_DURATION` | `2200` observation stop limit |
| `STOCKFLOW_PHASE13A1_TRACE` | A fresh JSON path for each run |
| `TALLY_REPORT_CONCURRENCY` and `TALLY_REPORT_SHARE_INFLIGHT` | `4`, `True` |

The fixture uses 15 distinct credentials for the same administrator and 15 for the same agent, with an unrelated tenant reader and commercial workers. Leave those principals, 120 added party ledgers, injected accounting controls and 25 extra orders in place. Run each measured workload alone. Compute nearest-rank p95 from `completed - arrival` over every report attempt, including overload responses. Report the admission and admitted components separately. Count commercial p95 over all successful `/api/orders/` mutations and verify totals, overlap and transaction drain through the existing assertions.

Local scripts, raw traces and logs are in `D:\dev-cache\stockflow-development-builds\p01-report-performance-20261217`. [Evidence checksums](../evidence/offline-realtime/2026-12-17-p01-report-performance.sha256)
