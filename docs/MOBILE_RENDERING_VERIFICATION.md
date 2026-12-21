# Mobile rendering verification

## Inventory and finance rendering pass

- Branch `tally-integration`
- Baseline `ccff513949cc73c7787c1647ee4273cc0a2f3471`, installed debug build `0.2.113+147`
- Candidate `2933d92eaadc7a4c39b78d70ef82e49276ba9f00`, installed arm64 debug build `0.2.113+148`
- Candidate APK SHA-256 `8c53a362f3b3ea22c2ae9caf4cb0d8011801b4f95605e030a2575e25c3c2e13a`
- Samsung Galaxy S22 (SM-S901E), Android 16, existing `com.xlapparals.stock_flow_admin.fixture` package upgraded in place against the test backend

Inventory isolates sync progress rebuilds, renders Ordered groups lazily and retains stock tab scroll positions. Imported Tally stock masters render rows lazily. Customer Ledger suspends animation tickers on hidden tabs. The Inventory selection accent respects the platform reduced-motion preference.

| Measurement | Baseline 147 | Candidate 148 |
| --- | ---: | ---: |
| First populated Inventory frame submitted, one online opening each | 780 ms | 589 ms |
| Stock In scroll presentation interval p95, run 1 | 25.05 ms | 25.06 ms |
| Stock In scroll presentation interval p95, run 2 | 16.70 ms | 16.70 ms |
| Stock In scroll presentation interval p95, run 3 | 8.35 ms | 16.70 ms |

Each run sampled Android SurfaceFlinger timestamps for the Flutter surface after two identical swipe inputs on Stock In. Both builds showed 306 total items and 77 Stock In groups. These intervals measure surface presentation spacing. Flutter UI and raster times, actual dropped frames and stable improvement in scrolling remain unverified. The local samples are in `%LOCALAPPDATA%/StockFlow/mobile-rendering-baseline`.

With airplane mode enabled and Wi-Fi disabled, the candidate process was stopped and cold-launched. Inventory displayed the same 306 total items and 77 Stock In groups with the last-synced stock message. The first populated Inventory frame was submitted in 654 ms after Inventory state creation. Android reported a 2,325 ms cold activity launch. Wi-Fi and mobile data were restored, and the same populated Inventory remained visible with the offline message cleared. This exercised retained Inventory on one workspace with a valid session.

The 120-group widget regression verified lazy construction and preserved the visible card through a sync staging notification. Focused Inventory and Tally ledger suites passed 43 cases including that regression. The profile baseline failed during Android build because Gradle ran out of disk space. The supplemental realtime HTTP fallback and invoice rule selection run also encountered a disk-full error while preparing the test runner, so it did not qualify as a complete regression run.

Application-wide performance acceptance remains open. The observed first-content times exceed the 200 ms target. Profile-mode frame timings, cached tab and search latency, image decoding, CPU and memory peaks, and measurements during live updates, large finance workloads and company switching still need qualifying runs.

## Skeleton loading pass

The Flutter app uses one painter for cards, detail sections, ledgers, stock rows, grids, dashboard tiles, lists, settings and image placeholders. The placeholder appears after 120 ms if the view is still waiting. Content and error states can render as soon as they are ready. The painter animates only while its view is visible and motion is enabled. Image placeholders are static to avoid competing with scrolling and decoding.

Orders, Inventory and the customer directory resolve their existing retained lookup before showing a cold-load skeleton. Available cached rows stay visible during background work. Append-style pagination uses placeholders at the end where integrated, including Inventory and the customer directory. Existing page replacement and live operation indicators remain in place.

Automated coverage includes fast-load suppression, static reduced motion and ticker suspension. The realtime-enabled focused run passed 52 checks, including all eight HTTP fallback cases and Sales Rule selection. A separate affected-screen run passed 49 checks, including image preview. The broader dashboard, customer, agent, workspace, financial, dispatch and packing run passed 81 checks with two feature-gated cases skipped in that run.

An opt-in `PERF_LOG` profile build reports Flutter build and raster durations, total frame spans, and counts over the 60 Hz and 120 Hz budgets per 120 rendered frames. Inventory also logs local page-read time and result preparation time separately during initial load. These counters require comparable device runs to establish the rendering bottleneck and the effect of skeletons. Test-runner timing and debug-mode surface intervals do not qualify for the profile targets.

The candidate source commit is `c7707777`. The profile build reached the native library merge after compiling Flutter, then ran out of disk space. The Samsung stayed on debug build `0.2.113+148`. Profile measurements, slow-network and pagination device checks, and installed skeleton acceptance remain open.

The storage review confirmed that the active Gradle home is redirected to D:. Removing seven archived Flutter engine copies from `D:/dev-cache/relocated-gradle-transform-cache` reclaimed 1.17 GiB on D:. The Android SDK manager could not find the two unused emulator images through the redirected SDK path. The workspace approval policy rejected recursive removal of the two image directories, and those packages remain available. The test database, Tally data, backups, keys and prior acceptance artifacts were preserved.

## Samsung profile acceptance and layout correction

Profile build `0.2.113+149` from `c7707777` built successfully after disk space became available. The arm64 APK SHA-256 was `20c11071553ed326f5120515fdd8da1d14f336d475769356e14a7809c82b5e51`. Package and signer verification preceded the in-place upgrade of the existing Samsung fixture.

| Profile build 149 metric | Measurement |
| --- | ---: |
| Online cold Android launch, three runs | 807, 894, 937 ms |
| Online first populated Inventory frame after state creation | 621, 635, 815 ms |
| Retained Inventory read | 593, 614, 787 ms |
| Inventory result preparation | 1.39, 1.28, 4.01 ms |
| Offline first populated Inventory frame | 422 ms |
| Build p95 across individual 120-frame batches | 0.605–5.198 ms |
| Raster p95 across individual 120-frame batches | 2.449–5.475 ms |
| Total frame span p95 across individual 120-frame batches | 5.328–16.505 ms |
| Total frame spans over 16.67 ms and 8.33 ms | 19 and 57 of 2,880 |
| Post-run process PSS point samples | 299–332 MiB |

The frame batches include startup, Inventory navigation and repeated stock swipes. Frame-span counts measure budget violations and do not directly count dropped frames. The retained read dominated first content, and the 200 ms target remains unmet. These tests did not collect a comparable profile baseline from before the skeleton changes.

With both radios disabled, the app cold-started and Inventory displayed 306 items with the last-synced notice. The recording showed no full stock-row placeholders before the retained items appeared, but Stock In, Stock Out and Ordered temporarily displayed zero. The notice cleared while rows stayed visible after reconnection, and the same process obtained a fresh WebSocket ticket (HTTP 200). Show more appended rows below the existing visible cards. The append completed too quickly to verify a painted pagination placeholder. Invoice Setup exercised a genuine online load with a 2.8-second overview request and displayed the old repeated-card placeholder before loading the form.

Commit `2f762d67` changes the placeholders to match the layout of the corresponding screens. Inventory sizing follows the actual 52 px thumbnail and collapsed card. Invoice Setup and Sales Rules share their preferences and rules sections on both loading paths. Orders, lists for customers and agents, analytics, and financial and voucher surfaces use layouts that reflect their content. Inventory hides stock and order count badges until their data is available. The focused suite passed 71 cases with one feature-gated skip.

Profile build `0.2.113+150` from `2f762d67` was signed and installed in place. The APK SHA-256 was `8908cf569908c9857967f19ea24eeabd8a0d50a3d079842d838b6db40ea08772`. Invoice Setup recordings from builds 149 and 150 show the revised preferences, rules, mapping, advanced section and footer. The revised placeholders were visible during the 2.55-second overview request and gave way to the existing live form. No invoice settings were changed.

Build 150 cold-launched with airplane mode on and Wi-Fi off. Inventory showed 306 items with no transient zero stock or order counts and no full inventory skeleton while the authorized local read was pending. The first populated Inventory frame was submitted in 382 ms after state creation. A retained product image appeared offline. After reconnecting, the warning cleared and the same process obtained a fresh WebSocket ticket. Show more increased the displayed Stock In groups from 77 to 117 while the catalogue total stayed at 306. A warm visit to retained Orders and back to Inventory preserved the expanded list of 117 groups.

Recordings and sampled frames are under `%LOCALAPPDATA%/StockFlow/mobile-rendering-profile`. Controlled network throttling, event-driven updates on every open screen, and full visual coverage of all changed layouts remain open. Frame budgets, warm navigation, search, image decoding, and peaks in memory and CPU still need controlled profiling. No accounting operations or company switching were performed during these device checks.

The Customers tab and Imported Masters opened on the same fixture. The Imported Masters summary showed 1,423 customers, 228 stock items, 58 groups and eight units.

## Retained read profiling and secure storage

The Samsung Galaxy S22 ran the same signed ARM64 fixture against the test backend. The comparison used three process-cold starts each with normal connectivity and with both radios disabled. Each run opened Inventory about 1.4 seconds after Android reported launcher readiness, then scrolled down and back and switched to Orders and back. Eligible retained samples read 80 catalogue rows in one page. First-frame time starts when Inventory creates its state. It does not include the Android activity launch.

| Build | Online retained page, ms | Online first frame, ms | Offline retained page, ms | Offline first frame, ms |
| --- | --- | --- | --- | --- |
| 152, baseline `0407136e` | 756, 928, 882 | 785, 955, 910 | 403, 413, 450 | 466, 474, 509 |
| 153, timing instrumentation | 1,023, 696, 969 | 1,048, 727, 995 | 425, 397, 417 | 483, 453, 467 |
| 154, shared secure read | 164, 515, 195 | 182, 551, 222 | 117, 134, 138 | 148, 168, 185 |
| 155, dedicated Android read queue | 126, 222, 84 | 151, 243, 107 | 151, 137, 138 | 184, 186, 188 |

In the three instrumented baseline online reads, opening or reusing the database took 7.5–8.2 ms and entry to the read transaction took 2.7–8.4 ms. Metadata, count, row retrieval and decoding together took 10–19 ms. Entitlement checks took 665–1,002 ms. An in-memory SQLite query-plan check using the catalogue schema confirmed index searches for owner and slot counts, descending item pages, category pages and exact QR lookups. The installed secure storage plugin initializes Android encrypted preferences during both its key-existence check and the subsequent read. The catalogue checked its stored grant anchor and installation identity in separate calls, contending with protected projections and session activity on the plugin's serialized worker.

The retained reader shares one in-flight read of the two entitlement values. Android uses a dedicated background task queue to read those values from the existing encrypted preferences file. The reader opens the encrypted preferences for each batch, rejects missing key material and never creates missing keys. Each projection checks its original grant, authority, cursor and binding against a fresh Android boot and elapsed-time sample. SQLCipher, stored state, cursor publication and account cleanup are unchanged. The change applies to callers of the shared retained authorization path, including Inventory, catalogue images and protected catalogue projections. The table measures Inventory specifically.

Build 155 was built from the mobile source in `e1cacfa7`. Its package name and signer were verified before the existing fixture was upgraded in place. APK SHA-256 `8b436579a661311606862fa9eca74cfcd9332d6e729a31d6a34322bc48ae576a`. On build 155 the Android cold-launch times were 1,151, 805 and 875 ms online and 819, 804 and 818 ms offline. Median first Inventory content improved from 910 to 151 ms online and from 474 to 186 ms offline. One of the three online runs exceeded the 200 ms target.

Build 155 reported nine 120-frame Flutter timing batches. Build p95 ranged from 0.55 to 3.74 ms, raster p95 from 2.64 to 5.20 ms and total span p95 from 4.65 to 13.27 ms. Across those batches, 21 of 1,080 total spans exceeded 16.67 ms and 70 exceeded 8.33 ms. A separate comparable 12-second trace on builds 154 and 155 sampled peak RSS of 305.1 and 304.7 MiB, consumed 7.240 and 6.656 CPU core-seconds and reached 203% and 206% of one core in the busiest 250 ms bucket. Each trace exposed only one Flutter SurfaceView frame transaction in Android FrameTimeline. That coverage cannot establish the Flutter dropped-frame rate. [Android FrameTimeline reference](https://perfetto.dev/docs/data-sources/frametimeline)

The repeated timing logs and measurement script are in `%LOCALAPPDATA%/StockFlow/mobile-retained-profile`. The signed builds and traces are in `D:/dev-cache/stockflow-development-builds/mobile-retained-profile`. Application-wide acceptance remains open. A single retained session and Inventory workload do not establish the warm tab, search, rendering, live event or company-switching targets for other modules.

Focused disposable SQLite backend tests passed 55 cases covering change feeds, authorization, customer scope, local-order submission and draft ownership. The web ran 27 sync and invoice tests. The Windows connector passed 17 fleet tests, with the opt-in loopback bridge skipped. Those suites exercise fixture data and do not establish installed commit-to-visible latency.

On the build 155 source, 42 focused Flutter checks passed across agent routing, skeletons, WebSocket and HTTP recovery, Sales Rule selection, workspace safety and image decode sizing. Eight offline entitlement checks passed, including coalescing concurrent reads, tamper rejection, exact expiry, reboot, credential replacement and fail-closed Android key failure. The separately enabled local-catalogue image-retry and Android customer disconnect tests also passed. The customer test now selects its Android variant explicitly so enabling the two catalogue and directory flags exercises the case on the Windows development host.

The fixture was left online for operator agent sign-in. Physical agent sign-in, QR scanning, stock changes during order entry, submission recovery, permission revocation and company switching still need installed acceptance. The test pass used no new live commercial or accounting transactions. Controlled slow-network and full-layout skeleton verification, image decode traces and application-wide commit-to-visible measurements remain open.

## Application-wide acceptance follow-up

The source audit traced which screens use the shared retained entitlement read. The matrix records capabilities and the scope of the evidence. The Inventory measurements above are the only repeated before-and-after profile samples in this report so far.

| Surface | Local rendering and authorization | Realtime and loading behavior | Evidence and remaining acceptance |
| --- | --- | --- | --- |
| Orders and detail | Authorized history and specific order details use protected projections. Drafts are scoped to the customer, account and workspace. Some server-only filters still require a live result. | History and detail observe their order projections. Existing ready content remains available while its publication is valid. | Historical installed retained Orders. Profile tab and search targets, ordering during live updates and commit-to-visible timing remain open. |
| Customers, profiles and order customer picker | Directory and retained profiles reuse the protected store. The profile route can resolve an independently authorized ledger before choosing its layout. | Customer publications update visible details. The customer picker observes directory changes. | Historical installed retained profile. Flutter tests cover published profile updates and the Android disconnect case. Repeated profile, picker and local search timing remain open. |
| Items, Inventory and images | Catalogue pages and QR queries are indexed and scoped. Authorized photo files follow catalogue reference and entitlement checks. | Catalogue and image revisions drive updates. The placeholder painter and incremental pagination remain available. | Installed Inventory profile evidence above. Historical installed retained photo and typed QR lookup. Camera QR, controlled image decoding and actual dropped frames remain open. |
| Customer and supplier ledgers | Admin customer history uses an exact authorized ledger target and stored revision. Agent ledger authorization is checked live. Supplier and customer outstanding coverage depends on the exact projection and query. | Ledger views respond to finance publications. A mounted voucher or ledger rejects stale context. | Historical installed unopened customer ledger. Flutter covers mounted invoice and ledger changes. Repeated retained ledger timings, supplier screens and installed commit-to-visible latency remain open. |
| Invoices and vouchers | Exact authorized retained documents are available within their lease after a network failure. Operations that create, approve or share live financial records retain their existing authorization. | Voucher review observes relevant publications. Historical workspace access is fenced by scope. | Historical installed retained itemized invoice. Live invoice update, view lifecycle and profile frame timing remain open. |
| Receivables, payables and outstanding | Authorized customer summaries and bill pages can use the protected finance projection. Some report aggregates and date-filtered reports require live data or an exact previously viewed result. | Reports use their financial publication and scope checks. The broader data viewer can wait for unrelated live requests. | Focused financial panel coverage. Measure each report separately with a representative dataset and complete installed supplier and receivables acceptance. |
| Packing and dispatch | Retained order detail provides read-only status where authorized. Packing and dispatch operations use the live workflow. | Order-detail sync and relevant invoice updates are handled by existing listeners. | Previous Flutter packing and dispatch checks. Installed packing, partial packing, dispatch and commit-to-visible tests remain open. |
| Imported Tally masters | Retained eligible parts use protected references. Connection discovery and parts outside retained coverage can depend on the API. | Refresh follows relevant master publications. Cold loading uses a master-specific placeholder. | Historical installed online Imported Masters and focused Flutter coverage. Offline coverage of each tab, retained lookup latency and live-master updates remain open. |
| Sales Rules and Invoice Setup | The first configuration load uses the server. A synchronized view does not extend offline access to configuration editing. | Sales Rules observes its configuration signal. Invoice Setup loads its overview and stock mapping through the current live sequence. | Historical installed Invoice Setup layout and focused rule tests. Controlled slow network, open Invoice Setup refresh and profile measurements remain open. |
| Dashboards and reports | Eligible previously viewed Analytics ranges can reuse a scoped lease and a subset of measures. Other reports can require a live query. | Analytics observes related commercial signals. Placeholder shapes reflect metric sections. | Historical installed Analytics cache. Range-specific benchmarks, local search and reliable frame sampling remain open. |
| Agent and assignment workflows | Agent customer and item access is backend-scoped. Agent full profile administration and assignment writes require live authorization. | Relevant catalogue and customer publications drive scope changes. | Backend and Flutter role tests cover permissions and navigation. The identified active account still needs successful test-server authentication. Reassignment, expiry, camera QR and interrupted submission recovery remain open on the Samsung. |

Customers, Orders and the order customer picker previously waited 400 ms before reading local matches. The retained path now starts immediately. The existing delay remains for API fallback and screens that require a live search. Profile logs distinguish retained and live search frames without recording search text.

The signed Samsung fixture was upgraded in place to build `0.2.113+157` from `9f3e2290`. The APK SHA-256 was `23ddd8c3dfe65bda5b13aaa1508733bb048c36c0d872291ca9fe4de12463c4df`. With the retained admin workspace loaded, six input-and-clear repetitions per surface produced the following results. Timing starts at Flutter's input callback and ends at the submitted result frame. The 12-sample nearest-rank p95 equals the maximum. None of these results used the live fallback.

| Retained search | Samples | Median | p95 | Worst | Within 100 ms |
| --- | ---: | ---: | ---: | ---: | ---: |
| Customers | 12 | 77.5 ms | 116 ms | 116 ms | 9 |
| Orders | 12 | 123 ms | 210 ms | 210 ms | 1 |

Logs are in `%LOCALAPPDATA%/StockFlow/mobile-application-acceptance`. The previous build's configured 400 ms delay establishes a minimum wait before the local read. It is not a measured end-to-end baseline. The retained search target remains open, especially for Orders. The order customer picker still needs a qualifying timed device run.

The Samsung's sign-in log recorded repeated HTTP 401 responses followed by a successful admin sign-in. The app previously mapped the backend's generic rejection to “Wrong password.” The app now describes the rejection without attributing it solely to the password or revealing account status. A read-only lookup of the operator-identified test account confirmed an active agent profile, active user, active company and a configured password. The test API uses in-memory mail, so the normal recovery endpoint cannot deliver a reset email in this environment. No credential was inspected or reset.

Focused Flutter coverage passed 54 cases across the search and role flows, skeletons, entitlements and financial panels, with one local-finance gated case skipped. A separate run with the sign-in message regression passed 29 checks. Eight disposable backend tests passed for hosted agent identity and password recovery. These checks do not establish a successful sign-in for the attempted agent.

The new-agent reproduction showed that the isolated restore middleware admitted only the designated administrator's email and rejected agent requests before the password check. The test API deployment now admits the two identified active agents through an explicit user-ID list. Normal password verification and session rotation still apply. Their test access covers profile, authorized reads and sync tickets. Agent writes and administrative routes remain outside this approval. After restart the public test health endpoint returned HTTP 200. Tests against the installed middleware verified forwarding for both enrolled agents and rejection of an unlisted login and agent writes. Physical sign-in with the operator's password remains pending.

The subsequent signed agent session reached order submission and received HTTP 403 from the restored test gate. The gate now forwards `POST /api/orders/submit-local-draft/` for enrolled agents. Installed middleware checks passed for that route and continued to reject generic order creation, dispatch and invoice writes. Public test health returned HTTP 200. Eleven disposable backend cases passed for local submission and draft ownership, including rollback on price or stock failure and one reservation after retrying a lost response. No live test order was submitted by the verification. The existing local draft reserves stock only at successful server submission, while adding to a server-backed draft reserves immediately.

Build `0.2.113+158` gives agents a single order summary with all items, fulfillment progress, history and the existing Edit action. The Samsung agent session showed Order items and Edit, with no Packing or Dispatching tabs. The APK SHA-256 was `8a25aa21b9726207a9c39c34e7acfb67fa5d35440077414149cefa926acce811`. Fourteen focused Flutter tests passed. The test gate now forwards the existing scoped agent draft and edit routes, including quantity and size changes. Deployed middleware checks confirmed packing and dispatch remained restricted. No business changes were made to the order opened on the phone.
