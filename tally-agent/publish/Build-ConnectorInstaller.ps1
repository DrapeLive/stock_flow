[CmdletBinding()]
param(
    [Parameter(Mandatory)][uri] $BackendOrigin,
    [Parameter(Mandatory)][string] $Output,
    [string] $Wix = 'wix',
    [ValidatePattern('^(\d{1,3}\.){2}\d{1,5}$')][string] $Version = '1.0.2',
    [ValidatePattern('^[A-Fa-f0-9]{64}$')][string] $IsolatedTlsPin,
    [switch] $IsolatedProfile
)

$ErrorActionPreference = 'Stop'
if (!$BackendOrigin.IsAbsoluteUri -or $BackendOrigin.Scheme -ne 'https' -or $BackendOrigin.AbsolutePath -ne '/' -or
    $BackendOrigin.UserInfo -or $BackendOrigin.Query -or $BackendOrigin.Fragment) {
    throw 'Choose the exact HTTPS connector backend.'
}
if (($IsolatedProfile -and (!$BackendOrigin.IsLoopback -or !$IsolatedTlsPin)) -or ($IsolatedTlsPin -and !$IsolatedProfile)) {
    throw 'An isolated installer requires an HTTPS localhost backend and a SHA-256 certificate pin.'
}
$origin = $BackendOrigin.GetLeftPart([UriPartial]::Authority)
$source = Join-Path (Split-Path $PSScriptRoot -Parent) 'src'
$outputDirectory = [IO.Path]::GetFullPath($Output)
$payload = Join-Path $outputDirectory ('payload-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $payload -Force
$scopeFlags = @("-p:StockFlowBackendOrigin=$origin")
if ($IsolatedProfile) {
    $scopeFlags += '-p:StockFlowIsolatedBackendProfile=true'
    if ($IsolatedTlsPin) { $scopeFlags += "-p:StockFlowIsolatedTlsSha256=$IsolatedTlsPin" }
}
$publish = @('-c','Release','-r','win-x64','--self-contained','true','-p:DebugType=None')
& dotnet publish (Join-Path $source 'StockFlowTallyAgent.Desktop/StockFlowTallyAgent.Desktop.csproj') @publish @scopeFlags -o $payload
if ($LASTEXITCODE -ne 0) { throw 'Windows connector publish failed.' }
$installer = Join-Path $outputDirectory 'XL-Apparals-Tally-Connector-Setup.msi'
$intermediate = Join-Path $outputDirectory 'wix-work'
& $Wix build (Join-Path $PSScriptRoot 'ConnectorInstaller.wxs') -arch x64 -d "Payload=$payload" -d "Version=$Version" -intermediatefolder $intermediate -o $installer
if ($LASTEXITCODE -ne 0) { throw 'Windows installer build failed.' }
