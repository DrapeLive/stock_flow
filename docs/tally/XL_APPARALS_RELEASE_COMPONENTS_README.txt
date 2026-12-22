XL Apparals first-release components - local staging only

The Backend, Web and Android folders contain deployment candidates, not an
authorization to deploy. Verify each file against SHA256SUMS.txt before use.
Release source commit: b2069216 on tally-integration.

Backend
-------
Image: stockflow-backend:xl-release-20261222
After explicit approval, load and verify it on the authorized host:

  docker load --input .\Backend\stockflow-backend-xl-release-20261222.tar
  docker image inspect stockflow-backend:xl-release-20261222 --format '{{.Id}}'

Expected image ID:
sha256:533202ec5f67e955cb369f627e58d027db0196135c192e0470cd4a5150956eb7

Use the protected-secrets, migration, role-provisioning, deployment and
rollback procedure in XL_APPARALS_FIRST_PRODUCTION_RELEASE.md. Do not start
services or connect to production until all release gates are approved.

Web
---
The existing Next.js archive has verified build and loopback-smoke evidence.
Its frontend source is unchanged from the verified build baseline. Deployment
still requires the approved same-origin HTTPS proxy for /api/ and /ws/, browser
sessions, and installed-PWA acceptance. Do not set a separate WebSocket origin.

Android
-------
The signed APK is package com.xlapparals.stock_flow_admin, version 0.1.0,
versionCode 1, minSdk 24. Reconcile pending work before any fresh installation.
Physical Admin/Agent notifications and two-device realtime acceptance remain
open. Do not uninstall the existing app or install this candidate as part of
this staging step.

No artifact in this folder was deployed. Production access, live synchronization
and live Tally activity remain unauthorized.
