# Verbose Backup (`verbose-backup`)

A local Google Antigravity 2.0 plugin that automatically creates permanent, collision-proof, timestamped snapshots of existing files **before** any file-modifying or file-deleting agent tool (`write_file`, `edit_file`, `apply_patch`, `run_command` deletes, etc.) runs.

## Features

- **Configurable Backup Location (Precedence Order)**:
  1. Environment variable: `ANTIGRAVITY_BACKUP_DIR`
  2. Local config file: `~/.antigravity-backup.json` (`"backupDir"` key)
  3. Fallback default: `.agyBackup/` inside the current workspace root
- **Project & Folder Structure Preservation**:
  - Central custom directory: `<backupDir>/<project-name>/<relative-subfolder>/<filename>.YYYY-MM-DD_HHMMSS.bak`
  - Workspace fallback: `<workspaceRoot>/.agyBackup/<relative-subfolder>/<filename>.YYYY-MM-DD_HHMMSS.bak`
  - Deleted files: `<filename>.YYYY-MM-DD_HHMMSS.deleted.bak`
- **Permanent, Collision-Proof Retention**:
  - Never deletes, prunes, or overwrites existing backups.
  - Uses second-precision timestamps (`.YYYY-MM-DD_HHMMSS.bak`) plus atomic `CreateNew` file creation with automatic numeric suffixes (`_1`, `_2`, ...) if two edits occur within the same second.
- **Pre-Edit & Pre-Delete Snapshot Hook (`hooks.json`)**:
  - `PreToolUse` hook intercepting file-modifying tools (`write_file`, `edit_file`, `apply_patch`, `patch_file`, `write_to_file`, `replace_file_content`, `multi_replace_file_content`), delete tools (`delete_file`, `remove_file`), and shell deletion commands via `run_command` (`Remove-Item`, `rm`, `ri`, `del`, `erase`, `rd`, `rmdir`, `unlink`, `git rm`).
  - Backups triggered by file deletion are tagged `.deleted.bak` (and still support `_1`, `_2`, ... collision suffixes).
  - Always fails open (`{"decision":"allow"}`) so agent workflows are never blocked.
  - Because `run_command` is hooked, PowerShell starts briefly on each shell command (with an immediate regex fast-path exit for non-delete commands, typically ~150–300 ms).
- **Automatic Exclusions**:
  - Ignores anything inside `.git/`, `node_modules/`, or the configured backup directory itself.
- **Built-in Management Skills**:
  - `/set-backup-dir` — Configure, view, or reset `~/.antigravity-backup.json`.
  - `/restore-backup` — Search your backup archive for a file, list timestamped versions, and restore any chosen version (while automatically taking a pre-restore safety snapshot first).

## Plugin Layout

```text
agy-verbose-backup-plugin/
├── plugin.json
├── hooks.json
├── README.md
├── assets/
│   └── logo.svg
├── scripts/
│   ├── backup_core.ps1
│   ├── pre_edit_backup.ps1
│   └── backup_manager.ps1
└── skills/
    ├── set-backup-dir/
    │   └── SKILL.md
    └── restore-backup/
        └── SKILL.md
```

## Requirements

- **Windows** with **Windows PowerShell 5.1+** (`hooks.json` invokes `powershell` directly and the helper scripts use Windows path conventions).

## Validate & Install Locally

```powershell
git clone https://github.com/408Windsor/Antigravity-Verbose-Backup-Plugin.git
agy plugin validate --strict ./Antigravity-Verbose-Backup-Plugin
agy plugin install ./Antigravity-Verbose-Backup-Plugin
agy plugin enable verbose-backup
```

No extra setup is required — backups default to `.agyBackup/` inside your current workspace, or run `/set-backup-dir <folder>` to use a central backup directory.

After updating the plugin, restart/reload Antigravity if hook changes in `hooks.json` are cached by an active session.
