# S03 Android release signing

The Android Release build previously used Gradle's debug signing configuration for the standard application ID. The Release variant now selects its own signing configuration. Its pre-build check requires a keystore and compares the signer's actual SHA-256 to the expected certificate fingerprint. It rejects the Android debug alias or certificate and fixture Release requests. Standard production application identity is `com.xlapparals.stock_flow_admin`. The separate Debug fixture identities are unchanged. [Android signing guidance](https://developer.android.com/studio/publish/app-signing)

The controlled build runner supplies `STOCKFLOW_ANDROID_KEYSTORE`, `STOCKFLOW_ANDROID_STORE_PASSWORD`, `STOCKFLOW_ANDROID_KEY_ALIAS`, `STOCKFLOW_ANDROID_KEY_PASSWORD` and `STOCKFLOW_ANDROID_SIGNER_SHA256` from protected configuration. The final APK check uses `aapt dump badging` and `apksigner verify --print-certs` to compare the application ID and signer to the approved release identity. The build must use the existing release or Play upload identity. [Android APK verification](https://developer.android.com/tools/apksigner)

On 18 December 2026, the isolated offline Gradle probe passed three controls in 173.62 seconds:

- `:app:preReleaseBuild` failed at the signing gate without a configured release signer.
- The same task with the fixture flag failed at the fixture guard.
- The fixture `:app:signingReport` succeeded and identified the Debug certificate SHA-256 as `331ee202c6fd1e372f399592b0ae0aedae136fcca191f66e0a874284a0eff444`. The Release variant pointed to `stockflowRelease`.

Read-only `aapt` and `apksigner` checks on the existing P06 APK separately verified `com.xlapparals.stock_flow_admin.fixture.orderhistory` and that Debug certificate. No APK was built or installed for this probe. Evidence is under `D:\dev-cache\stockflow-development-builds\controlled-batch2-20261218\release-evidence`.

An additional offline Gradle rehearsal used a throwaway certificate limited to the isolated evidence directory. `preReleaseBuild` passed with its actual SHA-256 in 43.851 seconds and rejected the wrong SHA-256 at the signer check in 40.373 seconds. This rehearsal did not assemble an APK or use a production signing identity.

**Signing controls PASS.** On 22 December 2026, the dedicated `xlapparals-production` RSA-3072/PKCS#12 identity was generated under the operator-verified BitLocker-protected development account. SHA-1 is `0037C4E672541DEC71C3B4F570E00008E10CD489`; SHA-256 is `2C8315E0940296328E187520C24AA4052FBF1B0F8DEF16A10A87B44119CC8375`. The locally signed APK candidate passed `apksigner` verification and retained `com.xlapparals.stock_flow_admin`, version `0.1.0` / versionCode `1`, and minSdk 24; SHA-256 `8E895A9A3C5E0809DD44CAD819B27B5FA0CA1339DEBF9708CC6FC157BE6AB0F3`. The owner confirmed both fingerprints are registered in the existing Firebase app. The old app remains installed; manual pending-work reconciliation, fresh-install acceptance, and live device FCM checks remain open. The encrypted keystore and DPAPI-protected password have matching local copies on C: and D:; the owner accepted that both are on the same NVMe. No cloud copy was made.
