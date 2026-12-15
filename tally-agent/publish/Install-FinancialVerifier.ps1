#Requires -RunAsAdministrator
[CmdletBinding()]
param([ValidateSet('Install', 'Remove', 'CheckIdle')][string] $Mode = 'Install')

$ErrorActionPreference = 'Stop'
$taskName = 'StockFlow Tally Financial Verifier'
$administrators = [Security.Principal.SecurityIdentifier]::new('S-1-5-32-544')
$system = [Security.Principal.SecurityIdentifier]::new('S-1-5-18')
$task = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
if ((Get-Process -Name 'StockFlowTallyAgent.Desktop','tally-agent.TestTool' -ErrorAction SilentlyContinue) -or
    ($task -and $task.State -in 'Running','Queued')) {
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

$release = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'verifier-release.json') -Raw | ConvertFrom-Json
$origin = [uri] $release.origin
if (!$origin.IsAbsoluteUri -or $origin.Scheme -ne 'https' -or $origin.UserInfo -or $origin.AbsolutePath -ne '/' -or
    $origin.Query -or $origin.Fragment -or ($release.pin -and (!$origin.IsLoopback -or $release.pin -notmatch '^[a-fA-F0-9]{64}$')) -or
    $release.profile -notmatch '^StockFlowTallyAgent\\(profiles\\[A-F0-9]{64}\\)?agent\.db$') {
    throw 'The connector package does not contain a valid HTTPS deployment scope.'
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
New-ProtectedDirectory $root $true
$private = Join-Path $root 'authority'
New-ProtectedDirectory $private
$config = Join-Path $private 'verifier.json'
$key = Join-Path $private 'ed25519.pem'
$runner = Join-Path $private 'run-verifier.cmd'
$receipt = Join-Path $root 'public-key.txt'
$previousConfig = if (Test-Path -LiteralPath $config) {
    Assert-Protected $config
    [IO.File]::ReadAllBytes($config)
}
if ($previousConfig) {
    $previous = Get-Content -LiteralPath $config -Raw | ConvertFrom-Json
    if ($previous.Origin -ne $origin.GetLeftPart([UriPartial]::Authority) -or ($previous.Sid -and $previous.Sid -ne $sid.Value)) {
        throw 'The existing protected verifier uses another deployment or Windows account.'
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
if (Test-Path -LiteralPath $key) { Assert-Protected $key }
$verifier = Join-Path $PSScriptRoot 'verifier\tally-agent.TestTool.exe'
$systemDirectory = [Environment]::SystemDirectory
if (($private + $verifier + $systemDirectory) -match '["%!^&]') { throw 'Unsupported character in the installer directory.' }
$configBody = [ordered]@{
    Origin = $origin.GetLeftPart([UriPartial]::Authority)
    CertificateSha256 = $release.pin
    Profile = $release.profile
    Key = $key
    Sid = $sid.Value
}

$overrides = @('DOTNET_STARTUP_HOOKS', 'DOTNET_ADDITIONAL_DEPS', 'DOTNET_SHARED_STORE', 'DOTNET_ROOT',
    'DOTNET_ROOT_X64', 'DOTNET_HOST_PATH', 'DOTNET_DbgEnableMiniDump', 'DOTNET_DbgMiniDumpName',
    'COMPlus_DbgEnableMiniDump', 'COMPlus_DbgMiniDumpName', 'COMPlus_EnableDiagnostics', 'DOTNET_EnableDiagnostics',
    'COR_ENABLE_PROFILING', 'COR_PROFILER', 'COR_PROFILER_PATH', 'CORECLR_ENABLE_PROFILING', 'CORECLR_PROFILER',
    'CORECLR_PROFILER_PATH', 'CORECLR_PROFILER_PATH_32', 'CORECLR_PROFILER_PATH_64')
$lines = @('@echo off', 'setlocal DisableDelayedExpansion', ('set "PATH=' + $systemDirectory + '"'),
    ('set "TEMP=' + $private + '"'), ('set "TMP=' + $private + '"'), ('set "DOTNET_BUNDLE_EXTRACT_BASE_DIR=' + $private + '"'))
$lines += $overrides | ForEach-Object { 'set "' + $_ + '="' }
# The runner's mode comes only from Windows Installer or the protected task definition.
$lines += '"' + $verifier + '" %1 "' + $config + '"'
try {
    $configBody | ConvertTo-Json | Set-Content -LiteralPath $config -Encoding utf8
    $lines | Set-Content -LiteralPath $runner -Encoding ascii
    $publicKey = & (Join-Path $systemDirectory 'cmd.exe') /d /c $runner --provision-financial-verifier
    if ($LASTEXITCODE -ne 0 -or $publicKey -notmatch '^[a-f0-9]{64}$') {
        throw 'The protected financial verifier failed its signing health check.'
    }
    $publicKey | Set-Content -LiteralPath $receipt -Encoding ascii
    $receiptAcl = Get-Acl -LiteralPath $receipt
    $receiptAcl.SetAccessRule([Security.AccessControl.FileSystemAccessRule]::new($sid, 'Read', 'Allow'))
    Set-Acl -LiteralPath $receipt -AclObject $receiptAcl

    $scheduler = New-Object -ComObject 'Schedule.Service'
    $scheduler.Connect()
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
    $action.Arguments = '/d /s /c ""' + $runner + '" --live-financial-verifier"'
    $taskAcl = 'O:BAG:BAD:P(A;;GA;;;SY)(A;;GA;;;BA)(A;;GRGX;;;' + $sid.Value + ')'
    # CREATE_OR_UPDATE | DONT_ADD_PRINCIPAL_ACE keeps the enrolled account at explicit read/run access.
    $scheduler.GetFolder('\').RegisterTaskDefinition($taskName, $definition, 0x16, $sid.Value, $null, 3, $taskAcl) | Out-Null
}
catch {
    foreach ($pair in @(@($config, $previousConfig), @($runner, $previousRunner), @($receipt, $previousReceipt))) {
        if ($pair[1]) { [IO.File]::WriteAllBytes($pair[0], $pair[1]) }
        elseif (Test-Path -LiteralPath $pair[0]) { Remove-Item -LiteralPath $pair[0] }
    }
    throw
}
