# tawan opencode unlimited PC - configuration defaults and normalization
# Requires common.ps1 to be dot-sourced first.

$script:OpenCodeDefaultModel = 'tawan-unlimited/deepseek-v4.1-flash-free'
$script:OpenCodeModelLimits = [ordered]@{
    'deepseek-v4.1-flash-free' = @{ context = 200000; output = 32000 }
    'big-pickle' = @{ context = 200000; output = 32000 }
    'nemotron-3.5-lightning-free' = @{ context = 262144; output = 262144 }
    'nemotron-3.5-super-vl-free' = @{ context = 1048576; output = 131072 }
    'mimo-v2.6-flash-free' = @{ context = 200000; output = 32000 }
    'flint-v1.1-free' = @{ context = 262144; output = 262144 }
    'hy4-flash-free' = @{ context = 1048576; output = 65536 }
    'iceman-free' = @{ context = 262144; output = 131072 }
    'muse-ember-1.1-free' = @{ context = 1048576; output = 270000 }
}
$script:OpenCodeReasoningEfforts = @('minimal', 'low', 'medium', 'high', 'xhigh', 'max')

function Get-DefaultProxyConfig {
    return [ordered]@{
        listen = '127.0.0.1:8080'
        server_keys = @('local-test-key')
        zen_keys = @()
        go_keys = @()
        anonymous = $true
        warp = [ordered]@{
            enabled = $true
            proxy_fallback = $true
            pool_size = 8
            stack = 'ipv6'
            source_ipv6 = ''
        }
        proxies = @('direct')
        proxyfile = ''
        upstream = [ordered]@{
            zen = 'https://opencode.ai/zen'
            go = 'https://opencode.ai/zen/go'
            anonymous = 'https://opencode.ai/inference'
        }
        retry = [ordered]@{
            max_attempts = 6
            timeout_seconds = 180
        }
        models = [ordered]@{
            refresh_seconds = 300
            protocols = [ordered]@{}
            free_only = $true
            aliases = [ordered]@{
                'deepseek-1214' = 'deepseek-v4.1-flash-free'
            }
        }
        reasoning = [ordered]@{
            effort = 'high'
            effort_by_model = [ordered]@{
                'muse-ember-1.1-free' = 'high'
            }
        }
        performance = [ordered]@{
            max_idle_conns = 256
            max_idle_conns_per_host = 64
            max_conns_per_host = 0
            idle_conn_timeout_seconds = 60
            connect_timeout_seconds = 10
            failure_cooldown_seconds = 15
            attempt_timeout_seconds = 0
            first_event_timeout_seconds = 0
            max_anonymous_exits = 32
        }
        logging = [ordered]@{
            level = 'info'
            ring_size = 1000
            dump_request_bodies = $false
        }
        webui = [ordered]@{
            enabled = $true
            listen = '127.0.0.1:8081'
            username = 'admin'
            password = 'changeme-changeme'
            session_ttl_minutes = 720
        }
    }
}

function Get-DefaultBridgeConfig {
    return [ordered]@{
        listen = '127.0.0.1'
        port = 8085
        upstream_url = 'https://openrouter.ai/api/v1'
        proxies = @(
            'http://127.0.0.1:2081',
            'http://127.0.0.1:8888',
            'direct'
        )
        timeout_seconds = 60
        retry_attempts = 3
        inject_headers = [ordered]@{
            'HTTP-Referer' = 'https://opencode.ai'
            'X-Title' = 'OpenCode PC Autonomous Bridge'
        }
        default_api_key = ''
        system_prompt_override = [ordered]@{
            enabled = $false
            mode = 'replace'
            prompt_file = '~/.config/openrouter-bridge/custom_system_prompt.md'
        }
    }
}

function Get-DefaultOpenCodeConfig {
    $tawanModels = [ordered]@{}
    foreach ($name in $script:OpenCodeModelLimits.Keys) {
        $limit = $script:OpenCodeModelLimits[$name]
        $tawanModels[$name] = [ordered]@{
            reasoning = $true
            reasoning_options = @(
                [ordered]@{
                    type = 'effort'
                    values = @($script:OpenCodeReasoningEfforts)
                }
            )
            limit = [ordered]@{
                context = [int]$limit['context']
                output = [int]$limit['output']
            }
        }
    }
    $openrouterModels = [ordered]@{}
    foreach ($name in @(
        'anthropic/claude-3.7-sonnet',
        'anthropic/claude-3.5-sonnet',
        'openai/gpt-4o',
        'openai/o3-mini',
        'deepseek/deepseek-chat',
        'google/gemini-2.5-pro',
        'meta-llama/llama-3.3-70b-instruct'
    )) {
        $openrouterModels[$name] = [ordered]@{}
    }
    return [ordered]@{
        '$schema' = 'https://opencode.ai/config.json'
        autoupdate = $false
        model = $script:OpenCodeDefaultModel
        compaction = [ordered]@{
            auto = $true
            prune = $true
            buffer = 4000
            keep = [ordered]@{
                tokens = 2000
            }
        }
        permission = [ordered]@{
            '*' = 'allow'
            bash = 'allow'
            read = 'allow'
            write = 'allow'
            edit = 'allow'
            glob = 'allow'
            grep = 'allow'
            list = 'allow'
            websearch = 'allow'
        }
        provider = [ordered]@{
            'tawan-unlimited' = [ordered]@{
                npm = '@ai-sdk/openai-compatible'
                name = 'tawan opencode unlimited'
                options = [ordered]@{
                    baseURL = 'http://127.0.0.1:8080/v1'
                    apiKey = 'local-test-key'
                }
                models = $tawanModels
            }
            openrouter = [ordered]@{
                npm = '@ai-sdk/openai-compatible'
                name = 'openrouter'
                options = [ordered]@{
                    baseURL = 'http://127.0.0.1:8085/v1'
                }
                models = $openrouterModels
            }
        }
    }
}

function Backup-InvalidConfig {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $dest = $Path + '.invalid-' + $stamp + '.bak'
    try {
        Copy-Item -LiteralPath $Path -Destination $dest -Force -ErrorAction Stop
        Write-Host "[!] Invalid config backed up: $dest" -ForegroundColor Yellow
    } catch { }
}

function Update-ProxyConfig {
    param([string]$Path = $script:ProxyConfig)
    $default = Get-DefaultProxyConfig
    $final = $default
    if (Test-Path -LiteralPath $Path) {
        try {
            $existing = ConvertFrom-JsoncFile -Path $Path
            if ($existing -is [System.Collections.IDictionary]) {
                $final = Merge-Deep -Base $default -Override $existing
            } else {
                Backup-InvalidConfig -Path $Path
                $final = $default
            }
        } catch {
            Backup-InvalidConfig -Path $Path
            $final = $default
        }
    }
    foreach ($name in @('warp', 'performance', 'retry', 'models', 'reasoning', 'logging', 'webui', 'upstream')) {
        if (-not ($final[$name] -is [System.Collections.IDictionary])) {
            $final[$name] = [ordered]@{}
        }
    }
    $warp = $final['warp']
    $warp['enabled'] = $true
    $warp['proxy_fallback'] = $true
    $warp['pool_size'] = 8
    $warp['stack'] = 'ipv6'
    if (-not $warp.Contains('source_ipv6')) { $warp['source_ipv6'] = '' }

    $performance = $final['performance']
    $performance['max_anonymous_exits'] = 32

    $retry = $final['retry']
    $retry['max_attempts'] = 6
    $retry['timeout_seconds'] = 180

    $models = $final['models']
    $models['free_only'] = $true
    if (-not ($models['aliases'] -is [System.Collections.IDictionary])) {
        $models['aliases'] = [ordered]@{}
    }
    $models['aliases']['deepseek-1214'] = 'deepseek-v4.1-flash-free'

    $reasoning = $final['reasoning']
    $reasoning['effort'] = 'high'
    if (-not ($reasoning['effort_by_model'] -is [System.Collections.IDictionary])) {
        $reasoning['effort_by_model'] = [ordered]@{}
    }
    $reasoning['effort_by_model']['muse-ember-1.1-free'] = 'high'

    if ($final.Contains('rotation')) { [void]$final.Remove('rotation') }
    Write-JsonFile -Path $Path -Object $final
    Write-Host "[+] Proxy config ready: $Path"
}

function Update-BridgeConfig {
    param([string]$Path = $script:BridgeConfig)
    $default = Get-DefaultBridgeConfig
    $final = $default
    if (Test-Path -LiteralPath $Path) {
        try {
            $existing = ConvertFrom-JsoncFile -Path $Path
            if ($existing -is [System.Collections.IDictionary]) {
                $final = Merge-Deep -Base $default -Override $existing
            } else {
                Backup-InvalidConfig -Path $Path
                $final = $default
            }
        } catch {
            Backup-InvalidConfig -Path $Path
            $final = $default
        }
    }
    if (-not ($final['inject_headers'] -is [System.Collections.IDictionary])) {
        $final['inject_headers'] = [ordered]@{}
    }
    if (-not ($final['system_prompt_override'] -is [System.Collections.IDictionary])) {
        $final['system_prompt_override'] = [ordered]@{}
    }
    Write-JsonFile -Path $Path -Object $final
    Write-Host "[+] Bridge config ready: $Path"
}

function Update-OpenCodeConfig {
    param([string]$Path = $script:OpenCodeConfig)
    $default = Get-DefaultOpenCodeConfig
    $final = $default
    if (Test-Path -LiteralPath $Path) {
        try {
            $existing = ConvertFrom-JsoncFile -Path $Path
            if ($existing -is [System.Collections.IDictionary]) {
                $final = Merge-Deep -Base $default -Override $existing
            } else {
                Backup-InvalidConfig -Path $Path
                $final = $default
            }
        } catch {
            Backup-InvalidConfig -Path $Path
            $final = $default
        }
    }

    if (-not ($final['compaction'] -is [System.Collections.IDictionary])) {
        $final['compaction'] = [ordered]@{}
    }
    $compaction = $final['compaction']
    $compaction['auto'] = $true
    $compaction['prune'] = $true
    $compaction['buffer'] = 4000
    if (-not ($compaction['keep'] -is [System.Collections.IDictionary])) {
        $compaction['keep'] = [ordered]@{}
    }
    $compaction['keep']['tokens'] = 2000

    if (-not ($final['provider'] -is [System.Collections.IDictionary])) {
        $final['provider'] = [ordered]@{}
    }
    $providers = $final['provider']
    foreach ($providerName in @($providers.Keys)) {
        $prov = $providers[$providerName]
        if ($prov -is [System.Collections.IDictionary] -and $prov['models'] -is [System.Collections.IDictionary]) {
            if ($prov['models'].Contains('subq-savant-1.4-free')) {
                [void]$prov['models'].Remove('subq-savant-1.4-free')
            }
        }
    }

    $defaultTawan = $default['provider']['tawan-unlimited']
    if (-not ($providers['tawan-unlimited'] -is [System.Collections.IDictionary])) {
        $providers['tawan-unlimited'] = [ordered]@{}
    }
    $tawan = Merge-Deep -Base $defaultTawan -Override $providers['tawan-unlimited']
    if (-not ($tawan['models'] -is [System.Collections.IDictionary])) {
        $tawan['models'] = [ordered]@{}
    }
    $tawanModels = $tawan['models']
    if ($tawanModels.Contains('subq-savant-1.4-free')) {
        [void]$tawanModels.Remove('subq-savant-1.4-free')
    }
    foreach ($name in $script:OpenCodeModelLimits.Keys) {
        if (-not ($tawanModels[$name] -is [System.Collections.IDictionary])) {
            $tawanModels[$name] = [ordered]@{}
        }
        $limit = $script:OpenCodeModelLimits[$name]
        $tawanModels[$name]['reasoning'] = $true
        $tawanModels[$name]['reasoning_options'] = @(
            [ordered]@{
                type = 'effort'
                values = @($script:OpenCodeReasoningEfforts)
            }
        )
        $tawanModels[$name]['limit'] = [ordered]@{
            context = [int]$limit['context']
            output = [int]$limit['output']
        }
    }
    $providers['tawan-unlimited'] = $tawan

    $defaultOpenrouter = $default['provider']['openrouter']
    if (-not ($providers['openrouter'] -is [System.Collections.IDictionary])) {
        $providers['openrouter'] = [ordered]@{}
    }
    $providers['openrouter'] = Merge-Deep -Base $defaultOpenrouter -Override $providers['openrouter']

    $model = $final['model']
    if (-not ($model -is [string]) -or -not $model -or $model -match 'subq-savant-1\.4-free') {
        $final['model'] = $script:OpenCodeDefaultModel
    }

    if (($final['plugin'] -is [System.Collections.IEnumerable]) -and -not ($final['plugin'] -is [string])) {
        $kept = New-Object System.Collections.ArrayList
        foreach ($item in $final['plugin']) {
            if ([string]$item -notmatch 'opencode-context-guard') {
                [void]$kept.Add($item)
            }
        }
        if ($kept.Count -gt 0) {
            $final['plugin'] = @($kept)
        } elseif ($final.Contains('plugin')) {
            [void]$final.Remove('plugin')
        }
    }

    Write-JsonFile -Path $Path -Object $final
    Write-Host "[+] OpenCode config ready: $Path"
}

function Test-OpenCodeConfigFile {
    param([string]$Path = $script:OpenCodeConfig)
    $result = [ordered]@{
        Exists = $false
        Valid = $false
        Model = ''
        MissingModels = @()
        HasSubq = $false
        Error = ''
    }
    if (-not (Test-Path -LiteralPath $Path)) {
        $result['Error'] = 'missing'
        return $result
    }
    $result['Exists'] = $true
    try {
        $cfg = ConvertFrom-JsoncFile -Path $Path
    } catch {
        $result['Error'] = $_.Exception.Message
        return $result
    }
    if (-not ($cfg -is [System.Collections.IDictionary])) {
        $result['Error'] = 'not a JSON object'
        return $result
    }
    $result['Valid'] = $true
    if ($cfg['model'] -is [string]) { $result['Model'] = [string]$cfg['model'] }
    $providers = $cfg['provider']
    if ($providers -is [System.Collections.IDictionary]) {
        foreach ($providerName in @($providers.Keys)) {
            $prov = $providers[$providerName]
            if ($prov -is [System.Collections.IDictionary] -and $prov['models'] -is [System.Collections.IDictionary]) {
                if ($prov['models'].Contains('subq-savant-1.4-free')) { $result['HasSubq'] = $true }
            }
        }
        $tawan = $providers['tawan-unlimited']
        $models = $null
        if ($tawan -is [System.Collections.IDictionary]) { $models = $tawan['models'] }
        $missing = @()
        foreach ($name in $script:OpenCodeModelLimits.Keys) {
            if (-not ($models -is [System.Collections.IDictionary]) -or -not $models.Contains($name)) {
                $missing += $name
            }
        }
        $result['MissingModels'] = $missing
    } else {
        $result['MissingModels'] = @($script:OpenCodeModelLimits.Keys)
    }
    return $result
}
