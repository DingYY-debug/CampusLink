#requires -Version 5.1
[CmdletBinding()]
param(
    [ValidateSet('Scan','Init','Ahjzu','Check','Once','Run','Install','Uninstall','Status','Validate')]
    [string]$Command = 'Check',
    [string]$Config,
    [string]$ClientPath,
    [string]$PortalUrl,
    [string]$DialEntry,
    [switch]$SaveLogin,
    [switch]$AutoJoin
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'CampusLink.Core.ps1')
. (Join-Path $PSScriptRoot 'CampusLink.Account.ps1')
$taskName = 'CampusLink-' + [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$logDir = Join-Path $env:LOCALAPPDATA 'CampusLink'
$logPath = Join-Path $logDir 'status.log'
if (!$Config) { $Config = Join-Path $PSScriptRoot 'profiles.local.json' }
$Config = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Config)

function Write-LinkStatus([string]$Status) {
    $line = '{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $Status
    Write-Output $line
    if ($Command -ne 'Run') { return }
    [void][IO.Directory]::CreateDirectory($logDir)
    if ([IO.File]::Exists($logPath) -and (Get-Item -LiteralPath $logPath).Length -ge 1MB) {
        Move-Item -LiteralPath $logPath -Destination "$logPath.1" -Force
    }
    Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8
}

function Read-LinkConfig {
    if (![IO.File]::Exists($Config)) { throw 'Run Init or create profiles.local.json first.' }
    try { $settings = [IO.File]::ReadAllText($Config) | ConvertFrom-Json -ErrorAction Stop }
    catch { throw 'Cannot read the UTF-8 JSON configuration.' }
    Assert-Settings $settings
    foreach ($p in $settings.profiles) {
        if ($p.mode -eq 'client' -and ![IO.File]::Exists($p.clientPath)) { throw 'Configured client not found.' }
        if ($p.mode -eq 'account') {
            [void](Get-AccountClient $p)
            if (![IO.File]::Exists((Join-Path (Get-CampusVaultPath $p.accountId) 'account.dpapi'))) {
                throw 'Protected account missing on this computer.'
            }
        }
    }
    return $settings
}

function Initialize-LinkConfig {
    if ([IO.File]::Exists($Config)) { throw 'Configuration already exists. Choose another local -Config path.' }
    if ($SaveLogin -and !$ClientPath -and !$DialEntry) { throw 'Use -SaveLogin with -ClientPath or -DialEntry.' }
    if (@($ClientPath,$PortalUrl,$DialEntry | Where-Object { $_ }).Count -gt 1) { throw 'Choose one login method.' }
    if ($Command -eq 'Ahjzu' -and ($ClientPath -or $PortalUrl)) { throw 'Use Init for custom clients and pages.' }
    if ($Command -eq 'Init' -or $DialEntry -or $AutoJoin) { $link = Get-LinkSnapshot }
    $profile = [ordered]@{ name='Campus'; mode='monitor' }
    if ($DialEntry) {
        if ($link.Kind -notin 'carrier','ethernet' -or $AutoJoin) { throw 'Connect only the physical dorm Ethernet adapter.' }
        $profile.mode = 'pppoe'
        $profile.adapterId = $link.AdapterId
        $profile.entry = $DialEntry
    } elseif ($Command -eq 'Init') {
        switch ($link.Kind) {
            'wifi' { $profile.ssid = $link.Ssid; $profile.autoJoin = $AutoJoin.IsPresent }
            'ethernet' {
                if ($AutoJoin) { throw 'AutoJoin requires a Wi-Fi connection.' }
                $profile.network = $link.Network
                $profile.gateway = $link.Gateway
            }
            default { throw 'Connect to one campus network first, then run Scan.' }
        }
    }
    if ($ClientPath) {
        $profile.mode = 'client'
        $profile.clientPath = (Get-Item -LiteralPath $ClientPath).FullName
        if (![IO.File]::Exists($profile.clientPath)) { throw 'Select the installed campus client.' }
    } elseif ($PortalUrl) {
        $profile.mode = 'portal'
        $profile.portalUrl = $PortalUrl
    }
    if ($Command -eq 'Ahjzu') {
        $settings = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $PSScriptRoot 'profiles.ahjzu.json') | ConvertFrom-Json
        if ($DialEntry) { $settings.profiles += [pscustomobject]$profile }
        if ($AutoJoin) {
            $preferred = Find-CampusProfile $settings $link
            if (!$preferred) { throw 'Join a listed AHJZU Wi-Fi first.' }
            $preferred.autoJoin = $true
        }
    } else {
        $settings = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $PSScriptRoot 'profiles.example.json') | ConvertFrom-Json
        $settings.profiles = @([pscustomobject]$profile)
    }
    Assert-Settings $settings
    if ($SaveLogin) {
        $target = $settings.profiles[-1]
        Set-CampusLogin $target
        Assert-Settings $settings
    }
    $json = $settings | ConvertTo-Json -Depth 6
    $stream = [IO.File]::Open($Config, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write)
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes($json)
        $stream.Write($bytes,0,$bytes.Length)
    } finally { $stream.Dispose() }
    Write-Output "Created $Config ($($settings.profiles.Count) profiles). Run Check before Install."
}

function Invoke-LinkAction($Action, $Profile, $Link, $Settings, $State) {
    # A laptop may have switched networks during the HTTP probes.
    $fresh = Get-LinkSnapshot
    $current = Find-CampusProfile $Settings $fresh
    if (!$current -or $current.name -cne $Profile.name -or $Link.Kind -ne $fresh.Kind -or
        $Link.Interface -cne $fresh.Interface) { return 'network-changed' }
    switch ($Action) {
        'account' { return Invoke-AccountClient $Profile }
        'join' {
            & "$env:SystemRoot\System32\netsh.exe" wlan connect "name=$($Profile.ssid)" "ssid=$($Profile.ssid)" "interface=$($fresh.Interface)" | Out-Null
            if ($LASTEXITCODE -ne 0) { return 'join-failed' }
            return 'join-requested'
        }
        'portal' {
            $url = $Profile.portalUrl
            if ($Profile.mode -eq 'ahjzu') { $url = Get-AhjzuUrl $fresh.Ssid }
            Start-Process -FilePath $url
            $State.PortalShown["$($Link.Kind)/$($Profile.name)"] = $true
            return 'portal-opened'
        }
        'pppoe' {
            & "$env:SystemRoot\System32\rasdial.exe" $Profile.entry | Out-Null
            if ($LASTEXITCODE -in 646,647,648,649,691,709) {
                $State.DialBlocked[$Profile.name] = $true
                return 'check-dial-credentials'
            }
            if ($LASTEXITCODE -ne 0) { return "dial-failed-$LASTEXITCODE" }
            return 'dial-completed'
        }
        'client' {
            $file = Get-Item -LiteralPath $Profile.clientPath
            $running = Get-Process -ErrorAction SilentlyContinue | Where-Object {
                $_.ProcessName -eq $file.BaseName -and $_.Path -eq $file.FullName
            }
            if ($running) { return 'client-running' }
            Start-Process -FilePath $file.FullName -WorkingDirectory $file.DirectoryName
            return 'client-started'
        }
    }
}

function Invoke-LinkCheck($Settings, $State) {
    $link = Get-LinkSnapshot
    $profile = Find-CampusProfile $Settings $link
    $online = $false
    if ($profile -and $link.Kind -ne 'idle') { $online = Test-CampusOnline $Settings }
    $action = Get-NextAction $State $profile $link.Kind $online ([datetime]::UtcNow) $Settings.cooldownSeconds
    if ($Command -eq 'Check') {
        if (!$profile) { return 'unmatched' }
        if ($online) { return "matched=$($profile.name) online" }
        if ($link.Kind -eq 'idle') { return "candidate=$($profile.name) would-try-saved-wifi" }
        return "matched=$($profile.name) probes-failed mode=$($profile.mode)"
    }
    if ($action -in 'join','portal','client','account','pppoe') {
        return Invoke-LinkAction $action $profile $link $Settings $State
    }
    return $action
}

function Install-LinkTask {
    if ($PSCommandPath -notmatch '^[A-Za-z]:\\' -or $Config -notmatch '^[A-Za-z]:\\' -or
        $Config -match '["%\r\n]' -or $PSCommandPath -match '["%\r\n]') { throw 'Use local paths without percent signs.' }
    $user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $exe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $arguments = '-NoProfile -NonInteractive -WindowStyle Hidden -File "{0}" Run -Config "{1}"' -f $PSCommandPath,$Config
    $action = New-ScheduledTaskAction -Execute $exe -Argument $arguments -WorkingDirectory $PSScriptRoot
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
    $options = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -ExecutionTimeLimit ([timespan]::Zero) -StartWhenAvailable -MultipleInstances IgnoreNew `
        -RestartInterval (New-TimeSpan -Minutes 1) -RestartCount 3
    if (Get-ScheduledTask -TaskName $taskName -TaskPath '\' -ErrorAction SilentlyContinue) {
        throw 'Task already exists. Run Uninstall before reinstalling.'
    }
    Register-ScheduledTask -TaskName $taskName -TaskPath '\' -Action $action -Trigger $trigger `
        -Principal $principal -Settings $options | Out-Null
    Start-ScheduledTask -TaskName $taskName -TaskPath '\'
    Write-Output 'Start requested. Run Status to inspect the task and its log.'
}

if ($Command -notin 'Init','Ahjzu' -and ($ClientPath -or $PortalUrl -or $AutoJoin -or $DialEntry -or $SaveLogin)) {
    throw 'Use login options with Init or Ahjzu only.'
}
switch ($Command) {
    'Scan' { Get-LinkSnapshot; return }
    'Init' { Initialize-LinkConfig; return }
    'Ahjzu' { Initialize-LinkConfig; return }
    'Status' {
        $task = Get-ScheduledTask -TaskName $taskName -TaskPath '\' -ErrorAction SilentlyContinue
        if ($task) { $task | Select-Object TaskName,State } else { Write-Output 'Not installed.' }
        if (Test-Path -LiteralPath $logPath) { Get-Content -LiteralPath $logPath -Tail 10 }
        return
    }
    'Uninstall' {
        $task = Get-ScheduledTask -TaskName $taskName -TaskPath '\' -ErrorAction SilentlyContinue
        if ($task) {
            Stop-ScheduledTask -InputObject $task
            Unregister-ScheduledTask -InputObject $task -Confirm:$false
        }
        Write-Output 'No CampusLink task remains for this user. Local configuration and logs are retained.'
        return
    }
}

$settings = Read-LinkConfig
if ($Command -eq 'Validate') { Write-Output 'Configuration valid.'; return }
if ($Command -eq 'Install') { Install-LinkTask; return }
$state = New-WatchState
if ($Command -eq 'Check') { Invoke-LinkCheck $settings $state; return }
$mutex = [Threading.Mutex]::new($false, "Local\$taskName")
$locked = $false
$subscriber = $null
$eventId = 'CampusLink-' + [guid]::NewGuid().ToString('N')
try {
    try { $locked = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $locked = $true }
    if (!$locked) { throw 'CampusLink is already running in this session.' }
    if ($Command -eq 'Run') {
        Write-LinkStatus 'started'
        try {
            Register-ObjectEvent -InputObject ([Net.NetworkInformation.NetworkChange]) -EventName NetworkAddressChanged -SourceIdentifier $eventId
            $subscriber = Get-EventSubscriber -SourceIdentifier $eventId
        } catch { Write-LinkStatus 'polling-only' }
    }
    $previous = ''
    do {
        try { $status = Invoke-LinkCheck $settings $state }
        catch {
            if ($Command -eq 'Once') { throw 'Network check or action failed. Review Scan and the configured client or portal.' }
            $status = 'check-or-action-error'
        }
        if ($status -ne $previous -or $status -eq 'online') { Write-LinkStatus $status }
        $previous = $status
        if ($Command -eq 'Once' -and $status -ne 'confirming') { break }
        $delay = $settings.retrySeconds
        if ($status -in 'online','offline','waiting-for-login') { $delay = $settings.intervalSeconds }
        if ($subscriber -and $status -in 'online','offline','waiting-for-login','unmatched') {
            if (Wait-Event -SourceIdentifier $eventId -Timeout $delay) {
                Start-Sleep -Seconds 3
                Remove-Event -SourceIdentifier $eventId -ErrorAction SilentlyContinue
            }
        } else { Start-Sleep -Seconds $delay }
    } while ($true)
} finally {
    if ($subscriber) {
        Unregister-Event -SourceIdentifier $eventId -ErrorAction SilentlyContinue
        Remove-Event -SourceIdentifier $eventId -ErrorAction SilentlyContinue
    }
    if ($locked) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
}
