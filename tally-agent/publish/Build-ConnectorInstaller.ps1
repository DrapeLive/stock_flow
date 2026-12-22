[CmdletBinding()]
param(
    [Parameter(Mandatory)][uri] $BackendOrigin,
    [Parameter(Mandatory)][string] $Output,
    [string] $Wix = 'wix',
    [ValidatePattern('^(\d{1,3}\.){2}\d{1,5}$')][string] $Version = '1.0.2',
    [ValidatePattern('^[A-Fa-f0-9]{64}$')][string] $IsolatedTlsPin,
    [switch] $IsolatedProfile,
    [switch] $TestSigning,
    [switch] $InternalOfficeSigning,
    [switch] $SetupBundle,
    [ValidatePattern('^[A-Fa-f0-9]{40}$')][string] $PublisherThumbprint,
    [uri] $TimestampUrl,
    [string] $SqlCipherLibrary,
    [ValidatePattern('^[A-Fa-f0-9]{64}$')][string] $SqlCipherSha256,
    [string] $SqlCipherNotices,
    [string] $SignTool = 'signtool.exe'
)

$ErrorActionPreference = 'Stop'
$approvedTimestampUrl = 'http://timestamp.digicert.com/'
$approvedTimestampCertificate = '51D9ABDA034973D84F4266ACA48248E6B369C439'
if (!$BackendOrigin.IsAbsoluteUri -or $BackendOrigin.Scheme -ne 'https' -or $BackendOrigin.AbsolutePath -ne '/' -or
    $BackendOrigin.UserInfo -or $BackendOrigin.Query -or $BackendOrigin.Fragment) {
    throw 'Choose the exact HTTPS connector backend.'
}
if ($TimestampUrl -and (!$TimestampUrl.IsAbsoluteUri -or $TimestampUrl.AbsoluteUri -ne $approvedTimestampUrl)) {
    throw 'RFC 3161 timestamping requires the approved DigiCert HTTP endpoint.'
}
$origin = $BackendOrigin.GetLeftPart([UriPartial]::Authority)
if ($InternalOfficeSigning -and ($TestSigning -or $IsolatedProfile -or
    $origin -ne 'https://backend.xlapparals.in')) {
    throw 'Office signing is scoped to the XL Apparals internal production backend.'
}
if ($SetupBundle -and !$InternalOfficeSigning) {
    throw 'The signed setup bundle is currently scoped to the internal office release.'
}
if ($InternalOfficeSigning -and (!$SqlCipherNotices -or !(Test-Path -LiteralPath $SqlCipherNotices -PathType Leaf))) {
    throw 'Office packaging requires the approved SQLCipher distribution notices.'
}
if (($SqlCipherLibrary -and !$SqlCipherSha256) -or ($SqlCipherSha256 -and !$SqlCipherLibrary) -or
    (!$TestSigning -and !$IsolatedProfile -and !$SqlCipherLibrary)) {
    throw 'Customer packaging requires an approved SQLCipher runtime and its SHA-256.'
}
if ($SqlCipherLibrary) {
    $SqlCipherLibrary = (Get-Item -LiteralPath $SqlCipherLibrary).FullName
    if ((Split-Path $SqlCipherLibrary -Leaf) -ine 'sqlcipher.dll' -or
        (Get-FileHash -LiteralPath $SqlCipherLibrary -Algorithm SHA256).Hash -ne $SqlCipherSha256) {
        throw 'The supplied SQLCipher runtime does not match its approved identity.'
    }
}
if (($IsolatedProfile -and (!$BackendOrigin.IsLoopback -or !$IsolatedTlsPin)) -or ($IsolatedTlsPin -and !$IsolatedProfile)) {
    throw 'An isolated installer requires an HTTPS localhost backend and a SHA-256 certificate pin.'
}
if ($TestSigning -and ($IsolatedProfile -or $origin -ne 'https://backendtest.xlapparals.in')) {
    throw 'Test signing is scoped to the permanent StockFlow test backend.'
}
if ($IsolatedProfile) {
    if ($PublisherThumbprint -or $TimestampUrl) {
        throw 'Publisher signing is only available for the non-fixture connector release.'
    }
} else {
    if (!$PublisherThumbprint -or (!$TestSigning -and !$TimestampUrl)) {
        throw 'A connector release requires the approved publisher thumbprint and an RFC 3161 timestamp service.'
    }
    $certificate = Get-Item -LiteralPath "Cert:\CurrentUser\My\$PublisherThumbprint" -ErrorAction SilentlyContinue
    if (!$certificate -or !$certificate.HasPrivateKey) {
        throw 'The approved connector publisher certificate and private key are unavailable.'
    }
    $selfIssued = $certificate.Subject -eq $certificate.Issuer
    if ($selfIssued -ne [bool]($TestSigning -or $InternalOfficeSigning)) {
        throw 'Use the dedicated self-issued certificate only for test or internal office signing. External packages require a trusted external publisher.'
    }
    if ($InternalOfficeSigning) {
        if ($certificate.Subject -ne 'CN=XL Apparals StockFlow Office Publisher' -or
            $certificate.NotBefore -gt (Get-Date) -or $certificate.NotAfter -le (Get-Date) -or
            $certificate.EnhancedKeyUsageList.ObjectId -notcontains '1.3.6.1.5.5.7.3.3' -or
            !(Test-Path -LiteralPath "Cert:\CurrentUser\TrustedPeople\$PublisherThumbprint")) {
            throw 'Use the dedicated office code-signing certificate and explicitly trust its public leaf on the signing workstation.'
        }
    }
    $signToolPath = (Get-Command $SignTool -CommandType Application).Source
}

function Protect-ReleaseFile([string] $Path) {
    # Windows SignTool rejects https RFC 3161 /tr URLs up front; /tw cryptographically verifies the signed token.
    $timestamp = @(if ($TimestampUrl) { '/tr', $TimestampUrl.AbsoluteUri, '/td', 'SHA256' })
    & $signToolPath sign /sha1 $PublisherThumbprint /s My /fd SHA256 @timestamp $Path
    if ($LASTEXITCODE -ne 0) { throw 'Connector publisher signing failed.' }
    $verification = (& $signToolPath verify /pa /all /tw $Path 2>&1 | Out-String)
    if ($LASTEXITCODE -ne 0 -or ($TimestampUrl -and $verification -notmatch 'RFC3161')) {
        throw 'Connector Authenticode or RFC 3161 timestamp verification failed.'
    }
    $signature = Get-AuthenticodeSignature -LiteralPath $Path
    if ($signature.Status -ne 'Valid' -or $signature.SignatureType -ne 'Authenticode' -or
        $signature.SignerCertificate.Thumbprint -ne $PublisherThumbprint -or
        ($TimestampUrl -and (!$signature.TimeStamperCertificate -or
            $signature.TimeStamperCertificate.Thumbprint -ne $approvedTimestampCertificate))) {
        throw 'The connector signature does not match the approved publisher and trusted DigiCert timestamp.'
    }
}

function Confirm-InstallerIdentity([string] $Path, [version] $ExpectedVersion) {
    $installerApi = New-Object -ComObject WindowsInstaller.Installer
    $database = $null
    $view = $null
    try {
        $database = $installerApi.GetType().InvokeMember('OpenDatabase', 'InvokeMethod', $null, $installerApi, @($Path, 0))
        $view = $database.GetType().InvokeMember('OpenView', 'InvokeMethod', $null, $database, @('SELECT `Property`, `Value` FROM `Property`'))
        $null = $view.GetType().InvokeMember('Execute', 'InvokeMethod', $null, $view, $null)
        $properties = @{}
        while ($record = $view.GetType().InvokeMember('Fetch', 'InvokeMethod', $null, $view, $null)) {
            try {
                $name = $record.GetType().InvokeMember('StringData', 'GetProperty', $null, $record, @(1))
                $properties[$name] = $record.GetType().InvokeMember('StringData', 'GetProperty', $null, $record, @(2))
            } finally {
                $null = [Runtime.InteropServices.Marshal]::FinalReleaseComObject($record)
            }
        }
        if ($properties.ProductName -ne 'XL Apparals Tally Connector' -or $properties.Manufacturer -ne 'XL Apparals' -or
            $properties.UpgradeCode -ne '{DB3FDCF1-AAF3-4C80-87EF-B0C7EEF9A7C5}' -or
            [version]$properties.ProductVersion -ne $ExpectedVersion) {
            throw 'The MSI product, publisher, upgrade family or version does not match the connector release.'
        }
    } finally {
        foreach ($handle in @($view, $database, $installerApi)) {
            if ($null -ne $handle) { $null = [Runtime.InteropServices.Marshal]::FinalReleaseComObject($handle) }
        }
    }
}

$source = Join-Path (Split-Path $PSScriptRoot -Parent) 'src'
$outputDirectory = [IO.Path]::GetFullPath($Output)
$payload = Join-Path $outputDirectory ('payload-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $payload -Force
$scopeFlags = @("-p:StockFlowBackendOrigin=$origin")
if ($IsolatedProfile) {
    $scopeFlags += '-p:StockFlowIsolatedBackendProfile=true'
    $scopeFlags += "-p:StockFlowIsolatedTlsSha256=$IsolatedTlsPin"
}
if ($TestSigning) {
    $scopeFlags += '-p:StockFlowTestPublisherBuild=true'
}
$publish = @('-c','Release','-r','win-x64','--self-contained','true','-p:DebugType=None',
    '--artifacts-path', (Join-Path $outputDirectory 'dotnet-artifacts'))
if ($SqlCipherLibrary) { $publish += "-p:StockFlowSqlCipherLibrary=$SqlCipherLibrary" }
& dotnet publish (Join-Path $source 'StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj') @publish @scopeFlags -o $payload
if ($LASTEXITCODE -ne 0) { throw 'Windows connector publish failed.' }
$desktop = Join-Path $payload 'StockFlowTallyAgent.Desktop.exe'
if (!(Test-Path -LiteralPath $desktop -PathType Leaf)) { throw 'Connector desktop executable is missing.' }
$verifierDirectory = Join-Path $payload 'verifier'
$verifierProject = Join-Path $source 'StockFlowTallyAgent.TestTool/tally-agent.TestTool.csproj'
& dotnet publish $verifierProject @publish '-p:StockFlowVerifierBuild=true' '-p:PublishSingleFile=true' -o $verifierDirectory
if ($LASTEXITCODE -ne 0) { throw 'Protected financial verifier publish failed.' }
$verifier = Join-Path $verifierDirectory 'tally-agent.TestTool.exe'
if (!(Test-Path -LiteralPath $verifier -PathType Leaf)) { throw 'Protected financial verifier executable is missing.' }
$cipherName = if ($SqlCipherLibrary) { 'sqlcipher.dll' } else { 'e_sqlcipher.dll' }
foreach ($directory in $payload,$verifierDirectory) {
    $nativeCipher = Join-Path $directory $cipherName
    if (!(Test-Path -LiteralPath $nativeCipher -PathType Leaf) -or
        ($SqlCipherLibrary -and (Get-FileHash -LiteralPath $nativeCipher -Algorithm SHA256).Hash -ne $SqlCipherSha256)) {
        throw 'A connector executable is missing the expected native SQLCipher runtime.'
    }
}
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Install-FinancialVerifier.ps1') -Destination $payload
if ($SqlCipherNotices) {
    Copy-Item -LiteralPath $SqlCipherNotices -Destination (Join-Path $payload 'SQLCipher-NOTICES.txt')
}
$profile = 'StockFlowTallyAgent\agent.db'
if ($IsolatedProfile -or $TestSigning) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $key = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($origin))).Replace('-', '') }
    finally { $sha.Dispose() }
    $profile = "StockFlowTallyAgent\profiles\$key\agent.db"
}
@{ origin = $origin; pin = $IsolatedTlsPin; profile = $profile; testSigning = [bool]$TestSigning } | ConvertTo-Json |
    Set-Content -LiteralPath (Join-Path $payload 'verifier-release.json') -Encoding utf8
$ownedBinaries = @(Get-ChildItem -LiteralPath $payload -File | Where-Object {
    $_.Name -like 'StockFlowTallyAgent.*' -and $_.Extension -in '.exe', '.dll'
}) + @(Get-ChildItem -LiteralPath $verifierDirectory -File | Where-Object {
    $_.Name -like 'StockFlowTallyAgent.*.dll' -or $_.FullName -eq $verifier
})
if (!$IsolatedProfile) {
    foreach ($binary in $ownedBinaries) { Protect-ReleaseFile $binary.FullName }
    Protect-ReleaseFile (Join-Path $payload 'TallyNetworkSecurity.ps1')
}

$installerName = if ($TestSigning) { 'XL-Apparals-Tally-Connector-Test-Setup.msi' }
    elseif ($InternalOfficeSigning) { 'XL-Apparals-Tally-Connector-Office-Setup.msi' }
    else { 'XL-Apparals-Tally-Connector-Setup.msi' }
$installer = Join-Path $outputDirectory $installerName
$intermediate = Join-Path $outputDirectory ('wix-work-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $intermediate
$candidate = Join-Path $intermediate $installerName
& $Wix build (Join-Path $PSScriptRoot 'ConnectorInstaller.wxs') -arch x64 -d "Payload=$payload" -d "Version=$Version" -intermediatefolder $intermediate -o $candidate
if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $candidate -PathType Leaf)) { throw 'Windows installer build failed.' }
if (!$IsolatedProfile) {
    Confirm-InstallerIdentity $candidate ([version]$Version)
    Protect-ReleaseFile $candidate
}
Move-Item -LiteralPath $candidate -Destination $installer -Force
foreach ($artifact in @($installer) + $ownedBinaries.FullName) {
    Get-FileHash -LiteralPath $artifact -Algorithm SHA256
}
if ($SetupBundle) {
    $bundleName = 'XL-Apparals-Tally-Connector-Office-Setup.exe'
    $bundle = Join-Path $outputDirectory $bundleName
    $bundleIntermediate = Join-Path $outputDirectory ('bundle-work-' + [guid]::NewGuid().ToString('N'))
    $null = New-Item -ItemType Directory -Path $bundleIntermediate
    $bundleCandidate = Join-Path $bundleIntermediate $bundleName
    & $Wix build (Join-Path $PSScriptRoot 'ConnectorSetupBundle.wxs') -arch x64 `
        -ext WixToolset.BootstrapperApplications.wixext -d "Version=$Version" `
        -d "MsiPath=$installer" -intermediatefolder $bundleIntermediate -o $bundleCandidate
    if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $bundleCandidate -PathType Leaf)) {
        throw 'Windows setup bundle build failed.'
    }
    Protect-ReleaseFile $bundleCandidate
    Move-Item -LiteralPath $bundleCandidate -Destination $bundle -Force
    Get-FileHash -LiteralPath $bundle -Algorithm SHA256
}
