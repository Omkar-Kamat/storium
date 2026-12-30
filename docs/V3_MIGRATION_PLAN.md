# Storium V3 — Migration Inventory & Plan (`docs/V3_MIGRATION_PLAN.md`)

**Status:** Phase 0 deliverable (MIG-01 to MIG-10). Grounded in the Phase 0 repository audit ([`V3_AUDIT.md`](V3_AUDIT.md)) and `v2.0.0` codebase.

Related: [Architecture](V3_ARCHITECTURE.md) · [Audit](V3_AUDIT.md) · [Recovery Guide](MIGRATION_RECOVERY.md) · [Testing](V3_TESTING.md) · [Roadmap](V3_ROADMAP.md).

---

## 1. Legacy V1 & V2 Installation Inventory

Every artifact a V1 (`v1.0-final`) or V2 (`v2.0.0`) installation leaves behind on a Linux user's system:

### 1.1 Database Versions, Paths & Operational Blobs

- **Primary database path:** `$XDG_DATA_HOME/storage_keeper/storage_keeper.db` (fallback `~/.local/share/storage_keeper/storage_keeper.db`), resolved by `AppDataPathResolver`.
- **SQLite sidecar & backup files:**
  - `storage_keeper.db-wal` (Write-Ahead Log; `PRAGMA journal_mode = WAL`)
  - `storage_keeper.db-shm` (Shared-memory index)
  - `storage_keeper.db.v<fromVersion>.<epochMs>.bak` (created by `DatabaseBackupManager.createPreMigrationBackup`)
- **Schema versions (`PRAGMA user_version`):**
  - **V1 (`user_version = 1`, 5 tables):**
    - `action_log` — audit trail & undo metadata (`id`, `action_type`, `target_path`, `destination_path`, `undo_data`, `status`, `created_at`, `undone_at`)
    - `trash_index` — Recovery records (`id`, `original_path`, `holding_path` UNIQUE, `size_bytes`, `deleted_at`, `expires_at`, `restored_at`, `action_log_id` FK → `action_log.id ON DELETE SET NULL`)
    - `rules` — sorting/automation rules (`id`, `name`, `rule_type`, `pattern`, `action`, `destination`, `is_enabled`, `priority`, `created_at`, `updated_at`)
    - `settings` — typed key-value pairs (`key` PK, `value`, `value_type`, `updated_at`)
    - `scan_cache` — cached file scan records (`path` PK, `size_bytes`, `modified_at`, `category`, `sha256`, `scanned_at`)
  - **V1.x / Intermediate (`user_version = 2`, +1 table = 6 tables):**
    - `media_index` — V1 media review library (`path` PK, `name`, `folder`, `media_type`, `size_bytes`, `modified_at`, `date_taken`, `duration_ms`, `width`, `height`, `thumbnail_path`, `preview_clip_path`, `indexed_at`). Currently unused by V2 `FileInbox` except thumbnail lookup in `LocalActivityService`.
  - **V2 (`user_version = 3`, +9 tables = 15 tables):**
    - `recommendations`, `ignored_items`, `scan_snapshots`, `inbox_items`, `reviewed_markers`, `filing_preferences`, `protected_locations`, `favourite_folders`, `auto_care_settings`.
- **Operational state stored as JSON blobs inside `settings`:**
  - `v2_long_operations_journal` (`SettingsOperationJournalService` — incomplete/in-progress multi-step operations)
  - `dashboard_scan_checkpoint` (`DashboardController` / `ScanCheckpoint`)
  - `v2_inbox_swipe_session` (`LocalInboxSwipeReviewService` — paused swipe session state)
  - `update_history_entries` (`LocalUpdateService` — past package update logs)
  - `automation_jobs_v1` (legacy V1 automation schedules; migrated idempotently by `LocalAutoCareService._migrateV1SchedulesIfNeeded`)
  - Typed settings keys such as `trash_retention_days` (default `30`), `developer_trash_retention_days` (`14`), etc.

### 1.2 Data & Cache Folders

| Purpose | Path Pattern | Notes |
|---|---|---|
| **App data directory** | `$XDG_DATA_HOME/storage_keeper/` (`~/.local/share/storage_keeper/`) | Holds `storage_keeper.db`, backups, and V1 `holding/` |
| **Derived media cache** | `$XDG_CACHE_HOME/storage_keeper/` (`~/.cache/storage_keeper/`) | Holds `media_thumbs/` and `media_previews/` (`MediaThumbnailGenerator`) |
| **Legacy cache fallback** | `.storage_keeper_cache/` (if `XDG_CACHE_HOME`/`HOME` unset) | Fallback in `MediaThumbnailGenerator` |

### 1.3 Recovery Folders

| Version | Path Pattern | Format & Metadata |
|---|---|---|
| **V1 Holding Area** | `$XDG_DATA_HOME/storage_keeper/holding/` (`~/.local/share/storage_keeper/holding/`) | Raw moved files/directories indexed by `trash_index.holding_path` |
| **V1 Legacy Checks** | `~/.local/share/storage_keeper/trash_holding` | Referenced in `LocalDuplicateService` exclusion check |
| **V2 XDG Trash** | `$XDG_DATA_HOME/Trash/files/` and `$XDG_DATA_HOME/Trash/info/*.trashinfo` (`~/.local/share/Trash/`) | FreeDesktop Trash spec + `trash_index` + `action_log` rows; `DefaultSafeTrashService.migrateV1HoldingItems()` lazily moves V1 `holding/` items here and logs `migrate_recovery` |

### 1.4 App IDs, Binary Names & IPC Identifiers

| Surface | Identifier | Location |
|---|---|---|
| **Desktop / AppStream / WMClass** | `io.github.omkarkamat.storium` | `linux/CMakeLists.txt`, `linux/packaging/storage_keeper.desktop`, `linux/packaging/io.github.omkarkamat.storium.metainfo.xml` |
| **Dart package** | `storage_keeper` | `pubspec.yaml` (`name: storage_keeper`) |
| **Linux binary** | `storage_keeper` | `/opt/storage_keeper/storage_keeper`, `/usr/bin/storage_keeper` (`.deb`), `bin/storage_keeper` (Snap `name: storium`) |
| **Tray MethodChannel** | `storage_keeper/window_tray` | `linux/runner/my_application.cc`, `lib/app/shell/method_channel_system_tray_service.dart` |
| **Tray & Notification Name** | `"Storage Keeper"` / `"storage_keeper"` | `linux/runner/tray_manager.cc`, `LocalDesktopNotificationService` (`--app-name=Storage Keeper`) |

### 1.5 Systemd User Timer & Service Units

All user units live under `$XDG_CONFIG_HOME/systemd/user/` (fallback `~/.config/systemd/user/`):

1. **Auto Care (`LocalAutoCareService.syncSystemdAutoCareUnit`):**
   - `storage-keeper-auto-care.service` (`Description=Storage Keeper Auto Care`, `ExecStart="<exe>" --task=auto-care`)
   - `storage-keeper-auto-care.timer` (`Description=Storage Keeper Auto Care Timer`)
2. **Legacy / Labs Automation (`SystemdSchedulerService`):**
   - `storage-keeper-safe-junk-cleanup.{service,timer}`
   - `storage-keeper-purge-expired-trash.{service,timer}`
   - `storage-keeper-check-updates.{service,timer}`
   - `storage-keeper-install-updates.{service,timer}`
   - `storage-keeper-dev-fetch-repos.{service,timer}`
   - `storage-keeper-dev-check-dependencies.{service,timer}`
   - `storage-keeper-dev-stale-build-suggestion.{service,timer}`
   - All invoke `ExecStart="<exe>" --headless --task=<cliName>`.

### 1.6 Desktop Entries & File Manager Integration

- **System application entry (`.deb` / Snap):**
  - `/usr/share/applications/storage_keeper.desktop` (`Name=Storium`, `Exec=storage_keeper %U`, `Icon=storage_keeper`, `StartupWMClass=io.github.omkarkamat.storium`)
  - `/usr/share/metainfo/io.github.omkarkamat.storium.metainfo.xml`
  - `/usr/share/icons/hicolor/{scalable,16x16..512x512}/apps/storage_keeper.{svg,png}`
- **User Nautilus / Files integration (`LocalFileManagerIntegrationService`):**
  - `$XDG_DATA_HOME/applications/storage-keeper-folder.desktop` (`Name=Open in Storage Keeper`, `Exec="<exe>" --open-folder=%f`)
  - `$XDG_DATA_HOME/nautilus/scripts/Open in Storage Keeper` (executable bash script invoking `--open-folder="$TARGET"`)

### 1.7 Command Line References

Parsed by `HeadlessCliParser` (`lib/features/automation/data/headless_cli_parser.dart`):
- `storage_keeper --headless`
- `storage_keeper --task=<name>` / `--task <name>` (supports `auto-care` + the 7 `AutomationTaskKind` CLI names)
- `storage_keeper --dry-run`
- `storage_keeper --list-tasks`
- `storage_keeper --help` / `-h`
- `storage_keeper --open-folder=<path>` / `--open-folder <path>` (supports `file://` URIs)

### 1.8 Settings Files & Export Bundles

- **In-DB settings:** `settings` and `auto_care_settings` tables in `storage_keeper.db`.
- **Exported JSON bundle (`LocalSettingsBundleService`):**
  - Default filename: `storage-keeper-settings.json`
  - Payload header: `'schemaVersion': 1`, `'app': 'storage_keeper'`, `'exportedAt': ...`
  - Sections: `protectedLocations`, `favouriteFolders`, `learnedPreferences`, `autoCareSettings`.

---

## 2. V3 Migration Strategy & Constraints (MIG-01 to MIG-10)

### 2.1 Detection & Path Continuity (MIG-01, CON-09)
- Keep reading `$XDG_DATA_HOME/storage_keeper/storage_keeper.db` (or migrate/alias explicitly if a `storium` data directory is introduced in Phase 7 — **do not** silently create an empty new DB at a new path when `storage_keeper/storage_keeper.db` exists).
- Keep `storage_keeper` CLI symlink/wrapper compatibility if binary name changes, and migrate `storage-keeper-*.{service,timer}` units in-place or disable/remove old units atomically when writing V3 units so **no duplicate schedules** ever run.
- Keep `LocalSettingsBundleService` import compatibility for `'app': 'storage_keeper'` (`schemaVersion: 1`).

### 2.2 WAL-Safe Pre-Migration Backup (MIG-02)
- **Current gap identified in Phase 0:** `DatabaseBackupManager.createPreMigrationBackup` currently copies only `storage_keeper.db` via `File.copySync`. If `storage_keeper.db-wal` has uncheckpointed frames, a raw `.db` file copy can miss recent commits or capture an inconsistent snapshot.
- **V3 requirement:** Before any schema migration (v1→v3, v2→v3, or v3→v4+), either run `PRAGMA wal_checkpoint(TRUNCATE)` on an exclusive connection or use SQLite `VACUUM INTO '<backupPath>'` (or copy `.db` + `-wal` + `-shm` atomically after checkpoint) so the `.bak` file is self-contained and consistent.

### 2.3 Data Preservation & Derived Cache Rebuild (MIG-03 to MIG-07)
- **Must preserve verbatim:**
  - `settings` (including `trash_retention_days`, `update_history_entries`, `v2_long_operations_journal`, `v2_inbox_swipe_session`, `dashboard_scan_checkpoint`, `automation_jobs_v1`)
  - `protected_locations`, `favourite_folders`, `rules`, `filing_preferences`, `auto_care_settings`
  - `action_log`, `trash_index`, `scan_snapshots`, `ignored_items`, `recommendations`, `inbox_items`, `reviewed_markers`
  - All files in V1 `holding/` and V2 `$XDG_DATA_HOME/Trash/{files,info}` (never orphan or delete Recovery items).
- **Compatible vs. derived data:**
  - `scan_cache` entries may be migrated to the unified V3 index or marked stale for background reconciliation; derived caches (`media_thumbs/`, `media_previews/`, directory aggregates) may be rebuilt safely without altering originals or Recovery.

### 2.4 Interrupted Migration & Rollback Recovery (MIG-08 to MIG-10)
- Wrap schema DDL + data backfills in SQLite transactions (`AppDatabase._configureAndMigrate`).
- Record a durable migration state marker (e.g., pending/in-progress/verified) so an interrupted multi-step migration (DB + `holding/` + systemd units) can resume idempotently on next launch.
- Verify table presence, row counts of critical tables (`action_log`, `trash_index`, `protected_locations`, `favourite_folders`, `rules`, `settings`), and `PRAGMA foreign_key_check` before marking migration complete.
- On unrecoverable failure, `DatabaseBackupManager.restoreFromBackup` removes `-wal`/`-shm` sidecars and restores the verified `.bak` file, surfacing `DatabaseMigrationErrorScreen` with clear recovery instructions.

---

## 3. Seeded V1 & V2 Test Fixtures

Reproducible seeded V1 (`user_version = 1`) and V2 (`user_version = 3`) installation fixtures are provided in:
- [`test/fixtures/migration_install_fixture.dart`](../test/fixtures/migration_install_fixture.dart) — creates isolated temporary XDG directories (`XDG_DATA_HOME`, `XDG_CACHE_HOME`, `XDG_CONFIG_HOME`) populated with realistic V1 and V2 databases, `holding/` files (V1), XDG `Trash/{files,info}` (V2), `media_thumbs/` cache, `systemd/user/storage-keeper-*.{service,timer}` units, Nautilus integration files, and `storage-keeper-settings.json`.
- [`test/core/database/migration_fixtures_test.dart`](../test/core/database/migration_fixtures_test.dart) — verifies fixture integrity and tests idempotent V1→V3 and V2→V3 database + Recovery migration.

---

## 4. Branch Strategy

- **`main`:** Release and Phase 0 baseline branch (`v2.0.0` at `17656ac`, plus Phase 0 docs/audit/baseline commits up to `e41dca3`).
- **`v3/develop`:** Active V3 integration/development branch created from `main` (`e41dca3`) for Phases 1–8. Feature work branches off `v3/develop` and merges back into `v3/develop` after `flutter analyze` and `flutter test` pass.
- **Legacy branches (`develop` at `v1.0-final`, `release/2.0`):** Retained for historical reference only; V3 work does not target `release/2.0`.
