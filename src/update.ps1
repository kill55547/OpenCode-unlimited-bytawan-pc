# tawan opencode unlimited PC - updater
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

$script:Quiet = $false
$script:RespectSkip = $false
$script:Force = $false
$script:LastLatest = ''
$action = 'check'
$positionals = @()

foreach ($rawArg in $args) {
    $arg = [string]$rawArg
    $lower = $arg.ToLowerInvariant()
    switch ($lower) {
        '--quiet' { $script:Quiet = $true }
        '-quiet' { $script:Quiet = $true }
        '-q' { $script:Quiet = $true }
        '--respect-skip' { $script:RespectSkip = $true }
        '-respectskip' { $script:RespectSkip = $true }
        '--force' { $script:Force = $true }
        '-force' { $script:Force = $true }
        '-f' { $script:Force = $true }
        default {
            if ($arg.StartsWith('-')) {
                Write-Host "[-] Unknown option: $arg" -ForegroundColor Red
                exit 1
            }
            $positionals += $arg
        }
    }
}
if ($positionals.Count -gt 0) { $action = $positionals[0].ToLowerInvariant() }

function Get-LatestSafely {
    try { return (Get-LatestVersion) } catch { return $null }
}

function Invoke-UpdateCheck {
    $installed = Get-InstalledVersion
    $latest = Get-LatestSafely
    if (-not $latest) {
        if (-not $script:Quiet) {
            Write-Host '[-] Could not check for updates (network or GitHub unavailable).' -ForegroundColor Red
        }
        return 1
    }
    $script:LastLatest = $latest
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $previous = Read-UpdateState
    $skipped = $null
    if ($previous -and $previous.skipped_version -and ([string]$previous.skipped_version -eq $latest)) {
        $skipped = $latest
    }
    Write-UpdateState -Installed $installed -Latest $latest -CheckedAt $now -Skipped $skipped
    if (-not (Test-VersionGreater -Candidate $latest -Current $installed)) {
        if (-not $script:Quiet) {
            Write-Host "[+] Already up to date ($installed)." -ForegroundColor Green
        }
        return 0
    }
    if ($script:RespectSkip -and $skipped -and ($skipped -eq $latest)) {
        return 0
    }
    if (-not $script:Quiet) {
        Write-Host "[*] Update available: $installed -> $latest" -ForegroundColor Yellow
        Write-Host "    Run 'opencode update apply' to install."
    }
    return 10
}

function Show-UpdateStatus {
    $installed = Get-InstalledVersion
    $state = Read-UpdateState
    Write-Host "Installed : $installed"
    if ($state -and $state.latest) {
        Write-Host "Latest    : $($state.latest)"
        if ($state.checked_at) {
            try {
                $when = [DateTimeOffset]::FromUnixTimeSeconds([int64]$state.checked_at).UtcDateTime.ToString('yyyy-MM-dd HH:mm:ss') + ' UTC'
                Write-Host "Checked   : $when"
            } catch { }
        }
        if ($state.skipped_version) { Write-Host "Skipped   : $($state.skipped_version)" }
        if (Test-VersionGreater -Candidate ([string]$state.latest) -Current $installed) {
            Write-Host 'Status    : update available' -ForegroundColor Yellow
        } else {
            Write-Host 'Status    : up to date' -ForegroundColor Green
        }
    } else {
        Write-Host 'Status    : no cached update state'
    }
    return 0
}

function Invoke-UpdateSkip {
    $installed = Get-InstalledVersion
    $state = Read-UpdateState
    $latest = $null
    if ($state -and $state.latest) { $latest = [string]$state.latest }
    if (-not $latest) {
        $latest = Get-LatestSafely
    }
    if (-not $latest) {
        Write-Host '[-] No version available to skip.' -ForegroundColor Red
        return 1
    }
    Write-UpdateState -Installed $installed -Latest $latest -CheckedAt ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()) -Skipped $latest
    Write-Host "[*] Update notice skipped for $latest."
    return 0
}

function Copy-ConfigSnapshot {
    param(
        [string]$SnapshotDir,
        [string]$Source,
        [string]$Name
    )
    if (Test-Path -LiteralPath $Source) {
        Copy-Item -LiteralPath $Source -Destination (Join-Path $SnapshotDir $Name) -Force
    }
}

function New-UpdateSnapshot {
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $safeVersion = ($script:LastLatest -replace '[^A-Za-z0-9._-]', '')
    if (-not $safeVersion) { $safeVersion = 'update' }
    $dir = Join-Path $script:BackupRoot ("update-$stamp-to-$safeVersion")
    [void](New-Item -ItemType Directory -Force -Path $dir)
    Copy-ConfigSnapshot -SnapshotDir $dir -Source $script:OpenCodeConfig -Name 'opencode.jsonc'
    Copy-ConfigSnapshot -SnapshotDir $dir -Source (Join-Path $script:ConfigDir 'tui.json') -Name 'tui.json'
    Copy-ConfigSnapshot -SnapshotDir $dir -Source (Join-Path $script:ConfigDir 'auth.json') -Name 'auth.json'
    Copy-ConfigSnapshot -SnapshotDir $dir -Source $script:ProxyConfig -Name 'proxy-config.json'
    Copy-ConfigSnapshot -SnapshotDir $dir -Source $script:BridgeConfig -Name 'bridge-config.json'
    if (Test-Path -LiteralPath $script:OpenCodeDb) {
        $python = Get-PythonExe
        $dbSnapshot = Join-Path $dir 'opencode.db'
        if ($python -and (Test-Path -LiteralPath $script:DbTools)) {
            [void](& $python $script:DbTools backup $script:OpenCodeDb $dbSnapshot 2>&1)
        }
        if (-not (Test-Path -LiteralPath $dbSnapshot)) {
            try {
                Copy-Item -LiteralPath $script:OpenCodeDb -Destination $dbSnapshot -Force
                Write-Host '[!] Database snapshot taken with a plain file copy (Python unavailable).' -ForegroundColor Yellow
            } catch {
                Write-Host '[!] Could not snapshot database; update rollback will not restore DB.' -ForegroundColor Yellow
            }
        }
    }
    Write-Utf8NoBom -Path (Join-Path $dir 'version.txt') -Text ((Get-InstalledVersion) + "`n")
    Write-Utf8NoBom -Path (Join-Path $dir 'created_at.txt') -Text ((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') + "`n")
    return $dir
}

function Prune-UpdateBackups {
    param([int]$Keep = 2)
    if (-not (Test-Path -LiteralPath $script:BackupRoot)) { return }
    $dirs = @(Get-ChildItem -LiteralPath $script:BackupRoot -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'update-*' } | Sort-Object Name -Descending)
    if ($dirs.Count -le $Keep) { return }
    for ($i = $Keep; $i -lt $dirs.Count; $i++) {
        try { Remove-Item -LiteralPath $dirs[$i].FullName -Recurse -Force -ErrorAction Stop } catch { }
    }
}

function Restore-UpdateSnapshot {
    param([string]$SnapshotDir)
    if (-not (Test-Path -LiteralPath $SnapshotDir)) {
        Write-Host '[!] Snapshot directory missing; cannot roll back.' -ForegroundColor Yellow
        return
    }
    $map = @(
        @((Join-Path $SnapshotDir 'opencode.jsonc'), $script:OpenCodeConfig),
        @((Join-Path $SnapshotDir 'tui.json'), (Join-Path $script:ConfigDir 'tui.json')),
        @((Join-Path $SnapshotDir 'auth.json'), (Join-Path $script:ConfigDir 'auth.json')),
        @((Join-Path $SnapshotDir 'proxy-config.json'), $script:ProxyConfig),
        @((Join-Path $SnapshotDir 'bridge-config.json'), $script:BridgeConfig)
    )
    foreach ($entry in $map) {
        if (Test-Path -LiteralPath $entry[0]) {
            $parent = Split-Path -Parent $entry[1]
            if ($parent -and -not (Test-Path -LiteralPath $parent)) {
                [void](New-Item -ItemType Directory -Force -Path $parent)
            }
            Copy-Item -LiteralPath $entry[0] -Destination $entry[1] -Force
        }
    }
    $dbSnapshot = Join-Path $SnapshotDir 'opencode.db'
    if (Test-Path -LiteralPath $dbSnapshot) {
        $python = Get-PythonExe
        $restored = $false
        if ($python -and (Test-Path -LiteralPath $script:DbTools)) {
            [void](& $python $script:DbTools restore $dbSnapshot $script:OpenCodeDb 2>&1)
            $restored = ($LASTEXITCODE -eq 0)
        }
        if (-not $restored) {
            try {
                $parent = Split-Path -Parent $script:OpenCodeDb
                if ($parent -and -not (Test-Path -LiteralPath $parent)) {
                    [void](New-Item -ItemType Directory -Force -Path $parent)
                }
                Copy-Item -LiteralPath $dbSnapshot -Destination $script:OpenCodeDb -Force
                foreach ($suffix in @('-wal', '-shm')) {
                    $sidecar = $script:OpenCodeDb + $suffix
                    if (Test-Path -LiteralPath $sidecar) {
                        Remove-Item -LiteralPath $sidecar -Force -ErrorAction SilentlyContinue
                    }
                }
            } catch { }
        }
    }
}

function Get-InstallerFiles {
    param(
        [string]$Version,
        [string]$DestDir
    )
    $tag = Get-ReleaseTag -Version $Version
    $repo = $script:Repo
    $bases = @(
        @{ Base = "https://raw.githubusercontent.com/$repo/$tag"; Ref = $tag },
        @{ Base = "https://cdn.jsdelivr.net/gh/$repo@$tag"; Ref = $tag },
        @{ Base = "https://raw.githubusercontent.com/$repo/main"; Ref = 'main' }
    )
    $installerPath = Join-Path $DestDir 'install.ps1'
    $hashPath = Join-Path $DestDir 'install.ps1.sha256'
    foreach ($source in $bases) {
        try {
            $base = [string]$source['Base']
            Invoke-DownloadFile -Url ($base + '/install.ps1') -OutFile $installerPath -Attempts 1 -TimeoutSec 90
            Invoke-DownloadFile -Url ($base + '/install.ps1.sha256') -OutFile $hashPath -Attempts 1 -TimeoutSec 30
            $text = [System.IO.File]::ReadAllText($hashPath).Trim()
            $match = [regex]::Match($text, '^([0-9a-fA-F]{64})\b')
            if (-not $match.Success) { continue }
            $expected = $match.Groups[1].Value.ToLowerInvariant()
            $actual = (Get-FileHash -LiteralPath $installerPath -Algorithm SHA256).Hash.ToLowerInvariant()
            if ($actual -ne $expected) {
                Write-Host '[!] Installer checksum mismatch; trying next source.' -ForegroundColor Yellow
                continue
            }
            return [pscustomobject]@{
                Path = $installerPath
                Ref = [string]$source['Ref']
            }
        } catch {
            continue
        }
    }
    return $null
}

function Invoke-UpdateApply {
    if (Get-OpenCodeCliProcess) {
        Write-Host '[-] Close OpenCode before updating.' -ForegroundColor Red
        return 1
    }

    $checkCode = Invoke-UpdateCheck
    if ($checkCode -eq 1) { return 1 }
    $latest = $script:LastLatest
    if (-not $latest) {
        $state = Read-UpdateState
        if ($state -and $state.latest) { $latest = [string]$state.latest }
    }
    if (-not $latest) {
        Write-Host '[-] Could not determine latest version.' -ForegroundColor Red
        return 1
    }
    $installed = Get-InstalledVersion
    if ($checkCode -eq 0 -and -not $script:Force) {
        Write-Host "[+] Already up to date ($installed)." -ForegroundColor Green
        return 0
    }

    Write-Host "[*] Updating $installed -> $latest ..."
    $proxyScript = Join-Path $PSScriptRoot 'proxy.ps1'
    $bridgeScript = Join-Path $PSScriptRoot 'bridge.ps1'
    if (Test-Path -LiteralPath $proxyScript) {
        [void](Invoke-ChildPowerShell -ScriptPath $proxyScript -ScriptArgs @('stop'))
    }
    if (Test-Path -LiteralPath $bridgeScript) {
        [void](Invoke-ChildPowerShell -ScriptPath $bridgeScript -ScriptArgs @('stop'))
    }

    $snapshot = New-UpdateSnapshot
    Write-Host "[*] Snapshot: $snapshot"
    $tempDir = Join-Path $env:TEMP ('tawan-update-' + [Guid]::NewGuid().ToString('N'))
    [void](New-Item -ItemType Directory -Force -Path $tempDir)
    try {
        $installer = Get-InstallerFiles -Version $latest -DestDir $tempDir
        if (-not $installer) {
            Write-Host '[-] Could not download a verified installer.' -ForegroundColor Red
            return 1
        }
        $tag = Get-ReleaseTag -Version $latest
        $installerRef = [string]$installer.Ref
        if (-not $installerRef) { $installerRef = $tag }
        Write-Host "[*] Running installer from ref $installerRef ..."
        $installCode = Invoke-ChildPowerShell -ScriptPath $installer.Path -ScriptArgs @('-SourceRef', $installerRef)
        $info = Get-InstalledInfo
        $verified = ($installCode -eq 0) -and $info -and ([string]$info.version -eq $latest)
        if (-not $verified) {
            Write-Host "[!] Update failed (installer exit $installCode, installed version '$($info.version)')." -ForegroundColor Red
            Write-Host '[*] Rolling back configuration and database snapshot...' -ForegroundColor Yellow
            Restore-UpdateSnapshot -SnapshotDir $snapshot
            return 1
        }
        Write-UpdateState -Installed $latest -Latest $latest -CheckedAt ([DateTimeOffset]::UtcNow.ToUnixTimeSeconds()) -Skipped $null
        Prune-UpdateBackups -Keep 2
        Write-Host "[+] Updated to $latest." -ForegroundColor Green
        return 0
    } finally {
        Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

switch ($action) {
    'check' {
        $rc = Invoke-UpdateCheck
        exit ([int]$rc)
    }
    'status' {
        exit (Show-UpdateStatus)
    }
    'skip' {
        exit (Invoke-UpdateSkip)
    }
    'apply' {
        exit (Invoke-UpdateApply)
    }
    default {
        Write-Host 'Usage: opencode update {check|status|apply|skip} [--quiet] [--respect-skip] [--force]' -ForegroundColor Red
        exit 1
    }
}
