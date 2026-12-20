# Management CLI helper for the Antigravity verbose-backup plugin.
# Used by /set-backup-dir and /restore-backup skills.

param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('status', 'set-dir', 'list', 'restore')]
    [string]$Action,

    [Parameter(Mandatory = $false)]
    [string]$BackupDir = '',

    [Parameter(Mandatory = $false)]
    [switch]$Reset,

    [Parameter(Mandatory = $false)]
    [string]$Query = '',

    [Parameter(Mandatory = $false)]
    [string]$WorkspaceRoot = '',

    [Parameter(Mandatory = $false)]
    [switch]$AllProjects,

    [Parameter(Mandatory = $false)]
    [string]$BackupPath = '',

    [Parameter(Mandatory = $false)]
    [string]$TargetPath = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

try {
    [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
}
catch {
    # Ignore console encoding setup issues
}

. (Join-Path $PSScriptRoot 'backup_core.ps1')

if ([string]::IsNullOrWhiteSpace($WorkspaceRoot)) {
    $WorkspaceRoot = (Get-Location).Path
}
$normWsRoot = Normalize-FsPath -Path $WorkspaceRoot

function Parse-BackupFileEntry {
    param(
        [Parameter(Mandatory = $true)]
        [System.IO.FileInfo]$FileInfo,
        [Parameter(Mandatory = $true)]
        [string]$BackupRoot,
        [Parameter(Mandatory = $true)]
        [bool]$IsCentral
    )

    $relFromBackup = Get-RelativeSubPath -FullPath $FileInfo.FullName -BasePath $BackupRoot
    if ($null -eq $relFromBackup) {
        return $null
    }

    $fileName = $FileInfo.Name
    $isDeleted = $false
    # Match new format: <filename>.YYYY-MM-DD_HHMMSS[_collisionIndex][.deleted].bak
    if ($fileName -match '^(.+)\.(\d{4}-\d{2}-\d{2})_(\d{6})(?:_(\d+))?(\.deleted)?\.bak$') {
        $originalFileName = $Matches[1]
        $dateHyphen = $Matches[2]
        $datePart = $dateHyphen -replace '-', ''
        $timePart = $Matches[3]
        $collisionSeq = if ($Matches.ContainsKey(4) -and $Matches[4]) { [int]$Matches[4] } else { 0 }
        $isDeleted = ($Matches.ContainsKey(5) -and -not [string]::IsNullOrEmpty($Matches[5]))

        $isoTimestamp = "{0} {1}:{2}:{3}" -f `
            $dateHyphen, `
            $timePart.Substring(0, 2), $timePart.Substring(2, 2), $timePart.Substring(4, 2)
        $rawTimestamp = "${dateHyphen}_${timePart}"
        $sortKey = "${datePart}_${timePart}_000_{0:D6}" -f $collisionSeq
    }
    # Match legacy format: <base>_YYYYMMDD_HHMMSS_fff[_collisionIndex][.ext]
    elseif ($fileName -match '^(.+)_(\d{8})_(\d{6})_(\d{3})(?:_(\d+))?(\.[^.]*)?$') {
        $origBase = $Matches[1]
        $datePart = $Matches[2]
        $timePart = $Matches[3]
        $msPart = $Matches[4]
        $collisionSeq = if ($Matches.ContainsKey(5) -and $Matches[5]) { [int]$Matches[5] } else { 0 }
        $origExt = if ($Matches.ContainsKey(6) -and $Matches[6]) { $Matches[6] } else { '' }
        $originalFileName = "$origBase$origExt"

        $isoTimestamp = "{0}-{1}-{2} {3}:{4}:{5}.{6}" -f `
            $datePart.Substring(0, 4), $datePart.Substring(4, 2), $datePart.Substring(6, 2), `
            $timePart.Substring(0, 2), $timePart.Substring(2, 2), $timePart.Substring(4, 2), `
            $msPart
        $rawTimestamp = "${datePart}_${timePart}_${msPart}"
        $sortKey = "${datePart}_${timePart}_${msPart}_{0:D6}" -f $collisionSeq
    }
    else {
        return $null
    }

    $projectName = ''
    $relOriginalPath = ''

    $relDir = [System.IO.Path]::GetDirectoryName($relFromBackup)
    if ($IsCentral) {
        $segments = $relFromBackup -split '[\\/]'
        if ($segments.Length -ge 2) {
            $projectName = $segments[0]
            if ($segments.Length -gt 2) {
                $subDir = ($segments[1..($segments.Length - 2)] -join '\')
                $relOriginalPath = Join-Path $subDir $originalFileName
            }
            else {
                $relOriginalPath = $originalFileName
            }
        }
        else {
            $relOriginalPath = $originalFileName
        }
    }
    else {
        $projectName = Get-ProjectFolderName -WorkspaceRoot $normWsRoot
        if (-not [string]::IsNullOrWhiteSpace($relDir)) {
            $relOriginalPath = Join-Path $relDir $originalFileName
        }
        else {
            $relOriginalPath = $originalFileName
        }
    }

    return [pscustomobject]@{
        backupPath       = $FileInfo.FullName
        backupFileName   = $fileName
        originalFileName = $originalFileName
        relativePath     = ($relOriginalPath -replace '\\', '/')
        projectName      = $projectName
        timestamp        = $isoTimestamp
        rawTimestamp     = $rawTimestamp
        collisionIndex   = $collisionSeq
        isDeleted        = $isDeleted
        backupType       = if ($isDeleted) { 'deleted' } else { 'edit' }
        sortKey          = $sortKey
        sizeBytes        = $FileInfo.Length
    }
}

switch ($Action) {
    'status' {
        $cfg = Resolve-BackupLocation -WorkspaceRoot $normWsRoot
        $projectName = Get-ProjectFolderName -WorkspaceRoot $normWsRoot
        $effectiveProjectDir = if ($cfg.IsCentral) {
            Join-Path $cfg.BackupDir $projectName
        }
        else {
            $cfg.BackupDir
        }

        $result = [pscustomobject]@{
            effectiveBackupDir  = $cfg.BackupDir
            effectiveProjectDir = $effectiveProjectDir
            source              = $cfg.Source
            isCentral           = $cfg.IsCentral
            configPath          = $cfg.ConfigPath
            configExists        = [System.IO.File]::Exists($cfg.ConfigPath)
            configBackupDir     = $cfg.ConfigBackupDir
            envBackupDir        = $cfg.EnvBackupDir
            envOverridesConfig  = (-not [string]::IsNullOrWhiteSpace($cfg.EnvBackupDir)) -and (-not [string]::IsNullOrWhiteSpace($cfg.ConfigBackupDir))
            workspaceRoot       = $normWsRoot
            projectName         = $projectName
            backupDirExists     = [System.IO.Directory]::Exists($cfg.BackupDir)
        }
        ConvertTo-Json -InputObject $result -Depth 4
    }

    'set-dir' {
        $configPath = Get-BackupConfigPath
        $existing = Read-BackupConfigFile
        $data = [ordered]@{}

        if ($null -ne $existing) {
            foreach ($prop in $existing.PSObject.Properties) {
                $data[$prop.Name] = $prop.Value
            }
        }

        if ($Reset) {
            if ($data.Contains('backupDir')) {
                $data.Remove('backupDir')
            }
            if ($data.Count -eq 0) {
                if ([System.IO.File]::Exists($configPath)) {
                    [System.IO.File]::Delete($configPath)
                }
            }
            else {
                $json = ConvertTo-Json -InputObject $data -Depth 6
                [System.IO.File]::WriteAllText($configPath, $json + "`n", [System.Text.UTF8Encoding]::new($false))
            }

            $cfg = Resolve-BackupLocation -WorkspaceRoot $normWsRoot
            $out = [pscustomobject]@{
                ok                 = $true
                action             = 'reset'
                configPath         = $configPath
                effectiveBackupDir = $cfg.BackupDir
                source             = $cfg.Source
                envBackupDir       = $cfg.EnvBackupDir
                warning            = if (-not [string]::IsNullOrWhiteSpace($cfg.EnvBackupDir)) {
                    "ANTIGRAVITY_BACKUP_DIR is currently set in the environment and takes precedence over ~/.antigravity-backup.json."
                } else { '' }
            }
            ConvertTo-Json -InputObject $out -Depth 4
            break
        }

        if ([string]::IsNullOrWhiteSpace($BackupDir)) {
            throw "BackupDir is required unless -Reset is specified."
        }

        $resolvedDir = Normalize-FsPath -Path $BackupDir
        [void][System.IO.Directory]::CreateDirectory($resolvedDir)

        $data['backupDir'] = $resolvedDir
        $json = ConvertTo-Json -InputObject $data -Depth 6
        [System.IO.File]::WriteAllText($configPath, $json + "`n", [System.Text.UTF8Encoding]::new($false))

        $cfg = Resolve-BackupLocation -WorkspaceRoot $normWsRoot
        $out = [pscustomobject]@{
            ok                 = $true
            action             = 'set-dir'
            configPath         = $configPath
            savedBackupDir     = $resolvedDir
            effectiveBackupDir = $cfg.BackupDir
            source             = $cfg.Source
            envBackupDir       = $cfg.EnvBackupDir
            warning            = if (-not [string]::IsNullOrWhiteSpace($cfg.EnvBackupDir)) {
                "ANTIGRAVITY_BACKUP_DIR is currently set to '$($cfg.EnvBackupDir)' and takes precedence over ~/.antigravity-backup.json until unset."
            } else { '' }
        }
        ConvertTo-Json -InputObject $out -Depth 4
    }

    'list' {
        $cfg = Resolve-BackupLocation -WorkspaceRoot $normWsRoot
        $projectName = Get-ProjectFolderName -WorkspaceRoot $normWsRoot
        $searchRoot = $cfg.BackupDir
        if ($cfg.IsCentral -and (-not $AllProjects)) {
            $projDir = Join-Path $cfg.BackupDir $projectName
            if ([System.IO.Directory]::Exists($projDir)) {
                $searchRoot = $projDir
            }
        }

        $entries = New-Object System.Collections.Generic.List[object]
        if ([System.IO.Directory]::Exists($searchRoot)) {
            $files = Get-ChildItem -LiteralPath $searchRoot -Recurse -File -Force -ErrorAction SilentlyContinue
            $normQuery = ($Query.Trim() -replace '\\', '/').TrimStart('./')

            foreach ($f in @($files)) {
                $entry = Parse-BackupFileEntry -FileInfo $f -BackupRoot $cfg.BackupDir -IsCentral $cfg.IsCentral
                if ($null -eq $entry) { continue }

                if (-not [string]::IsNullOrWhiteSpace($normQuery)) {
                    $matchesFile = $entry.originalFileName.Equals($normQuery, [System.StringComparison]::OrdinalIgnoreCase) -or
                                   $entry.relativePath.Equals($normQuery, [System.StringComparison]::OrdinalIgnoreCase) -or
                                   $entry.relativePath.EndsWith("/$normQuery", [System.StringComparison]::OrdinalIgnoreCase) -or
                                   ($entry.relativePath.IndexOf($normQuery, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) -or
                                   ($entry.backupFileName.IndexOf($normQuery, [System.StringComparison]::OrdinalIgnoreCase) -ge 0)
                    if (-not $matchesFile) { continue }
                }
                $entries.Add($entry)
            }
        }

        $sorted = @($entries | Sort-Object -Property sortKey -Descending)
        $numbered = New-Object System.Collections.Generic.List[object]
        for ($i = 0; $i -lt $sorted.Length; $i++) {
            $item = $sorted[$i]
            $numbered.Add([pscustomobject]@{
                index            = $i + 1
                timestamp        = $item.timestamp
                originalFileName = $item.originalFileName
                relativePath     = $item.relativePath
                projectName      = $item.projectName
                sizeBytes        = $item.sizeBytes
                collisionIndex   = $item.collisionIndex
                isDeleted        = $item.isDeleted
                backupType       = $item.backupType
                backupPath       = $item.backupPath
            })
        }

        $out = [pscustomobject]@{
            backupRoot    = $cfg.BackupDir
            searchRoot    = $searchRoot
            source        = $cfg.Source
            isCentral     = $cfg.IsCentral
            query         = $Query
            totalVersions = $numbered.Count
            versions      = $numbered.ToArray()
        }
        ConvertTo-Json -InputObject $out -Depth 5
    }

    'restore' {
        if ([string]::IsNullOrWhiteSpace($BackupPath)) {
            throw "BackupPath is required for restore."
        }

        $normBackupPath = Normalize-FsPath -Path $BackupPath
        if (-not [System.IO.File]::Exists($normBackupPath)) {
            throw "Backup file not found: $normBackupPath"
        }

        $cfg = Resolve-BackupLocation -WorkspaceRoot $normWsRoot

        # Infer TargetPath from backup metadata if omitted
        $resolvedTarget = ''
        if (-not [string]::IsNullOrWhiteSpace($TargetPath)) {
            $resolvedTarget = Normalize-FsPath -Path $TargetPath -BaseDir $normWsRoot
        }
        else {
            $fi = New-Object System.IO.FileInfo($normBackupPath)
            $parsed = Parse-BackupFileEntry -FileInfo $fi -BackupRoot $cfg.BackupDir -IsCentral $cfg.IsCentral
            if ($null -eq $parsed) {
                throw "Could not infer target path from backup filename; please specify -TargetPath explicitly."
            }
            $relWin = $parsed.relativePath -replace '/', '\'
            $resolvedTarget = Normalize-FsPath -Path (Join-Path $normWsRoot $relWin)
        }

        # Safety: snapshot current live file before overwriting (never lose data!)
        $safetyBackup = $null
        if ([System.IO.File]::Exists($resolvedTarget)) {
            $safetyBackup = Copy-FilePermanentBackup -TargetFile $resolvedTarget -WorkspaceRoot $normWsRoot -BackupConfig $cfg
        }

        $targetDir = [System.IO.Path]::GetDirectoryName($resolvedTarget)
        if (-not [string]::IsNullOrWhiteSpace($targetDir)) {
            [void][System.IO.Directory]::CreateDirectory($targetDir)
        }

        # Copy (NEVER move or delete!) so the permanent backup archive remains untouched
        [System.IO.File]::Copy($normBackupPath, $resolvedTarget, $true)
        $restoredInfo = New-Object System.IO.FileInfo($resolvedTarget)

        $out = [pscustomobject]@{
            ok               = $true
            restoredFrom     = $normBackupPath
            restoredTo       = $resolvedTarget
            safetyBackupPath = if ($null -ne $safetyBackup) { $safetyBackup } else { '' }
            sizeBytes        = $restoredInfo.Length
        }
        ConvertTo-Json -InputObject $out -Depth 4
    }
}
