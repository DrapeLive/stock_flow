# XL Apparals first production release

**NO-GO.** This runbook prepares the release. Execute production actions only after the named blockers are closed and deployment is explicitly approved. Trusted Network and further speed work are deferred.

Latest local evidence: the clean .NET connector suite passes 725 tests with 2 environment-gated skips, and the supported backend tally suite passes 477 tests with 323 environment-gated skips. The staged SQLCipher office runtime passed 19/19 focused migration, DPAPI-key and security tests. These results improve the executable baseline but do not close installed acceptance, signer identity, storage protection, independent recovery or production deployment gates.

## Release preflight

| Surface | Current evidence and gate |
| --- | --- |
| Windows | Historical 1.0.66 test MSI passed publisher, product and upgrade-family checks. Office Setup.exe 1.0.69 is signed and staged for manual installation; office upgrade, verifier, restart and sync acceptance remain open. |
| Storage and recovery | The owner explicitly waives mandatory BitLocker on the office Windows connector laptop and accepts that residual risk; do not make that waiver a connector release blocker. Retain SQLCipher, DPAPI, HTTPS, Local-only Tally connectivity and encrypted backups. The owner verified BitLocker ON at 100% on development C: and D: and independently backed up both recovery passwords. Production server storage protection remains mandatory; independent database/media recovery remains open. |
| Android | The release retains package `com.xlapparals.stock_flow_admin`, the existing Firebase registration and minSdk 24. The dedicated production keystore and signed APK candidate are prepared and locally verified; the public fingerprints are registered (operator-confirmed). Physical-device acceptance and the approved fresh-install procedure remain open. |
| Web and backend | Backend image and web archive candidates are staged locally; neither is deployed. The production host, origin, credentials, storage identities and isolated deployment proof require operator confirmation. Verify same-origin HTTPS, WSS, browser sessions and installed PWA behavior. |
| Accounting and offline | Existing test evidence remains scoped to its test build and workspace. Freeze accounting claims during cutover. Prove exact first-company enrollment, ledger and voucher reconciliation, restart recovery, retained access and realtime catch-up on the approved release. |

## Final release freeze and operator gates

**NO-GO is unchanged.** Application development is frozen. The remaining work is acceptance evidence and operator approval, not feature or optimization changes.

### Matching local artifact manifest

| Artifact | SHA-256 | Status |
| --- | --- | --- |
| Office MSI 1.0.69 | `45F131105B3B144550AF7ADE83D0864F944D3AE82A61979218A17FFBE7D49865` | Signed, timestamped; Start-menu and Desktop shortcuts |
| Office single-file Setup.exe 1.0.69 | `38A8C08160B1478B05ABD5BC6ADF3D178B9FB39CACA63C2ACAA318AF5BB4E6D1` | Signed Burn bundle; contains the matching MSI |
| Office desktop payload | `4FC5C8EC98B277EC405DDCA877311C416C4D8F5B824E84EF8E114FDDD14DFAEB` | Staged and signed |
| Office protected verifier payload | `3549FC7CB73645F7F9844D54D2B96DDAD1D0EF77EF8E1C4664F2856A72843ABC` | Staged and signed |
| Approved SQLCipher DLL | `F52FE3C88F2AC98CF9CC3FD27C5944D1C5D0D760FF165065FBCC8C5EE71AD538` | Matching desktop and verifier payload |
| SQLCipher notices | `073B2FE2771EBFF2EB7D859DCB66B1903E508E7757699624DD693C92FBFFEE30` | Staged |
| `Backend/stockflow-backend-xl-release-20261222.tar` (`stockflow-backend:xl-release-20261222`) | `12A752FE391767DEBD0A3B6D665EE948973EC4EE66E7B70F7FCB766D5100407E` | Built and staged locally; not deployed |
| `Web/xl-apparals-web-local.tar.gz` | `9F1F48BBC862C8A23ABB374F387DCB91799CF89BFAAAC620227ABD4A09B671B5` | Existing build and smoke evidence reused; frontend source unchanged from its build baseline |
| `Android/XL-Apparals-Admin-Agent-1.0.0.apk` (`0.1.0`, versionCode `1`) | `8E895A9A3C5E0809DD44CAD819B27B5FA0CA1339DEBF9708CC6FC157BE6AB0F3` | Package and signer verified; built from the current release worktree |

The backend, web and Android artifacts are collected under `D:\dev-cache\stockflow-development-builds\xl-apparals-manual-release-components`; its `SHA256SUMS.txt` covers each file. The release source commit is `b2069216` on `tally-integration`; generated `bin/obj` changes were excluded from that commit and remain untouched in the local worktree. The backend image was exported as `stockflow-backend:xl-release-20261222` (image ID `sha256:533202ec5f67e955cb369f627e58d027db0196135c192e0470cd4a5150956eb7`). The Android APK was built from the same source worktree. The web archive is reused because the frontend source is byte-identical to the previously verified `233c9cb3` baseline; its earlier build and loopback smoke evidence remain applicable. None of these artifacts has been deployed.

### Android signing and fresh-install gate

The dedicated production keystore is generated under alias `xlapparals-production`; its public certificate SHA-1 is `0037C4E672541DEC71C3B4F570E00008E10CD489` and SHA-256 is `2C8315E0940296328E187520C24AA4052FBF1B0F8DEF16A10A87B44119CC8375`. The locally signed APK candidate is at `D:\XLApparalsBuild-20261222\mobile-build\app\outputs\flutter-apk\app-release.apk` with SHA-256 recorded above. Package ID, versionCode `1`, versionName `0.1.0`, minSdk 24, and APK certificate were verified. The operator confirms the fingerprints are registered in the existing Firebase app; no Firebase Console access occurred during this verification.

Read-only inspection of the connected Admin phone found `com.xlapparals.stock_flow_admin` version `0.1.0` / versionCode `1` on Android 16 (API 36). Its installed APK is byte-for-byte identical to the local `adminapp.apk` (SHA-256 `568EA16C2E6B739D71536646EDBD87658047537204F74A22A301A4A3604C455A`) and is signed by the laptop's standard Android Debug certificate (SHA-1 `B7CED819FB806A5799D49DCFB32FE1050357FBAC`, SHA-256 `331EE202C6FD1E372F399592B0AE0AEDAE136FCCA191F66E0A874284A0EFF444`). This is not a production identity.

The exact installed APK is identified and debug-signed; no Play app-signing identity applies to this manually distributed artifact. The operator approved a fresh install with the same package ID, no key rotation/legacy migration, and minSdk 24. Before manually uninstalling the old app, confirm that all pending orders and drafts are synchronized. Do not use the debug keystore for production; the operator has not uninstalled or cleared the old app.

The unified Android release retains `com.xlapparals.stock_flow_admin`. The original APK at that package ID is `568EA16C2E6B739D71536646EDBD87658047537204F74A22A301A4A3604C455A`, version `0.1.0` / versionCode `1`, signed with the Android debug certificate `331ee202c6fd1e372f399592b0ae0aedae136fcca191f66e0a874284a0eff444`. The separate legacy package `com.lable.admin` uses different signer `505c0d7a8ecd12ead37f826789759bcef5e73eafbaad8c214dc55188b867cfe8`, and no matching key was found locally.

The exact installed APK and certificate are identified. In-place update continuity is intentionally not required: the operator approved a fresh install after manually confirming pending work is synchronized. Keep package ID `com.xlapparals.stock_flow_admin`, existing Firebase registration and minSdk 24; do not implement rotation or legacy APK migration. The dedicated keystore and local signed candidate now exist; no uninstall, install or app-data access/change occurred.

The existing Firebase configuration was locally verified against the retained package: project `xl-apparels`, Firebase App ID `1:87900909020:android:fffe51dc7c524015887319`. The mobile client now handles token refresh, authenticated registration, retries, logout/account changes and role-aware navigation; the focused mobile tests pass 16/16. Backend notification tests previously passed 12/12. Actual FCM delivery and navigation on approved physical Admin and Agent devices remain open. See [Firebase and Android push acceptance](XL_APPARALS_INTERNAL_RELEASE.md#firebase-and-android-push-acceptance) for evidence and the remaining acceptance gate.

### Installed Windows acceptance gate

Read-only inspection found the existing 1.0.68 product registered and its desktop/verifier/SQLCipher/notices payload present at the expected Program Files path with hashes matching the signed MSI. The MSI administrative log records `ACTION=ADMIN`; the initial zero-file listing was later resolved by re-enumerating the completed image (506 product files plus the MSI copy). No connector process was launched and no profile was accessed.

The new 1.0.69 signed MSI and single-file Burn `Setup.exe` are ready for manual office installation. Authenticode and RFC 3161 verification passed for both; Burn extraction confirmed the embedded MSI hash. MSI tables confirm the major-upgrade family and Start-menu/Desktop shortcuts. The payload audit found no database/private-key files or non-empty credential fields in JSON. No actual 1.0.69 install, upgrade, uninstall, verifier execution or synchronization was performed. Before running the EXE, the office account must trust the verified public publisher leaf. The operator will perform installation acceptance; production access and all live Tally activity remain unauthorized.

The Desktop handoff folder `C:\Users\Lenovo\OneDrive\Desktop\XL Apparals Connector Release 1.0.69` contains only the signed Setup.exe, a public-only publisher `.cer`, `SHA256SUMS.txt` and `INSTALL.txt`. The installer and certificate hashes match the manifest, the public certificate has no private key, and the Setup.exe Authenticode signature is valid. The standalone MSI is intentionally not included.

### Recovery, storage and deployment gate

The office connector laptop's BitLocker requirement is explicitly waived by the owner; no further BitLocker investigation is required for that laptop. The owner verified development C: and D: protection ON at 100% and independently backed up both recovery passwords. Production server storage protection and independent database/media restoration remain open. Do not change recovery settings or deploy to production without explicit authorization.

For release signing, independent recovery and the connector rollback boundary, use [Tally storage and recovery gates](PHASE_13_RECOVERY_GATES.md). For the mobile, browser and realtime acceptance scope, use [mandatory offline and realtime gates](../OFFLINE_REALTIME_RELEASE_GATES.md).

For the single-office signing profile, the Android transition plan and SQLCipher Community qualification, use [internal release preparation](XL_APPARALS_INTERNAL_RELEASE.md).

## Historical Windows 1.0.66 test upgrade

This is retained test evidence only; do not use its 1.0.66 install instructions for the current office release. Use the signed 1.0.69 Setup.exe and operator gates above.

The DPAPI rollback snapshot `pre-upgrade-20261222-013157.db.dpapi` lives with the 1.0.66 test MSI in the local development build directory. Its SQLite integrity check passed. It contains 29,118,464 bytes, 56 settings rows and 18 acknowledged ledger records. The plaintext SHA-256 is `5c83c30ea9ca427c9ec03bcfdc0c0e086267a482b23602e25c0d6d186cfd76fa`. The existing backup utility decrypted it and matched the hash under the original Windows user. The snapshot was taken through SQLite with no plaintext staging file. It is a same-account rollback artifact. Preserve it separately from an independent recovery archive.

Exit the old connector from the tray after sync is idle and verify the protected verifier is neither running nor queued. If new work has been committed since the snapshot, refresh and verify the rollback backup before migration. Install signed 1.0.66 as administrator under the original Windows account. Confirm the installed verifier uses the matching test profile and endpoint. Open the connector as the original Windows user. Check the encrypted database header and key file, identity, local receipts, queued work and server checkpoints. Inspect Local-only policy and wait for the scheduler to complete a normal sync. An app version or successful installer exit alone cannot pass these checks.

The test workspace baseline was `dataset:1@19`, publication 460 with 2,123 vouchers. The earlier disposable fixture retained publication 453 with 1,003 vouchers. They are distinct acceptance scopes. Do not switch the active workspace as part of migration verification.

## Build and stage

The current local candidate is staged from revision `233c9cb3` under `D:\dev-cache\stockflow-development-builds\xl-apparals-release-233c9cb3`. The backend image tag is `stockflow-backend:xl-release-233c9cb3`. The release build checks exposed a Windows line-ending failure in the Linux entrypoint. The corrected image passes the network-isolated deployment settings and Django security checks. The full deployment check reports 337 warnings and no errors. The Galaxy S22 test established offline Inventory after a cold restart with no active network. Offline Order Summary, customer ledgers and offline order submission still need acceptance on the signed release. The 29 focused Flutter tests passed and one was skipped.

The directory contains `xl-apparals-backend-233c9cb3.tar`, `xl-apparals-web-233c9cb3.tar.gz` and `SHA256SUMS.txt`. The backend image passed 14 restore and directory regressions on disposable PostgreSQL. The rebuilt web application returned HTTP 200 for its landing page and `/manifest.webmanifest` on loopback. The earlier web archive did not match its recorded checksum and was replaced with the fresh build. The web host needs the locked production Node dependencies as well as the archive. These are local candidates and have not been deployed.

The production issuer must come from the approved deployment secret store. The laptop test issuer was recovered from the previous test configuration and stays scoped to that environment. Credentials previously shared outside the secret store require rotation before production use. Independent backup restoration, active storage protection and approved Android and Windows signing remain release gates. The current Optional voucher flow still requires an authorized test connection. Keep outbound writes off until the intended production Optional workflow is available and verified.

Use the committed release revision throughout. Stage the single configurable customer MSI through the approved publisher and runtime inputs documented in the recovery runbook. Keep the test MSI restricted to the test backend. Supply the Android signing variables through the approved runner as documented in [Android release signing](PHASE_13_S03_ANDROID_RELEASE_SIGNING.md).

```powershell
$approvedApiOrigin = 'https://backend.xlapparals.in'

# Android. Run from mobile after setting the approved HTTPS API origin.
flutter build apk --release --dart-define="API_BASE_URL=$approvedApiOrigin" `
    --dart-define=REALTIME_SYNC=true --dart-define=LOCAL_CATALOGUE=true `
    --dart-define=LOCAL_DIRECTORY=true --dart-define=LOCAL_ORDERS=true `
    --dart-define=LOCAL_FINANCIAL=true --dart-define=ROTATING_SESSIONS=true
& $aapt dump badging $productionApk
& $apksigner verify --print-certs $productionApk

# Windows. Run from the repository root with the approved publisher and runtime.
& ./tally-agent/publish/Build-ConnectorInstaller.ps1 `
    -BackendOrigin $approvedApiOrigin -Output $releaseOutput -Version $approvedConnectorVersion `
    -PublisherThumbprint $approvedPublisherThumbprint -TimestampUrl $approvedTimestampUrl `
    -SqlCipherLibrary $approvedCipherDll -SqlCipherSha256 $approvedCipherSha256 -SignTool $signTool

# Web. Run from frontend with the locked dependencies installed.
$env:NEXT_PUBLIC_BROWSER_SESSION='true'
$env:NEXT_PUBLIC_LOCAL_CATALOGUE='true'
$env:NEXT_PUBLIC_LOCAL_DIRECTORY='true'
$env:NEXT_PUBLIC_LOCAL_ORDERS='true'
Remove-Item Env:NEXT_PUBLIC_WS_BASE_URL -ErrorAction SilentlyContinue
npm.cmd run build
```

Compare APK package ID, approved signing fingerprint and version to the release record. Record all artifact digests. Serve the web build with `/api/` and `/ws/` on its own HTTPS origin. Keep browser financial retention online-only and prevent caching private responses. Route WSS to ASGI with Redis and cursor recovery. Verify the signed native entitlement caps authorized access at eight hours and preserves offline continuity and scope checks.

Distribute only the signed office Setup.exe for the current 1.0.69 manual install. It contains the signed MSI, connector, protected verifier, SQLCipher and required runtime dependencies. Do not distribute the standalone MSI separately.

Local candidates are under `D:\dev-cache\stockflow-development-builds\xl-apparals-first-production-local`.

| Artifact | Verification |
| --- | --- |
| `xl-apparals-web-local.tar.gz` | Next.js build `DJEcVC-kTIcH0dbZ8UX6u` passed compilation and TypeScript. Its loopback landing page and manifest returned HTTP 200. Webpack was used for the staged dependency junction. SHA-256 `9f1f48bbc862c8a23abb374f387dcb91799cf89bfaac620227abd4a09b671b5`. |
| `xl-apparals-backend-local.tar` | Image `stockflow-backend:first-xl-release-candidate`. The network-isolated Django security check passed with zero warnings. The full deployment check returned no errors and reported 337 warnings, including existing OpenAPI schema diagnostics. SHA-256 `546a39021a5d698bd9c16d17d358f8d6b315c6729306decc3b5a9ccc6c4ef9c6`. |
| `XL-Apparals-Tally-Connector-Test-Setup.msi` | Signed test version 1.0.66 in `D:\dev-cache\stockflow-development-builds\connector-45559045-backendtest-storage-1.0.66`. The live upgrade still requires the administrator installation step. SHA-256 `424d5da5ebfc863025d367aa25bd316f86ecf974e5cbf81badafba533ddb054c`. |

The Compose definition now defaults test imports off for web, worker and scheduler. All three effective defaults were verified without resolving secrets. The local Docker and web candidates were not deployed.

### Follow-up candidates

The earlier `xl-apparals-backend-mobile-fixes-local.tar` (`6172046f3767a02abf0847d450ed72f64a78ee1dcd72effa62b94f4794734d4b`) is retained as historical evidence, not the current backend artifact. The current backend image archive and image ID are listed in the matching artifact manifest above. The existing offline deployment check reproduced all 337 baseline diagnostics exactly, with 210 `drf_spectacular.W001` and 127 `drf_spectacular.W002`; there was no new security warning or Django check error. Web source remains unchanged, so the previously verified web archive is reused.

The test workstation installed 1.0.66. The first start failed because the major upgrade omitted a bundled dependency with a lower file version than the prior MSI's version. The legacy profile remained intact. After successful MSI repair, the repaired desktop and verifier payload files matched their packaged hashes. Normal startup encrypted the profile in place. The read-only SQLCipher probe returned `ok`, 56 settings rows, an enrollment token entry and 19 acknowledged receipts. The refreshed, closed-profile rollback file is `closed-pre-upgrade-20261222-014840.db.dpapi` with plaintext SHA-256 `052c74d1f62043a85bbda0507bd2398876d573593da7b6a338931268f091fb7a`. Effective Local-only firewall inspection verified IPv4 and IPv6. The configured verifier task was ready. Its protected authority record and a new execution still require acceptance.

The packaging source forces replacement of the connector's private files at upgrade. Signed test MSI 1.0.67 is in `D:\dev-cache\stockflow-development-builds\connector-backendtest-1.0.67-upgrade-repair` with SHA-256 `aeff79f5c4a25467cc0a31175ac50b1b67c793a47763a96582bc3eee8a606e66`. WiX metadata verified the upgrade family and `REINSTALLMODE=amus`. A clean upgrade from a pre-encryption MSI with this package remains an acceptance step. [Windows Installer file replacement modes](https://learn.microsoft.com/en-us/windows/win32/msi/reinstallmode)

After migration, Windows completed scheduled request 303. The Samsung S22 ran signed fixture `0.2.113+189` in place. Sync Now initially received a 403 from the restored-test middleware. An exact route exception in its existing authorized test profile let the authenticated administrator queue request 304. The same 1.0.66 connector claimed and completed it in 8.27 seconds. An unauthenticated request still returned 401. The test API alone was restarted. Its middleware rollback copy is `backendtest_access-invoice-workflow.py.pre-manual-sync` beside the mounted guard. Active publication 489 retained 2,124 vouchers and disposable publication 453 retained 1,003.

The Samsung showed the authorized Tally overview and completion feedback, opened a customer ledger with the keyboard hidden, reduced the unread count after opening a pending order, and omitted the three routine status lines from Customers, Orders and Inventory. The second handset was unavailable, so cross-device read propagation was not rechecked. The APK `xl-apparals-test-0.2.113+189.apk` is in the local release folder with SHA-256 `5c6eed2f0f7eae3e9202f2b492a741ba3b7e9e29fb07cc84579a0e5485f00cd1`. The first targeted Flutter run passed 34 tests. The expanded run passed 73 with one existing expectation that rejects Agent login, which conflicts with the supported Agent role. These tests do not qualify a production-signed artifact.

## Backend cutover and rollback

### Persistent runtime configuration

Use [the environment template](../../backend/.env.example) and [the Compose secrets override](../../backend/docker-compose.secrets.yml). Set `STOCKFLOW_SECRETS_DIRECTORY` to a directory outside the source tree, restricted to the deployment operator and service account. Mount the existing Django, runtime, reviewer and database-owner credentials under the names declared in the override. Use the existing offline issuer secret if it differs from Django's secret. An empty `OFFLINE_SIGNING_SECRET_FILE` preserves the existing issuer derived from `SECRET_KEY`. Where the Compose override expects a file for an unused optional provider, provision an empty placeholder and leave its `_FILE` setting empty. Mount Firebase separately if mobile push is enabled.

Record and back up the secret set separately from PostgreSQL and media. A database restore does not restore the issuer the phones trust. Preserve that issuer across rebuilds. If it is lost, devices need an approved re-enrollment before their protected offline cache can be verified. Never print resolved configuration or include secrets in image layers or Git.

Use Compose with both files for each build and deployment. The web, worker and scheduler run `validate_deployment` before launching when `DEPLOYMENT_PROFILE` is configured. `python manage.py validate_deployment --settings-only` can check configuration before services are reachable. The full check verifies connections, role separation and media access. Company identity, review, PIN, financial readiness and outbound write approval remain separate product gates.

After explicit deployment approval, load the staged backend image on the authorized host and verify its image ID before using the reviewed Compose override:

```powershell
docker load --input .\Backend\stockflow-backend-xl-release-20261222.tar
docker image inspect stockflow-backend:xl-release-20261222 --format '{{.Id}}'
```

The expected image ID is `sha256:533202ec5f67e955cb369f627e58d027db0196135c192e0470cd4a5150956eb7`. Keep the override pinned to this image for `web`, `celery`, `celery-beat` and `migrate`; these archive-load and deployment commands have not been run on a production host.

### Provision database roles after migration

Run this on the authorized deployment database after the owner applies the migrations and before starting the application services. Use the approved PostgreSQL provisioning administrator with role management, grant and session logging permissions. Supply that login’s password through a mounted secret referenced by `DB_PASSWORD_FILE`. Mount the runtime and reviewer passwords from the deployment secret store. Use distinct randomly generated passwords and distinct role names reserved for this database. Keep the owner and provisioning credentials out of the web, worker and scheduler containers.

```sh
python manage.py provision_tally_roles \
  --expected-database "$APPROVED_DATABASE" \
  --runtime-role "$APPROVED_RUNTIME_ROLE" --runtime-password-file /run/secrets/stockflow_runtime \
  --reviewer-role "$APPROVED_REVIEWER_ROLE" --reviewer-password-file /run/secrets/stockflow_reviewer
```

Configure the application services with `DB_USER` set to the runtime role and `DB_PASSWORD_FILE=/run/secrets/stockflow_runtime`. For durable onboarding, set `TALLY_DURABLE_ONBOARDING_ENABLED=True`, `TALLY_AUTHORITY_DB_USER` to the reviewer role and `TALLY_AUTHORITY_DB_PASSWORD_FILE=/run/secrets/stockflow_reviewer`. Remove plaintext password variables after mounting their replacements. Keep secret sources outside the repository and restrict their access to the deployment operator and the service that consumes them.

In the deployment Compose override, give the application and migration services separate `env_file` and secret mounts. Use a dedicated migration environment with the owner login. Keep PostgreSQL initialization credentials out of the application env file. Review the rendered service configuration without printing resolved environment values. The reviewer login should have no application table grants and both application logins should lack `CREATE` on the `public` schema.

Repeat provisioning after owner-run migrations to grant access to newly created tables. The command checks the database name, refuses elevated or incompatible runtime and reviewer roles, and applies role and grant changes in one transaction. It sets both login passwords from the supplied files on every successful run. Keep those files stable across routine runs and coordinate secret replacement and service restarts when rotating credentials. The command provisions database access only. Reviewer assignment, company review and PIN approval remain product workflows.

### Deploy and verify

On the approved release host, supply a protected env file, explicit Compose project and a reviewed override pinning the same immutable backend image for `web`, `celery`, `celery-beat` and `migrate`. Map the approved persistent database and media volumes and keep application, Redis and PostgreSQL listeners private. Set `DEBUG=False`, `BROWSER_SESSION_ENABLED=True`, `SYNC_REALTIME_ENABLED=True` and `TALLY_TEST_IMPORT_ENABLED=False`. Leave outbound Tally writes disabled until the approved accounting acceptance step. Verify environment, volume and origin identities before any write. Prepare a consistent, encrypted and independently restored database/media backup and the prior known-good image and configuration.

```powershell
$dc = @('compose','--project-name',$approvedProject,'--env-file',$protectedEnv,
        '-f',$baseCompose,'-f',$approvedOverride)
docker @dc config --quiet
docker @dc run --rm --no-deps web python manage.py check --deploy --tag security --fail-level WARNING
docker @dc run --rm --no-deps web python manage.py check --deploy --fail-level ERROR
docker @dc --profile manual run --rm --no-deps migrate python manage.py migrate --plan
# After approval, drain traffic and accounting work before applying the approved plan.
docker @dc stop celery-beat celery web
docker @dc --profile manual run --rm --no-deps migrate
# Re-run provision_tally_roles with the approved provisioning login and mounted secrets.
docker @dc run --rm --no-deps web python manage.py validate_deployment
docker @dc up -d --no-build --no-deps web celery celery-beat
Invoke-RestMethod "$approvedApiOrigin/health/"
```

Stop on any command failure. Review the full check output independently of the strict security check, including changes from baseline schema warnings. Prove the right database and workspace, one scheduler, authenticated writes, exact balances and draft, realtime and reconnect behavior before opening normal traffic. Keep connector accounting paused until evidence is accepted. On failure hold ingress and claims. If the new schema is compatible with the prior application, restore its pinned images and environment. If compatibility is uncertain, restore the coordinated pre-cutover database and media into an isolated target and reconcile before rebinding traffic. Preserve and account for any post-cutover writes before reverting data. Never remove the active Compose volumes as part of rollback.
