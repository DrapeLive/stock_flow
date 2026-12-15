# OF-01: offline and realtime source audit and first corrections

15 December 2026. **Production remains NO-GO.**

The user confirmed that complete supported offline operation and application-wide automatic freshness are mandatory release requirements. The [release-gate register](OFFLINE_REALTIME_RELEASE_GATES.md) now records that decision in the project. This audit starts the implementation work and identifies what still prevents acceptance.

The [laptop follow-up](OFFLINE_REALTIME_LAPTOP_VERIFICATION.md) records PostgreSQL and Samsung verification and closes the bounded customer and agent rename propagation gap. The other release requirements below remain tracked in the register.

## Scope and provenance

Reviewed `DrapeLive/stock_flow`, branch `tally-integration`, at source commit `77a4dec7c43afe64ee98f571c8d11ca13b10e10c`. Backend, Flutter and Next.js/PWA entry points were reviewed in parallel, with independent review of the web and native corrections. Source files were obtained from the connected repository at that pinned commit. This hosted source snapshot does not contain uncommitted changes from the user's Windows laptop.

The audit traces the existing catalogue/directory projections, change feed, event publication, browser draft store, reconnect paths, native protected storage and documented acceptance. It is an initial source audit with targeted regressions, not exhaustive verification of every screen, mutation entry point or operational workload. The historical device and performance results in the [deployment guide](realtime-sync-deployment.md) and [optimization closure](tally/PHASE_13_FINAL_OPTIMIZATION_CLOSURE.md) retain their original boundaries.

No schema migration or dependency pin change is introduced. The existing feature defaults, explicit online order placement, stock reservation, packing, dispatch and accounting authority are preserved. This pass did not contact the production database, installed Tally, a physical phone or a signed-in product browser.

## 1. Corrections in this pass

### A. Protect a replacement draft from an old browser tab

The browser draft key contains owner/workspace and customer. Its revision restarts for a new draft. Previously, a delayed editor or submission confirmation for an earlier order could overwrite or delete a replacement draft if the revision numbers happened to match.

`saveLocalDraft` now checks both the revision and immutable operation UUID within the same IndexedDB write transaction. Rejected writes continue through the existing conflict-handling path. Same-operation editing remains supported.

Two new regressions first failed against the original code: a stale editor overwriting the new draft, and a delayed confirmation deleting it. They pass with the correction.

Sources: [draft store](../frontend/lib/sync/catalogueStore.ts), [store regressions](../frontend/tests/lib/catalogueStore.test.ts).

### B. Recover browser changes when a proxy rejects WebSockets

Successful ticket requests could be followed by repeated failed socket handshakes. Without `sync.ready` or a heartbeat, the browser retried the socket but did not retrieve missed changes.

The reconnect ticket's tail now wakes the existing HTTP reader when it is ahead of the applied cursor. The client does not adopt the ticket tail as an applied cursor. Initial baselining, session/workspace guards, duplicate handling and retry backoff are preserved.

A regression reproduced the failed-handshake gap and now passes. An additional control verifies that the existing ticket-503 path continues through authenticated HTTP state discovery and delta recovery without constructing a WebSocket. Indefinitely hung transports and installed-browser delivery remain separate acceptance cases.

Sources: [web transport](../frontend/lib/sync/syncClient.ts), [transport regressions](../frontend/tests/lib/syncClient.test.ts).

### C. Detect pruning during a backend change-feed read

The general changes endpoint read its retention boundary before querying events. If retention cleanup ran between those steps, it could acknowledge the tail without reporting that unseen events had been removed.

After materializing the authorized rows, the endpoint now rechecks the retention watermark. A newly uncovered starting cursor returns an empty change list and `resync_required=True`. A watermark exactly equal to the requested cursor remains valid. The no-change path adds no watermark query.

The regression executes the real Django endpoint and prune task with a deterministic interleaving. It is not a concurrent PostgreSQL performance measurement.

Sources: [changes endpoint](../backend/apps/sync/views.py), [sync regressions](../backend/apps/sync/tests.py).

### D. Deliver customer removals to the previously authorized agent

An existing customer becoming inactive, or an imported TALLY customer entering a non-serving status such as `REVIEW`, emitted an ordinary update. Current authorization then hid that update from the former agent. The retained directory received no removal ID.

These changes now emit `invalidated` to the existing scoped audience. The authorized projection supplies the tombstone. Existing outgoing-agent/company invalidations and workspace provenance remain intact. Imported `MISSING` customers retain their existing eligibility, and administrators retain their existing review visibility.

Regressions cover deactivate/reactivate, imported REVIEW, an unassigned agent, administrator visibility and restoration through MISSING and ACTIVE. A disconnected device still relies on its bounded offline authorization until it reconnects; this does not promise instantaneous revocation without connectivity.

Sources: [customer signal](../backend/apps/sync/signals.py), [sync regressions](../backend/apps/sync/tests.py).

### E. Keep a customer publication atomic with its durable events

The customer batching context swallowed append failures even when its caller had an open business transaction. Both the bulk append and per-row fallback could fail while the caller continued normally.

The context now propagates the append failure when an outer transaction is active, matching the existing single-event policy. Customer changes and their durable events roll back together. The existing autocommit fallback is retained; this change does not claim transactional guarantees for writes already committed outside a transaction.

The fault-injection regression verifies that neither the customer nor event/cursor rows survive the failed transaction, then publishes two healthy customers with the expected two scoped events. No lock, schema or admission setting is added.

Sources: [publication context](../backend/apps/sync/events.py), [sync regressions](../backend/apps/sync/tests.py).

### F. Keep native HTTP synchronization alive after a ticket 503

The native client previously called `stop()` when the ticket endpoint returned 503. That canceled HTTP catch-up, connectivity observation and lifecycle recovery as well as the socket.

It now keeps the lifecycle active, discovers the current authorized workspace over HTTP if needed, and uses the existing adoption/resynchronization and catch-up paths. Socket ticket retries have a minimum 30-second delay plus jitter for this response. Generation checks reject delayed responses after session shutdown.

Three Flutter regressions were added for continued HTTP recovery and bounded retry, a late ticket failure after stop, and a late fallback workspace response after sign-out. **They have not run here:** the Flutter executable is unavailable. Source review is not runtime acceptance.

Sources: [native transport](../mobile/lib/core/sync/sync_client.dart), [native regression cases](../mobile/test/sync_http_fallback_test.dart).

## 2. Verification

The [machine-readable verification record](evidence/offline-realtime/2026-12-15-verification.json) contains the tested source hashes, tool versions, commands, results and evidence files. No result from an earlier build is counted as a new pass.

| Check | Result and boundary |
| --- | --- |
| New web failure reproductions | Three new bug regressions failed against the original source for the expected draft/handshake behavior. |
| Focused web tests | 20 passed across draft storage, catalogue scope and synchronization, including the new ticket-503 control. |
| Full web suite with the repository lockfile | 124 passed across 23 test files in 8.24 seconds. Initial source-materialization and network-dependent QR failures are retained in the verification record. |
| TypeScript | Passed with the repository's locked dependencies. |
| Backend failure reproductions | Retention race, inactive customer, imported REVIEW and swallowed batch-append failure reproduced. The valid cursor-boundary control passed. |
| Backend focused regressions | 5 passed in 2.420 seconds on isolated in-memory SQLite. |
| Full backend sync module | 39 attempted: 38 passed and one PostgreSQL-dependent fixture error. The same error was reproduced on original source. |
| Native transport tests | Three cases added; unrun because Flutter/Dart are unavailable in this workspace. |
| Physical Android, optimized browser/PWA, PostgreSQL concurrency, provider and load checks | Not executed in this pass. |

The backend error is `NamedDirectoryTests.test_supplier_directory_uses_current_published_master_coverage`. Its fixture correctly requires PostgreSQL integrity guards through `commercial_relationship_write`. The guard was not bypassed, mocked or disabled. This run is not reported as a fully green backend suite.

Backend tests used Python 3.12.16, Django 5.2.20 within the declared dependency range, SQLite 3.55.0, in-memory Channels and local-memory caches. The existing SQLite test settings disable application migrations. Those results cannot qualify PostgreSQL constraints or schema migration. Provider/invoice/ledger/outbound write flags were explicitly disabled.

The full web run used Node 24.24.0 and pnpm 11.9.0 with the repository's unchanged frozen lockfile: Vitest 4.1.9, TypeScript 5.9.3, Next.js 16.2.2 and React 19.2.3. An initial 121/124 run lacked two binary PNG fixtures and encountered a QR decoder timeout. Restoring the exact pinned fixtures left 123/124 passing. The existing QR test described offline decoding but allowed ZXing to fetch its WASM from a CDN. The [QR parity harness](../frontend/tests/lib/qr-label-parity.test.ts) now supplies the installed lock-pinned WASM bytes and rejects/asserts zero network fetches. Its assertions and five-second timeout are unchanged. The final complete run passed 124/124. This is a test-harness correction, not qualification of the installed product's offline scanner assets.

The final web log contains a duplicate-key warning in the existing Tally incident test. That test passed; the warning is retained and was not investigated as part of these focused synchronization corrections. No optimized frontend build or browser/PWA runtime test was executed in this pass.

The Graphify navigation and update commands were attempted, but the CLI is unavailable. The checked-in graph report and already located source paths were used for navigation. No knowledge-graph rebuild is claimed; this is a tooling limitation, not a new product release gate.

## 3. Confirmed remaining release blockers

| Area | Finding and required next work |
| --- | --- |
| Dependent names and labels | Order projections embed customer/agent names but consume only order events. Customer projections embed agent names but consume only customer events. Web retained cards render those stored fields. Add bounded dependency propagation and tests above the 100-row delta window. Merely widening client subscriptions cannot repair an empty server delta; truncating an expanded related-ID list is unsafe. |
| Full offline customer/agent detail | Current directory records are minimized selections. Contact, address, GST/PAN and full linked detail are not established by these projections. Define the permitted protected fields and implement/qualify the existing detail screens. |
| PWA route coverage | The service worker covers catalogue, customer picker, order-list/history and bounded order-detail shells. Customer-detail, analytics and most management routes do not have complete standalone offline support. Qualify both route hydration and retained data. |
| Offline images | The browser service-worker allowlist excludes media URLs. Ordinary browser cache behavior is not a managed offline image lifecycle. Native fetched-image caching does not prove complete preload, eviction or authorization-revocation behavior. |
| Dashboard, analytics and reference data | Complete retained summary/reference coverage, derived dependencies and date rollover remain open. Expensive historical reports must become current when viewed without unnecessary full downloads. |
| Native financial acceptance | Existing encrypted projections are bounded, including up to 200 retained bills per party. Full target HTTP activation, interruption/disk pressure, physical expiry/reassignment and same-GUID financial-year isolation remain open. |
| Installed clients and permissions | Full draft upgrade/retry lifecycle, simultaneous-device visibility, open-screen expiry, storage eviction, logout, assignment and role/workspace changes need the intended installed artifacts. |
| Performance | The previous 30-reader financial p95 still fails its unchanged 2.000-second queue-inclusive budget. This pass does not change report admission or qualify higher financial load tiers. |
| Provider, migration and commercial independence | Existing installed-provider, incremental accounting, migration/rollback and commercial-versus-accounting gates remain mandatory. These source fixes do not waive them. |

Supplier master changes already publish scoped supplier events matching the web subscription; that direct dependency was inspected and is not classified as missing.

Additional native cases requiring reproduction include simultaneous draft instances without a persisted revision comparison and a rapid stop/start while an earlier connection request is pending. Record them as investigation work, not as newly verified runtime failures.

Browser financial payloads remain on authorized live APIs and outside IndexedDB/service-worker caching. That existing security boundary is intentional and must not be silently removed to claim offline parity. Feature pilots remain opt-in.

## 4. Continue on the Windows laptop

Use local Codex in the actual repository for the remaining SDK, device and Windows-provider work. This hosted chat's GitHub connection does not expose the laptop filesystem, ADB connection or installed Tally process. Connecting the phone alone does not grant that access here.

The immediate native regression command, from `mobile`, is:

```powershell
flutter test --dart-define=REALTIME_SYNC=true test/sync_http_fallback_test.dart
```

The explicit flag is required; those cases skip when realtime is compiled off. Then run the existing relevant Flutter suite and analysis on the actual local source. Preserve uncommitted laptop work before integrating the branch. Compare the source/build to the verification record rather than assuming an older installed APK contains these corrections.

For physical acceptance, use the existing separately installed disposable Catalogue/Finance Test package and approved test backend. Verify package identity and signing/storage continuity before an upgrade. Do not replace or uninstall the standard application, erase retained fixture data, restart production services or modify a Tally company merely to run this source regression. Installed Tally writes still need their existing explicit scope and authorization.

Use the [installed acceptance matrix](OFFLINE_REALTIME_RELEASE_GATES.md#6-installed-acceptance-matrix) to check offline restart, retained draft recovery, lost-response retry, last-stock conflicts, customer removal, ticket-503 HTTP recovery, scope/lease behavior and two-device visibility. Record the exact commit, build hash, device, fixture and case results. If local permissions or environment access block a case, record the specific blocker and keep the gate open.

Next implementation priority is the bounded customer/agent dependency propagation, followed by missing retained detail/summary/reference/media coverage. Do not replace the existing synchronization architecture or add fabric-roll/universal-connector work.
