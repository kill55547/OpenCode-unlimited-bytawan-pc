# tawan opencode unlimited PC - doctor and repair
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')
. (Join-Path $PSScriptRoot 'config.ps1')
. (Join-Path $PSScriptRoot 'binary.ps1')

$script:FixMode = $false
foreach ($arg in $args) {
    switch ([string]$arg) {
        '-Fix' { $script:FixMode = $true }
        '--fix' { $script:FixMode = $true }
        '-f' { $script:FixMode = $true }
        default { }
    }
}

$script:FailCount = 0
$script:WarnCount = 0

function Write-Check {
    param(
        [string]$Level,
        [string]$Message
    )
    switch ($Level) {
        'OK' { Write-Host "[OK]   $Message" -ForegroundColor Green }
        'WARN' { Write-Host "[WARN] $Message" -ForegroundColor Yellow; $script:WarnCount++ }
        'FAIL' { Write-Host "[FAIL] $Message" -ForegroundColor Red; $script:FailCount++ }
        'FIX' { Write-Host "[FIX]  $Message" -ForegroundColor Cyan }
        default { Write-Host "[INFO] $Message" -ForegroundColor DarkGray }
    }
}

function Test-JsonConfigFile {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    try {
        $obj = ConvertFrom-JsoncFile -Path $Path
        return ($obj -is [System.Collections.IDictionary])
    } catch {
        return $false
    }
}

function Restore-ConfigFromBackups {
    param(
        [string]$Target,
        [string]$BackupFile
    )
    if (-not (Test-Path -LiteralPath $script:BackupRoot)) { return $false }
    $dirs = @(Get-ChildItem -LiteralPath $script:BackupRoot -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending)
    foreach ($dir in $dirs) {
        $cand = Join-Path $dir.FullName $BackupFile
        if (-not (Test-Path -LiteralPath $cand)) { continue }
        try {
            $obj = ConvertFrom-JsoncFile -Path $cand
            if ($obj -is [System.Collections.IDictionary]) {
                $parent = Split-Path -Parent $Target
                if ($parent -and -not (Test-Path -LiteralPath $parent)) {
                    [void](New-Item -ItemType Directory -Force -Path $parent)
                }
                Copy-Item -LiteralPath $cand -Destination $Target -Force
                return $true
            }
        } catch { }
    }
    return $false
}

function Test-WatchdogAlive {
    $pidFile = Join-Path $script:ProxyDir 'watchdog.pid'
    if (-not (Test-Path -LiteralPath $pidFile)) { return $false }
    try {
        $raw = ([System.IO.File]::ReadAllText($pidFile)).Trim()
        if ($raw -match '^\d+$') {
            $proc = Get-Process -Id ([int]$raw) -ErrorAction SilentlyContinue
            if ($proc) {
                $cmd = Get-ProcessCommandLine -ProcessId $proc.Id
                if ($cmd -and ($cmd -match '(?i)proxy\.ps1') -and ($cmd -match '(?i)_watchdog')) {
                    return $true
                }
            }
        }
    } catch { }
    return $false
}

function Get-BridgeKeyConfigured {
    $envKey = [Environment]::GetEnvironmentVariable('OPENROUTER_API_KEY')
    if ($envKey) { return $true }
    if (Test-Path -LiteralPath $script:BridgeConfig) {
        try {
            $cfg = ConvertFrom-JsoncFile -Path $script:BridgeConfig
            if ($cfg -is [System.Collections.IDictionary] -and $cfg['default_api_key']) { return $true }
        } catch { }
    }
    return $false
}

function Invoke-ProxyScript {
    param([string[]]$ScriptArgs)
    $scriptPath = Join-Path $PSScriptRoot 'proxy.ps1'
    if (-not (Test-Path -LiteralPath $scriptPath)) { return 1 }
    return (Invoke-ChildPowerShell -ScriptPath $scriptPath -ScriptArgs $ScriptArgs)
}

function Invoke-BridgeScript {
    param([string[]]$ScriptArgs)
    $scriptPath = Join-Path $PSScriptRoot 'bridge.ps1'
    if (-not (Test-Path -LiteralPath $scriptPath)) { return 1 }
    return (Invoke-ChildPowerShell -ScriptPath $scriptPath -ScriptArgs $ScriptArgs)
}

function Invoke-Doctor {
    Write-Host ''
    Write-Host 'tawan opencode unlimited - doctor' -ForegroundColor Cyan
    $modeLabel = if ($script:FixMode) { 'check + fix' } else { 'check only' }
    Write-Host ("mode: {0}" -f $modeLabel) -ForegroundColor DarkGray

    if ($env:OS -eq 'Windows_NT') {
        Write-Check 'OK' 'Windows platform detected'
    } else {
        Write-Check 'FAIL' 'Not running on Windows'
    }

    if ($PSVersionTable.PSVersion.Major -ge 5) {
        Write-Check 'OK' ("PowerShell {0}" -f $PSVersionTable.PSVersion.ToString())
    } else {
        Write-Check 'FAIL' ("PowerShell 5.1+ required, found {0}" -f $PSVersionTable.PSVersion.ToString())
    }

    try {
        $arch = Get-ArchName
        Write-Check 'OK' "Architecture: $arch"
    } catch {
        Write-Check 'FAIL' $_.Exception.Message
    }

    if (Test-Path -LiteralPath $script:InstallRoot) {
        Write-Check 'OK' "Install root: $($script:InstallRoot)"
    } else {
        Write-Check 'FAIL' "Install root missing: $($script:InstallRoot)"
    }

    if (Test-Path -LiteralPath $script:OpenCodeExe) {
        Write-Check 'OK' "OpenCode CLI: $($script:OpenCodeExe)"
        $cliVersion = ''
        $cliOk = $false
        try {
            $raw = @(& $script:OpenCodeExe --version 2>&1)
            $cliVersion = (($raw | ForEach-Object { [string]$_ }) -join ' ').Trim()
            $cliOk = ($LASTEXITCODE -eq 0) -and ($cliVersion -match [regex]::Escape($script:OpenCodeCliVersion))
        } catch { }
        if ($cliOk) {
            Write-Check 'OK' "OpenCode CLI version: $cliVersion"
        } else {
            Write-Check 'FAIL' "OpenCode CLI version check failed (expected $($script:OpenCodeCliVersion), got '$cliVersion')"
        }
        $patch = Get-GlmPatchStatus -Path $script:OpenCodeExe
        $patchState = [string]$patch['State']
        if ($patchState -eq 'patched') {
            Write-Check 'OK' 'GLM model patch: applied'
        } elseif ($patchState -eq 'unpatched' -or $patchState -eq 'mixed') {
            if ($script:FixMode) {
                try {
                    $count = Invoke-GlmPatch -Path $script:OpenCodeExe
                    if ($count -ge 0) {
                        Write-Check 'FIX' "GLM model patch applied ($count replacement(s))"
                    }
                } catch {
                    Write-Check 'FAIL' $_.Exception.Message
                }
            } else {
                Write-Check 'WARN' "GLM model patch: $patchState (run doctor --fix)"
            }
        } elseif ($patchState -eq 'unknown') {
            Write-Check 'WARN' 'GLM model patch: target bytes not found (CLI version changed?)'
        } else {
            Write-Check 'WARN' "GLM model patch: $patchState $($patch['Error'])"
        }
    } else {
        Write-Check 'FAIL' "OpenCode CLI missing: $($script:OpenCodeExe)"
    }

    if (Test-Path -LiteralPath $script:EngineExe) {
        Write-Check 'OK' "Unlimited Proxy engine: $($script:EngineExe)"
    } else {
        Write-Check 'FAIL' "Unlimited Proxy engine missing: $($script:EngineExe)"
    }

    $python = Get-PythonExe
    if ($python) {
        Write-Check 'OK' "Python 3: $python"
    } else {
        Write-Check 'WARN' 'Python 3 not found (Mode 2 OpenRouter bridge and DB tools unavailable)'
    }

    if (Test-Path -LiteralPath $script:ProxyConfig) {
        if (Test-JsonConfigFile -Path $script:ProxyConfig) {
            Write-Check 'OK' "Proxy config valid: $($script:ProxyConfig)"
        } else {
            Write-Check 'FAIL' "Proxy config invalid: $($script:ProxyConfig)"
            if ($script:FixMode) {
                if (Restore-ConfigFromBackups -Target $script:ProxyConfig -BackupFile 'proxy-config.json') {
                    Write-Check 'FIX' 'Proxy config restored from newest valid backup'
                }
                Update-ProxyConfig -Path $script:ProxyConfig
            }
        }
    } else {
        Write-Check 'FAIL' "Proxy config missing: $($script:ProxyConfig)"
        if ($script:FixMode) {
            if (Restore-ConfigFromBackups -Target $script:ProxyConfig -BackupFile 'proxy-config.json') {
                Write-Check 'FIX' 'Proxy config restored from newest valid backup'
            }
            Update-ProxyConfig -Path $script:ProxyConfig
        }
    }

    if (Test-Path -LiteralPath $script:BridgeConfig) {
        if (Test-JsonConfigFile -Path $script:BridgeConfig) {
            Write-Check 'OK' "Bridge config valid: $($script:BridgeConfig)"
        } else {
            Write-Check 'FAIL' "Bridge config invalid: $($script:BridgeConfig)"
            if ($script:FixMode) {
                if (Restore-ConfigFromBackups -Target $script:BridgeConfig -BackupFile 'bridge-config.json') {
                    Write-Check 'FIX' 'Bridge config restored from newest valid backup'
                }
                Update-BridgeConfig -Path $script:BridgeConfig
            }
        }
    } else {
        Write-Check 'WARN' "Bridge config missing: $($script:BridgeConfig)"
        if ($script:FixMode) {
            Update-BridgeConfig -Path $script:BridgeConfig
        }
    }

    $ocReport = Test-OpenCodeConfigFile -Path $script:OpenCodeConfig
    $ocValid = [bool]$ocReport['Valid']
    $ocMissing = @($ocReport['MissingModels'])
    $ocHasSubq = [bool]$ocReport['HasSubq']
    if ($ocValid -and $ocMissing.Count -eq 0 -and -not $ocHasSubq) {
        Write-Check 'OK' "OpenCode config valid (model: $($ocReport['Model']))"
    } else {
        if (-not $ocValid) {
            Write-Check 'FAIL' "OpenCode config invalid: $($ocReport['Error'])"
        } elseif ($ocHasSubq) {
            Write-Check 'FAIL' 'OpenCode config still contains subq-savant-1.4-free'
        } else {
            Write-Check 'FAIL' ("OpenCode config missing models: {0}" -f ($ocMissing -join ', '))
        }
        if ($script:FixMode) {
            if (-not $ocValid -or -not (Test-Path -LiteralPath $script:OpenCodeConfig)) {
                if (Restore-ConfigFromBackups -Target $script:OpenCodeConfig -BackupFile 'opencode.jsonc') {
                    Write-Check 'FIX' 'OpenCode config restored from newest valid backup'
                }
            }
            Update-OpenCodeConfig -Path $script:OpenCodeConfig
            $ocReport = Test-OpenCodeConfigFile -Path $script:OpenCodeConfig
            $ocMissing = @($ocReport['MissingModels'])
            if ([bool]$ocReport['Valid'] -and $ocMissing.Count -eq 0 -and -not [bool]$ocReport['HasSubq']) {
                Write-Check 'FIX' 'OpenCode config normalized'
            } else {
                Write-Check 'FAIL' 'OpenCode config normalization failed'
            }
        }
    }

    $wrapperList = @(
        @('opencode.cmd', 'launcher.ps1'),
        @('opencode-proxy.cmd', 'proxy.ps1'),
        @('openrouter-bridge.cmd', 'bridge.ps1')
    )
    foreach ($entry in $wrapperList) {
        $wrapperPath = Join-Path $script:BinDir $entry[0]
        if (Test-Path -LiteralPath $wrapperPath) {
            Write-Check 'OK' "Wrapper present: $($entry[0])"
        } else {
            Write-Check 'FAIL' "Wrapper missing: $($entry[0])"
            if ($script:FixMode) {
                if (-not (Test-Path -LiteralPath $script:BinDir)) {
                    [void](New-Item -ItemType Directory -Force -Path $script:BinDir)
                }
                Write-CmdWrapper -Path $wrapperPath -ScriptName $entry[1]
                Write-Check 'FIX' "Wrapper created: $($entry[0])"
            }
        }
    }

    if (Test-Path -LiteralPath $script:AutoStartScript) {
        Write-Check 'OK' "Auto-start script present: autostart.ps1"
        if (Test-ProxyAutoStart) {
            Write-Check 'OK' "Proxy auto-start shortcut: $($script:AutoStartShortcut)"
        } else {
            Write-Check 'WARN' 'Proxy auto-start shortcut missing or invalid (desktop/opencode.exe may fail until proxy starts)'
            if ($script:FixMode) {
                try {
                    if (Install-ProxyAutoStart) {
                        Write-Check 'FIX' 'Proxy auto-start shortcut installed'
                    } else {
                        Write-Check 'FAIL' 'Proxy auto-start shortcut could not be verified'
                    }
                } catch {
                    Write-Check 'FAIL' "Proxy auto-start shortcut failed: $($_.Exception.Message)"
                }
            }
        }
    } else {
        Write-Check 'FAIL' 'Auto-start script missing: autostart.ps1 (rerun the installer)'
    }

    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $onPath = $false
    if ($userPath) {
        foreach ($part in @($userPath -split ';')) {
            if ($part -and ($part.TrimEnd('\') -ieq $script:BinDir.TrimEnd('\'))) { $onPath = $true; break }
        }
    }
    if ($onPath) {
        Write-Check 'OK' "User PATH contains: $($script:BinDir)"
    } else {
        Write-Check 'FAIL' "User PATH missing: $($script:BinDir)"
        if ($script:FixMode) {
            Add-UserPathEntry -Directory $script:BinDir
            Write-Check 'FIX' 'User PATH updated'
        }
    }

    $proxyHealthy = Test-Health -Url $script:ProxyUrl -TimeoutSec 2
    if ($proxyHealthy) {
        Write-Check 'OK' "Unlimited Proxy healthy: $($script:ProxyUrl)"
    } else {
        Write-Check 'WARN' "Unlimited Proxy not running: $($script:ProxyUrl)"
        if ($script:FixMode) {
            $rc = Invoke-ProxyScript -ScriptArgs @('start')
            $proxyHealthy = Test-Health -Url $script:ProxyUrl -TimeoutSec 2
            if ($rc -eq 0 -and $proxyHealthy) {
                Write-Check 'FIX' 'Unlimited Proxy started'
            } else {
                Write-Check 'FAIL' 'Unlimited Proxy start failed'
            }
        }
    }

    $watchdogDisabled = Test-Path -LiteralPath (Join-Path $script:ProxyDir 'watchdog.disabled')
    $watchdogAlive = Test-WatchdogAlive
    if ($watchdogAlive) {
        Write-Check 'OK' 'Proxy watchdog running'
    } elseif ($watchdogDisabled) {
        Write-Check 'INFO' 'Proxy watchdog disabled by user'
    } elseif ($proxyHealthy -and $script:FixMode) {
        $rc = Invoke-ProxyScript -ScriptArgs @('watchdog')
        if ($rc -eq 0 -and (Test-WatchdogAlive)) {
            Write-Check 'FIX' 'Proxy watchdog started'
        } else {
            Write-Check 'WARN' 'Proxy watchdog did not start'
        }
    } elseif ($proxyHealthy) {
        Write-Check 'WARN' 'Proxy watchdog not running (run doctor --fix)'
    } else {
        Write-Check 'WARN' 'Proxy watchdog not running'
    }

    if (Get-BridgeKeyConfigured) {
        if (Test-Health -Url $script:BridgeUrl -TimeoutSec 2) {
            Write-Check 'OK' "OpenRouter Bridge healthy: $($script:BridgeUrl)"
        } else {
            Write-Check 'WARN' "OpenRouter Bridge not running: $($script:BridgeUrl)"
            if ($script:FixMode) {
                $rc = Invoke-BridgeScript -ScriptArgs @('start')
                if ($rc -eq 0 -and (Test-Health -Url $script:BridgeUrl -TimeoutSec 2)) {
                    Write-Check 'FIX' 'OpenRouter Bridge started'
                } else {
                    Write-Check 'FAIL' 'OpenRouter Bridge start failed'
                }
            }
        }
    } else {
        Write-Check 'INFO' 'OpenRouter bridge not configured (Mode 1 only; add a key for Mode 2)'
    }

    foreach ($hostName in @('opencode.ai', 'openrouter.ai')) {
        try {
            [void][System.Net.Dns]::GetHostAddresses($hostName)
            Write-Check 'OK' "DNS resolves: $hostName"
        } catch {
            Write-Check 'WARN' "DNS lookup failed: $hostName"
        }
    }

    try {
        $driveRoot = [System.IO.Path]::GetPathRoot($script:InstallRoot)
        $driveName = $driveRoot.TrimEnd('\').TrimEnd(':')
        $drive = Get-PSDrive -Name $driveName -ErrorAction Stop
        $freeMb = [Math]::Floor($drive.Free / 1048576)
        if ($freeMb -ge 200) {
            Write-Check 'OK' "Free disk space: $freeMb MB"
        } else {
            Write-Check 'WARN' "Low disk space: $freeMb MB free"
        }
    } catch {
        Write-Check 'WARN' 'Could not read free disk space'
    }

    if (Test-Path -LiteralPath $script:OpenCodeDb) {
        if ($python -and (Test-Path -LiteralPath $script:DbTools)) {
            $checkText = ''
            $checkOk = $false
            try {
                $checkText = (@(& $python $script:DbTools quickcheck $script:OpenCodeDb 2>&1) | ForEach-Object { [string]$_ }) -join ' '
                $checkText = $checkText.Trim()
                $checkOk = ($LASTEXITCODE -eq 0) -and ($checkText -eq 'ok')
            } catch { }
            if ($checkOk) {
                Write-Check 'OK' 'OpenCode database quick_check: ok'
                if ($script:FixMode) {
                    [void](& $python $script:DbTools checkpoint $script:OpenCodeDb 2>&1)
                    Write-Check 'FIX' 'OpenCode database WAL checkpointed'
                }
            } else {
                Write-Check 'WARN' "OpenCode database quick_check: $checkText"
                if ($script:FixMode) {
                    [void](& $python $script:DbTools repair $script:OpenCodeDb 2>&1)
                    $recheck = (@(& $python $script:DbTools quickcheck $script:OpenCodeDb 2>&1) | ForEach-Object { [string]$_ }) -join ' '
                    if ($LASTEXITCODE -eq 0 -and $recheck.Trim() -eq 'ok') {
                        Write-Check 'FIX' 'OpenCode database repaired'
                    } else {
                        Write-Check 'FAIL' 'OpenCode database repair failed; restore a backup'
                    }
                }
            }
        } else {
            Write-Check 'WARN' 'Database exists but Python/db_tools.py is unavailable'
        }
    } else {
        Write-Check 'INFO' "OpenCode database not created yet: $($script:OpenCodeDb)"
    }

    $stalePidFiles = @()
    if ((Test-Path -LiteralPath $script:ProxyPidFile) -and -not (Get-EngineProcess)) {
        $stalePidFiles += $script:ProxyPidFile
    }
    if ((Test-Path -LiteralPath $script:BridgePidFile) -and -not (Get-BridgeProcess)) {
        $stalePidFiles += $script:BridgePidFile
    }
    $watchdogPid = Join-Path $script:ProxyDir 'watchdog.pid'
    if ((Test-Path -LiteralPath $watchdogPid) -and -not $watchdogAlive) {
        $stalePidFiles += $watchdogPid
    }
    if ($stalePidFiles.Count -gt 0) {
        Write-Check 'WARN' ("Stale PID file(s): {0}" -f (($stalePidFiles | ForEach-Object { Split-Path -Leaf $_ }) -join ', '))
        if ($script:FixMode) {
            foreach ($pidFile in $stalePidFiles) {
                Remove-Item -LiteralPath $pidFile -Force -ErrorAction SilentlyContinue
            }
            Write-Check 'FIX' 'Stale PID file(s) removed'
        }
    } else {
        Write-Check 'OK' 'No stale PID files'
    }

    if (Test-Path -LiteralPath $script:ManifestFile) {
        $badManifest = @()
        try {
            foreach ($line in @(Get-Content -LiteralPath $script:ManifestFile -Encoding UTF8)) {
                if (-not $line -or -not $line.Trim()) { continue }
                $match = [regex]::Match($line, '^([0-9a-fA-F]{64})\s+(.+)$')
                if (-not $match.Success) { continue }
                $expected = $match.Groups[1].Value.ToLowerInvariant()
                $rel = $match.Groups[2].Value.Trim()
                $full = Join-Path $env:USERPROFILE $rel
                if (-not (Test-Path -LiteralPath $full)) {
                    $badManifest += ($rel + ' (missing)')
                    continue
                }
                $actual = (Get-FileHash -LiteralPath $full -Algorithm SHA256).Hash.ToLowerInvariant()
                if ($actual -ne $expected) { $badManifest += ($rel + ' (modified)') }
            }
        } catch {
            $badManifest += 'manifest read error'
        }
        if ($badManifest.Count -eq 0) {
            Write-Check 'OK' 'Install manifest verified'
        } else {
            Write-Check 'WARN' ("Install manifest mismatch: {0}" -f (($badManifest | Select-Object -First 4) -join '; '))
        }
    } else {
        Write-Check 'WARN' "Install manifest missing: $($script:ManifestFile)"
    }

    Write-Host ''
    if ($script:FailCount -gt 0) {
        Write-Host ("Result: {0} failure(s), {1} warning(s)" -f $script:FailCount, $script:WarnCount) -ForegroundColor Red
        return 1
    }
    Write-Host ("Result: healthy with {0} warning(s)" -f $script:WarnCount) -ForegroundColor Green
    return 0
}

$exitCode = Invoke-Doctor
exit ([int]$exitCode)
