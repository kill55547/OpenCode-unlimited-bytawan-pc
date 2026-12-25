# tawan opencode unlimited PC - hidden logon starter
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

function Test-BridgeKeyConfigured {
    if ([Environment]::GetEnvironmentVariable('OPENROUTER_API_KEY')) { return $true }
    if (Test-Path -LiteralPath $script:BridgeConfig) {
        try {
            $cfg = ConvertFrom-JsoncFile -Path $script:BridgeConfig
            if ($cfg -is [System.Collections.IDictionary] -and $cfg['default_api_key']) {
                $value = ([string]$cfg['default_api_key']).Trim()
                if ($value) { return $true }
            }
        } catch { }
    }
    return $false
}

$proxyScript = Join-Path $PSScriptRoot 'proxy.ps1'
if (Test-Path -LiteralPath $proxyScript) {
    try {
        [void](Invoke-ChildPowerShell -ScriptPath $proxyScript -ScriptArgs @('start'))
    } catch { }
}

if (Test-BridgeKeyConfigured) {
    $bridgeScript = Join-Path $PSScriptRoot 'bridge.ps1'
    if (Test-Path -LiteralPath $bridgeScript) {
        try {
            [void](Invoke-ChildPowerShell -ScriptPath $bridgeScript -ScriptArgs @('start'))
        } catch { }
    }
}

exit 0
