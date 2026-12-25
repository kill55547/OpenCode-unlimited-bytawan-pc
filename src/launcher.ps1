# tawan opencode unlimited PC - launcher and command router
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')
. (Join-Path $PSScriptRoot 'config.ps1')

function Get-BridgeKey {
    $envKey = [Environment]::GetEnvironmentVariable('OPENROUTER_API_KEY')
    if ($envKey) { return $envKey.Trim() }
    if (Test-Path -LiteralPath $script:BridgeConfig) {
        try {
            $cfg = ConvertFrom-JsoncFile -Path $script:BridgeConfig
            if ($cfg -is [System.Collections.IDictionary] -and $cfg['default_api_key']) {
                return ([string]$cfg['default_api_key']).Trim()
            }
        } catch { }
    }
    return ''
}

function Save-BridgeApiKey {
    param([string]$Key)
    $cfg = Get-DefaultBridgeConfig
    if (Test-Path -LiteralPath $script:BridgeConfig) {
        try {
            $existing = ConvertFrom-JsoncFile -Path $script:BridgeConfig
            if ($existing -is [System.Collections.IDictionary]) {
                $cfg = Merge-Deep -Base $cfg -Override $existing
            }
        } catch { }
    }
    $cfg['default_api_key'] = $Key
    Write-JsonFile -Path $script:BridgeConfig -Object $cfg
}

function Start-ModeServices {
    param([int]$Mode)
    $proxyScript = Join-Path $PSScriptRoot 'proxy.ps1'
    if (-not (Test-Path -LiteralPath $proxyScript)) {
        Write-Host "[!] Proxy script not found: $proxyScript" -ForegroundColor Red
        return $false
    }
    $proxyCode = Invoke-ChildPowerShell -ScriptPath $proxyScript -ScriptArgs @('start')
    if ($proxyCode -ne 0) {
        Write-Host '[-] Unlimited Proxy failed to start.' -ForegroundColor Red
        return $false
    }
    if ($Mode -ne 2) { return $true }

    $key = Get-BridgeKey
    if (-not $key) {
        if ([Console]::IsInputRedirected) {
            Write-Host '[!] OpenRouter API key required for Mode 2. Set OPENROUTER_API_KEY or edit bridge config.' -ForegroundColor Red
            return $false
        }
        Write-Host ''
        Write-Host '[!] OpenRouter API Key required for Mode 2.' -ForegroundColor Yellow
        $entered = Read-Host 'OpenRouter API key (sk-or-v1-...)'
        if ($entered) { $entered = $entered.Trim() }
        if (-not $entered -or $entered -notmatch '^sk-or-v1-[A-Za-z0-9_-]{16,}$') {
            Write-Host '[-] Invalid OpenRouter API key format.' -ForegroundColor Red
            return $false
        }
        Save-BridgeApiKey -Key $entered
        Write-Host '[+] OpenRouter API key saved.' -ForegroundColor Green
        $key = $entered
    }

    $bridgeScript = Join-Path $PSScriptRoot 'bridge.ps1'
    if (-not (Test-Path -LiteralPath $bridgeScript)) {
        Write-Host "[!] Bridge script not found: $bridgeScript" -ForegroundColor Red
        return $false
    }
    $bridgeCode = Invoke-ChildPowerShell -ScriptPath $bridgeScript -ScriptArgs @('start')
    if ($bridgeCode -ne 0) {
        Write-Host '[-] OpenRouter Bridge failed to start.' -ForegroundColor Red
        return $false
    }
    return $true
}

function Start-OpenCodeCli {
    param(
        [int]$Mode,
        [string[]]$Arguments = @()
    )
    if (-not (Test-Path -LiteralPath $script:OpenCodeExe)) {
        Write-Host "[!] OpenCode CLI not found: $($script:OpenCodeExe)" -ForegroundColor Red
        Write-Host "    Run the installer again or 'opencode repair'." -ForegroundColor Yellow
        return 1
    }
    if (-not (Start-ModeServices -Mode $Mode)) { return 1 }
    $env:OPENCODE_DISABLE_AUTOUPDATE = 'true'
    if ($Arguments -and $Arguments.Count -gt 0) {
        & $script:OpenCodeExe @Arguments
    } else {
        & $script:OpenCodeExe
    }
    if ($null -eq $LASTEXITCODE) { return 0 }
    return [int]$LASTEXITCODE
}

function Show-UpdateNudge {
    if ($env:OPENCODE_NO_UPDATE_CHECK -eq '1') { return }
    if (Test-Path -LiteralPath $script:NoUpdateCheckFile) { return }
    $installed = Get-InstalledVersion
    $updateScript = Join-Path $PSScriptRoot 'update.ps1'
    if (-not (Test-Path -LiteralPath $updateScript)) { return }
    $state = Read-UpdateState
    $fresh = $false
    if ($state -and $state.latest -and $state.checked_at) {
        try {
            $age = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() - [int64]$state.checked_at
            if ($age -ge 0 -and $age -lt 86400) { $fresh = $true }
        } catch { }
    }
    if (-not $fresh) {
        [void](Invoke-ChildPowerShell -ScriptPath $updateScript -ScriptArgs @('check', '--quiet', '--respect-skip'))
        $state = Read-UpdateState
    }
    if (-not $state -or -not $state.latest) { return }
    $latest = [string]$state.latest
    if ($state.skipped_version -and ([string]$state.skipped_version -eq $latest)) { return }
    if (Test-VersionGreater -Candidate $latest -Current $installed) {
        Write-Host "[*] Update available: $installed -> $latest. Run 'opencode update apply' to install." -ForegroundColor Yellow
    }
}

function Show-Menu {
    $installed = Get-InstalledVersion
    Show-UpdateNudge
    while ($true) {
        Write-Host ''
        Write-Host '  tawan opencode unlimited - PC' -ForegroundColor Cyan
        Write-Host "  version $installed" -ForegroundColor DarkGray
        Write-Host '  ------------------------------------------------'
        Write-Host '  [1] Unlimited Proxy Mode   (free models, :8080)'
        Write-Host '  [2] Dual Gateway Mode      (+ OpenRouter, :8085)'
        Write-Host '  [D] Doctor / repair'
        Write-Host '  [B] Backup list'
        Write-Host '  [U] Update installer'
        Write-Host '  [Q] Quit'
        $choice = (Read-Host '  Select').Trim().ToLowerInvariant()
        switch ($choice) {
            '1' { return (Start-OpenCodeCli -Mode 1 -Arguments @()) }
            '2' { return (Start-OpenCodeCli -Mode 2 -Arguments @()) }
            'd' {
                [void](Invoke-ChildPowerShell -ScriptPath (Join-Path $PSScriptRoot 'doctor.ps1') -ScriptArgs @())
            }
            'b' {
                [void](Invoke-ChildPowerShell -ScriptPath (Join-Path $PSScriptRoot 'backup.ps1') -ScriptArgs @('list'))
            }
            'u' {
                [void](Invoke-ChildPowerShell -ScriptPath (Join-Path $PSScriptRoot 'update.ps1') -ScriptArgs @('apply'))
            }
            'q' { return 0 }
            '' { }
            default { Write-Host '  Invalid choice.' -ForegroundColor Yellow }
        }
    }
}

function Invoke-ConfigCommand {
    param([string[]]$Options)
    $sub = 'validate'
    if ($Options -and $Options.Count -gt 0) { $sub = ([string]$Options[0]).ToLowerInvariant() }
    switch ($sub) {
        'path' {
            Write-Output $script:OpenCodeConfig
            return 0
        }
        'validate' {
            $report = Test-OpenCodeConfigFile -Path $script:OpenCodeConfig
            if (-not $report['Valid']) {
                Write-Host "INVALID: $($script:OpenCodeConfig) ($($report['Error']))" -ForegroundColor Red
                return 2
            }
            $missing = @($report['MissingModels'])
            if ($missing.Count -gt 0) {
                Write-Host "INVALID: missing models: $($missing -join ', ')" -ForegroundColor Red
                return 2
            }
            if ($report['HasSubq']) {
                Write-Host 'INVALID: removed model subq-savant-1.4-free is still present' -ForegroundColor Red
                return 2
            }
            Write-Host "VALID: $($script:OpenCodeConfig)"
            return 0
        }
        'check' {
            return (Invoke-ConfigCommand -Options @('validate'))
        }
        default {
            Write-Host 'Usage: opencode config {validate|path}' -ForegroundColor Red
            return 1
        }
    }
}

function Invoke-RouteCommand {
    param(
        [string]$Name,
        [string[]]$Options
    )
    $target = $null
    $childArgs = @()
    switch ($Name) {
        'config' {
            return (Invoke-ConfigCommand -Options $Options)
        }
        'db' {
            $target = 'backup.ps1'
            $childArgs = @('db') + @($Options)
        }
        'backup' {
            $target = 'backup.ps1'
            $childArgs = @($Options)
        }
        'doctor' {
            $target = 'doctor.ps1'
            $mapped = @()
            foreach ($opt in $Options) {
                if ($opt -eq '--fix') { $mapped += '-Fix' }
                elseif ($opt -eq '--json') { $mapped += '-Json' }
                else { $mapped += $opt }
            }
            $childArgs = $mapped
        }
        'repair' {
            $target = 'doctor.ps1'
            $childArgs = @('-Fix') + @($Options)
        }
        'update' {
            $target = 'update.ps1'
            $childArgs = @($Options)
        }
        'uninstall' {
            $target = 'uninstall.ps1'
            $mapped = @()
            foreach ($opt in $Options) {
                if ($opt -eq '--yes' -or $opt -eq '-y') { $mapped += '-Yes' }
                elseif ($opt -eq '--purge') { $mapped += '-Purge' }
                else { $mapped += $opt }
            }
            $childArgs = $mapped
        }
        'kill' {
            $target = 'proxy.ps1'
            $childArgs = @('kill')
        }
        default { return 1 }
    }
    $path = Join-Path $PSScriptRoot $target
    if (-not (Test-Path -LiteralPath $path)) {
        Write-Host "[!] Script not found: $path" -ForegroundColor Red
        return 1
    }
    return (Invoke-ChildPowerShell -ScriptPath $path -ScriptArgs $childArgs)
}

$allArgs = @($args)
if ($allArgs.Count -gt 0) {
    $first = ([string]$allArgs[0]).ToLowerInvariant()
    if (@('config', 'db', 'backup', 'doctor', 'repair', 'update', 'uninstall', 'kill') -contains $first) {
        $routeRest = @()
        if ($allArgs.Count -gt 1) { $routeRest = @($allArgs[1..($allArgs.Count - 1)]) }
        $routeCode = Invoke-RouteCommand -Name $first -Options $routeRest
        exit ([int]$routeCode)
    }
}

$selectedMode = $null
$passthrough = New-Object System.Collections.ArrayList
$i = 0
while ($i -lt $allArgs.Count) {
    $arg = [string]$allArgs[$i]
    if ($arg -eq '--mode' -or $arg -eq '-m') {
        if (($i + 1) -ge $allArgs.Count) {
            Write-Host '[-] Missing value for --mode (use 1 or 2).' -ForegroundColor Red
            exit 1
        }
        $selectedMode = [string]$allArgs[$i + 1]
        $i += 2
        continue
    }
    if ($arg -match '^--mode=(.+)$') {
        $selectedMode = $Matches[1]
        $i += 1
        continue
    }
    if ($arg -eq '-1') { $selectedMode = '1'; $i += 1; continue }
    if ($arg -eq '-2') { $selectedMode = '2'; $i += 1; continue }
    [void]$passthrough.Add($allArgs[$i])
    $i += 1
}

if (-not $selectedMode) {
    $envMode = [Environment]::GetEnvironmentVariable('OPENCODE_MODE')
    if ($envMode) { $selectedMode = $envMode.Trim() }
}

$hasExplicitMode = $false
if ($selectedMode) {
    $hasExplicitMode = $true
    if ($selectedMode -notin @('1', '2')) {
        Write-Host "[-] Invalid mode: $selectedMode (use 1 or 2)." -ForegroundColor Red
        exit 1
    }
} elseif ($passthrough.Count -gt 0) {
    $selectedMode = '1'
    $hasExplicitMode = $true
}

if (-not $hasExplicitMode) {
    $menuCode = Show-Menu
    exit ([int]$menuCode)
}

$modeValue = [int]$selectedMode
$passArgs = @()
if ($passthrough.Count -gt 0) { $passArgs = @($passthrough) }
$launchCode = Start-OpenCodeCli -Mode $modeValue -Arguments $passArgs
exit ([int]$launchCode)
