# tawan opencode unlimited PC - uninstaller
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

$script:AssumeYes = $false
$script:Purge = $false
foreach ($rawArg in $args) {
    $arg = ([string]$rawArg).ToLowerInvariant()
    switch ($arg) {
        '-yes' { $script:AssumeYes = $true }
        '--yes' { $script:AssumeYes = $true }
        '-y' { $script:AssumeYes = $true }
        '-purge' { $script:Purge = $true }
        '--purge' { $script:Purge = $true }
        default {
            Write-Host "[-] Unknown option: $rawArg" -ForegroundColor Red
            Write-Host 'Usage: opencode uninstall [-Yes] [-Purge]' -ForegroundColor Red
            exit 1
        }
    }
}

function Remove-PathSafe {
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $true }
    try {
        Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop
        return $true
    } catch {
        Write-Host "[!] Failed to remove $Path : $($_.Exception.Message)" -ForegroundColor Yellow
        return $false
    }
}

function Test-DirectoryEmpty {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    $items = @(Get-ChildItem -LiteralPath $Path -Force -ErrorAction SilentlyContinue)
    return ($items.Count -eq 0)
}

$runningCli = Get-OpenCodeCliProcess
if ($runningCli) {
    Write-Host '[-] OpenCode is running. Close it before uninstalling.' -ForegroundColor Red
    exit 1
}

if (-not $script:AssumeYes) {
    try {
        if ($script:Purge) {
            Write-Host '[!] Purge also removes OpenCode configs, proxy/bridge configs, session DB/data, and backups.' -ForegroundColor Yellow
            Write-Host "    Config: $($script:ConfigDir)"
            Write-Host "    Data  : $($script:DataDir)"
            Write-Host "    Backup: $($script:BackupRoot)"
            $answer = Read-Host 'Type PURGE to uninstall and delete everything'
            if ($answer -cne 'PURGE') {
                Write-Host '[*] Aborted.'
                exit 1
            }
        } else {
            $answer = Read-Host 'Type YES to uninstall tawan opencode unlimited'
            if ($answer -notmatch '^(?i)y(es)?$') {
                Write-Host '[*] Aborted.'
                exit 1
            }
        }
    } catch {
        Write-Host '[*] No confirmation input available; aborted.' -ForegroundColor Yellow
        exit 1
    }
}

Write-Host '[*] Stopping services...'
try { Remove-ProxyAutoStart } catch { }
foreach ($entry in @(
    @('proxy.ps1', @('stop')),
    @('bridge.ps1', @('stop'))
)) {
    $scriptPath = Join-Path $script:BinDir $entry[0]
    if (Test-Path -LiteralPath $scriptPath) {
        try {
            [void](Invoke-ChildPowerShell -ScriptPath $scriptPath -ScriptArgs $entry[1])
        } catch { }
    }
}
$engine = Get-EngineProcess
if ($engine) {
    try { Stop-Process -Id $engine.Id -Force -ErrorAction SilentlyContinue } catch { }
}
$bridge = Get-BridgeProcess
if ($bridge) {
    try { Stop-Process -Id $bridge.Id -Force -ErrorAction SilentlyContinue } catch { }
}

$ok = $true
Write-Host '[*] Removing PATH entry...'
try { Remove-UserPathEntry -Directory $script:BinDir } catch {
    Write-Host "[!] Could not update User PATH: $($_.Exception.Message)" -ForegroundColor Yellow
    $ok = $false
}

if ($script:Purge) {
    Write-Host '[*] Removing installed files, configs, data, and backups...'
    $targets = @(
        $script:ConfigDir,
        $script:DataDir,
        $script:ProxyDir,
        $script:BridgeConfigDir,
        $script:BridgeScriptDir,
        $script:BridgeStateDir,
        $script:BackupRoot,
        $script:InstallRoot
    )
    $seen = @{}
    foreach ($target in $targets) {
        if (-not $target) { continue }
        $key = $target.ToLowerInvariant()
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true
        if (-not (Remove-PathSafe -Path $target)) { $ok = $false }
    }
    if ($ok) {
        Write-Host '[+] Uninstalled and purged all tawan opencode unlimited files.' -ForegroundColor Green
    }
} else {
    Write-Host '[*] Removing installed binaries, scripts, wrappers, and runtime state...'
    if (-not (Remove-PathSafe -Path $script:BinDir)) { $ok = $false }
    if (-not (Remove-PathSafe -Path $script:StateDir)) { $ok = $false }
    if (-not (Remove-PathSafe -Path $script:BridgeStateDir)) { $ok = $false }
    if (Test-Path -LiteralPath $script:BridgeScript) {
        if (-not (Remove-PathSafe -Path $script:BridgeScript)) { $ok = $false }
    }
    if ((Test-Path -LiteralPath $script:BridgeScriptDir) -and (Test-DirectoryEmpty -Path $script:BridgeScriptDir)) {
        if (-not (Remove-PathSafe -Path $script:BridgeScriptDir)) { $ok = $false }
    }
    if ((Test-Path -LiteralPath $script:InstallRoot) -and (Test-DirectoryEmpty -Path $script:InstallRoot)) {
        if (-not (Remove-PathSafe -Path $script:InstallRoot)) { $ok = $false }
    }
    if ($ok) {
        Write-Host '[+] Uninstalled binaries, scripts, wrappers, and runtime state.' -ForegroundColor Green
        Write-Host '[*] Preserved user data (removed only by opencode uninstall --purge):'
        Write-Host "    Config : $($script:OpenCodeConfig)"
        Write-Host "    Proxy  : $($script:ProxyConfig)"
        Write-Host "    Bridge : $($script:BridgeConfig)"
        Write-Host "    Data   : $($script:DataDir)"
        Write-Host "    Backup : $($script:BackupRoot)"
    }
}

if (-not $ok) {
    Write-Host '[-] Uninstall completed with errors; some files may still be locked or in use.' -ForegroundColor Red
    exit 1
}
exit 0
