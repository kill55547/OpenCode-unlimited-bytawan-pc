# tawan opencode unlimited PC - OpenRouter bridge manager
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

$LogFile = Join-Path $script:BridgeStateDir 'bridge.log'
$OutLog = Join-Path $script:BridgeStateDir 'bridge.out.log'
$ErrLog = Join-Path $script:BridgeStateDir 'bridge.err.log'
$MaxLogBytes = 5242880
$LogKeep = 3

function Rotate-BridgeLogFile {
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

function Show-BridgeLogTail {
    param([int]$Lines = 40)
    foreach ($path in @($LogFile, $ErrLog, $OutLog)) {
        if (Test-Path -LiteralPath $path) {
            $text = Get-Content -LiteralPath $path -Tail $Lines -ErrorAction SilentlyContinue
            if ($text) {
                Write-Host "--- $path ---"
                $text | ForEach-Object { Write-Host $_ }
            }
        }
    }
}

function Start-BridgeInternal {
    if (Test-Health -Url $script:BridgeUrl -TimeoutSec 2) {
        Write-Host '[+] OpenRouter Bridge already running on 127.0.0.1:8085.'
        return $true
    }
    $existing = Get-BridgeProcess
    if ($existing) {
        if (Wait-Health -Url $script:BridgeUrl -TimeoutSeconds 10) {
            Write-Host "[+] OpenRouter Bridge is running (PID $($existing.Id))."
            return $true
        }
        Stop-BridgeInternal
    }
    if (-not (Test-Path -LiteralPath $script:BridgeScript)) {
        Write-Host "[!] Bridge script not found: $($script:BridgeScript)" -ForegroundColor Red
        return $false
    }
    $python = Get-PythonExe
    if (-not $python) {
        Write-Host '[!] Python 3 is required for Mode 2 (OpenRouter Bridge).' -ForegroundColor Red
        Write-Host '    Install Python 3 from https://www.python.org/downloads/windows/ and enable "Add python.exe to PATH".'
        return $false
    }
    [void](New-Item -ItemType Directory -Force -Path $script:BridgeStateDir)
    Rotate-BridgeLogFile -Path $LogFile
    Rotate-BridgeLogFile -Path $OutLog
    Rotate-BridgeLogFile -Path $ErrLog
    $argLine = '-u "' + $script:BridgeScript + '"'
    try {
        $proc = Start-Process -FilePath $python -ArgumentList $argLine -WorkingDirectory $script:BridgeConfigDir -RedirectStandardOutput $OutLog -RedirectStandardError $ErrLog -WindowStyle Hidden -PassThru
    } catch {
        Write-Host "[!] Failed to start bridge: $($_.Exception.Message)" -ForegroundColor Red
        return $false
    }
    Write-Utf8NoBom -Path $script:BridgePidFile -Text ([string]$proc.Id)
    Write-Host "[*] Starting OpenRouter Bridge (PID $($proc.Id)) on 127.0.0.1:8085..."
    if (Wait-Health -Url $script:BridgeUrl -TimeoutSeconds 15) {
        Write-Host '[+] OpenRouter Bridge ready.' -ForegroundColor Green
        return $true
    }
    Write-Host '[!] OpenRouter Bridge did not become healthy within 15s.' -ForegroundColor Red
    Stop-BridgeInternal
    Show-BridgeLogTail -Lines 20
    return $false
}

function Stop-BridgeInternal {
    $proc = Get-BridgeProcess
    if ($proc) {
        try { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue } catch { }
    }
    Remove-Item -LiteralPath $script:BridgePidFile -Force -ErrorAction SilentlyContinue
}

function Show-BridgeStatus {
    $health = $null
    try { $health = Invoke-RestMethod -Uri ($script:BridgeUrl + '/healthz') -TimeoutSec 2 } catch { }
    if ($health) {
        $proc = Get-BridgeProcess
        $pidText = if ($proc) { [string]$proc.Id } else { 'unknown' }
        $egress = 'unknown'
        if ($health.active_egress) { $egress = [string]$health.active_egress }
        $target = 'unknown'
        if ($health.target) { $target = [string]$health.target }
        Write-Host '[+] OpenRouter Bridge: RUNNING' -ForegroundColor Green
        Write-Host "    PID    : $pidText"
        Write-Host "    Local  : $($script:BridgeUrl)/v1"
        Write-Host "    Target : $target"
        Write-Host "    Egress : $egress"
    } else {
        Write-Host '[-] OpenRouter Bridge: STOPPED / UNREACHABLE'
    }
}

function Invoke-BridgeTest {
    param([string]$Model = 'anthropic/claude-3.7-sonnet')
    if (-not (Test-Health -Url $script:BridgeUrl -TimeoutSec 2)) {
        Write-Host '[-] Bridge is not running. Start it with: openrouter-bridge start' -ForegroundColor Red
        return $false
    }
    $body = @{
        model = $Model
        messages = @(@{ role = 'user'; content = 'Reply with exactly: OK' })
        max_tokens = 16
        stream = $false
    } | ConvertTo-Json -Depth 5
    try {
        $resp = Invoke-RestMethod -Uri ($script:BridgeUrl + '/v1/chat/completions') -Method Post -Headers @{ 'Content-Type' = 'application/json' } -Body $body -TimeoutSec 180
        $text = ''
        if ($resp -and $resp.choices -and $resp.choices.Count -gt 0) {
            $text = [string]$resp.choices[0].message.content
        }
        Write-Host "[+] $Model -> $($text.Trim())" -ForegroundColor Green
        return $true
    } catch {
        Write-Host "[-] Bridge test failed: $($_.Exception.Message)" -ForegroundColor Red
        return $false
    }
}

$cmd = 'status'
$rest = @()
if ($args.Count -gt 0) {
    $cmd = [string]$args[0]
    if ($args.Count -gt 1) { $rest = @($args[1..($args.Count - 1)]) }
}

switch ($cmd.ToLowerInvariant()) {
    'start' {
        if (Start-BridgeInternal) { exit 0 } else { exit 1 }
    }
    'stop' {
        Stop-BridgeInternal
        Write-Host '[+] OpenRouter Bridge stopped.'
        exit 0
    }
    'restart' {
        Stop-BridgeInternal
        Start-Sleep -Milliseconds 300
        if (Start-BridgeInternal) { exit 0 } else { exit 1 }
    }
    'status' {
        Show-BridgeStatus
        exit 0
    }
    'test' {
        $model = 'anthropic/claude-3.7-sonnet'
        if ($rest.Count -gt 0) { $model = $rest[0] }
        if (Invoke-BridgeTest -Model $model) { exit 0 } else { exit 1 }
    }
    'logs' {
        $lines = 60
        $follow = $false
        foreach ($opt in $rest) {
            if ($opt -eq '-f' -or $opt -eq '--follow') { $follow = $true }
            elseif ($opt -match '^\d+$') { $lines = [int]$opt }
        }
        if (Test-Path -LiteralPath $LogFile) {
            if ($follow) { Get-Content -LiteralPath $LogFile -Tail $lines -Wait }
            else { Get-Content -LiteralPath $LogFile -Tail $lines }
        } else {
            Show-BridgeLogTail -Lines $lines
        }
        exit 0
    }
    default {
        Write-Host 'Usage: openrouter-bridge {start|stop|restart|status|test [model]|logs [-f] [lines]}'
        exit 1
    }
}
