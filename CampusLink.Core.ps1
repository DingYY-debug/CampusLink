# Pure configuration and policy functions are also used by the offline tests.
function Assert-Fields($Object, [string[]]$Allowed) {
    if ($Object -isnot [pscustomobject]) { throw 'Expected a JSON object.' }
    foreach ($key in $Object.PSObject.Properties.Name) {
        if ($key -notin $Allowed) { throw 'Unknown field. Check profiles.example.json. Never include credentials.' }
    }
}

function Test-SafeUrl($Value, [switch]$AllowHttp) {
    $uri = $null
    if ($Value -isnot [string] -or ![uri]::TryCreate($Value, [UriKind]::Absolute, [ref]$uri)) { return $false }
    return ($uri.Scheme -eq 'https' -or ($AllowHttp -and $uri.Scheme -eq 'http')) -and
        $uri.Host -and !$uri.UserInfo -and !$uri.Query -and !$uri.Fragment -and $Value -notmatch '[\s"\\]'
}

function Test-Label($Value) {
    return $Value -is [string] -and ![string]::IsNullOrWhiteSpace($Value) -and $Value -notmatch '[\x00-\x1f"]'
}

function Assert-Settings($Settings) {
    Assert-Fields $Settings @('intervalSeconds','retrySeconds','cooldownSeconds','probes','profiles')
    foreach ($key in 'intervalSeconds','retrySeconds','cooldownSeconds') {
        $value = $Settings.$key
        if (($value -isnot [int] -and $value -isnot [long]) -or $value -lt 10 -or $value -gt 86400) {
            throw 'Use whole seconds between 10 and 86400.'
        }
    }
    if ($Settings.probes -isnot [array] -or !$Settings.probes.Count -or $Settings.probes.Count -gt 5) {
        throw 'Configure 1-5 probes.'
    }
    foreach ($probe in $Settings.probes) {
        Assert-Fields $probe @('url','status','text')
        if (!(Test-SafeUrl $probe.url -AllowHttp) -or
            ($probe.status -isnot [int] -and $probe.status -isnot [long]) -or
            ($probe.status -ne 204 -and !($probe.status -eq 200 -and (Test-Label $probe.text)))) {
            throw 'Use a plain HTTP(S) probe URL with status 204 or status 200 and exact text.'
        }
    }
    if ($Settings.profiles -isnot [array] -or !$Settings.profiles.Count) { throw 'Add at least one profile.' }
    $names = @()
    $joins = 0
    foreach ($p in $Settings.profiles) {
        $fields = @('name','mode')
        if (!(Test-Label $p.name) -or $p.name -in $names) { throw 'Use unique profile names.' }
        $names += $p.name
        if ($p.mode -eq 'pppoe') {
            $fields += 'adapterId','entry'
            $guid = [guid]::Empty
            if (!(Test-Label $p.entry) -or $p.entry -match '^\s*[-/]|[\\/:*?<>|]' -or
                $p.entry -ne $p.entry.Trim() -or ![guid]::TryParse($p.adapterId,[ref]$guid) -or $guid -eq [guid]::Empty) {
                throw 'Choose a valid physical adapter GUID and Windows PPPoE entry name.'
            }
        } elseif ($null -ne $p.ssid) {
            $fields += 'ssid','autoJoin'
            if (!(Test-Label $p.ssid) -or ($null -ne $p.autoJoin -and $p.autoJoin -isnot [bool])) {
                throw 'Check ssid and autoJoin.'
            }
            if ($p.autoJoin) { $joins++ }
        } else {
            $fields += 'network','gateway'
            $ip = $null
            if (!(Test-Label $p.network) -or $p.gateway -isnot [string] -or
                ![ipaddress]::TryParse($p.gateway, [ref]$ip) -or $ip.AddressFamily -ne 'InterNetwork' -or
                $ip.ToString() -ne $p.gateway) { throw 'Ethernet requires a Windows network name and IPv4 gateway.' }
        }
        if ($p.mode -isnot [string]) { throw 'Missing mode.' }
        switch ($p.mode) {
            'account' {
                $fields += 'accountId','clientHash'
                if ($p.accountId -isnot [string] -or $p.accountId -cnotmatch '^[0-9a-f]{32}$' -or
                    $p.clientHash -isnot [string] -or $p.clientHash -cnotmatch '^[A-F0-9]{64}$') {
                    throw 'Invalid protected client profile.'
                }
            }
            'client' {
                $fields += 'clientPath'
                if (!(Test-Label $p.clientPath) -or $p.clientPath -notmatch '^[a-zA-Z]:\\.+\.exe$') {
                    throw 'clientPath must be an absolute local .exe path without arguments.'
                }
            }
            'portal' {
                $fields += 'portalUrl'
                if (!(Test-SafeUrl $p.portalUrl)) { throw 'Use a plain HTTPS login page without credentials, query, or fragment.' }
            }
            'ahjzu' {
                if (!$p.ssid -or !(Get-AhjzuUrl $p.ssid)) { throw 'Unknown AHJZU Wi-Fi network.' }
            }
            'pppoe' {}
            'monitor' {}
            default { throw 'Choose client, account, portal, pppoe, ahjzu or monitor.' }
        }
        Assert-Fields $p $fields
    }
    if ($joins -gt 1) { throw 'Only one profile may enable autoJoin.' }
}

function Get-AhjzuUrl([string]$Ssid) {
    if ($Ssid -cin 'ahjzu_2.4G','ahjzu_5G') { return 'http://172.16.254.37/' }
    # Keep this file ASCII for Windows PowerShell 5.1.
    $dorm = -join [char[]](0x5B89,0x5EFA,0x5927,0x5BBF,0x820D)
    if ($Ssid -cin "$dorm-2.4G","$dorm-5G") { return 'http://3.3.3.3/' }
}

function Get-LinkSnapshot {
    $adapters = @(Get-NetAdapter -Physical -ErrorAction Stop | Where-Object { $_.HardwareInterface -and !$_.Virtual })
    $up = @($adapters | Where-Object Status -eq 'Up')
    $wifi = @($adapters | Where-Object { $_.InterfaceType -eq 71 -and $_.Status -eq 'Disconnected' })
    $snapshot = [pscustomobject]@{ Kind='unknown'; Ssid=''; Network=''; Gateway=''; Interface=''; AdapterId='' }
    if ($up.Count -eq 0 -and $wifi.Count -eq 1) {
        $snapshot.Kind = 'idle'
        $snapshot.Interface = $wifi[0].Name
    }
    # Avoid choosing an authentication path when two physical links are active.
    if ($up.Count -ne 1) { return $snapshot }
    $nic = $up[0]
    $snapshot.Interface = $nic.Name
    if ($nic.InterfaceType -eq 71) {
        $ssids = @(& "$env:SystemRoot\System32\netsh.exe" wlan show interfaces | ForEach-Object {
            if ($_ -match '^\s*SSID\s*:\s*(.+?)\s*$') { $Matches[1] }
        })
        if ($LASTEXITCODE -eq 0 -and $ssids.Count -eq 1) {
            $snapshot.Ssid = $ssids[0]
            $snapshot.Kind = 'wifi'
        }
    } elseif ($nic.InterfaceType -eq 6) {
        $snapshot.AdapterId = [string]$nic.InterfaceGuid
        $info = Get-NetIPConfiguration -InterfaceIndex $nic.InterfaceIndex -ErrorAction Stop
        $gateways = @($info.IPv4DefaultGateway.NextHop | Where-Object { $_ } | Select-Object -Unique)
        if ($gateways.Count -eq 0 -and !$info.IPv6DefaultGateway.NextHop) {
            $snapshot.Kind = 'carrier'
        }
        if ($info.NetProfile.Name -and $gateways.Count -eq 1) {
            $snapshot.Network = $info.NetProfile.Name
            $snapshot.Gateway = $gateways[0]
            $snapshot.Kind = 'ethernet'
        }
    }
    return $snapshot
}

function Find-CampusProfile($Settings, $Link) {
    $found = @(foreach ($p in $Settings.profiles) {
        if ($Link.Kind -eq 'wifi' -and $p.ssid -and $Link.Ssid -ceq $p.ssid) { $p }
        if ($Link.Kind -eq 'ethernet' -and $p.network -and $Link.Network -ceq $p.network -and
            $Link.Gateway -eq $p.gateway) { $p }
        if ($Link.Kind -eq 'idle' -and $p.autoJoin) { $p }
        if ($Link.Kind -eq 'carrier' -and $p.mode -eq 'pppoe' -and $Link.AdapterId -and
            [guid]$p.adapterId -eq [guid]$Link.AdapterId) { $p }
    })
    if ($found.Count -eq 1) { return $found[0] }
}

function Test-CampusProbe($Probe) {
    $response = $null
    try {
        $request = [Net.HttpWebRequest]::Create($Probe.url)
        $request.Proxy = $null
        $request.AllowAutoRedirect = $false
        $request.Timeout = 5000
        $request.ReadWriteTimeout = 5000
        $request.CachePolicy = [Net.Cache.RequestCachePolicy]::new([Net.Cache.RequestCacheLevel]::NoCacheNoStore)
        $response = $request.GetResponse()
        if ([int]$response.StatusCode -ne $Probe.status) { return $false }
        if ($Probe.status -eq 204) { return $true }
        $reader = [IO.StreamReader]::new($response.GetResponseStream())
        try {
            $buf = [char[]]::new(1025)
            $length = $reader.ReadBlock($buf, 0, $buf.Length)
            return $length -le 1024 -and [string]::new($buf,0,$length).Trim() -ceq $Probe.text
        } finally { $reader.Dispose() }
    } catch { return $false }
    finally { if ($response) { $response.Dispose() } }
}

function Test-CampusOnline($Settings) {
    foreach ($probe in $Settings.probes) {
        if (Test-CampusProbe $probe) { return $true }
    }
    return $false
}

function New-WatchState {
    return @{ Current=''; Failures=0; LastAction=@{}; PortalShown=@{}; DialBlocked=@{}; Attempts=@{}; Pending=$null }
}

function Get-NextAction($State, $Profile, $Kind, $Online, $Now, $Cooldown) {
    $key = "$Kind/$($Profile.name)"
    if ($State.Current -cne $key -or $Online) { $State.Failures = 0 }
    $State.Current = $key
    if (!$Profile) { return 'unmatched' }
    if ($Online) {
        $State.PortalShown.Remove($key)
        $State.Attempts.Remove($key)
        return 'online'
    }
    if ($Kind -eq 'idle') { $action = 'join' }
    else {
        $State.Failures++
        if ($State.Failures -lt 2) { return 'confirming' }
        $action = $Profile.mode
        if ($action -eq 'pppoe' -and $State.DialBlocked[$Profile.name]) { return 'check-dial-credentials' }
        if ($action -eq 'ahjzu') { $action = 'portal' }
        if ($action -eq 'monitor') { return 'offline' }
        if ($action -eq 'portal' -and $State.PortalShown[$key]) { return 'waiting-for-login' }
    }
    if ($State.LastAction.ContainsKey($key) -and ($Now - $State.LastAction[$key]).TotalSeconds -lt $Cooldown) {
        return 'cooldown'
    }
    if ($action -eq 'account') {
        if ($State.Attempts[$key] -ge 3) {
            if (($Now - $State.LastAction[$key]).TotalMinutes -lt 60) { return 'login-backoff' }
            $State.Attempts[$key] = 0
        }
        $State.Attempts[$key]++
    }
    $State.LastAction[$key] = $Now
    return $action
}
