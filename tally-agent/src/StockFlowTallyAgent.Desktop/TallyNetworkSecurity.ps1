param(
    [ValidateSet('Inspect','Apply','Restore','Expire')][string] $Operation = 'Inspect',
    [ValidateRange(1,65535)][int] $Port = 9000,
    [ValidateSet('Local','Trusted','Administrator')][string] $Mode = 'Local',
    [string] $Trusted = '',
    [string] $DeviceData = ''
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\Modules\NetSecurity\NetSecurity.psd1')
Add-Type -AssemblyName System.Numerics
$owner = 'StockFlow Tally Network Security'
$prefix = "StockFlow-Tally-Network-v1-$Port"
$statePath = "HKLM:\SOFTWARE\StockFlow\TallyNetwork\$Port"
$taskName = "$prefix-expire"
$installedDirectory = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'XL Apparals Tally Connector'
$installedHelper = Join-Path $installedDirectory 'TallyNetworkSecurity.ps1'
$taskShell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$taskArguments = '-NoLogo -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "{0}" -Operation Expire -Port {1}' -f $installedHelper,$Port

function ConvertTo-Number([ipaddress] $Address) {
    $bytes = $Address.GetAddressBytes()
    [array]::Reverse($bytes)
    [Numerics.BigInteger]::new([byte[]]($bytes + 0))
}

function ConvertTo-Address([Numerics.BigInteger] $Value, [int] $Size) {
    $source = $Value.ToByteArray()
    $bytes = [byte[]]::new($Size)
    [array]::Copy($source, $bytes, [math]::Min($source.Length, $Size))
    [array]::Reverse($bytes)
    [ipaddress]::new($bytes).ToString()
}

function Get-Range([string] $Text) {
    if ($Text -notmatch '\A([0-9a-fA-F:.]+)(?:/(\d{1,3}))?\z') { throw 'Enter numeric IP addresses or CIDR ranges.' }
    $literal = $Matches[1]
    $length = $Matches[2]
    $address = [ipaddress]::Parse($literal)
    if ($address.IsIPv4MappedToIPv6 -or ($address.AddressFamily -eq 'InterNetwork' -and $address.ToString() -cne $literal)) {
        throw 'Use standard IPv4 or IPv6 notation.'
    }
    $size = $address.GetAddressBytes().Length
    $bits = $size * 8
    $mask = if ($length) { [int]$length } else { $bits }
    if ($mask -gt $bits) { throw 'The CIDR prefix is invalid.' }
    $width = [Numerics.BigInteger]::Pow(2, $bits - $mask)
    $value = ConvertTo-Number $address
    $first = $value - ($value % $width)
    [pscustomobject]@{ Size = $size; First = $first; Last = $first + $width - 1; Cidr = "$(ConvertTo-Address $first $size)/$mask" }
}

function Get-Plan([string] $Selected, [string] $Addresses) {
    $loopback = @(Get-Range '127.0.0.0/8'; Get-Range '::1/128')
    $private = @('10.0.0.0/8','172.16.0.0/12','192.168.0.0/16','169.254.0.0/16','fc00::/7','fe80::/10') |
        ForEach-Object { Get-Range $_ }
    $approved = @()
    if ($Selected -eq 'Trusted') {
        $tokens = @($Addresses -split '[,\s]+' | Where-Object { $_ })
        if ($tokens.Count -lt 1 -or $tokens.Count -gt 16) { throw 'Enter between one and sixteen trusted addresses or ranges.' }
        foreach ($token in $tokens) {
            $range = Get-Range $token
            $limit = [Numerics.BigInteger]::Pow(2, $(if ($range.Size -eq 4) { 8 } else { 64 }))
            if ($range.Last - $range.First -ge $limit -or !($private | Where-Object {
                $_.Size -eq $range.Size -and $_.First -le $range.First -and $_.Last -ge $range.Last
            })) { throw 'Use private or link-local IPv4 /24 or narrower, or IPv6 /64 or narrower.' }
            $approved += $range
        }
    }
    $blocked = foreach ($size in 4,16) {
        # Unspecified and multicast addresses cannot be TCP peer sources.
        $next = [Numerics.BigInteger]::One
        $last = if ($size -eq 4) { ConvertTo-Number ([ipaddress]'223.255.255.255') }
                else { ConvertTo-Number ([ipaddress]'feff:ffff:ffff:ffff:ffff:ffff:ffff:ffff') }
        foreach ($range in (($loopback + $approved) | Where-Object Size -eq $size | Sort-Object First,Last)) {
            if ($range.First -gt $next) {
                "$(ConvertTo-Address $next $size)-$(ConvertTo-Address ($range.First - 1) $size)"
            }
            if ($range.Last -ge $next) { $next = $range.Last + 1 }
        }
        if ($next -le $last) { "$(ConvertTo-Address $next $size)-$(ConvertTo-Address $last $size)" }
    }
    [pscustomobject]@{ Block = @($blocked); Allow = @($approved.Cidr | Sort-Object -Unique) }
}

function Read-Owned([string] $Suffix, [string] $Store) {
    $found = @(Get-NetFirewallRule -Name "$prefix-$Suffix" -PolicyStore $Store -ErrorAction SilentlyContinue)
    if ($found.Count -gt 1 -or ($found.Count -eq 1 -and $found[0].Group -cne $owner)) {
        throw 'A different firewall policy uses the StockFlow rule identifier.'
    }
    if ($found.Count -eq 1) { $found[0] }
}

function Set-Owned([string] $Suffix, [string] $Action, [string[]] $Addresses) {
    $rule = Read-Owned $Suffix 'PersistentStore'
    if (!$Addresses.Count) {
        if ($rule) { $rule | Remove-NetFirewallRule }
        return
    }
    $spec = @{
        Name="$prefix-$Suffix"; PolicyStore='PersistentStore'; Direction='Inbound'; Profile='Any'
        Protocol='TCP'; LocalPort=$Port; RemoteAddress=$Addresses; Action=$Action; Enabled='True'
        EdgeTraversalPolicy='Block'
    }
    if ($rule) { Set-NetFirewallRule @spec }
    else { New-NetFirewallRule @spec -Group $owner -DisplayName "$owner ($Port $Suffix)" | Out-Null }
}

function Get-State {
    $saved = Get-ItemProperty -LiteralPath $statePath -ErrorAction SilentlyContinue
    if ($saved.Current) { return ($saved.Current | ConvertFrom-Json) }
    [pscustomobject]@{ Mode='Administrator'; Trusted=''; Devices=@() }
}

function Test-TrustedNetworkRelease([string] $ReleaseFile) {
    try {
        $release = Get-Content -LiteralPath $ReleaseFile -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        return ($release.testSigning -is [bool] -and $release.testSigning -and
            $release.origin -ceq 'https://backendtest.xlapparals.in')
    } catch {
        return $false
    }
}

function Read-Expiry($Value) {
    if ($Value -is [datetime] -or $Value -is [datetimeoffset]) { return ([datetimeoffset]$Value).ToUniversalTime() }
    [datetimeoffset]::Parse([string]$Value, [Globalization.CultureInfo]::InvariantCulture).ToUniversalTime()
}

function Get-LiveDevices($Devices, [datetimeoffset] $Now = [datetimeoffset]::UtcNow) {
    foreach ($device in $Devices) {
        if (!$device.ExpiresAt -or (Read-Expiry $device.ExpiresAt) -gt $Now) { $device }
    }
}

function Normalize-Devices($Devices) {
    if (@($Devices).Count -gt 16) { throw 'A maximum of 16 trusted devices is supported per port.' }
    $seen = @{}
    foreach ($device in $Devices) {
        $label = ([string]$device.Name).Trim()
        if (!$label -or $label.Length -gt 80 -or $label -match '[\p{C}]') { throw 'Enter a valid device name of at most 80 characters.' }
        $range = Get-Range $device.Address
        $address = $range.Cidr
        if ($address -notmatch '/(32|128)$' -or $seen.ContainsKey($address)) { throw 'Each named device requires a unique IPv4 or IPv6 host address.' }
        $seen[$address] = $true
        $null = Get-Plan 'Trusted' $address
        $expires = if ($device.ExpiresAt) {
            $utc = Read-Expiry $device.ExpiresAt
            if ($utc -gt [datetimeoffset]::UtcNow.AddDays(30)) { throw 'Temporary permissions can last up to 30 days.' }
            $utc.ToString('o')
        } else { $null }
        [pscustomobject]@{ Name=$label; Address=$address.Split('/')[0]; ExpiresAt=$expires }
    }
}

function Read-ExpiryTask {
    Import-Module (Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\Modules\ScheduledTasks\ScheduledTasks.psd1')
    $task = Get-ScheduledTask -TaskPath '\' -TaskName $taskName -ErrorAction SilentlyContinue
    if ($task -and ($task.Description -ne $owner -or @($task.Actions).Count -ne 1 -or
        $task.Actions[0].Execute -ine $taskShell -or $task.Actions[0].Arguments -cne $taskArguments -or
        $task.Principal.UserId -notin 'SYSTEM','NT AUTHORITY\SYSTEM','S-1-5-18')) {
        throw 'An unrelated scheduled task uses the StockFlow expiry identifier.'
    }
    $task
}

function Register-ExpiryTask($Devices) {
    $null = Read-ExpiryTask
    $signature = Get-AuthenticodeSignature -LiteralPath $PSCommandPath
    if ($PSCommandPath -ine $installedHelper -or $signature.Status -ne 'Valid') {
        throw 'Temporary access requires the signed helper in the installed connector directory.'
    }
    $triggers = @(New-ScheduledTaskTrigger -AtStartup)
    foreach ($date in ($Devices | Where-Object ExpiresAt | Select-Object -ExpandProperty ExpiresAt -Unique)) {
        $triggers += New-ScheduledTaskTrigger -Once -At (Read-Expiry $date).LocalDateTime
    }
    $action = New-ScheduledTaskAction -Execute $taskShell -Argument $taskArguments
    $options = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -MultipleInstances IgnoreNew -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
    Register-ScheduledTask -TaskName $taskName -TaskPath '\' -Action $action -Trigger $triggers -Settings $options `
        -User 'SYSTEM' -RunLevel Highest -Description $owner -Force | Out-Null
    if ((Read-ExpiryTask).State -notin 'Ready','Running','Queued') { throw 'Windows did not enable the trusted access expiry task.' }
}

function Write-Audit([string] $Action, $Prior, $Target) {
    $saved = Get-ItemProperty -LiteralPath $statePath -ErrorAction SilentlyContinue
    $history = @()
    if ($saved.Audit) { $history = @((ConvertFrom-Json $saved.Audit).Entries) }
    $history += [pscustomobject]@{ At=[datetimeoffset]::UtcNow.ToString('o'); Action=$Action
        Actor=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        Prior=$Prior; Target=$Target }
    Set-ItemProperty -LiteralPath $statePath -Name Audit -Value (ConvertTo-Json -Compress -Depth 8 -InputObject @{
        Entries=@($history | Select-Object -Last 32)
    })
}

function Test-Owned([string] $Suffix, [string] $Action, [string[]] $Addresses) {
    $rule = Read-Owned $Suffix 'ActiveStore'
    if (!$Addresses.Count) { return !$rule }
    if (!$rule -or $rule.Enabled -ne 'True' -or $rule.Direction -ne 'Inbound' -or $rule.Action -ne $Action -or
        $rule.Profile -ne 'Any' -or $rule.EdgeTraversalPolicy -ne 'Block' -or $rule.PolicyStoreSourceType -ne 'Local') { return $false }
    $ports = $rule | Get-NetFirewallPortFilter
    $actual = $rule | Get-NetFirewallAddressFilter
    $app = $rule | Get-NetFirewallApplicationFilter
    $service = $rule | Get-NetFirewallServiceFilter
    $interface = $rule | Get-NetFirewallInterfaceFilter
    $interfaceType = $rule | Get-NetFirewallInterfaceTypeFilter
    $security = $rule | Get-NetFirewallSecurityFilter
    if ($ports.Protocol -notin 'TCP','6' -or ($ports.LocalPort -join ',') -ne "$Port" -or $ports.RemotePort -ne 'Any' -or
        $actual.LocalAddress -ne 'Any' -or $app.Program -ne 'Any' -or $service.Service -ne 'Any' -or
        $interface.InterfaceAlias -ne 'Any' -or $interfaceType.InterfaceType -ne 'Any' -or
        $security.Authentication -ne 'NotRequired') { return $false }
    $expected = @($Addresses | Sort-Object)
    $observed = @($actual.RemoteAddress | ForEach-Object {
        if ($_ -match '^([^/]+)-(.*)$') { "$([ipaddress]::Parse($Matches[1]))-$([ipaddress]::Parse($Matches[2]))" }
        else { (Get-Range $_).Cidr }
    } | Sort-Object)
    ($expected -join ',') -ieq ($observed -join ',')
}

function Get-PortRules {
    $rules = Get-NetFirewallRule -PolicyStore ActiveStore -Enabled True -Direction Inbound
    foreach ($filter in ($rules | Get-NetFirewallPortFilter)) {
        if ($filter.Protocol -notin 'Any','TCP','6') { continue }
        foreach ($value in $filter.LocalPort) {
            if ($value -eq 'Any' -or $value -eq "$Port" -or
                ($value -match '^(\d+)-(\d+)$' -and $Port -ge [int]$Matches[1] -and $Port -le [int]$Matches[2])) {
                $filter | Get-NetFirewallRule
                break
            }
        }
    }
}

function Test-TrustedOverlap([string[]] $RemoteAddresses, [string[]] $TrustedAddresses) {
    $trustedRanges = @($TrustedAddresses | ForEach-Object { Get-Range $_ })
    foreach ($scope in $RemoteAddresses) {
        try {
            if ($scope -match '^([0-9a-fA-F:.]+)-([0-9a-fA-F:.]+)$') {
                $first = Get-Range $Matches[1]
                $last = Get-Range $Matches[2]
                if ($first.Size -ne $last.Size -or $last.First -lt $first.First) { return $true }
                $range = [pscustomobject]@{ Size=$first.Size; First=$first.First; Last=$last.First }
            } else { $range = Get-Range $scope }
        } catch {
            # Any and symbolic scopes such as LocalSubnet can intersect the requested sources.
            return $true
        }
        if ($trustedRanges | Where-Object {
            $_.Size -eq $range.Size -and $_.First -le $range.Last -and $_.Last -ge $range.First
        }) { return $true }
    }
    return $false
}

function Get-Verification($State, [switch] $IgnoreGuard) {
    $profiles = @(Get-NetFirewallProfile -PolicyStore ActiveStore)
    $connections = @(Get-NetTCPConnection -ErrorAction Stop | Where-Object LocalPort -eq $Port)
    $listeners = @($connections | Where-Object State -eq 'Listen')
    $remoteSessions = @($connections | Where-Object {
        $_.State -eq 'Established' -and ![ipaddress]::IsLoopback([ipaddress]$_.RemoteAddress)
    }).Count
    $nonLocal = @($listeners | Where-Object { ![ipaddress]::IsLoopback([ipaddress]$_.LocalAddress) })
    $status = 'Unverified'
    $detail = 'Effective protection could not be proven. Review the listener and firewall policy.'
    if ($profiles.Count -ne 3 -or @($profiles | Where-Object Enabled -ne 'True').Count) {
        $status = 'Unsafe'
        $detail = 'One or more Windows Firewall profiles are disabled or unavailable.'
    } elseif (!$listeners.Count) {
        $detail = 'There is no TCP listener on the configured Tally port.'
    } elseif (!$IgnoreGuard -and (Read-Owned 'transition' 'ActiveStore')) {
        $status = 'Unsafe'
        $detail = 'A firewall change was interrupted. Apply or restore the configuration to finish recovery.'
    } elseif ($State.Mode -eq 'Trusted' -and !$trustedNetworkAvailable) {
        $status = 'Unsafe'
        $detail = 'Trusted Network is restricted to the StockFlow test connector. Apply Local only to remove test grants.'
    } elseif ($State.Devices.ExpiresAt -and (@(Get-LiveDevices $State.Devices).Count -ne @($State.Devices).Count -or
        (Read-ExpiryTask).State -notin 'Ready','Running','Queued')) {
        $status = 'Unsafe'
        $detail = 'Temporary access expired or its Windows expiry task is unavailable. Reapply trusted access to finish remediation.'
    } elseif ($State.Mode -eq 'Administrator') {
        if (!$nonLocal.Count) { $status = 'Verified'; $detail = 'The port listens only on loopback.' }
        else { $detail = 'A non-loopback listener needs independent verification by the network administrator.' }
    } elseif (@($profiles | Where-Object AllowLocalFirewallRules -eq 'False').Count) {
        $status = 'Unsafe'
        $detail = 'Group Policy suppresses local firewall rules. Ask your administrator to manage access.'
    } elseif ($State.Mode -eq 'Trusted' -and @($profiles | Where-Object AllowInboundRules -eq 'False').Count) {
        $detail = 'A Windows Firewall profile ignores inbound exceptions. Review enterprise policy before enabling remote integrations.'
    } else {
        $plan = Get-Plan $State.Mode $State.Trusted
        if (!(Test-Owned 'block' 'Block' $plan.Block) -or !(Test-Owned 'allow' 'Allow' $plan.Allow)) {
            $status = 'Unsafe'
            $detail = 'The expected StockFlow rules are missing or overridden in effective policy.'
        } else {
            $conflicts = @(Get-PortRules | Where-Object {
                $_.Name -notin "$prefix-block","$prefix-allow","$prefix-transition" -and
                (($_.Action -eq 'Block' -and $State.Mode -eq 'Trusted' -and
                         (Test-TrustedOverlap ($_ | Get-NetFirewallAddressFilter).RemoteAddress $plan.Allow)) -or
                 (($_ | Get-NetFirewallSecurityFilter).OverrideBlockRules -eq 'True'))
            })
            if ($conflicts.Count) { $detail = "Review $($conflicts.Count) existing block or authenticated bypass rules that may match this port." }
            else { $status = 'Verified'; $detail = 'Effective Windows rules match the selected source restrictions.' }
        }
    }
    $ipv4 = @($nonLocal | Where-Object LocalAddress -notlike '*:*').Count -gt 0
    $ipv6 = @($nonLocal | Where-Object LocalAddress -like '*:*').Count -gt 0
    $saved = Get-ItemProperty -LiteralPath $statePath -ErrorAction SilentlyContinue
    $audit = @(if ($saved.Audit) { (ConvertFrom-Json $saved.Audit).Entries | Select-Object -Last 8 })
    [pscustomobject]@{ Status=$status; Mode=$State.Mode; Trusted=$State.Trusted; Detail=$detail; Port=$Port
        Devices=@($State.Devices | Where-Object { $_ }); Audit=$audit
        Configured=[bool](Get-ItemProperty -LiteralPath $statePath -Name Current -ErrorAction SilentlyContinue)
        RemoteSessions=$remoteSessions
        IPv4Status=$(if (!$ipv4 -and $listeners.Count) { 'No remote listener observed' } else { $status })
        IPv6Status=$(if (!$ipv6 -and $listeners.Count) { 'No remote listener observed' } else { $status })
        VerifiedAt=[datetime]::UtcNow.ToString('o') }
}

$trustedNetworkAvailable = $PSCommandPath -ieq $installedHelper -and
    (Test-TrustedNetworkRelease (Join-Path $installedDirectory 'verifier-release.json'))
$current = Get-State
if ($Operation -eq 'Inspect') {
    Get-Verification $current | ConvertTo-Json -Compress -Depth 8
    exit
}

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
if (!([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Windows administrator approval is required.'
}
$mutex = [Threading.Mutex]::new($false, "Global\$prefix")
$entered = $false
try {
    try { $entered = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $entered = $true }
    if (!$entered) { throw 'Another firewall change is in progress.' }
    $current = Get-State
    $state = Get-ItemProperty -LiteralPath $statePath -ErrorAction SilentlyContinue
    $target = if ($Operation -eq 'Expire') {
        if ($current.Mode -ne 'Trusted' -or !$current.Devices.ExpiresAt) { return }
        $remaining = @(if ($trustedNetworkAvailable) { Get-LiveDevices $current.Devices })
        if ($remaining.Count -eq @($current.Devices).Count) { return }
        [pscustomobject]@{ Mode=$(if ($remaining.Count) {'Trusted'} else {'Local'}); Trusted=''; Devices=$remaining }
    } elseif ($Operation -eq 'Restore') {
        if (!$state.Previous) { throw 'No previous StockFlow configuration is saved.' }
        $state.Previous | ConvertFrom-Json
    } else {
        $devices = @(if ($Mode -eq 'Trusted' -and $DeviceData) {
            if ($DeviceData.Length -gt 16000) { throw 'The trusted device list is too large.' }
            $decoded = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($DeviceData)) | ConvertFrom-Json
            $decoded.Devices | Where-Object { $_ }
        })
        [pscustomobject]@{ Mode=$Mode; Trusted=$Trusted; Devices=$devices }
    }
    if ($target.Mode -eq 'Trusted' -and !$trustedNetworkAvailable) {
        throw 'Trusted Network is restricted to the StockFlow test connector.'
    }
    if (!$target.PSObject.Properties['Devices']) { $target | Add-Member -NotePropertyName Devices -NotePropertyValue @() }
    if ($target.Mode -eq 'Trusted' -and @($target.Devices | Where-Object { $_ }).Count) {
        $target.Devices = @(Get-LiveDevices @(Normalize-Devices $target.Devices))
        if (!$target.Devices.Count) { $target.Mode = 'Local' }
        $target.Trusted = ($target.Devices | ForEach-Object { $_.Address }) -join ','
    }
    $targetPlan = Get-Plan $target.Mode $target.Trusted
    $currentPlan = Get-Plan $current.Mode $current.Trusted
    $target.Trusted = $targetPlan.Allow -join ','
    $guard = (Get-Plan 'Local' '').Block
    $previousJson = $current | ConvertTo-Json -Compress -Depth 6
    $targetJson = $target | ConvertTo-Json -Compress -Depth 6
    if ($state.Current -and $previousJson -ceq $targetJson -and (Get-Verification $current).Status -eq 'Verified') { return }

    if ($target.Mode -eq 'Administrator' -and !(Read-Owned 'allow' 'PersistentStore') -and
        !(Read-Owned 'block' 'PersistentStore') -and !(Read-Owned 'transition' 'PersistentStore')) {
        if (!(Test-Path -LiteralPath $statePath)) { New-Item -Path $statePath -Force | Out-Null }
        if (!$state.Previous) { Set-ItemProperty -LiteralPath $statePath -Name Previous -Value $previousJson }
        Set-ItemProperty -LiteralPath $statePath -Name Current -Value $targetJson
        Write-Audit $Operation $current $target
        return
    }

    # Keep the old restrictions until a verified guard has blocked remote traffic.
    if (@(Get-NetFirewallProfile -PolicyStore ActiveStore | Where-Object {
        $_.Enabled -ne 'True' -or $_.AllowLocalFirewallRules -eq 'False'
    }).Count) { throw 'Windows Firewall profiles or Group Policy prevent a safe transition.' }
    if (!(Test-Path -LiteralPath $statePath)) { New-Item -Path $statePath -Force | Out-Null }
    if (!$state.Previous) { Set-ItemProperty -LiteralPath $statePath -Name Previous -Value $previousJson }
    Set-Owned 'transition' 'Block' $guard
    if (!(Test-Owned 'transition' 'Block' $guard)) { throw 'The transition block did not become effective.' }
    try {
        if ($target.Devices.ExpiresAt -and $Operation -ne 'Expire') { Register-ExpiryTask $target.Devices }
        if ($target.Mode -eq 'Administrator') {
            Set-Owned 'allow' 'Allow' @()
            Set-Owned 'block' 'Block' @()
        } else {
            Set-Owned 'block' 'Block' $targetPlan.Block
            Set-Owned 'allow' 'Allow' $targetPlan.Allow
            if ((Get-Verification $target -IgnoreGuard).Status -ne 'Verified') {
                throw 'Effective firewall verification failed. Review the device and policy conflicts.'
            }
        }
        if ($previousJson -cne $targetJson -and $Operation -ne 'Expire') {
            Set-ItemProperty -LiteralPath $statePath -Name Previous -Value $previousJson
        }
        Set-ItemProperty -LiteralPath $statePath -Name Current -Value $targetJson
        Write-Audit $Operation $current $target
    } catch {
        if ($Operation -eq 'Expire') { throw }
        if ($current.Mode -eq 'Administrator') {
            Set-Owned 'allow' 'Allow' @()
            Set-Owned 'block' 'Block' @()
        } else {
            Set-Owned 'block' 'Block' $currentPlan.Block
            Set-Owned 'allow' 'Allow' $currentPlan.Allow
        }
        throw
    }
    Set-Owned 'transition' 'Block' @()
    if (!$target.Devices.ExpiresAt -and $current.Devices.ExpiresAt) {
        $ownedTask = Read-ExpiryTask
        if ($ownedTask) { $ownedTask | Unregister-ScheduledTask -Confirm:$false }
    }
} finally {
    if ($entered) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
}
