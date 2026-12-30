# Storium V3 — Failed-Upgrade & Interrupted Migration Recovery (`MIG-10`)

This document describes how Storium protects user data during V1/V2-to-V3 upgrades and how to recover if a database or installation upgrade fails or is interrupted.

---

## 1. Automatic Safety Net Before Any Upgrade

Before `AppDatabase.open` applies any schema migration (`PRAGMA user_version < 8`), `DatabaseBackupManager.createPreMigrationBackup`:

1. Runs `PRAGMA wal_checkpoint(TRUNCATE)` on the open connection so all committed Write-Ahead Log (`-wal`) frames are flushed.
2. Creates a self-contained snapshot using SQLite `VACUUM INTO '<backup>.tmp'` and atomically renames it to:
   - `$XDG_DATA_HOME/storage_keeper/storage_keeper.db.v<fromVersion>.<epochMs>.bak`
   - Default path: `~/.local/share/storage_keeper/storage_keeper.db.v<fromVersion>.<epochMs>.bak`
3. Executes all schema DDL changes inside a single SQLite transaction (`BEGIN TRANSACTION ... COMMIT`), rolling back automatically on any error.

Because `VACUUM INTO` produces a self-contained SQLite file, the `.bak` file remains consistent even if `-wal` or `-shm` sidecars existed prior to the upgrade.

---

## 2. In-App Recovery (`DatabaseMigrationErrorScreen`)

If a schema upgrade or post-migration verification fails on startup, Storium catches `DatabaseMigrationException` and launches `DatabaseMigrationErrorScreen`:

1. **Restore Backup** — Calls `DatabaseBackupManager.restoreFromBackup`, which removes stale `storage_keeper.db-wal` and `storage_keeper.db-shm` sidecar files and atomically replaces `storage_keeper.db` with the most recent `.bak` file.
2. **Try Again** — Re-runs startup initialization after restoring or resolving disk/permission issues.
3. **Technical details** — Displays the exact `fromVersion -> toVersion` error, database path, and backup path for troubleshooting.

---

## 3. Interrupted Multi-Step Migration Resume (`MIG-08`)

Post-schema steps (compatible `scan_cache` / `media_index` import, derived `media_thumbs/` cache rebuild, V1 `holding/` -> XDG Trash migration, automation schedule reconciliation, and integrity verification) are tracked in the `settings` table under key `v3_install_migration_state`.

- If Storium is closed or crashes mid-migration, `v3_install_migration_state` remains `in_progress` with per-step completion flags.
- On the next launch, `InstallationMigrationService.completePostSchemaMigration` resumes only the incomplete steps idempotently, verifies foreign keys, `PRAGMA quick_check`, preserved row counts, and Recovery records, and marks the state `verified`.
- User originals and Recovery files (`~/.local/share/storage_keeper/holding/` and `~/.local/share/Trash/{files,info}`) are never deleted during cache rebuilds or failed migrations.

---

## 4. Manual Command-Line Recovery

If Storium cannot start or you need to restore manually from a terminal:

1. **Ensure Storium is not running:**
   ```bash
   pkill -x storage_keeper || true
   ```
2. **Locate your data directory and latest backup:**
   ```bash
   DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/storage_keeper"
   ls -lt "$DATA_DIR"/*.bak
   ```
3. **Verify the backup file integrity before restoring:**
   ```bash
   BACKUP_FILE="$(ls -t "$DATA_DIR"/*.bak | head -n 1)"
   sqlite3 "$BACKUP_FILE" "PRAGMA integrity_check;"
   ```
   Confirm the output is `ok`.
4. **Remove stale WAL/SHM sidecars and restore the backup:**
   ```bash
   rm -f "$DATA_DIR/storage_keeper.db-wal" "$DATA_DIR/storage_keeper.db-shm"
   cp "$BACKUP_FILE" "$DATA_DIR/storage_keeper.db"
   ```
5. **Confirm Recovery files are intact:**
   - V1 holding files (if any): `"$DATA_DIR/holding/"`
   - V2/V3 XDG Trash files & original-location manifests: `"${XDG_DATA_HOME:-$HOME/.local/share}/Trash/files/"` and `"${XDG_DATA_HOME:-$HOME/.local/share}/Trash/info/"`
6. **Relaunch Storium** (or launch the previous version if rolling back a package upgrade).
