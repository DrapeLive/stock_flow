# Phase 13 final optimization verification

15 December 2026 · **Production NO-GO.** The optimization improved repeated reads, and the release performance gate failed. The 30-reader p95 reached 2.858 s for identical sessions and 6.439 s with distinct credentials. The budget remains 2.000 s, including queue time.

## Changes and fixture

- Financial summary requests in the same worker can share one normal authorized read when their credential, workspace, route, query and request headers match exactly. Requests can join only while the read is waiting for admission. The worker shares only successful non-streaming, non-cacheable responses without response cookies. The result is discarded after delivery. The scope and cancellation regression covers workspace, token, query, follower cancellation and requests arriving after admission. [Admission](../../backend/apps/tally/report_admission.py) · [Regression](../../backend/apps/tally/test_report_admission.py)
- Dispatch uses the lines it already read under the order lock and reuses the selected company for Sales rule resolution. It avoids looking up saved choices when a Sales rule applies. The existing evidence rechecks, invoice sequence lock, inventory and publication semantics remain in the regular dispatch path. [Dispatch](../../backend/apps/orders/views.py) · [Invoice creation](../../backend/apps/tally/services.py)
- Browser directory refreshes share work within the same session, access generation and workspace. When the server confirms the workspace during startup, any response from a fetch started before confirmation is fenced out. The regression checks that the old response cannot wipe rows staged under the confirmed workspace. These changes use the existing screens and stores. [Directory](../../frontend/lib/sync/useCatalogue.ts) · [Regression](../../frontend/tests/lib/catalogueScope.test.ts)
- Archived voucher verification now checks the complete set of debit and credit rows, including identical posting rows. The first comprehensive rerun exposed the previous test's assumption that the first row was always a debit. Provider postings are stored in canonical digest order, which varies with the fixture company GUID. This correction changes the test assertion. [Regression](../../backend/apps/tally/test_actual_financial.py)

All tests used the existing dirty working tree based on `4766d78c095b`. The code files touched in this pass are identified by the SHA-256 of `final-optimization-source.sha256`, `1f0228b183de18e8105ba7e63319b2bd4b5d18d537fec3afda128c7c540cf8df`. Existing uncommitted product work was included. The benchmark used the same disposable PostgreSQL 18 fixture on loopback, a single Windows Django test process with muted socket fan-out, four commercial workers, and four process-local report admission slots. The reader mix was the existing administrator and agent financial summaries plus an outsider authorization control. JWT readers used either two shared principal credentials or 30 distinct access credentials for those same principals.

## Sustained financial contention

| Workload | Duration | HTTP 200 / 503 | Shared responses | Successful reports/s | Report p50 / p95 / p99 / max | Queue p95 | Time after admission p95 | Commercial p95 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Force-authenticated control, prior code | 316.345 s | 1,484 / 2 | 0 | 4.69 | 5.589 / 10.196 / 26.084 / 32.469 s | 9.313 s | 1.280 s | 2.914 s |
| Shared JWT, before | 333.129 s | 1,420 / 0 | 0 | 4.26 | 6.557 / 9.922 / 24.080 / 28.453 s | 8.875 s | 1.411 s | 2.567 s |
| Shared JWT, after | 259.203 s | 7,585 / 0 | 6,380 | 29.26 | 0.805 / 2.858 / 4.745 / 8.212 s | 0.687 s | 2.673 s | 2.259 s |
| Distinct JWT, after | 243.026 s | 1,468 / 0 | 0 | 6.04 | 4.689 / 6.439 / 15.173 / 17.665 s | 5.688 s | 1.007 s | 2.227 s |

The matched shared-credential comparison cut p95 by 71% and reduced the number of report executions from 1,420 to 1,205 while serving 7,585 responses. After admission, waits for the shared result contribute to each follower's elapsed time. The 1,205 executing requests had 2.657 s admitted-work p95. In the distinct-credential control the queue remained the largest measured component. SQL client-call time was 598 ms p95 and final report aggregation was 1 ms p95. The direct-client traces bracket Django work and admission. They cannot isolate executor scheduling, database engine time or network delivery. The earlier four-slot 6.60 s p95 remains a separate historical comparator.

All report attempts contribute to the latency distribution. The three JWT runs recorded no report errors, overload responses or retries. In the direct force-authenticated control two attempts each waited 30 s and returned `503` with `Retry-After: 2`. The readers continued and the test drained. That earlier trace cannot reconstruct those two end-to-end retry times. The 100-, 250- and 500-client tiers did not run because the 30-reader prerequisite failed.

| Commercial operation | Successful samples per run | Shared JWT before p95 | Shared JWT after p95 | Distinct JWT after p95 |
| --- | ---: | ---: | ---: | ---: |
| Create order | 25 | 2.481 s | 2.092 s | 1.852 s |
| Reserve stock | 25 | 1.756 s | 1.248 s | 1.253 s |
| Edit notes | 25 | 2.683 s | 2.301 s | 2.448 s |
| Place order | 25 | 2.475 s | 2.208 s | 2.477 s |
| Update packing lines | 25 | 2.182 s | 2.130 s | 1.850 s |
| Commit packed status | 25 | 2.790 s | 2.287 s | 2.091 s |
| Partial dispatch | 1 | 2.432 s | 2.809 s | 2.072 s |
| Final dispatch | 1 | 5.175 s | 5.775 s | 3.391 s |

Final dispatch used 194 SQL calls, down from 196. The matched final dispatch took longer, so the two removed calls did not establish a dispatch latency improvement. The locked automatic accounting check took 2.668 s before and 3.090 s after in those two samples. All four runs completed 164 successful commercial mutations plus four intentional rejected dispatch controls, reconciled INR 680.00 receivable and INR 639.50 pending bills, and retained the separate INR 639.50 unavailable-aging subtotal. Each run completed 25 additional orders with one reservation and one packed set per order, zero stock sets remaining, and 867 durable changes. Peak database sessions were 36. Peak open transactions were nine, with zero left after drain.

Separate PostgreSQL sessions proved that orders, inventory administration, reservation and dispatch committed while unrelated financial work waited at the test barrier. The final regression measured an order edit at 100.34 ms, inventory administration at 57.80 ms, an order during grouped outstanding publication at 115.22 ms, reservation at 128.04 ms and a valid dispatch at 219.25 ms. Competing reservations on the last set and revoked assignment were rejected. A retired workspace returned HTTP 409. Existing catch-up and interruption regressions passed.

## Representative product checks

The physical Samsung SM-S901E ran Catalogue Test `0.2.73+84` in the separate fixture package. The APK SHA-256 is `61d652d12b2e15aeb466b3c3b83941612faf76f143d11ce08ad26f95ca1ea624`. Three force-stop/reopen passes displayed the existing Orders, order detail, packing, Inventory, Customers and customer picker. They also verified the return to the selected Pending tab. Android activity launch measured 408–450 ms. First populated frames were 544–551 ms for Orders from Dart startup; from screen state creation they were 29–124 ms for detail and packing, 26–42 ms for Inventory, 24–36 ms for Customers and 38–51 ms for the picker. These are three ranges. Screen-ready p95, customer detail, product picker, dispatch confirmation and simultaneous two-device updates still need repeated measurement.

An isolated Daphne HTTPS run made 144 real authenticated requests, 12 per endpoint, with the local certificate verified. The customer fixture reconciled INR 31,000 receivable. A separate supplier fixture reconciled INR 105 payable, INR 20 debit, INR 65 overdue, two bills, five vouchers and a distinct verified zero supplier. Complete HTTPS p95 was 238 ms for customer overview, 253 ms for bills and aging, 244 ms for voucher and receipt summaries and 367 ms for ledger statements. Supplier p95 with actual data was 96 ms for summary, 94 ms for bills, 102 ms for vouchers and 89 ms for the zero balance. Live dashboard and analytics requests measured 111 and 141 ms p95. These sequential HTTP results include delivery over loopback and are separate from browser rendering and sustained contention. Login and refresh did not return credential bodies. The client observed secure HttpOnly cookies, rotation, wrong-session denial, missing-CSRF rejection, a realtime ticket, private no-store responses and denied access after logout. The test log contained neither the fixture password nor a ticket query parameter.

The final optimized Next.js 16.2.2 build `qSpuX3MMN-jRMzf8sFq7b` generated 35 static pages with the isolated browser session flags. Actual authenticated optimized browser and agent PWA acceptance remains blocked by the previous automatic approval review on launching the test runtime and browser. The browser acceptance steps and HTTPS routing are recorded in the deployment guide. [Browser acceptance](../realtime-sync-deployment.md#optimized-browser-acceptance)

The Finance Test 80 attempt verified the authorized supplier endpoint from the isolated native fixture and reached the phone's sign-in form. The phone left the finance fixture for the Samsung account screen before populated content could be verified. The temporary USB mapping was removed. Earlier Finance Test 79–80 small HTTP snapshot and restart evidence remains valid. The earlier 100,000-voucher SQLCipher test used generated records. Physical full HTTP activation at 100,000 vouchers and 500,000 accounting entries and allocations, activation after staging interruption, disk pressure, open-screen entitlement expiry, reassignment and same-GUID financial-year scope are still open. [Earlier native evidence](../realtime-sync-deployment.md#retained-order-details-and-encrypted-financial-catalogue--14-december-2026)

## Realtime coverage

The existing durable change log and cursor-based HTTP recovery serve these paths. WebSockets wake the readers. The status records both the exercised boundary and the remaining installed check.

| Trigger | Recipient and projection | Visible refresh and recovery | Status |
| --- | --- | --- | --- |
| Stock, order, packing, dispatch | Authorized workspace agent or administrator. Catalogue and order projections. | Existing card, stock, detail and packing readers resume at the stored cursor. Physical navigation and separate-session business correctness verified. | VERIFIED for these paths. Loaded commit-to-visible timing is open. |
| Customers, group assignments and agent access | Scoped directory row or tombstone for the affected user. | Existing pickers and lists update after delta replay. Workspace fencing and reassignment are covered by regressions. | VERIFIED in automated scope tests. Installed reassignment and expiry are open. |
| Item image, category, size and transport | Authorized catalogue, management or selectors. Mutable categories and transport publish invalidations. Size templates currently use static definitions. | Existing cache refreshes by image version. Rollback retains the original. | IMPLEMENTED BUT UNVERIFIED for installed cross-client changes and thumbnail revocation. |
| Financial publication, aging, invoice, sync and fleet status | Current authorized financial reports and administrator status views. | Durable changes invalidate the relevant reader. Current financial age depends on the verified report date and its foreground read. | VERIFIED for fixture publication and HTTP amounts. Date rollover without a new publication and installed status timing are open. |
| Dashboard, analytics and accounting settings | Authorized page and administrator settings projections. | Existing invalidations refresh the current view. Reconnect uses the same cursor. | IMPLEMENTED BUT UNVERIFIED for complete dependency coverage and mixed commit-to-screen latency. |
| Order read state and notifications | A private event targets the viewer's authoritative read state. | Existing read indicators fetch current state. Privacy and duplicate marks are covered by automated tests. | IMPLEMENTED BUT UNVERIFIED for cross-device visible delivery. |

## Gate results and configuration

| Gate | Result | Evidence or blocker |
| --- | --- | --- |
| PostgreSQL acceptance | VERIFIED | The first 251-case run had one order-dependent voucher assertion failure. The focused correction passed. Final full rerun passed all 251 in 351.523 s with no skips. |
| Client regressions and build | VERIFIED | 120 web tests, TypeScript, the optimized web build and all 460 Flutter tests passed. |
| Sustained financial release budget | FAILED | Distinct credentials shared zero reads. Direct tracing locates the remaining queue delay. The next qualifying measurement needs full-path ASGI and database wait attribution under the same setup. Higher tiers remain gated. |
| Browser and agent PWA | BLOCKED | An authorized operator must start the isolated optimized runtime behind its HTTPS proxy, then sign in with separate fixture administrator and agent profiles. Verify tab renewal and revocation, reconnect, PWA offline restart, storage eviction and live finance in those profiles. |
| Large physical financial acceptance | BLOCKED | The dedicated finance app needs a live disposable fixture session on the unlocked Samsung. Resume from the Finance Test sign-in screen with the isolated USB endpoint and test the populated snapshot, force-stop recovery and permission changes. A representative HTTP fixture at the full target size is still needed. |
| Installed Tally provider, migration and financial-year release | BLOCKED | This pass was limited to disposable application fixtures. The product services stayed stopped, and the isolated scratch PostgreSQL service was stopped after confirming zero open transactions. Earlier provider, migration and lifecycle gates still apply. |

No schema migration is introduced. Keep `TALLY_REPORT_SHARE_INFLIGHT=False` and `TALLY_REPORT_CONCURRENCY=0` for standard deployments, and keep the browser session pilots off. An isolated report-sharing trial requires both the sharing flag and a positive report concurrency. Four slots means four per worker or ASGI loop, so two workers can admit eight reports. Disable sharing to return to independent report reads. Set concurrency to zero to remove report admission. Browser session rollback uses the existing flag and legacy-build procedure. [Deployment and rollback](../realtime-sync-deployment.md#financial-projections-and-protected-browser-sessions--15-december-2026)

Raw traces, summaries, screenshots and source hashes use the `final-optimization-` prefix in `D:\dev-cache\stockflow-development-builds\local-catalogue-acceptance`. The Android evidence includes `android-84-frames.json` and screenshots for each verified screen. Graphify was rebuilt after the source and test edits.

The subsequent [offline and realtime laptop verification](../OFFLINE_REALTIME_LAPTOP_VERIFICATION.md) records the build 85 device checks and the open offline restart, Flutter timer and two-device gates.

The [financial-year continuation](PHASE_13_FINANCIAL_YEAR_CONTINUATION.md) records the recovered predecessor and successor checkpoint, the first reconciled successor capture and the remaining installed activation and publication evidence.
