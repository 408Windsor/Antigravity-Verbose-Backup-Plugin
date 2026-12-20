# PreToolUse lifecycle hook for the Antigravity verbose-backup plugin.
# Reads the hook JSON payload from stdin, snapshots any existing target file(s)
# before modification, and always returns {"decision":"allow"} on stdout.

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

try {
    [Console]::InputEncoding = [System.Text.UTF8Encoding]::new($false)
    [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
}
catch {
    # Ignore console encoding setup issues in non-interactive hosts
}

. (Join-Path $PSScriptRoot 'backup_core.ps1')

try {
    $rawInput = [Console]::In.ReadToEnd()
    if (-not [string]::IsNullOrWhiteSpace($rawInput)) {
        $rawInput = $rawInput.TrimStart([char]0xFEFF)
        $payload = $rawInput | ConvertFrom-Json

        $cwd = ''
        $cwdVal = Get-ObjectPropertyValue -Object $payload -Names @('cwd')
        if ($cwdVal -is [string]) {
            $cwd = $cwdVal
        }

        $wsList = New-Object System.Collections.Generic.List[string]
        $wsVal = Get-ObjectPropertyValue -Object $payload -Names @('workspacePaths', 'workspace_paths')
        if ($null -ne $wsVal) {
            foreach ($w in @($wsVal)) {
                if ($w -is [string] -and -not [string]::IsNullOrWhiteSpace($w)) {
                    $wsList.Add($w)
                }
            }
        }
        $workspacePaths = $wsList.ToArray()

        $baseDir = $cwd
        if ([string]::IsNullOrWhiteSpace($baseDir) -and $workspacePaths.Length -gt 0) {
            $baseDir = $workspacePaths[0]
        }

        $ops = @(Get-BackupOperationsFromPayload -Payload $payload -BaseDir $baseDir)
        $opMap = [ordered]@{}

        # Expand paths (including wildcards/recursive deletes) and merge duplicates preferring IsDelete=$true
        $maxFilesPerDir = 500
        foreach ($op in $ops) {
            if ($null -eq $op -or [string]::IsNullOrWhiteSpace($op.Path)) {
                continue
            }

            $opBase = if (-not [string]::IsNullOrWhiteSpace($op.BaseDir)) { $op.BaseDir } else { $baseDir }
            $expandedRaw = Expand-UserPath -RawPath $op.Path
            if ([string]::IsNullOrWhiteSpace($expandedRaw)) {
                continue
            }

            $candidatePaths = New-Object System.Collections.Generic.List[string]
            if ($op.IsDelete -and ($expandedRaw.Contains('*') -or $expandedRaw.Contains('?'))) {
                $pattern = $expandedRaw
                if (-not [System.IO.Path]::IsPathRooted($pattern) -and -not [string]::IsNullOrWhiteSpace($opBase)) {
                    $pattern = Join-Path (Expand-UserPath -RawPath $opBase) $pattern
                }
                $matches = @(Get-Item -Path $pattern -Force -ErrorAction SilentlyContinue)
                foreach ($m in $matches) {
                    if ($m.PSIsContainer) {
                        if ($op.Recurse) {
                            $dirFiles = @(Get-ChildItem -LiteralPath $m.FullName -Recurse -File -Force -ErrorAction SilentlyContinue | Select-Object -First $maxFilesPerDir)
                            foreach ($df in $dirFiles) {
                                $candidatePaths.Add($df.FullName)
                            }
                        }
                    }
                    else {
                        $candidatePaths.Add($m.FullName)
                    }
                }
            }
            else {
                $resolvedTarget = Normalize-FsPath -Path $op.Path -BaseDir $opBase
                if ([string]::IsNullOrWhiteSpace($resolvedTarget)) {
                    continue
                }
                if ($op.IsDelete -and [System.IO.Directory]::Exists($resolvedTarget)) {
                    if ($op.Recurse) {
                        $dirFiles = @(Get-ChildItem -LiteralPath $resolvedTarget -Recurse -File -Force -ErrorAction SilentlyContinue | Select-Object -First $maxFilesPerDir)
                        foreach ($df in $dirFiles) {
                            $candidatePaths.Add($df.FullName)
                        }
                    }
                }
                else {
                    $candidatePaths.Add($resolvedTarget)
                }
            }

            foreach ($targetPath in $candidatePaths) {
                $normPath = Normalize-FsPath -Path $targetPath -BaseDir $opBase
                if ([string]::IsNullOrWhiteSpace($normPath)) {
                    continue
                }
                $key = $normPath.ToLowerInvariant()
                if ($opMap.Contains($key)) {
                    if ($op.IsDelete) {
                        $opMap[$key].IsDelete = $true
                    }
                }
                else {
                    $opMap[$key] = @{
                        Path     = $normPath
                        IsDelete = [bool]$op.IsDelete
                    }
                }
            }
        }

        foreach ($entry in $opMap.Values) {
            $wsRoot = Find-WorkspaceRoot -TargetFile $entry.Path -WorkspacePaths $workspacePaths -Cwd $cwd
            $config = Resolve-BackupLocation -WorkspaceRoot $wsRoot
            [void](Copy-FilePermanentBackup -TargetFile $entry.Path -WorkspaceRoot $wsRoot -BackupConfig $config -IsDelete:($entry.IsDelete))
        }
    }
}
catch {
    # Log diagnostic to stderr only; never corrupt stdout or block tool execution.
    try {
        [Console]::Error.WriteLine("[verbose-backup] PreToolUse warning: $($_.Exception.Message)")
    }
    catch {
        # Ignore stderr failure
    }
}
finally {
    [Console]::Out.WriteLine('{"decision":"allow"}')
}

exit 0
