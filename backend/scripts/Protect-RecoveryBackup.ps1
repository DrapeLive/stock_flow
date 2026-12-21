[CmdletBinding(DefaultParameterSetName = 'Protect')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Protect')][switch] $Protect,
    [Parameter(Mandatory, ParameterSetName = 'Restore')][switch] $Restore,
    [switch] $Age,
    [Parameter(Mandatory)][string] $PlainFile,
    [Parameter(Mandatory)][string] $ArchiveFile,
    [Parameter(Mandatory)][Alias('RecipientFile')][string] $RecipientCertificate,
    [Parameter(Mandatory)][Alias('RecipientSha256')][ValidatePattern('^[a-fA-F0-9]{64}$')][string] $CertificateSha256,
    [Parameter(Mandatory, ParameterSetName = 'Restore')][Alias('RecoveryIdentity')][string] $RecoveryKey,
    [Parameter(Mandatory, ParameterSetName = 'Restore')][ValidatePattern('^[a-fA-F0-9]{64}$')][string] $ArchiveSha256,
    [Parameter(Mandatory, ParameterSetName = 'Restore')][ValidatePattern('^[a-fA-F0-9]{64}$')][string] $PlainSha256
)

$ErrorActionPreference = 'Stop'
$tool = (Get-Command $(if ($Age) { 'age' } else { 'openssl' }) -CommandType Application -ErrorAction Stop).Source
# The CMS decoder can materialize the encoded message. Limit each archive's memory exposure.
$maximumBytes = 256MB
$maximumArchiveBytes = $maximumBytes + 4MB
$inputFile = (Get-Item -LiteralPath $(if ($Protect) { $PlainFile } else { $ArchiveFile })).FullName
$certificate = (Get-Item -LiteralPath $RecipientCertificate).FullName
$outputFile = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath(
    $(if ($Protect) { $ArchiveFile } else { $PlainFile }))
if (Test-Path -LiteralPath $outputFile) { throw 'The destination already exists.' }
$staged = Join-Path ([IO.Path]::GetDirectoryName($outputFile)) ('.stockflow-recovery-' + [guid]::NewGuid().ToString('N') + '.pending')

# Keep the pinned certificate and input stable between hashing and the OpenSSL read on Windows.
$lockedInput = [IO.File]::Open($inputFile, 'Open', 'Read', 'Read')
try {
    $lockedCertificate = [IO.File]::Open($certificate, 'Open', 'Read', 'Read')
    try {
        if ((Get-FileHash -InputStream $lockedCertificate -Algorithm SHA256).Hash -ne $CertificateSha256) {
            throw 'The recipient file does not match the approved fingerprint.'
        }
        $limit = if ($Protect) { $maximumBytes } else { $maximumArchiveBytes }
        if ($lockedInput.Length -le 0 -or (!$Age -and $lockedInput.Length -gt $limit)) {
            throw 'The backup is empty or exceeds the supported size.'
        }
        $inputHash = (Get-FileHash -InputStream $lockedInput -Algorithm SHA256).Hash
        if ($Restore -and $inputHash -ne $ArchiveSha256) {
            throw 'The archive does not match the approved recovery manifest.'
        }

        if ($Age -and $Protect) {
            & $tool --encrypt --recipients-file $certificate --output $staged $inputFile
        }
        elseif ($Age) {
            $key = (Get-Item -LiteralPath $RecoveryKey).FullName
            & $tool --decrypt --identity $key --output $staged $inputFile
        }
        elseif ($Protect) {
            & $tool x509 -in $certificate -noout -checkend 0 | Out-Null
            if ($LASTEXITCODE -ne 0) { throw 'The recovery certificate is invalid or has expired.' }
            & $tool cms -encrypt -binary -stream -aes-256-gcm -outform DER -in $inputFile -out $staged `
                -recip $certificate -keyopt rsa_padding_mode:oaep -keyopt rsa_oaep_md:sha256 -keyopt rsa_mgf1_md:sha256
        }
        else {
            $key = (Get-Item -LiteralPath $RecoveryKey).FullName
            & $tool cms -decrypt -binary -inform DER -in $inputFile -out $staged -recip $certificate -inkey $key
        }
        if ($LASTEXITCODE -ne 0) { throw 'The backup operation failed. No output was published.' }

        $stagedLength = (Get-Item -LiteralPath $staged).Length
        $outputHash = (Get-FileHash -LiteralPath $staged -Algorithm SHA256).Hash
        if ($Restore -and ($stagedLength -le 0 -or (!$Age -and $stagedLength -gt $maximumBytes) -or $outputHash -ne $PlainSha256)) {
            throw 'Recovered data does not match the approved recovery manifest.'
        }
        if ($Protect -and ($stagedLength -le $lockedInput.Length -or (!$Age -and $stagedLength -gt $maximumArchiveBytes))) {
            throw 'The encrypted archive size could not be verified.'
        }
        $pendingOutput = [IO.File]::Open($staged, 'Open', 'ReadWrite', 'None')
        try { $pendingOutput.Flush($true) } finally { $pendingOutput.Dispose() }
        [IO.File]::Move($staged, $outputFile)
        [pscustomobject]@{
            CertificateSha256 = $CertificateSha256.ToUpperInvariant()
            Format = $(if ($Age) { 'age' } else { 'CMS' })
            ArchiveSha256 = $(if ($Protect) { $outputHash } else { $inputHash })
            PlainSha256 = $(if ($Protect) { $inputHash } else { $outputHash })
            PlainBytes = $(if ($Protect) { $lockedInput.Length } else { $stagedLength })
        }
    }
    finally { $lockedCertificate.Dispose() }
}
finally {
    $lockedInput.Dispose()
    if ([IO.File]::Exists($staged)) { [IO.File]::Delete($staged) }
}
