# tawan opencode unlimited PC - installer (Windows 10 1803+ / 11, PowerShell 5.1)
$ErrorActionPreference = 'Stop'
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
} catch { }

$BootstrapInstallerVersion = 'pc-1.0.1'
$InstallerVersion = 'pc-1.0.1'
$OpenCodeCliVersion = '1.19.5'
$EngineVersion = 'v1.5.2'
$Repo = 'kill55547/OpenCode-unlimited-bytawan-pc'

$SourceRef = 'main'
$SourceBaseUrl = ''
$NoStart = $false
$NoPath = $false
$NoAutoStart = $false

for ($argIndex = 0; $argIndex -lt $args.Count; $argIndex++) {
    $arg = [string]$args[$argIndex]
    $lower = $arg.ToLowerInvariant()
    if ($lower -eq '-sourceref' -or $lower -eq '--source-ref') {
        if (($argIndex + 1) -ge $args.Count) {
            Write-Host '[-] Missing value for -SourceRef' -ForegroundColor Red
            exit 1
        }
        $SourceRef = [string]$args[$argIndex + 1]
        $argIndex++
        continue
    }
    if ($lower -match '^--?source(?:-?ref)?=(.+)$') {
        $SourceRef = $Matches[1]
        continue
    }
    if ($lower -eq '-sourcebaseurl' -or $lower -eq '--source-base-url') {
        if (($argIndex + 1) -ge $args.Count) {
            Write-Host '[-] Missing value for -SourceBaseUrl' -ForegroundColor Red
            exit 1
        }
        $SourceBaseUrl = [string]$args[$argIndex + 1]
        $argIndex++
        continue
    }
    if ($lower -match '^--?source-?base-?url=(.+)$') {
        $SourceBaseUrl = $Matches[1]
        continue
    }
    if ($lower -eq '-nostart' -or $lower -eq '--no-start') {
        $NoStart = $true
        continue
    }
    if ($lower -eq '-nopath' -or $lower -eq '--no-path') {
        $NoPath = $true
        continue
    }
    if ($lower -eq '-noautostart' -or $lower -eq '--no-auto-start') {
        $NoAutoStart = $true
        continue
    }
    if ($lower -eq '-h' -or $lower -eq '--help' -or $lower -eq '-help') {
        Write-Host 'Usage: install.ps1 [-SourceRef main] [-SourceBaseUrl URL] [-NoStart] [-NoPath] [-NoAutoStart]'
        exit 0
    }
    Write-Host "[-] Unknown option: $arg" -ForegroundColor Red
    Write-Host 'Usage: install.ps1 [-SourceRef main] [-SourceBaseUrl URL] [-NoStart] [-NoPath] [-NoAutoStart]' -ForegroundColor Red
    exit 1
}

if ($env:OS -ne 'Windows_NT') {
    Write-Host '[-] This installer must run on Windows.' -ForegroundColor Red
    exit 1
}
if ($PSVersionTable.PSVersion.Major -lt 5 -or ($PSVersionTable.PSVersion.Major -eq 5 -and $PSVersionTable.PSVersion.Minor -lt 1)) {
    Write-Host '[-] PowerShell 5.1 or newer is required.' -ForegroundColor Red
    exit 1
}

$script:TempRoot = $null
$script:CurrentStage = 'init'

function Write-Step {
    param([string]$Message)
    Write-Host "[*] $Message" -ForegroundColor Cyan
}

function Invoke-StageDownload {
    param(
        [string]$Url,
        [string]$OutFile,
        [int]$Attempts = 2,
        [int]$TimeoutSec = 90
    )
    $parent = Split-Path -Parent $OutFile
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        [void](New-Item -ItemType Directory -Force -Path $parent)
    }
    $lastError = $null
    for ($attempt = 1; $attempt -le $Attempts; $attempt++) {
        try {
            Invoke-WebRequest -Uri $Url -OutFile $OutFile -UseBasicParsing -TimeoutSec $TimeoutSec
            return
        } catch {
            $lastError = $_
            if (Test-Path -LiteralPath $OutFile) {
                Remove-Item -LiteralPath $OutFile -Force -ErrorAction SilentlyContinue
            }
            if ($attempt -lt $Attempts) {
                Start-Sleep -Seconds ([Math]::Min(2 * $attempt, 6))
            }
        }
    }
    if ($lastError) { throw $lastError }
    throw "Download failed: $Url"
}

function Get-Sha512Base64 {
    param([string]$Path)
    $sha = [System.Security.Cryptography.SHA512]::Create()
    $stream = [System.IO.File]::OpenRead($Path)
    try {
        $bytes = $sha.ComputeHash($stream)
    } finally {
        $stream.Dispose()
        $sha.Dispose()
    }
    return [Convert]::ToBase64String($bytes)
}

function Expand-TarGz {
    param(
        [string]$Archive,
        [string]$Destination
    )
    $tar = Join-Path $env:SystemRoot 'System32\tar.exe'
    if (-not (Test-Path -LiteralPath $tar)) {
        $cmd = Get-Command 'tar.exe' -ErrorAction SilentlyContinue
        if ($cmd) { $tar = $cmd.Source }
    }
    if (-not $tar -or -not (Test-Path -LiteralPath $tar)) {
        throw 'tar.exe not found. Windows 10 1803+ or Windows 11 is required.'
    }
    [void](New-Item -ItemType Directory -Force -Path $Destination)
    & $tar -xzf $Archive -C $Destination
    if ($LASTEXITCODE -ne 0) {
        throw "tar.exe failed to extract $Archive (exit $LASTEXITCODE)."
    }
}

function Find-ExtractedFile {
    param(
        [string]$Root,
        [string]$Name
    )
    $direct = Join-Path $Root $Name
    if (Test-Path -LiteralPath $direct -PathType Leaf) { return $direct }
    $found = Get-ChildItem -LiteralPath $Root -Recurse -File -Filter $Name -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($found) { return $found.FullName }
    return $null
}

function New-PreinstallBackup {
    param([string]$DbToolsSource)
    $map = @(
        @($script:OpenCodeConfig, 'opencode.jsonc'),
        @((Join-Path $script:ConfigDir 'tui.json'), 'tui.json'),
        @((Join-Path $script:ConfigDir 'auth.json'), 'auth.json'),
        @($script:ProxyConfig, 'proxy-config.json'),
        @($script:BridgeConfig, 'bridge-config.json')
    )
    $hasData = (Test-Path -LiteralPath $script:OpenCodeDb)
    if (-not $hasData) {
        foreach ($entry in $map) {
            if (Test-Path -LiteralPath $entry[0]) { $hasData = $true; break }
        }
    }
    if (-not $hasData) { return }

    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $dest = Join-Path $script:BackupRoot ("preinstall-$stamp")
    if (Test-Path -LiteralPath $dest) { $dest = $dest + '-' + $PID }
    [void](New-Item -ItemType Directory -Force -Path $dest)
    foreach ($entry in $map) {
        if (Test-Path -LiteralPath $entry[0]) {
            try {
                Copy-Item -LiteralPath $entry[0] -Destination (Join-Path $dest $entry[1]) -Force
            } catch {
                Write-Host "[!] Could not snapshot $($entry[0]): $($_.Exception.Message)" -ForegroundColor Yellow
            }
        }
    }
    if (Test-Path -LiteralPath $script:OpenCodeDb) {
        $python = Get-PythonExe
        $dbTools = ''
        if (Test-Path -LiteralPath $script:DbTools) {
            $dbTools = $script:DbTools
        } elseif ($DbToolsSource -and (Test-Path -LiteralPath $DbToolsSource)) {
            $dbTools = $DbToolsSource
        }
        $done = $false
        $dbDest = Join-Path $dest 'opencode.db'
        if ($python -and $dbTools) {
            try {
                [void](& $python $dbTools backup $script:OpenCodeDb $dbDest 2>&1)
                if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $dbDest)) { $done = $true }
            } catch { }
        }
        if (-not $done) {
            try {
                Copy-Item -LiteralPath $script:OpenCodeDb -Destination $dbDest -Force
                $done = $true
                Write-Host '[!] Database snapshotted with a plain copy (Python unavailable).' -ForegroundColor Yellow
            } catch {
                Write-Host "[!] Could not snapshot database: $($_.Exception.Message)" -ForegroundColor Yellow
            }
        }
        if (-not $done -and (Test-Path -LiteralPath $dbDest)) {
            Remove-Item -LiteralPath $dbDest -Force -ErrorAction SilentlyContinue
        }
    }
    $currentVersion = Get-InstalledVersion
    Write-Utf8NoBom -Path (Join-Path $dest 'version.txt') -Text ($currentVersion + "`n")
    Write-Utf8NoBom -Path (Join-Path $dest 'created_at.txt') -Text ((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') + "`n")
    Write-Host "[*] Pre-install backup: $dest"

    try {
        $dirs = @(Get-ChildItem -LiteralPath $script:BackupRoot -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'preinstall-*' } | Sort-Object Name -Descending)
        if ($dirs.Count -gt 5) {
            for ($i = 5; $i -lt $dirs.Count; $i++) {
                Remove-Item -LiteralPath $dirs[$i].FullName -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    } catch { }
}

function Get-HomeRelativePath {
    param([string]$FullPath)
    $homeFull = [System.IO.Path]::GetFullPath($env:USERPROFILE).TrimEnd('\')
    $full = [System.IO.Path]::GetFullPath($FullPath)
    if ($full.StartsWith($homeFull + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
        return $full.Substring($homeFull.Length + 1)
    }
    return $full
}

function Write-InstallManifest {
    param([string[]]$Paths)
    $lines = @()
    $seen = @{}
    foreach ($path in $Paths) {
        if (-not $path) { continue }
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
        $full = [System.IO.Path]::GetFullPath($path)
        $key = $full.ToLowerInvariant()
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true
        $hash = (Get-FileHash -LiteralPath $full -Algorithm SHA256).Hash.ToLowerInvariant()
        $rel = Get-HomeRelativePath -FullPath $full
        $lines += ($hash + '  ' + $rel)
    }
    Write-Utf8NoBom -Path $script:ManifestFile -Text (($lines -join "`n") + "`n")
}

$exitCode = 1
try {
    $script:TempRoot = Join-Path $env:TEMP ('tawan-install-' + [Guid]::NewGuid().ToString('N'))
    $stagingSrc = Join-Path $script:TempRoot 'src'
    $downloads = Join-Path $script:TempRoot 'downloads'
    [void](New-Item -ItemType Directory -Force -Path $stagingSrc, $downloads)

    $script:CurrentStage = 'stage source'
    Write-Step 'Staging Windows source scripts...'
    $sourceFiles = @(
        'common.ps1',
        'config.ps1',
        'proxy.ps1',
        'bridge.ps1',
        'binary.ps1',
        'backup.ps1',
        'launcher.ps1',
        'autostart.ps1',
        'doctor.ps1',
        'update.ps1',
        'uninstall.ps1',
        'bridge.py',
        'db_tools.py'
    )
    $localSrc = Join-Path $PSScriptRoot 'src'
    $localReady = $true
    foreach ($name in $sourceFiles) {
        if (-not (Test-Path -LiteralPath (Join-Path $localSrc $name) -PathType Leaf)) {
            $localReady = $false
            break
        }
    }
    $actualRef = $SourceRef
    if ($localReady) {
        foreach ($name in $sourceFiles) {
            Copy-Item -LiteralPath (Join-Path $localSrc $name) -Destination (Join-Path $stagingSrc $name) -Force
        }
        $actualRef = 'local'
    } else {
        $bases = @()
        if ($SourceBaseUrl) {
            $bases = @($SourceBaseUrl.TrimEnd('/'))
        } else {
            $bases = @(
                ("https://raw.githubusercontent.com/{0}/{1}" -f $Repo, $SourceRef),
                ("https://cdn.jsdelivr.net/gh/{0}@{1}" -f $Repo, $SourceRef)
            )
        }
        $downloaded = $false
        $lastError = $null
        foreach ($base in $bases) {
            $attemptOk = $true
            foreach ($name in $sourceFiles) {
                $dest = Join-Path $stagingSrc $name
                try {
                    Invoke-StageDownload -Url ($base + '/src/' + $name) -OutFile $dest -Attempts 2 -TimeoutSec 90
                    if (-not (Test-Path -LiteralPath $dest) -or ((Get-Item -LiteralPath $dest).Length -le 0)) {
                        throw "Empty download: $name"
                    }
                } catch {
                    $attemptOk = $false
                    $lastError = $_
                    break
                }
            }
            if ($attemptOk) { $downloaded = $true; break }
            foreach ($item in @(Get-ChildItem -LiteralPath $stagingSrc -File -ErrorAction SilentlyContinue)) {
                Remove-Item -LiteralPath $item.FullName -Force -ErrorAction SilentlyContinue
            }
        }
        if (-not $downloaded) {
            $reason = 'unknown error'
            if ($lastError) { $reason = $lastError.Exception.Message }
            throw "Could not download source files from ref '$SourceRef': $reason"
        }
    }

    . (Join-Path $stagingSrc 'common.ps1')
    . (Join-Path $stagingSrc 'config.ps1')
    . (Join-Path $stagingSrc 'binary.ps1')

    if ($script:InstallerVersion -ne $BootstrapInstallerVersion) {
        Write-Host "[!] Installer and source versions differ: installer=$BootstrapInstallerVersion, source=$($script:InstallerVersion)" -ForegroundColor Yellow
    }

    $arch = Get-ArchName
    Write-Step "Windows installer $InstallerVersion ($arch), OpenCode $OpenCodeCliVersion, engine $EngineVersion"

    $script:CurrentStage = 'preflight'
    $runningCli = Get-OpenCodeCliProcess
    if ($runningCli) {
        throw "OpenCode is running (PID $($runningCli.Id)). Close it before installing."
    }
    try {
        $driveRoot = [System.IO.Path]::GetPathRoot($script:InstallRoot)
        $driveName = $driveRoot.TrimEnd('\').TrimEnd(':')
        $drive = Get-PSDrive -Name $driveName -ErrorAction Stop
        $freeMb = [Math]::Floor($drive.Free / 1048576)
        if ($freeMb -lt 1024) {
            Write-Host "[!] Low disk space: $freeMb MB free. At least 1 GB is recommended." -ForegroundColor Yellow
        }
    } catch { }

    $script:CurrentStage = 'stop existing services'
    foreach ($entry in @(
        @('proxy.ps1', @('stop')),
        @('bridge.ps1', @('stop'))
    )) {
        $installedScript = Join-Path $script:BinDir $entry[0]
        if (Test-Path -LiteralPath $installedScript) {
            try {
                [void](Invoke-ChildPowerShell -ScriptPath $installedScript -ScriptArgs $entry[1])
            } catch { }
        }
    }
    $oldEngine = Get-EngineProcess
    if ($oldEngine) {
        try { Stop-Process -Id $oldEngine.Id -Force -ErrorAction SilentlyContinue } catch { }
    }
    $oldBridge = Get-BridgeProcess
    if ($oldBridge) {
        try { Stop-Process -Id $oldBridge.Id -Force -ErrorAction SilentlyContinue } catch { }
    }

    $script:CurrentStage = 'pre-install backup'
    New-PreinstallBackup -DbToolsSource (Join-Path $stagingSrc 'db_tools.py')

    $script:CurrentStage = 'download OpenCode CLI'
    Write-Step "Downloading OpenCode CLI $OpenCodeCliVersion ($arch)..."
    $cliArchive = Join-Path $downloads ("opencode-windows-$arch-$OpenCodeCliVersion.tgz")
    $cliUrl = "https://registry.npmjs.org/opencode-windows-$arch/-/opencode-windows-$arch-$OpenCodeCliVersion.tgz"
    $cliIntegrity = ''
    if ($arch -eq 'amd64') {
        $cliIntegrity = 'sha512-xCVbrA8A/qQTAdBIKyhK5tx3/mcq18yF82Mi8phry0MJb2631nnnpxF9m6FFfWAVHyer4qFGrO7hbWXesHQ1Gg=='
    } elseif ($arch -eq 'arm64') {
        $cliIntegrity = 'sha512-aySF/MDji5KO3I5yl9Ec4g8kW/QIx4Jj5FXwBhh/FrDu0w6L8HAOGH7cyjFb3t8TW7pxRkH3Ei3rfkWAE7cScw=='
    }
    if (-not $cliIntegrity) { throw "Unsupported architecture: $arch" }
    Invoke-DownloadFile -Url $cliUrl -OutFile $cliArchive -Attempts 4 -TimeoutSec 600
    $actualCliIntegrity = 'sha512-' + (Get-Sha512Base64 -Path $cliArchive)
    if ($actualCliIntegrity -ne $cliIntegrity) {
        throw "OpenCode CLI SHA-512 mismatch (got $actualCliIntegrity)."
    }
    $cliExtract = Join-Path $script:TempRoot 'cli'
    Expand-TarGz -Archive $cliArchive -Destination $cliExtract
    $cliSource = Find-ExtractedFile -Root $cliExtract -Name 'opencode.exe'
    if (-not $cliSource) { throw 'opencode.exe was not found in the downloaded package.' }

    $script:CurrentStage = 'download Unlimited Proxy engine'
    Write-Step "Downloading Unlimited Proxy engine $EngineVersion ($arch)..."
    $engineZip = Join-Path $downloads ("opencode2api_${EngineVersion}_windows_${arch}.zip")
    $engineUrl = "https://github.com/jasonxu114514/opencode2api/releases/download/$EngineVersion/opencode2api_${EngineVersion}_windows_${arch}.zip"
    $engineHash = ''
    if ($arch -eq 'amd64') {
        $engineHash = '623aa4607d9c82c62337feb38d254abe31b5fb9223f064b3705a6d35e88ec68b'
    } elseif ($arch -eq 'arm64') {
        $engineHash = '43800f0d84c4b0062753f8748d812d58678351945d5c8d1694b05181725adf90'
    }
    if (-not $engineHash) { throw "Unsupported architecture: $arch" }
    Invoke-DownloadFile -Url $engineUrl -OutFile $engineZip -Attempts 4 -TimeoutSec 600
    $actualEngineHash = (Get-FileHash -LiteralPath $engineZip -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actualEngineHash -ne $engineHash) {
        throw "Unlimited Proxy engine SHA-256 mismatch (got $actualEngineHash)."
    }
    $engineExtract = Join-Path $script:TempRoot 'engine'
    Expand-Archive -LiteralPath $engineZip -DestinationPath $engineExtract -Force
    $engineSource = Find-ExtractedFile -Root $engineExtract -Name 'opencode2api.exe'
    if (-not $engineSource) { throw 'opencode2api.exe was not found in the downloaded package.' }

    $script:CurrentStage = 'install files'
    Write-Step "Installing to $($script:InstallRoot)..."
    [void](New-Item -ItemType Directory -Force -Path $script:BinDir)
    foreach ($name in $sourceFiles) {
        Copy-Item -LiteralPath (Join-Path $stagingSrc $name) -Destination (Join-Path $script:BinDir $name) -Force
    }
    Copy-Item -LiteralPath $cliSource -Destination $script:OpenCodeExe -Force
    Copy-Item -LiteralPath $engineSource -Destination $script:EngineExe -Force

    $script:CurrentStage = 'patch OpenCode CLI'
    try {
        $patchCount = Invoke-GlmPatch -Path $script:OpenCodeExe
        if ($patchCount -lt 0) {
            Write-Host '[!] GLM model patch target not found in this CLI build; continuing without it.' -ForegroundColor Yellow
        } else {
            Write-Host "[+] OpenCode CLI GLM patch applied ($patchCount replacement(s))."
        }
    } catch {
        Write-Host "[!] GLM model patch failed: $($_.Exception.Message)" -ForegroundColor Yellow
        Write-Host "    Run 'opencode repair' after install to retry." -ForegroundColor Yellow
    }

    $script:CurrentStage = 'write configurations'
    [void](New-Item -ItemType Directory -Force -Path $script:BridgeScriptDir)
    Copy-Item -LiteralPath (Join-Path $stagingSrc 'bridge.py') -Destination $script:BridgeScript -Force
    Update-ProxyConfig -Path $script:ProxyConfig
    Update-BridgeConfig -Path $script:BridgeConfig
    Update-OpenCodeConfig -Path $script:OpenCodeConfig

    $report = Test-OpenCodeConfigFile -Path $script:OpenCodeConfig
    $missing = @($report['MissingModels'])
    if (-not [bool]$report['Valid'] -or $missing.Count -gt 0 -or [bool]$report['HasSubq']) {
        throw 'Generated OpenCode config failed validation.'
    }

    $script:CurrentStage = 'write wrappers and state'
    Write-CmdWrapper -Path (Join-Path $script:BinDir 'opencode.cmd') -ScriptName 'launcher.ps1'
    Write-CmdWrapper -Path (Join-Path $script:BinDir 'opencode-proxy.cmd') -ScriptName 'proxy.ps1'
    Write-CmdWrapper -Path (Join-Path $script:BinDir 'openrouter-bridge.cmd') -ScriptName 'bridge.ps1'
    $autoStartInstalled = $false
    if (-not $NoAutoStart) {
        try {
            $autoStartInstalled = Install-ProxyAutoStart
            if (-not $autoStartInstalled) {
                Write-Host '[!] Could not verify the proxy auto-start shortcut.' -ForegroundColor Yellow
            }
        } catch {
            Write-Host "[!] Could not create proxy auto-start shortcut: $($_.Exception.Message)" -ForegroundColor Yellow
        }
    } else {
        try { Remove-ProxyAutoStart } catch { }
    }
    if (-not $NoPath) {
        Add-UserPathEntry -Directory $script:BinDir
    }

    $info = [ordered]@{
        version = $script:InstallerVersion
        opencode_cli_version = $script:OpenCodeCliVersion
        engine_version = $script:EngineVersion
        architecture = $arch
        source_ref = $actualRef
        install_root = $script:InstallRoot
        bin_dir = $script:BinDir
        installed_at = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    }
    Write-JsonFile -Path $script:InstallInfoFile -Object $info

    $manifestPaths = @()
    $manifestPaths += @(Get-ChildItem -LiteralPath $script:BinDir -File -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
    $manifestPaths += @($script:BridgeScript)
    Write-InstallManifest -Paths $manifestPaths

    if (-not $NoStart) {
        $script:CurrentStage = 'start Unlimited Proxy'
        Write-Step 'Starting Unlimited Proxy...'
        $startCode = Invoke-ChildPowerShell -ScriptPath (Join-Path $script:BinDir 'proxy.ps1') -ScriptArgs @('start')
        if ($startCode -ne 0) {
            throw 'Unlimited Proxy failed to start. Run opencode-proxy logs for details.'
        }
        $bridgeHasKey = $false
        if ([Environment]::GetEnvironmentVariable('OPENROUTER_API_KEY')) {
            $bridgeHasKey = $true
        } else {
            try {
                $bridgeCfg = ConvertFrom-JsoncFile -Path $script:BridgeConfig
                if ($bridgeCfg -is [System.Collections.IDictionary] -and $bridgeCfg['default_api_key']) {
                    $bridgeHasKey = $true
                }
            } catch { }
        }
        if ($bridgeHasKey) {
            $bridgeCode = Invoke-ChildPowerShell -ScriptPath (Join-Path $script:BinDir 'bridge.ps1') -ScriptArgs @('start')
            if ($bridgeCode -ne 0) {
                Write-Host '[!] OpenRouter Bridge failed to start; Mode 2 will retry when needed.' -ForegroundColor Yellow
            }
        }
    }

    Write-Host ''
    Write-Host "[+] tawan opencode unlimited $($script:InstallerVersion) installed." -ForegroundColor Green
    Write-Host "    CLI        : $($script:OpenCodeExe) ($($script:OpenCodeCliVersion))"
    Write-Host "    Engine     : $($script:EngineExe) ($($script:EngineVersion))"
    Write-Host "    Config     : $($script:OpenCodeConfig)"
    Write-Host "    Proxy      : $($script:ProxyConfig)"
    Write-Host "    Bridge     : $($script:BridgeConfig)"
    if ($NoAutoStart) {
        Write-Host '    Auto-start : skipped (-NoAutoStart)'
    } elseif ($autoStartInstalled) {
        Write-Host "    Auto-start : enabled at logon ($($script:AutoStartShortcut))"
    } else {
        Write-Host '    Auto-start : not enabled; desktop/opencode.exe needs opencode-proxy start'
    }
    if ($NoPath) {
        Write-Host "    PATH       : skipped (-NoPath); add $($script:BinDir) manually"
    } else {
        Write-Host "    PATH       : $($script:BinDir) added to User PATH"
    }
    if ($NoStart) {
        Write-Host '    Services   : not started (-NoStart); run opencode-proxy start'
    }
    Write-Host ''
    Write-Host 'Open a NEW terminal, then run: opencode        (menu / Mode 1 + Mode 2)'
    Write-Host 'Desktop app (opencode.exe) works too: config + proxy auto-start are ready.'
    Write-Host 'Other commands: opencode doctor | opencode backup | opencode update'
    $exitCode = 0
} catch {
    Write-Host "[!] Install failed at stage '$($script:CurrentStage)': $($_.Exception.Message)" -ForegroundColor Red
    $exitCode = 1
} finally {
    if ($script:TempRoot -and (Test-Path -LiteralPath $script:TempRoot)) {
        Remove-Item -LiteralPath $script:TempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
exit $exitCode
