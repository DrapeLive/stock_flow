# P04 automatic catalogue image prefetch

**17 December 2026 · Isolated PostgreSQL · Samsung SM-S901E**

The existing worker scanned the catalogue only after synchronization, selected at most 2,000 URLs and stopped at 128 MiB or 5 MiB per image. Those thresholds could omit authorized images while the worker marked the cursor checked. A failed transfer could also end the remaining scan. Foreground and background acquisition shared a temporary browsing cache, with no durable distinction between authorized offline coverage and entries eligible for eviction.

The authorized catalogue now indexes the product and variant image URLs in the same transaction that publishes each catalogue page. Uploaded filenames identify immutable display versions. The worker streams image bodies into app-private persistent storage, validates the response and file header, and records the byte count and SHA-256. An atomic rename publishes each completed file. The worker reuses authorized files across interruption and restart. It downloads only missing or changed versions and removes obsolete versions after catalogue publication.

Visible catalogue thumbnails and previews use the same retained file and in-flight work as the background worker. Two concurrent transfers and foreground priority with regular background turns limit contention. Existing server-optimized display images and thumbnail URLs retain their original dimensions. The existing image decode sizing still preserves their aspect ratio.

Storage availability is checked against Android's actual and allocatable bytes. Missing source files and failed or storage-blocked files are reported separately. The existing catalogue authorization deadline controls access. Expiry leaves retained files and the catalogue cursor in place, including when the app's protected-data entitlement expires. An authorized renewal can reuse the files. Account changes and logout enforce the existing cache cleanup boundary.

## Isolated verification

The isolated `stockflow_p04_images` PostgreSQL clone was read through the existing catalogue projection as the authorized fixture agent. It returned **81 products**, **240 distinct image versions**, and one variant with no source image. **238 image bodies were available and two source URLs returned 404.** The Samsung retained all 238 available bodies. Their URLs, file lengths and SHA-256 values matched the independent fixture oracle. Image versions with no body from the source remained unavailable.

The signed Samsung package was `com.xlapparals.stock_flow_admin.fixture.images` build `0.4.0+1`, SHA-256 `1d41ff7ffe968b8fd0c6093b89974e83df050b444d423fd4ba10af606ac4ba5c`. The signing certificate SHA-256 was `331ee202c6fd1e372f399592b0ae0aedae136fcca191f66e0a874284a0eff444`.

| Measurement | Device result |
| --- | ---: |
| Initial segment, including the interrupted connection | 4.401 s, 26 requests, 1,053,198 image-body bytes |
| Resumed segment and file verification after the offline process restart | 29.781 s, 214 requests, 8,742,334 image-body bytes |
| Total initial acquisition and verification, excluding the deliberate outage | 34.182 s |
| Total transferred image-body bytes and retained image-file bytes | 9,795,532 each |
| One replacement and retirement of the previous version through verification | 1.591 s, one body, 59,333 bytes |
| One addition and one removal after recovery through verification | 1.466 s, one body, 52,774 bytes |
| Unchanged renewal from the existing catalogue cursor | 0.621 s, zero image downloads |
| Two retained images rendered on offline process restart | 568 ms |
| Two previously unopened images rendered offline after completion | 167 ms |
| Read 80 catalogue rows and resolve one QR while prefetch ran | 10 ms and 3 ms, respectively |

The first segment was interrupted after 25 files were saved. A new process opened the saved images while its fixture API route was disconnected. Reconnect continued with the remaining records and did not request any of those 25 URLs again. The app then displayed the never-opened product thumbnail and a variant through the existing image widget while disconnected.

On the device, a zero-byte storage probe left the new image explicitly incomplete and retained the other authorized images. An injected download timeout left the same file eligible for retry. Recovery downloaded only that file. An expired catalogue deadline hid retained files and renewal continued from the same cursor without fetching any image bodies again. Revocation removed all three images for the unassigned product. A different account could read only its own projection. The real logout path removed the test package's retained image storage and access.

Both Samsung integration runs and all 21 focused Flutter regressions passed. Focused analysis reported zero errors or warnings. Graphify was updated.

**P04 result · PASS on the isolated publication and signed Samsung fixture.**

Raw fixture evidence and the signed test APK are stored locally in `D:\dev-cache\stockflow-development-builds\p04-product-images-20261217`.
