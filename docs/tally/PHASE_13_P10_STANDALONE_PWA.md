# P10 standalone PWA preparation

Baseline `f9e23e0f6b80229419a750521acfc8ab11f3e04f` includes the P09 online-only browser financial boundary. The isolated fixture uses a clone of the P06 PostgreSQL data named `stockflow_p10_pwa` with Brand 11, active workspace `dataset:15@15` and archived dataset 16. A dedicated API container publishes only on port 19112 on loopback. The Next test server is on loopback port 19111 with browser sessions, realtime, local catalogue, local directory and local orders enabled. The fixture proxy serves `https://localhost:19110` using the existing isolated localhost certificate. The proxy sends only the same-origin API and sync routes to the fixture and overwrites forwarded authority. The API has Tally writes disabled and uses an isolated in-memory channel layer. This configuration is for P10 preflight. The integrated reconnect and switching run needs the qualified P07 configuration.

## Verified preparation

- The manifest, worker and both icon URLs returned HTTP 200. The manifest requests standalone display, the icon files match the declared 192 and 512 pixel sizes, and the worker serves a revalidatable response. Single loopback samples were 421 ms for the manifest, 65 ms for the worker and 31–42 ms for the icons. These times measure HTTP retrieval in the development fixture.
- The HTTPS API accepted three independent synthetic logins, one administrator and two agents. Each profile matched its own account. Both agents' live order snapshot rows matched their assigned agent. Stale workspace requests returned 409. Logout returned 204 and each retired cookie set received 401 on the next profile read. The login response kept bearer values in Secure HttpOnly cookies and the authenticated profile sent `no-store`. Login measured 216–336 ms, order snapshots 86–91 ms, and rejection of the retired sessions 23–24 ms. The fixture's copied passwords were restored after the tests.
- 28 focused Vitest cases passed in 11.68 seconds and TypeScript passed. The cases cover downloadable install metadata, warmed catalogue and order shells, offline navigation and cache admission, worker activation and cleanup, browser rotation, authorization boundaries, local draft retention, and exclusion of financial API and report routes from the worker. These tests simulate the worker and browser storage lifecycle.

The test proxy and worker contract tests are under `frontend/tests`. Start and HTTP smoke evidence are in `D:\dev-cache\stockflow-development-builds\controlled-batch2-20261218\p10-evidence`. The backend clone is separate from the running P06 fixture.

## Remaining installed acceptance

The prior automated Chromium launch was blocked by execution policy. This session offered no approved interactive browser automation. The Windows TLS client also rejected the fixture certificate under its default trust configuration. The HTTP smoke used explicit validation against the fixture certificate. No trust store was changed. Installed acceptance requires a permitted browser session and a fixture certificate trusted by that browser. Mobile installation requires the supported device's installation path. [Chrome DevTools PWA testing](https://developer.chrome.com/docs/devtools/progressive-web-apps)

| Installed test | Expected result |
| --- | --- |
| Install from the approved fixture origin and launch from the operating system | Capture the browser/version, manifest and artifact identity. Verify the app opens under a supported standalone display mode. |
| Warm authorized catalogue and order pages, disconnect and relaunch from the installed icon | Cached routes show only authorized records with freshness. The manifest starts at `/` and the worker currently handles named application shells only. It has no `/` fallback. Verify the cold launch independently of reloading a warmed route. |
| Save an order draft, stop and reopen offline | The original account and workspace can reopen the same draft. The operation remains unconfirmed until an authorized online submission succeeds. |
| Expire the session and replace the account | The prior account's protected records cease to be visible. The second agent sees only its own data. |
| Activate an updated worker in the same origin | Verify the controlling script changed, the authorized retained draft survived, and old shell and financial cache rules still apply. |
| Reconnect and test an A → B → A workspace handoff after P07 | Verify scoped catch-up, stale request rejection, draft ownership, latest connected screens without a manual reload, and commit-to-visible timing. |

**P10 preparation passed its isolated HTTP and contract tests. Installed PWA acceptance remains BLOCKED.** Financial reports and documents remain online-only.

## Batch 3 cold launch

The manifest launches at `/`. The earlier worker omitted that exact route, and the existing authenticated redirect used a client-side navigation that can require an online Next.js route response. Authenticated startup now warms the public root and a fixed set of existing role-specific catalogue, order and draft shells in the background. The worker fetches the root without credentials and stores a shell only after acquiring its referenced, same-origin JavaScript, styles and fonts. Failed warmup leaves any previously available shell intact. The existing offline session and projection checks govern the loaded pages. Offline role redirects use a document navigation that the worker can serve. Financial URLs and arbitrary navigation still fall outside the allowlist.

15 focused Vitest cases passed in 9.97 seconds. They include unvisited shell warmup, offline root and role navigation, interception boundaries, activation, drafts and workspace isolation. TypeScript passed. The isolated Next server returned the `start` marker only for unfiltered `/`; the queried root and financial page received no marker. The root response referenced 21 distinct startup asset URLs. The cold developer-server sample was 7,185 ms for root HTML including compilation and 12 ms for the worker script. These are HTTP transfer samples, not installed launch measurements. Evidence is in the Batch 3 `p10-evidence` directory.

**Cold-launch correction PASS in the focused harness. Installed acceptance remains BLOCKED.** This session had no permitted browser automation, and the Windows TLS client rejected the previous fixture certificate under default trust. Installed verification still needs a permitted browser and trusted isolated HTTPS origin. It must demonstrate an offline launch from the operating-system icon, existing draft recovery across a worker update and integrated session and workspace handoff. [Chrome PWA testing](https://developer.chrome.com/docs/devtools/progressive-web-apps)

The integrated P10, S02 and P14 web source passed 43 focused Vitest cases and TypeScript. Its optimized Next build passed in 67.760 seconds with rotating browser authentication enabled and generated all 35 static pages. This was an isolated build without deployment or an installed browser run.
