#Requires -RunAsAdministrator
[CmdletBinding()]
param(
    [ValidateSet('Install', 'Remove', 'CheckIdle', 'Inspect', 'ChangeBackend')][string] $Mode = 'Install',
    [string] $BackendOrigin,
    [string] $ExpectedOrigin
)

$ErrorActionPreference = 'Stop'
$taskName = 'StockFlow Tally Financial Verifier'
$administrators = [Security.Principal.SecurityIdentifier]::new('S-1-5-32-544')
$system = [Security.Principal.SecurityIdentifier]::new('S-1-5-18')
$task = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
if ($Mode -ne 'Inspect' -and ((Get-Process -Name 'StockFlowTallyAgent.Desktop','tally-agent.TestTool' -ErrorAction SilentlyContinue) -or
    ($task -and $task.State -in 'Running','Queued'))) {
    throw 'Finish synchronization and exit XL Apparals Tally Connector before installing, repairing or removing it.'
}
if ($Mode -eq 'CheckIdle') { return }
if ($Mode -eq 'Remove') {
    if ($task) { Unregister-ScheduledTask -TaskName $taskName -Confirm:$false }
    return
}

# Windows Installer runs this action as SYSTEM. Tally XML access must use its interactive Windows owner.
$provider = (Get-CimInstance -ClassName Win32_ComputerSystem).UserName
if (!$provider) { throw 'Sign in to Windows with the account that runs Tally, then run Connector Setup.' }
$sid = ([Security.Principal.NTAccount]::new($provider)).Translate([Security.Principal.SecurityIdentifier])
if ($task) {
    $savedPrincipal = $task.Principal.UserId
    $savedSid = if ($savedPrincipal.StartsWith('S-1-')) { $savedPrincipal } else {
        ([Security.Principal.NTAccount]::new($savedPrincipal)).Translate([Security.Principal.SecurityIdentifier]).Value
    }
    if ($savedSid -ne $sid.Value) { throw 'Use the original Windows account to upgrade the protected connector.' }
}

function Get-HttpsOrigin([string] $Value) {
    $uri = $null
    if (!$Value -or $Value -notmatch '^https://[^/?#@\\\s]+/?$' -or
        ![uri]::TryCreate($Value, [UriKind]::Absolute, [ref]$uri) -or $uri.Scheme -ne 'https') {
        throw 'Use the exact HTTPS backend origin.'
    }
    $uri.GetLeftPart([UriPartial]::Authority)
}

function Get-OriginKey([string] $Value) {
    $hash = [Security.Cryptography.SHA256]::Create()
    try { [BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($Value))).Replace('-', '') }
    finally { $hash.Dispose() }
}

function Invoke-StagedVerifier([string] $Runner, [string] $Action, [string] $Authority) {
    $command = Join-Path ([Environment]::SystemDirectory) 'cmd.exe'
    $arguments = '/d /s /c ""{0}" {1} "{2}""' -f $Runner, $Action, $Authority
    $start = [Diagnostics.ProcessStartInfo]::new($command, $arguments)
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardOutput = $true
    $process = [Diagnostics.Process]::Start($start)
    try {
        $output = $process.StandardOutput.ReadToEnd().Trim()
        $process.WaitForExit()
        if ($process.ExitCode -ne 0) { throw 'The protected verifier rejected this operation.' }
        $output
    }
    finally { $process.Dispose() }
}

function Assert-Protected([string] $Path) {
    $item = Get-Item -LiteralPath $Path
    if ($item.Attributes.HasFlag([IO.FileAttributes]::ReparsePoint)) { throw 'Protected connector files cannot be redirected.' }
    $acl = Get-Acl -LiteralPath $Path
    if ($acl.GetOwner([Security.Principal.SecurityIdentifier]) -notin @($system, $administrators)) {
        throw 'Protected connector files must belong to Windows administrators.'
    }
    $write = [Security.AccessControl.FileSystemRights]'Write, Delete, DeleteSubdirectoriesAndFiles, ChangePermissions, TakeOwnership'
    $access = $acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])
    if ($access.Where({ $_.AccessControlType -eq 'Allow' -and $_.IdentityReference -notin @($system, $administrators) -and
                    ($_.FileSystemRights -band $write) })) {
        throw 'Protected connector files allow changes by a standard Windows account.'
    }
}

function New-ProtectedDirectory([string] $Path, [bool] $Readable = $false) {
    if (!(Test-Path -LiteralPath $Path)) {
        $acl = [Security.AccessControl.DirectorySecurity]::new()
        $acl.SetOwner($administrators)
        $acl.SetAccessRuleProtection($true, $false)
        $inherit = [Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'
        foreach ($principal in @($system, $administrators)) {
            $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($principal, 'FullControl', $inherit, 'None', 'Allow'))
        }
        if ($Readable) {
            $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($sid, 'ReadAndExecute', 'None', 'None', 'Allow'))
        }
        [IO.Directory]::CreateDirectory($Path, $acl) | Out-Null
    }
    Assert-Protected $Path
}

$root = Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'StockFlowTallyFinancialVerifier'
if ($Mode -eq 'Inspect') {
    $private = Join-Path $root 'authority'
    $config = Join-Path $private 'verifier.json'
    foreach ($path in @($root, $private, $config)) { Assert-Protected $path }
    Get-Content -LiteralPath $config -Raw | ConvertFrom-Json | Select-Object Origin, Profile
    return
}
$release = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'verifier-release.json') -Raw | ConvertFrom-Json
$origin = [uri] (Get-HttpsOrigin $release.origin)
if ($release.testSigning -eq $true -and
    ($origin.GetLeftPart([UriPartial]::Authority) -ne 'https://backendtest.xlapparals.in' -or $release.pin -or
        ($Mode -eq 'ChangeBackend' -and (Get-HttpsOrigin $BackendOrigin) -ne $origin.GetLeftPart([UriPartial]::Authority)))) {
    throw 'The test-signed verifier can only bind to the permanent StockFlow test backend.'
}
if (($release.pin -and (!$origin.IsLoopback -or $release.pin -notmatch '^[a-fA-F0-9]{64}$')) -or
    $release.profile -notmatch '^StockFlowTallyAgent\\(profiles\\[A-F0-9]{64}\\)?agent\.db$') {
    throw 'The connector package does not contain a valid HTTPS deployment scope.'
}
New-ProtectedDirectory $root $true
$private = Join-Path $root 'authority'
New-ProtectedDirectory $private
$config = Join-Path $private 'verifier.json'
$key = Join-Path $private 'ed25519.pem'
$runner = Join-Path $private 'run-verifier.cmd'
$receipt = Join-Path $root 'public-key.txt'
$systemDirectory = [Environment]::SystemDirectory
$taskArguments = '/d /s /c ""' + $runner + '" --live-financial-verifier"'
$lockPath = Join-Path $private 'setup.lock'
if (Test-Path -LiteralPath $lockPath) { Assert-Protected $lockPath }
$setupLock = [IO.File]::Open($lockPath, 'OpenOrCreate', 'ReadWrite', 'None')
try {
    $previousConfig = if (Test-Path -LiteralPath $config) {
        Assert-Protected $config
        [IO.File]::ReadAllBytes($config)
    }
    $previous = $null
    if ($previousConfig) {
        $previous = Get-Content -LiteralPath $config -Raw | ConvertFrom-Json
        if ($previous.Sid -and $previous.Sid -ne $sid.Value) { throw 'Use the original protected verifier Windows account.' }
        if ($release.testSigning -eq $true -and $Mode -eq 'Install' -and
            (Get-HttpsOrigin $previous.Origin) -ne $origin.GetLeftPart([UriPartial]::Authority)) {
            throw 'Use ChangeBackend to preserve the existing verifier authority while moving to the test backend.'
        }
    }
    $previousRunner = if (Test-Path -LiteralPath $runner) {
        Assert-Protected $runner
        [IO.File]::ReadAllBytes($runner)
    }
    $previousReceipt = if (Test-Path -LiteralPath $receipt) {
        Assert-Protected $receipt
        [IO.File]::ReadAllBytes($receipt)
    }
    $verifier = Join-Path $PSScriptRoot 'verifier\tally-agent.TestTool.exe'
    if (($private + $verifier + $systemDirectory) -match '["%!^&]') { throw 'Unsupported character in the installer directory.' }
    $configBody = [ordered]@{
        Origin = $origin.GetLeftPart([UriPartial]::Authority)
        CertificateSha256 = $release.pin
        Profile = $release.profile
        Key = $key
        Sid = $sid.Value
    }

    $candidate = $null
    $temporaryRunner = $null
    $registered = $null
    $resumeExisting = $false
    $replacing = $false
    if ($Mode -eq 'ChangeBackend') {
        $target = Get-HttpsOrigin $BackendOrigin
        $expected = Get-HttpsOrigin $ExpectedOrigin
        if (([Security.Principal.WindowsIdentity]::GetCurrent()).User.Value -ne $sid.Value -or
            !$task -or !$previous -or $previous.Sid -ne $sid.Value -or (Get-HttpsOrigin $previous.Origin) -ne $expected) {
            throw 'Confirm the current protected verifier origin and use its original elevated Windows account.'
        }
        if (@($task.Actions).Count -ne 1 -or $task.Actions[0].Execute -ne (Join-Path $systemDirectory 'cmd.exe') -or
            $task.Actions[0].Arguments -ne $taskArguments -or $task.Actions[0].WorkingDirectory -ne $private -or
            $task.Principal.LogonType -ne 'Interactive' -or $task.Principal.RunLevel -ne 'Highest') {
            throw 'The existing verifier task does not match its installed protected runner.'
        }
        $profileRoot = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'StockFlowTallyAgent'
        $archive = Join-Path $private 'backends'
        New-ProtectedDirectory $archive
        $targetKey = Get-OriginKey $target
        $saved = Join-Path $archive "$targetKey.json"
        $relative = if ($target -eq $configBody.Origin) { $configBody.Profile } else {
            "StockFlowTallyAgent\backends\$targetKey\agent.db"
        }
        $legacy = "StockFlowTallyAgent\profiles\$targetKey\agent.db"
        if (!(Test-Path -LiteralPath (Join-Path (Split-Path $profileRoot) $relative) -PathType Leaf) -and
            (Test-Path -LiteralPath (Join-Path (Split-Path $profileRoot) $legacy) -PathType Leaf)) { $relative = $legacy }
        if ($target -eq $expected) {
            # An interrupted change may already have committed its authority file.
            $configBody = $previous
        } elseif (Test-Path -LiteralPath $saved) {
            Assert-Protected $saved
            $configBody = Get-Content -LiteralPath $saved -Raw | ConvertFrom-Json
            if ($configBody.Origin -ne $target -or $configBody.Sid -ne $sid.Value -or $configBody.Profile -ne $relative) {
                throw 'The saved authority does not match the destination enrollment profile.'
            }
        } else {
            $targetDirectory = Join-Path $archive $targetKey
            New-ProtectedDirectory $targetDirectory
            $configBody = [ordered]@{
                Origin = $target
                CertificateSha256 = if ($target -eq $configBody.Origin) { $configBody.CertificateSha256 } else { $null }
                Profile = $relative
                Key = Join-Path $targetDirectory 'ed25519.pem'
                Sid = $sid.Value
            }
        }
        $pattern = '^StockFlowTallyAgent\\((profiles|backends)\\' + $targetKey + '\\)?agent\.db$'
        if ($configBody.Profile -notmatch $pattern -or ($target -ne $expected -and $configBody.Profile -eq $previous.Profile)) {
            throw 'Sign in and enroll the selected backend in its own connector profile before switching the verifier.'
        }
        $candidate = Join-Path $private ('candidate-' + [guid]::NewGuid().ToString('N') + '.json')
    } elseif ($previous) {
        # Repair the selected protected authority, even if the installer default is another backend.
        $configBody = $previous
    }
    if (Test-Path -LiteralPath $configBody.Key) { Assert-Protected $configBody.Key }

    $overrides = @('DOTNET_STARTUP_HOOKS', 'DOTNET_ADDITIONAL_DEPS', 'DOTNET_SHARED_STORE', 'DOTNET_ROOT',
        'DOTNET_ROOT_X64', 'DOTNET_HOST_PATH', 'DOTNET_DbgEnableMiniDump', 'DOTNET_DbgMiniDumpName',
        'COMPlus_DbgEnableMiniDump', 'COMPlus_DbgMiniDumpName', 'COMPlus_EnableDiagnostics', 'DOTNET_EnableDiagnostics',
        'COR_ENABLE_PROFILING', 'COR_PROFILER', 'COR_PROFILER_PATH', 'CORECLR_ENABLE_PROFILING', 'CORECLR_PROFILER',
        'CORECLR_PROFILER_PATH', 'CORECLR_PROFILER_PATH_32', 'CORECLR_PROFILER_PATH_64')
    $lines = @('@echo off', 'setlocal DisableDelayedExpansion', ('set "PATH=' + $systemDirectory + '"'),
        ('set "TEMP=' + $private + '"'), ('set "TMP=' + $private + '"'), ('set "DOTNET_BUNDLE_EXTRACT_BASE_DIR=' + $private + '"'))
    $lines += $overrides | ForEach-Object { 'set "' + $_ + '="' }
    # The runner's mode comes only from Windows Installer or the protected task definition.
    $lines += '"' + $verifier + '" %1 "%~2"'
    try {
        $scheduler = New-Object -ComObject 'Schedule.Service'
        $scheduler.Connect()
        $folder = $scheduler.GetFolder('\')
        if ($task) {
            $registered = $folder.GetTask($taskName)
            $resumeExisting = $registered.Enabled
            $registered.Enabled = $false
            if ($registered.State -ne 1 -or (Get-Process -Name 'StockFlowTallyAgent.Desktop','tally-agent.TestTool' -ErrorAction SilentlyContinue)) {
                throw 'Finish active connector and verifier work before changing the protected binding.'
            }
        }
        $temporaryRunner = Join-Path $private ('setup-' + [guid]::NewGuid().ToString('N') + '.cmd')
        $lines | Set-Content -LiteralPath $temporaryRunner -Encoding ascii
        if (!$candidate) { $candidate = Join-Path $private ('candidate-' + [guid]::NewGuid().ToString('N') + '.json') }
        $configBody | ConvertTo-Json | Set-Content -LiteralPath $candidate -Encoding utf8
        if ($Mode -eq 'ChangeBackend') {
            if ($target -ne $expected) {
                try { $null = Invoke-StagedVerifier $temporaryRunner '--check-financial-verifier-drain' $config }
                catch { throw 'Verify the original enrollment and establish positive fleet drain before switching.' }
            }
            try { $null = Invoke-StagedVerifier $temporaryRunner '--check-financial-verifier-destination' $candidate }
            catch { throw 'The destination enrollment, TLS, journal or Tally company could not be verified.' }
        }
        $publicKey = Invoke-StagedVerifier $temporaryRunner '--provision-financial-verifier' $candidate
        if ($publicKey -notmatch '^[a-f0-9]{64}$') {
            throw 'The protected financial verifier failed its signing health check.'
        }
        if ($Mode -eq 'ChangeBackend' -and $target -ne $expected) {
            $archived = Join-Path $archive ((Get-OriginKey $expected) + '.json')
            if (Test-Path -LiteralPath $archived) { Assert-Protected $archived }
            [IO.File]::WriteAllBytes($archived, $previousConfig)
        }
        $replacing = $true
        $runnerLine = '"' + $verifier + '" %1 "' + $config + '"'
        $lines[-1] = $runnerLine
        $lines | Set-Content -LiteralPath $runner -Encoding ascii
        $publicKey | Set-Content -LiteralPath $receipt -Encoding ascii
        $receiptAcl = Get-Acl -LiteralPath $receipt
        $receiptAcl.SetAccessRule([Security.AccessControl.FileSystemAccessRule]::new($sid, 'Read', 'Allow'))
        Set-Acl -LiteralPath $receipt -AclObject $receiptAcl

        if ($previousConfig) { [IO.File]::Replace($candidate, $config, [NullString]::Value) }
        else { [IO.File]::Move($candidate, $config) }
        if ($Mode -eq 'ChangeBackend') {
            $registered.Enabled = $true
            [pscustomobject] $configBody | Select-Object Origin, Profile
            return
        }
        $definition = $scheduler.NewTask(0)
        $definition.Principal.UserId = $sid.Value
        $definition.Principal.LogonType = 3
        $definition.Principal.RunLevel = 1
        $definition.Settings.AllowDemandStart = $true
        $definition.Settings.MultipleInstances = 2
        $definition.Settings.ExecutionTimeLimit = 'PT4M'
        $definition.Settings.DisallowStartIfOnBatteries = $false
        $definition.Settings.StopIfGoingOnBatteries = $false
        $action = $definition.Actions.Create(0)
        $action.Path = Join-Path $systemDirectory 'cmd.exe'
        $action.WorkingDirectory = $private
        $action.Arguments = $taskArguments
        $taskAcl = 'O:BAG:BAD:P(A;;GA;;;SY)(A;;GA;;;BA)(A;;GRGX;;;' + $sid.Value + ')'
        # CREATE_OR_UPDATE | DONT_ADD_PRINCIPAL_ACE keeps the enrolled account at explicit read/run access.
        $scheduler.GetFolder('\').RegisterTaskDefinition($taskName, $definition, 0x16, $sid.Value, $null, 3, $taskAcl) | Out-Null
    }
    catch {
        if ($replacing) {
            foreach ($pair in @(@($config, $previousConfig), @($runner, $previousRunner), @($receipt, $previousReceipt))) {
                if ($pair[1]) { [IO.File]::WriteAllBytes($pair[0], $pair[1]) }
                elseif (Test-Path -LiteralPath $pair[0]) { Remove-Item -LiteralPath $pair[0] }
            }
        }
        if ($registered -and $resumeExisting) { $registered.Enabled = $true }
        throw
    }
    finally {
        foreach ($temporary in @($candidate, $temporaryRunner)) {
            if ($temporary -and (Test-Path -LiteralPath $temporary)) { Remove-Item -LiteralPath $temporary }
        }
    }
}
finally { $setupLock.Dispose() }
