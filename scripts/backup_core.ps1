# Shared core utilities for the Antigravity verbose-backup plugin.
# Compatible with Windows PowerShell 5.1+ and PowerShell 7+.

Set-StrictMode -Version Latest

function Get-UserHomeDir {
    $profileDir = [Environment]::GetFolderPath('UserProfile')
    if (-not [string]::IsNullOrWhiteSpace($profileDir)) {
        return $profileDir
    }
    if (-not [string]::IsNullOrWhiteSpace($HOME)) {
        return $HOME
    }
    return $env:USERPROFILE
}

function Get-BackupConfigPath {
    return (Join-Path (Get-UserHomeDir) '.antigravity-backup.json')
}

function Expand-UserPath {
    param(
        [Parameter(Mandatory = $false)]
        [string]$RawPath
    )

    if ([string]::IsNullOrWhiteSpace($RawPath)) {
        return ''
    }

    $p = $RawPath.Trim()

    # Strip wrapping quotes if present
    if (($p.StartsWith('"') -and $p.EndsWith('"')) -or ($p.StartsWith("'") -and $p.EndsWith("'"))) {
        if ($p.Length -ge 2) {
            $p = $p.Substring(1, $p.Length - 2).Trim()
        }
    }

    # Handle file:// URIs (e.g., file:///F:/My%20Project)
    if ($p -match '^[Ff][Ii][Ll][Ee]://') {
        try {
            $uri = [System.Uri]$p
            $p = $uri.LocalPath
        }
        catch {
            $p = $p -replace '^[Ff][Ii][Ll][Ee]:///', ''
        }
    }

    # Expand ~ prefix
    $homeDir = Get-UserHomeDir
    if ($p -eq '~') {
        $p = $homeDir
    }
    elseif ($p.StartsWith('~/') -or $p.StartsWith('~\')) {
        $p = Join-Path $homeDir ($p.Substring(2))
    }

    # Expand %ENVVAR% references
    $p = [Environment]::ExpandEnvironmentVariables($p)

    # Expand $HOME / ${HOME} references safely (preserving spaces and special chars)
    if ($p -eq '$HOME' -or $p.StartsWith('$HOME/') -or $p.StartsWith('$HOME\')) {
        $p = $homeDir + $p.Substring(5)
    }
    elseif ($p -eq '${HOME}' -or $p.StartsWith('${HOME}/') -or $p.StartsWith('${HOME}\')) {
        $p = $homeDir + $p.Substring(7)
    }

    return $p
}

function Normalize-FsPath {
    param(
        [Parameter(Mandatory = $false)]
        [string]$Path,
        [Parameter(Mandatory = $false)]
        [string]$BaseDir = ''
    )

    $expanded = Expand-UserPath -RawPath $Path
    if ([string]::IsNullOrWhiteSpace($expanded)) {
        return ''
    }

    try {
        if (-not [System.IO.Path]::IsPathRooted($expanded)) {
            if (-not [string]::IsNullOrWhiteSpace($BaseDir)) {
                $expandedBase = Expand-UserPath -RawPath $BaseDir
                $expanded = Join-Path $expandedBase $expanded
            }
        }
        $full = [System.IO.Path]::GetFullPath($expanded)
        $root = [System.IO.Path]::GetPathRoot($full)
        if ($full.Length -gt $root.Length) {
            $full = $full.TrimEnd('\', '/')
        }
        return $full
    }
    catch {
        return $expanded
    }
}

function Test-IsPathInside {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ChildPath,
        [Parameter(Mandatory = $true)]
        [string]$ParentPath
    )

    if ([string]::IsNullOrWhiteSpace($ChildPath) -or [string]::IsNullOrWhiteSpace($ParentPath)) {
        return $false
    }

    $normChild = Normalize-FsPath -Path $ChildPath
    $normParent = Normalize-FsPath -Path $ParentPath
    if ([string]::IsNullOrWhiteSpace($normChild) -or [string]::IsNullOrWhiteSpace($normParent)) {
        return $false
    }

    if ($normChild.Equals($normParent, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $true
    }

    $prefix = $normParent
    if (-not $prefix.EndsWith('\')) {
        $prefix = $prefix + '\'
    }

    return $normChild.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)
}

function Get-RelativeSubPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FullPath,
        [Parameter(Mandatory = $true)]
        [string]$BasePath
    )

    $normFull = Normalize-FsPath -Path $FullPath
    $normBase = Normalize-FsPath -Path $BasePath

    if ($normFull.Equals($normBase, [System.StringComparison]::OrdinalIgnoreCase)) {
        return ''
    }

    $prefix = $normBase
    if (-not $prefix.EndsWith('\')) {
        $prefix = $prefix + '\'
    }

    if ($normFull.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $normFull.Substring($prefix.Length)
    }

    return $null
}

function Read-BackupConfigFile {
    $configPath = Get-BackupConfigPath
    if (-not [System.IO.File]::Exists($configPath)) {
        return $null
    }

    try {
        $raw = [System.IO.File]::ReadAllText($configPath, [System.Text.Encoding]::UTF8)
        if ([string]::IsNullOrWhiteSpace($raw)) {
            return $null
        }
        return ($raw | ConvertFrom-Json)
    }
    catch {
        return $null
    }
}

function Get-ObjectPropertyValue {
    param(
        [Parameter(Mandatory = $false)]
        $Object,
        [Parameter(Mandatory = $true)]
        [string[]]$Names
    )

    if ($null -eq $Object) {
        return $null
    }

    $props = $Object.PSObject.Properties
    foreach ($name in $Names) {
        foreach ($prop in $props) {
            if ($prop.Name.Equals($name, [System.StringComparison]::OrdinalIgnoreCase)) {
                return $prop.Value
            }
        }
    }
    return $null
}

function Resolve-BackupLocation {
    param(
        [Parameter(Mandatory = $false)]
        [string]$WorkspaceRoot = ''
    )

    $configPath = Get-BackupConfigPath
    $envVal = $env:ANTIGRAVITY_BACKUP_DIR
    $configObj = Read-BackupConfigFile
    $configBackupDir = ''
    if ($null -ne $configObj) {
        $val = Get-ObjectPropertyValue -Object $configObj -Names @('backupDir')
        if ($val -is [string] -and -not [string]::IsNullOrWhiteSpace($val)) {
            $configBackupDir = Normalize-FsPath -Path $val
        }
    }

    # Priority 1: Environment variable ANTIGRAVITY_BACKUP_DIR
    if (-not [string]::IsNullOrWhiteSpace($envVal)) {
        $resolvedEnv = Normalize-FsPath -Path $envVal
        return @{
            BackupDir       = $resolvedEnv
            Source          = 'env'
            IsCentral       = $true
            ConfigPath      = $configPath
            ConfigBackupDir = $configBackupDir
            EnvBackupDir    = $resolvedEnv
        }
    }

    # Priority 2: Local config file ~/.antigravity-backup.json ("backupDir")
    if (-not [string]::IsNullOrWhiteSpace($configBackupDir)) {
        return @{
            BackupDir       = $configBackupDir
            Source          = 'config'
            IsCentral       = $true
            ConfigPath      = $configPath
            ConfigBackupDir = $configBackupDir
            EnvBackupDir    = ''
        }
    }

    # Priority 3: Fallback default .agyBackup/ inside current workspace root
    $effectiveWs = $WorkspaceRoot
    if ([string]::IsNullOrWhiteSpace($effectiveWs)) {
        $effectiveWs = (Get-Location).Path
    }
    $normWs = Normalize-FsPath -Path $effectiveWs
    $defaultDir = Join-Path $normWs '.agyBackup'

    return @{
        BackupDir       = (Normalize-FsPath -Path $defaultDir)
        Source          = 'default'
        IsCentral       = $false
        ConfigPath      = $configPath
        ConfigBackupDir = ''
        EnvBackupDir    = ''
    }
}

function Find-WorkspaceRoot {
    param(
        [Parameter(Mandatory = $true)]
        [string]$TargetFile,
        [Parameter(Mandatory = $false)]
        [string[]]$WorkspacePaths = @(),
        [Parameter(Mandatory = $false)]
        [string]$Cwd = ''
    )

    $normTarget = Normalize-FsPath -Path $TargetFile
    $bestMatch = ''

    # 1. Longest matching prefix in WorkspacePaths
    if ($null -ne $WorkspacePaths) {
        foreach ($ws in $WorkspacePaths) {
            if ([string]::IsNullOrWhiteSpace($ws)) { continue }
            $normWs = Normalize-FsPath -Path $ws
            if ([string]::IsNullOrWhiteSpace($normWs)) { continue }
            if (Test-IsPathInside -ChildPath $normTarget -ParentPath $normWs) {
                if ($normWs.Length -gt $bestMatch.Length) {
                    $bestMatch = $normWs
                }
            }
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($bestMatch)) {
        return $bestMatch
    }

    # 2. Cwd if it contains TargetFile
    if (-not [string]::IsNullOrWhiteSpace($Cwd)) {
        $normCwd = Normalize-FsPath -Path $Cwd
        if (Test-IsPathInside -ChildPath $normTarget -ParentPath $normCwd) {
            return $normCwd
        }
    }

    # 3. First valid workspace path or Cwd
    if ($null -ne $WorkspacePaths) {
        foreach ($ws in $WorkspacePaths) {
            if (-not [string]::IsNullOrWhiteSpace($ws)) {
                return (Normalize-FsPath -Path $ws)
            }
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($Cwd)) {
        return (Normalize-FsPath -Path $Cwd)
    }

    # 4. Walk upward from target file directory for .git, else parent directory
    $dir = [System.IO.Path]::GetDirectoryName($normTarget)
    $cursor = $dir
    while (-not [string]::IsNullOrWhiteSpace($cursor)) {
        if (Test-Path -LiteralPath (Join-Path $cursor '.git')) {
            return $cursor
        }
        $parent = [System.IO.Path]::GetDirectoryName($cursor)
        if ($parent -eq $cursor) { break }
        $cursor = $parent
    }

    return $dir
}

function Test-IsExcludedPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$TargetFile,
        [Parameter(Mandatory = $true)]
        [string]$BackupRoot
    )

    $normTarget = Normalize-FsPath -Path $TargetFile
    if ([string]::IsNullOrWhiteSpace($normTarget)) {
        return $true
    }

    # Exclude anything inside the configured backup directory itself
    if (-not [string]::IsNullOrWhiteSpace($BackupRoot)) {
        if (Test-IsPathInside -ChildPath $normTarget -ParentPath $BackupRoot) {
            return $true
        }
    }

    # Exclude anything inside .git/ or node_modules/
    $segments = $normTarget -split '[\\/]'
    foreach ($seg in $segments) {
        if ($seg.Equals('.git', [System.StringComparison]::OrdinalIgnoreCase) -or
            $seg.Equals('node_modules', [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }

    return $false
}

function Split-BackupFileName {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FileName
    )

    # Preserve dotfiles with no secondary extension (e.g. .env -> Base='.env', Ext='')
    if ($FileName.StartsWith('.') -and ($FileName.IndexOf('.', 1) -lt 0)) {
        return @{
            Base = $FileName
            Ext  = ''
        }
    }

    $base = [System.IO.Path]::GetFileNameWithoutExtension($FileName)
    $ext = [System.IO.Path]::GetExtension($FileName)
    return @{
        Base = $base
        Ext  = $ext
    }
}

function Get-ProjectFolderName {
    param(
        [Parameter(Mandatory = $true)]
        [string]$WorkspaceRoot
    )

    $normWs = Normalize-FsPath -Path $WorkspaceRoot
    $leaf = [System.IO.Path]::GetFileName($normWs)
    if ([string]::IsNullOrWhiteSpace($leaf)) {
        # Drive root such as C:\
        $drive = ($normWs -replace '[:\\/]+', '')
        if ([string]::IsNullOrWhiteSpace($drive)) {
            return '_root'
        }
        return "drive_$drive"
    }
    return $leaf
}

function Get-ExternalSubPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FullFilePath
    )

    $norm = Normalize-FsPath -Path $FullFilePath
    $dir = [System.IO.Path]::GetDirectoryName($norm)
    if ([string]::IsNullOrWhiteSpace($dir)) {
        return '_external'
    }

    if ($dir -match '^([A-Za-z]):\\?(.*)$') {
        $drive = $Matches[1].ToUpperInvariant()
        $rest = $Matches[2].TrimStart('\')
        if ([string]::IsNullOrWhiteSpace($rest)) {
            return (Join-Path '_external' $drive)
        }
        return (Join-Path (Join-Path '_external' $drive) $rest)
    }

    $sanitized = ($dir.TrimStart('\', '/') -replace '[:*?"<>|]', '_')
    return (Join-Path '_external' $sanitized)
}

function Copy-FilePermanentBackup {
    param(
        [Parameter(Mandatory = $true)]
        [string]$TargetFile,
        [Parameter(Mandatory = $false)]
        [string]$WorkspaceRoot = '',
        [Parameter(Mandatory = $false)]
        [hashtable]$BackupConfig = $null,
        [Parameter(Mandatory = $false)]
        [switch]$IsDelete
    )

    $normTarget = Normalize-FsPath -Path $TargetFile
    if ([string]::IsNullOrWhiteSpace($normTarget)) {
        return $null
    }

    # Only snapshot existing regular files
    if (-not [System.IO.File]::Exists($normTarget)) {
        return $null
    }

    if ($null -eq $BackupConfig) {
        $BackupConfig = Resolve-BackupLocation -WorkspaceRoot $WorkspaceRoot
    }

    $backupRoot = $BackupConfig.BackupDir
    if (Test-IsExcludedPath -TargetFile $normTarget -BackupRoot $backupRoot) {
        return $null
    }

    $relSubPath = $null
    if (-not [string]::IsNullOrWhiteSpace($WorkspaceRoot)) {
        $relSubPath = Get-RelativeSubPath -FullPath $normTarget -BasePath $WorkspaceRoot
    }

    if ($null -ne $relSubPath) {
        $relDir = [System.IO.Path]::GetDirectoryName($relSubPath)
        if ($BackupConfig.IsCentral) {
            $projectName = Get-ProjectFolderName -WorkspaceRoot $WorkspaceRoot
            $baseDestDir = Join-Path $backupRoot $projectName
        }
        else {
            $baseDestDir = $backupRoot
        }

        if (-not [string]::IsNullOrWhiteSpace($relDir)) {
            $destDir = Join-Path $baseDestDir $relDir
        }
        else {
            $destDir = $baseDestDir
        }
    }
    else {
        $extSub = Get-ExternalSubPath -FullFilePath $normTarget
        $destDir = Join-Path $backupRoot $extSub
    }

    [void][System.IO.Directory]::CreateDirectory($destDir)

    $fileName = [System.IO.Path]::GetFileName($normTarget)
    $timestamp = [DateTime]::Now.ToString('yyyy-MM-dd_HHmmss', [System.Globalization.CultureInfo]::InvariantCulture)
    $suffix = if ($IsDelete) { '.deleted.bak' } else { '.bak' }

    $collisionIndex = 0
    while ($true) {
        if ($collisionIndex -eq 0) {
            $destFileName = "$fileName.$timestamp$suffix"
        }
        else {
            $destFileName = "$fileName.${timestamp}_${collisionIndex}$suffix"
        }
        $destPath = Join-Path $destDir $destFileName

        $dstStream = $null
        $srcStream = $null
        try {
            # FileMode.CreateNew atomically guarantees we NEVER overwrite an existing backup
            $dstStream = New-Object System.IO.FileStream(
                $destPath,
                [System.IO.FileMode]::CreateNew,
                [System.IO.FileAccess]::Write,
                [System.IO.FileShare]::None
            )
            $srcStream = New-Object System.IO.FileStream(
                $normTarget,
                [System.IO.FileMode]::Open,
                [System.IO.FileAccess]::Read,
                [System.IO.FileShare]::ReadWrite
            )
            $srcStream.CopyTo($dstStream)
            return $destPath
        }
        catch [System.IO.IOException] {
            if ([System.IO.File]::Exists($destPath)) {
                $collisionIndex++
                if ($collisionIndex -gt 10000) {
                    throw
                }
                continue
            }
            throw
        }
        finally {
            if ($null -ne $srcStream) { $srcStream.Dispose() }
            if ($null -ne $dstStream) { $dstStream.Dispose() }
        }
    }
}

function Get-TargetPathsFromPayload {
    param(
        [Parameter(Mandatory = $true)]
        $Payload
    )

    $found = New-Object System.Collections.Generic.List[string]
    $toolCall = Get-ObjectPropertyValue -Object $Payload -Names @('toolCall', 'tool_call')
    if ($null -eq $toolCall) {
        return @()
    }

    $argsObj = Get-ObjectPropertyValue -Object $toolCall -Names @('args', 'arguments', 'input')
    if ($null -eq $argsObj) {
        return @()
    }

    # 1. Direct single-file path argument names used across Antigravity tools
    $singleKeys = @(
        'Path', 'TargetFile', 'target_file', 'file_path', 'filePath',
        'AbsolutePath', 'absolute_path', 'filename', 'fileName',
        'DestinationPath', 'destination_path', 'file'
    )
    $directPath = Get-ObjectPropertyValue -Object $argsObj -Names $singleKeys
    if ($directPath -is [string] -and -not [string]::IsNullOrWhiteSpace($directPath)) {
        $found.Add($directPath.Trim())
    }

    # 2. Array path arguments if any batch edit tool provides them
    $arrayKeys = @('Paths', 'paths', 'files', 'target_files', 'TargetFiles')
    $arrayPaths = Get-ObjectPropertyValue -Object $argsObj -Names $arrayKeys
    if ($null -ne $arrayPaths -and -not ($arrayPaths -is [string])) {
        foreach ($item in $arrayPaths) {
            if ($item -is [string] -and -not [string]::IsNullOrWhiteSpace($item)) {
                $found.Add($item.Trim())
            }
        }
    }

    # 3. Patch text payloads (apply_patch / unified diff)
    $patchKeys = @('patch', 'diff', 'patchText', 'patch_text', 'input')
    $patchText = Get-ObjectPropertyValue -Object $argsObj -Names $patchKeys
    if ($patchText -is [string] -and -not [string]::IsNullOrWhiteSpace($patchText)) {
        $lines = $patchText -split "`r?`n"
        foreach ($line in $lines) {
            if ($line -match '^\*\*\*\s+(?:Update|Delete)\s+File:\s*(.+?)\s*$') {
                $candidate = $Matches[1].Trim()
                if (-not [string]::IsNullOrWhiteSpace($candidate)) {
                    $found.Add($candidate)
                }
            }
            elseif ($line -match '^(?:---|\+\+\+)\s+(?:[ab]/)?([^\t]+)') {
                $candidate = $Matches[1].Trim()
                if (-not [string]::IsNullOrWhiteSpace($candidate) -and
                    $candidate -ne '/dev/null' -and
                    $candidate -ne 'dev/null') {
                    $found.Add($candidate)
                }
            }
        }
    }

    # Deduplicate while preserving order
    $seen = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
    $unique = New-Object System.Collections.Generic.List[string]
    foreach ($p in $found) {
        if ($seen.Add($p)) {
            $unique.Add($p)
        }
    }

    return $unique.ToArray()
}

function Split-CommandSegments {
    param(
        [Parameter(Mandatory = $true)]
        [string]$CommandLine
    )

    $segments = New-Object System.Collections.Generic.List[string]
    $current = New-Object System.Text.StringBuilder
    $inSingle = $false
    $inDouble = $false
    $len = $CommandLine.Length

    for ($i = 0; $i -lt $len; $i++) {
        $ch = $CommandLine[$i]

        if ($ch -eq "'" -and -not $inDouble) {
            $inSingle = -not $inSingle
            [void]$current.Append($ch)
            continue
        }
        if ($ch -eq '"' -and -not $inSingle) {
            if ($i -gt 0 -and $CommandLine[$i - 1] -eq '`') {
                [void]$current.Append($ch)
                continue
            }
            $inDouble = -not $inDouble
            [void]$current.Append($ch)
            continue
        }

        if (-not $inSingle -and -not $inDouble) {
            if ($ch -eq ';' -or $ch -eq "`n" -or $ch -eq "`r") {
                $seg = $current.ToString().Trim()
                if (-not [string]::IsNullOrWhiteSpace($seg)) {
                    $segments.Add($seg)
                }
                [void]$current.Clear()
                continue
            }
            if (($ch -eq '&' -or $ch -eq '|') -and ($i + 1 -lt $len) -and $CommandLine[$i + 1] -eq $ch) {
                $seg = $current.ToString().Trim()
                if (-not [string]::IsNullOrWhiteSpace($seg)) {
                    $segments.Add($seg)
                }
                [void]$current.Clear()
                $i++
                continue
            }
        }

        [void]$current.Append($ch)
    }

    $last = $current.ToString().Trim()
    if (-not [string]::IsNullOrWhiteSpace($last)) {
        $segments.Add($last)
    }

    return $segments.ToArray()
}

function Split-CommandTokens {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Segment
    )

    $tokens = New-Object System.Collections.Generic.List[string]
    $current = New-Object System.Text.StringBuilder
    $inSingle = $false
    $inDouble = $false
    $hasToken = $false
    $len = $Segment.Length

    for ($i = 0; $i -lt $len; $i++) {
        $ch = $Segment[$i]

        if ($ch -eq "'" -and -not $inDouble) {
            $inSingle = -not $inSingle
            $hasToken = $true
            continue
        }
        if ($ch -eq '"' -and -not $inSingle) {
            if ($i -gt 0 -and $Segment[$i - 1] -eq '`') {
                [void]$current.Append($ch)
                $hasToken = $true
                continue
            }
            $inDouble = -not $inDouble
            $hasToken = $true
            continue
        }

        if (-not $inSingle -and -not $inDouble) {
            # Stop parsing arguments at pipe or redirection operators
            if ($ch -eq '|' -or $ch -eq '>') {
                break
            }
            # Ignore 2>, 1>, *>, etc. redirection prefixes
            if ($ch -match '^[0-9*]$' -and ($i + 1 -lt $len) -and $Segment[$i + 1] -eq '>' -and -not $hasToken) {
                break
            }
            if ([char]::IsWhiteSpace($ch) -or $ch -eq ',') {
                if ($hasToken) {
                    $tokens.Add($current.ToString())
                    [void]$current.Clear()
                    $hasToken = $false
                }
                continue
            }
        }

        [void]$current.Append($ch)
        $hasToken = $true
    }

    if ($hasToken) {
        $tokens.Add($current.ToString())
    }

    return $tokens.ToArray()
}

function Get-DeleteTargetsFromCommandLine {
    param(
        [Parameter(Mandatory = $true)]
        [string]$CommandLine,
        [Parameter(Mandatory = $false)]
        [string]$BaseDir = '',
        [Parameter(Mandatory = $false)]
        [int]$Depth = 0
    )

    if ($Depth -gt 2 -or [string]::IsNullOrWhiteSpace($CommandLine)) {
        return @()
    }

    # Fast-path exit when no deletion verb appears anywhere in the command line
    if ($CommandLine -notmatch '(?i)\b(remove-item|rm|ri|del|erase|rmdir|rd|unlink)\b') {
        return @()
    }

    $results = New-Object System.Collections.Generic.List[object]
    $currentDir = $BaseDir
    $segments = @(Split-CommandSegments -CommandLine $CommandLine)

    foreach ($seg in $segments) {
        $tokens = @(Split-CommandTokens -Segment $seg)
        if ($tokens.Length -eq 0) { continue }

        $idx = 0
        $cmd = $tokens[$idx].ToLowerInvariant()

        # Unwrap cmd /c or powershell -Command wrappers when present
        if (($cmd -eq 'cmd' -or $cmd -eq 'cmd.exe') -and $tokens.Length -ge 3) {
            for ($k = 1; $k -lt $tokens.Length; $k++) {
                if ($tokens[$k].ToLowerInvariant() -eq '/c' -and ($k + 1 -lt $tokens.Length)) {
                    $inner = ($tokens[($k + 1)..($tokens.Length - 1)] -join ' ')
                    foreach ($item in @(Get-DeleteTargetsFromCommandLine -CommandLine $inner -BaseDir $currentDir -Depth ($Depth + 1))) {
                        $results.Add($item)
                    }
                    break
                }
            }
            continue
        }
        if (($cmd -eq 'powershell' -or $cmd -eq 'powershell.exe' -or $cmd -eq 'pwsh' -or $cmd -eq 'pwsh.exe') -and $tokens.Length -ge 3) {
            for ($k = 1; $k -lt $tokens.Length; $k++) {
                $lk = $tokens[$k].ToLowerInvariant()
                if (($lk -eq '-command' -or $lk -eq '-c') -and ($k + 1 -lt $tokens.Length)) {
                    $inner = ($tokens[($k + 1)..($tokens.Length - 1)] -join ' ')
                    foreach ($item in @(Get-DeleteTargetsFromCommandLine -CommandLine $inner -BaseDir $currentDir -Depth ($Depth + 1))) {
                        $results.Add($item)
                    }
                    break
                }
            }
            continue
        }

        # Track working directory changes across compound segments
        if ($cmd -eq 'cd' -or $cmd -eq 'set-location' -or $cmd -eq 'sl' -or $cmd -eq 'pushd' -or $cmd -eq 'push-location') {
            $dirArg = ''
            for ($k = 1; $k -lt $tokens.Length; $k++) {
                $tk = $tokens[$k]
                if ($tk -match '^[-/](?:path|literalpath)$' -and ($k + 1 -lt $tokens.Length)) {
                    $dirArg = $tokens[$k + 1]
                    break
                }
                if ($tk -match '^[-/]') { continue }
                $dirArg = $tk
                break
            }
            if (-not [string]::IsNullOrWhiteSpace($dirArg) -and -not $dirArg.StartsWith('$')) {
                $resolvedCd = Normalize-FsPath -Path $dirArg -BaseDir $currentDir
                if (-not [string]::IsNullOrWhiteSpace($resolvedCd)) {
                    $currentDir = $resolvedCd
                }
            }
            continue
        }

        $isGitRm = $false
        if ($cmd -eq 'git' -and $tokens.Length -ge 3 -and $tokens[1].ToLowerInvariant() -eq 'rm') {
            $isGitRm = $true
            $idx = 2
        }
        elseif ($cmd -in @('remove-item', 'rm', 'ri', 'del', 'erase', 'rmdir', 'rd', 'unlink')) {
            $idx = 1
        }
        else {
            continue
        }

        $isDirCmd = ($cmd -eq 'rmdir' -or $cmd -eq 'rd')
        $recurse = $isDirCmd
        $skipDryRun = $false
        $afterDoubleDash = $false
        $paths = New-Object System.Collections.Generic.List[string]

        # PowerShell parameters on Remove-Item that consume a following value token (non-path)
        $valueParams = @(
            '-include', '-exclude', '-filter', '-stream', '-credential',
            '-erroraction', '-ea', '-errorvariable', '-ev',
            '-warningaction', '-wa', '-warningvariable', '-wv',
            '-informationaction', '-infa', '-informationvariable', '-iv',
            '-outvariable', '-ov', '-outbuffer', '-ob', '-pipelinevariable', '-pv'
        )
        $pathParams = @('-path', '-literalpath', '-lp', '-pspath')

        for ($k = $idx; $k -lt $tokens.Length; $k++) {
            $tk = $tokens[$k]
            if ([string]::IsNullOrWhiteSpace($tk)) { continue }
            $ltk = $tk.ToLowerInvariant()

            if (-not $afterDoubleDash) {
                if ($ltk -eq '--') {
                    $afterDoubleDash = $true
                    continue
                }
                if ($isGitRm) {
                    if ($ltk -eq '--cached' -or $ltk -eq '-n' -or $ltk -eq '--dry-run') {
                        $skipDryRun = $true
                        continue
                    }
                    if ($ltk -eq '-r' -or $ltk -eq '-rf' -or $ltk -eq '-fr') {
                        $recurse = $true
                        continue
                    }
                    if ($ltk.StartsWith('-')) { continue }
                }
                else {
                    # Dry-run flags mean nothing will be deleted
                    if ($ltk -eq '-whatif' -or $ltk -eq '-wi' -or $ltk -eq '--dry-run') {
                        $skipDryRun = $true
                        continue
                    }
                    # Explicit path parameter names
                    if ($pathParams -contains $ltk) {
                        continue
                    }
                    if ($ltk -match '^-(?:path|literalpath|lp|pspath):(.+)$') {
                        $paths.Add($Matches[1])
                        continue
                    }
                    # Value-taking non-path PowerShell parameters
                    if ($valueParams -contains $ltk) {
                        $k++
                        continue
                    }
                    # Parameter with colon value (e.g. -ErrorAction:SilentlyContinue or -Confirm:$false)
                    if ($ltk -match '^-[a-z]+:.*$') {
                        continue
                    }
                    # Recursive flags across PowerShell, CMD, and POSIX short flag clusters (-r, -rf, -fr, -rvf)
                    if ($ltk -eq '-recurse' -or $ltk -eq '-r' -or $ltk -eq '/s' -or $ltk -eq '--recursive' -or
                        ($cmd -in @('rm', 'rmdir', 'rd') -and $ltk -match '^-[rfivd]*r[rfivd]*$')) {
                        $recurse = $true
                        continue
                    }
                    # CMD switches (/f, /q, /a:h, etc.) and other flags (-Force, -f, -Confirm)
                    if ($ltk -match '^/[a-z](?::.*)?$' -or ($ltk.StartsWith('-') -and $ltk.Length -gt 1)) {
                        continue
                    }
                }
            }

            # Ignore null sinks and unexpanded PowerShell variables
            if ($tk -eq '$null' -or $ltk -eq '/dev/null' -or $ltk -eq 'nul') {
                continue
            }
            if ($tk.StartsWith('$') -and -not ($tk -eq '$HOME' -or $tk.StartsWith('$HOME/') -or $tk.StartsWith('$HOME\') -or $tk.StartsWith('${HOME}/') -or $tk.StartsWith('${HOME}\'))) {
                continue
            }

            $paths.Add($tk)
        }

        if ($skipDryRun) { continue }

        foreach ($p in $paths) {
            $results.Add([pscustomobject]@{
                Path     = $p
                BaseDir  = $currentDir
                IsDelete = $true
                Recurse  = $recurse
            })
        }
    }

    return $results.ToArray()
}

function Get-BackupOperationsFromPayload {
    param(
        [Parameter(Mandatory = $true)]
        $Payload,
        [Parameter(Mandatory = $false)]
        [string]$BaseDir = ''
    )

    $ops = New-Object System.Collections.Generic.List[object]
    $toolCall = Get-ObjectPropertyValue -Object $Payload -Names @('toolCall', 'tool_call')
    if ($null -eq $toolCall) {
        return @()
    }

    $toolNameObj = Get-ObjectPropertyValue -Object $toolCall -Names @('name', 'toolName', 'tool_name')
    $toolName = if ($toolNameObj -is [string]) { $toolNameObj.Trim().ToLowerInvariant() } else { '' }

    $argsObj = Get-ObjectPropertyValue -Object $toolCall -Names @('args', 'arguments', 'input')
    if ($null -eq $argsObj) {
        return @()
    }

    $effectiveBaseDir = $BaseDir
    $argCwd = Get-ObjectPropertyValue -Object $argsObj -Names @('Cwd', 'cwd', 'WorkingDirectory', 'working_directory')
    if ($argCwd -is [string] -and -not [string]::IsNullOrWhiteSpace($argCwd)) {
        $effectiveBaseDir = $argCwd.Trim()
    }

    # 1. Shell commands (run_command / shell) -> inspect for file/folder deletions
    if ($toolName -in @('run_command', 'execute_command', 'shell', 'bash', 'powershell', 'cmd')) {
        $cmdLine = Get-ObjectPropertyValue -Object $argsObj -Names @('CommandLine', 'command_line', 'command', 'cmd')
        if ($cmdLine -is [string] -and -not [string]::IsNullOrWhiteSpace($cmdLine)) {
            foreach ($item in @(Get-DeleteTargetsFromCommandLine -CommandLine $cmdLine -BaseDir $effectiveBaseDir)) {
                $ops.Add($item)
            }
        }
        return $ops.ToArray()
    }

    # 2. Dedicated delete tool names
    if ($toolName -in @('delete_file', 'remove_file', 'delete_path', 'unlink')) {
        foreach ($p in @(Get-TargetPathsFromPayload -Payload $Payload)) {
            $ops.Add([pscustomobject]@{
                Path     = $p
                BaseDir  = $effectiveBaseDir
                IsDelete = $true
                Recurse  = $false
            })
        }
        return $ops.ToArray()
    }

    # 3. Direct single-file and array path arguments (edits)
    $singleKeys = @(
        'Path', 'TargetFile', 'target_file', 'file_path', 'filePath',
        'AbsolutePath', 'absolute_path', 'filename', 'fileName',
        'DestinationPath', 'destination_path', 'file'
    )
    $directPath = Get-ObjectPropertyValue -Object $argsObj -Names $singleKeys
    if ($directPath -is [string] -and -not [string]::IsNullOrWhiteSpace($directPath)) {
        $ops.Add([pscustomobject]@{
            Path     = $directPath.Trim()
            BaseDir  = $effectiveBaseDir
            IsDelete = $false
            Recurse  = $false
        })
    }

    $arrayKeys = @('Paths', 'paths', 'files', 'target_files', 'TargetFiles')
    $arrayPaths = Get-ObjectPropertyValue -Object $argsObj -Names $arrayKeys
    if ($null -ne $arrayPaths -and -not ($arrayPaths -is [string])) {
        foreach ($item in $arrayPaths) {
            if ($item -is [string] -and -not [string]::IsNullOrWhiteSpace($item)) {
                $ops.Add([pscustomobject]@{
                    Path     = $item.Trim()
                    BaseDir  = $effectiveBaseDir
                    IsDelete = $false
                    Recurse  = $false
                })
            }
        }
    }

    # 4. Patch text payloads (distinguish Delete File vs Update File)
    $patchKeys = @('patch', 'diff', 'patchText', 'patch_text', 'input')
    $patchText = Get-ObjectPropertyValue -Object $argsObj -Names $patchKeys
    if ($patchText -is [string] -and -not [string]::IsNullOrWhiteSpace($patchText)) {
        $lines = $patchText -split "`r?`n"
        for ($i = 0; $i -lt $lines.Length; $i++) {
            $line = $lines[$i]
            if ($line -match '^\*\*\*\s+Delete\s+File:\s*(.+?)\s*$') {
                $candidate = $Matches[1].Trim()
                if (-not [string]::IsNullOrWhiteSpace($candidate)) {
                    $ops.Add([pscustomobject]@{
                        Path     = $candidate
                        BaseDir  = $effectiveBaseDir
                        IsDelete = $true
                        Recurse  = $false
                    })
                }
            }
            elseif ($line -match '^\*\*\*\s+Update\s+File:\s*(.+?)\s*$') {
                $candidate = $Matches[1].Trim()
                if (-not [string]::IsNullOrWhiteSpace($candidate)) {
                    $ops.Add([pscustomobject]@{
                        Path     = $candidate
                        BaseDir  = $effectiveBaseDir
                        IsDelete = $false
                        Recurse  = $false
                    })
                }
            }
            elseif ($line -match '^---\s+(?:[ab]/)?([^\t]+)') {
                $candidate = $Matches[1].Trim()
                $isUnifiedDelete = $false
                if (($i + 1) -lt $lines.Length -and $lines[$i + 1] -match '^\+\+\+\s+(?:/dev/null|dev/null)(?:\s|$)') {
                    $isUnifiedDelete = $true
                }
                if (-not [string]::IsNullOrWhiteSpace($candidate) -and
                    $candidate -ne '/dev/null' -and
                    $candidate -ne 'dev/null') {
                    $ops.Add([pscustomobject]@{
                        Path     = $candidate
                        BaseDir  = $effectiveBaseDir
                        IsDelete = $isUnifiedDelete
                        Recurse  = $false
                    })
                }
            }
            elseif ($line -match '^\+\+\+\s+(?:[ab]/)?([^\t]+)') {
                $candidate = $Matches[1].Trim()
                if (-not [string]::IsNullOrWhiteSpace($candidate) -and
                    $candidate -ne '/dev/null' -and
                    $candidate -ne 'dev/null') {
                    $ops.Add([pscustomobject]@{
                        Path     = $candidate
                        BaseDir  = $effectiveBaseDir
                        IsDelete = $false
                        Recurse  = $false
                    })
                }
            }
        }
    }

    return $ops.ToArray()
}
