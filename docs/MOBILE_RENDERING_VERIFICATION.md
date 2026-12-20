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
