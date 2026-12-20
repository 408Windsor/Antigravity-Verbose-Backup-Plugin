---
name: restore-backup
description: >-
  Search the configured verbose-backup archive for a file, list all its
  timestamped backup versions (edits and deletions, including legacy
  millisecond-timestamped backups), optionally preview or diff a version, and
  restore the version the user selects without deleting any backup history. Use
  this skill when the user invokes /restore-backup or asks to find, inspect, or
  restore a backed-up version of a file.
---

# Restore Backup (`/restore-backup`)

Search your configured `verbose-backup` archive for a file, inspect its permanent timestamped versions, and safely restore the version you choose.

## Safety Guarantees

- **Permanent retention**: Restoring **always copies** from the backup archive — never moves, deletes, or modifies any backup file.
- **Pre-restore safety snapshot**: Before overwriting an existing live file, `backup_manager.ps1` automatically creates a fresh timestamped snapshot of the current live file first, so every restore is 100% reversible.
- **Explicit selection**: Never overwrite a live file without the user confirming which version they want to restore (unless the user already specified an exact timestamp or "latest" unambiguously).

## Helper Script

Locate the bundled helper script at [backup_manager.ps1](../../scripts/backup_manager.ps1) (two levels up from this `SKILL.md`, under `scripts/backup_manager.ps1`).

> **Sandbox note**: Because `~/.antigravity-backup.json` and central backup directories live outside the active workspace, if `run_command` fails with an access/permission error inside the sandbox, retry that single helper command with `BypassSandbox: true`.

## Procedure

### 1. Identify the target file

- Use the filename or relative path the user provided (e.g., `app.js`, `src/app.js`, or `.env`).
- If the user did not specify a file, run `list` without `-Query` to show recent backups in the current project and ask which file they want to restore.

### 2. Search and list timestamped versions

Run the `list` action to find all matching backup versions sorted newest-first:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "<plugin-root>\scripts\backup_manager.ps1" -Action list -Query "<filename-or-relative-path>" -WorkspaceRoot "<workspace-root>"
```

- If `totalVersions` is `0` and `isCentral` is `true`, retry once with `-AllProjects` to check whether the file was backed up under another project folder:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "<plugin-root>\scripts\backup_manager.ps1" -Action list -Query "<filename-or-relative-path>" -WorkspaceRoot "<workspace-root>" -AllProjects
```

- Present the versions clearly in a numbered Markdown table with:
  - `#` (`index`)
  - Timestamp (`timestamp`, `YYYY-MM-DD HH:MM:SS` for new `.bak` / `.deleted.bak` backups or `YYYY-MM-DD HH:MM:SS.fff` for legacy backups)
  - Type (`backupType`: `edit` or `deleted`)
  - Original relative path (`relativePath`)
  - Project (`projectName`, when searching across projects)
  - Size (`sizeBytes`)
  - Clickable `file://` link to the backup file (`backupPath`)

### 3. Let the user pick a version (and preview if requested)

- Ask the user which version number (or timestamp) they want to restore, or if they want to preview/compare a version first.
- If the user asks to preview or diff a version before restoring, inspect the chosen `backupPath` and compare it against the live workspace file before making any changes.

### 4. Restore the selected version

Once the user confirms their choice, run the `restore` action:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "<plugin-root>\scripts\backup_manager.ps1" -Action restore -BackupPath "<chosen-backup-path>" -TargetPath "<live-file-path>" -WorkspaceRoot "<workspace-root>"
```

*(You may omit `-TargetPath` when restoring to the original relative path inside `<workspace-root>`; `backup_manager.ps1` will infer it automatically, or pass `-TargetPath` explicitly to be certain or to restore elsewhere.)*

### 5. Verify and report

Confirm from the JSON response that `"ok": true` and report:
- The restored destination file (`restoredTo`) with a clickable `file://` link
- The exact backup version copied from (`restoredFrom`)
- The pre-restore safety snapshot path (`safetyBackupPath`), if a live file existed prior to restoration
- Confirmation that the original backup file remains intact in the permanent archive
