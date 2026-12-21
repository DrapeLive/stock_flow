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

## Signed Samsung agent profile comparison

The existing enrolled agent session exercised the single signed Galaxy S22 fixture on the persistent test backend. The baseline was `d9537300`, build `0.2.113+162`. The measured candidate was `07ad1dc0`, build `0.2.113+163`, APK SHA-256 `298ebdbb6d2baaf8854527ab009682decade6b6056b0e67a91a40d1a21947744`. Both were ARM64 profile builds with the same local projections and realtime enabled. Each build ran eight process-cold samples per network mode. The sequence opened Orders at startup, then Customers, Items, Stats and Orders. The offline runs had both radios disabled and no active default network. The original radio settings were restored.

First-content timing covers screen state creation through Flutter's first populated frame submission. Android launch timing is separate. Values are median / nearest-rank p95 / worst in milliseconds. With eight samples the nearest-rank p95 equals the worst, so these samples do not establish a stable tail estimate. The existing 200 ms cached-screen, 150 ms cached-tab and 100 ms local-search targets remain in effect.

| Measurement | 162 online | 163 online | 162 offline | 163 offline |
| --- | ---: | ---: | ---: | ---: |
| Android cold launch | 840.5 / 887 / 887 | 841.5 / 955 / 955 | 831 / 848 / 848 | 820 / 848 / 848 |
| Orders, first populated frame | 590.5 / 633 / 633 | 565 / 602 / 602 | 563 / 627 / 627 | 567 / 602 / 602 |
| Customers, first populated frame | 172.5 / 233 / 233 | 154 / 208 / 208 | 144 / 161 / 161 | 147 / 167 / 167 |
| Items, first populated frame | 115.5 / 136 / 136 | 116.5 / 215 / 215 | 138.5 / 154 / 154 | 136.5 / 152 / 152 |
| Stats, first populated frame | 51.5 / 453 / 453 | 31.5 / 71 / 71 | 30.5 / 38 / 38 | 31.5 / 40 / 40 |
| Items, authorized local read | 97.0 / 114.6 / 114.6 | 91.2 / 197.5 / 197.5 | 108.4 / 121.4 / 121.4 | 107.0 / 122.9 / 122.9 |
| Orders, first authorized local read | Not instrumented | 551.2 / 589.9 / 589.9 | Not instrumented | 551.9 / 588.9 / 588.9 |

The fixture read 57 retained catalogue rows per Items opening. Orders now defers filter options until filters open. Over eight online restarts the startup `GET /api/customers/` count dropped from eight to zero. The isolated fixture returned 46,772 bytes per request in the baseline. View-status and order-list requests were still observed during startup. Cold Orders remains over target in both modes. Its measured local path includes SQLCipher opening, waiting for the store, entitlement validation, SQL and row decoding. The additional online retained read had a 162.6 ms median and a 236.0 ms maximum. These measurements prove that the cold path is dominated by the retained read, with its internal cold-start split still open. Warm read time does not establish tab-to-visible latency.

The largest endpoint PSS sample in this sequence was 357.0 MiB on 162 and 350.2 MiB on 163. These are process snapshots after the sequence, with no claim about peak memory or peak CPU. None of these short sessions filled a 120-frame profile batch. Raw redacted timing records are under `%LOCALAPPDATA%/StockFlow/mobile-application-acceptance` in `build162-agent-profile-20261221-082926.json` and `build163-agent-profile-20261221-083834.json`.

A separate warm build 163 run reopened an existing authorized order and an assigned ledger five times online and five times offline. Order detail first-content time was 112 / 126 / 126 ms online and 119 / 134 / 134 ms offline. The agent ledger took 1,440 / 1,511 / 1,511 ms online. No offline agent ledger read produced an accounting-content frame, consistent with its live authorization requirement. The device retained the order summary during the disconnection.

The warm route loop and Inventory scroll produced 33 Flutter batches of 120 frames. Per-batch p95 ranged from 0.64–7.71 ms for build, 2.07–6.31 ms for raster and 4.67–14.59 ms for total span. There were 39 out of 3,960 total spans over 16.67 ms and 230 over 8.33 ms. These are Flutter frame-span counts. Android dropped-frame classification is still pending. Six process samples taken during the scroll reached 111% of one CPU core and 350 MiB resident memory. These maxima cover the sampled points. The raw detail and frame files are `build163-agent-details-and-scroll.json` and `build163-agent-session-frames.json`.

The same change removed the duplicate completeness count on unfiltered retained ledger pages and removed a third encrypted authorization lookup after the existing before-and-after history checks. Display uses the earlier verified entitlement deadline. Imported Masters starts its independent retained stock and units reads together. The initial master connection and customer-group fetches still await the network. These source corrections have no installed admin performance comparison yet.

During feature-enabled regression testing, session restoration could clear the customer after the build chose the profile layout, causing a null assertion. Commit `4f070f2f` resolves the session before choosing the layout. A test exercises both publication refresh with content retained and disconnect with unauthorized live data cleared. Signed build `0.2.113+164` from that commit was installed in place. APK SHA-256 `4664df2ac918f095959b9fa9ece2ed429773b12c0af16bd094ccb3a533a129a1`. The existing agent session reopened an assigned customer ledger, emitted the populated-frame marker and obtained a WebSocket ticket. The smoke evidence is `build164-agent-smoke.json`. The ticket shows authorization for the connection. End-to-end committed change delivery and latency remain open.

### Module acceptance by evidence

| Surface | Local, offline and security | Realtime, loading and physical acceptance |
| --- | --- | --- |
| Orders and order details | Protected active-workspace history rendered after process restart online and offline. Warm detail met 200 ms in five samples per mode. Cold list target failed. Warm tab-to-visible and local search target remain open. | Agent order summary and existing purchase order PDF verified in earlier signed builds. Order and packing regression suites pass. Live order publication latency and actual dropped frames remain open. |
| Customers, profiles and order customer picker | Agent Customers populated on every measured cold offline sample. Profile detail and picker follow the leased directory and scoped live fallback. | Mounted profile updates, retention during refresh and live-data removal on disconnect passed with local directory enabled. Physical picker and profile performance remain open. |
| Customer and supplier ledgers | Admin customer history uses the verified retained ledger target. Agent customer statements require live authorization. Supplier offline eligibility depends on the projection. | The installed agent opened an assigned ledger online. Live ledger publication timing and repeated admin and supplier runs remain open. |
| Items, variants and Inventory | Authorized retained Items populated on every online and offline sample. An online run exceeded 200 ms. Prior installed photo and pagination checks apply to their recorded builds. | Physical camera QR, concurrent stock changes while scanning, per-image decode timing and frame classification remain open. |
| Invoices, vouchers and purchase order PDFs | Financial documents use exact scoped versions with lease-checked fallback. The purchase order form uses the authorized order endpoint. | Installed build 162 verified purchase order PDF preview and the Android share chooser. Voucher publication regression passed. Voucher detail still waits for the network and refresh can temporarily hide previous content. Installed live invoice and voucher update timing remain open. |
| Receivables, payables and outstanding | Authorized projections permit retained reads where complete. Missing or unsupported report coverage remains distinct from verified amounts. | Focused finance panel coverage exists. Installed large-data timing, supplier reports, commit-to-visible and native Tally detection remain open. |
| Packing and dispatch | Existing live write controls retained. Agent uses its own order summary. | Flutter regression passed. Installed partial packing, dispatch and concurrent connected updates remain open. |
| Imported Masters | Eligible stock, units and group reads share the protected path. Initial connection and customer-group requests still wait on the network. | Flutter screen coverage passed. Earlier installed screen opening exists. Per-tab offline, slow-network, pagination and realtime timing remain open. |
| Sales Rules and Invoice Setup | Existing rules and permission checks retained. Some configuration views require live data. | Flutter rule selection and invoice setup coverage passed. Earlier installed skeleton observation exists. Changed-rule updates and controlled slow-network timing on the current build remain open. |
| Dashboard and Stats | The installed agent received its own live analytics. Previously viewed report ranges can show a retained subset within the scoped lease. | Stats opened in all cold online and offline samples. Offline totals and top lists remain live-only. Commit-to-visible latency and cached-tab timing remain open. |
| Agent, assignment and other reference flows | Installed agent session restored offline and retained its scoped Orders, Customers and Items. Entitlement expiry, boot, replacement and scope behavior have automated checks. | Sign-in, navigation, own Stats and assigned customer access observed on signed builds. Agent offline submission, interrupted retry, reassignment, denial after revocation, company switch and timed entitlement expiry require live acceptance. |

### Regression runs and release status

- Flutter affected-screen suite on `07ad1dc0` had 104 passes and one local-directory case skipped with its flag disabled. The feature-enabled customer suite on `4f070f2f` passed all three cases. The separate realtime-enabled suite passed 19 cases, including HTTP catch-up, a 503 ticket response and interrupted sessions.
- Backend disposable SQLite suite passed 50 cases across order submission, stock reservation, ownership, editing, agent analytics, snapshots and WebSocket consumers. This is no substitute for PostgreSQL concurrency evidence.
- Web passed all 181 tests with two workers. A catalogue wake test timed out on the initial run while other suites were active. Windows connector passed 707 tests and skipped two live-fixture cases on its rerun. Two transport timing assertions failed on the first concurrent run and passed both the focused retry and full rerun.
- Earlier skeleton checks and the current automated reduced-motion, pagination and hidden ticker tests remain scoped evidence. Current-build controlled network latency, visual placeholder coverage on every screen, actual dropped frames and sustained CPU/raster measurements remain open.
- Overall acceptance remains open. A second authorized client and approved product transactions are needed to measure actual committed changes across the live agent and administrator views. Physical QR also needs an operator and an authorized item code. Company activation, permission revocation and accounting scenarios retain their separate authorization and isolation requirements.

## Cold retained Orders and search follow-up

The Galaxy S22 ran the signed fixture with its existing agent session. Builds 168 and 170 used that same session and retained workspace, with eight process-cold runs per connectivity mode. The offline runs confirmed no default network, and the original radio settings were restored. Earlier builds used a separate run sequence.

Build `0.2.113+168` came from `272e2e4f` and measured the read stages. Build `0.2.113+170` is the candidate from this change. Its APK SHA-256 is `4a544cab22b291450643e66d49bca0522e5718b6ddeab04a0f543cd3999c246e`. Package identity and signer were verified before upgrading `com.xlapparals.stock_flow_admin.fixture` in place.

The baseline waited about 420–490 ms for the protected store on cold reads. The key lookup and SQLCipher opening accounted for most of that time. Queries generally took a few milliseconds. The candidate starts opening the existing database while session storage initializes and shares the same pending connection with all authorized readers. Android uses the existing encrypted-preferences read queue to retrieve the database key, with the regular storage provider available for compatibility. The protected store still rejects an unavailable key for an existing database and each retained read still verifies the entitlement before returning any records.

| Metric (median / nearest-rank p95, ms) | 168 online | 170 online | 168 offline | 170 offline |
| --- | ---: | ---: | ---: | ---: |
| First retained Orders frame from screen state creation | 603.5 / 787 | 225 / 405 | 585.5 / 613 | 217.5 / 260 |
| First retained Orders frame from Flutter startup marker | 908 / 1,093 | 669.5 / 861 | 909.5 / 932 | 678 / 735 |
| Android cold activity launch | 863.5 / 905 | 992.5 / 1,088 | 877.5 / 881 | 1,011 / 1,049 |

With eight samples, each p95 is also the sampled worst case. Flutter submitted populated Orders earlier in both modes while Android reported a slower activity launch. The 200 ms screen target remains open. The remaining cost is opening the encrypted database and validating the entitlement, with variation when other startup reads are active.

The first candidate, build 169, exposed a separate search problem. Each keystroke queued a protected read. Its trace showed a rapid input burst waiting for three obsolete entitlement checks, with the last read waiting 219 ms just to enter the transaction. Build 170 skips superseded queued reads before checking entitlement or querying. The original timing script could leave text in the search field after the keyboard shortcut, so those samples do not qualify as a matched comparison.

On build 171, which uses the same Orders code, a follow-up verified the exact field value after each input and used the app's Clear control. Six four-character entries had a median of 139 ms and a worst result of 156 ms. Six clears had a median of 104.5 ms and a worst result of 119 ms. All 12 samples used retained search. The 100 ms target remains open. An entitlement check already in progress can still delay the latest read. Live fallback retains its debounce. The controlled trace is `build171-agent-orders-search-verified-20261221-104801.json`.

Twenty-six focused Flutter checks passed across protected storage, offline entitlement, Orders tabs, filters and card rendering. The logout regression also verified that the prewarm callback is not called after definitive sign-out. Raw timing records are under `%LOCALAPPDATA%/StockFlow/mobile-application-acceptance` in files beginning `build168-admin-orders`, `build169-admin-orders` and `build170-admin-orders`. The filenames use the shared Orders route label. The profile and agent navigation confirmed the active agent role. This pass used no live commercial or accounting writes. A matched administrator comparison and full application acceptance remain open.

## Retained voucher document refresh

The active voucher route checks for the exact authorized retained document before requesting it online. A verified retained document can render while the online read runs. A publication refresh keeps the last visible document through the read while its entitlement remains valid. Workspace changes and customer access changes discard the visible document and require a new authorized result. PDF actions still request current online data.

Nineteen focused Flutter checks passed across the voucher, customer ledger and protected storage tests. The delayed-publication regression kept the previous voucher visible until the replacement was available, then verified that changing the workspace immediately removed it. The existing lease expiry test passed.

Profile build `0.2.113+171` was installed in place after package and signer verification. APK SHA-256 `5d2f6e418282559424128d5f119d5bc93ad86ae6332ad935a0102cdd6a35cf30`. The retained agent session, WebSocket ticket and Orders search were observed. The signed-in agent is outside the eligible retained financial scope, so the physical retained voucher check still needs an administrator session. The existing agent ledger path requires live authorization. The server projection, the native retained target and the background ledger worker currently restrict retained statement history to administrators. Agent enablement needs assignment-scoped history eligibility and installed revocation, expiry and workspace-isolation evidence.

## Offline detail access and navigation gate

Production acceptance requires opening previously unopened authorized details offline, preserving current content during normal refresh, enforcing revocation and expiry, and testing tap-to-content and commit-to-visible on the signed physical fixture. The target is 50 ms tap response, 100 ms transition start, 200 ms for cached detail content, 150 ms for cached tab switches, 100 ms for local search, and two seconds from StockFlow commit to visible. Tally detection and reconciliation are measured separately. Cold and warm runs, large records, offline mode, active synchronization and workspace changes require their own evidence.

The candidate server publishes exact, verified ledger history targets for active agents within the existing assigned-customer scope. A one-time agent projection generation change allows existing clients to catch up. Administrator projection generations are stable. The client uses its existing protected backfill and validates the retained target before reading. Agent document responses retain the server's existing redactions. Assignment removal invalidates the outgoing projection and delivers a customer-scoped event. Open affected ledgers, profiles, voucher details and PDF previews fence their reads when the client processes the event. A disconnected client remains subject to the existing signed eight-hour deadline and boot and workspace checks.

| Detail surface | Current coverage and remaining acceptance |
| --- | --- |
| Customer profile | Existing protected profile projection and live fallback. Scoped customer removal clears the open profile. Cold tap coverage, retained field census and measured live updates remain open. |
| Customer ledger and outstanding bills | Existing administrator retained history and paginated bills. The candidate adds assigned agent history eligibility. The focused PostgreSQL assignment, scope and revocation regression passed with the database guard active. Installed agent offline backfill, expiry, reassignment and workspace isolation require the paired test server and app. |
| Supplier ledger and payables | Existing authorized supplier projections cover eligible published outstanding data. Full unattended supplier statement and voucher history, large supplier timing and installed update evidence remain open. |
| Order, packing and dispatch | Retained projection includes items, sizes, quantities, prices, fulfillment and invoice references. The retained activity list is capped at 25 entries. Order detail now avoids the transport list request unless a label is missing or dispatch options are opened. Packed and dispatched writes remain live. Full activity coverage and installed fulfillment update timing remain open. |
| Item, variant and images | QR and manual selection use the retained catalogue kernel. The local scanner starts navigation before the picker checks the customer grant. The picker resolves the authorized catalogue and draft independently and retains the item description. Camera scanning, image decode timing and live stock updates during item entry remain open. |
| Invoices and vouchers | Existing exact retained document read and delayed-publication coverage remain in place. The candidate clears an affected customer's open voucher and invalidates PDF preview on access removal. Individual document backfill and installed update latency still need evidence for each authorized role. |
| Agents and imported masters | Existing scoped list/reference projections and live configuration. Per-record field coverage, cold offline details and scoped update timing are still open. |

The standard packing and order utility suite passed 23 cases. The picker edit-mode smoke and all eight realtime-enabled HTTP fallback checks passed. The combined local-flags run passed the ledger document checks but had three dispatch widget failures. These require qualification with all flags enabled. The focused guarded PostgreSQL run passed three projection tests. The broader run with the required isolated lifecycle role passed 14 of 15 checks. The remaining check timed out waiting for the independent report process to queue behind its writer. The installed test backend, persistent accounting data and application authorization rules were preserved during those fixture runs.

Signed Samsung profile build `0.2.113+172` was installed in place from mobile commit `6f4d01ae`. APK SHA-256 `2a8cdd7f64ddf32307824396e28b760f795c1e89c2220d47412743615c4c9e37`. The warm order-detail loop opened the same existing agent order eight times online and eight times offline. Each offline open had both radios disabled and no active default network. Connectivity was restored at the end.

| Build 172 warm Order detail | Median | p95 | Worst | Requests through first populated frame |
| --- | ---: | ---: | ---: | --- |
| Online, eight opens | 119 ms | 168 ms | 168 ms | One order detail GET per open, zero transport GETs |
| Offline, eight opens | 140.5 ms | 159 ms | 159 ms | Zero order detail and transport GETs |

The timer measures from the list tap callback to Flutter's first submitted populated frame. It excludes pointer dispatch time before the callback and Android compositor presentation. Each eight-sample nearest-rank p95 equals the worst sample. The evidence is limited to one warm retained order and cannot qualify cold navigation, large-order performance, or the distinct tap-response and transition targets. Raw measurements are `build172-agent-detail-20261221-111321.json` and `build172-agent-detail-offline-20261221-111515.json` under `%LOCALAPPDATA%/StockFlow/mobile-application-acceptance`.

Build `0.2.113+173` from `8cbf36b0` was signed and installed in place. APK SHA-256 `b28a6c13e96982dd07d1022be7cf06f8eef3fdb7fcfe4ab944e131ce6c16d596`. On the subsequent administrator session, eight warm opens of one customer ledger measured 2,920.5 ms median and 3,725 ms p95 and worst. Each measurement included the live customer lookup followed by the live statement. The disconnected attempt produced no populated ledger frame during its observation window. Connectivity was restored. The raw record is `build173-admin-ledger-20261221-112104.json`.

The retained directory's raw ledger ID was discarded by the live customer model because the projection had no live group metadata. The follow-up adds a native navigation link when the ledger points back to that customer and belongs to the current operational connection, tenant and dataset. The app accepts that explicit link from the authorized directory projection. Ledger reads still require the exact customer and scoped entitlement or live authorization. The link format changes only the native customer directory generation, so returned rows are refreshed once through existing snapshot pagination. This follow-up requires paired backend and installed client verification. The 200 ms cached ledger target and installed agent offline detail coverage remain open.

The follow-up passed all 17 Flutter customer profile and ledger document checks with local catalogue, directory and finance enabled. The three focused guarded PostgreSQL projection tests passed again, including scoped navigation links for authorized administrators and assigned agents, no projection rows for an unassigned agent, and invalidation after assignment removal.
