# tawan opencode unlimited PC - backup, restore, and DB maintenance
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

function Copy-DirectoryContents {
    param(
        [string]$Source,
        [string]$Destination
    )
    if (-not (Test-Path -LiteralPath $Source)) { return }
    [void](New-Item -ItemType Directory -Force -Path $Destination)
    Get-ChildItem -LiteralPath $Source -Force | ForEach-Object {
        Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $Destination $_.Name) -Recurse -Force
    }
}

function Backup-DatabaseFile {
    param(
        [string]$Source,
        [string]$Destination
    )
    if (-not (Test-Path -LiteralPath $Source)) { return $false }
    $cleanup = Get-PythonExe
    if ($cleanup -and (Test-Path -LiteralPath $script:DbTools)) {
        $null = & $cleanup $script:DbTools backup $Source $Destination 2>&1
        if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $Destination)) { return $true }
    }
    try {
        Copy-Item -LiteralPath $Source -Destination $Destination -Force
        return $true
    } catch {
        return $false
    }
}

function Restore-DatabaseFile {
    param(
        [string]$Source,
        [string]$Destination
    )
    if (-not (Test-Path -LiteralPath $Source)) { return $false }
    $cleanup = Get-PythonExe
    if ($cleanup -and (Test-Path -LiteralPath $script:DbTools)) {
        $null = & $cleanup $script:DbTools restore $Source $Destination 2>&1
        if ($LASTEXITCODE -eq 0) { return $true }
    }
    try {
        $parent = Split-Path -Parent $Destination
        if ($parent -and -not (Test-Path -LiteralPath $parent)) {
            [void](New-Item -ItemType Directory -Force -Path $parent)
        }
        Copy-Item -LiteralPath $Source -Destination $Destination -Force
        foreach ($suffix in @('-wal', '-shm')) {
            $sidecar = $Destination + $suffix
            if (Test-Path -LiteralPath $sidecar) {
                Remove-Item -LiteralPath $sidecar -Force -ErrorAction SilentlyContinue
            }
        }
        return $true
    } catch {
        return $false
    }
}

function Get-ManualBackups {
    if (-not (Test-Path -LiteralPath $script:BackupRoot)) { return @() }
    return @(Get-ChildItem -LiteralPath $script:BackupRoot -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'backup-*' } | Sort-Object Name -Descending)
}

function Get-AllBackups {
    if (-not (Test-Path -LiteralPath $script:BackupRoot)) { return @() }
    return @(Get-ChildItem -LiteralPath $script:BackupRoot -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending)
}

function Get-DirectorySize {
    param([string]$Path)
    try {
        $sum = (Get-ChildItem -LiteralPath $Path -Recurse -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
        if (-not $sum) { return 0 }
        return [int64]$sum
    } catch {
        return 0
    }
}

function New-Backup {
    param([string[]]$Options)
    $skipDb = $false
    $label = 'manual'
    foreach ($opt in $Options) {
        if ($opt -eq '--no-db') { $skipDb = $true; continue }
        if ($opt.StartsWith('-')) {
            Write-Host "[-] Unknown option: $opt" -ForegroundColor Red
            return 1
        }
        $label = $opt
    }
    $label = ($label -replace '[^A-Za-z0-9._-]', '')
    if (-not $label) { $label = 'manual' }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $dest = Join-Path $script:BackupRoot ("backup-$stamp-$label")
    if (Test-Path -LiteralPath $dest) { $dest = $dest + '-' + $PID }
    [void](New-Item -ItemType Directory -Force -Path $dest)

    $files = @(
        @($script:OpenCodeConfig, 'opencode.jsonc'),
        @((Join-Path $script:ConfigDir 'tui.json'), 'tui.json'),
        @((Join-Path $script:ConfigDir 'auth.json'), 'auth.json'),
        @($script:ProxyConfig, 'proxy-config.json'),
        @($script:BridgeConfig, 'bridge-config.json')
    )
    foreach ($entry in $files) {
        if (Test-Path -LiteralPath $entry[0]) {
            Copy-Item -LiteralPath $entry[0] -Destination (Join-Path $dest $entry[1]) -Force
        }
    }
    Copy-DirectoryContents -Source (Join-Path $script:ConfigDir 'themes') -Destination (Join-Path $dest 'themes')
    Copy-DirectoryContents -Source (Join-Path $script:DataDir 'storage') -Destination (Join-Path $dest 'storage')
    if (-not $skipDb -and (Test-Path -LiteralPath $script:OpenCodeDb)) {
        if (Backup-DatabaseFile -Source $script:OpenCodeDb -Destination (Join-Path $dest 'opencode.db')) {
            Write-Host '[+] Database snapshot included.'
        } else {
            Remove-Item -LiteralPath (Join-Path $dest 'opencode.db') -Force -ErrorAction SilentlyContinue
            Write-Host '[!] Database snapshot failed; backup saved without DB.'
        }
    }
    Write-Utf8NoBom -Path (Join-Path $dest 'version.txt') -Text ($script:InstallerVersion + "`n")
    Write-Utf8NoBom -Path (Join-Path $dest 'created_at.txt') -Text ((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') + "`n")
    Write-Host "[+] Backup created: $dest" -ForegroundColor Green
    [void](Prune-ManualBackups -Keep 5)
    return 0
}

function Prune-ManualBackups {
    param([int]$Keep = 5)
    if ($Keep -lt 1) { $Keep = 1 }
    $dirs = @(Get-ManualBackups)
    if ($dirs.Count -le $Keep) {
        Write-Host "[*] Nothing to prune ($($dirs.Count) backup(s), keep $Keep)."
        return 0
    }
    $removed = 0
    for ($i = $Keep; $i -lt $dirs.Count; $i++) {
        try {
            Remove-Item -LiteralPath $dirs[$i].FullName -Recurse -Force -ErrorAction Stop
            $removed++
        } catch { }
    }
    Write-Host "[+] Pruned $removed old backup(s); kept the newest $Keep manual backup(s)." -ForegroundColor Green
    return 0
}

function Show-BackupList {
    param([bool]$All = $false)
    if ($All) { $dirs = @(Get-AllBackups) } else { $dirs = @(Get-ManualBackups) }
    if (-not $dirs -or $dirs.Count -eq 0) {
        Write-Host "No backups yet ($($script:BackupRoot))."
        return 0
    }
    Write-Host ('{0,-46}  {1,-8}  {2,-14}  {3,-4}  {4,-10}  {5}' -f 'NAME', 'SIZE', 'VERSION', 'DB', 'KIND', 'CREATED')
    foreach ($dir in $dirs) {
        $version = 'unknown'
        $verFile = Join-Path $dir.FullName 'version.txt'
        if (Test-Path -LiteralPath $verFile) { $version = (Get-Content -LiteralPath $verFile -Raw).Trim() }
        $created = 'unknown'
        $createdFile = Join-Path $dir.FullName 'created_at.txt'
        if (Test-Path -LiteralPath $createdFile) { $created = (Get-Content -LiteralPath $createdFile -Raw).Trim() }
        $db = if (Test-Path -LiteralPath (Join-Path $dir.FullName 'opencode.db')) { 'yes' } else { 'no' }
        $kind = 'manual'
        if ($dir.Name -like 'preinstall-*') { $kind = 'preinstall' }
        elseif ($dir.Name -like 'update-*') { $kind = 'update' }
        elseif ($dir.Name -like 'backup-*') { $kind = 'manual' }
        $size = $dir.Name
        $sizeText = ''
        $sizeBytes = Get-DirectorySize -Path $dir.FullName
        $sizeText = ('{0:N0}KB' -f [Math]::Ceiling($sizeBytes / 1024.0))
        Write-Host ('{0,-46}  {1,-8}  {2,-14}  {3,-4}  {4,-10}  {5}' -f $dir.Name, $sizeText, $version, $db, $kind, $created)
    }
    return 0
}

function Restore-Backup {
    param([string]$Target = 'latest')
    if (-not (Test-Path -LiteralPath $script:BackupRoot)) {
        Write-Host "[-] No backups found in $($script:BackupRoot)." -ForegroundColor Red
        return 1
    }
    $src = $null
    if (-not $Target -or $Target -eq 'latest') {
        $manual = @(Get-ManualBackups)
        if ($manual.Count -gt 0) {
            $src = $manual[0].FullName
        } else {
            $fallback = @(Get-AllBackups)
            if ($fallback.Count -gt 0) { $src = $fallback[0].FullName }
        }
    } else {
        if ($Target -match '[\\/]') {
            Write-Host "[-] Invalid backup name: $Target" -ForegroundColor Red
            return 1
        }
        $candidate = Join-Path $script:BackupRoot $Target
        if (Test-Path -LiteralPath $candidate -PathType Container) {
            $src = $candidate
        } else {
            $candidate2 = Join-Path $script:BackupRoot ('backup-' + $Target)
            if (Test-Path -LiteralPath $candidate2 -PathType Container) { $src = $candidate2 }
        }
    }
    if (-not $src -or -not (Test-Path -LiteralPath $src)) {
        Write-Host "[-] Backup not found: $Target" -ForegroundColor Red
        return 1
    }
    Write-Host "[*] Restoring from $(Split-Path -Leaf $src)..."
    foreach ($dir in @($script:ConfigDir, $script:DataDir, $script:ProxyDir, $script:BridgeConfigDir)) {
        [void](New-Item -ItemType Directory -Force -Path $dir)
    }
    $map = @(
        @((Join-Path $src 'opencode.jsonc'), $script:OpenCodeConfig),
        @((Join-Path $src 'tui.json'), (Join-Path $script:ConfigDir 'tui.json')),
        @((Join-Path $src 'auth.json'), (Join-Path $script:ConfigDir 'auth.json')),
        @((Join-Path $src 'proxy-config.json'), $script:ProxyConfig),
        @((Join-Path $src 'bridge-config.json'), $script:BridgeConfig)
    )
    foreach ($entry in $map) {
        if (Test-Path -LiteralPath $entry[0]) {
            Copy-Item -LiteralPath $entry[0] -Destination $entry[1] -Force
        }
    }
    $themesSrc = Join-Path $src 'themes'
    if (Test-Path -LiteralPath $themesSrc) {
        $themesDst = Join-Path $script:ConfigDir 'themes'
        if (Test-Path -LiteralPath $themesDst) { Remove-Item -LiteralPath $themesDst -Recurse -Force -ErrorAction SilentlyContinue }
        Copy-DirectoryContents -Source $themesSrc -Destination $themesDst
    }
    $storageSrc = Join-Path $src 'storage'
    if (Test-Path -LiteralPath $storageSrc) {
        $storageDst = Join-Path $script:DataDir 'storage'
        if (Test-Path -LiteralPath $storageDst) { Remove-Item -LiteralPath $storageDst -Recurse -Force -ErrorAction SilentlyContinue }
        Copy-DirectoryContents -Source $storageSrc -Destination $storageDst
    }
    $dbSrc = Join-Path $src 'opencode.db'
    if (Test-Path -LiteralPath $dbSrc) {
        if (Restore-DatabaseFile -Source $dbSrc -Destination $script:OpenCodeDb) {
            Write-Host '[+] Database restored.'
        } else {
            Write-Host '[!] Database restore failed; other files restored.' -ForegroundColor Yellow
        }
    }
    Write-Host "[+] Restore complete from $(Split-Path -Leaf $src). Restart opencode-proxy if proxy config changed." -ForegroundColor Green
    return 0
}

function Invoke-DbCommand {
    param([string[]]$Options)
    $python = Get-PythonExe
    if (-not $python) {
        Write-Host '[-] Python 3 is required for database maintenance commands.' -ForegroundColor Red
        return 1
    }
    if (-not (Test-Path -LiteralPath $script:DbTools)) {
        Write-Host "[-] db_tools.py not found at $($script:DbTools)" -ForegroundColor Red
        return 1
    }
    $sub = 'info'
    $rest = @()
    if ($Options.Count -gt 0) {
        $sub = $Options[0].ToLowerInvariant()
        if ($Options.Count -gt 1) { $rest = @($Options[1..($Options.Count - 1)]) }
    }
    switch ($sub) {
        'info' { & $python $script:DbTools info $script:OpenCodeDb; return $LASTEXITCODE }
        'status' { & $python $script:DbTools info $script:OpenCodeDb; return $LASTEXITCODE }
        'checkpoint' { & $python $script:DbTools checkpoint $script:OpenCodeDb; return $LASTEXITCODE }
        'repair' { & $python $script:DbTools repair $script:OpenCodeDb; return $LASTEXITCODE }
        'vacuum' { & $python $script:DbTools vacuum $script:OpenCodeDb; return $LASTEXITCODE }
        'compact' { & $python $script:DbTools vacuum $script:OpenCodeDb; return $LASTEXITCODE }
        'prune' {
            $pyArgs = @($script:DbTools, 'prune', $script:OpenCodeDb) + $rest
            & $python @pyArgs
            return $LASTEXITCODE
        }
        default {
            Write-Host 'Usage: opencode db {info|checkpoint|repair|vacuum|prune [--days N] [--dry-run] [--vacuum]}' -ForegroundColor Red
            return 1
        }
    }
}

$allArgs = @($args)
if ($allArgs.Count -gt 0 -and ([string]$allArgs[0]).ToLowerInvariant() -eq 'db') {
    $dbOptions = @()
    if ($allArgs.Count -gt 1) { $dbOptions = @($allArgs[1..($allArgs.Count - 1)]) }
    exit (Invoke-DbCommand -Options $dbOptions)
}

$action = 'create'
$actionArgs = @()
if ($allArgs.Count -gt 0) {
    $action = [string]$allArgs[0]
    if ($allArgs.Count -gt 1) { $actionArgs = @($allArgs[1..($allArgs.Count - 1)]) }
}

switch ($action.ToLowerInvariant()) {
    'create' { exit (New-Backup -Options $actionArgs) }
    '' { exit (New-Backup -Options $actionArgs) }
    'list' {
        $all = $false
        foreach ($a in $actionArgs) { if ($a -eq '--all' -or $a -eq '-a') { $all = $true } }
        exit (Show-BackupList -All $all)
    }
    'restore' {
        $target = 'latest'
        if ($actionArgs.Count -gt 0) { $target = $actionArgs[0] }
        exit (Restore-Backup -Target $target)
    }
    'prune' {
        $keep = 5
        if ($actionArgs.Count -gt 0 -and $actionArgs[0] -match '^\d+$') { $keep = [int]$actionArgs[0] }
        exit (Prune-ManualBackups -Keep $keep)
    }
    default {
        $backupArgs = @($action) + @($actionArgs)
        exit (New-Backup -Options $backupArgs)
    }
}
