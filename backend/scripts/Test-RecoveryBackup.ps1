# Uses disposable certificate material and synthetic data only.
$ErrorActionPreference = 'Stop'
$script = Join-Path $PSScriptRoot 'Protect-RecoveryBackup.ps1'
$root = Join-Path ([IO.Path]::GetTempPath()) ('stockflow-recovery-test-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $root
$plain = Join-Path $root 'synthetic.bin'
$restored = Join-Path $root 'restored.bin'
$archive = Join-Path $root 'archive.cms'
$tampered = Join-Path $root 'tampered.cms'
$cert = Join-Path $root 'recipient.pem'
$key = Join-Path $root 'recipient.key'
$wrongKey = Join-Path $root 'other.key'
$recovery = Join-Path $root 'recovery.key'
$config = Join-Path $root 'openssl.cnf'

function Assert-Rejected([scriptblock] $Action) {
    $rejected = $false
    try { & $Action } catch { $rejected = $true }
    if (!$rejected) { throw 'An invalid backup or recovery operation succeeded.' }
}

try {
    [IO.File]::WriteAllText($config, "[req]`n")
    [IO.File]::WriteAllBytes($plain, [byte[]](0, 255, 13, 10, 42, 0, 192, 128))
    & openssl genpkey -quiet -algorithm RSA -pkeyopt rsa_keygen_bits:3072 -out $key
    if ($LASTEXITCODE -ne 0) { throw 'Fixture key generation failed.' }
    & openssl req -config $config -x509 -key $key -subj '/CN=Synthetic Recovery' -days 1 -out $cert
    if ($LASTEXITCODE -ne 0) { throw 'Fixture certificate generation failed.' }
    [IO.File]::Move($key, $recovery)
    & openssl genpkey -quiet -algorithm RSA -pkeyopt rsa_keygen_bits:3072 -out $wrongKey
    if ($LASTEXITCODE -ne 0) { throw 'Fixture key generation failed.' }

    $fingerprint = (Get-FileHash -LiteralPath $cert).Hash
    $fakeHash = '0' * 64
    Assert-Rejected { & $script -Protect -PlainFile $plain -ArchiveFile $archive -RecipientCertificate $cert -CertificateSha256 $fakeHash }
    if ([IO.File]::Exists($archive)) { throw 'Unpinned backup was published.' }
    $manifest = & $script -Protect -PlainFile $plain -ArchiveFile $archive -RecipientCertificate $cert -CertificateSha256 $fingerprint
    Assert-Rejected { & $script -Protect -PlainFile $plain -ArchiveFile $archive -RecipientCertificate $cert -CertificateSha256 $fingerprint }

    $restoreArgs = @{
        Restore = $true; PlainFile = $restored; ArchiveFile = $archive; RecipientCertificate = $cert
        CertificateSha256 = $fingerprint; RecoveryKey = $wrongKey
        ArchiveSha256 = $manifest.ArchiveSha256; PlainSha256 = $manifest.PlainSha256
    }
    Assert-Rejected { & $script @restoreArgs 2>$null }
    if ([IO.File]::Exists($restored)) { throw 'Wrong-key recovery published output.' }
    $restoreArgs.RecoveryKey = $recovery
    $bytes = [IO.File]::ReadAllBytes($archive)
    $bytes[$bytes.Length - 10] = $bytes[$bytes.Length - 10] -bxor 1
    [IO.File]::WriteAllBytes($tampered, $bytes)
    $restoreArgs.ArchiveFile = $tampered
    Assert-Rejected { & $script @restoreArgs }
    $restoreArgs.ArchiveSha256 = (Get-FileHash -LiteralPath $tampered).Hash
    Assert-Rejected { & $script @restoreArgs 2>$null }
    if ([IO.File]::Exists($restored)) { throw 'Damaged recovery published output.' }
    $restoreArgs.ArchiveFile = $archive
    $restoreArgs.ArchiveSha256 = $manifest.ArchiveSha256
    $restoreArgs.PlainSha256 = $fakeHash
    Assert-Rejected { & $script @restoreArgs }
    $restoreArgs.PlainSha256 = $manifest.PlainSha256
    $null = & $script @restoreArgs
    if ((Get-FileHash -LiteralPath $restored).Hash -ne (Get-FileHash -LiteralPath $plain).Hash) {
        throw 'Recovered bytes differ from the source.'
    }
    Assert-Rejected { & $script @restoreArgs }
    'Recovery checks passed for the correct key, wrong key, pinning, integrity and no-overwrite behavior.'
}
finally {
    foreach ($file in $plain, $restored, $archive, $tampered, $cert, $key, $wrongKey, $recovery, $config) {
        if ([IO.File]::Exists($file)) { [IO.File]::Delete($file) }
    }
    [IO.Directory]::Delete($root)
}
