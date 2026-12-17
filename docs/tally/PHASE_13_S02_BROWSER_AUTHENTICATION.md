# S02 secure browser authentication

Batch 3 began at `65993584fb03e0889cf4c3b8e875f229ca741d05`. The implementation reuses the existing HTTPS Cookie, CSRF, one-use WebSocket ticket, and durable feed paths. S01 credential generation remains mandatory for HTTP, refresh, and socket authorization. P09 financial reports remain online-only.

## Findings and changes

- The first HTTPS refresh returned HTTP 500 even though login, profile, and the socket worked. The disposable application role has SELECT and INSERT on session markers without UPDATE. PostgreSQL requires UPDATE for `SELECT FOR UPDATE`. Rotation now takes the existing account row lock, which password reset also uses, and reads the family marker without locking it. The same JTI replay and revocation checks still apply. No privileges or schema changed. [PostgreSQL privileges](https://www.postgresql.org/docs/current/ddl-priv.html)
- The session marker expired without a scheduled check in mounted tabs. The AuthContext now checks the absolute family deadline and revalidates identity on focus, page restoration, reconnect, and cross-tab storage events. Short-lived access credentials remain renewable while the family is valid. Existing projection leases still decide whether a cached catalogue, order, or draft can be accessed offline.
- The HTTP client discarded delayed successes from retired browser sessions, but could still surface stale error payloads or clear the next session's CSRF cache. It now discards both, and an older failed CSRF request cannot clear a newer pending request.
- A public WebSocket override could direct a cookie-session ticket to another origin. Cookie sessions now use the app origin for both API and socket requests. Production-phase Next builds require `NEXT_PUBLIC_BROWSER_SESSION=true` and reject a separate WebSocket override. Existing deployment settings remain in place. [Next.js configuration phases](https://nextjs.org/docs/app/api-reference/config/next-config-js)

## Migration decision

Qualify the same-origin HTTPS gateway and an approved browser profile before changing deployment settings. Verify both browser mode settings, run the existing S01 migration with the designated migration role, and keep the restricted runtime role. Route `/api/` and `/ws/` through the application origin and verify secure cookies, CSRF enforcement, cache bypass and secret-free ingress logs.

Require a fresh sign-in for browser users moving from the legacy frontend. Previously issued browser bearers share the legacy contract with other clients, so their eventual retirement requires a reviewed expiry or revocation plan that accounts for native clients and connectors. Before cutover, verify what an authorized user can recover from legacy browser drafts under the changed API-origin namespace. Preserve account, role, company and workspace validation. In recovery, preserve revoked credential generations and use a qualified cookie-session artifact. A new build rejects the legacy browser profile.

## Verification

The focused frontend sweep passed 38 tests across seven files in 22.99 seconds. TypeScript passed. It included coordinated renewal, offline logout, absolute family expiry, restoration in a different account, discarded HTTP results and errors, and same-origin socket selection. Existing scoped catalogue, offline draft and financial-cache tests passed. Running `next build` with the legacy flag failed at the new configuration guard before compilation. The build phase accepted the rotating configuration in its focused contract test.

The focused PostgreSQL suite passed 23 tests in 124.390 seconds, including concurrent one-use refresh, concurrent logout and refresh, earlier reset authorization boundaries, and socket credential retirement. A logout that committed while the pair was being generated caused that pair's subsequent access and refresh to fail. The existing S01 socket control closed the old session in 431.6 ms from the start of the synthetic reset request in this run.

The isolated HTTPS fixture used loopback ports 19115 and 19116, the `stockflow_s02_browser` PostgreSQL clone, and explicit validation against the fixture certificate. Login issued a 600-second Secure HttpOnly access cookie. Browser refresh worked with the application role while that role still lacked UPDATE on session markers. Two real WebSocket connections reported ready for the active company. The authenticated durable feed, agent-scoped snapshot, and CSRF controls passed. Reused tickets returned 403. After refresh replay, account replacement, authorized fixture password reset, and logout, the tested retired credentials were rejected. Timings from the Node TLS client were 241–413 ms for login, 61 ms for refresh, 122–206 ms to socket ready, 86–87 ms for durable reads, and 33 ms for logout. These are single fixture samples.

No system trust store changed. Raw test output is in `D:\dev-cache\stockflow-development-builds\controlled-batch3-20261218\s02-evidence`.

**S02 isolated implementation and HTTPS protocol checks · PASS. Installed browser and release acceptance · BLOCKED.** A permitted browser profile with trusted fixture TLS is still needed for independent tabs and standalone PWA. Verify deployment cookie and cache policies and the legacy browser cutover on the qualified artifact before changing production flags.
