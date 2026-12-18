# Realtime sync deployment

**Current release policy · 15 December 2026:** Complete supported offline operation and application-wide automatic freshness are mandatory [release gates](OFFLINE_REALTIME_RELEASE_GATES.md). Production remains **NO-GO**. The chronological implementation and test evidence below retains its original build, platform and workload limits; it does not by itself establish complete release acceptance.

The backend publishes a durable change log and exposes it over HTTP plus a
WebSocket. Clients can poll `/api/sync/changes/` or subscribe for instant
pushes. The mobile app keeps the WebSocket behind a build flag.

## Backend

- Install dependencies (`uv sync` or `pip install -r requirements.txt`).
- Run the ASGI server, not WSGI. The Docker image already uses:
  `daphne -b 0.0.0.0 -p 8000 config.asgi:application`.
- Redis is required for `CHANNEL_LAYERS` (the Celery broker is reused by
  default; override with `CHANNEL_REDIS_URL`).
- Redis carries Channels notifications. Apply `accounts.0007_session_marker`
  before starting updated API workers. PostgreSQL stores spent tickets and
  revocations for newly signed sessions. The existing daily retention job
  removes expired markers. Legacy sessions continue to use the previous Redis
  revocation check during migration.
- Run Celery beat; it schedules the retention prune task daily at 02:00.
- Keep exactly one beat instance.

Environment:

| Variable | Default | Purpose |
| --- | --- | --- |
| `SYNC_REALTIME_ENABLED` | `true` | Global WebSocket kill switch (`503` on ticket) |
| `SYNC_WS_TICKET_SECONDS` | `120` | Time to redeem a signed, single-use ticket bound to the current workspace |
| `SYNC_HEARTBEAT_SECONDS` / `SYNC_HEARTBEAT_TIMEOUT_SECONDS` | `25` / `75` | Ping cadence, authorization recheck and dead-peer timeout |
| `SYNC_RETENTION_EVENTS` | `5000` | Events kept per company; clients behind the pruned cursor get `resync_required` |
| `CHANNEL_REDIS_URL` | `CELERY_BROKER_URL` | Channels Redis URL |
| `SYNC_ALLOWED_ORIGINS` | `CORS_ALLOWED_ORIGINS` | Optional WebSocket `Origin` allowlist |
| `SYNC_CHANNEL_CAPACITY` | `500` | Per-channel buffer; bursts beyond it drop pushes (clients self-heal from the durable log, see Scaling) |

## Nginx

WebSockets need HTTP/1.1 upgrade headers. Keep the proxy read timeout above the
heartbeat timeout.

```nginx
# In the http context. $request and $request_uri include ticket query strings.
log_format stockflow_path '$remote_addr [$time_local] "$request_method $uri $server_protocol" $status $body_bytes_sent $request_time';

# In the HTTPS server context
ssl_protocols TLSv1.2 TLSv1.3;
location /ws/ {
    access_log /var/log/nginx/access.log stockflow_path;
    proxy_pass http://backend:8000;
    proxy_http_version 1.1;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection "upgrade";
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-Host $host;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_read_timeout 120s;
}
```

Apply the path-only log format at server level if other routes also accept sensitive query parameters. Omit query strings from upstream application, proxy, error and telemetry logs. Keep the Django listener private so only the HTTPS proxy can set its forwarded protocol and host. The regular Compose example publishes Django on loopback for local use. PostgreSQL and Redis use the private network. Verify automated certificate renewal and roll it through an isolated HTTPS and WSS test before public use. Keep the connector's Tally XML traffic on loopback and restrict inbound port 9000 at the Windows firewall.

## Mobile

Realtime is compiled in but off by default:

```bash
flutter build apk --dart-define=REALTIME_SYNC=true
```

When off, existing REST + Hive caching is unchanged. When on, the app
exchanges the JWT for a short-lived ticket, connects to `ws/v1/sync/`, catches
up through `/api/sync/changes/`, mirrors customers/orders locally, refreshes
images through the existing persistent cache, and triggers the item sync on
inventory events. Logout clears the cursor and mirrors.

## Next.js

The web app (`lib/sync/syncClient.ts`) connects automatically once a session
cookie exists and disconnects on logout. It uses the same ticket, heartbeat and
gap-recovery protocol as mobile. Set `NEXT_PUBLIC_WS_BASE_URL` only when the
WebSocket lives on a different origin than `NEXT_PUBLIC_API_BASE_URL`;
otherwise the `wss://` URL is derived from the API base.

Current clients connect with `mode=hint`. Hints and heartbeat cursors prompt an HTTP catch-up from the last applied cursor. The client advances it only from a successful `/api/sync/changes/` response. The server groups up to 100 events per Redis notification after the database commit. Legacy clients still receive individually scoped events. Socket sessions obtain a fresh ticket on reconnect and last at most 15 minutes or the remaining access-token lifetime, whichever is shorter. The server checks authorization again on legacy record delivery and on every heartbeat. Hints carry only a company cursor. Explicit logout revokes sessions issued with the current login format when the request reaches the backend. Offline logout clears the local session immediately. Short-lived access renewal, rotating refresh credentials, an HttpOnly browser flow with CSRF protection, and OS-backed mobile credential migration are pending release gates.

## Operations

- Health: `GET /api/sync/state/` returns the company's tail cursor and
  retention watermark.
- A client that reconnects with a pruned cursor receives `resync_required` and
  pulls fresh snapshots automatically.
- Retention is a count. The isolated sample contained a 2,859-event burst over 4 minutes 52 seconds. Sustaining that rate would consume 5,000 rows in roughly 8½ minutes. Choose a release retention target based on peak publication rates, the offline window and measured storage costs. Test the full snapshot fallback at the resulting watermark.
- To disable realtime without a deploy, set `SYNC_REALTIME_ENABLED=false` and
  reload the ASGI workers. REST delta sync keeps working.

## Shared client synchronization contract

The current change API already returns a durable sequence, workspace, version, operation and record identity. It filters changes and keyset-paginates customer and order snapshots under current authorization. It detects a pruned cursor and incompatible workspace. Redis and WebSockets notify clients that there is work to fetch. After gaps and reconnects, clients use the HTTP change API. Existing customer and order mirrors use Hive on Flutter and a catalogue-specific item store. The financial ledger mirror already uses `sqflite` for requested statements. The browser currently relies on live event and page state for the commercial data. Its former customer-list JSON cache is cleared during session initialization. [API](../backend/apps/sync/views.py) · [Flutter mirrors](../mobile/lib/core/sync) · [Browser sync](../frontend/lib/sync/syncClient.ts)

1. Bind local data to authenticated user, tenant, active dataset, workspace revision and current authority. Reset the serving namespace on logout, workspace mismatch or assignment invalidation. Financial documents and statements are fetched on demand with bounded size and retention. Keep browser financial data and credentials out of persistent entity stores. A disconnected client may use only an explicitly bounded offline entitlement. Sensitive persistence requires native encrypted storage, keys in the OS secure store and a tested migration from current app-private data.
2. Read the server cursor before the first snapshot page. Page under the same verified workspace with stable keyset order. Install the complete snapshot into the local store, then read changes from the starting cursor. Include creations, updates, verified tombstones and permission invalidations that committed while the snapshot was paging. Use entity versions or refetch the authorized current representation so a replay cannot replace a newer snapshot row. Release the new serving namespace after catch-up. A retention gap or scope change invalidates the partial build and starts a new snapshot.
3. Apply each incremental page and its `next_cursor` in one local transaction. Replaying the same page is harmless. Follow the server cursor through filtered global-sequence gaps. Never use the latest received socket sequence or timestamps as the durable applied cursor. Compact local entries by bounded policy. WebSocket hints coalesce scoped entity refreshes and reconnect resumes from the committed cursor. Test an event published during snapshot paging, duplicate deliveries, interrupted writes, expired cursors, stale responses and reassignment. The existing backend sequence and publication events remain the shared feed.
4. Keep PostgreSQL authoritative for commercial writes and financial data. Attach a stable operation ID, user, workspace revision and expected record version to an eligible queued offline draft submission. Show it as pending until the server confirms identity, permission, stock and idempotency. Keep drafts visible on conflict. Reservations, dispatch, invoices and other accounting effects require online authoritative acknowledgment.

The Django customer snapshot returned the same authorized 50-customer payload after query batching. Query count fell from 356 to 8. The original Flutter catalogue applies stock deltas in one pass and waits for row writes and removals before advancing the cursor. It publishes bootstrap pages as they arrive and lacks a transaction spanning rows and cursor. The scoped catalogue pilot below adds those guarantees. [Phase 13 evidence](tally/PHASE_13_PRODUCTION_MIGRATION_AND_PROVIDER_VERIFICATION_GAP_ANALYSIS.md)

### Local-first catalogue pilot · 14 December 2026

The Android and web catalogue and stock-read surfaces use the same opt-in `/api/items/sync/?protocol=2` contract. The previous Android store exposed full snapshot pages as they arrived. The previous browser inventory view downloaded its entire list on every focus or polling refresh. The legacy API and screen paths remain available. Enable the Android pilot with `LOCAL_CATALOGUE=true` at build time and the web pilot with `NEXT_PUBLIC_LOCAL_CATALOGUE=true`. The Windows connector and Tally operate independently of these flags.

| Contract step | Behaviour |
| --- | --- |
| Snapshot | The API captures the existing Brand sequence before reading any data. Signed, expiring keyset continuations bind the user, role, business scope, upper item ID and the original sequence. Each response carries up to 100 items with their authorized variants, QR codes and size quantities. Clients stage pages and check that identities and continuation cursors are consistent. |
| Catch-up | Each delta reads a capped ordered window from the existing commit-ordered feed. The API returns the current projection of affected items and explicit tombstones. Clients catch up from the original boundary before activating a snapshot. An interrupted initial download restarts only this catalogue staging scope. |
| Routine sync | Existing Redis/WebSocket messages wake the HTTP delta reader. Startup, resume, network restoration and foreground polling also run catch-up. The browser retries with backoff. Each routine batch and its cursor commit together. Replays update the same item identities. Expired cursors and incompatible scope remove the prior active projection and trigger a fresh snapshot. |
| Authorization | Android partitions rows by API origin, Brand, user, role and business. Web uses the same dimensions. The server filters agent variant assignments and emits a scoped update on their removal. The catalogue and physical stock are Brand resources, so a financial-year switch does not recopy them. Active commercial reads and transactions keep their existing workspace guards. |

SQLite version 1 uses `catalogue_state`, `catalogue_items`, and `catalogue_qr`. The item table indexes identity, name and category, and the QR table links scanned codes to their source items. Native reads are bounded and retain the existing disk image cache. IndexedDB version 1 uses `meta` and `rows` with a multi-entry QR index. The browser rejects conflicting staging generations and cursor updates across tabs and gracefully falls back to the authorized live path when storage is unavailable. The PWA shell covers only the catalogue routes and their static assets. The service worker keeps the existing push handlers and leaves authenticated API and accounting responses outside its cache.

The pilot extends the existing Django item sync endpoint and change feed, Flutter item sync service and session provider, and the web auth, inventory and agent catalogue pages. There is no PostgreSQL schema migration. [Django projection](../backend/apps/items/catalogue_sync.py) · [SQLite store](../mobile/lib/data/catalogue_database.dart) · [Flutter client](../mobile/lib/features/items/catalogue_sync.dart) · [IndexedDB store](../frontend/lib/sync/catalogueStore.ts) · [Web client](../frontend/lib/sync/useCatalogue.ts)

The native pilot moves the signed-in session into the platform secure credential store. Credentials and encryption keys stay out of business databases. Catalogue data uses the Android application sandbox with backup disabled and the browser's origin boundary. The stored authorization lease lasts up to two hours for administrators and 30 minutes for agents and is capped by session expiry. Logout clears the projection and the browser notifies other open tabs. An offline device can display only the valid last-synced view and receives revocations on reconnection. Inventory reservations, packing, dispatch and deductions still validate against the backend. This pilot does not extend local storage of financial records or contacts.

The disposable Brand used 1,000 items, 2,000 variants, 4,000 size rows and 150 assigned agent variants. Measurements are local fixture observations. The network rows measure HTTP response time and bytes. The device rows measure instrumented SQLite or end-to-end sync operation time.

| Measurement | Observed result |
| --- | --- |
| Original web inventory list | 510,835 bytes in 1,136 ms |
| First mobile page, legacy and scoped | 59,525 bytes and 59,946 bytes, both about 80 ms |
| Scoped no-change fetch | 245 bytes in 46 ms, with zero rows and tombstones |
| Scoped single item change | 854–868 bytes, with one returned item |
| Android initial activation | 2,085 ms and 1,630,208 bytes of SQLite data |
| Android warm query and QR lookup | 21 ms for 80 rows and 4 ms for exact QR lookup |
| Android single item change | 123 ms to fetch and apply the delta |

On physical Samsung SM-S901E, the isolated Catalogue Test instrumentation verified first activation, an authorized dummy edit, a no-change replay, failed local transaction rollback, incomplete staging isolation, retained reads with networking denied, owner separation, logout cleanup and secure session storage. The separately installable release APK is `XL-Apparals-Catalogue-Test-0.2.50-61.apk`, installed as `com.xlapparals.stock_flow_admin.fixture.catalogue`. The device timings measure the catalogue pipeline. OS process death, airplane-mode cold start and full screen-render timing are separate acceptance cases.

Edge completed a cold reload of both the administrator Inventory page and the agent My Items page with the isolated proxy disconnecting requests. A new document loaded through the service worker, rendered authorized retained items and received zero catalogue API responses. The administrator reload reached the fixture's first visible item in 742 ms. With its default debug socket enabled, the Next.js development server left the offline page waiting for hydration. The pilot's development configuration disables that debug channel. The optimized Next.js bundle built successfully. Automatic approval review blocked starting the optimized server for the browser acceptance run, so the offline measurements come from the isolated development build.

The PostgreSQL suites passed 219 tests and the web suites passed 107. Type checking, targeted Dart analysis and 34 focused Flutter tests passed. The full Flutter suite had 451 passes and five failures in Tally layout, imported masters and customer ledger widgets. Two layout failures also reproduced directly from the committed baseline. Test data and measurements came from the separate acceptance backend and Brand, while the product workspace retained its maintenance pause.

To finish manual device acceptance, open XL Apparals Catalogue Test using the disposable acceptance administrator, wait for catalogue activation, enable airplane mode, disconnect the USB link, force-stop the test package and reopen it to Inventory. Check a retained item and QR. Reconnect USB, restore `adb reverse tcp:19080 tcp:19080` for the isolated backend and confirm a dummy change appears without downloading the full catalogue. Repeat with the disposable agent, remove one dummy assignment while the device is offline, and verify it disappears after reconnect. Sign out offline and reopen the app to confirm the catalogue is inaccessible. For the browser release gate, run the optimized build against the disposable backend, warm `/admin/items` and `/agent/items` with their respective accounts, close the browser, block the network and reopen each route. Verify role-scoped rows before and after reconnection and clear the browser's site data to verify a safe rebaseline.

The next rollout stages cover persistent customer and supplier records, groups and assignments, inventory history, paged recent orders, and bounded financial pages. The existing commercial snapshots, scoped APIs, and financial mirror continue serving those screens. Persistent sensitive financial data requires protected local storage and its own permission-revocation acceptance before an expanded rollout. Independently verify sustained reconnect load, concurrent-device updates, large historic order sets, production storage eviction and schema upgrade recovery before enabling the relevant modules.

### Customer selection and catalogue follow-up · 14 December 2026

The first commercial projection covers active, authorized customers in the order pickers. `/api/sync/snapshot/?entity=customers&protocol=2` uses the catalogue's signed keyset pagination and bounded change-feed implementation. It serves a compact selection record with the customer name, state, agent, group, preferred transport and ledger reference. Address, phone, GSTIN, PAN and financial amounts stay on their authorized live paths. Agent reassignment delivers the relevant row to the incoming agent and a tombstone to the outgoing agent. The scope contains the account, role, business and active workspace revision. A mismatched scope forces revalidation before accepting the new projection. The catalogue remains Brand-scoped.

Android keeps catalogue SQLite unchanged. The pilot creates `stockflow-directory.db` with SQLCipher and the same staged-row and checkpoint tables. The password comes from a 32-byte secure random value stored through Android secure storage. The encrypted database validates that SQLCipher is present and keeps temporary SQLite data in memory. Android backup is disabled in the manifest. The pilot rebuilds the directory from the backend and clears old customer list and detail entries from Hive. Full customer detail remains an authorized live read. Browser IndexedDB upgrades to version 2 with an owner, generation, name and ID index. It stores the minimized selection projection within the same origin. Neither the browser session cookie nor IndexedDB encrypts the dataset against code running in the application origin. The directory lease lasts at most 15 minutes for agents and 30 minutes for administrators, bounded by access expiry. Flags are `LOCAL_DIRECTORY=true` on Android and `NEXT_PUBLIC_LOCAL_DIRECTORY=true` on web, both paired with the existing catalogue flag.

| Disposable PostgreSQL workload | Full snapshot pages and bytes | Full snapshot p50 / p95 / max | No-change bytes and p50 / p95 / max | Single edit bytes and p50 / p95 / max |
| --- | --- | --- | --- | --- |
| 2,000 customers | 20 pages and 388,403 bytes | 836 / 3,688 / 3,688 ms | 239 bytes and 46 / 62 / 68 ms | 437 bytes and 41 / 59 / 63 ms |
| 10,000 customers | 100 pages and 1,949,821 bytes | 5,492 / 6,326 / 6,326 ms | 239 bytes and 57 / 75 / 94 ms | 445 bytes and 29 / 37 / 38 ms |

These are in-process HTTP request measurements against the disposable PostgreSQL backend, with five full snapshots and 20 requests for each delta workload at each size. They exclude client networking, storage and render time. The no-change responses carried zero rows. Every one-edit response carried one customer. On a separate 10,000-record comparison, a 50-row live list used 35,605 bytes, 53 SQL queries and 156 ms p50. An equally sized directory page used 9,428 bytes, eight queries and 45 ms p50. The no-change fetch used 239 bytes, eight queries and 18 ms p50 in that comparison. The benchmark rows were rolled back.

A cold launch on the physical Samsung in airplane mode, with the test backend USB tunnel removed, reopened Inventory and rendered 80 retained items with an offline notice. On a second force-stop and cold launch, Inventory found a fixture item by offline search. Android reported 1,306 ms and 1,199 ms for the two activity launches before navigation. A fixture item changed on the server while the phone was offline. After radio and tunnel recovery, the changed item was visible by the 6,790 ms UI sample with no manual sync. This sample includes the screen inspection time. The test restored the radio, test tunnel and fixture item name. Evidence is in `catalogue-airplane-cold.png` and `catalogue-airplane-search.png` under `D:/dev-cache/stockflow-development-builds/local-catalogue-acceptance`.

In a separate physical test, the encrypted directory stored two fixture customers in a 40,960-byte SQLCipher file. The test reopened the encrypted database with its OS-stored key, applied a single edit in 200 ms, found it in the offline order picker in 20 ms and rejected the retained directory under a different workspace. Both Edge order pickers cold-reloaded from their retained records with the local test proxy disconnected. The administrator picker first rendered a retained customer in 798 ms. Development browser times include the application shell and rendering.

XL Apparals Catalogue Test 0.2.51 build 62 upgraded the same dedicated catalogue test package on the Samsung. The app retained the build 61 catalogue and opened Inventory on its first offline launch after the upgrade. The installed order picker also reopened in airplane mode and displayed an authorized customer beyond the preselected customer. The fixture tunnel was removed for each offline test. Evidence is in `directory-android-release-offline.png`. The APK is `XL-Apparals-Catalogue-Test-0.2.51-62.apk` in the same acceptance directory. Its SHA-256 is `98a8b29fc9e401c0a5a2de53112812ea72fda3393626749633f395bd889ea028`.

The bulk customer import now appends scoped directory events to the existing durable publication queue. Individual customer edits and imported group assignment changes already pass through the customer change signals. The regression run reproduced all five Flutter failures with the pilot disabled before these changes. The clean committed baseline also reproduced the missing metrics and the verified company awaiting activation cases. The Tally integration view now shows the connection state and receivable amount, uses the server-verified status for prepared companies, and wraps advanced connection controls at large text. The navigation tests follow the current routes and continue asserting the exact ledger identity, amount, voucher and cross-customer rejection. The held-order-history test uses the existing profile-only route.

On the fixture's approved browser origin, the agent received the committed reassignment through Redis and the realtime socket. The previous agent's picker removed the customer in 491 ms. The probe restored the dummy assignment after verification. On a separate origin without socket permission, fallback polling removed the same fixture in 36.3 seconds. The original origin allowlist stayed in effect. The full Flutter run passed all 456 tests, including the five previously failing Tally layout, imported-master and customer-ledger cases. The web suite passed 109 tests, including upgrade from the original IndexedDB schema and removal from a scoped directory. The 224 PostgreSQL tests passed, including customer bulk import, scoped reassignment, workspace reactivation and existing order operations.

Order submission and reservations still validate with the server. Supplier and agent directories, inventory history, local order and draft recovery, and protected financial reads are open. Browser customer persistence stays pilot-only. Windows automatic approval review blocked starting the optimized frontend for offline verification. All work used the disposable StockFlow acceptance environment and made no installed Tally calls. Production remains **NO-GO**. [Customer projection](../backend/apps/sync/directory.py) · [Shared server pagination](../backend/apps/sync/projection.py)

### Application-wide realtime coverage audit · 14 December 2026

The matrix records the repository coverage at the start of this follow-up. Web and Android share the authenticated hint stream and durable change feed. “Live” refers to an authorized API read. The browser stores the minimized customer projection and catalogue. The Android order mirror uses the existing Hive cache with workspace confirmation.

| Module | Mutation | Event producer | Authorized recipients | Local database handler | UI refresh handler | Verification status |
| --- | --- | --- | --- | --- | --- | --- |
| Catalogue, prices, images and QR | Item and variant saves and deletes | Item and variant signals, explicit catalogue timestamp helper | Same Brand, business and assigned variants on v2 hydration | SQLite and IndexedDB | Inventory and agent catalogue subscriber | Prior pilot. Item and QR details lack a mounted update path. |
| Physical and available stock | Manual quantity changes and restocking | Size save and delete signals | Same Brand, scoped catalogue hydration | Catalogue delta | Inventory and catalogue subscriber | Prior pilot. Order-side stock updates use queryset updates and bypass these signals. |
| Orders and reservations | Create, submit, edit, remove, cancel and release | Order and line signals | Company administrator or assigned agent in active workspace | Android legacy order mirror. Browser live reads. | Android dashboard. Web lists subscribe to reset only. | Live web lists and status screens need ordinary event handling. |
| Packing and dispatch | Scan, pack, split, dispatch and shipment corrections | Order-line, order and dispatch invoice signals | Same order admission | Android legacy order mirror. Browser live reads. | Action responses | A second open order screen can stay stale. |
| Customer directory | Create, update, move, retire and bulk import | Customer signals and deferred bulk import | Active workspace and current or outgoing agent scope | Android SQLCipher and minimized IndexedDB picker | Both order pickers and authorized live screens | Prior isolated pilot. Check dependent order data on loss of authorization. |
| Customer groups and Tally master links | Master publication and group assignment | Scoped batched customer changes where customer rows change | Active workspace, company administrators and affected agents | Customer projection | Customer, import and assignment views vary | Partial. Group-only refresh requires evidence. |
| Suppliers | Supplier masters and financial updates | Committed financial invalidation | Authorized administrator financial API | Live | Supplier reports | Persistent directory and mounted supplier invalidation are gaps. |
| Agents and item assignments | Agent saves, activation and assignment changes | Agent and assignment signals | Agent catalogue hydration limited to assigned variants | Catalogue projection and Android live agent list cache | Android agent list and catalogue subscribers | Agent directory metadata and agent-user edits require audit. |
| Categories and size options | Category edits and size rules | Size options are code constants. Category saves have no feed event. | Existing catalogue API rules | Size options in catalogue snapshot | Live metadata reads | Category invalidation and dynamically edited size templates are unverified. |
| Packing stock | Stock adjustments | Item-size signals | Existing inventory permissions | Item catalogue | Inventory routes | Verify the deployed scanning and packing lifecycle. |
| Notifications | New alerts and viewed state | Existing push and inbox API | Per user | Existing inbox | Push and inbox reads | Inbox freshness across open clients unverified. |
| Business settings and transport | Configuration and transport changes | Live write endpoints | Existing administrator and reference-data permissions | Existing request cache | Live reads | No confirmed change-feed producer or mounted invalidation. |
| Balances, bills and vouchers | Financial and outstanding publication | Dataset-scoped `financial` invalidations | Authenticated active workspace. Financial data separately authorized per API. | Live financial reports | Customer ledger and finance panels | Existing financial payload semantics preserved. Supplier and dashboard views need explicit refresh coverage. |
| Invoice status | Dispatch invoice and connector result updates | Order signals and financial invalidations on selected transitions | Same order or financial admission | Existing live APIs | Invoice review in Android and web | Partial. End-to-end installed lifecycle remains outside this workstream. |
| Tally integration health | Connector, queue, progress, hold and fleet | Existing health endpoints | Authorized administrator | Live | Existing health polling | Progress broadcasts and device admission unqualified. |
| Dashboard and analytics | Derived order, inventory and accounting summaries | Underlying order, catalogue and financial events | Same authoritative report API permissions | Existing summary cache | Dashboard handlers vary | Visible report invalidation and load acceptance incomplete. |
| Workspace and financial year | Activate a different company or source generation | Workspace switch event and revision checks | Same Brand with session validation | Scope checks and rebuild of active projections | Client workspace listeners | Prior isolated customer projection A→B→A test. Commercial cross-client checks remain. |
| Offline order drafts | Edit and retry submission | Existing server drafts and order submission | Current draft creator and workspace | Existing server draft API | Draft order routes | Unsynced, restart-safe local drafts are a gap. |

#### Commercial realtime and retained-order acceptance

All eight order-side bulk stock update sites now use the existing inventory models through one transactional adjustment. Reservations, edit commits, cancellations, draft expiry and dispatch returns publish the changed variant or its parent item. Reaching zero and restocking update the existing availability marker. Catalogue hydration returns the affected item through the existing delta, and a committed reservation only reduces available stock once. The QR and stock-list reads recheck the agent's assignment. The live size check counts only legacy draft lines whose quantities have yet to reserve stock. The normal QR picker uses the server's `stock_reserved` field to handle edits to an already reserved line.

Branded order transactions save their changes with the existing durable publication queue. Sequence allocation runs after the order and stock locks are released. The catalogue can flush queued committed changes if realtime delivery is missed. Web order lists consolidate committed order updates into one visible-page fetch, and open order detail pages refresh the affected order. Flutter batches equivalent feed entries and refreshes the open order while preserving packing order and unsaved packing interactions. Bulk transfer to another agent publishes scoped customer updates and invalidations. Supplier payables and the Tally overview refresh the visible authorized report on applicable committed events. Run and request state changes produce administrator-only status invalidations. Provider progress, execution authority and the existing queue polling retain their own qualification requirements.

The opt-in order projection uses `/api/sync/snapshot/?entity=orders&protocol=2`. It reuses the catalogue's signed pages and transactional staging. It contains the active workspace's authorized order identities, statuses, names, dates and quantity summaries. Completed orders older than 30 days remain in the authorized history path. The projection excludes contact details, document contents, addresses, notes and financial amounts. The same SQLCipher database on Android keeps a separate order owner scope, and the browser uses the existing IndexedDB stores. The order lease is bounded by the token and the existing directory window of 15 minutes for agents and 30 minutes for administrators. The browser's generic offline shells are limited to the home lists and agent history. Filtered views, full order lines and mutation actions use the authoritative API. Native and web pilot switches are `LOCAL_ORDERS=true` and `NEXT_PUBLIC_LOCAL_ORDERS=true`, with both catalogue and directory pilots enabled.

Four connected clients exercised reservation, submission, a rejected competing reservation, quantity editing, packing, partial dispatch and completion on the disposable Standalone workspace. Agent A reserved seven of ten sets. Agent B's overlapping request for four was rejected while three remained. Saving the revised six-set order returned one to available stock. Dispatch of two and then four sets preserved four available after the lifecycle. Two StockFlow dispatch records committed and the workspace had zero Tally connections and zero outbound invoice jobs. The standalone order details stayed private to the assigned agent and administrators. For the measured stages, HTTP mutations took 113–346 ms and the connected delta reads finished 119–309 ms after the mutation response. The result is a four-client sample, with no UI rendering time in these numbers.

Edge displayed the subsequent authorized agent submission in the administrator list 256.6 ms after the successful API response. Cold offline reloads rendered retained orders in 3,019 ms on the administrator portal and 3,088 ms on agent history. Both used the service worker with no successful order API response during the reload. The reconnect handler now wakes the shared feed immediately on network restoration, and Android keeps its bounded disconnected fallback. The earlier 6,790 ms Android observation included UI sampling after radio and USB recovery. It is a sampled upper bound and remains a separate physical-device measurement.

| Isolated Redis fanout | Bulk changes per batch | Received hint and recovered all durable rows | Hint p95 from write request start | Feed read p95 | Feed bytes per batch |
| --- | ---: | --- | --- | --- | --- |
| 50 sockets, three batches | 12 | 150 of 150 in three batches | 390–591 ms | 729–857 ms | 151,850 |
| 100 sockets, three batches | 12 | 300 of 300 in three batches | 372–693 ms | 1,041–1,428 ms | 303,700–306,300 |
| 250 sockets, one batch | 12 | 250 of 250 | 1,034 ms | 1,897 ms | 768,750 |
| 500 sockets, one standalone batch | 12 | 500 of 500 | 329 ms | 1,042 ms | 1,537,500 |

Each simulated client retrieved one durable page per batch with requests issued in waves of 20. Redis command counts and p50, p99 and maximum measurements are in `realtime-load-50-100.json`, `realtime-load-250-500.json` and `realtime-load-500-standalone.json`. Feed p95 exceeded one second at 100, 250 and 500 sockets. The first 500-socket attempt failed during subscription while the single isolated API process was still handling socket shutdowns. In the standalone repeat, every client subscribed and retrieved every change. The workload measured batches, independent of browser rendering and Tally publication. Sustained concurrent writes, reconnect storms and full SQL, CPU and memory sampling are open. The evidence and browser captures `realtime-admin-order-online.png`, `realtime-admin-orders-offline.png` and `realtime-agent-orders-offline.png` are under `D:/dev-cache/stockflow-development-builds/local-catalogue-acceptance`.

In-process quiet reads used 253 bytes and eight SQL queries for both order and customer projections. The catalogue used 243 bytes and five queries. The durable feed used 124 bytes and seven queries. Each carried zero records. The fixture's scope and cursor length contribute to the payload size. These measurements omit network and authenticated HTTP processing. The measured p50 was 20.3 ms for order summaries, 17.7 ms for customers, 5.6 ms for catalogue, and 10.9 ms for the feed. Raw measurements are in `realtime-no-change-db.jsonl`.

The 254 PostgreSQL cases ran with 15 opt-in skips. A separate authorized workspace lifecycle regression passed 19 tests. All 456 Flutter tests and 113 web tests passed in the first run. TypeScript passed. Product fleet `dataset:1@3` stayed in `MAINTENANCE` with positive `DRAINED` state and zero provider windows. This workstream used the isolated API, database and fixture accounts.

The directory follow-up uses the same signed v2 projection and cursor for agents and suppliers. Agent name and account-state changes update the administrator projection. Deactivation removes the row. The web and Android agent lists can show the last synchronized names from IndexedDB and SQLCipher respectively. A second physical Android cold start with the same network isolation displayed both saved fixture agents. After reconnection, the open Agents screen showed a committed dummy rename within 2,212 ms from the HTTP response, measured at the first UI inspection. The original fixture name was restored. The screenshots are `realtime-android-agents-offline.png` and `realtime-android-agent-update.png`. Supplier names come from usable ledger identities in the completed master publication for the active workspace. The web Supplier Payables screen can display this retained directory when the report is unavailable. The directory excludes financial amounts, addresses and contacts. Financial reports keep the existing live API and its coverage states. There is no mobile supplier list in the existing app. The PostgreSQL commercial, sync and master regression ran 266 cases with 23 opt-in skips. All three focused directory controls, 457 Flutter tests and 114 web tests passed. TypeScript passed again.

The Android build 63 cold-start test exposed a race between the order list and the abandoned-draft banner. The banner's background response cleared the order failure state, which prevented the dashboard from rendering its retained summaries. Drafts now update the visible loading and failure state only while the Drafts tab is selected. The physical Samsung accepted the dedicated Catalogue Test APK 0.2.53 build 64. With airplane mode enabled, Wi-Fi disabled and the isolated API's USB reverse removed, the force-stopped application reopened the administrator's pending order #13 and dispatched order #14 with the last-sync time. The screenshot is `realtime-android-orders-offline.png`. APK SHA-256 is `77a6c5e31ab0236d87060f21cb4342578d469fb39fc41262587f0e743b966545`.

### Retained order details and protected native ledger storage · 14 December 2026

Opening an eligible order with the existing order pilot requests a bounded read-only copy through its authorized detail API. The copy retains item identity, size, quantity, unit price, reservation and packing state, image references, delivery and transport information, partial-dispatch references, invoice numbers and 25 recent history events. It excludes customer contact, GST and address, free-form notes and full invoice or accounting documents. Each local store retains up to 50 opened orders, with a 200 KiB maximum per record, a 30-minute administrator or 15-minute agent lease and the signed-in session's earlier expiry. Dispatched orders older than 30 days remain available on demand. Order changes invalidate affected copies and customer access removals clear their dependent copies. Order details use the current dataset revision as part of their scope.

The physical Samsung upgraded from Catalogue Test build 64 through build 67. After opening fixture order #13 online, the same order reopened following a force-stop in airplane mode with Wi-Fi disabled and the API's USB tunnel removed. The phone displayed the customer and agent, `M,L,XL`, two sets, six pieces, zero packed, ₹100 per piece and ₹600 total. The last-sync time and read-only view were visible. The same screen returned to the live order automatically after reconnection. The API logged two identical order-detail reads on build 66. Build 67 shares overlapping refreshes for the same order, workspace and read revision. The replay used one order-detail request. Builds 65 and 67 recorded cold activity launches of 598 ms and 617 ms before navigation. A first-content distribution remains open. Evidence is `realtime-android-order-detail-offline-67.png` and `realtime-android-order-detail-reconnected-67.png` under `D:/dev-cache/stockflow-development-builds/local-catalogue-acceptance`. The `XL-Apparals-Catalogue-Test-0.2.56-67.apk` SHA-256 is `2112a004c8dcee492f09a19dc29ae82a74d2de5a94078d209cff4aa6ff3108af`.

The optimized web bundle compiled after removing an unsupported route export from the stock summary page. Web IndexedDB tests verify expiry, authorization scope and stale-write rejection. Automatic approval review blocked starting the optimized loopback server, leaving browser order-detail and installed PWA acceptance open.

The optional Android ledger mirror now uses the existing SQLCipher store and its OS-backed key. The `LOCAL_FINANCIAL` fixture flag controls retained reads. The mirror retains at most 12 statements of up to 2,000 indexed rows each and 100 opened documents, with 15-minute offline authorization. Oversized statements stay online and retain exact server pagination. Ledger results keep source amounts, currencies and publication metadata. The installed order pilot and production toggle leave financial persistence disabled pending security and accounting qualification.

Remaining release gates include editable local drafts and idempotent offline submission, full linked directory detail, global reference events, the image caching lifecycle, native financial acceptance, terminal Tally status coverage and installed PWA acceptance. The sustained runs below cover stock and customer commits. A sustained same-workspace run with financial publication and commercial actions, complete commit-to-screen timings and a device workspace A → B → A check remain open. Production remains **NO-GO**.

#### Sustained mixed writes and reconnecting clients

The disposable realtime fixture sustained 30 alternating stock and customer commits over a 60-second write window. At 100 clients, all 9,000 event observations reconciled against the durable feed. All 25 interrupted clients reconnected. Initial subscription p95 was 514 ms, reconnect subscription p95 was 1,397 ms, and durable-read p95 was 719 ms across 1,871 HTTP requests and 2.53 MB of response bodies. Stock-write p95 was 1,502 ms. The harness measured server requests and durable recovery independent of visible screens. `realtime-sustained-100.json` records request counts, latency distributions, Redis commands and the ready and ending container resource samples.

The original 250-client repeat subscribed all clients initially and recovered all 89 events per client through HTTP catch-up, but all 50 interrupted sockets missed the reconnect deadline. API logs recorded successful ticket HTTP responses and WebSocket handshakes that stalled before acceptance, with slow disconnect shutdowns on the single Daphne process. Staggering heartbeat phases alone left the same reconnect failure. The connection, heartbeat authorization and cursor lookups now use a bounded four-worker executor instead of the shared single-threaded executor. Ticket expiry, single-use redemption, access revocation and workspace checks remain in the admission path.

| Run | Durable events recovered | Reconnected | Initial subscription p95 | Reconnect subscription p95 | Durable read p95 | Stock write p95 |
| --- | --- | --- | --- | --- | --- | --- |
| 250 clients | 22,250 of 22,250 | 50 of 50 | 581 ms | 1,957 ms | 929 ms | 2,362 ms |
| 500 clients | 44,500 of 44,500 | 50 of 50 | 883 ms | 2,784 ms | 1,975 ms | 3,939 ms |

Both accepted runs executed 30 writes on a 60-second schedule. The 250-client run took 69.6 seconds including final catch-up and the 500-client run took 83.6 seconds. The latter used 1,996 HTTP requests, 11.45 MB of response bodies and a 15.4-second interruption and subscription window for the 50 affected clients. The isolated API used 149–165 MiB at the ready and ending samples. The initial 500-client burst timeout remains in the historical record. These results exercise stock and customer mutations with the existing durable sequence. They leave the one-second stock target open even before UI rendering. The fixture has no statement-level SQL instrumentation enabled. Continuous multi-agent workflows alongside financial publication, full SQL attribution, installed PWA and production-scale capacity remain open. Detailed samples are in `realtime-sustained-bounded-250.json` and `realtime-sustained-bounded-500.json`.

| Area | Existing producer and recipients | Client change and storage | Latest evidence |
| --- | --- | --- | --- |
| Opened order details | Committed order and order-item changes, scoped customer removals and workspace resets | Both browser roles invalidate the opened record and refetch it. Android uses the same change feed with SQLCipher. Offline copies have a short lease and expose no write controls. | Physical Android cold start. PostgreSQL authorization and IndexedDB scope, expiry and replay controls. Browser runtime acceptance outstanding. |
| Customer ledger statements | Existing committed financial-publication invalidations and authorized statement index and row APIs | The native pilot keeps the observed source amounts and publication scope in SQLCipher. Web continues live authorized reads. | Compiles and preserves existing regression results. Installed encrypted financial reads and expiry acceptance outstanding. |
| Realtime connection recovery | Existing signed ticket endpoint, Redis and durable change cursor | Bounded connection checks and staggered heartbeats keep the single shared socket and the current authorization contract. | Isolated sustained 100, 250 and 500-socket comparisons. |

The broad PostgreSQL suite passed 245 cases with 32 opt-in skips. A sync suite passed all 31 cases with the bounded connection executor. A final PostgreSQL run passed 250 sync, order, inventory, customer and agent tests using disposable writable media storage. This corrected the fixture configuration after a supplementary run hit two media-write errors on its read-only source mount. Flutter passed 458 tests, including the regression for overlapping detail refreshes. The web suite passed 115 tests and TypeScript passed. The disposable Redis reported `noeviction`, snapshot persistence and `appendonly=no`. Durable revocation and single-use ticket behavior across a crash that loses unsnapshotted keys remain security release gates. The existing product fixture stayed at revision 3 in maintenance with positive drain and zero provider windows.

### Shared order screens for local drafts · 14 December 2026

The customer picker, cart, scanner, product picker, size and quantity controls use the existing screens for eligible local drafts. Android resumes saved drafts through the customer picker and the existing Drafts tab. The browser keeps the same cart and product components within the cached order shell, so changing steps can run without a server navigation. The earlier offline sheet and its separate picker controls were removed. Order edits for existing server orders still run through their normal online controls.

Edits to an eligible draft persist through the existing SQLCipher or IndexedDB store. Surviving drafts retain the operation UUID and the exact pending submission. Place Order remains explicit and requires current server workspace authorization. The submission API accepts the cart's optional delivery date, transport and notes, and binds them to the same receipt as the line payload. Stock and prices are checked during submission. A retried submission cannot create a second order or reserve its stock again.

Retained orders use the same cards as live results. Quantity and status come from the authorized order projection. The price field uses a placeholder until an authorized value is available. Stable order IDs preserve the rendered card across updates. Filters and paging remain independent of background refresh. The Android customer name is plain card text and the surrounding card continues opening the order. Retained order details reuse the ordinary summary and item rows with read-only actions.

The first Edge development run opened the shared administrator cart online, used the same product screen offline and saved the line. It exposed a cold-start issue because the live workspace header is absent before the socket reconnects. The cold read now uses the saved customer directory's exact workspace and unexpired lease. Submission still requires the live workspace to match. The IndexedDB regression checks wrong-workspace reads and access removal. The optimized server launch and a new browser process launch were blocked by automatic approval review. Cold reload after the fix and standalone PWA acceptance remain unverified.

The final regression passed 458 Flutter tests, 116 web tests and TypeScript. The SQLite backend order suite ran 129 cases with one PostgreSQL-only concurrency skip and no failures. Its cases include retry, price and shortage rollback, editing, packing, dispatch, and saving the cart's delivery fields. The physical Samsung held a draft from build 70 before it disconnected from USB debugging. The phone last had airplane mode enabled for this test. Build 75 was packaged as `XL-Apparals-Catalogue-Test-0.2.64-75.apk` with the same Catalogue Test package and signing certificate as build 70. SHA-256 is `36526989bf63ea807e3b5f1ca5322399993c0396709c6224ba36f8c018e5cc72`. The phone disconnected before installation and verification of build 75. An earlier build installed a new standard-package app on the test phone. That app was removed, and the existing Catalogue Test installation was verified to remain.

### Background customer financial storage · 14 December 2026

The native client downloads the authorized customer balance and outstanding projection after it confirms the active workspace. It stages signed pages in SQLCipher, catches up to the durable change cursor, then activates the result in one transaction. An interrupted refresh keeps the previous authorized view until its lease expires. A different actor, workspace, source generation or financial period requires a fresh scope. The existing customer and Orders layouts are used throughout.

Current balances, outstanding coverage, aging and pending bills use the same financial observations as the live reports. Bill rows are indexed by customer and kept with their exact decimal values, currency, dates and publication evidence. Verified zero, partial coverage and unavailable evidence retain their distinct meanings. The first projection supports up to 200 local bills per customer. Customers above that limit keep the existing online bill pagination. Detailed statements and voucher documents continue to use the existing bounded on-demand store. The new projection covers customer balance and bill data. Bulk supplier data, the remaining accounting masters and current-year voucher summaries still need native projections. Browser financial reads continue through the authorized live APIs.

Scoped outstanding publications and balance movements invalidate affected customers. A quiet poll returns no rows. A company-wide publication replacement starts a fresh snapshot. Each page handles up to 25 customer records, with the same customer permissions and 15-minute offline lease as other protected financial reads.

The isolated PostgreSQL fixture returned three customers and three bills. Three one-row pages totaled 14,904 response bytes and 2.36 seconds including the first request. A quiet catch-up returned 434 bytes in 38.2 ms. One targeted invalidation returned a single customer in 170.6 ms and 9,282 bytes. These are single fixture samples measured through the Django test client. The targeted sample used a committed-publication signal within a rolled-back test transaction.

| Synthetic SQLite measurement | 2,000 customers and 1,998 bills | 10,000 customers and 9,999 bills |
| --- | ---: | ---: |
| Database size | 3,162,112 bytes | 15,704,064 bytes |
| Initial write time | 906 ms | 3,686 ms |
| Database open | 5.2 ms | 2.93 ms |
| Local name search p95 | 1.00 ms | 2.16 ms |
| Customer lookup p95 | 0.23 ms | 0.10 ms |
| Bill lookup p95 | 0.18 ms | 0.07 ms |

These measurements use the storage schema on desktop SQLite. Physical SQLCipher migration timing, peak memory and the 10,000- and 100,000-voucher client tests remain open. The measurements and samples are saved in `native-finance-sqlite-measurements.json` and `finance-projection-fixture.log` in the local catalogue acceptance directory.

Catalogue Test build 75 was subsequently installed on the Samsung. With airplane mode enabled, Wi-Fi disabled and the fixture API tunnel removed, the app cold-started and recovered the previously saved draft. Continue Draft opened the existing Order Details screen with its saved item, sizes, one set and ₹300 total. The original fixture connectivity was restored after the check.

Finance Test build 77 used a separate test package on the same Samsung, with a fresh app database and the isolated PostgreSQL fixture on port 19083. It requested the customer-finance snapshot before any customer report was opened. The initial response was 13,692 bytes, followed by 434-byte catch-up responses. After airplane mode, Wi-Fi disablement and removal of that fixture's USB API tunnel, the first visit showed INR 32,600 receivable, INR 725.20 opening, INR 33,000 closing and INR 30,000 across the pending bills. The bill list contained two pending bills and one settled bill at INR 0, with the unavailable due date preserved. The other two customers showed verified zero and no verified amounts respectively. Reconnect resumed the saved cursor and returned a 434-byte catch-up. After explicit sign-out, a second offline cold start required sign-in.

Android reported an 866 ms cold activity start. The first UI-tree inspections found the overview and bills at 2,275 ms and 2,306 ms after their respective taps. Those samples include the inspection cost and give an upper bound on first visible content. The APK SHA-256 is `ba3902e940d53166dca85f6aaa97b8575aec414cf4b210b25d06083592f49f1e`. The screenshots and HTTP access evidence are saved as `android-finance-77-first-visit-offline.png`, `android-finance-77-first-visit-bills.png`, `android-finance-77-opening-closing.png`, `android-finance-77-zero.png`, `android-finance-77-offline-after-signout.png` and `finance-projection-device-http-77.log` in the local catalogue acceptance directory. Flutter passed all 458 tests. The Catalogue Test app and its saved commercial draft remain separate from the finance fixture.

The guarded disposable PostgreSQL run passed all 48 sync, financial report and capture tests. It includes signed pagination, exact balances and bill counts, verified zero, targeted changes, unauthorized scope rejection and full replacement. A focused browser suite passed 20 finance, realtime and order workspace tests. Runtime browser and PWA acceptance still require the installed-browser checks below.

#### Optimized browser acceptance

Automatic approval review blocked the earlier optimized Next.js server launch and the new browser process launch. Run the following from the repository root on the development machine. Use the isolated commercial API on `127.0.0.1:19081` and the fixture administrator and agent accounts.

```powershell
Set-Location frontend
$env:NEXT_PUBLIC_API_BASE_URL = 'http://127.0.0.1:19081'
$env:NEXT_PUBLIC_LOCAL_CATALOGUE = 'true'
$env:NEXT_PUBLIC_LOCAL_DIRECTORY = 'true'
$env:NEXT_PUBLIC_LOCAL_ORDERS = 'true'
pnpm exec next build --webpack
pnpm exec next start --hostname 127.0.0.1 --port 13035
```

Check the administrator browser and installed agent PWA separately. After warming the authorized catalogue, customer directory and an order detail, cold-start offline and reopen each. Prepare and restart an editable local draft using the existing order pages, then reconnect and confirm that a retried submission returns one order and one reservation. Verify live financial refresh online, service-worker upgrade and storage eviction recovery, logout, role changes and workspace switching.

### Order route continuity and encrypted financial catalogue · 14 December 2026

Leaving Orders through the bottom navigation disposed the dashboard and its in-memory query. On return it rebuilt the selected tab while the local and live requests raced. The local branch added a temporary banner, omitted the amount and used a different packing count. The live refresh also inserted a progress bar that shifted the list. The four existing destinations now retain their route state. The list uses the existing card and order ID for both sources, keeps the current query during background refresh and discards obsolete responses after a workspace change. The retained payload carries the same order value, original split date, partial-dispatch flag and unpacked-line count. The dashboard clears protected state on scope changes and bounds the in-memory retained-order lease by the access session.

The physical Samsung recorded four warm returns from Customers, Stock and Stats, including a repeat from Customers. The first identifiable Orders frame matched the settled first card on all four returns in build 78. On build 75, the first card-area frames differed from the settled frame. The cropped-card template correlation was 0.844–0.849 before the fix and 1.000 on the four build 78 returns. The open filter panel also survived a return from Stock. The videos, frame inspections and analysis are `android-orders-transitions-before-75.mp4`, `android-orders-transitions-after-78.mp4` and `orders-transition-frame-analysis.json`.

The existing signed snapshot and SQLCipher path now stores verified ledger masters and groups, supplier balances and bills, and voucher summaries for the verified active accounting period. Ledger and group reads keep immutable database IDs and exclude unapproved identities. Linked customers can get their authorized ledgers and ancestor groups. Administrators get the complete verified active catalogue, including group counts and assignments. Account bank details, contacts and addresses are outside the new master payload. Unknown native ledger currency stays unspecified. Verified removal withdraws a record from the current projection while protected history stays on the backend. The Data Browser and Imported Masters reuse their existing group and ledger controls. Filtered configuration and assignment operations still use their existing authorized API.

Supplier rows use the published payable reports, including signed balances, advances and on-account amounts when verified. The store distinguishes a complete report, scoped coverage, verified zero and unavailable evidence. It indexes up to 200 retained bills per supplier. Larger bill lists use live pagination. Posted voucher summaries retain the exact party movements and source version, period, voucher status and currency when supplied. Optional and cancelled rows carry no posted movements. The current Data Browser can open the native voucher summary list offline. Full posting details and PDFs continue through the existing on-demand paths. The voucher and supplier projections are administrator-only at this stage, and Android has no separate supplier screen. Browser financial data remains on the authorized live APIs.

The disposable Android finance fixture supplied six ledgers, two groups, two suppliers with two bills, and four voucher summaries. On build 79 those components downloaded before visiting their screens. Their first response bodies totaled 13,447 bytes. A force-stop and online restart resumed all four components from their stored cursors. No unchanged records were returned. An isolated fixture rename and a new payment voucher version that kept the existing posting values produced one ledger row, one supplier row, and one voucher row. Responses were 893, 2,451, and 1,661 bytes. The phone advanced through those same deltas on reconnection and then received empty catch-up responses. This verifies durable delivery after an app restart. Push timing across API worker processes remains unmeasured. The HTTP evidence is `local-finance-79-cold-reconnect-http.log` and `local-finance-79-targeted-reconnect-http.log`.

Finance Test build 80 upgraded the existing separate test installation and cold-started with airplane mode enabled, Wi-Fi disabled and the finance tunnel removed. The existing Data Browser displayed `Testing Creditors`, the renamed `Device Payables Updated` ledger and `DEVICE-PAYMENT-002-UPDATED`. A compact network error replaces repeated failures from unrelated reads when those errors would obstruct valid retained results. The installed test evidence is `android-finance-80-offline-{groups,ledgers,vouchers}.png`. Build 80 SHA-256 is `401ef9bdc87634d39dfbfb3bda213b5d9f692ecb9d2deba8a01e1ac72ddf4529`. All 458 Flutter and 116 web tests passed on the final source.

The 79-case PostgreSQL run passed the new ledger, supplier and voucher projection checks, with three opt-in cases skipped. Two concurrency tests exposed an existing request-finalization lock. The status notification allocated the shared durable sequence before the surrounding accounting transaction committed. Request completion now persists the status event through the existing publication queue and allocates its cursor after commit. The 11-case follow-up passed both affected tests and the scheduling suite. Unrelated order creation, reservation, editing and packing finished in 323 ms while customer publication stayed open in a separate PostgreSQL session. Independent packing finished in 97 ms during a held full master publication and in 62 ms during a held native publication that rolled back. Sustained mixed-workload latency remains a release gate.

| Desktop SQLite capacity fixture | 2,000 ledgers, 10,000 vouchers, 4,000 bills | 10,000 ledgers, 100,000 vouchers, 20,000 bills |
| --- | ---: | ---: |
| Stored database | 7.19 MB | 65.71 MB |
| Serialized synthetic records | 3.78 MB | 33.50 MB |
| Local write and commit | 1.32 s | 13.82 s |
| Ledger search p95 | 0.45 ms | 1.84 ms |
| Customer voucher lookup p95 | 0.053 ms | 0.049 ms |
| Bill lookup p95 | 0.024 ms | 0.034 ms |
| Update 100 vouchers | 11.49 ms | 10.92 ms |

The capacity fixture used the SQLCipher schema and indexes on desktop SQLite. It exercised structured storage at the requested row counts. The byte figure measures serialized synthetic records before any HTTP envelope or compression. The desktop result leaves encrypted device capacity, process and SQLite memory, installed provider extraction at this scale, and commit-to-screen p95 open. Sample data and measurements are in `local-finance-coverage-v5-benchmark.json`.

#### Current realtime coverage and open paths

| Module | Existing publisher and consumer | Remaining verification or coverage |
| --- | --- | --- |
| Orders | Order and line commits, durable order invalidations, native list and web order views | Sustained simultaneous edits and commit-to-screen p95 |
| Inventory | Item, variant and size events and batched reservation updates | One-second visible update target at sustained load |
| Packing | Order-line changes and authorized order detail refresh | Full scanning and concurrent quantity-edit lifecycle on deployed clients |
| Dispatch | Status and partial-dispatch order changes and detail invalidation | Installed simultaneous dispatch and accounting contention |
| Items, prices, images and QR | Catalogue deltas and stable local catalogue identities | Image versioning, eviction and persistent thumbnail acceptance |
| Categories and size templates | Category mutations invalidate mounted category management and item forms on native and web. Size templates are static definitions in the current API. | Installed multi-client propagation and any additional mutable size configuration |
| Customers | Scoped changes, assignment invalidations and retained directories | Installed reassignment and entitlement expiry on the updated package |
| Suppliers | Supplier master and financial publication changes and native payable projection, live web payables | Provider-wide gross and lifecycle acceptance and installed web timing |
| Agents | Agent and account-state events and assignment invalidation | Full role and assignment matrix on installed clients |
| Ledger masters | Verified master finalization and scoped native pages | Legacy mapping mutation coverage and full provider lifecycle acceptance |
| Ledger groups | Verified group finalization and assignment invalidations | Same-GUID financial-year switching on a physical device |
| Financial reports | Current customer and supplier projections, published report invalidations and authorized web reads | Date-bound aging rollover and two-second visible freshness at p95 |
| Vouchers and payments | Movement publication and native administrator summary deltas. Existing agent reports use authorized ledger-specific APIs. Agent voucher documents and captured multi-party vouchers show the selected customer's own postings. | Installed agent PWA and provider lifecycle acceptance |
| Invoice status | Existing order events cover preparation. Job status and voucher state saves emit scoped administrator events for invoice and Tally status readers. | Bulk mutation audit and installed outbound recovery and terminal outcomes |
| Transport | Global reference mutations publish invalidations. Mounted browser management, order and customer selectors and native order, dispatch and customer screens refresh through the shared feed. | Installed multi-client transport propagation |
| Notifications | Existing push delivery and authoritative per-user order-read state. A private durable invalidation refreshes that user's read indicators. | Cross-device live delivery and alert types outside the existing Orders read indicators |
| Dashboard | Order, stock and scoped financial invalidations | Combined financial and commercial workload and all dashboard dependencies |
| Analytics | Main Android and administrator web reports refetch their selected period on relevant committed commercial changes. | Dependent analytics pages, low-stock and dashboard timing under load |
| Settings | Accounting preferences and mapping-rule saves publish administrator-scoped invalidations. | Broader business settings and all mounted setup consumers |
| Connector | Sync requests and runs publish state events. Android Sync Now and web overview consume them. | Installed connectivity transitions, progress and provider recovery timing |
| Fleet | Fleet creation and pause, acknowledgment and resume saves invalidate the administrator's overview. | Installed timing and readiness changes that have no pause update |
| Workspaces and financial years | Active workspace revisions, scoped projections and stale-response rejection | Installed A → B → A and same-GUID successor acceptance |

#### 15 December 2026 implementation and acceptance

The XL Apparals roadmap covers its stock, orders and Tally integration. Fabric-roll management belongs to R Joghani. The roadmap and gates above reflect the XL Apparals scope.

Transport and category tables are shared by their existing read APIs. Their events publish only an invalidation to the existing Brand feeds and carry no settings or accounting payload. Browser transport readers share the reference subscription and use the existing selectable values. The administrator dispatch form keeps an explicitly chosen value across a refetch. Durable Tally events are restricted to the active administrator scope. Current fleet provider-window telemetry continues through the existing polling path. The final PostgreSQL and Redis run passed 56 authentication, sync, fleet and customer ledger cases. A prior run had one fleet-year failure because a local write flag was inherited. Passing the explicitly read-only flags and real disposable Redis resolved the fixture failure. An initial Flutter run exposed a startup invalidation regression in analytics. The fix distinguishes initial authentication from a verified workspace change. All 459 Flutter and 116 web tests passed. TypeScript checking passed.

Agents continue to use the live customer finance and ledger APIs. Both captured and installed agent voucher documents now return the authorized customer posting only. The agent payload preserves the voucher date, number, type, status and signed ledger movements. Captured receipt amounts use the verified customer legs. Bank and other counterparty names, item details from whole vouchers, tax ledgers and unrelated accounting entries remain outside the agent document. The existing browser panels refetch only for their customer, a permission change or a report-wide financial invalidation. A customer removal invalidates displayed financial information immediately. Browser financial projections remain in memory.

Order read state already has an authoritative `UserViewedOrder` row. The mark-viewed endpoint now publishes a user-private workspace invalidation when that row changes. Native Orders reloads its read IDs through the existing API, and browser Orders removes a module-wide cache so each mounted view reads within the current session. The event carries only an invalidation. An isolated PostgreSQL case verified that two marks produce one event and that another user sees neither the saved read state nor its event. Eleven focused Flutter Dashboard tests and TypeScript checking passed after the follow-up. Existing push alerts continue through their current delivery system.

New clients can opt into `session_mode=rotating`. They get access credentials lasting at most ten minutes, and refresh rotation ends at the original session expiry. The backend serializes rotation by session in the existing PostgreSQL marker table. Refresh reuse revokes that family, including a newly issued access token. Logout preserves revocation through the family expiration. The Android opt-in is `--dart-define=ROTATING_SESSIONS=true` with `LOCAL_CATALOGUE=true`. It uses the existing OS-backed storage and shares one outstanding renewal across API calls. Existing Connector and browser logins remain compatible. The 22-case PostgreSQL authentication and WebSocket regression passed, including simultaneous reuse, logout, role scope and legacy compatibility. Apply `accounts.0007_session_marker` before enabling the opt-in and retain `orders.0027_local_order_submission`. Keep old clients on their current session contract during rollout. An interrupted rotation that consumes the old credential and loses the response requires sign-in if the old credential is presented again. A rolled-back client can reauthenticate through the legacy contract if its rotating access token expires. Leave the marker table and retention job deployed throughout rollback. HttpOnly browser sessions with CSRF protection, multi-tab rotation and installed Android renewal are open.

The product database check used a read-only PostgreSQL transaction. Dataset 1 remained at revision 3 under `MAINTENANCE`, with one clear acknowledgment, zero open provider windows, matching authorization and zero claimed requests, running jobs or held accounting operations. The product API, worker and scheduler stayed stopped. PostgreSQL was returned to its previous stopped state. No installed Tally call was needed.

The physical Samsung SM-S901E ran the separate Capacity Test package through the app's SQLCipher schema, staging, indexing and cursor transaction. The test writes at most 100 generated rows per batch, checks that staged records stay invisible until activation, and reopens the encrypted file with its OS-backed key. The file header is encrypted and temporary SQLite tables are configured in memory. A short test entitlement expired while disconnected and both customer financial reads and direct retained-record reads rejected the expired data. The debug instrumentation measured native storage and lookup latency using generated records and local staging.

| Physical SQLCipher measurement | 2,000 ledgers, 10,000 vouchers, 4,000 bills | 10,000 ledgers, 100,000 vouchers, 20,000 bills |
| --- | ---: | ---: |
| Encrypted database | 11.33 MB | 102.32 MB |
| Bounded staging and activation | 5.54 s | 57.01 s |
| Read-only database reopen and checkpoint read | 147 ms | 145 ms |
| Ledger search p95 | 11.58 ms | 20.27 ms |
| Voucher page p95 | 9.96 ms | 47.33 ms |
| Bill lookup p95 | 8.37 ms | 4.51 ms |
| Commit 100 summary changes | 42 ms | 164 ms |

Initial secure database opening took 359 ms in this run. Dart reported a process peak RSS of 406 MB. Android `top` sampled 81% of one CPU core during large staging. The device acceptance log is `final-realtime-android-capacity-confirmed.log`. Remaining measurements include HTTP download volume, peak temporary staging disk usage, migration duration, physical low-storage and force-stop recovery, and the first visible report frame. The test uses `stockflowProductFixture=true` and `stockflowCapacityFixture=true` only in the Android test build. Run `flutter test integration_test/financial_capacity_device_test.dart --no-uninstall --dart-define=API_BASE_URL=http://127.0.0.1:19991 --dart-define=STOCKFLOW_CAPACITY_FIXTURE=true -d <test-device>` with those Gradle properties. Keep `--no-uninstall` so Flutter leaves existing app installations alone during test cleanup.

The separate Catalogue Test build 81 opened the existing administrator fixture after force-stop. Android reported 674 ms to display the cold-start activity. A separate screenshot probe found the expected order card by 1,699 ms after a cold launch. Four warm returns from Stock, Stats and Users found the same card by 459–513 ms and preserved the Pending tab. Each warm sample matched the settled card image. The screenshot observations include USB capture and decoding, so they give upper bounds on first visible content. Evidence is `android-catalogue-81-orders-smoke.png`, `android-catalogue-81-orders-return.png` and `android-catalogue-81-content-inspection.json`. Build 81 predates the private read-state invalidation follow-up.

Next.js compiled the optimized isolated build. An earlier optimized launch answered on loopback in 1,053 ms. Automatic approval review rejected launching the rebuilt optimized test runtime together with the authenticated browser acceptance probe. To continue that check on the Windows host, start the existing disposable acceptance API at `127.0.0.1:19081`. From `frontend` use `npm.cmd run start -- --hostname 127.0.0.1 --port 13036` for the build compiled against `127.0.0.1:13037`. The existing isolated proxy script `final-realtime-loopback-proxy.mjs` in the acceptance directory binds `127.0.0.1:13037`. Sign in with the disposable administrator and agent accounts in independent browser profiles. Verify offline cold reload, retained catalogue, draft persistence and reconnect submission, then exercise the installed PWA, multiple tabs and live customer financial authorization.

The Linux 30-reader mixed-workload attempt recorded 805 completed requests over 84.8 seconds before its Windows connector test bridge stopped on a missing .NET runtime. It completed 394 concurrent financial reads at 13.21 seconds p95 and eight successful order mutations at 4.38 seconds p95. The native Windows run reached the mock connector and completed 1,648 requests, including 1,346 financial reads at 7.59 seconds p95 and 14 order mutations at 32.14 seconds p95. That run reached its 200-second reader limit, then exposed a missing incremental fixture flag. Both drains left zero open transactions. These runs used 120 additional ledgers. The partial results show progress and expose a latency gap. Full accounting reconciliation and the 100-, 250- and 500-client mixed gates remain open.

The native incremental retry reached synthetic master and voucher publication and the final reconciliation endpoint. It completed 3,951 requests in 469.2 seconds and sampled up to 34 PostgreSQL sessions. The 3,158 successful financial reads measured 4.04 s p50, 6.77 s p95, 8.23 s p99 and 10.85 s maximum. The 14 successful order mutations measured 5.46 s p50 and 43.04 s for p95, p99 and maximum. Their longest instrumented order lock wait was 2.44 s. The reader watchdog stopped demand at 412.8 s and the drain left zero open database transactions. The reconciliation endpoint correctly returned HTTP 403 because the scratch role lacked the approved `stockflow_lifecycle_rehearsal` role. Re-run full reconciliation only with the authorized synthetic role on the disposable cluster. The measured latency also exceeded the release targets. The isolated summary is `final-realtime-mixed-30-windows-summary.json`.

| Workstream | Implemented and automatically tested | Installed or performance evidence | Release gate |
| --- | --- | --- | --- |
| Orders and existing layouts | Retained routes, scoped cards and drafts, targeted read-state refresh | Catalogue Test 81 restored the Pending view after navigation and restart. Private read state passed PostgreSQL isolation and focused native regressions. | Two-device read-state delivery and commit-to-visible timings |
| Shared realtime | Category and transport invalidation, scoped accounting configuration, fleet and invoice status, existing analytics refresh | Synthetic PostgreSQL committed events, checked role scope and exercised fleet lifecycle. | Mounted-client coverage and timing for remaining modules in the matrix above |
| Agent finance | Current customer statements, bills and minimized voucher documents | Isolated PostgreSQL checked assignment, unrelated ledger denial, receipt signs and redaction. | Optimized agent browser and installed PWA |
| Authentication | Opt-in native refresh rotation, replay detection and logout | Concurrent PostgreSQL rotation and durable marker checks. | HttpOnly browser and CSRF cutover, multi-tab and physical renewal, recovery and failover |
| Native finance store | Encrypted bounded staging and atomic checkpoint | Both populated SQLCipher profiles passed on Samsung, including key reopen and store-level lease expiry. | Full HTTP activation, low-storage, interruption, physical revocation and same-GUID workspace switching |
| Navigation speed | Existing data paths and mounted-state retention | Orders screenshot observations and activity cold launch recorded. | Warm and commit-to-visible p95 across required screens |
| Browser and PWA | Optimized compilation, web regressions and live financial requests | Loopback runtime smoke. Approval review blocked authenticated testing with the optimized acceptance runner. | Actual optimized administrator browser and installed agent PWA workflows |
| Commercial and financial coexistence | Held-transaction regressions and runner with continuous report demand | The partial 30-reader runs recorded completed commercial and financial work with substantial latency. | Complete reconciliation and representative sustained client volume |

#### Commercial request performance follow-up · 15 December 2026

The earlier 43.04-second request was the final dispatch. The trace recorded 0.55 seconds in the lock calls it tracked for that request. It did not record enough detail to attribute the rest of the original request. The updated disposable harness records middleware wall time, per-thread CPU time, SQL call and lock durations, connection opening, database commits, report materialization, dispatch readiness, event publication and JSON rendering. These spans can overlap. This harness uses Django's request client and disables socket fan-out. Live HTTP admission, ASGI scheduling and Redis delivery need their own measurements.

Read-only PostgreSQL plans from the disposable 124-customer fixture measured 1.35 ms for the authorized customer selection, 8.06 ms of execution and 24.89 ms of planning for ledger association, and 0.23 ms of execution for the sampled voucher-version lookup. SQL call wall time in the concurrent runs includes client-side handoff and scheduling. PostgreSQL frequently showed sessions idle in transaction waiting for the client. The first instrumented run had a 29.07-second order creation with 9.37 seconds inside 25 SQL calls, 2.03 seconds inside observed lock calls, 0.38 seconds in commits, 1.79 seconds inside post-commit publication and 62 ms of Python thread CPU. The first fixture attempts stopped before full reconciliation because scratch login and isolation prerequisites were incomplete. The project guards required the restricted rehearsal role, PostgreSQL setting visibility, an approved synthetic database name and a matching temporary directory.

Financial reports reuse the exact verified snapshot IDs selected for the request, read the synchronization-run fields used by the report, and reuse capture metadata within the request. Dispatch batches the configured Sales and tax ledger reads inside the same company and connection. Dashboard and analytics group order status counts in a single query, with administrator-only draft visibility preserved on the dashboard. The verified source amounts, currency, report date and scope still come from the existing paths.

Set `TALLY_REPORT_CONCURRENCY=4` on an isolated worker to exercise the financial report admission limit. The default `0` leaves it disabled. The gate runs before ORM access on financial and archived outstanding reads and supplier payable reads. Each worker can hold up to 64 waiting reports. The queue waits up to 30 seconds. On exhaustion the API returns HTTP 503 with `Retry-After: 2` and a private, non-cacheable response. Normal order, stock and connector requests continue through the existing paths. The gate stores no financial results or credentials. The synchronous Django client exercised the comparison. A separate ASGI regression verified asynchronous admission, cancellation and unrelated order progress.

The corrected Windows PostgreSQL comparison ran the same 30 continuous readers and 120 synthetic party ledgers through native master and voucher publication, dispatch and accounting reconciliation. The optimized comparison below ends before the additional 25-order phase. The full baseline ran 1,085 s. The comparable optimized phase reached its reconciliation and event-recovery checks at 181 s, before the extra order phase. Neither watchdog stopped reader demand. Each full run drained with zero open transactions.

| Measurement | Corrected baseline | Optimized, four report slots |
| --- | ---: | ---: |
| Successful financial reads during the comparison | 5,738 | 1,142 |
| Financial read p50 / p95 / p99 / maximum | 5.45 / 8.71 / 11.96 / 17.98 s | 4.63 / 7.30 / 10.02 / 11.02 s |
| Financial SQL statement count p50 / p95 | 17 / 21 | 16 / 19 |
| Financial admission wait p50 / p95 | — | 4.02 / 6.28 s |
| Financial request time outside admission p50 / p95 | 5.45 / 8.71 s | 0.58 / 1.21 s |
| Successful financial reports per second | 5.29 | 6.30 |
| Successful core order mutations | 14 | 14 |
| Core order mutation p50 / maximum | 6.85 / 29.59 s | 0.96 / 4.20 s |
| Partial dispatch | 21.13 s | 2.03 s |
| Final dispatch | 23.36 s | 4.20 s |
| Peak sampled open transactions across the full runs | 33 | 9 |

The optimized full run completed 3,642 responses with 1,552 successful financial reads and no report admission rejections. It verified all 25 extra orders, 25 reservations, 25 packed sets, zero remaining fixture sets and zero extra invoice records. The 150 additional commercial calls had p50 1.65 s, p95 2.31 s and p99 2.51 s. Creation p95 was 2.33 s, reservation p95 1.26 s, line packing p95 2.06 s and placement p95 2.18 s, with 25 observations apiece. The retained financial report reconciled ₹680.00 receivable, ₹639.50 pending, ₹475.00 receipts, ₹400.00 payments, ₹50.00 advance and ₹25.00 on account in both runs. The optimized fixture recovered 867 durable changes through the HTTP cursor, reconciled the original dispatch stock and kept one job per intended invoice. Socket fan-out was mocked and no installed Tally operation was involved.

The reproduced baseline final dispatch spent 22.80 s inside 201 SQL calls, including 2.03 s in the observed lock calls, and used 531 ms of thread CPU. Readiness occupied 7.87 s and post-commit publication occupied 1.75 s. The optimized dispatch spent 3.90 s inside the same 201 calls. Its 1.21 s readiness and 1.94 s automatic approval spans overlapped SQL. This fixture's main dispatch improvement came from lower contention for application and database resources during reports. The four-slot queue protected commercial progress and still left finance and dispatch above target. The 100-, 250- and 500-client mixed gates remain pending. The sanitized comparison files are `final-commercial-baseline-summary.json` and `final-commercial-optimized-summary.json`.

The client profiler counted 19.28 MB of financial response bodies in the baseline and 4.90 MB in the shorter optimized phase. These are uncompressed application bytes from 5,736 and 1,140 reader responses. Host and PostgreSQL snapshots are in the two `final-commercial-*-resource-sample.json` files. The report queue measurements show that faster admitted requests increased throughput while most financial latency moved to waiting for capacity.

The final disposable PostgreSQL regression passed all 169 order, account, financial reporting, dispatch and workspace tests. The earlier broad invocation inherited an HTTPS redirect and failed at fixture setup. Correcting the host policy let all 167 then-loaded cases pass, and a scratch session was still open when that runner tried to drop its test database. The final runner used the isolated database retention option while the disposable cluster was active and included the two new ASGI cases. It exited successfully. All 116 web tests passed.

The Android voucher document now hides an open cached voucher when its lease expires. Customer ledger timers follow the displayed page even when a refresh starts under a newer request generation, and the ledger checks expiry on resume. The new Flutter regression kept a saved voucher open and verified that its party and amounts disappeared at expiry. The full Flutter suite passed 460 tests.

Catalogue Test 82 was installed over the separate test package on the Samsung SM-S901E. It reopened the existing fixture's Pending tab. Immediately after the upgrade, Android reported 783 ms to open the activity and Flutter submitted the first populated Orders frame 680 ms after Dart startup. Three repeat cold starts reported 389–493 ms to open the activity, 160–185 ms for local storage including 109–137 ms for secure session reads, and 517–573 ms from Dart startup to the first populated Orders frame. The timestamps come from separate measurement boundaries. The screenshot, startup sample and install log are `final-commercial-android-82-orders.png`, `final-commercial-android-startup.json` and `final-commercial-android-installed.log`. The widget lease regression and installed Orders smoke cover separate cases. Full device financial HTTP activation, physical report expiry and reassignment, and commit-to-visible latency remain open.

With the isolated API's USB forwarding removed, build 82 displayed two retained Pending orders and a count of zero. The existing count now uses the authorized retained projection when the normal count is unavailable and the retained list is serving the current view. Physical build 83 displayed both retained cards and a count of two under the same cold-restart condition. Android reported 380 ms for the offline activity launch and Flutter submitted the populated frame 470 ms after Dart startup. The test restored the USB forwarding and reopened Orders. The 21 focused Flutter tests passed after the count change. Device artifacts are `final-commercial-android-83-offline-orders.png`, `final-commercial-android-83-offline-launch.json` and `XL-Apparals-Catalogue-Test-0.2.72-83.apk`.

### Financial projections and protected browser sessions · 15 December 2026

Financial list and statement reads use the retained movement fields and leave the original invoice document in the detailed voucher response. Ledger membership uses an existence check for the exact verified ledger, customer, company and connection. A second verified job for the same ledger cannot duplicate the read. The administrator exposure query reads one current job per invoice and the review outcome it needs. Dispatch no longer prefetches its items before the locked operation reloads the order. The actual order lock, current stock and accounting checks still run within dispatch.

The 30-reader comparison held the PostgreSQL cluster, fixture, endpoint mix, worker counts, and 25-round commercial workload fixed. Clients ran a closed loop. One slow response delayed its client's next request. The synthetic run used the Django client, with separate PostgreSQL connections and muted socket fan-out. The queue is local to the worker in the deployed ASGI topology. With two workers at a setting of four, up to eight reports can be admitted before applying any upstream limits. A 30-second queued request returns a 503 and asks the client to retry after two seconds. An admission slot holds no accounting transaction until the request enters Django reporting.

| Full 30-reader sample | Financial p50 / p95 / p99 / max | Queue p95 | Admitted work p95 | HTTP 200 / 503 reports | Successful reports/s | Commercial p95 | Peak open transactions |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Before changes, four slots | 4.44 / 9.81 / 11.72 / 12.82 s | 8.45 s | 1.35 s | 1,529 / 0 | 6.35 | 2.13 s | 9 |
| After changes, admission disabled | 3.62 / 6.05 / 7.94 / 19.46 s | — | 6.05 s | 8,649 / 0 | 7.84 | 15.27 s | 34 |
| After changes, two slots | 5.96 / 12.05 / 30.01 / 31.80 s | 9.83 s | 0.81 s | 939 / 4 | 4.42 | 1.31 s | 7 |
| After changes, four slots | 4.59 / 6.60 / 13.06 / 13.82 s | 5.94 s | 0.94 s | 1,497 / 0 | 6.16 | 2.36 s | 9 |
| After changes, eight slots | 4.15 / 5.62 / 11.45 / 17.57 s | 4.28 s | 1.66 s | 2,748 / 0 | 6.98 | 4.48 s | 13 |

The principal matched runs each completed 164 commercial mutations and all synthetic accounting checks. Four additional dispatch requests in each run were intentional 400 and 409 controls. The workstation observed no open transaction at drain. The admission-disabled run took 1,103 s compared with 243 s at four slots, and its final dispatch took 25.67 s. Peak database sessions reached 36 in each completed run. Final traces measured queue depth p95 of 29 at two slots, 27 at four and 23 at eight. The two-slot run shortened commercial p95 and increased financial queuing. Its four 503 responses are included in the financial percentiles. The harness verified each retry response and let the affected reader continue after two seconds. The earlier two-slot trial produced six 503 responses and ended with an error in its assert-on-any-error reader. Four slots avoided the two-slot rejections and the commercial delays seen at eight slots or with admission disabled. This setting is the candidate for another isolated trial.

| Successful operation | Samples per four-slot run | Before p95 | After p95 |
| --- | ---: | ---: | ---: |
| Order creation | 25 | 2.13 s | 2.05 s |
| Reservation | 25 | 1.53 s | 1.28 s |
| Order notes edits | 25 | 2.20 s | 2.36 s |
| Packed-status commits | 25 | 2.05 s | 2.46 s |
| Placement | 25 | 2.34 s | 2.48 s |
| Packing line updates | 25 | 1.86 s | 1.85 s |
| Partial dispatch | 1 | 2.10 s | 2.01 s |
| Final dispatch | 1 | 3.44 s | 3.44 s |

Final dispatch took 196 database calls after the change, down from 201. The administrator and agent report queries still used 18 SQL statements at combined p95. Observed SQL call time was 625 ms p95, and the final report aggregation was about 1 ms p95. The transaction and projection spans include SQL. The direct client cannot isolate network completion, ORM hydration, or ASGI scheduling delay. Versioned voucher documents and historical financial reconstruction need separate transport and large-history measurements. The comparison remains below the next load-test gate. Keep `TALLY_REPORT_CONCURRENCY=0` for standard deployments.

The legacy master claim poll and invoice claim poll now invalidate their visible administrator status when a batch of expired claims changes state. They record one existing-feed event per affected connection and event type in the same transaction as each bulk change. An idle poll does not publish an event. Scoped publication uses the existing cursor and WebSocket.

The broader PostgreSQL run exposed a change-feed sequence lock on the start of a grouped outstanding publication. Start now defers its run-status event through the same pending publication mechanism as finalization. With the 12-ledger publication held before commit, the agent order committed in 66.5 ms. Grouped publication used 66 statements and 59.0 ms on the focused fixture, compared with 802 statements and 645.4 ms for individual publication. The change-driven planner's no-change repeat took three statements versus 11 for the first plan. This measurement excludes creation of the synthetic request row on both sides.

Uploaded variant photos already use a new filename for each replacement. Their previous version now remains available until the item transaction commits. A rolled-back replacement leaves the current photo usable. Native thumbnails use the existing bounded disk cache. Installed authorization removal and browser thumbnail persistence are still separate acceptance cases.

The browser session uses the existing rotating credential and PostgreSQL session marker. Set `BROWSER_SESSION_ENABLED=True` on the backend and build the frontend with `NEXT_PUBLIC_BROWSER_SESSION=true` for an isolated HTTPS origin. Route `/api/` and `/ws/` from that same origin through the existing proxy. Leave `NEXT_PUBLIC_WS_BASE_URL` unset for a web release build. The trusted proxy must overwrite forwarded host and scheme. Apply `accounts.0007_session_marker` and the existing S01 migration `accounts.0008_password_recovery_credentials` before bringing up the integrated application. [S02 acceptance and migration](tally/PHASE_13_S02_BROWSER_AUTHENTICATION.md)

Browser access and refresh cookies are HttpOnly, Secure, host-only and SameSite=Lax. The browser obtains a masked CSRF token from a non-cacheable same-origin endpoint. Unsafe API calls enforce Django CSRF protection and the application origin. A separate readable cookie carries the session identity and deadlines. Each authenticated API request sends the session identity so a stale tab cannot act using another account's cookies. That identifier has no authentication authority. Local catalogue checks use it to fence stale work. [Django CSRF protection](https://docs.djangoproject.com/en/5.2/ref/csrf/) · [DRF authentication](https://www.django-rest-framework.org/api-guide/authentication/)

The browser uses an origin-wide Web Lock for login, logout and refresh. If a refresh may have consumed its credential before the browser received new cookies, the app ends the local session and requires sign-in. An offline logout hides the session locally and attempts to revoke it when the browser reconnects. The server retains strict reuse detection. Native and connector sign-in keep the existing token contracts. [Web Locks API](https://developer.mozilla.org/en-US/docs/Web/API/Web_Locks_API)

Current deployment configuration remains in place until HTTPS browser and installed agent PWA acceptance. New production web builds require the rotating profile. For rollback after qualification, retain a known-good cookie-authenticated frontend and generation-aware backend. Leave the session marker and credential generation migrations and scheduled retention in place. Add the application origin to the existing allowed origins for WebSocket upgrades. Configure the reverse proxy to bypass its cache for `/api/`. Cookie-authenticated API responses also carry private no-store headers. Verify that cookie headers, CSRF tokens and socket tickets are absent from request logs and that `/api/` remains outside the service-worker cache.

All 119 web tests passed, including coordinated simultaneous renewal, a lost refresh response and revocation after offline logout. TypeScript passed. The opt-in optimized Next.js build compiled and generated all 35 static pages in the independent same-volume build directory. The earlier scratch build on a different drive could not resolve the existing Windows dependency links. The authenticated browser and installed PWA still require the existing approved manual launch.

A separate Daphne TLS fixture accepted browser login and refresh, issued a realtime ticket, and denied profile access after logout. The client verified the local TLS certificate. The login and renewal bodies contained no credentials. The actual cookies were HttpOnly, Secure, host-only and SameSite=Lax. Profile responses were private and non-cacheable. The initial HTTPS test sent a workspace revision without the current commercial protocol header and correctly received HTTP 409. Retrying with both headers returned the expected INR 31,000 verified receivable and completed 96 financial and commercial reads. Browser tabs and installed sockets still need the manual test.

| HTTPS control, 12 sequential reads per endpoint | p95 |
| --- | ---: |
| Customer financial overview | 375 ms |
| Outstanding bills and aging | 392 ms |
| Voucher and receipt summaries | 263 ms |
| Company financial summary | 278 ms |
| Supplier payable request with no supplier evidence | 113 ms |
| Ledger statement request on the small synthetic fixture | 356 ms |
| Commercial dashboard | 92 ms |
| Commercial analytics | 143 ms |

These are complete local HTTPS response times on the small fixture, separate from the continuously loaded comparison. Raw request timings are in `final-finance-https-summary.json`; the 30-reader traces are `final-finance-*.trace.json` in the same isolated evidence directory. The 17-case image edit matrix passed, including rollback and after-commit deletion. The guarded PostgreSQL follow-up passed nine cases after the initial 250-case run exposed three failures.

The separate Catalogue Test build 84 upgraded in place on the Samsung SM-S901E. It reopened the two Pending fixture orders. Android reported an 885 ms cold activity launch. Flutter submitted the first populated Orders frame 832 ms after Dart startup. From creation of their respective screen states, the first measured order detail and packing frames took 112 ms, Inventory took 56 ms and Customers took 40 ms. These are individual samples on the existing isolated commercial fixture. The phone left the test app before the customer picker check. Verified screenshots and install evidence use the `final-finance-android-84-` prefix in the existing local catalogue evidence directory. All 460 Flutter tests passed. Full physical financial HTTP activation, large-volume interruption recovery and the new finance-screen timings remain open.

### Final optimization verification · 15 December 2026

The isolated report-sharing trial and dispatch changes passed the corrected 251-case PostgreSQL gate. The 30-reader target is still open. The closure records the matched and distinct-session measurements, physical Android observations, HTTPS supplier evidence and the outstanding browser and PWA cases. Keep the report-sharing and browser session pilots disabled for standard deployments. [Final optimization verification](tally/PHASE_13_FINAL_OPTIMIZATION_CLOSURE.md)

## Scaling

### Stock writes during sustained catch-up · 14 December 2026

The isolated profile interleaved 30 stock and customer mutations over 60 seconds with 500 subscribed clients, 50 reconnects and waves of 20 feed readers. Each nested stock PATCH allocated four separate sequence rows across its Item, Variant and Size saves and catalogue timestamp update. Four post-commit group sends delayed the HTTP response. The disposable profile measured 45 SQL statements per stock write and eight per typical administrator feed read. The sampled PostgreSQL sessions were primarily waiting for the client, and capture did not establish row-lock contention as the dominant cost. JSON rendering was below 1 ms at p95. The single Daphne loop still showed measurable scheduling delay under catch-up.

Inventory writes now stage their notifications alongside the business transaction in the existing publication queue. The sequence allocation and grouped notification run after the inventory locks release. Every original event keeps its durable identity, scope and sequence. Change reads use one observation of the retention boundary and tail, skip row reads at the tail and skip the unused administrator agent lookup.

| Measurement | Before, 500 clients | After, 500 clients |
| --- | ---: | ---: |
| Stock HTTP request p95 | 5,117 ms | 2,455 ms |
| Stock publication span p95 | 3,003 ms | 336 ms |
| Stock Redis group-send span p95 | 2,282 ms | 324 ms |
| Typical stock SQL statement count | 45 | 27 |
| Durable feed read p95 | 2,087 ms | 1,601 ms |
| Typical administrator feed SQL statement count | 8 | 6 |
| Customer write p95 | 1,947 ms | 3,540 ms |
| Reconnect subscription p95 | 3,749 ms | 5,262 ms |
| HTTP requests | 2,001 | 2,293 |
| Durable event observations | 44,500 of 44,500 | 44,500 of 44,500 |

The single-process runs recovered all 50 interrupted clients. At 100 clients, the updated profile measured 1,038 ms stock write p95 and 587 ms durable feed p95. At 250 clients it measured 1,431 ms and 983 ms. Distributions vary with the reader waves and reconnect timing. The faster 500-client run had four reader batches instead of three. These runs leave visible-client latency and production capacity unverified. Sanitized timing breakdowns and workload summaries are `realtime-profile-before-500-requests.jsonl` and `realtime-profile-{before,after}-500.json` in the isolated acceptance directory.

The final code, including PostgreSQL session and ticket markers, repeated the 500-client workload on one Daphne process and on two sharing the same listener and laptop resources.

| Final 500-client profile | One worker | Two workers |
| --- | ---: | ---: |
| Stock write p95 | 1,532 ms | 1,524 ms |
| Customer write p95 | 1,936 ms | 2,205 ms |
| Durable feed read p95 | 948 ms | 938 ms |
| Reconnect subscription p95 | 2,673 ms | 2,138 ms |
| API memory at final sample | 147 MiB | 272 MiB |
| HTTP requests | 2,865 | 2,896 |

Both runs handled 30 mutations over the same 60 seconds, recovered 44,500 of 44,500 event observations and reconnected all 50 interrupted clients. The single-worker profile recorded four Redis GET commands and 68 client metadata commands during the workload, down from 3,339 and 3,920 in the pre-marker profile. The marker lookup moved to PostgreSQL. The second worker shortened reconnection with little stock-write benefit and higher memory use. The one-second stock target still requires commit-to-screen acceptance. The workload files are `realtime-protected-1-worker-500.json` and `realtime-protected-2-worker-500.json`.

### Local drafts, financial reports and session durability · 14 December 2026

The Android order picker and both browser customer pickers can open a local draft for an authorized retained customer. A draft keeps the customer identity, variant QR, displayed price, size group, quantity, operation UUID and submission state. It survives ordinary catalogue replacement. Android stores it in the existing SQLCipher database under the account and workspace. The browser uses a separate IndexedDB object store inside the existing database. Draft access requires a current lease on the corresponding customer projection. Browser edits use a stored revision to reject a stale tab. Both clients explicitly submit after reconnection and retain the submitted payload when the result is unknown. Editing an existing server draft remains online.

The authorized submit endpoint checks the pinned workspace, customer and item access, size and expected price. Reservation, order placement and the unique operation receipt commit together. The normal order and stock paths continue to own reservation and placement. Repeating a committed operation returns the original visible order and cannot reserve its stock again. On a price or stock conflict the entire request rolls back and preserves the client draft. A receipt survives order removal. Apply `orders.0027_local_order_submission` and grant the runtime role the table and sequence access used by the intake path.

On the physical Samsung, Catalogue Test build 68 saved a two-set draft at ₹100 per piece with the isolated API tunnel removed. The build 69 upgrade and force-stop replay reopened it in airplane mode. The submit action was disabled. Restoring connectivity enabled the action, and one tap created standalone order #15 with two reserved sets and no invoice. The same fixture request returned one HTTP 200. Build 69 evidence is `realtime-android-offline-draft-69.png` and `realtime-android-draft-confirmed-69.png`.

Native customer finance screens reuse the encrypted on-demand page store and the existing reports, including their scope, pagination and capture provenance. Each retained report is keyed by account, workspace, customer or connection, report part, page and reporting dates. The 15-minute limit is capped by access expiry. A successful authorized read replaces its page, and a definitive denial invalidates it. Browser reports continue to use authorized live reads. This pilot covers opened customer overview, bill and receipt pages as well as the previously retained statements and exact vouchers. Bulk ledger masters, current supplier/payable observations, finance catalogue and large-population native measurements remain separate acceptance gates.

An independent synthetic PostgreSQL workspace published the three reference bills and the signed receipt through the existing financial contract. Build 69 displayed INR 31,000 receivable, INR 30,000 pending, INR 45,000 receipts and the signed INR −45,000 source receipt. It showed a settled INR 0 bill separately from pending amounts. Build 70 reopened the saved INR 32,000 receivable, the INR 20,000 bill and the signed receipt after an upgrade and cold restart with airplane mode on and the API USB tunnel removed. The first screen inspection found the saved overview in 2,212 ms after opening the panel. Android reported a separate 1,359 ms activity launch before navigation. With the report open and the network restored, a new publication updated the displayed receivable to INR 32,600 by the first inspection at 3,486 ms. Partial bill coverage stayed marked. A second customer showed verified INR 0 and a third showed that no verified amounts were available. Screenshots and the timing sample are in the isolated acceptance directory. Web financial data is outside IndexedDB and the service-worker cache.

The synthetic finance logout returned HTTP 204. An airplane-mode restart required sign-in. The previous isolated commercial account then opened without showing synthetic finance data, and the phone's USB tunnel was restored to the commercial backend. The dedicated build is `XL-Apparals-Catalogue-Test-0.2.59-70.apk`, SHA-256 `5611f64c96ab079d26b41996330408a584698e0e909df6f2a43f159e96e5f0d0`. The observed labels establish fixture account isolation. Physical verification of entitlement expiry, ledger reassignment and same-GUID workspace switching remains open.

PostgreSQL now keeps spent WebSocket ticket identities and revocations for newly issued sessions. After killing and restarting a disposable Redis process with snapshotting and AOF disabled, its volatile marker was gone. Against the same isolated database the spent ticket, revoked access and ticket for the revoked session all remained denied. A healthy session and fresh ticket worked. Existing signed sessions use the legacy Redis marker until they reauthenticate. A production cutover requires legacy session expiry or a deliberate reauthentication. Short-lived access with rotating refresh, HttpOnly browser authentication and failover acceptance across PostgreSQL deployments remain open.

Earlier load tests on a single dev-machine Daphne process (Redis layer, 200-byte
events): 50 clients at 20 writes/s and 100 clients at 10 writes/s delivered
100% of events under 700 ms. At 20 writes/s x 100 clients delivery fell to
71%; at 40 writes/s it fell to 25% and writes slowed to ~2 s (fan-out runs
inside the request path). One Daphne process therefore handles roughly
1,000 fan-out messages/s.

- Dropped pushes are not lost updates: every client detects sequence gaps and
  re-fetches from `/api/sync/changes/`, so overload shows up as latency, not
  corruption. Watch for `over capacity` lines in the ASGI log.
- In the later isolated Redis microbenchmark, publishing 200 changes took a median of 816.0 ms with 200 group sends and 6.4 ms with two. The 50- and 100-client end-to-end scenarios still need retesting with the batched path.
- When scaling Django behind Nginx, Redis shares fanout and atomic ticket-use state between workers. Tickets are signed by the application. Each live socket belongs to the worker that accepted it.
- Raise `SYNC_CHANNEL_CAPACITY` for burstier traffic; it buffers drops at the
  cost of memory (~200 bytes/event/connection).

## Native offline entitlement

The 18 December approved policy allows a signed native offline grant to outlive the short access JWT. The deadline is the earliest of eight hours from issuance, session-family expiry, the applicable permission deadline and any stricter projection or security deadline. API authentication, refresh rotation and server-authoritative writes continue to require online authorization. Browser and PWA finance remain online-only under the approved platform policy. Legacy native grants retain their access-token cap until replaced with newly qualified independent grants.

An authenticated protocol-2 projection response issues a native entitlement on the final delta page. This includes an empty delta that confirms the stored cursor is current. The existing signed scope binds the API origin, native installation ID, session, projection and workspace. The scope includes user, tenant, role, business and agent identity. Current filters and durable access-change events enforce individual customer assignments. Browser sessions continue receiving their existing minimized commerce projections under their own leases.

Android verifies the server's ECDSA signature using the signing key delivered over the authenticated connection. HTTP issuance is limited to loopback for local fixtures. The grant and its time anchor are stored in the existing authenticated SQLCipher database. The app compares elapsed time since boot with the time sampled before the network request. This counts suspension and reconnect overhead against the grant. A force-stop can preserve access during the same Android boot. A different boot or a missing trusted time sample requires online renewal. Older rows preserve their existing cursors and require one connected delta before offline access resumes.

Expiry does not clear encrypted records, checkpoints or draft operations. Multi-page catch-up applies each page and preserves its durable cursor. The affected projection stays hidden until the last page completes authorization. A quiet delta renews access without replacing records or changing their data timestamp. Scope invalidation and a server-retention reset use the existing snapshot for the affected projection. Definitive authentication and authorization failures use the existing removal paths. Logout and account replacement clear protected data. Company switching keeps drafts under their original company and requires authorization for the exact current revision.

Standalone on-demand finance retains its shorter window. The browser and PWA store no financial payloads. The existing administrator PIN continues to authorize protected actions through the backend. A disconnected device cannot learn about a new revocation until reconnect. A signed grant therefore limits how long already-authorized data can remain available offline.
