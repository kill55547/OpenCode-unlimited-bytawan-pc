# tawan opencode unlimited PC - shared helpers
$ErrorActionPreference = 'Stop'

$script:AppName = 'tawan opencode unlimited'
$script:Repo = 'kill55547/OpenCode-unlimited-bytawan-pc'
$script:InstallerVersion = 'pc-1.0.1'
$script:OpenCodeCliVersion = '1.19.5'
$script:EngineVersion = 'v1.5.2'

$script:InstallRoot = Join-Path $env:USERPROFILE '.tawan-unlimited'
$script:BinDir = Join-Path $script:InstallRoot 'bin'
$script:StateDir = Join-Path $script:InstallRoot 'state'
$script:BackupRoot = Join-Path $script:InstallRoot 'backups'
$script:InstallInfoFile = Join-Path $script:StateDir 'install.json'
$script:ManifestFile = Join-Path $script:StateDir 'manifest.sha256'
$script:UpdateStateFile = Join-Path $script:StateDir 'update-check.json'
$script:NoUpdateCheckFile = Join-Path $script:StateDir 'no-update-check'

try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
} catch { }

$script:ConfigDir = Join-Path $env:USERPROFILE '.config\opencode'
$script:ProxyDir = Join-Path $env:USERPROFILE '.opencode-proxy'
$script:BridgeConfigDir = Join-Path $env:USERPROFILE '.config\openrouter-bridge'
$script:BridgeScriptDir = Join-Path $env:USERPROFILE '.local\share\openrouter-bridge'
$script:BridgeStateDir = Join-Path $env:USERPROFILE '.local\state\openrouter-bridge'
$script:DataDir = Join-Path $env:USERPROFILE '.local\share\opencode'

$script:OpenCodeExe = Join-Path $script:BinDir 'opencode.exe'
$script:EngineExe = Join-Path $script:BinDir 'opencode2api.exe'
$script:ProxyConfig = Join-Path $script:ProxyDir 'config.json'
$script:BridgeConfig = Join-Path $script:BridgeConfigDir 'config.json'
$script:BridgeScript = Join-Path $script:BridgeScriptDir 'bridge.py'
$script:DbTools = Join-Path $script:BinDir 'db_tools.py'
$script:ProxyPidFile = Join-Path $script:ProxyDir 'proxy.pid'
$script:WatchdogPidFile = Join-Path $script:ProxyDir 'watchdog.pid'
$script:BridgePidFile = Join-Path $script:BridgeStateDir 'bridge.pid'
$script:OpenCodeConfig = Join-Path $script:ConfigDir 'opencode.jsonc'
$script:OpenCodeDb = Join-Path $script:DataDir 'opencode.db'
$script:AutoStartDir = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup'
$script:AutoStartScript = Join-Path $script:BinDir 'autostart.ps1'
$script:AutoStartShortcut = Join-Path $script:AutoStartDir 'tawan-unlimited-proxy.lnk'

$script:ProxyUrl = 'http://127.0.0.1:8080'
$script:BridgeUrl = 'http://127.0.0.1:8085'

function Test-Health {
    param(
        [string]$Url,
        [int]$TimeoutSec = 2
    )
    try {
        $resp = Invoke-WebRequest -Uri ($Url.TrimEnd('/') + '/healthz') -UseBasicParsing -TimeoutSec $TimeoutSec
        return ($resp.StatusCode -eq 200)
    } catch {
        return $false
    }
}

function Wait-Health {
    param(
        [string]$Url,
        [int]$TimeoutSeconds = 45,
        [int]$IntervalMs = 1000
    )
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        if (Test-Health -Url $Url -TimeoutSec 2) { return $true }
        Start-Sleep -Milliseconds $IntervalMs
    }
    return $false
}

function Get-ArchName {
    $arch = $env:PROCESSOR_ARCHITECTURE
    if ($env:PROCESSOR_ARCHITEW6432) { $arch = $env:PROCESSOR_ARCHITEW6432 }
    switch ($arch.ToUpperInvariant()) {
        'AMD64' { return 'amd64' }
        'ARM64' { return 'arm64' }
        default { throw "Unsupported Windows architecture: $arch (x64 or ARM64 required)" }
    }
}

function Get-PythonExe {
    $candidates = @()
    foreach ($name in @('python.exe', 'python3.exe')) {
        $cmd = Get-Command $name -ErrorAction SilentlyContinue
        if ($cmd -and $cmd.CommandType -eq 'Application' -and $cmd.Source) {
            $candidates += $cmd.Source
        }
    }
    $launcher = Get-Command 'py.exe' -ErrorAction SilentlyContinue
    if ($launcher -and $launcher.CommandType -eq 'Application' -and $launcher.Source) {
        try {
            $out = & $launcher.Source -3 -c 'import sys; print(sys.executable)' 2>$null
            if ($LASTEXITCODE -eq 0 -and $out) {
                $first = @($out)[0]
                if ($first) { $candidates += $first.Trim() }
            }
        } catch { }
    }
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath $candidate)) {
            return $candidate
        }
    }
    return $null
}

function Add-UserPathEntry {
    param([string]$Directory)
    if (-not $Directory) { return }
    $norm = $Directory.TrimEnd('\')
    $current = [Environment]::GetEnvironmentVariable('Path', 'User')
    $parts = @()
    if ($current) {
        $parts = @($current -split ';' | Where-Object { $_ -and $_.Trim() })
    }
    $present = $false
    foreach ($part in $parts) {
        if ($part.TrimEnd('\') -ieq $norm) { $present = $true; break }
    }
    if (-not $present) {
        $parts = @($Directory) + $parts
        [Environment]::SetEnvironmentVariable('Path', ($parts -join ';'), 'User')
    }
    $processParts = @($env:Path -split ';' | Where-Object { $_ -and $_.Trim() })
    $processPresent = $false
    foreach ($part in $processParts) {
        if ($part.TrimEnd('\') -ieq $norm) { $processPresent = $true; break }
    }
    if (-not $processPresent) {
        $env:Path = $Directory + ';' + $env:Path
    }
}

function Remove-UserPathEntry {
    param([string]$Directory)
    if (-not $Directory) { return }
    $norm = $Directory.TrimEnd('\')
    $current = [Environment]::GetEnvironmentVariable('Path', 'User')
    if (-not $current) { return }
    $parts = @($current -split ';' | Where-Object { $_ -and $_.Trim() })
    $kept = @()
    foreach ($part in $parts) {
        if ($part.TrimEnd('\') -ine $norm) { $kept += $part }
    }
    [Environment]::SetEnvironmentVariable('Path', ($kept -join ';'), 'User')
}

function Invoke-ChildPowerShell {
    param(
        [string]$ScriptPath,
        [string[]]$ScriptArgs = @()
    )
    $argLine = '-NoLogo -NoProfile -ExecutionPolicy Bypass -File "' + $ScriptPath + '"'
    if ($ScriptArgs -and $ScriptArgs.Count -gt 0) {
        $quoted = @()
        foreach ($item in $ScriptArgs) {
            if ($item -match '[\s"]') {
                $quoted += '"' + ($item -replace '"', '\"') + '"'
            } else {
                $quoted += $item
            }
        }
        $argLine += ' ' + ($quoted -join ' ')
    }
    $proc = Start-Process -FilePath 'powershell.exe' -ArgumentList $argLine -NoNewWindow -Wait -PassThru
    return $proc.ExitCode
}

function Strip-Jsonc {
    param([string]$Text)
    if ($null -eq $Text) { return '' }
    $sb = New-Object System.Text.StringBuilder
    $i = 0
    $n = $Text.Length
    $inStr = $false
    $esc = $false
    while ($i -lt $n) {
        $c = $Text[$i]
        if ($inStr) {
            [void]$sb.Append($c)
            if ($esc) {
                $esc = $false
            } elseif ($c -eq '\') {
                $esc = $true
            } elseif ($c -eq '"') {
                $inStr = $false
            }
            $i++
            continue
        }
        if ($c -eq '"') {
            $inStr = $true
            [void]$sb.Append($c)
            $i++
            continue
        }
        if ($c -eq '/' -and ($i + 1) -lt $n) {
            $nxt = $Text[$i + 1]
            if ($nxt -eq '/') {
                while ($i -lt $n -and $Text[$i] -ne "`n") { $i++ }
                [void]$sb.Append("`n")
                continue
            }
            if ($nxt -eq '*') {
                $i += 2
                while (($i + 1) -lt $n -and -not ($Text[$i] -eq '*' -and $Text[$i + 1] -eq '/')) { $i++ }
                $i += 2
                continue
            }
        }
        [void]$sb.Append($c)
        $i++
    }
    $out = $sb.ToString()
    $clean = New-Object System.Text.StringBuilder
    $inStr = $false
    $esc = $false
    $j = 0
    $m = $out.Length
    while ($j -lt $m) {
        $c = $out[$j]
        if ($inStr) {
            [void]$clean.Append($c)
            if ($esc) {
                $esc = $false
            } elseif ($c -eq '\') {
                $esc = $true
            } elseif ($c -eq '"') {
                $inStr = $false
            }
            $j++
            continue
        }
        if ($c -eq '"') {
            $inStr = $true
            [void]$clean.Append($c)
            $j++
            continue
        }
        if ($c -eq ',') {
            $k = $j + 1
            while ($k -lt $m -and [char]::IsWhiteSpace($out[$k])) { $k++ }
            if ($k -lt $m -and ($out[$k] -eq '}' -or $out[$k] -eq ']')) {
                $j++
                continue
            }
        }
        [void]$clean.Append($c)
        $j++
    }
    return $clean.ToString()
}

function ConvertTo-HashtableDeep {
    param($InputObject)
    if ($null -eq $InputObject) { return $null }
    if ($InputObject -is [System.Collections.IDictionary]) {
        $out = [ordered]@{}
        foreach ($key in $InputObject.Keys) {
            $out[$key] = ConvertTo-HashtableDeep -InputObject $InputObject[$key]
        }
        return $out
    }
    if ($InputObject -is [pscustomobject]) {
        $out = [ordered]@{}
        foreach ($prop in $InputObject.PSObject.Properties) {
            $out[$prop.Name] = ConvertTo-HashtableDeep -InputObject $prop.Value
        }
        return $out
    }
    if ($InputObject -is [System.Collections.IEnumerable] -and -not ($InputObject -is [string])) {
        $list = New-Object System.Collections.ArrayList
        foreach ($item in $InputObject) {
            [void]$list.Add((ConvertTo-HashtableDeep -InputObject $item))
        }
        return ,$list
    }
    return $InputObject
}

function ConvertFrom-JsoncFile {
    param([string]$Path)
    $raw = [System.IO.File]::ReadAllText($Path)
    $clean = Strip-Jsonc -Text $raw
    if (-not $clean -or -not $clean.Trim()) { return [ordered]@{} }
    $obj = $clean | ConvertFrom-Json
    return (ConvertTo-HashtableDeep -InputObject $obj)
}

function Merge-Deep {
    param(
        $Base,
        $Override
    )
    if ($Base -is [System.Collections.IDictionary] -and $Override -is [System.Collections.IDictionary]) {
        $out = [ordered]@{}
        foreach ($key in $Base.Keys) {
            $out[$key] = $Base[$key]
        }
        foreach ($key in $Override.Keys) {
            if ($out.Contains($key) -and $out[$key] -is [System.Collections.IDictionary] -and $Override[$key] -is [System.Collections.IDictionary]) {
                $out[$key] = Merge-Deep -Base $out[$key] -Override $Override[$key]
            } else {
                $out[$key] = $Override[$key]
            }
        }
        return $out
    }
    return $Override
}

function Write-Utf8NoBom {
    param(
        [string]$Path,
        [string]$Text
    )
    $parent = Split-Path -Parent $Path
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        [void](New-Item -ItemType Directory -Force -Path $parent)
    }
    $encoding = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Text, $encoding)
}

function Write-JsonFile {
    param(
        [string]$Path,
        $Object
    )
    $json = ConvertTo-Json -InputObject $Object -Depth 30
    Write-Utf8NoBom -Path $Path -Text ($json + "`n")
}

function Get-EngineProcess {
    if (Test-Path -LiteralPath $script:ProxyPidFile) {
        $raw = ''
        try { $raw = ([System.IO.File]::ReadAllText($script:ProxyPidFile)).Trim() } catch { }
        if ($raw -match '^\d+$') {
            $proc = Get-Process -Id ([int]$raw) -ErrorAction SilentlyContinue
            if ($proc) {
                $path = $null
                try { $path = $proc.Path } catch { }
                if ($path -and ($path -ieq $script:EngineExe)) { return $proc }
            }
        }
    }
    try {
        $found = Get-Process -Name 'opencode2api' -ErrorAction SilentlyContinue | Where-Object {
            $p = $null
            try { $p = $_.Path } catch { }
            $p -ieq $script:EngineExe
        } | Select-Object -First 1
        return $found
    } catch {
        return $null
    }
}

function Get-ProcessCommandLine {
    param([int]$ProcessId)
    try {
        $info = Get-CimInstance -ClassName Win32_Process -Filter ("ProcessId = {0}" -f $ProcessId) -ErrorAction SilentlyContinue
        if ($info -and $info.CommandLine) { return [string]$info.CommandLine }
    } catch { }
    return $null
}

function Get-OpenCodeCliProcess {
    try {
        $found = Get-Process -Name 'opencode' -ErrorAction SilentlyContinue | Where-Object {
            $path = $null
            try { $path = $_.Path } catch { }
            $path -ieq $script:OpenCodeExe
        } | Select-Object -First 1
        return $found
    } catch {
        return $null
    }
}

function Get-BridgeProcess {
    if (Test-Path -LiteralPath $script:BridgePidFile) {
        try {
            $raw = ([System.IO.File]::ReadAllText($script:BridgePidFile)).Trim()
            if ($raw -match '^\d+$') {
                $procId = [int]$raw
                $proc = Get-Process -Id $procId -ErrorAction SilentlyContinue
                if ($proc) {
                    $cmd = Get-ProcessCommandLine -ProcessId $procId
                    if ($cmd -and ($cmd -match '(?i)bridge\.py')) { return $proc }
                }
            }
        } catch { }
    }
    try {
        $needle = [regex]::Escape($script:BridgeScript)
        $infos = Get-CimInstance -ClassName Win32_Process -Filter "Name = 'python.exe' OR Name = 'python3.exe' OR Name = 'py.exe'" -ErrorAction SilentlyContinue
        foreach ($info in @($infos)) {
            if ($info -and $info.CommandLine -and ([string]$info.CommandLine -match $needle)) {
                $proc = Get-Process -Id ([int]$info.ProcessId) -ErrorAction SilentlyContinue
                if ($proc) { return $proc }
            }
        }
    } catch { }
    return $null
}

function Get-InstalledInfo {
    if (-not (Test-Path -LiteralPath $script:InstallInfoFile)) { return $null }
    try {
        return (Get-Content -LiteralPath $script:InstallInfoFile -Raw -Encoding UTF8 | ConvertFrom-Json)
    } catch {
        return $null
    }
}

function Get-InstalledVersion {
    $info = Get-InstalledInfo
    if ($info -and $info.version) { return [string]$info.version }
    return $script:InstallerVersion
}

function Test-VersionGreater {
    param(
        [string]$Candidate,
        [string]$Current
    )
    if (-not $Candidate) { return $false }
    if (-not $Current) { return $true }
    $getParts = {
        param([string]$Value)
        $clean = $Value -replace '^pc-', ''
        $parts = @()
        foreach ($match in [regex]::Matches($clean, '\d+')) {
            $parts += [int]$match.Value
        }
        return $parts
    }
    $a = @(& $getParts $Candidate)
    $b = @(& $getParts $Current)
    $n = [Math]::Max($a.Count, $b.Count)
    for ($i = 0; $i -lt $n; $i++) {
        $av = if ($i -lt $a.Count) { $a[$i] } else { 0 }
        $bv = if ($i -lt $b.Count) { $b[$i] } else { 0 }
        if ($av -gt $bv) { return $true }
        if ($av -lt $bv) { return $false }
    }
    return $false
}

function Get-ReleaseTag {
    param([string]$Version)
    $clean = ($Version -replace '^pc-', '').Trim()
    return ('v' + $clean + '-pc')
}

function Get-WebText {
    param(
        [string]$Url,
        [int]$TimeoutSec = 10
    )
    $resp = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec $TimeoutSec
    $content = $resp.Content
    if ($content -is [byte[]]) {
        return [System.Text.Encoding]::UTF8.GetString($content)
    }
    return [string]$content
}

function Invoke-DownloadFile {
    param(
        [string]$Url,
        [string]$OutFile,
        [int]$Attempts = 4,
        [int]$TimeoutSec = 600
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
                Start-Sleep -Seconds ([Math]::Min(2 * $attempt, 10))
            }
        }
    }
    if ($lastError) { throw $lastError }
    throw "Download failed: $Url"
}

function Get-LatestVersion {
    $urls = @(
        ("https://raw.githubusercontent.com/{0}/main/VERSION" -f $script:Repo),
        ("https://cdn.jsdelivr.net/gh/{0}@main/VERSION" -f $script:Repo)
    )
    $candidates = @()
    foreach ($url in $urls) {
        try {
            $text = Get-WebText -Url $url -TimeoutSec 6
            $match = [regex]::Match($text, '(?m)^\s*INSTALLER_VERSION\s*=\s*(.+?)\s*$')
            if ($match.Success) {
                $value = $match.Groups[1].Value.Trim().Trim('"').Trim("'")
                if ($value) { $candidates += $value }
            }
        } catch { }
    }
    $latest = $null
    foreach ($candidate in $candidates) {
        if (-not $latest -or (Test-VersionGreater -Candidate $candidate -Current $latest)) {
            $latest = $candidate
        }
    }
    return $latest
}

function Read-UpdateState {
    if (-not (Test-Path -LiteralPath $script:UpdateStateFile)) { return $null }
    try {
        return (Get-Content -LiteralPath $script:UpdateStateFile -Raw -Encoding UTF8 | ConvertFrom-Json)
    } catch {
        return $null
    }
}

function Write-UpdateState {
    param(
        [string]$Installed,
        [string]$Latest,
        [int64]$CheckedAt,
        [string]$Skipped
    )
    $skippedValue = $null
    if ($Skipped) { $skippedValue = $Skipped }
    $state = [ordered]@{
        installed = $Installed
        latest = $Latest
        checked_at = $CheckedAt
        skipped_version = $skippedValue
    }
    Write-JsonFile -Path $script:UpdateStateFile -Object $state
}

function Write-CmdWrapper {
    param(
        [string]$Path,
        [string]$ScriptName
    )
    $content = "@echo off`r`nsetlocal`r`npowershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File `"%~dp0$ScriptName`" %*`r`nexit /b %ERRORLEVEL%`r`n"
    Write-Utf8NoBom -Path $Path -Text $content
}

function Get-JsonFile {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    try {
        return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json)
    } catch {
        return $null
    }
}

function Get-AutoStartPowerShell {
    $candidate = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    if (Test-Path -LiteralPath $candidate) { return $candidate }
    return 'powershell.exe'
}

function Install-ProxyAutoStart {
    if (-not (Test-Path -LiteralPath $script:AutoStartScript)) {
        throw "Auto-start script not found: $($script:AutoStartScript)"
    }
    if (-not (Test-Path -LiteralPath $script:AutoStartDir)) {
        [void](New-Item -ItemType Directory -Force -Path $script:AutoStartDir)
    }
    $shell = $null
    $shortcut = $null
    try {
        $shell = New-Object -ComObject WScript.Shell
        $shortcut = $shell.CreateShortcut($script:AutoStartShortcut)
        $shortcut.TargetPath = Get-AutoStartPowerShell
        $shortcut.Arguments = '-NoLogo -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $script:AutoStartScript + '"'
        $shortcut.WorkingDirectory = $script:BinDir
        $shortcut.WindowStyle = 7
        $shortcut.Description = 'tawan opencode unlimited - start services at logon'
        $shortcut.Save()
    } finally {
        if ($shortcut) { [void][System.Runtime.InteropServices.Marshal]::FinalReleaseComObject($shortcut) }
        if ($shell) { [void][System.Runtime.InteropServices.Marshal]::FinalReleaseComObject($shell) }
    }
    return (Test-Path -LiteralPath $script:AutoStartShortcut)
}

function Test-ProxyAutoStart {
    if (-not (Test-Path -LiteralPath $script:AutoStartShortcut)) { return $false }
    $shell = $null
    $shortcut = $null
    try {
        $shell = New-Object -ComObject WScript.Shell
        $shortcut = $shell.CreateShortcut($script:AutoStartShortcut)
        $target = [string]$shortcut.TargetPath
        $arguments = [string]$shortcut.Arguments
        if (-not $target -or -not $arguments) { return $false }
        $targetOk = ($target -match '(?i)(^|\\)powershell\.exe$')
        $scriptNeedle = [regex]::Escape($script:AutoStartScript)
        $argsOk = ($arguments -match $scriptNeedle)
        return ($targetOk -and $argsOk)
    } catch {
        return $false
    } finally {
        if ($shortcut) { [void][System.Runtime.InteropServices.Marshal]::FinalReleaseComObject($shortcut) }
        if ($shell) { [void][System.Runtime.InteropServices.Marshal]::FinalReleaseComObject($shell) }
    }
}

function Remove-ProxyAutoStart {
    if (Test-Path -LiteralPath $script:AutoStartShortcut) {
        Remove-Item -LiteralPath $script:AutoStartShortcut -Force -ErrorAction SilentlyContinue
    }
}
