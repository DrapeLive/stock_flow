# S05 password recovery privacy and throttling

The recovery request previously returned a 404 for an unknown email and waited for SMTP when it found an account. It also invalidated the account's previous link on every request, allowing repeated recovery requests to disrupt someone using a valid link.

Well-formed recovery requests now receive the same private, non-storeable response. The existing Celery worker performs the account lookup and sends mail asynchronously. It sends a link only for a unique eligible account, respects the isolated fixture scope, and leaves earlier unexpired links valid until a successful reset consumes them. Redis applies 15-minute limits to originating addresses and normalized recipient addresses. A throttled recovery request leaves the account password, sign-in access and prior link unchanged. Completion uses Django's configured password validators from S01 and has its own per-origin limit. Broker outages fail closed without checking whether the account exists.

By default the recovery throttle uses the immediate peer. Where a controlled ingress overwrites forwarding headers, its exact trusted hop count can be configured with `PASSWORD_RECOVERY_PROXY_COUNT`. Integrated acceptance must verify the proxy supplies trustworthy client addresses so unrelated users behind the same ingress do not share its quota.

All 24 focused S01 and S05 regressions passed on disposable PostgreSQL in 32.684 seconds. The isolated checks compare known and unknown responses and verify that neither reads the account database in the request. They confirm that throttling leaves authenticated sign-in and previous recovery links usable, validates fixture scope, excludes inactive and ambiguous accounts, and refuses further reset attempts from the limited origin. A dedicated Redis run accepted exactly three of twenty simultaneous checks in 67.4 ms. The isolated Celery worker used the Redis broker and in-memory mail backend. A request queued in 48.5 ms and reached the fixture inbox in 98.6 ms. These local measurements use the in-memory mail backend. Production SMTP and ingress timings remain unmeasured.

**S05 implementation and isolated acceptance · PASS.** Release verification against the intended proxy, broker and mail configuration remains open.

[OWASP password recovery guidance](https://cheatsheetseries.owasp.org/cheatsheets/Forgot_Password_Cheat_Sheet.html)
