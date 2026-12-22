# XL Apparals internal release preparation

The internal release targets `https://backend.xlapparals.in`. Use the existing [production release gates](XL_APPARALS_FIRST_PRODUCTION_RELEASE.md) for storage, recovery, accounting and deployment. Do not install the Windows connector or activate a company as part of packaging.

## Android signing and order continuity

The retained package `com.xlapparals.stock_flow_admin` is installed on the connected Admin phone as version `0.1.0` / versionCode `1`, signed with the laptop's matching Android Debug certificate. The dedicated production alias `xlapparals-production` has now been generated and used for a locally verified release APK candidate, retaining the package ID, Firebase app registration and minSdk 24; no key rotation or legacy APK migration is planned. Certificate SHA-1: `0037C4E672541DEC71C3B4F570E00008E10CD489`. SHA-256: `2C8315E0940296328E187520C24AA4052FBF1B0F8DEF16A10A87B44119CC8375`. [Android app signing](https://developer.android.com/studio/publish/app-signing)

The encrypted PKCS#12 keystore and DPAPI-protected password file are stored outside the repository at `C:\Users\<current-user>\AppData\Local\XLApparals\signing\` with a matching copy in `D:\XLApparalsSecureBackup\AndroidSigning\`. Both directories are user/SYSTEM-only. The owner accepted that C: and D: are partitions on the same NVMe and therefore not an independent hardware backup. No OneDrive copy was made.

The operator will manually uninstall the old app only after confirming all pending orders and drafts are synchronized. A fresh install clears the old app's local sandbox; no app-data migration or automatic uninstall is authorized. Do not uninstall or access production from this release-preparation session.

## Dedicated Windows office publisher

The internal packaging profile is `-InternalOfficeSigning`. It requires the production origin, the dedicated office code-signing certificate, its explicitly trusted public leaf, the approved RFC 3161 DigiCert timestamp endpoint and the approved SQLCipher runtime and distribution notices. The external installer path retains its publicly trusted signing requirements. The office MSI and Setup.exe filenames distinguish them from external and test installers. [Windows SignTool](https://learn.microsoft.com/en-us/windows/win32/seccrypto/signtool)

The staged certificate uses a non-exportable Windows private key. Only the public certificate was exported. Public certificate details for the staged office identity are listed below.

| Field | Value |
| --- | --- |
| Subject | `CN=XL Apparals StockFlow Office Publisher` |
| Thumbprint | `CC1314EA72B4A2403AFCF112EF52876D6E75F284` |
| Public CER SHA-256 | `2DD992E6219479B557D7E05B996F509EB0D418F160CAE7D17A342AFD07163A18` |
| Expiry on the signing workstation | 22 December 2028 at 13:56 IST |

Before installing trust, verify the public file against the independently recorded SHA-256 and thumbprint. Install only that public leaf for the designated Windows account on the approved office computer. Use the workstation's reviewed Authenticode trust policy and verify the Setup.exe and embedded MSI signatures before running it. Do not distribute the private key or install trust broadly. Retain the prior installer and preserve the current connector profile and receipts at any upgrade. If a machine-wide trust change is required, have the office administrator review the scope before applying it. Remove only the exact office leaf when retiring the publisher, after verifying rollback implications.

The public certificate is staged under `D:\dev-cache\stockflow-development-builds\xl-internal-office-signing`. On the designated account, set `$officePublicCer` to that verified public file and use the following explicit trust step.

```powershell
$officePublisherThumbprint = 'CC1314EA72B4A2403AFCF112EF52876D6E75F284'
$expectedPublicHash = '2DD992E6219479B557D7E05B996F509EB0D418F160CAE7D17A342AFD07163A18'
$public = [Security.Cryptography.X509Certificates.X509Certificate2]::new($officePublicCer)
if ($public.HasPrivateKey -or $public.Thumbprint -ne $officePublisherThumbprint -or
    (Get-FileHash -LiteralPath $officePublicCer).Hash -ne $expectedPublicHash) {
    throw 'Office public certificate identity mismatch.'
}
Import-Certificate -FilePath $officePublicCer -CertStoreLocation 'Cert:\CurrentUser\TrustedPeople'
```

If preview verification still rejects the chain, stop and review the workstation trust policy. Keep certificate validation enabled. The verified public leaf was installed for the current Windows account only, in `Cert:\CurrentUser\TrustedPeople` and `Cert:\CurrentUser\Root`, following the operator-approved self-signed test pattern in [S07 connector release signing](PHASE_13_S07_CONNECTOR_RELEASE_SIGNING.md). No machine-wide trust store was changed.

### Windows HTTPS timestamping resolution

Windows SignTool (`10.0.26100.4948`) and PowerShell `Set-AuthenticodeSignature` reject `https://` RFC 3161 `/tr` URLs up front with `SignTool Error: Invalid Timestamp URL` before any network request; this is a Win32 signing API scheme limitation, not a TSA outage. Direct HTTPS RFC 3161 POSTs from the same workstation to `https://timestamp.sectigo.com` and `https://freetsa.org/tsr` returned valid SHA-256 tokens chaining to pre-existing Windows roots. SignTool accepted the approved RFC 3161 HTTP endpoints `http://timestamp.digicert.com` and `http://timestamp.sectigo.com`, producing SHA-256 `RFC3161` countersignatures from `CN=DigiCert SHA256 RSA4096 Timestamp Responder 2026 1` (thumbprint `51D9ABDA034973D84F4266ACA48248E6B369C439`). The RFC 3161 response is itself digitally signed, so transport HTTP does not weaken the timestamp; the current internal release script restricts signing to the approved DigiCert endpoint and verifies `/td SHA256`, `signtool verify /pa /tw /all` and the matching `TimeStamperCertificate`. The disposable probe is not a release artifact.

```powershell
& ./tally-agent/publish/Build-ConnectorInstaller.ps1 -InternalOfficeSigning `
    -BackendOrigin 'https://backend.xlapparals.in' -Output $releaseOutput `
    -Version '1.0.69' -SetupBundle -PublisherThumbprint $officePublisherThumbprint `
    -TimestampUrl 'http://timestamp.digicert.com' -SignTool $signTool -Wix $wix `
    -SqlCipherLibrary $approvedCipherDll -SqlCipherSha256 $approvedCipherSha256 `
    -SqlCipherNotices $approvedCipherNotices
```

The pendrive distribution artifact is `XL-Apparals-Tally-Connector-Office-Setup.exe`, built from the signed MSI. The bundle hides the MSI's separate ARP entry and presents one standard WiX install/upgrade/uninstall entry. Distribute only the signed EXE; the office publisher is self-issued, so verify and trust the public leaf on the designated office account before running it. Never copy signing private-key material.

## SQLCipher Community runtime

Zetetic publishes Community Edition under a BSD-style license permitting binary redistribution with the required copyright, conditions and disclaimer. The MSI must include the complete notices for SQLCipher and the actual crypto and build dependencies. Keep the notice file with the installed payload and make it accessible to the office operator. No commercial edition requirement has been identified for the scoped office evaluation. [Zetetic Community licensing](https://www.zetetic.net/sqlcipher/community/)

The SQLCipher 4.22.0 source ZIP SHA-256 is `DAF0CD58449D1AEC73D4B5DC6CC4E036837AD0519F098528B57961D31ADD72FA`. The detached signature verified against Zetetic's published primary fingerprint `D83F5F9EB811D6E6B4A0D9C5D1FA3A2A97ED25C2`. Keep the source, detached signature, build log, dependency versions and resulting Windows x64 DLL digest together. The locally installed OpenSSL 3.1.1 is out of support and is suitable only for an isolated smoke check. Use a maintained provider for a release candidate. [Zetetic source verification](https://www.zetetic.net/sqlcipher/verify/) · [OpenSSL supported releases](https://openssl-library.org/source/)

The isolated smoke build read receipts created with the installed SQLCipher, rejected a wrong synthetic key, wrote an encrypted WAL and exported a disposable plaintext checkpoint database. The installed runtime could read the updated encrypted receipt database. No live profile was opened. The smoke DLL is not a release input. The OpenSSL 3.5.10 LTS source archive was verified against the published SHA-256 and signing fingerprint. Its SHA-256 is `809C73022DFBDA5DC7C6C6908CB838D59CBBACE61C02F4E6B5CBF0B3C456CA03`. [OpenSSL release verification](https://openssl-library.org/source/)

The staged Windows x64 candidate uses SQLCipher 4.22.0 Community with OpenSSL 3.5.10 LTS linked statically and in-memory temporary storage. The exact DLL passed 102 connector regressions covering database migration, settings, Optional invoice recovery and ledger recovery. Disposable checks established compatibility in both directions with the installed test runtime, wrong-key rejection, WAL encryption and checkpoint retention after export. The published verifier refused startup without configuration. Installed verifier execution, protected backup restoration and signed upgrade acceptance with this payload remain open.

Candidates are staged under `D:\dev-cache\stockflow-development-builds\xl-internal-sqlcipher-4.22.0`.

| Candidate input | SHA-256 |
| --- | --- |
| `office-candidate/sqlcipher.dll` | `F52FE3C88F2AC98CF9CC3FD27C5944D1C5D0D760FF165065FBCC8C5EE71AD538` |
| `SQLCipher-NOTICES.txt` | `073B2FE2771EBFF2EB7D859DCB66B1903E508E7757699624DD693C92FBFFEE30` |
| Unsigned desktop EXE targeting the production origin | `2AE27BCCA5C718BE0D32D2B52ACCE16A3ABE706872B9119C4DABAE79059E9341` |
| Published verifier before installer signing | `6F2FE2B29C6BB02F72012BC0CD34CBC502E84E25744A8A8419E5A292A395DB26` |

## Historical office MSI 1.0.68 evidence (superseded)

This earlier signed MSI was the source for the current 1.0.69 package. It is not the pendrive distribution artifact; distribute only the Setup.exe described in the final acceptance manifest below.

The MSI is staged at `D:\dev-cache\stockflow-development-builds\xl-internal-office-signing\office-msi-1.0.68\XL-Apparals-Tally-Connector-Office-Setup.msi`. It is version `1.0.68` with the connector product name, manufacturer and upgrade family `{DB3FDCF1-AAF3-4C80-87EF-B0C7EEF9A7C5}`, `REINSTALLMODE=amus`, production origin `https://backend.xlapparals.in` and `testSigning: false`. The MSI contains the SQLCipher notices (`SQLCipher-NOTICES.txt`), both `sqlcipher.dll` payloads and the protected verifier. Every signed binary, helper script and the MSI verified with `signtool verify /pa /tw`, `Get-AuthenticodeSignature` status `Valid`, signer `CC1314EA72B4A2403AFCF112EF52876D6E75F284` and the DigiCert RFC 3161 timestamp above.

| Artifact | SHA-256 |
| --- | --- |
| `XL-Apparals-Tally-Connector-Office-Setup.msi` | `3a369ef967f86f4ecc5942297cdca32fccefc4525806b6576a3f6c6c7f3efda9` |
| `StockFlowTallyAgent.Desktop.exe` (signed payload) | `a2c9930d8fba40023757ecae0e16d8656236c0114e2150e5f0d080fda53b2aa9` |
| `verifier/tally-agent.TestTool.exe` (signed payload) | `d6d6997baee5975399456fd2e0c25e323bc4712c5bea3d2a6c984a43fcb47cb5` |
| `sqlcipher.dll` and `verifier/sqlcipher.dll` | `f52fe3c88f2ac98cf9cc3fd27c5944d1c5d0d760ff165065fbcc8c5ee71ad538` |
| `SQLCipher-NOTICES.txt` | `073b2fe2771ebff2eb7d859dcb66b1903e508e7757699624dd693c92fbffee30` |
| `TallyNetworkSecurity.ps1` (signed helper) | `6ea814e9c1f70fad6c01edc4eb69a5a2f0393db83cde75722d6b4df45fce32dc` |

The packaged verifier refused startup without configuration (exit code 2). The firewall planner checks passed. Office packaging preflight rejected a non-production origin, an invalid timestamp scheme and missing notices without creating output.

## Final operator acceptance manifest

**GO remains withheld.** No 1.0.69 install, upgrade, uninstall, connector launch, production access or live Tally write was performed.

### Android signing and device acceptance

Production signing is complete. The dedicated keystore and signed APK candidate, certificate fingerprints, Firebase registration confirmation and fresh-install strategy are recorded in [the first production release gate](XL_APPARALS_FIRST_PRODUCTION_RELEASE.md#android-signing-and-fresh-install-gate). The existing Admin installation remains debug-signed; preserve it and its data until pending orders and drafts are reconciled. No production APK installation has been performed. Physical Admin/Agent notification delivery and navigation, plus simultaneous two-device realtime acceptance, remain open.

### Windows office Setup.exe 1.0.69

The existing 1.0.68 registration is not an empty extraction: Windows Installer reports product state 5/version 1.0.68, and the expected `C:\Program Files\XL Apparals Tally Connector` files exist. The installed desktop EXE, protected verifier, SQLCipher DLL and notices match the signed 1.0.68 payload hashes. `InstallLocation` is blank, but the payload is present at the MSI-authored Program Files path. The earlier `msiexec /a` log records `ACTION=ADMIN` and `IsAdminPackage=1`; an immediate file listing returned zero, while a later read-only enumeration found the 506 MSI payload files plus the administrative MSI copy. No connector was launched, and no profile data was read or modified.

The new 1.0.69 MSI adds both Start-menu and Desktop shortcuts while retaining the existing MSI `UpgradeCode`, major-upgrade behavior and per-machine uninstall. MSI SHA-256: `45F131105B3B144550AF7ADE83D0864F944D3AE82A61979218A17FFBE7D49865`. The single-file Burn bundle is `D:\dev-cache\stockflow-development-builds\xl-internal-office-setup-1.0.69\XL-Apparals-Tally-Connector-Office-Setup.exe`, SHA-256 `38A8C08160B1478B05ABD5BC6ADF3D178B9FB39CACA63C2ACAA318AF5BB4E6D1`. Both artifacts have valid Authenticode signatures from `CC1314EA72B4A2403AFCF112EF52876D6E75F284` and RFC 3161 timestamp signer `51D9ABDA034973D84F4266ACA48248E6B369C439`. Burn extraction confirmed the embedded MSI hash exactly matches the standalone MSI. The payload contains the connector, protected verifier, SQLCipher and notices; the file audit found no database or private-key files and no non-empty credential fields in packaged JSON.

The package metadata confirms a stable MSI upgrade family and both shortcut directories; the standard Burn bootstrapper provides install, upgrade and removal UI. No actual 1.0.69 installation, upgrade or uninstallation test was run. The operator will perform the office installation manually; verify the public publisher certificate on that account first, and do not launch the connector until production access is separately authorized.

The Desktop handoff folder is `C:\Users\Lenovo\OneDrive\Desktop\XL Apparals Connector Release 1.0.69`. It contains the signed Setup.exe, only the public publisher certificate, matching SHA-256 checksums, and simple installation instructions. The Setup.exe signature and public certificate hash were verified; no private key, MSI sidecar, database or test data is in this handoff folder.

### Recovery and storage

The owner explicitly waives mandatory BitLocker protection on the office Windows connector laptop and accepts that residual risk; no further BitLocker investigation is required for that laptop. Retain SQLCipher, DPAPI, HTTPS, Local-only Tally connectivity and encrypted backups. The development laptop holding production signing keys must retain active BitLocker protection with recovery escrow, and production server storage protection remains mandatory. An approved independent recovery host must restore both database and media archives, validate migration/application invariants, workspace identity and voucher checkpoints, and confirm key custody and rotation.

### Consolidated operator actions

1. Copy the complete Desktop folder `XL Apparals Connector Release 1.0.69` to the pendrive. Follow `INSTALL.txt`, verify the installer and public certificate checksums/thumbprint, and import only the public certificate for the office account before running Setup.exe.
2. The operator performs the clean install/upgrade and uninstall acceptance on the office laptop, preserving the existing connector profile and receipts; do not launch/synchronize against production without separate approval.
3. Connect a second test Android phone for simultaneous Admin/Agent notification and realtime acceptance; use test accounts only. Identify the already-approved independent protected recovery host and existing database/media archives.
4. Tomorrow, verify production-server storage protection. Deployment and production access remain separately gated and are not authorized.

## Historical Android identity investigation (superseded)

This section records the earlier identity investigation only. Production signing and Firebase fingerprint registration are now complete; use the current release gate above for status. Do not repeat the legacy APK investigation.

The locally distributed candidate set contains no original production APK. The repository and local build output contain fixture and legacy builds only:

| Artifact/package | Package ID | versionCode | versionName | Signer SHA-256 |
| --- | --- | --- | --- | --- |
| Fixture debug APK | `com.xlapparals.stock_flow_admin.fixture` | 190 | `0.2.113` | `331ee202c6fd1e372f399592b0ae0aedae136fcca191f66e0a874284a0eff444` |
| Legacy manually distributed APK | `com.drapelive.xlapparals` | 4 | `1.0.1` | `331ee202c6fd1e372f399592b0ae0aedae136fcca191f66e0a874284a0eff444` |
| Local fixture release-name APK | `com.xlapparals.stock_flow_admin.fixture.catalogue` | 84 | `0.2.73` | `331ee202c6fd1e372f399592b0ae0aedae136fcca191f66e0a874284a0eff444` |

The laptop has `C:\Users\Lenovo\.android\debug.keystore` and its `androiddebugkey` certificate matches the same SHA-256. It does not contain a confirmed XL Apparals production signing key. The local Gradle release rehearsal used a throwaway certificate and is explicitly not a production identity.

The original manually distributed APK was found at `C:\Users\Lenovo\OneDrive\Desktop\adminapp.apk`. It was verified as:

| Field | Value |
| --- | --- |
| Package ID | `com.xlapparals.stock_flow_admin` |
| versionName | `0.1.0` |
| versionCode | `1` |
| SHA-256 | `568EA16C2E6B739D71536646EDBD87658047537204F74A22A301A4A3604C455A` |
| Signer SHA-256 | `331ee202c6fd1e372f399592b0ae0aedae136fcca191f66e0a874284a0eff444` |

The installed phone APK and local `adminapp.apk` are byte-for-byte identical (SHA-256 `568EA16C2E6B739D71536646EDBD87658047537204F74A22A301A4A3604C455A`). Its signer fingerprints are SHA-1 `B7CED819FB806A5799D49DCFB32FE1050357FBAC` and SHA-256 `331EE202C6FD1E372F399592B0AE0AEDAE136FCCA191F66E0A874284A0EFF444`; both match the laptop's `~/.android/debug.keystore` certificate. This is the standard Android Debug identity, not a production signing identity, and must not sign a production release.

### Two legacy WhatsApp applications

The connected handset contains both separately distributed legacy applications:

| Legacy app | Package ID | versionName | versionCode | Signer SHA-256 | SHA-256 of installed APK |
| --- | --- | --- | --- | --- | --- |
| Admin | `com.lable.admin` | `0.1.0` | 1 | `505c0d7a8ecd12ead37f826789759bcef5e73eafbaad8c214dc55188b867cfe8` | `67C2D734F62E4B8BFC3218BC1C299DF4CDE2766F56BB459E2DBF9A0FB99830C5` |
| Agent | `com.lable.agent` | `1.0.1` | 4 | `566d9a29a47831b674296184606b4bac094b8f0cedb1b83e39b276169ed8f9b5` | `25301A452B3C04D74D79CE8A6C1DB25CF97A45A3A900A38B5C85C3F9EA3C0933` |
| Additional XL legacy fixture | `com.drapelive.xlapparals` | `1.0.1` | 4 | `331ee202c6fd1e372f399592b0ae0aedae136fcca191f66e0a874284a0eff444` | `547721C5A547591F75EB6594F89F2461BD28783DCECCEAC84FCFC071CF6A8A3B` |

Both legacy apps were installed from WhatsApp. Their package IDs and signers do not match the new unified package `com.xlapparals.stock_flow_admin`; no in-place update or app-local data migration is planned. Existing agents will install the unified application and sign in with their existing server credentials. The operator will reconcile local pending work before manually uninstalling old apps.

The agent signing certificate is custom (`CN=Mohammed Muflih, OU=DrapeLive, O=DrapeLive, L=Malappuram, ST=Kerala, C=IN`). Its corresponding signing key has not been identified in the development workspace or the currently known archive directories. The admin signer is a separate Android Debug certificate and the laptop debug keystore matches only `331ee202...`, not `505c0d7a...`. The dedicated production key described above is a new identity and does not match either legacy signer.

Legacy Agent APK identity reconciliation and cross-package migration are out of scope. The operator's remaining action is to confirm unsynchronized orders and drafts are safely reconciled before manually uninstalling the old applications. No live sync or uninstall was performed here.

### Retained unified Admin package decision

The unified application will retain `com.xlapparals.stock_flow_admin`. Two different Admin-line APK identities have been found and must not be conflated:

| Candidate | Package ID | version | Signer | Laptop key match |
| --- | --- | --- | --- | --- |
| Original retained-package APK | `com.xlapparals.stock_flow_admin` | `0.1.0`, versionCode `1` | `331ee202c6fd1e372f399592b0ae0aedae136fcca191f66e0a874284a0eff444` | Laptop `~/.android/debug.keystore` / `androiddebugkey` matches; debug identity only |
| Legacy separate Admin APK | `com.lable.admin` | `0.1.0`, versionCode `1` | `505c0d7a8ecd12ead37f826789759bcef5e73eafbaad8c214dc55188b867cfe8` | No matching key found in the development workspace |

The original retained-package APK SHA-256 is `568EA16C2E6B739D71536646EDBD87658047537204F74A22A301A4A3604C455A`. It is currently installed on the connected Admin phone, but it is a debug-signed development artifact, not a production release.

The approved transition is a fresh install of the production-signed app with the same package ID; no key rotation or legacy-app migration is planned. The app minimum stays API 24. This requires removing the old app before installing the new signer, which clears its local app sandbox. The operator must first verify synchronization of every pending order and draft; the operator, not this process, will perform the uninstall. No uninstall or install has occurred.

Existing agents will use server credentials in the unified app. The old Agent package has no server-data migration requirement. Agent orders, customers and permissions must remain server-authoritative and are not moved by an APK package switch.

In-place Android update continuity is intentionally not required. The operator approved a fresh install with a new production signer, the same package ID, and minSdk 24; key rotation and legacy APK migration are out of scope.

Required operator acceptance:

1. Reconcile and verify all pending orders and drafts before the operator uninstalls the old app.
2. Keep the package ID `com.xlapparals.stock_flow_admin`, Firebase App ID and minSdk 24 unchanged in the new release.
3. Keep the generated keystore and its protected backup on the verified BitLocker volumes; do not use the debug identity or upload the private key to cloud storage.
4. Install the signed fresh build after the operator has confirmed the old app's local work is synchronized.

Do not change the retained package ID. No app installation, uninstallation or data clearing was performed during this verification.

## Current release evidence

The staged SQLCipher 4.22.0 runtime was reverified in a clean native rebuild. With `D:\dev-cache\stockflow-development-builds\xl-internal-sqlcipher-4.22.0\office-candidate\sqlcipher.dll`, the connector suite passed **725 tests with 2 environment-gated skips and zero failures**. The focused migration, DPAPI-key and security set passed **19/19**. This establishes encrypted sidecar, legacy migration and protected journal behavior in the disposable test environment; it does not replace installed-office acceptance.

The supported backend tally suite passed **477 tests with 323 environment-gated skips and zero failures**. Two delete-connection acceptance tests were corrected to exercise the existing six-digit administrator PIN gate. The PostgreSQL-only sales preference test is skipped correctly on SQLite. A Python 3.11 compatibility fallback now mirrors `itertools.batched` for local verification; production Docker remains Python 3.12.

Automatic synchronization, offline journaling and protected verifier logic remain product capabilities. Their release status is now:

| Gate | Status |
| --- | --- |
| Native SQLCipher migration and encrypted sidecars | Passed 19/19 focused migration/security tests; clean full connector suite passed |
| Protected verifier product behavior | Passed the packaged-verifier refusal and code/test gates; installed execution and live identity acceptance remain open |
| Automatic synchronization implementation | Present and covered by connector/backend tests; restart acceptance on the signed office MSI remains open |
| Protected backup recovery utility | Implementation and disposable tests exist; independent restored-host acceptance remains open |
| Production Android signing | Dedicated keystore generated; signed APK candidate and fingerprints verified and registered in the existing Firebase app (operator-confirmed). Physical-device acceptance remains open. Encrypted local C:/D: copies are on one NVMe by owner-approved risk acceptance; no OneDrive copy |
| Office connector installed acceptance | Signed 1.0.69 Setup.exe is staged for manual distribution; designated-office installation, upgrade, verifier, restart and sync acceptance remain open |
| Production storage and independent recovery | Production server storage protection and independent database/media restoration remain mandatory; the office connector laptop BitLocker waiver does not apply to these gates |

Windows trust is installed only for the current user on the signing workstation. On the designated office account, verify/import only the approved public certificate, then verify Setup.exe and its embedded MSI before installation. Do not install the connector or activate a company as part of packaging. No live Tally data, production deployment or live voucher write has been performed.

## Firebase and Android push acceptance

The existing `mobile/android/app/google-services.json` and the archived project copy both identify Firebase project `xl-apparels`, package `com.xlapparals.stock_flow_admin`, and Firebase App ID `1:87900909020:android:fffe51dc7c524015887319`. The config files agree; no Firebase project or app registration was created or changed.

Existing local evidence includes backend notification tests **12/12**. The focused mobile run now passes **16/16** across `push_route_test.dart`, `push_token_registration_test.dart`, and `push_api_auth_test.dart`. The client listens for `FirebaseMessaging.onTokenRefresh`, serializes token replacement and account changes, registers through the active authenticated session, retries token retrieval and transient network failures, avoids duplicate registration, and removes the old association before changing accounts or logging out. Registration waits for Firebase initialization, including the session-restore race. A 401 from token unregistration does not invoke the general unauthorized-session handler. Agent notification routes share the app's route authorization policy; Admin-only routes are rejected for Agents while valid customer-scoped financial routes remain available.

**Remaining FCM acceptance:** local tests do not establish live Firebase token rotation, delivery or navigation on physical Admin and Agent devices. Those checks require approved non-production accounts and devices; no production endpoint, Firebase Console, service-account credential or live delivery was used for this verification. Preserve role-based backend targeting and do not mark push delivery fully accepted until that isolated device check is complete.

The retained-package APK at `adminapp.apk` is confirmed byte-for-byte identical to the APK installed on the connected Admin phone: version `0.1.0` / versionCode `1`, package `com.xlapparals.stock_flow_admin`, SHA-256 `568EA16C2E6B739D71536646EDBD87658047537204F74A22A301A4A3604C455A`. It is signed by the standard Android Debug certificate whose matching laptop keystore is `C:\Users\Lenovo\.android\debug.keystore` (SHA-1 `B7CED819FB806A5799D49DCFB32FE1050357FBAC`; SHA-256 `331EE202C6FD1E372F399592B0AE0AEDAE136FCCA191F66E0A874284A0EFF444`). This is not a production identity. The separate production signer and local APK candidate are recorded above. The operator approved a fresh install with the same package ID, no key rotation/migration, and minSdk 24. The old app must remain installed until its pending orders and drafts are verified synchronized. No app installation or data removal occurred.

**Next operator action:** complete approved physical-device notification acceptance. The office connector laptop BitLocker waiver is unchanged. Before uninstalling old apps, manually confirm pending orders and drafts are synchronized. This phone's APK was inspected without reading app data, launching the app, installing, uninstalling or clearing anything. No Firebase Console, production endpoint, service-account credential or live FCM delivery was accessed during this verification.
