# Tally storage and recovery gates

Production remains **NO-GO**. The verified installation baseline is signed connector 1.0.65 in Local-only mode. Customer builds disable Trusted Network. Its acceptance and further sync speed work are deferred.

## Connector upgrade

The desktop and protected verifier use the same SQLCipher 4 profile and Windows-user DPAPI-wrapped key. The first desktop start imports a closed legacy profile into a same-directory encrypted staging database. It checks the copied rows, SQLite metadata and database integrity before replacing the original. It refuses to replace a database with remaining legacy sidecars. SQLite temporary tables and sort data use memory. SQLCipher protects stored database pages and their copies in WAL and rollback journals. Volume protection is still needed for OS paging, crash dumps and historical plaintext blocks. [SQLCipher migration and integrity APIs](https://www.zetetic.net/sqlcipher/sqlcipher-api/)

Close the old connector and any protected verifier process before an upgrade. Capture a verified backup of the profile and pending SQLite sidecars on protected storage before the first migration. Keep the original Windows user profile for DPAPI recovery. After migration, reconfigure the protected verifier using the shipped release helper and verify its connector identity before resuming accounting work. A 1.0.65 rollback requires the complete pre-upgrade legacy snapshot and does not include post-upgrade transactions. A missing key or a missing database with a retained key stops startup. Do not create a new profile over unresolved work.

## Portable backup and restoration

`backend/scripts/Protect-RecoveryBackup.ps1` protects an existing consistent backup file with OpenSSL CMS authenticated encryption. It uses AES-256-GCM and RSA-OAEP with SHA-256. The existing DPAPI utility remains a separate workstation recovery path. [OpenSSL CMS commands](https://docs.openssl.org/3.5/man1/openssl-cms/)

1. The recovery custodian provisions an approved RSA recovery certificate and keeps the corresponding protected private key off the backup host. Give the backup host the public PEM certificate and the SHA-256 of that exact certificate file through an authenticated channel.
2. Create a consistent database dump or application-supported backup in protected staging outside the repository and Docker build context. Run the command with `-Protect -PlainFile ... -ArchiveFile ... -RecipientCertificate ... -CertificateSha256 ...`. Use an approved and maintained OpenSSL installation. Each source file is limited to 256 MiB. Plan a qualified backup tool for artifacts that exceed that limit.
3. Store the encrypted archive off-host and record the returned certificate, ciphertext and plaintext digests in an access-controlled backup catalogue. Bind that entry to the source, backup time and database/media snapshot. Keep the catalogue and key recovery material independently accessible to the recovery custodian.
4. On the recovery host use `-Restore` with the same file and certificate parameters plus the approved `-RecoveryKey`, `-ArchiveSha256` and `-PlainSha256`. Use a new destination on protected storage. Publish the restored file only after authentication and digest verification. Check for abandoned `.pending` files in protected staging after an interrupted restore. Restore PostgreSQL into an isolated target, verify its application-level invariants and confirm media consistency before any service cutover.
5. Rotate by provisioning a new recovery certificate and pin for new backups. Keep old recovery material available to the custodian until the last archive using it expires. Run a new independent restore rehearsal after rotation.

For larger archives, use the same utility with `-Age` and a public recipient file. This uses the maintained age streaming format and bypasses the CMS size ceiling. A local test encrypted and byte-for-byte restored a 260 MiB synthetic file with age 1.4.0 using disposable keys. The previous CMS path and its 256 MiB limit remain available. [age distribution and verification](https://github.com/FiloSottile/age#installation)

### Independent recovery acceptance

Provide an approved independent Windows or Linux recovery host with protected storage, the approved age release, access to the encrypted archives and the protected digest catalogue. The recovery custodian provisions the recipient and retains its identity outside the source host. Use protected staging and an application-consistent database/media snapshot. PostgreSQL credentials should come from the approved client configuration for each host.

```powershell
# Source host. Set the paths and isolated database connection before running.
pg_dump --format=custom --file=$dbDump --dbname=$sourceDatabase
tar -cf $mediaArchive -C $mediaRoot .
foreach ($file in $dbDump, $mediaArchive) {
    & ./backend/scripts/Protect-RecoveryBackup.ps1 -Protect -Age -PlainFile $file `
        -ArchiveFile "$file.age" -RecipientFile $publicRecipients -RecipientSha256 $recipientPin
}

# Independent recovery host. Use the authenticated catalogue entry for each archive.
& ./backend/scripts/Protect-RecoveryBackup.ps1 -Restore -Age -PlainFile $restoredFile `
    -ArchiveFile $encryptedFile -RecipientFile $publicRecipients -RecipientSha256 $recipientPin `
    -RecoveryIdentity $custodianIdentity -ArchiveSha256 $archiveDigest -PlainSha256 $plainDigest
pg_restore --exit-on-error --single-transaction --dbname=$isolatedEmptyDatabase $restoredDatabaseDump
tar -xf $restoredMediaArchive -C $isolatedEmptyMediaDirectory
```

Check every native tool exit code before proceeding. Run the restore command for both archives. Verify application migrations, the expected workspace and voucher checkpoint, media references and read authorization on the isolated target. Archive the results and test the approved off-host retention and key rotation policy. This rehearsal remains deferred.

### Customer signing and installation

Provide an authorized Authenticode publisher with a private key accessible through the approved signing workstation or provider, a trusted HTTPS timestamp endpoint, WiX, SignTool and a qualified Windows x64 `sqlcipher.dll` with its approved SHA-256. The test package uses the existing test certificate and its fixed test backend. The customer package uses the same upgrade family and remains configurable through connector settings.

```powershell
& ./tally-agent/publish/Build-ConnectorInstaller.ps1 -BackendOrigin $approvedDefaultOrigin `
    -Output $releaseDirectory -Version $approvedVersion -Wix $wix -SignTool $signTool `
    -PublisherThumbprint $publisherThumbprint -TimestampUrl $timestampUrl `
    -SqlCipherLibrary $approvedCipherDll -SqlCipherSha256 $approvedCipherSha256
& $signTool verify /pa /all /tw $customerMsi
msiexec.exe /i $customerMsi /L*v $installLog
```

On isolated Windows systems verify a new installation and an upgrade from the previous signed baseline, including protected verifier setup, enrollment, exact checkpoint and receipt preservation, automatic sync after restart and Local-only protection from a second device. Production signing and independent installation acceptance are deferred.

The local **1.0.66 test MSI** from `45559045` passed Authenticode, product identity and upgrade-family verification. Windows Installer administrative extraction returned 0 and contained SQLCipher for both desktop and verifier plus the signed firewall helper. The MSI SHA-256 is `424d5da5ebfc863025d367aa25bd316f86ecf974e5cbf81badafba533ddb054c`. Install it only on authorized test systems with approved trust for the existing test publisher. The workstation still reported installed version 1.0.65 and Local-only mode after extraction. Its active workspace differs from the disposable volume-test workspace. No live profile was migrated. The disposable financial checkpoint still retains publication 453 with 1,003 vouchers.

The focused connector run passed 152 tests and skipped one installed fleet case. A 35-test follow-up passed the final committed-WAL migration, encrypted sidecar and accounting restart checks. These are disposable fixture results. They do not establish installed enrollment, automatic synchronization after migration or fault recovery with a production-signed binary.

## Remaining work

| Gate | Status |
| --- | --- |
| Trusted Network | Deferred. Positive grant, expiry, revocation and rollback remain unverified. Existing workstation rules prevented the temporary grant. |
| Sync speed | Deferred. Matched installed initial import, larger changed-volume samples and percentile timings remain open. |
| Connector storage | Source migration uses SQLCipher and DPAPI. In-place installed migration and protected verifier acceptance still require evidence. |
| Backend storage | Fresh elevated readback showed C: and D: at 100% encryption with BitLocker protection Off. This fails the active-protection gate for PostgreSQL, media and host staging. Obtain authorization and verify protected recovery material before changing protectors or recovery settings. |
| Disaster recovery | Qualify approved key custody, rotation and independent recovery. Demonstrate an actual off-host database and media restore, including protected staging and recovery validation. |
| Installed reliability | Complete the initial-import and fault matrix, including lost publication acknowledgments and positive native deletion evidence. |
