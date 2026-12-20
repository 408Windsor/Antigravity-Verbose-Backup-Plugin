---
name: set-backup-dir
description: >-
  Configure, view, update, or reset the Antigravity verbose-backup directory in
  ~/.antigravity-backup.json. Use this skill when the user invokes
  /set-backup-dir or asks to change, set, inspect, or reset where automatic
  pre-edit and pre-delete file backups are stored.
---

# Set Backup Directory (`/set-backup-dir`)

Configure where the `verbose-backup` plugin saves permanent, timestamped pre-edit (`.bak`) and pre-delete (`.deleted.bak`) snapshots.

## Backup Location Precedence

The plugin resolves the active backup directory in this exact order:

1. **Environment variable**: `ANTIGRAVITY_BACKUP_DIR` (highest priority)
2. **User config file**: `~/.antigravity-backup.json` (`"backupDir"` key)
3. **Workspace fallback**: `.agyBackup/` inside the current workspace root

When a central directory (1 or 2) is active, backups are organized as:
`<backupDir>/<project-name>/<relative-subfolder>/<filename>.YYYY-MM-DD_HHMMSS.bak` (or `.deleted.bak` for deleted files)

When the workspace fallback (3) is active, backups are organized as:
`<workspaceRoot>/.agyBackup/<relative-subfolder>/<filename>.YYYY-MM-DD_HHMMSS.bak` (or `.deleted.bak` for deleted files)

## Helper Script

Locate the bundled helper script at [backup_manager.ps1](../../scripts/backup_manager.ps1) (two levels up from this `SKILL.md`, under `scripts/backup_manager.ps1`).

> **Sandbox note**: Because `~/.antigravity-backup.json` and central backup directories live outside the active workspace, if `run_command` fails with an access/permission error inside the sandbox, retry that single helper command with `BypassSandbox: true`.

## Procedure

### 1. Determine the user's intent

- **User gave a new folder path** (e.g., `/set-backup-dir D:\Backups\Antigravity` or `/set-backup-dir ~/AntigravityBackups`): proceed to Step 2.
- **User asked to reset / revert to workspace default** (e.g., "reset", "default", "use `.agyBackup`"): run `-Action set-dir -Reset` in Step 2.
- **User did not provide a path**: first run Step 2's status check to show the current effective location, then ask the user for the folder path they want to configure.

### 2. Inspect or update `~/.antigravity-backup.json`

**Check current status:**

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "<plugin-root>\scripts\backup_manager.ps1" -Action status -WorkspaceRoot "<workspace-root>"
```

**Set a new backup directory** (creates the directory if it does not exist, and creates or updates `~/.antigravity-backup.json` with `"backupDir"` while preserving any other JSON keys):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "<plugin-root>\scripts\backup_manager.ps1" -Action set-dir -BackupDir "<new-folder-path>" -WorkspaceRoot "<workspace-root>"
```

**Reset to the workspace fallback (`.agyBackup/`):**

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "<plugin-root>\scripts\backup_manager.ps1" -Action set-dir -Reset -WorkspaceRoot "<workspace-root>"
```

### 3. Verify and report

1. Confirm from the JSON output that `"ok": true` and check `effectiveBackupDir`, `source`, and `configPath`.
2. Tell the user:
   - The path written to `~/.antigravity-backup.json` (with a clickable `file://` link).
   - The current effective backup directory and resolution source (`env`, `config`, or `default`).
3. **Important override warning**: If `warning` is non-empty (meaning `ANTIGRAVITY_BACKUP_DIR` is currently set in the environment), explicitly warn the user that `ANTIGRAVITY_BACKUP_DIR` takes precedence over `~/.antigravity-backup.json` until unset.
4. Remind the user that existing backups in any previous directory are **never deleted or moved** automatically.
