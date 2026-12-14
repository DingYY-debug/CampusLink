# Windows only. Never pass credentials as command-line arguments.
Add-Type -AssemblyName System.Security
function Get-CampusVaultPath([string]$Id) {
    if ($Id -cnotmatch '^[0-9a-f]{32}$') { throw 'Invalid account identifier.' }
    return Join-Path $env:LOCALAPPDATA "CampusLink\accounts\$Id"
}

function Protect-CampusAccount([byte[]]$Data) {
    return ,([Security.Cryptography.ProtectedData]::Protect($Data,$null,'CurrentUser'))
}

function Read-CampusAccount([string]$Path) {
    $cipher = [IO.File]::ReadAllBytes($Path)
    return ,([Security.Cryptography.ProtectedData]::Unprotect($cipher,$null,'CurrentUser'))
}

function Get-CampusClientDigest([string]$Path) {
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

function New-CampusAccount([string]$Source, [byte[]]$Data) {
    if ([IO.Path]::GetFileName($Source) -ine 'CampusLogin.exe' -or $Source -notmatch '^[A-Za-z]:\\') {
        throw 'This adapter requires a local, trusted, standalone CampusLogin.exe.'
    }
    $id = [guid]::NewGuid().ToString('N')
    $dir = Get-CampusVaultPath $id
    [void][IO.Directory]::CreateDirectory($dir)
    $client = Join-Path $dir 'CampusLogin.exe'
    $vault = Join-Path $dir 'account.dpapi'
    # Fail setup before using any credentials if this volume does not support EFS.
    $probe = Join-Path $dir 'efs.verify'
    try { Write-EncryptedIni $probe ([byte[]](1,2,3)) }
    finally { if ([IO.File]::Exists($probe)) { [IO.File]::Delete($probe) } }
    [IO.File]::Copy($Source,$client)
    $digest = Get-CampusClientDigest $client
    if ($digest -cne (Get-CampusClientDigest $Source)) { throw 'Client copy mismatch.' }
    [IO.File]::WriteAllBytes($vault,(Protect-CampusAccount $Data))
    $check = Read-CampusAccount $vault
    try {
        if (![Linq.Enumerable]::SequenceEqual($Data,$check)) { throw 'Encrypted account verification failed.' }
    } finally { [array]::Clear($check,0,$check.Length) }
    return [pscustomobject]@{ Id=$id; Digest=$digest }
}

function Write-EncryptedIni([string]$Path,[byte[]]$Data) {
    [IO.File]::Open($Path,'CreateNew').Dispose()
    [IO.File]::Encrypt($Path)
    if (!([IO.File]::GetAttributes($Path) -band [IO.FileAttributes]::Encrypted)) {
        throw 'EFS unavailable. No login data was written.'
    }
    [IO.File]::WriteAllBytes($Path,$Data)
}

function Get-AccountClient($Profile) {
    $dir = Get-CampusVaultPath $Profile.accountId
    $client = Join-Path $dir 'CampusLogin.exe'
    if ($Profile.clientHash -cne (Get-CampusClientDigest $client)) { throw 'Client checksum mismatch.' }
    return $client
}

function Invoke-AccountClient($Profile, [switch]$VerifyOnly) {
    $client = Get-AccountClient $Profile
    $dir = [IO.Path]::GetDirectoryName($client)
    $ini = Join-Path $dir 'config.ini'
    if (Get-Process -Name CampusLogin -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $client }) {
        return 'client-running'
    }
    $data = Read-CampusAccount (Join-Path $dir 'account.dpapi')
    try {
        # The dedicated directory belongs to this account only. Remove a stale encrypted file after a crash.
        if ([IO.File]::Exists($ini)) {
            if (!([IO.File]::GetAttributes($ini) -band [IO.FileAttributes]::Encrypted)) { throw 'Unexpected client configuration.' }
            [IO.File]::Delete($ini)
        }
        try {
            Write-EncryptedIni $ini $data
            if ($VerifyOnly) {
                $readback = [IO.File]::ReadAllBytes($ini)
                try {
                    if (![Linq.Enumerable]::SequenceEqual($data,$readback)) { throw 'INI verification failed.' }
                    return 'account-verified'
                } finally { [array]::Clear($readback,0,$readback.Length) }
            }
            $process = Start-Process -FilePath $client -WorkingDirectory $dir -PassThru
            try {
                if (!$process.WaitForExit(45000)) { return 'client-started' }
                if ($process.ExitCode -ne 0) { return 'client-error' }
                return 'client-completed'
            } finally { $process.Dispose() }
        } finally { [IO.File]::Delete($ini) }
    } finally { [array]::Clear($data,0,$data.Length) }
}

function New-ClientIni([string]$UserName,[string]$Password,[string]$Isp) {
    foreach ($field in $UserName,$Password,$Isp) {
        if ([string]::IsNullOrWhiteSpace($field) -or $field -match '[\r\n\x00]' -or $field -cne $field.Trim()) {
            throw 'Empty values, line breaks and surrounding spaces are unsupported.'
        }
    }
    $ini = @('[Account]',"username = $UserName","password = $Password","isp = $Isp",'') -join [Environment]::NewLine
    return ,([Text.Encoding]::UTF8.GetBytes($ini))
}

function Set-WindowsDialAccount([string]$Entry,[string]$UserName,[string]$Password) {
    if (!$UserName -or !$Password -or $UserName.Length -gt 256 -or $Password.Length -gt 256) {
        throw 'Windows RAS requires nonempty values of at most 256 characters.'
    }
    if (!('CampusLink.Ras' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace CampusLink {
    public static class Ras {
        [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
        public struct Credentials {
            public int size, mask;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst=257)] public string user;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst=257)] public string password;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst=16)] public string domain;
        }
        [DllImport("rasapi32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
        private static extern uint RasSetCredentialsW(string book, string entry, ref Credentials data, bool clear);
        public static uint Save(string entry, string user, string password) {
            var data = new Credentials {
                size=Marshal.SizeOf(typeof(Credentials)), mask=3, user=user, password=password
            };
            return RasSetCredentialsW(null, entry, ref data, false);
        }
    }
}
'@
    }
    $code = [CampusLink.Ras]::Save($Entry,$UserName,$Password)
    if ($code) { throw "Windows RAS could not save credentials (code $code). Check your existing PPPoE entry." }
}

function Set-CampusLogin($Profile) {
    if ($Profile.mode -notin 'pppoe','client') { throw 'Select a client or PPPoE entry.' }
    if ($Profile.mode -eq 'client') {
        $isp = Read-Host 'Operator (exact ISP label required by your CampusLogin client)'
    } else {
        Write-Host "Windows will update your personal credentials for $($Profile.entry)."
    }
    $user = Read-Host 'Campus username (include the carrier suffix for PPPoE)' -AsSecureString
    $pass = Read-Host 'Campus password' -AsSecureString
    try {
        $account = [Net.NetworkCredential]::new('', $user).Password
        $password = [Net.NetworkCredential]::new('', $pass).Password
        if ($Profile.mode -eq 'pppoe') {
            Set-WindowsDialAccount $Profile.entry $account $password
        } else {
            $data = New-ClientIni $account $password $isp
            try { $vault = New-CampusAccount $Profile.clientPath $data }
            finally { [array]::Clear($data,0,$data.Length) }
            $Profile.mode = 'account'
            $Profile.PSObject.Properties.Remove('clientPath')
            $Profile | Add-Member -NotePropertyName accountId -NotePropertyValue $vault.Id
            $Profile | Add-Member -NotePropertyName clientHash -NotePropertyValue $vault.Digest
        }
    } finally {
        $user.Dispose()
        $pass.Dispose()
        $password = $null
        $account = $null
    }
}
