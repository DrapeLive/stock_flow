# Offline and realtime laptop verification

15 December 2026 · **Production NO-GO.**

The laptop fast-forwarded only `tally-integration` from `77a4dec7c43afe64ee98f571c8d11ca13b10e10c` to `f074faae867aa8c139799e9b66b2a1d448a4bee8`. The existing laptop edit to the Phase 13 closure remained in place. This pass adds an uncommitted patch identified by the SHA-256 of the local `offline-realtime-laptop-source.sha256` manifest, `2e5c949955a282a9da0b49410e8de6c7d58e0c5f44222c6c775adb0995f46659`. PostgreSQL guard checks stayed active. No production or Tally operation was part of the pass.

## Dependency propagation

Customer renames now publish a workspace-scoped change that reaches users authorized for an affected order. This includes an agent who still owns an order after the customer was reassigned. Agent username changes reach the affected agent and administrators. The customer and order projections read the current labels through the existing authorization filters. Events contain record identifiers rather than names.

Up to 100 affected records fit in one delta. If a rename and its related changes exceed that bound, the server returns an explicit projection reset without advancing the client's cursor. The client rebuilds only the affected projection through the existing signed, paginated snapshot and catch-up path. A regression for 105 related customers and orders verified every row after rebuilding. A scope version change ensures that projections retained by previous releases refresh their labels on reconnect. The app retains the existing screens and edit workflow. [Regression](../backend/apps/sync/tests.py) · [Projection](../backend/apps/sync/directory.py)

## Automated checks

| Check | Result |
| --- | --- |
| Reviewed backend commit on disposable PostgreSQL 18 | All 39 sync tests passed, including the supplier fixture that required PostgreSQL integrity guards. |
| Backend with the rename changes | All 41 sync tests passed. New cases cover an order retained after customer reassignment, tenant isolation, and the 105-row reset and rebuild. |
| Flutter fallback with `REALTIME_SYNC=true` | All 3 cases executed and passed. The first laptop attempt stalled because the widget test awaited real Hive I/O in fake time. Running the test I/O on the real clock corrected the harness. |
| Standard Flutter suite and analysis | 460 passed, with the three opt-in cases skipped as expected. Targeted analysis of the changed native client and transport test reported no issues. SDK Flutter 3.47.4 and Dart 3.13.3. |
| Full Flutter suite with the flag forced on | 439 passed and 24 unrelated widget cases failed the pending-timer assertion. The abandoned-drafts example reproduced on the pinned client's source. The supported default suite and the dedicated realtime tests are the passing gates for this pass. The broader flag-on harness still needs cleanup. |
| Web | All 124 tests passed. TypeScript checking passed. |

## Physical Android verification

Catalogue Test `0.2.74+85` ran on a Samsung SM-S901E with Android 16. Only `com.xlapparals.stock_flow_admin.fixture.catalogue` was installed. The APK package and signing certificate were checked against installed build 84 before `adb install -r`. Its first-install timestamp survived. APK SHA-256 `d394c571d270dd29e2c46c91172f51ff6b61c3e1b84aae83b52a23b149ee6061`. Signing certificate SHA-256 `331ee202c6fd1e372f399592b0ae0aedae136fcca191f66e0a874284a0eff444`.

The build enabled `REALTIME_SYNC`, `LOCAL_CATALOGUE`, `LOCAL_DIRECTORY`, `LOCAL_ORDERS` and `LOCAL_FINANCIAL` against `http://127.0.0.1:19081`. The device fixture used `stockflow_desktop_acceptance`, Brand 9, standalone dataset 11, revision 1. The scratch build contains the same functional client changes as the working tree. Three lint-only brace additions followed the build. The app was built in an isolated source copy after a parallel build and test run conflicted in Flutter's generated plugin registration.

| Case | Installed result |
| --- | --- |
| Retained draft and offline restart | The immediate disconnected restart after upgrade could not populate the orders list. After warming the same fixture, a later force-stop and restart with the only API route removed reopened the saved draft with one set, three pieces and ₹300. The device's other network settings were unchanged. |
| Authoritative conflict and uncertain retry | The unstocked item returned HTTP 409 and the draft stayed editable. The isolated stock API supplied one set. The test proxy dropped the HTTP 200 after the server committed. The phone displayed the unconfirmed draft, retained it through force-stop, and retried it through Place Order. The retry returned order #18. Before and after the retry the database showed one receipt and one one-set reservation for #18. Stock returned to zero. |
| Customer deactivation | An authenticated second HTTP client deactivated one dummy customer at cursor 1144. The already-open picker removed the row on its first inspection without navigation or manual refresh. This proves one installed device receiving a change committed by another API client. |
| Ticket 503 and restored transport | The proxy returned ticket HTTP 503 before the first handshake. The phone completed the authenticated workspace and changes requests over HTTP and displayed the fixture orders. Subsequent ticket failures continued to allow HTTP catch-up. Returning to the direct route produced ticket and changes HTTP 200. |
| Rename visible on Orders | With the updated disposable API running, a customer rename produced dependency event 1146. The mounted existing Orders card displayed the new label on #18. The original dummy name was restored through the same API. |
| Two installed devices | OPEN. A single physical device was attached. The second authenticated HTTP client does not qualify simultaneous installed-device delivery. |

Evidence includes the `offline-realtime-laptop-` logs, APK hash, and `android-offline-drafts-85`, `android-unconfirmed-after-restart`, `android-confirmed-retry`, customer-removal and rename screenshots in `D:\dev-cache\stockflow-development-builds\local-catalogue-acceptance`. The installed flow used one dummy order. No packing, dispatch, invoice or accounting action was initiated.

The [evidence manifest](evidence/offline-realtime/2026-12-15-laptop.sha256) identifies the specific logs and screenshots behind these results.

The release register still requires a second installed device, broader offline and PWA coverage, remaining storage and authorization cases, and the existing performance, installed provider, migration and rollback gates. This pass changes no feature defaults or schema. [Mandatory release gates](OFFLINE_REALTIME_RELEASE_GATES.md)

## Follow-up · 16 December 2026

The signed Samsung fixture was upgraded in place from build 91 to `0.2.81+92` with its test API tunnel disconnected before installation and throughout first launch. The APK SHA-256 is `a580c94ddd0b5350833d70cd1d6f5852387e93c5df28c9621277cdf14ef54037`. The package and signing certificate matched the previous fixture, the app ID was preserved, and the Orders screen showed Company A's retained order #21 on the first offline launch. This qualifies that installed upgrade path for the retained orders list.

An Android cold start can have Wi-Fi while the test backend is unreachable and the live workspace is still unknown. The finance panel now reads only the authorized retained workspace during that interval and waits for a verified live workspace before requesting reports. With the tunnel removed and the fixture force-stopped, the Samsung reopened an authorized Company A customer and displayed the retained INR 367 pending-bill observation and aging. It showed incomplete activity coverage and kept the unavailable closing balance explicit. The workspace refresh still hides retained finance while switching. The focused Flutter test verifies the offline path makes no report request and clears the view during resynchronization.

Evidence files `android-92-immediate-offline-upgrade.png`, `android-92-cold-customer-finance.png` and `flutter-financial-cold-focused.log` are in the isolated `phase13-tally-testing\annual-switch-20261216` directory. A second physical device, expiry and revocation across installed sessions, standalone PWA offline acceptance and a full physical workspace and role matrix remain required. Production remains **NO-GO**.

Build `0.2.82+93` was installed over the same Samsung fixture and signed with the same certificate. APK SHA-256 `8e60bcf8238467ebbb76c3703f78bf5d9f4eb188f8e4cb9280a62ee7e4d2f179`. After an authorized online customer-profile read, a cold offline restart displayed its retained address, PIN code and GSTIN. Android stores the opened profile's permitted fields in the existing bounded SQLCipher detail cache, keyed by account and exact workspace revision, with a lease no longer than 15 minutes or the customer's existing authorization. Cache misses fall back to the minimized customer directory. Client reads recheck the current customer lease and workspace. Denials and customer projection changes invalidate the detail. The screenshot is `android-93-customer-profile-offline.png`.

An offline note-only draft was created in Company A through the existing order form. The phone was force-stopped while disconnected. The Drafts list reopened the saved draft and restored the note without a server submission. Company A still had one server order and shared stock remained 33. The fixture keeps this local draft for acceptance. The `android-93-offline-draft-cold-list.png` and `android-93-offline-draft-restored-content.png` captures show both states.

Flutter and web can find an earlier locally stored draft when the same account returns to the same financial dataset in a newer revision, after checking current customer access. The original operation is retained. An unconfirmed submission remains bound to the revision where it was attempted and requires resolution before it can be edited or retried from a newer revision. The IndexedDB regression covers prior, future, different-company and different-account lookups. Physical cross-company draft reactivation still needs a new controlled round trip. The final native source tightens prior-revision selection beyond the build 93 snapshot. Main-path draft restart and retained profile behavior were exercised in the build.

The web suite passed 125 tests and TypeScript. The focused Flutter run passed 45 with realtime enabled, plus the separately executed financial-cache opt-in test. PostgreSQL passed all four order submission tests in the preserved disposable test database. The application-wide matrix for product images, remaining customer and reference surfaces, dashboard, installed PWA, realtime refresh and migration is still open.

### Installed Analytics and Inventory follow-up

On the Samsung, the existing Analytics screen initially failed after a cold restart with the test API disconnected. Build `0.2.83+94` retained the last authorized date range's order counts, trend and dispatch metrics in the existing SQLCipher store. The summary uses the exact account, business and workspace revision and expires within 15 minutes or at session expiry. It displays a last-synced timestamp. Order values and leaderboards stay out of this snapshot. The phone showed the one dispatched order while offline and restored the current live report and PIN-locked totals on reconnection. The screenshot is `android-94-analytics-cold-offline.png`. APK SHA-256 `e0025a61b490078f3ba2d872fb3e289f759f4a041deceacf4fded2b286a46372`.

Build `0.2.84+95` reused the same Samsung fixture package, signer and app ID. With the API tunnel disconnected before cold launch, an unmatched Inventory search showed the normal empty result and the last-synced stock notice. The matching search found the isolated product and showed 33 sets for its retained variant. Both screenshots are `android-95-stock-search-empty-offline.png` and `android-95-stock-search-match-offline.png`. APK SHA-256 `992943c46ffb04576f7fa92ccce37b09c795bc2a852eb8f341f396a7ae33e393`.

The authenticated Chrome tab reloaded dispatched order #21 and the same fixture product offline with the order-enabled service worker active. The tests confirmed a new document and offline browser state. The first matching checks were 359 ms for Orders and 366 ms for Inventory after the reload command returned. Automatic approval review blocked opening the isolated test origin in Chrome on the Samsung. Standalone installation remains open. Evidence is in `browser-offline-dispatched-order.log` and `browser-offline-stock.log`.

The full realtime-enabled Flutter suite reproduced 22 pending-timer errors before fixture cleanup. The affected widget tests now unmount their screens and stop the authenticated background services before Flutter checks for remaining timers. The full suite passed 471 cases after cleanup, including the new Analytics workspace-visibility control. The opt-in finance case ran and passed separately with local storage flags enabled. A subsequent source guard hides an earlier retained Analytics range when the selected range changes. The final 30-case Inventory and Analytics regression passed with that guard. The installed Analytics control used the range warmed online. The logs are `flutter-realtime-full-follow-up.log`, `flutter-realtime-acceptance-final.log`, `flutter-final-stock-and-analytics.log` and `flutter-financial-cold-focused.log`.
