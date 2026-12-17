# P09 web financial storage

Baseline `ea6ff92602a41f0673b76a8081caebf82a98b4b8` includes the accepted P06 native order history. P05 was verified at `55f67bfe9ecc1929534a0f2e6308630cf636ab1f`.

## Browser security boundary

The current browser session authorizes online API requests. Its session marker identifies a login and contains expiry times. It carries no signed offline financial entitlement, device key or financial scope. The browser's order and catalogue leases apply to their own minimized projections. Extending one of those leases, trusting the device wall clock, or storing financial ciphertext alongside a same-origin key would give financial records a weaker boundary than the approved native design. The browser's monotonic clock can reset on browser restart. A disconnected session learns about server-side revocations when it reconnects.

Web Crypto can encrypt records. Other scripts in the same origin can use a key value retrieved from the origin's database, even if the key is non-extractable. The WebAuthn PRF extension provides credential-bound key material on supported authenticators. Offline expiry, account, role and company scope require separate enforcement. A persistent browser design needs a verified offline grant bound to actor, role, tenant, workspace revision and local key, a tested local unlock and expiry boundary, and qualified account and revocation handling across target browsers. [W3C Web Cryptography security considerations](https://www.w3.org/TR/webcrypto-1/#security-considerations) · [W3C Web Authentication PRF](https://www.w3.org/TR/webauthn-3/#prf-extension) · [W3C High Resolution Time draft, clocks](https://www.w3.org/TR/hr-time-3/#sec-clocks)

The service worker only retains named application shells and approved static assets. Financial endpoints and report pages are outside those allowlists. The browser's HTTP cache, service-worker Cache Storage and back/forward page snapshots are separate. Existing report endpoints use private, non-storeable responses. Mounted views also invalidate on page hide and restore so that loading a browser snapshot requires a fresh authorized read. [Service Workers specification](https://www.w3.org/TR/service-workers/#cache-interface) · [Back/forward restoration for pages using no-store](https://developer.chrome.com/docs/web-platform/bfcache-ccns)

Browser financial views require an online response. The native application continues to use its approved eight-hour entitlement and encrypted store.

## Implemented browser protections

Supplier payables, archive reports and dispatch invoice review continued to show already loaded figures after disconnect. The company and customer finance panel hid results while offline. Its connectivity boolean could reuse data when an offline/online transition was batched. Each of these reads now includes a connection generation. A disconnect, page hide or restored page invalidates results from the previous generation. Reconnect starts a fresh request. A late response cannot publish across a connection or workspace change. Dispatch invoice review also binds the result to the current authenticated administrator and invoice. The existing order-invoice and dispatch-invoice GETs send `Cache-Control: private, no-store` with their financial payloads under browser cookies or bearer authentication.

## Focused evidence

On 18 December 2026, 32 tests passed across seven Vitest files in 8.84 seconds. TypeScript passed. The local tests exercised a disconnect with a populated supplier report, a connection transition during an in-flight read, restoration of an archived voucher after a persisted page event, clearance of the prior role's dispatch invoice view, a delayed dispatch invoice action after session replacement, and exclusion of financial API and page requests from both service-worker paths. The supplier test observed zero new reads while offline, one new read on each reconnect, and rejection of the abandoned response. The dispatch invoice test observed zero extra reads from completion of the prior session's action.

Seven focused tests passed on disposable PostgreSQL in 4.628 seconds. The cases included cache headers for order and dispatch invoice GETs, existing invoice totals, and the existing browser session authorization contract.

The focused logs are in `D:\dev-cache\stockflow-development-builds\controlled-batch-20261218\p09-evidence`. On the integrated worktree, the same 32 tests passed in 8.48 seconds. The execution policy blocked the isolated Chromium harness launch. Browser startup and storage security measurements still require an actual test browser and a qualified persistence design. Vitest durations measure the test harness only.

**P09 status · BLOCKED for persistent browser financial storage.** Installed browser and standalone PWA testing remain pending.
