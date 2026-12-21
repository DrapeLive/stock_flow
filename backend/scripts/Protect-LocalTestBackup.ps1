[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet('Protect', 'Verify', 'Restore')]
    [string] $Mode,

    [Parameter(Mandatory)]
    [string] $ProtectedFile,

    [string] $PlainFile,

    [ValidatePattern('^[a-fA-F0-9]{64}$')]
    [string] $ExpectedSha256
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Security

# DPAPI protects one blob at a time. Keep this workstation utility bounded.
$maxBackupBytes = 128MB
$scope = [Security.Cryptography.DataProtectionScope]::CurrentUser
$plain = $null

function Read-BoundedFile([string] $Path, [long] $Limit) {
    $resolved = (Resolve-Path -LiteralPath $Path).ProviderPath
    $stream = [IO.File]::OpenRead($resolved)
    try {
        if ($stream.Length -le 0 -or $stream.Length -gt $Limit) {
            throw 'The input is empty or exceeds the supported backup size.'
        }
        $reader = [IO.BinaryReader]::new($stream)
        $bytes = $reader.ReadBytes([int] $stream.Length)
        if ($bytes.Length -ne $stream.Length) { throw 'Incomplete backup read.' }
        return ,$bytes
    }
    finally { $stream.Dispose() }
}

function Write-NewFile([string] $Path, [byte[]] $Bytes) {
    $destination = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    $pending = Join-Path ([IO.Path]::GetDirectoryName($destination)) ([guid]::NewGuid().ToString('N') + '.pending')
    try {
        $stream = [IO.File]::Open($pending, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        try {
            $stream.Write($Bytes, 0, $Bytes.Length)
            $stream.Flush($true)
        }
        finally { $stream.Dispose() }
        [IO.File]::Move($pending, $destination)
    }
    finally {
        if ([IO.File]::Exists($pending)) { [IO.File]::Delete($pending) }
    }
}

try {
    if ($Mode -eq 'Protect') {
        if (!$PlainFile) { throw 'Protect requires a source backup.' }
        $plain = Read-BoundedFile $PlainFile $maxBackupBytes
    }
    else {
        if (!$ExpectedSha256) { throw 'Verify and Restore require the original backup SHA-256.' }
        $ciphertext = Read-BoundedFile $ProtectedFile ($maxBackupBytes + 1MB)
        $plain = [Security.Cryptography.ProtectedData]::Unprotect($ciphertext, $null, $scope)
    }

    $sha = [Security.Cryptography.SHA256]::Create()
    try { $digest = [BitConverter]::ToString($sha.ComputeHash($plain)).Replace('-', '') }
    finally { $sha.Dispose() }
    if ($ExpectedSha256 -and $digest -ne $ExpectedSha256) {
        throw 'The backup SHA-256 does not match the expected source.'
    }

    if ($Mode -eq 'Protect') {
        $ciphertext = [Security.Cryptography.ProtectedData]::Protect($plain, $null, $scope)
        Write-NewFile $ProtectedFile $ciphertext
    }
    if ($Mode -eq 'Restore') {
        if (!$PlainFile) { throw 'Restore requires a new destination in an approved protected directory.' }
        Write-NewFile $PlainFile $plain
    }
    [pscustomobject]@{ Mode = $Mode; SourceSha256 = $digest; PlainBytes = $plain.Length }
}
finally {
    if ($null -ne $plain) { [Array]::Clear($plain, 0, $plain.Length) }
}
