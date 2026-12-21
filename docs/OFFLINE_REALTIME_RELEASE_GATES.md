# Mandatory offline and realtime release gates

**Decision recorded 15 December 2026. Platform policy updated 18 December 2026. Production NO-GO.**

Complete supported offline operation and application-wide automatic freshness are mandatory release requirements for XL Apparals / StockFlow. They are no longer optional enhancements. Every blocking gate below must have qualifying evidence for the intended release before production approval.

Baseline reviewed: `77a4dec7c43afe64ee98f571c8d11ca13b10e10c` on `tally-integration`. This decision does not authorize deployment, production database changes, Tally writes, or a change to the existing pilot defaults.

The [OF-01 source audit and first corrections](OFFLINE_REALTIME_AUDIT.md) records the exact fixes, executed checks, unresolved dependencies and laptop continuation. Its verification record distinguishes new evidence from the earlier installed-build reports.

The [laptop follow-up](OFFLINE_REALTIME_LAPTOP_VERIFICATION.md) adds PostgreSQL, Flutter and one-device evidence, including bounded rename propagation, restart, lost-response recovery and ticket-503 fallback. Two installed devices and the remaining release gates still need qualifying evidence.

The 15 December laptop run left three specific blockers. On 16 December, the Samsung loaded retained orders on its first launch after a disconnected upgrade. The full realtime-enabled Flutter suite passed after the affected tests shut down their background timers. The broader installed upgrade and authorization matrix remains open. The simultaneous update test still requires a second physical device.

Installed financial company switching is also a mandatory production gate. The isolated independent-company A → B → A transition is recorded. Multi-device propagation, installed PWA handoff and the genuine annual transition still need qualifying evidence. [Financial-year continuation](tally/PHASE_13_FINANCIAL_YEAR_CONTINUATION.md)

## 1. Product contract

### Offline operation

- Eligible existing screens must open useful, authorized retained content after loss of connectivity and a cold restart.
- Retained data must identify its freshness and coverage. A bounded subset must not be presented as the complete server history.
- Local data must remain scoped to API origin, tenant/Brand, user, role, business, dataset/workspace revision and applicable permissions.
- Retained access lasts only for the authorized offline lease, capped by session expiry. Expired or definitively denied content must be hidden, including on an already-open screen.
- Eligible encrypted Android projections use a separate signed offline entitlement. The approved deadline is the earliest of eight hours after issuance, session-family expiry, the applicable permission deadline and any stricter projection or security deadline. It may outlive the online access JWT and cannot authorize API calls or confirmed writes. Expiry preserves encrypted records, exact document versions, eligible drafts and synchronization cursors. Renewal requires an authenticated catch-up for the current scope. Only a genuine cursor or scope reset rebuilds the affected projection. [Technical contract](realtime-sync-deployment.md#native-offline-entitlement)
- A disconnected device may continue authorized local reads until its remaining signed grant expires. Reconnect must apply server-side revocation before restoring protected access. Process restart and sleep must preserve the elapsed-time deadline. Reboot and lost or invalid time or key evidence require fresh online authority.
- Local order drafts must preserve items, sizes, quantities, displayed prices, notes, delivery fields, operation identity and uncertain submission state across restarts and supported upgrades.
- Reconnection must recover the current authorized state automatically. An eligible draft is placed only after the user explicitly submits it online.
- Stock reservation, packing confirmation, dispatch, invoices and accounting effects require authoritative server acknowledgment. An offline draft does not reserve stock or promise availability.
- Conflicts preserve the draft and explain the required correction. An uncertain result must retry the same operation and payload until the server determines its outcome.
- Offline completeness does not require copying unlimited historical data. Every retained window, size limit, excluded field and on-demand boundary must be explicit, usable and covered by acceptance.

### Platform boundaries

| Platform | Required retained behavior | Existing security boundary |
| --- | --- | --- |
| Flutter on supported Android devices | Catalogue, authorized directory and orders, durable drafts, supported protected financial projections and on-demand documents, applicable reference and summary views. | Sensitive persistence uses SQLCipher and OS-protected keys. Current encrypted directory pilot is Android-specific. |
| Web and installed PWA | Authorized retained catalogue, directory, orders and drafts through the existing IndexedDB and application shell paths; supported nonfinancial references and summaries. | IndexedDB is protected by the application origin, not encrypted against code executing in that origin. Keep stored fields minimized. |
| Browser and PWA financial reports and documents | Current authorized reports refresh automatically when connected and clearly show unavailability while disconnected. Full supported offline financial access is a native application requirement. | The approved online-only policy supersedes the former browser financial-persistence requirement. Financial payloads and credentials remain outside IndexedDB and the service-worker cache. |
| Archived or oversized information | Existing authorized on-demand reads with truthful unavailable/coverage states when beyond the retained window. | Do not broaden historical access, fabricate zero balances, or silently substitute an incomplete projection for a complete report. |

Test the approved browser financial boundary independently of browser commerce retention. Reconcile retained records and coverage for eligible customer details, dashboards and other offline surfaces before qualifying them.

### Automatic freshness

- Every applicable committed StockFlow change must reach the relevant authorized visible view automatically during normal connected operation.
- Coverage includes stock, orders, packing, dispatch, customers, assignments, agents, suppliers, reference data, financial reports, invoices, Tally status/settings, dashboard/analytics, read state and notifications.
- Reuse the durable change log, cursor-based HTTP recovery and existing Redis/WebSocket notifications.
- WebSockets are wake-up hints. Missing, disabled or interrupted sockets must not disable authorized HTTP recovery.
- A client advances its applied cursor only with successfully applied data. Duplicate delivery, filtered sequence gaps and interrupted writes must be safe.
- A retention gap, storage eviction or incompatible scope must initiate a safe replacement snapshot; partial staging must not become the serving dataset.
- The same change should not trigger unnecessary full downloads or rebuild each historical report. Refresh affected projections or invalidate the relevant visible/on-demand reader.
- External Tally changes have separate provider detection and publication latency. Measure that separately from a StockFlow commit becoming visible.
- Date-sensitive reports must become current when viewed or when their reporting date changes, even if no new accounting publication occurs.

## 2. Evidence states

| State | Meaning |
| --- | --- |
| IMPLEMENTED | A source path exists. This alone does not pass a release gate. |
| REGRESSION VERIFIED | The named automated cases passed on the recorded commit and configuration. |
| DEVICE / BROWSER VERIFIED | The named installed scenario passed on the recorded artifact, device or browser, account scope and fixture. |
| OPEN | Implementation or acceptance evidence is missing. |
| FAILED | A measured required result failed its unchanged acceptance criterion. |
| BLOCKED | A required environment, artifact or approval is unavailable. The gate remains unsatisfied. |

Historical results remain useful evidence for their original builds and scenarios. They do not automatically qualify a later code change, another role, another platform or a larger workload. A checked checklist, successful build, or absence of an observed error is not production approval.

## 3. Required coverage and current gaps

This table identifies release work, not a claim that every row has already passed.

| Surface | Required acceptance | Current baseline limitation / remaining work |
| --- | --- | --- |
| Product catalogue and stock | Browse, search, filter, QR lookup and last-known stock after restart; correct authorized delta application. | The Samsung cold-start search verified matches, empty results and 33 retained sets in one variant. The authenticated Chrome tab cold reload verified the sample catalogue record offline. Full filter, QR, standalone PWA and loaded timing acceptance remain open. |
| Product images | Previously retained images remain usable; missing images are clear; replacements, removals and revocation are safe. | Native code has a bounded cache for fetched images. The PWA service-worker allowlist excludes media URLs. Complete coverage, versioning, eviction and installed revocation acceptance remain open. |
| Customer directory and details | Search/select and display the authorized retained customer information required by the existing workflow. | The signed Samsung fixture opened a previously unopened customer profile after an offline cold start. The opt-in native projection verified 1,423 authorized rows and uses the existing encrypted store. The browser detail path and full installed permission-expiry and reassignment matrix remain open. |
| Agents and assignments | Retained authorized directory/detail information; incoming/outgoing assignment changes and deactivation reach affected clients. | Directory projections exist. Complete detail, permission-change and installed two-device coverage remain open. |
| Suppliers and accounting masters | Supported native retained masters and supplier projections; authorized browser directory and online financial behavior. | Native projections exist but no separate native supplier screen is established by those projections. Verify each actual product surface. |
| Order lists and details | Truthful retained history/window/counts, cold restart, supported detail navigation and automatic return to live data. | Recent summaries and opened details are bounded. The Samsung opened its retained orders after an offline upgrade, and the authenticated Chrome tab reopened the sample dispatched order in the list while offline. Complete history, unopened-detail boundaries and installed PWA acceptance remain open. |
| Draft creation and editing | Same existing cart, product/QR and size controls; persistent delivery fields; safe editing, restart and upgrade. | Native and web draft lookup now supports return to the same company under a newer revision. Installed cross-company ownership, multi-device conflicts and the full upgrade matrix remain open. |
| Draft placement and retry | Explicit online placement, stock/price/permission revalidation, one order and one reservation for a retried operation. | Server receipt and client operation identity exist. Lost-response, reconnect and cross-device conflict acceptance remain required. |
| Outstanding, bills and aging | Exact amounts/signs, provenance, verified zero, partial and unavailable coverage; authorized retention and date rollover. | One physical cold-start control served a retained authorized pending-bill amount and kept unavailable balances explicit. Physical expiry/reassignment, full HTTP activation and date rollover remain open. |
| Statements and vouchers | Correct scoped documents, bounded retention and truthful fallback. | Samsung cold-start demonstrated a previously unopened ledger and itemized invoice on the protected native cache. Same-workspace reconnect refreshed the open invoice. Full target volume, interruption and same-GUID financial-year scope remain open. [Installed evidence](OFFLINE_REALTIME_LAPTOP_VERIFICATION.md#offline-customer-statements-and-invoices--16-december-2026) |
| Dashboard and analytics | Supported last-synced information with freshness/coverage and automatic relevant-change refresh. | The Samsung reopened the retained Analytics summary and returned to live data on reconnect. Browser Analytics can show status counts from its authorized local order window with the selected date range and last-sync time. Full financial Analytics, drill-down reports and the installed PWA, expiry and workspace matrix remain open. |
| Categories, sizes and transport | Existing selectors work with supported retained reference data and update after applicable changes. | Some invalidations and caches exist; size definitions include static paths. Verify every selector and mutable dependency. |
| Tally status, settings and invoices | Current authorized status without unnecessary manual refresh; terminal states and reconnect recovery. | Automated Flutter tests verified that an open order updates its invoice status from the relevant durable event, coalesces a burst and rejects a delayed result across a workspace change. Installed connector timing and cross-device coverage remain open. |
| Read state and notifications | User-private state reaches the user's other connected devices and recovers after gaps. | Private read invalidation exists; complete visible cross-device delivery remains open. |

The baseline's recorded test counts and device samples are in the [final optimization report](tally/PHASE_13_FINAL_OPTIMIZATION_CLOSURE.md) and [deployment evidence](realtime-sync-deployment.md). The [17 December offline and realtime results](OFFLINE_REALTIME_LAPTOP_VERIFICATION.md#unattended-offline-and-realtime-verification--17-december-2026) add specific physical and automated controls. The application-wide gates remain open.

The [17 December follow-up](OFFLINE_REALTIME_LAPTOP_VERIFICATION.md#17-december-follow-up-during-tally-downtime) records the signed build 104 samples, the latest 30-reader result and each gate's remaining evidence. The [surface coverage matrix](OFFLINE_REALTIME_SURFACE_COVERAGE.md) records the native and browser retention boundaries.

The [native entitlement verification](OFFLINE_REALTIME_LAPTOP_VERIFICATION.md#eight-hour-native-entitlement-and-incremental-renewal) adds more than 16 minutes of actual disconnected Samsung access, cold restart, same-package upgrade and delta-only reconnect evidence. The complete installed expiry, revocation and device matrix remains open under OR-06 and OR-07.

## 4. Mandatory release gate register

| Gate | Pass condition | Current status |
| --- | --- | --- |
| OR-01: Offline coverage | Every eligible existing surface has an implemented, documented retained boundary and passing restart/offline acceptance for each supported role/platform. | OPEN |
| OR-02: Draft durability | Draft contents and operation identity survive interruption, cold restart and supported upgrade; uncertain submissions cannot be edited into a different operation. | OPEN |
| OR-03: Authoritative writes | Retries cannot duplicate orders/reservations; conflicts preserve drafts; stock, assignment and workspace changes are rechecked online. | OPEN for complete installed matrix |
| OR-04: Automatic freshness | Every applicable trigger and dependent view is exercised without manual refresh, including settings/reference/read-state and reporting-date changes. | OPEN |
| OR-05: Recovery | Lost socket hints, ticket 503, reconnect, duplicate/out-of-order work, pruned cursors, interrupted staging and storage loss recover safely. | OPEN |
| OR-06: Authorization and storage | Tenant/user/workspace isolation, reassignment, logout, lease expiry, key loss and storage migration are verified on installed clients. | OPEN |
| OR-07: Flutter acceptance | Signed intended-build acceptance on the physical Android device, including restart, offline navigation, upgraded storage and open-screen expiry. | OPEN |
| OR-08: Browser and PWA acceptance | Optimized administrator browser and installed agent PWA pass offline/reconnect/session/storage tests on supported Android and iPhone browsers. | OPEN. The optimized authenticated desktop Chrome tab passed the Analytics cold reload and reconnect control. Installed agent PWA and Android and iPhone browser acceptance remain open. |
| OR-09: Financial capacity | Full HTTP activation at the intended large native fixture, bounded storage, interruption recovery and correct financial results. | OPEN; earlier generated-record storage test is not full HTTP acceptance |
| OR-10: Performance and load | Required latency and throughput criteria pass with full-path measurements and representative mixed work, including staged 30/100/250/500-client qualification. | FAILED at the recorded 30-reader financial prerequisite |
| OR-11: Commercial independence | Orders, reservation, packing, dispatch and independent inventory work progress while unrelated accounting imports/reports are in flight, with authorization and stock safety intact. | Mandatory; retain and extend existing separate-session evidence |
| OR-12: Provider and lifecycle | Installed Tally provider, incremental master/accounting changes, financial-year identity and existing controlled lifecycle criteria pass. | BLOCKED. The isolated Tally `1.1.7.2` read session recovered and the corrected typed census matched its bounded period. Fiscal verifier qualification, publication and current installed invoice acceptance remain open. [Batch 6 invoice continuation](tally/PHASE_13_BATCH_6_INVOICE_CONTINUATION.md) |
| OR-13: Migration and rollback | Separately authorized isolated migration rehearsal, backup/restore and rollback evidence pass for the intended deployment. | Existing blocked/open gates remain mandatory |
| OR-14: Multi-device financial company switching | Every connected authorized administrator and agent session for the same business automatically displays the newly active Tally workspace after either mobile or web confirmation. Both switching directions, open screens, reconnect, stale requests and retained data isolation pass on the installed matrix below. Record commit-to-visible latency for every connected device. | OPEN |
| OR-15: Order integrity and missing-order prevention | Committed orders survive stale autosaves, concurrent edits, duplicate submits, cleanup, app restart and reconnect. PostgreSQL and signed installed administrator and agent workflows establish exactly-once reservation, scope enforcement, automatic queued submission, durable outcome recovery and unfulfilled demand integrity. | OPEN for full workflow, installed and mixed-workload acceptance. [Order integrity verification](ORDER_INTEGRITY_VERIFICATION.md) |

All failed, open or blocked entries above prevent a production GO decision. Passing new unit tests cannot waive device, provider, concurrency or migration evidence.

## 5. Performance criteria and measurement boundaries

### Existing financial release budget

The existing financial-report end-to-end p95 budget is **at most 2.000 seconds including admission queue time**. Keep that criterion unchanged.

The 15 December baseline report recorded 2.858 seconds for shared credentials and 6.439 seconds for distinct credentials at 30 readers. Both failed the existing 2.000-second gate. The 100-, 250- and 500-client financial tiers were not run because the prerequisite failed.

Earlier matched 30-reader runs measured 15.673 seconds p95 at baseline and 10.112 seconds after reusing locked workspace rows. Admission wait remained the largest measured component. The 2.000-second criterion and higher-tier prerequisite remain in force. [Controlled follow-up](OFFLINE_REALTIME_2026-12-17_CONTROLLED_FOLLOWUP.md#financial-report-performance)

P01 passed the controlled 30-distinct-credential rehearsal twice at four admission slots with in-flight sharing enabled. Report p95 measured 1.109 s and 0.855 s against the 2.000 s criterion. Both runs preserved publication ordering, financial results and commercial progress. This qualifies the measured 30-reader prerequisite in the tested configuration. [P01 evidence](tally/PHASE_13_P01_REPORT_PERFORMANCE.md)

Include all attempts, overload responses, timeouts and retries. Do not present post-admission processing alone as end-to-end latency. Report admission, server/database work, transport and visible rendering as separate measured boundaries where available.

### Proposed additional targets

These were proposed in discussion. They are **not measured results or ratified numeric release budgets**. Preserve them as candidates until the workload, hardware and measurement boundaries are reviewed.

| Candidate | Proposed p95 |
| --- | ---: |
| Local database search | 100 ms |
| Cached screen content | 500 ms |
| Cold start to populated screen | 2 seconds |
| Connected committed stock/order change to visible update | 1 second |
| Other ordinary committed change to visible update | 2 seconds |

Do not mark these passed from a few samples, activity-launch time, an HTTP-only result, or a first UI inspection upper bound. Do not silently relax an established budget to turn a failed measurement into a pass.

Qualify the 30-reader prerequisite before higher financial tiers. For every load level, preserve the workload, credential distribution, tenant/role mix, worker/admission settings and simultaneous commercial operations. Report failures and aborted runs with successful results.

## 6. Installed acceptance matrix

### Native Flutter

1. Warm the authorized catalogue/directory/orders and applicable finance projection. Record coverage, sizes, cursor, lease and current workspace.
2. Disconnect all fixture network routes, including the USB API reverse tunnel when testing genuine offline behavior. Force-stop and reopen the intended test package.
3. Visit each retained surface, search and scan a retained item, open the supported order/detail window and verify truthful counts and freshness.
4. Create and edit a draft, restart, upgrade the same test package without deleting its storage, and verify all fields and the operation UUID.
5. Restore connectivity. Submit explicitly. Repeat after a lost response before and after server commit; verify one order and one reservation.
6. Introduce stock/price/assignment conflicts and verify safe rejection with draft preservation. No offline control may claim a committed reservation, packed result, dispatch or invoice.
7. Remove an assignment on another client, expire an entitlement with the screen open, sign out offline and repeat workspace A → B → A, including same Tally GUID with a new financial year.
8. Verify recovery from interrupted staging, low storage, eviction, missing key and supported local schema upgrade. Partial snapshots must never become active.
9. Disable or interrupt WebSockets, including a ticket 503 before the first handshake. Verify authenticated HTTP recovery continues and that restored socket service reconnects without hot retries.
10. Exercise two devices and the mixed-load fixture. Measure server commit to visible content; record any polling/provider detection time separately.

### Optimized browser and installed PWA

1. Use the optimized build behind the isolated HTTPS proxy, with independent administrator and agent profiles and current authorized sessions.
2. Warm the permitted catalogue, directory, order detail and draft routes, then close and cold-open offline. Verify application hydration and all required navigation.
3. Retain and restart a draft in the existing cart, reconnect and explicitly submit. Exercise uncertain results, stale concurrent tabs and replay.
4. Test service-worker upgrade, stale asset replacement, quota failure and site-data eviction. Recovery must not mix accounts, workspaces or incomplete snapshots.
5. Exercise rotating session renewal, competing tabs, logout, offline logout/reconnect revocation, role changes, reassignment and workspace changes.
6. Confirm authorized financial refresh online, clear protected views on disconnect and reauthorize restored pages. Inspect HTTP and service-worker caches, IndexedDB and other browser storage for financial payloads. Check that delayed responses after logout, account replacement or workspace switching cannot restore financial content.
7. Run the installed agent PWA cases on both supported Android and iPhone environments. A development browser result does not qualify the optimized installed PWA.
8. Record page-ready and commit-to-visible latency alongside complete HTTP measurements. Verify reconnect recovery without manual refresh.

Use disposable accounts, application fixtures and the separately installed test package. Connecting the phone to the user's laptop does not by itself connect it to a hosted development workspace.

### Multi-device financial company switching

1. Keep sessions open on separate physical devices and on the optimized web client and installed PWA. Include two sessions using the same administrator account, a different administrator, and an agent. Keep another business open as a control. Record the applicable account, device, build, origin, visible screen and starting workspace revision without credential material.
2. Switch A → B from mobile and B → A from web, then repeat for a technically reviewed annual successor. Only the initiating administrator confirms with the existing PIN when the activation is eligible. Every connected peer must update in place without logout, manual refresh or an extra PIN. Check the actual open customer, order, financial, stock and company screens, including a busy or already-open detail view.
3. Keep a peer offline across each switch and reconnect it without restarting. Interrupt a socket to exercise the same durable HTTP recovery path. Verify the old data stops serving once the new scope is known and the first valid visible data is from the current workspace. Check unavailable and archived results without broadening read permissions.
4. Delay a response from the previous revision until after the switch and verify it cannot overwrite the open view. Replay a stale read and a stale mutation using a disposable draft. Confirm the old revision cannot write, no unwanted reservation occurs, and a stale or revoked session cannot gain access during reconnect.
5. Verify draft ownership, content and operation identity during the handoff and after authorized return. Leave the original draft in its workspace. Verify shared stock continues to reflect only authorized transactions and remains consistent on all devices.
6. Measure from the verified server commit to the first frame or rendered DOM showing the new revision's correct data on each connected device. Record each observation separately, including the initiating client, the observer clients, any missed update and clock or sampling uncertainty. Record reconnect-to-visible separately for the offline peer. A socket hint, API response or cursor movement alone does not count as visible completion.

## 7. Evidence required to close a gate

Every acceptance record must identify:

- Exact source commit and any uncommitted patch/source hashes; record that dirty-source evidence does not automatically qualify a clean release commit.
- Build identifier and artifact SHA-256, package ID or browser/PWA build, build flags and local schema version.
- Fixture database identity, dataset/workspace revision, anonymized tenant/role/assignment setup, row counts and provider state.
- Device model, OS version, browser version, server topology, worker/admission configuration and network route.
- Case identifier, steps, expected result, actual result, pass/fail/block state and any deviations.
- Raw attempt/sample count, errors/retries, latency start/end boundaries, p50/p95/p99/max where meaningful, and coverage of simultaneous work.
- Durable cursor and reconciliation outcomes, order/reservation identities and exact financial totals needed to establish correctness.
- Logs/screenshots/traces and their paths or hashes, with credentials, tokens, tickets and unrelated personal information excluded.
- Remaining limitations and the specific evidence needed to resolve them.

Retain earlier failures and blocked attempts. Do not erase them when adding a successful rerun. A named acceptance case must be rerun when its relevant code, artifact, scope, workload or configuration changes.

No individual owner, deadline or deployment approval is assigned by this document.

## 8. Execution sequence

| Stage | Work | Current handling |
| --- | --- | --- |
| OF-01 | Audit existing backend, Flutter and web/PWA paths and map actual coverage. | Initial source audit and first corrections completed; see the linked audit for exact automated results and unexecuted installed checks. This is not exhaustive acceptance of every mutation path. |
| OF-02 | Complete retained data coverage in the existing stores and screens. | Customer detail, protected summaries and full reference coverage remain implementation/acceptance work. |
| OF-03 | Finish draft persistence, editing, upgrade and uncertain-submission lifecycle. | Reuse operation receipts and current cart controls; qualify concurrent editing and storage interruption. |
| OF-04 | Finish reconnect, gap, retry and conflict recovery. | Ticket-503 fallback correction requires its targeted transport regression and installed verification. |
| OF-05 | Complete the trigger-to-view freshness map. | Verify all dependencies, terminal states, date rollover and private notifications. |
| OF-06 | Complete protected native financial coverage and permission qualification. | Preserve exact amounts and coverage semantics; full target HTTP fixture and installed scope/expiry remain open. |
| OF-07 | Complete media caching and storage management. | Prove versioning, revocation, eviction, migration and useful offline media behavior. |
| OF-08 | Run physical Flutter and optimized installed PWA acceptance. | Laptop/device/browser environments required; do not substitute source inspection. |
| OF-09 | Run simultaneous-device and staged representative load tests. | Financial tiers stay gated by the failed 30-reader prerequisite. |
| OF-10 | Review the complete evidence and existing provider/migration gates. | Production remains NO-GO until every mandatory gate qualifies. |

Implement focused fixes against the current architecture, run the relevant automated checks, then qualify the intended installed artifacts. Do not treat this sequence as permission to skip existing StockFlow accounting, provider, security or migration requirements.

## 9. Rollout and scope controls

- Keep the existing pilot and report-admission defaults unchanged until their release gates pass.
- In particular, the recorded standard-deployment guidance retains `TALLY_REPORT_SHARE_INFLIGHT=False` and `TALLY_REPORT_CONCURRENCY=0`; isolated trials are separately configured evidence.
- Preserve the one-connection-per-tenant lifecycle, explicit Tally write controls and mandatory incremental synchronization.
- Commercial transactions must not depend on an unrelated accounting queue or lock merely to perform ordinary order/stock work.
- This document introduces no schema migration, CI shortcut, deployment hook or automatic flag activation.
- Fabric-roll functionality belongs to R Joghani, not XL Apparals / StockFlow.
- Universal connector adapters, generic field mapping and independent connector packaging remain deferred.
- Only the authorized integration branch is the working destination; this document does not authorize changes to production branches or production data.

## 10. Related evidence and source contracts

- [Realtime deployment and accumulated installed evidence](realtime-sync-deployment.md).
- [Phase 13 final optimization report and failed performance gate](tally/PHASE_13_FINAL_OPTIMIZATION_CLOSURE.md).
- [Phase 13 production migration and provider gaps](tally/PHASE_13_PRODUCTION_MIGRATION_AND_PROVIDER_VERIFICATION_GAP_ANALYSIS.md).
- [Phase 13A.1 commercial contention evidence](tally/PHASE_13A1_COMMERCIAL_WRITER_CONTENTION_REPORT.md).
- [Native catalogue and projections](../mobile/lib/features/items/catalogue_sync.dart), [protected local store](../mobile/lib/data/catalogue_database.dart), [native draft](../mobile/lib/features/orders/local_order_draft.dart).
- [Native transport](../mobile/lib/core/sync/sync_client.dart), [web transport](../frontend/lib/sync/syncClient.ts), [browser draft](../frontend/lib/sync/localOrderDraft.ts), [service worker](../frontend/public/sw.js).
