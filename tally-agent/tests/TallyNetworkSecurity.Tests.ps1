# Run directly in PowerShell. Extracts the pure planner without running the firewall helper.
$ErrorActionPreference = 'Stop'
$script = Join-Path $PSScriptRoot '../src/StockFlowTallyAgent.Desktop/TallyNetworkSecurity.ps1'
$errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($script, [ref]$null, [ref]$errors)
if ($errors) { throw ($errors | Out-String) }
$roleCheck = $ast.Find({
    param($node)
    $node -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and
        $node.Member.Extent.Text -eq 'IsInRole'
}, $true)
if (!$roleCheck -or $roleCheck.Arguments[0].Extent.Text -ne '[Security.Principal.WindowsBuiltInRole]::Administrator') {
    throw 'Firewall changes require the built-in administrator role on the current Windows token.'
}
Add-Type -AssemblyName System.Numerics
foreach ($name in 'ConvertTo-Number','ConvertTo-Address','Get-Range','Get-Plan','Read-Expiry','Normalize-Devices','Get-LiveDevices','Test-TrustedOverlap','Test-TrustedNetworkRelease') {
    $declaration = $ast.Find({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
    }, $false)
    if (!$declaration) { throw "Missing planner function $name" }
    . ([scriptblock]::Create($declaration.Extent.Text))
}

$local = Get-Plan 'Local' ''
if (($local.Block -join ',') -ne '0.0.0.1-126.255.255.255,128.0.0.0-223.255.255.255,::2-feff:ffff:ffff:ffff:ffff:ffff:ffff:ffff') {
    throw 'The local plan must cover non-loopback TCP sources in both families.'
}
if ($local.Allow.Count) { throw 'Local-only mode must not add remote allows.' }

$trusted = Get-Plan 'Trusted' '192.168.1.8/32,192.168.1.9,fd12:34::/64,fe80::ab'
if ($trusted.Allow.Count -ne 4 -or $trusted.Block -notcontains '192.168.1.10-223.255.255.255' -or
    $trusted.Block -notcontains 'fe80::ac-feff:ffff:ffff:ffff:ffff:ffff:ffff:ffff') {
    throw 'Trusted sources must be excluded from the explicit blocks.'
}

$overlap = Get-Plan 'Trusted' '192.168.1.0/24,192.168.1.8,fd12:34::/64,fd12:34::1'
if ($overlap.Block -notcontains '192.168.2.0-223.255.255.255' -or $overlap.Block -contains '192.168.1.9-223.255.255.255') {
    throw 'An address inside an approved range must not split that range.'
}

foreach ($invalid in '', '8.8.8.8', '192.168.0.0/16', '2001:db8::1', '0.0.0.0/0', '::ffff:192.168.1.8', '192.168.1.8;echo') {
    $rejected = $false
    try { $null = Get-Plan 'Trusted' $invalid } catch { $rejected = $true }
    if (!$rejected) { throw "Invalid trusted input was accepted: $invalid" }
}
'Tally network address plan checks passed.'

$now = [datetimeoffset]::UtcNow
$devices = @(Normalize-Devices @(
    [pscustomobject]@{ Name='Permanent IPv4'; Address='192.168.1.8'; ExpiresAt=$null }
    [pscustomobject]@{ Name='Temporary IPv6'; Address='fd12:34::5'; ExpiresAt=$now.AddMinutes(15).ToString('o') }
))
$remaining = @(Get-LiveDevices $devices $now.AddMinutes(15))
if (@(Get-LiveDevices $devices $now).Count -ne 2 -or
    $remaining.Count -ne 1 -or $remaining[0].Address -cne '192.168.1.8') {
    throw 'A permission must expire at its deadline without removing permanent devices.'
}
$rejected = $false
try { $null = Normalize-Devices @($devices[0],$devices[0]) } catch { $rejected = $true }
if (!$rejected) { throw 'Duplicate named device addresses must be rejected.' }
'Trusted device validation and expiry checks passed.'

$legacy = @('1.0.0.0-126.255.255.255','128.0.0.0-223.255.255.255')
if (!(Test-TrustedOverlap $legacy @('192.168.1.8/32')) -or
    (Test-TrustedOverlap $legacy @('fe80::ab/128')) -or
    !(Test-TrustedOverlap @('fe80::/64') @('fe80::ab/128')) -or
    !(Test-TrustedOverlap @('LocalSubnet') @('fe80::ab/128'))) {
    throw 'Explicit block conflicts must account for address family, range overlap and symbolic scopes.'
}
'Existing firewall rule overlap checks passed.'

$profile = [IO.Path]::GetTempFileName()
try {
    foreach ($unapproved in '{', '{"origin":"https://backendtest.xlapparals.in","testSigning":false}',
        '{"origin":"https://backendtest.xlapparals.in","testSigning":"true"}',
        '{"origin":"https://example.org","testSigning":true}') {
        [IO.File]::WriteAllText($profile, $unapproved)
        if (Test-TrustedNetworkRelease $profile) { throw 'An unapproved release enabled Trusted Network.' }
    }
    [IO.File]::WriteAllText($profile, '{"origin":"https://backendtest.xlapparals.in","testSigning":true}')
    if (!(Test-TrustedNetworkRelease $profile)) { throw 'The isolated test release lost its qualification path.' }
}
finally { [IO.File]::Delete($profile) }
if (Test-TrustedNetworkRelease $profile) { throw 'A missing release manifest enabled Trusted Network.' }
'Trusted Network release gate checks passed.'
