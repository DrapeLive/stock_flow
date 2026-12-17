# Windows connector shell acceptance

**17 December 2026 · tally-integration · Production NO-GO**

The Windows connector uses the supplied XL Apparals mark in the title bar and sidebar. The title bar adds keyboard search, connector help, unread activity, settings, account details and Windows controls. The original Dashboard, Setup and Synchronization pages remain the entry points. The activity count comes from retained connector logs.

Advanced Settings exposes Backend connection and Diagnostics. Older setup controls remain available under collapsed Support settings. Saved passwords, device secrets, API keys and ODBC connection strings are never populated into the fields. A candidate backend is checked over HTTPS against the existing sign-in and device-enrollment endpoints without credentials. The connector finishes current work before applying a different verified origin. Each origin uses its own data directory and requires administrator sign-in. Isolated pinned builds stay bound to their configured backend.

Logout stops new work, waits for current connector work and secures the retained device enrollment in the existing DPAPI-protected profile. The active settings no longer contain the device token, secret or account identity. The connector returns to Setup and stays signed out after a restart. Administrator sign-in uses a transient server session with a revocation attempt after enrollment or workspace verification. A saved enrollment becomes active only after the backend verifies that the administrator and device have the same workspace. Verified import progress and uncertain execution evidence remain in the existing SQLite journal.

## Qualification

| Check | Result |
| --- | --- |
| Standard Release, isolated UI and pinned HTTPS builds | All built on .NET SDK 8.0.427. Four existing ODBC compiler warnings remain. |
| Connector regressions | 586 passed. Two opt-in tests were skipped. They require a configured Django fleet fixture or live Tally. |
| Logout and same-backend sign-in | Windows WPF harness confirmed idle logout and signed-out restart. The disposable DPAPI regression held the worker lock, rejected logout until the worker released it, rejected a different origin and workspace, and recovered the same enrollment, auto-sync preferences, initial financial progress and uncertain invoice evidence. |
| Backend validation | The normal Settings view rejected HTTP and an unreachable HTTPS port. Cancel restored the original field. The pinned build verified the certificate and both anonymous connector endpoints on the isolated HTTPS backend. HTTP transport regressions reject redirects and incompatible endpoint responses. |
| Window size and controls | Windows WPF harness used 1,100 × 740 and the 760 × 470 minimum. Native maximize, restore, minimize and caption and resize hit tests passed at 96 DPI. Render captures at 125%, 150% and 200% check layout scaling. |
| Remaining installed checks | Windows display scaling at 125%, 150% and 200%, physical dragging and snap placement, switching between two independent HTTPS backends with real administrator enrollments, and logout during an actual Tally operation remain unverified. No Tally transactions were made. |

## Local evidence

The controlled follow-up verified cancelled logout, waiting for simulated in-flight work, and a distinct enrollment in a second synthetic backend profile. The Windows Release build completed with zero warnings under warnings-as-errors. The higher native monitor DPI and real two-backend round trip remain open. [Controlled follow-up](../OFFLINE_REALTIME_2026-12-17_CONTROLLED_FOLLOWUP.md#connector-and-verification)

Builds, the regression TRX and screenshots are in `D:\dev-cache\stockflow-development-builds\connector-shell-20261217`. The WPF screenshots use a disposable display fixture. The standard Release build was compiled for verification and was not installed over an existing connector.

| Artifact | Location relative to the evidence folder |
| --- | --- |
| Dashboard, account menu and notifications | `verified-screenshots/dashboard.png`, `verified-screenshots/account-menu.png` |
| Advanced Settings | `verified-screenshots/advanced-settings.png`, `verified-screenshots/normal-backend-editor.png` |
| Logout and sign-in | `verified-screenshots/logout-confirmation.png`, `verified-screenshots/administrator-sign-in.png`, `verified-screenshots/signed-out-restart.png` |
| Minimum window and render scales | `verified-screenshots/minimum-size.png`, `verified-screenshots/dashboard-render-{125,150,200}.png` |
| Regression results | `results/connector-final.trx` |
| Isolated Windows connector | `verified-windows/bin/StockFlowTallyAgent.Desktop/debug/StockFlowTallyAgent.Desktop.dll` · SHA-256 `426b54d7b8262ac4cbef16facf1585dbaec4b5e5e50c74661c644eae070e9bfb` |
| Standard Release build | `normal/bin/StockFlowTallyAgent.Desktop/release/StockFlowTallyAgent.Desktop.dll` · SHA-256 `f317f4ca876566fec9ce48ea353d52d75b01f48169026d7c47a7c0dd323207d3` |
