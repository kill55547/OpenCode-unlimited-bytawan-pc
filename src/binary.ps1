# tawan opencode unlimited PC - OpenCode binary patching helpers
# Requires common.ps1 to be dot-sourced first.

$script:GlmPatchTarget = '["glm-5.2","glm-5-2","glm-5p2"]'
$script:GlmPatchReplacement = '["glm-5.2","glm-5.3","glm-5p3"]'

function Initialize-BinaryPatcher {
    if ('Tawan.BinaryPatcher' -as [type]) { return }
    $source = @'
using System;
using System.IO;

namespace Tawan
{
    public static class BinaryPatcher
    {
        private static byte[] Encode(string text)
        {
            if (text == null) throw new ArgumentNullException("text");
            byte[] bytes = System.Text.Encoding.UTF8.GetBytes(text);
            if (bytes.Length == 0) throw new ArgumentException("Pattern cannot be empty.", "text");
            return bytes;
        }

        public static int Count(string path, string patternText)
        {
            if (string.IsNullOrEmpty(path)) throw new ArgumentNullException("path");
            if (!File.Exists(path)) throw new FileNotFoundException("File not found", path);
            byte[] pattern = Encode(patternText);
            byte[] data = File.ReadAllBytes(path);
            int count = 0;
            int last = data.Length - pattern.Length;
            for (int i = 0; i <= last; i++)
            {
                bool match = true;
                for (int j = 0; j < pattern.Length; j++)
                {
                    if (data[i + j] != pattern[j])
                    {
                        match = false;
                        break;
                    }
                }
                if (match)
                {
                    count++;
                    i += pattern.Length - 1;
                }
            }
            return count;
        }

        public static int Replace(string path, string patternText, string replacementText)
        {
            if (string.IsNullOrEmpty(path)) throw new ArgumentNullException("path");
            if (!File.Exists(path)) throw new FileNotFoundException("File not found", path);
            byte[] pattern = Encode(patternText);
            byte[] replacement = Encode(replacementText);
            if (pattern.Length != replacement.Length)
            {
                throw new ArgumentException("Pattern and replacement must be the same byte length.");
            }
            byte[] data = File.ReadAllBytes(path);
            int count = 0;
            int last = data.Length - pattern.Length;
            for (int i = 0; i <= last; i++)
            {
                bool match = true;
                for (int j = 0; j < pattern.Length; j++)
                {
                    if (data[i + j] != pattern[j])
                    {
                        match = false;
                        break;
                    }
                }
                if (match)
                {
                    Buffer.BlockCopy(replacement, 0, data, i, replacement.Length);
                    count++;
                    i += pattern.Length - 1;
                }
            }
            if (count == 0) return 0;

            string tempPath = path + ".tawan-" + Guid.NewGuid().ToString("N") + ".tmp";
            try
            {
                File.WriteAllBytes(tempPath, data);
                File.Copy(tempPath, path, true);
            }
            finally
            {
                try
                {
                    if (File.Exists(tempPath)) File.Delete(tempPath);
                }
                catch { }
            }
            return count;
        }
    }
}
'@
    Add-Type -TypeDefinition $source -Language CSharp
}

function Get-GlmPatchStatus {
    param([string]$Path)
    $status = [ordered]@{
        TargetCount = 0
        ReplacementCount = 0
        State = 'missing'
        Error = ''
    }
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) {
        $status['State'] = 'missing'
        return $status
    }
    try {
        Initialize-BinaryPatcher
        $status['TargetCount'] = [int]([Tawan.BinaryPatcher]::Count($Path, $script:GlmPatchTarget))
        $status['ReplacementCount'] = [int]([Tawan.BinaryPatcher]::Count($Path, $script:GlmPatchReplacement))
        if ($status['TargetCount'] -gt 0 -and $status['ReplacementCount'] -eq 0) {
            $status['State'] = 'unpatched'
        } elseif ($status['TargetCount'] -eq 0 -and $status['ReplacementCount'] -gt 0) {
            $status['State'] = 'patched'
        } elseif ($status['TargetCount'] -gt 0 -and $status['ReplacementCount'] -gt 0) {
            $status['State'] = 'mixed'
        } else {
            $status['State'] = 'unknown'
        }
    } catch {
        $status['State'] = 'error'
        $status['Error'] = $_.Exception.Message
    }
    return $status
}

function Invoke-GlmPatch {
    param([string]$Path)
    $before = Get-GlmPatchStatus -Path $Path
    if ($before['State'] -eq 'patched') { return 0 }
    if ($before['State'] -eq 'missing') { throw "OpenCode binary not found: $Path" }
    if ($before['State'] -eq 'error') { throw "Cannot inspect OpenCode binary: $($before['Error'])" }
    if ($before['State'] -eq 'unknown') { return -1 }
    try {
        $replaced = [int]([Tawan.BinaryPatcher]::Replace(
            $Path,
            $script:GlmPatchTarget,
            $script:GlmPatchReplacement
        ))
    } catch {
        throw "GLM patch failed: $($_.Exception.Message)"
    }
    $after = Get-GlmPatchStatus -Path $Path
    if ($after['State'] -ne 'patched') {
        throw "GLM patch verification failed (state: $($after['State']))."
    }
    return $replaced
}
