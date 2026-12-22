# XL Apparals first production release

**NO-GO.** This runbook prepares the release. Execute production actions only after the named blockers are closed and deployment is explicitly approved. Trusted Network and further speed work are deferred.

## Release preflight

| Surface | Current evidence and gate |
| --- | --- |
| Windows | The 1.0.66 test MSI passed publisher, product and upgrade-family checks. First use on the Windows test host requires a checked migration, verifier identity, preserved receipts and checkpoint, Local-only inspection and an automatic sync after restart. Customer signing and its approved SQLCipher runtime remain separate. |
| Storage and recovery | The last elevated evidence showed C: and D: fully encrypted with protection Off. The owner must verify recovery escrow and authorize any protector change. Confirm active protection for every production database, media, staging and connector volume. Qualify recovery against an approved independent host. |
| Android | The release gate requires the approved Android signer and standard package identity. No production signer was present in this session. Run update continuity and offline acceptance on the actual signed artifact. |
| Web and backend | Build candidates can be prepared locally. The production host, origin, credentials, storage identities and isolated deployment proof require operator confirmation. Verify same-origin HTTPS, WSS, browser sessions and installed PWA behavior. |
| Accounting and offline | Existing test evidence remains scoped to its test build and workspace. Freeze accounting claims during cutover. Prove exact first-company enrollment, ledger and voucher reconciliation, restart recovery, retained access and realtime catch-up on the approved release. |

For release signing, independent recovery and the connector rollback boundary, use [Tally storage and recovery gates](PHASE_13_RECOVERY_GATES.md). For the mobile, browser and realtime acceptance scope, use [mandatory offline and realtime gates](../OFFLINE_REALTIME_RELEASE_GATES.md).

## Windows test upgrade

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

Distribute the signed connector MSI. It contains the signed desktop EXE, protected verifier and approved SQLCipher runtime. The EXE is part of the installed payload.

Local candidates are under `D:\dev-cache\stockflow-development-builds\xl-apparals-first-production-local`.

| Artifact | Verification |
| --- | --- |
| `xl-apparals-web-local.tar.gz` | Next.js build `DJEcVC-kTIcH0dbZ8UX6u` passed compilation and TypeScript. Its loopback landing page and manifest returned HTTP 200. Webpack was used for the staged dependency junction. SHA-256 `9f1f48bbc862c8a23abb374f387dcb91799cf89bfaac620227abd4a09b671b5`. |
| `xl-apparals-backend-local.tar` | Image `stockflow-backend:first-xl-release-candidate`. The network-isolated Django security check passed with zero warnings. The full deployment check returned no errors and reported 337 warnings, including existing OpenAPI schema diagnostics. SHA-256 `546a39021a5d698bd9c16d17d358f8d6b315c6729306decc3b5a9ccc6c4ef9c6`. |
| `XL-Apparals-Tally-Connector-Test-Setup.msi` | Signed test version 1.0.66 in `D:\dev-cache\stockflow-development-builds\connector-45559045-backendtest-storage-1.0.66`. The live upgrade still requires the administrator installation step. SHA-256 `424d5da5ebfc863025d367aa25bd316f86ecf974e5cbf81badafba533ddb054c`. |

The Compose definition now defaults test imports off for web, worker and scheduler. All three effective defaults were verified without resolving secrets. The local Docker and web candidates were not deployed.

### Follow-up candidates

`xl-apparals-backend-mobile-fixes-local.tar` supersedes the backend archive above. Its SHA-256 is `6172046f3767a02abf0847d450ed72f64a78ee1dcd72effa62b94f4794734d4b`. The offline deployment check reproduced all 337 baseline diagnostics exactly, with 210 `drf_spectacular.W001` and 127 `drf_spectacular.W002`. There was no new security warning or Django check error. Web source was unchanged by the mobile fixes, so the existing web artifact stays in the release set.

The test workstation installed 1.0.66. The first start failed because the major upgrade omitted a bundled dependency with a lower file version than the prior MSI's version. The legacy profile remained intact. After successful MSI repair, the repaired desktop and verifier payload files matched their packaged hashes. Normal startup encrypted the profile in place. The read-only SQLCipher probe returned `ok`, 56 settings rows, an enrollment token entry and 19 acknowledged receipts. The refreshed, closed-profile rollback file is `closed-pre-upgrade-20261222-014840.db.dpapi` with plaintext SHA-256 `052c74d1f62043a85bbda0507bd2398876d573593da7b6a338931268f091fb7a`. Effective Local-only firewall inspection verified IPv4 and IPv6. The configured verifier task was ready. Its protected authority record and a new execution still require acceptance.

The packaging source forces replacement of the connector's private files at upgrade. Signed test MSI 1.0.67 is in `D:\dev-cache\stockflow-development-builds\connector-backendtest-1.0.67-upgrade-repair` with SHA-256 `aeff79f5c4a25467cc0a31175ac50b1b67c793a47763a96582bc3eee8a606e66`. WiX metadata verified the upgrade family and `REINSTALLMODE=amus`. A clean upgrade from a pre-encryption MSI with this package remains an acceptance step. [Windows Installer file replacement modes](https://learn.microsoft.com/en-us/windows/win32/msi/reinstallmode)

After migration, Windows completed scheduled request 303. The Samsung S22 ran signed fixture `0.2.113+189` in place. Sync Now initially received a 403 from the restored-test middleware. An exact route exception in its existing authorized test profile let the authenticated administrator queue request 304. The same 1.0.66 connector claimed and completed it in 8.27 seconds. An unauthenticated request still returned 401. The test API alone was restarted. Its middleware rollback copy is `backendtest_access-invoice-workflow.py.pre-manual-sync` beside the mounted guard. Active publication 489 retained 2,124 vouchers and disposable publication 453 retained 1,003.

The Samsung showed the authorized Tally overview and completion feedback, opened a customer ledger with the keyboard hidden, reduced the unread count after opening a pending order, and omitted the three routine status lines from Customers, Orders and Inventory. The second handset was unavailable, so cross-device read propagation was not rechecked. The APK `xl-apparals-test-0.2.113+189.apk` is in the local release folder with SHA-256 `5c6eed2f0f7eae3e9202f2b492a741ba3b7e9e29fb07cc84579a0e5485f00cd1`. The first targeted Flutter run passed 34 tests. The expanded run passed 73 with one existing expectation that rejects Agent login, which conflicts with the supported Agent role. These tests do not qualify a production-signed artifact.

## Backend cutover and rollback

### Persistent runtime configuration

Use [the environment template](../../backend/.env.example) and [the Compose secrets override](../../backend/docker-compose.secrets.yml). Set `STOCKFLOW_SECRETS_DIRECTORY` to a directory outside the source tree, restricted to the deployment operator and service account. Mount the existing Django, runtime, reviewer and database-owner credentials under the names declared in the override. Use the existing offline issuer secret if it differs from Django's secret. An empty `OFFLINE_SIGNING_SECRET_FILE` preserves the existing issuer derived from `SECRET_KEY`. Where the Compose override expects a file for an unused optional provider, provision an empty placeholder and leave its `_FILE` setting empty. Mount Firebase separately if mobile push is enabled.

Record and back up the secret set separately from PostgreSQL and media. A database restore does not restore the issuer the phones trust. Preserve that issuer across rebuilds. If it is lost, devices need an approved re-enrollment before their protected offline cache can be verified. Never print resolved configuration or include secrets in image layers or Git.

Use Compose with both files for each build and deployment. The web, worker and scheduler run `validate_deployment` before launching when `DEPLOYMENT_PROFILE` is configured. `python manage.py validate_deployment --settings-only` can check configuration before services are reachable. The full check verifies connections, role separation and media access. Company identity, review, PIN, financial readiness and outbound write approval remain separate product gates.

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
