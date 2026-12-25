# tawan opencode unlimited PC - proxy manager
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

$LogFile = Join-Path $script:ProxyDir 'proxy.log'
$LogErrFile = Join-Path $script:ProxyDir 'proxy.err.log'
$WatchdogLog = Join-Path $script:ProxyDir 'watchdog.log'
$WatchdogDisabled = Join-Path $script:ProxyDir 'watchdog.disabled'
$WatchdogLock = Join-Path $script:ProxyDir 'watchdog.lock'
$MaxLogBytes = 5242880
$LogKeep = 3

function Rotate-LogFile {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return }
    try {
        $item = Get-Item -LiteralPath $Path
        if ($item.Length -lt $MaxLogBytes) { return }
        for ($i = $LogKeep; $i -ge 1; $i--) {
            if ($i -eq 1) {
                Copy-Item -LiteralPath $Path -Destination ($Path + '.1') -Force
            } else {
                $prev = $Path + '.' + ($i - 1)
                if (Test-Path -LiteralPath $prev) {
                    Move-Item -LiteralPath $prev -Destination ($Path + '.' + $i) -Force
                }
            }
        }
        Clear-Content -LiteralPath $Path -ErrorAction SilentlyContinue
    } catch { }
}

function Show-ProxyLogTail {
    param([int]$Lines = 20)
    foreach ($path in @($LogErrFile, $LogFile)) {
        if (Test-Path -LiteralPath $path) {
            $text = Get-Content -LiteralPath $path -Tail $Lines -ErrorAction SilentlyContinue
            if ($text) {
                Write-Host "--- $path ---"
                $text | ForEach-Object { Write-Host $_ }
            }
        }
    }
}

function Start-ProxyInternal {
    param([switch]$FromWatchdog)
    if (-not $FromWatchdog -and (Test-Path -LiteralPath $WatchdogDisabled)) {
        Remove-Item -LiteralPath $WatchdogDisabled -Force -ErrorAction SilentlyContinue
    }
    if (Test-Health -Url $script:ProxyUrl -TimeoutSec 2) {
        Write-Host '[+] Unlimited Proxy already running on 127.0.0.1:8080.'
        Start-WatchdogInternal
        return $true
    }
    $existing = Get-EngineProcess
    if ($existing) {
        if (Wait-Health -Url $script:ProxyUrl -TimeoutSeconds 10) {
            Write-Host "[+] Unlimited Proxy is running (PID $($existing.Id))."
            Start-WatchdogInternal
            return $true
        }
        Stop-ProxyInternal
    }
    if (-not (Test-Path -LiteralPath $script:EngineExe)) {
        Write-Host "[!] Engine not found: $($script:EngineExe)" -ForegroundColor Red
        return $false
    }
    if (-not (Test-Path -LiteralPath $script:ProxyConfig)) {
        Write-Host "[!] Proxy config not found: $($script:ProxyConfig)" -ForegroundColor Red
        return $false
    }
    [void](New-Item -ItemType Directory -Force -Path $script:ProxyDir)
    Rotate-LogFile -Path $LogFile
    Rotate-LogFile -Path $LogErrFile
    $argLine = '-config "' + $script:ProxyConfig + '"'
    try {
        $proc = Start-Process -FilePath $script:EngineExe -ArgumentList $argLine -WorkingDirectory $script:ProxyDir -RedirectStandardOutput $LogFile -RedirectStandardError $LogErrFile -WindowStyle Hidden -PassThru
    } catch {
        Write-Host "[!] Failed to start opencode2api: $($_.Exception.Message)" -ForegroundColor Red
        return $false
    }
    Write-Utf8NoBom -Path $script:ProxyPidFile -Text ([string]$proc.Id)
    Write-Host "[*] Starting Unlimited Proxy (PID $($proc.Id)) on 127.0.0.1:8080..."
    if (Wait-Health -Url $script:ProxyUrl -TimeoutSeconds 60) {
        Write-Host '[+] Unlimited Proxy ready.' -ForegroundColor Green
        Start-WatchdogInternal
        return $true
    }
    Write-Host '[!] Proxy did not become healthy within 60s.' -ForegroundColor Red
    Stop-ProxyInternal
    Show-ProxyLogTail -Lines 15
    return $false
}

function Stop-ProxyInternal {
    $procs = @()
    if (Test-Path -LiteralPath $script:ProxyPidFile) {
        try {
            $raw = ([System.IO.File]::ReadAllText($script:ProxyPidFile)).Trim()
            if ($raw -match '^\d+$') {
                $p = Get-Process -Id ([int]$raw) -ErrorAction SilentlyContinue
                if ($p) {
                    $path = $null
                    try { $path = $p.Path } catch { }
                    if ($path -and ($path -ieq $script:EngineExe)) { $procs += $p }
                }
            }
        } catch { }
    }
    try {
        $found = Get-Process -Name 'opencode2api' -ErrorAction SilentlyContinue | Where-Object {
            $path = $null
            try { $path = $_.Path } catch { }
            $path -ieq $script:EngineExe
        }
        foreach ($p in @($found)) { if ($p) { $procs += $p } }
    } catch { }
    $seen = @{}
    foreach ($p in $procs) {
        if ($seen.ContainsKey($p.Id)) { continue }
        $seen[$p.Id] = $true
        try { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } catch { }
    }
    Remove-Item -LiteralPath $script:ProxyPidFile -Force -ErrorAction SilentlyContinue
}

function Get-WatchdogProcess {
    if (-not (Test-Path -LiteralPath $script:WatchdogPidFile)) { return $null }
    try {
        $raw = ([System.IO.File]::ReadAllText($script:WatchdogPidFile)).Trim()
        if ($raw -match '^\d+$') {
            $proc = Get-Process -Id ([int]$raw) -ErrorAction SilentlyContinue
            if ($proc) {
                $cmd = Get-ProcessCommandLine -ProcessId $proc.Id
                if ($cmd -and ($cmd -match '(?i)proxy\.ps1') -and ($cmd -match '(?i)_watchdog')) {
                    return $proc
                }
            }
        }
    } catch { }
    return $null
}

function Start-WatchdogInternal {
    if ($env:OPENCODE_WATCHDOG -eq '0') { return }
    if (Test-Path -LiteralPath $WatchdogDisabled) { return }
    $existing = Get-WatchdogProcess
    if ($existing) { return }
    [void](New-Item -ItemType Directory -Force -Path $script:ProxyDir)
    $argLine = '-NoLogo -NoProfile -ExecutionPolicy Bypass -File "' + $PSCommandPath + '" _watchdog'
    try {
        $proc = Start-Process -FilePath 'powershell.exe' -ArgumentList $argLine -WindowStyle Hidden -PassThru
        Write-Utf8NoBom -Path $script:WatchdogPidFile -Text ([string]$proc.Id)
    } catch { }
}

function Stop-WatchdogInternal {
    $proc = Get-WatchdogProcess
    if ($proc) {
        try { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue } catch { }
    }
    Remove-Item -LiteralPath $script:WatchdogPidFile -Force -ErrorAction SilentlyContinue
}

function Invoke-WatchdogLoop {
    $myPid = $PID
    $delay = 5
    $healthy = 0
    while ($true) {
        Start-Sleep -Seconds 30
        $pidText = ''
        try {
            if (Test-Path -LiteralPath $script:WatchdogPidFile) {
                $pidText = ([System.IO.File]::ReadAllText($script:WatchdogPidFile)).Trim()
            }
        } catch { }
        if ($pidText -ne [string]$myPid) { break }
        if (Test-Path -LiteralPath $WatchdogDisabled) { break }
        if ($env:OPENCODE_WATCHDOG -eq '0') { break }
        if (Test-Health -Url $script:ProxyUrl -TimeoutSec 3) {
            $healthy++
            if ($healthy -ge 3) { $delay = 5 }
            continue
        }
        $healthy = 0
        $stamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
        Add-Content -Path $WatchdogLog -Value "[watchdog] $stamp proxy unhealthy, retry in ${delay}s"
        Start-Sleep -Seconds $delay
        if (-not (Test-Health -Url $script:ProxyUrl -TimeoutSec 3)) {
            $stamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
            Add-Content -Path $WatchdogLog -Value "[watchdog] $stamp restarting proxy"
            [void](Start-ProxyInternal -FromWatchdog)
        }
        $delay = [Math]::Min($delay * 2, 300)
    }
}

function Show-Logs {
    param([string[]]$Options)
    $lines = 60
    $follow = $false
    $watchdog = $false
    foreach ($opt in $Options) {
        if ($opt -eq '-f' -or $opt -eq '--follow') { $follow = $true }
        elseif ($opt -eq 'watchdog' -or $opt -eq '--watchdog') { $watchdog = $true }
        elseif ($opt -match '^\d+$') { $lines = [int]$opt }
    }
    if ($watchdog) {
        $file = $WatchdogLog
    } else {
        $file = $LogFile
    }
    if (-not (Test-Path -LiteralPath $file)) {
        Write-Host "[-] No log file at $file"
        return
    }
    if ($follow) {
        Get-Content -LiteralPath $file -Tail $lines -Wait
        return
    }
    if ($watchdog) {
        Get-Content -LiteralPath $file -Tail $lines
    } else {
        Show-ProxyLogTail -Lines $lines
    }
}

function Invoke-ProxyTest {
    param([string]$Model = 'deepseek-v4.1-flash-free')
    if (-not (Test-Health -Url $script:ProxyUrl -TimeoutSec 2)) {
        Write-Host '[-] Proxy is not running. Start it with: opencode-proxy start' -ForegroundColor Red
        return $false
    }
    $body = @{
        model = $Model
        messages = @(@{ role = 'user'; content = 'Reply with exactly: OK' })
        max_tokens = 16
        stream = $false
    } | ConvertTo-Json -Depth 5
    try {
        $resp = Invoke-RestMethod -Uri ($script:ProxyUrl + '/v1/chat/completions') -Method Post -Headers @{ Authorization = 'Bearer local-test-key'; 'Content-Type' = 'application/json' } -Body $body -TimeoutSec 180
        $text = ''
        if ($resp -and $resp.choices -and $resp.choices.Count -gt 0) {
            $text = [string]$resp.choices[0].message.content
        }
        Write-Host "[+] $Model -> $($text.Trim())" -ForegroundColor Green
        return $true
    } catch {
        Write-Host "[-] Test request failed: $($_.Exception.Message)" -ForegroundColor Red
        return $false
    }
}

function Show-Status {
    $health = $null
    try { $health = Invoke-RestMethod -Uri ($script:ProxyUrl + '/healthz') -TimeoutSec 2 } catch { }
    if ($health) {
        $warp = 'unknown'
        if ($health.warp -and $health.warp.status) { $warp = [string]$health.warp.status }
        $exposed = 'unknown'
        if ($health.models -and $null -ne $health.models.exposed) { $exposed = [string]$health.models.exposed }
        $proc = Get-EngineProcess
        $procText = if ($proc) { [string]$proc.Id } else { 'unknown' }
        Write-Host "[+] Unlimited Proxy: RUNNING" -ForegroundColor Green
        Write-Host "    PID       : $procText"
        Write-Host "    Endpoint  : $($script:ProxyUrl)/v1"
        Write-Host "    Health    : http://127.0.0.1:8080/healthz"
        Write-Host "    Dashboard : http://127.0.0.1:8081"
        Write-Host "    WARP      : $warp"
        Write-Host "    Models    : $exposed exposed"
    } else {
        Write-Host '[-] Unlimited Proxy: STOPPED / UNREACHABLE' -ForegroundColor Red
    }
    $wd = Get-WatchdogProcess
    if ($wd) { Write-Host "[*] Watchdog: RUNNING (PID $($wd.Id))" } else { Write-Host '[*] Watchdog: stopped' }
    if (Test-ProxyAutoStart) { Write-Host '[*] Auto-start: enabled at Windows logon' } else { Write-Host '[*] Auto-start: not configured' }
}

$cmd = 'status'
$rest = @()
if ($args.Count -gt 0) {
    $cmd = [string]$args[0]
    if ($args.Count -gt 1) { $rest = @($args[1..($args.Count - 1)]) }
}

switch ($cmd.ToLowerInvariant()) {
    'start' {
        if (Start-ProxyInternal) { exit 0 } else { exit 1 }
    }
    'stop' {
        Stop-WatchdogInternal
        Stop-ProxyInternal
        Write-Host '[+] Unlimited Proxy stopped.'
        exit 0
    }
    'kill' {
        Stop-WatchdogInternal
        Stop-ProxyInternal
        $bridgeScript = Join-Path $script:BinDir 'bridge.ps1'
        if (Test-Path -LiteralPath $bridgeScript) {
            [void](Invoke-ChildPowerShell -ScriptPath $bridgeScript -ScriptArgs @('stop'))
        }
        Write-Host '[+] Proxy, watchdog, and bridge stopped.'
        exit 0
    }
    'restart' {
        Stop-WatchdogInternal
        Stop-ProxyInternal
        Start-Sleep -Milliseconds 500
        if (Start-ProxyInternal) { exit 0 } else { exit 1 }
    }
    'status' {
        Show-Status
        exit 0
    }
    'test' {
        $model = 'deepseek-v4.1-flash-free'
        if ($rest.Count -gt 0) { $model = $rest[0] }
        if (Invoke-ProxyTest -Model $model) { exit 0 } else { exit 1 }
    }
    'logs' {
        Show-Logs -Options $rest
        exit 0
    }
    'watchdog' {
        if (Test-Path -LiteralPath $WatchdogDisabled) {
            Remove-Item -LiteralPath $WatchdogDisabled -Force -ErrorAction SilentlyContinue
        }
        Start-WatchdogInternal
        $proc = Get-WatchdogProcess
        if ($proc) { Write-Host "[+] Watchdog running (PID $($proc.Id))."; exit 0 }
        Write-Host '[-] Watchdog not started.' -ForegroundColor Red
        exit 1
    }
    'watchdog-stop' {
        Stop-WatchdogInternal
        [void](New-Item -ItemType File -Path $WatchdogDisabled -Force)
        Write-Host '[+] Watchdog stopped and disabled.'
        exit 0
    }
    'watchdog-status' {
        $proc = Get-WatchdogProcess
        if ($proc) { Write-Host "[+] Watchdog running (PID $($proc.Id))." } else { Write-Host '[-] Watchdog stopped.' }
        exit 0
    }
    '_watchdog' {
        Invoke-WatchdogLoop
        exit 0
    }
    default {
        Write-Host 'Usage: opencode-proxy {start|stop|restart|kill|status|test [model]|logs [-f] [lines] [watchdog]|watchdog|watchdog-stop|watchdog-status}'
        exit 1
    }
}
