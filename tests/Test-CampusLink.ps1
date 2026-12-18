# Offline tests. Never register tasks, launch a browser or dial a connection.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'CampusLink.Core.ps1')
$script:count = 0
function Assert-Equal($Actual, $Expected, $Case) {
    if (!([object]::Equals($Actual,$Expected))) { throw "Failed: $Case. Expected '$Expected', got '$Actual'." }
    $script:count++
}
function Assert-Rejected($Settings, $Case) {
    $rejected = $false
    try { Assert-Settings $Settings } catch { $rejected = $true }
    Assert-Equal $rejected $true $Case
}

foreach ($file in Get-ChildItem -LiteralPath $root -Filter '*.ps1') {
    $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($file.FullName,[ref]$null,[ref]$errors)
    Assert-Equal $errors.Count 0 $file.Name
}
$cfg = Get-Content (Join-Path $root 'profiles.example.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$ah = Get-Content (Join-Path $root 'profiles.ahjzu.json') -Raw -Encoding UTF8 | ConvertFrom-Json
Assert-Settings $cfg
Assert-Settings $ah
Assert-Equal $ah.profiles.Count 4 'four campus networks'
foreach ($p in $ah.profiles) {
    $link = @{Kind='wifi';Ssid=$p.ssid}
    Assert-Equal (Find-CampusProfile $ah $link).name $p.name 'match SSID'
    $url = if ($p.name -like '*Dorm*') { 'http://3.3.3.3/' } else { 'http://172.16.254.37/' }
    Assert-Equal (Get-AhjzuUrl $p.ssid) $url 'school entry'
}
Assert-Equal (Find-CampusProfile $ah @{Kind='wifi';Ssid='AHJZU_5G'}) $null 'case sensitive'
Assert-Equal (Find-CampusProfile $ah @{Kind='wifi';Ssid='ahjzu_5G-guest'}) $null 'lookalike'
Assert-Equal (Find-CampusProfile $ah @{Kind='unknown'}) $null 'ambiguous network'
Assert-Equal (Find-CampusProfile $ah @{Kind='idle'}) $null 'auto join off'
$ah.profiles[0].autoJoin = $true
Assert-Equal (Find-CampusProfile $ah @{Kind='idle'}).name $ah.profiles[0].name 'saved Wi-Fi'
Assert-Equal (Find-CampusProfile $ah @{Kind='wifi';Ssid='Home'}) $null 'do not roam'
$ah.profiles[1].autoJoin = $true
Assert-Rejected $ah 'multiple autoJoin'
$ah.profiles[1].autoJoin = $false
$wired = @{Kind='ethernet';Network='Dormitory';Gateway='192.0.2.1'}
Assert-Equal (Find-CampusProfile $cfg $wired).name 'Dorm Ethernet' 'wired'
$wired.Gateway = '192.0.2.2'
Assert-Equal (Find-CampusProfile $cfg $wired) $null 'wrong gateway'
$state = New-WatchState
$now = [datetime]::UtcNow
$p = $ah.profiles[0]
Assert-Equal (Get-NextAction $state $p idle $false $now 300) 'join' 'auto join'
Assert-Equal (Get-NextAction $state $p idle $false $now 300) 'cooldown' 'join cooldown'
Assert-Equal (Get-NextAction $state $p wifi $false $now 300) 'confirming' 'first failure'
Assert-Equal (Get-NextAction $state $p wifi $false $now 300) 'portal' 'second failure'
$state.PortalShown["wifi/$($p.name)"] = $true
Assert-Equal (Get-NextAction $state $p wifi $false $now.AddHours(1) 300) 'waiting-for-login' 'suppress repeated tabs'
Assert-Equal (Get-NextAction $state $p wifi $true $now 300) 'online' 'recovered'
Assert-Equal $state.PortalShown.Count 0 'allow future login'
Assert-Equal (Get-NextAction $state $p wifi $false $now 300) 'confirming' 'reset counter'
Assert-Equal (Get-NextAction $state $ah.profiles[1] wifi $false $now 300) 'confirming' 'switch resets counter'
Assert-Equal (Get-NextAction $state $null unknown $false $now 300) 'unmatched' 'unknown'
$id = [guid]::NewGuid().ToString()
$dial = [pscustomobject]@{name='Dorm';mode='pppoe';adapterId=$id;entry='Dorm Broadband'}
$cfg.profiles += $dial
Assert-Settings $cfg
Assert-Equal (Find-CampusProfile $cfg @{Kind='carrier';AdapterId=$id}).name 'Dorm' 'carrier without gateway'
Assert-Equal (Find-CampusProfile $cfg @{Kind='carrier';AdapterId=[guid]::NewGuid()}) $null 'other adapter'
Assert-Equal (Find-CampusProfile $cfg @{Kind='ethernet';AdapterId=$id}) $null 'routed Ethernet'
Assert-Equal (Get-NextAction $state $dial carrier $false $now 300) 'confirming' 'dial debounce'
Assert-Equal (Get-NextAction $state $dial carrier $false $now 300) 'pppoe' 'dial'
Assert-Equal (Get-NextAction $state $dial carrier $false $now 300) 'cooldown' 'dial cooldown'
Assert-Equal (Get-NextAction $state $dial carrier $false $now.AddSeconds(301) 300) 'pppoe' 'retry'
$state.DialBlocked[$dial.name] = $true
Assert-Equal (Get-NextAction $state $dial carrier $false $now.AddSeconds(700) 300) 'check-dial-credentials' 'no repeat after auth error'
$dial.entry = '/disconnect'
Assert-Rejected $cfg 'invalid dial option'
$dial.entry = 'Dorm'
$cfg | Add-Member -NotePropertyName 'password' -NotePropertyValue 'forbidden'
Assert-Rejected $cfg 'reject credential field'
Assert-Equal (Test-SafeUrl 'https://login.example.edu/') $true 'portal'
Assert-Equal (Test-SafeUrl 'https://login.example.edu/?a=1') $false 'reject query'
Assert-Equal (Test-SafeUrl 'file:///C:/temp') $false 'reject shell targets'
Assert-Equal (Test-SafeUrl 'http://login.example.edu/') $false 'custom portal HTTPS'
$cfg = Get-Content (Join-Path $root 'profiles.example.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$cfg.profiles[0].mode = 'client'
$cfg.profiles[0] | Add-Member -NotePropertyName clientPath -NotePropertyValue 'C:\Example\Login.exe'
Assert-Settings $cfg
Assert-Equal (Get-NextAction $state $cfg.profiles[0] wifi $false $now 300) 'confirming' 'client debounce'
Assert-Equal (Get-NextAction $state $cfg.profiles[0] wifi $false $now 300) 'client' 'launch client'
$cfg.profiles += $cfg.profiles[0]
Assert-Equal (Find-CampusProfile $cfg @{Kind='wifi';Ssid='University-Student'}) $null 'ambiguous profiles'
Assert-Rejected $cfg 'duplicate profile name'

# Run the same file entry point as Task Scheduler, using a fresh isolated copy.
$sandbox = Join-Path $PSScriptRoot ([guid]::NewGuid().ToString())
[void][IO.Directory]::CreateDirectory($sandbox)
try {
    foreach ($name in 'CampusLink.ps1','CampusLink.Core.ps1','CampusLink.Account.ps1','profiles.ahjzu.json','profiles.example.json') {
        Copy-Item -LiteralPath (Join-Path $root $name) -Destination $sandbox
    }
    $exe = (Get-Process -Id $PID).Path
    $entry = Join-Path $sandbox 'CampusLink.ps1'
    & $exe -NoProfile -NonInteractive -File $entry Ahjzu | Out-Null
    Assert-Equal $LASTEXITCODE 0 'initialize through file entry'
    & $exe -NoProfile -NonInteractive -File $entry Validate | Out-Null
    Assert-Equal $LASTEXITCODE 0 'validate default path'
    $local = Get-Content -LiteralPath (Join-Path $sandbox 'profiles.local.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-Equal $local.profiles[0].ssid $ah.profiles[0].ssid 'UTF-8 round trip'
    # Mock the snapshot for the wired initialization path.
    . $entry Validate | Out-Null
    function Get-LinkSnapshot { return [pscustomobject]@{Kind='carrier'; AdapterId=$id} }
    $Config = Join-Path $sandbox 'wired.local.json'
    $DialEntry = 'Dorm PPPoE'
    $Command = 'Ahjzu'
    Initialize-LinkConfig | Out-Null
    $wiredConfig = Read-LinkConfig
    Assert-Equal $wiredConfig.profiles.Count 5 'add dial profile'
    Assert-Equal $wiredConfig.profiles[4].entry $DialEntry 'entry name'
    $Command = 'Check'
    function Test-CampusOnline { return $false }
    Assert-Equal (Invoke-LinkCheck $wiredConfig (New-WatchState)) 'matched=Campus probes-failed mode=pppoe' 'preview dial'
    function Get-LinkSnapshot { return [pscustomobject]@{Kind='unknown'} }
    Assert-Equal (Invoke-LinkAction 'pppoe' $wiredConfig.profiles[4] @{Kind='carrier'} $wiredConfig (New-WatchState)) 'network-changed' 'abort stale action'
    $sample = New-ClientIni 'testUser' 'testValue' 'example'
    $cipher = Protect-CampusAccount $sample
    Assert-Equal ([Text.Encoding]::UTF8.GetString($cipher).Contains('testValue')) $false 'ciphertext only'
    $samplePath = Join-Path $sandbox 'sample.dpapi'
    [IO.File]::WriteAllBytes($samplePath,$cipher)
    Assert-Equal ([Linq.Enumerable]::SequenceEqual($sample,(Read-CampusAccount $samplePath))) $true 'DPAPI round trip'
    $cipher[-1] = $cipher[-1] -bxor 1
    [IO.File]::WriteAllBytes($samplePath,$cipher)
    $rejected = $false
    try { [void](Read-CampusAccount $samplePath) } catch { $rejected = $true }
    Assert-Equal $rejected $true 'reject modified vault'
    $rejected = $false
    try { [void](New-ClientIni 'name' ('test' + [char]10 + 'isp=value') 'demo') } catch { $rejected = $true }
    Assert-Equal $rejected $true 'reject multiline data'
    function Read-Host($Prompt,[switch]$AsSecureString) {
        if ($AsSecureString) { return (ConvertTo-SecureString 'testValue' -AsPlainText -Force) }
        return 'example'
    }
    function New-CampusAccount($Source,$Data) {
        if (![Text.Encoding]::UTF8.GetString($Data).Contains('password = testValue')) { throw 'Input lost.' }
        return [pscustomobject]@{Id=('a'*32);Digest=('B'*64)}
    }
    function Get-LinkSnapshot { return [pscustomobject]@{Kind='wifi'; Ssid='TestWifi'} }
    $Command = 'Init'
    $Config = Join-Path $sandbox 'client.local.json'
    $DialEntry = ''
    $SaveLogin = $true
    $ClientPath = $exe
    Initialize-LinkConfig | Out-Null
    $json = [IO.File]::ReadAllText($Config)
    Assert-Equal $json.Contains('testValue') $false 'no credentials in config'
    $secureSettings = $json | ConvertFrom-Json
    Assert-Settings $secureSettings
    $p = $secureSettings.profiles[0]
    Assert-Equal $p.mode 'account' 'client login stored'
    $state = New-WatchState
    Assert-Equal (Get-NextAction $state $p wifi $false $now 300) 'confirming' 'confirm before login'
    foreach ($n in 0,1,2) {
        Assert-Equal (Get-NextAction $state $p wifi $false $now.AddMinutes(6*$n) 300) 'account' 'request account login'
    }
    Assert-Equal (Get-NextAction $state $p wifi $false $now.AddMinutes(18) 300) 'login-backoff' 'limit failed logins'
    Assert-Equal (Get-NextAction $state $p wifi $true $now.AddMinutes(20) 300) 'online' 'recover after login'
    Assert-Equal $state.Attempts.Count 0 'reset after recovery'
    $triggers = @(New-LinkTriggers ([Security.Principal.WindowsIdentity]::GetCurrent().Name))
    Assert-Equal $triggers.Count 2 'only two triggers'
    Assert-Equal $triggers[0].CimClass.CimClassName 'MSFT_TaskLogonTrigger' 'current user login trigger'
    Assert-Equal $triggers[1].Repetition.Interval 'PT5M' 'scheduler recovery interval'
    Assert-Equal ([bool]$triggers[1].Repetition.Duration) $false 'no expiry'
    Assert-Equal ([bool]$triggers[1].Repetition.StopAtDurationEnd) $false 'no timer termination'
    # No real login or Internet calls. A successful process exit still needs a fresh probe.
    function Invoke-LinkAction($Action) {
        if ($Action -ne 'account') { throw 'Unexpected action.' }
        return 'client-completed'
    }
    $state = New-WatchState
    $Command = 'Run'
    Assert-Equal (Invoke-LinkCheck $secureSettings $state) 'confirming' 'offline confirmation'
    Assert-Equal (Invoke-LinkCheck $secureSettings $state) 'client-completed' 'client called'
    Assert-Equal (Invoke-LinkCheck $secureSettings $state) 'reconnect-offline' 'failed probe after login'
    Assert-Equal (Invoke-LinkCheck $secureSettings $state) 'cooldown' 'do not hammer login'
    $state = New-WatchState
    [void](Invoke-LinkCheck $secureSettings $state)
    [void](Invoke-LinkCheck $secureSettings $state)
    function Test-CampusOnline { return $true }
    Assert-Equal (Invoke-LinkCheck $secureSettings $state) 'reconnected' 'verified recovery'
    Assert-Equal (Invoke-LinkCheck $secureSettings $state) 'online' 'healthy steady state'
    $state.Pending = 'Another school'
    Assert-Equal (Invoke-LinkCheck $secureSettings $state) 'reconnect-unverified' 'no success on another network'
    $p.accountId = '..\other'
    Assert-Rejected $secureSettings 'reject invalid account path'
    function Set-WindowsDialAccount($Entry,$UserName,$Password) {
        if ($Entry -ne 'Dorm PPPoE' -or $Password -ne 'testValue' -or $UserName -ne 'testValue') { throw 'Wrong RAS parameters.' }
        $script:called = $true
    }
    $script:called = $false
    Set-CampusLogin $wiredConfig.profiles[4]
    Assert-Equal $script:called $true 'RAS account prompt'
} finally {
    foreach ($name in 'CampusLink.ps1','CampusLink.Core.ps1','CampusLink.Account.ps1','profiles.ahjzu.json','profiles.example.json','profiles.local.json','wired.local.json','client.local.json','sample.dpapi') {
        $file = Join-Path $sandbox $name
        if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file }
    }
    [IO.Directory]::Delete($sandbox)
}
Write-Output "Passed $script:count offline checks."
