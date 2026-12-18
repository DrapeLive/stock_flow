# Independent native offline entitlement

The Batch 5 decision approved up to eight hours of native offline reads beyond the normal ten-minute rotating access JWT. The underlying session-family deadline, applicable permission deadline and any stricter projection or security limit still cap access. Disconnected devices can retain authorized access until that bound. On reconnect the server's current authorization and assignment state govern renewal. Browser and PWA finance remain online-only.

## Why authorization previously ended early

The server signed every native receipt with an access-token expiry cap. The Flutter owner selector then independently rejected the same JWT expiry before it could look up even an authenticated retained grant. Catalogue and image checkpoints also used the access token and a wall-clock deadline. Retained history, order preparation and signed customer projections needed distinct retained authorization checks to use the approved window. A temporary refresh failure could also send an already expired credential to the API and turn an unavailable renewal into sign-out.

## What changed

The existing projection signer now negotiates schema 2 through a fresh native nonce. The backend still authenticates the online access JWT before the existing authorized projection runs. A genuine rotating native session can receive a separate grant through the earliest applicable deadline. The signed receipt covers the secure-storage installation identifier, API origin, session family, credential generation, tenant, role, actor, authorized scope, workspace, projection schema, committed cursor, and verified source generation where applicable. Financial source generations include their applicable master or financial epochs. Only the final authorized delta can grant offline access. Older clients receive the existing access-capped receipt. Older access tokens without an independent session-family claim remain access-capped.

The app uses the existing Android signature verifier and pins the issuer in secure storage during an authenticated origin-matched response. The live nonce and session generation reject delayed and reused responses. Approved receipts are tied to the matching SQLCipher projection and applied cursor. Catalogue keeps its existing stricter 30-minute agent and 120-minute administrator leases. Its unencrypted catalogue database stores only an authenticated local authority receipt protected by a separate Keystore-backed secure-storage key. Image-file reads require that same live catalogue lease. A changed pinned issuer requires qualification and a controlled offline authority reset before another grant can be accepted.

The retained namespace no longer depends on the access JWT for reads that check their own grant. Existing online-only and short manual financial views keep the earlier access cap. The local expiry check uses Android boot identity and elapsed realtime anchored before the request. That clock includes device suspension. Expiry and a missing or different boot identity close retained access without clearing rows, document versions, drafts or cursors. Renewal uses the existing authorized incremental delta and preserves unchanged eligible records. Logout, account replacement and recognized revocation use the existing protected-data cleanup. The server never accepts an offline receipt as an API token. Offline drafts stay unconfirmed until the normal server-authoritative path accepts them. [Android elapsed-time reference](https://developer.android.com/reference/android/os/SystemClock)

## Verification

- Twelve customer-directory tests passed in 28.103 seconds on a separate loopback PostgreSQL 18 cluster with real migrations. Checks cover the genuine rotating JWT, access expiry, rejection of a signed offline payload as API authentication, nonce and actor binding, catalogue and permission limits, existing legacy cap, session revocation, workspace isolation, and an unchanged delta followed by customer reassignment. The renewed cursor remained unchanged and unchanged rows were omitted.
- Twenty-five focused Flutter cases passed with rotating sessions, realtime and all native projection flags enabled. They covered Android elapsed-time boundaries, exact scope and cursor, issuer pin replacement, authenticated catalogue-anchor integrity, stale authorization, logout, existing protected-storage migration, HTTP fallback and retained financial panels. The elapsed boundary tests accelerate time.
- The integrated revision `a14088a7` has the same mobile source as the tested entitlement candidate. The integrated PostgreSQL sweep also passed the 12 native customer-directory cases along with the socket authorization and Tally changes.
- P08's existing ticket-first HTTP recovery remains in use. This batch's controlled tests confirm cursor preservation and correct incremental renewal. Local projections also recheck expiry when the app returns to the foreground, without waiting for network recovery.

### Physical Samsung accelerated check

The SM-S901E on Android 16 ran the distinct debug fixture `com.xlapparals.stock_flow_admin.fixture.entitlement` version `0.6.1+1`. APK SHA-256 `05D44776F0C38E251FCE57CE50199239F67396A38283CDEE5AC2A6D7985E418B`. Signer SHA-256 `331ee202c6fd1e372f399592b0ae0aedae136fcca191f66e0a874284a0eff444`. Build time was 230.834 seconds. The APK includes the signed receipt, scoped database and access-expiry changes. The later foreground recheck uses the existing lifecycle hook and was tested on the host only.

The isolated HTTP fixture uses the production grant signer with synthetic records, a 20-second access credential and a 47-second permission cap. The physical app verifies the real ECDSA receipt and reads its SQLCipher projection. The driver removed the scoped USB reverse route for the two offline phases, and force-stopped the fixture between all phases. The fixture authenticated and reissued credentials through its own endpoint. Real Django rotating-family and API enforcement were exercised in the separate PostgreSQL run.

| Phase | In-app elapsed | Local authority and SQLCipher read | Result |
| --- | ---: | ---: | --- |
| Initial publication | 3,367 ms | 343.320 ms | Signed snapshot and final delta retained one authorized customer and cursor 890. |
| Offline cold start after access expiry | 1,711 ms | 909.708 ms | The retained customer remained accessible after the access credential expired. The wrong workspace was rejected. |
| Offline cold start after grant expiry | 1,367 ms | 817.749 ms | Customer access closed while cursor 890 and the eligible local draft operation identity remained. |
| Scoped reconnect | 2,322 ms | 377.191 ms | One unchanged projection delta reopened the same customer and cursor. No snapshot or row download occurred. |

Initial projection traffic was two responses totaling 1,551 JSON body bytes. Renewal was one 1,244-byte delta with zero rows and removals. The synthetic session endpoint added 392 JSON bytes in each connected phase. The offline phases made zero fixture HTTP requests. These measurements separate the local read from whole fixture-phase time. The fixture has no WebSocket or full application screen paint. It does not qualify production network restoration, authenticated readiness, concurrent activity, or missed-event commit-to-visible targets. The isolated reverse port was removed and the existing USB reverse route and installed packages were preserved.

**Focused implementation and accelerated physical entitlement checks PASS. Full release acceptance remains BLOCKED.** Production signed upgrade, eight-hour Samsung soak, actual device sleep and reboot controls, full installed finance/draft/assignment matrix, and P08 commit-to-visible and reconnect timing remain open.

Raw logs and isolated fixture drivers are under `D:/dev-cache/stockflow-development-builds/controlled-batch5-20261218/entitlement-evidence`.
