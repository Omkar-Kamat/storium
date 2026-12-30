# Storium V3 — Technical architecture

**Status:** `v3.0.0` release architecture implemented and verified (see [`V3_PERFORMANCE_REPORT.md`](V3_PERFORMANCE_REPORT.md) and [`V3_SECURITY_REVIEW.md`](V3_SECURITY_REVIEW.md) for measured results and deviations).

Related: [Specification](V3_SPEC.md) · [Audit](V3_AUDIT.md) · [Baseline](V3_BASELINE.md) · [Migration Plan](V3_MIGRATION_PLAN.md) · [Scanner](SCANNER_V3.md) · [Authentication](AUTHENTICATION_V3.md) · [Roadmap](V3_ROADMAP.md) · [Tests](V3_TESTING.md).

## 1. Layer model

    Flutter presentation / shared components / command palette
       -> Home | Storage | Organise | Maintain | Activity | Settings
       -> Domain interfaces and controllers
       -> Shared scanner / index / search / safety / operations
          / authentication / automation / preview-media
       -> SQLite / normal-user filesystem / Linux platform adapters
       -> Restricted privileged maintenance service (only when required)

UI must not perform filesystem or OS-command operations directly. Heavy work stays off UI isolate. Domain/services should remain independently testable, feature communication interface-driven, and platform-specific behaviour isolated. Reuse current safe implementations as appropriate; do not rename directories just to conform to this suggested layout.

### Suggested target layout

    lib/
      app/{navigation,theme,bootstrap}/
      core/{scanner,indexing,database,filesystem,search,safety,operations,
            authentication,automation,media,diagnostics}/
      features/
        home/
        storage/{explorer,treemap,timeline,cleanup,duplicates}/
        organise/{inbox,review,rename,quick_look}/
        maintain/{applications,updates,projects,auto_care}/
        activity/recovery/
        settings/
        labs/
      platform/linux/
      shared/{widgets,models,utilities}/
    linux/{runner,privileged_helper}/
    test/
    integration_test/
    benchmarks/
    docs/

Keep existing data/domain/ui separation and pure-Dart services where practical. Introduce abstractions only to solve demonstrated duplication.

## 2. Unified database and index (P0)

- IDX-01 — One authoritative indexed representation of discovered files/directories.
- IDX-02 — Stable identities, paths, parent relationships, sizes, timestamps and categories.
- IDX-03 — Logical and allocated sizes separately where supported.
- IDX-04 — Hard-link-aware physical accounting.
- IDX-05 — Related tables for feature-specific fingerprints/analysis.
- IDX-06 — Indexed directory aggregates for navigation and treemap.
- IDX-07 — Indexed queries, keyset pagination and virtualised file views.
- IDX-08 — SQLite full-text search of filenames, paths and supported metadata (not document text contents).
- IDX-09 — Freshness, scan generations and incomplete scan state.
- IDX-10 — Offline drive records without treating disconnected files as deleted.
- IDX-11 — Update affected index records after successful file operations.
- IDX-12 — Reconcile external changes and invalid metadata safely.
- IDX-13 — Control database growth, stale records and cache retention.
- IDX-14 — Rebuild derived index without altering originals or Recovery.

| Proposed domain | Responsibility |
|---|---|
| Volumes | Identity, filesystem/capability, connection state |
| Files/directories | Shared metadata, parent relations and current paths |
| Directory aggregates | Recursive storage totals |
| Scan sessions | Generations, coverage, durable checkpoints |
| Fingerprints | Exact and perceptual signatures with validation metadata |
| Snapshots | Historical usage and changes |
| Operations | Journals, steps, results, recovery state |
| Recovery | Restore metadata and recoverable items |
| Organisation | Targets, rules, preferences |
| Projects | Discovery and hibernation manifests |
| Automation | Rules/schedules/execution history |

Final schema/index strategy must follow V2 schema review. Snapshot retention must preserve enough historical evidence for intended comparisons without promising file-level detail for old aggregate-only snapshots.

## 3. Safety and transactional operations (P0)

- SAF-01 — Central protection and safety policy.
- SAF-02 — Revalidate identity immediately before modification.
- SAF-03 — Prevent accidental modification of protected system and personal data.
- SAF-04 — Explicit approval for destructive personal-file operations.
- SAF-05 — Preserve supported permissions, timestamps and extended metadata.
- SAF-06 — Verify cross-filesystem copy before removing source.
- SAF-07 — Journal multi-step operations for interruption recovery.
- SAF-08 — Batch undo for supported moves, renames and recoverable removals.
- SAF-09 — Prevent conflicting file/directory operations.
- SAF-10 — Detect disconnection during active operations.
- SAF-11 — Integrate native Linux Trash only where existing Recovery guarantees are maintained.
- SAF-12 — Never automatically purge recoverable personal files.
- SAF-13 — Separate potential savings, space held in Recovery and actual reclaimed space.
- SAF-14 — Read-only analysis mode.
- SAF-15 — Same policies across UI, CLI, automation and Labs.

### Shared operation pipeline

1. Prepare immutable or versioned operation plan with exact sources/destinations and intended effects.
2. Check protection, identity, permissions, filesystem capabilities, conflicts and sufficient space.
3. Preview consequences, reversibility, and potential versus actual storage savings.
4. Obtain explicit user approval and scoped administrator authorisation if required.
5. Revalidate plan at execution; journal durable steps, execute, verify and record outcomes.
6. Update affected index and aggregates; reconcile external changes or invalidate for rescan.
7. Present outcome, partial failures and supported undo/recovery, with grouped Activity history.

Cross-file/cross-drive operations are not necessarily atomic. Use persistent journals, idempotent retries and verified compensating steps. Never claim rollback for irreversible purge or package maintenance where the native tool cannot support it. Cancel at safe boundaries; report partial completion instead of falsely marking success. Never overwrite conflicting destination or restoration files silently.

Preserve existing V2 protection of system folders, hidden keys/config, Git metadata, sources/manifests and user-configured locations; protect backups and warn for sync folders. Avoid symlink/path races; validate source identity and destination containment on execution, use safe filesystem primitives where supported. Preserve recovery data even when cache/index rebuild is necessary. Read-only mode blocks modification through every entry point. Admin helper is not a bypass of personal-file safeguards.

## 4. Safe migration (P0)

- MIG-01 — Detect V1/V2 installs and schema versions.
- MIG-02 — Back up existing databases before irreversible migration (consistent SQLite backup, including relevant WAL state).
- MIG-03 — Preserve settings, protected locations and Folder Targets.
- MIG-04 — Preserve learned preferences and supported automation rules.
- MIG-05 — Preserve storage history and Recovery records.
- MIG-06 — Migrate compatible indexed metadata.
- MIG-07 — Rebuild incompatible derived caches without altering originals.
- MIG-08 — Resume/recover interrupted migrations safely.
- MIG-09 — Verify migrated data before completion.
- MIG-10 — Document failed-upgrade recovery.

Prepare migration in Phase 0 and test throughout, not only Phase 7. Inventory legacy Storage Keeper paths, app IDs, timer units and CLI references; preserve historical data and avoid duplicate schedules. Validate backup and recovery before removing compatibility paths. Never orphan Recovery files; preserve original-location manifests and incomplete operation journals or explicitly resolve them. Use fresh and seeded V1/V2 test installations and verify idempotent restart.

## 5. Legacy consolidation (P0)

- CON-01 — One scanner interface, remove redundant traversal.
- CON-02 — Shared metadata and fingerprint services.
- CON-03 — Shared safety/operation pipeline instead of independent mutators.
- CON-04 — One Auto Care/legacy automation engine.
- CON-05 — Shared previews, thumbnail and media-loading services.
- CON-06 — Shared configurable file browsing components.
- CON-07 — Unified privilege escalation.
- CON-08 — Consistent logging, errors, notifications and progress.
- CON-09 — Remove obsolete compatibility implementations only after dependency and migration verification.
- CON-10 — Clear module boundaries without needless abstractions.

Keep native package tools behind validated adapters, not a general-purpose elevated shell. Normal scanning, indexing, personal-file operations and user-scoped maintenance do not request elevation. See [Authentication](AUTHENTICATION_V3.md).

## 6. Product-wide contracts

- Local-only personal-file analysis, index, tags/preferences and logs; no mandatory network models or account. Network access for user-approved package/dependency operations must be explained, not used to upload file metadata.
- Unified scheduler coordinates conflicting operations (including across instances, UI and CLI) with bounded priorities, pause and safe cancellation.
- Settings/import/export and privacy exclusions must be consistent. Derived-cache cleanup is independent of Recovery.
- Display honest status: estimated versus observed sizes, partial scans, inaccessible folders, external volumes offline, and limits of rollback.
- Existing V2 capabilities remain usable throughout incremental migration; documented feature flags may support safe transition but remove temporary bridges after validation.


## 7. Phase 0 Audit Deviations & Current Authentication Behaviour

Recorded from [`V3_AUDIT.md`](V3_AUDIT.md), [`V3_BASELINE.md`](V3_BASELINE.md), and [`V3_MIGRATION_PLAN.md`](V3_MIGRATION_PLAN.md):

### 7.1 Layout & Consolidation Deviations
- **Actual `lib/` structure vs. suggested layout:** Existing code uses `lib/app/shell/`, `lib/core/{database,models,services,theme,utils,widgets}/`, and 15 feature directories under `lib/features/` (`activity`, `auto_care`, `automation`, `cleanup`, `dashboard`, `developer`, `external_drives`, `fast_navigation`, `file_inbox`, `labs`, `media_review`, `places`, `settings`, `storage`, `updates`). Per Section 1, directories will not be renamed solely for layout conformity.
- **Orphaned V1 services:** 7 unwired V1 services remain in `lib/features/cleanup/data/` (`LocalFileFinderService`) and `lib/features/media_review/data/` (`LocalMediaIndexService`, `LocalSwipeReviewService`, `LocalSmartSessionService`, `LocalAudioOrganizerService`, `LocalDocumentOrganizerService`, `LocalFolderTargetService`).
- **Duplicated components:** 9 independent filesystem scanners/crawlers (`IsolateStorageScanner` plus 8 `listSync`/`Isolate.spawn` crawlers), 4 preview paths, 3 thumbnail/cache strategies (including unbounded in-memory `SmartCleanupController._thumbnailCache`), 5 custom file lists/grids, 2 independent systemd timer writers (`SystemdSchedulerService` vs. `LocalAutoCareService.syncSystemdAutoCareUnit`), and 2 non-central file mutators (`LocalFolderTargetService._moveFileSafely` and `LocalFileManagerIntegrationService` direct `File.delete()`).
- **Missing V3 capabilities in V2:** No interactive treemap, no Bulk Rename, no Wake Project execution beyond static command hints, and no persistent offline external-drive catalogue.

### 7.2 Safety, Recovery & Migration Deviations
- **Recovery placement:** Recovery currently lives inside `StorageExplorerPage` (`StorageViewMode.recovery`) rather than `ActivityPage`.
- **`getActuallyRecoveredBytes` 5,000-row cap:** `DefaultSafeTrashService` sums `purge` rows over only the latest 5,000 `action_log` entries.
- **Cross-device `copyDirectory` symlink skip:** `LocalSafeTrashFileSystem.copyDirectory` skips symlinks before deleting the source directory.
- **WAL-mode backup gap:** `DatabaseBackupManager.createPreMigrationBackup` copies only `storage_keeper.db` without checkpointing `storage_keeper.db-wal` or using `VACUUM INTO`, which must be fixed before schema v4+ migrations.
- **Legacy branding & paths:** `storage_keeper` / `Storage Keeper` / `storage-keeper` identifiers remain across `pubspec.yaml`, DB/cache paths, systemd units, CLI, tray IPC, desktop/metainfo files, and UI copy.

### 7.3 Performance Limitations (V2 Release Baseline)
- On 1M files (NVMe `ext4`, release build), unmodified V2 takes **58.25 s** cold (`25.98 s` sequential single-isolate enumeration, `8.70 s` per-file `statSync` + categorisation, `6.97 s` main-isolate SQLite batch upserts, `2.04 s` post-scan re-read aggregation, and `45.54 s` warm watcher fast-path due to `folderWatcher.startWatching` re-walking all 215,040 directories on finalize).
- Cached startup takes **2.44 s**, Explorer root index **5.32 s**, peak `VmHWM` **673.14 MiB**, and 100K UI frame span reaches **175.51 ms** max due to synchronous SQLite/index work on the UI isolate.

### 7.4 Current Authentication Behaviour & Why the Password Is Requested Repeatedly
- **Observed implementation:** Every privileged operation in `lib/features/updates/data/local_update_service.dart` invokes `pkexec` directly as a standalone subprocess:
  1. `installUpdates` — `pkexec env DEBIAN_FRONTEND=noninteractive apt-get update` (prompt #1)
  2. `installUpdates` — `pkexec env DEBIAN_FRONTEND=noninteractive apt-get install -y --only-upgrade -- <pkgs>` (prompt #2)
  3. `installUpdates` — `pkexec snap refresh -- <snaps>` (prompt #3)
  4. `runPostUpdateCleanup` — `pkexec snap remove <name> --revision=<rev>` **inside a loop** (1 prompt per extra revision)
  5. `_cleanupCommandFor` — separate `pkexec` calls for `apt-get autoremove --purge -y`, `apt-get clean`, first `snap remove`, `find /var/log ... -delete`, and `find /var/crash ... -delete`.
  6. `requestSystemRestart` — invokes `systemctl reboot` directly without `pkexec` (relies on logind).
- **Root cause of repeated password prompts:**
  - There is **no** Polkit `.policy` file (so `pkexec` falls back to default `org.freedesktop.policykit.exec` `auth_admin`, which does **not** retain authorisation across separate invocations).
  - There is **no** restricted privileged helper or D-Bus service, and **no** session/batch authorisation reuse.
  - Consequently, each `pkexec` process triggers a fresh native Polkit authentication prompt — resulting in **3 to 8+ separate administrator password prompts** during a single update + post-update cleanup workflow.

## 8. V3.0.0 Final Implementation Notes & Architectural Outcomes

- **Unified Index & Scanner (`lib/core/scanner/`, `lib/core/database/`):** Implemented SQLite schema v8 (`index_entries`, `index_directory_aggregates`, `index_entries_fts`, `drive_profiles`) with `SharedIndexStorageScanner`, `ParallelDirectoryEnumerator`, `PosixLstat`, `BatchedIndexWriter`, and `InotifyFilesystemWatcher` (`maxWatchedDirectories = 8192`). Cached startup (`0.25 ms` at 1M), cached folder open (`0.34 ms` at 1M), and `Ctrl+K` search (`98.98 ms` median at 1M) meet targets; cold full scan and active-scan 60 FPS remain documented limitations due to UI-isolate SQLite writes, `computeVolumeAccounting` `GROUP BY` scans, and FTS5 trigger write cost.
- **Central Safety & Operations (`lib/core/safety/`, `lib/core/operations/`):** All file-mutating workflows route through `SafetyPolicy`, `DefaultOperationPipeline`, `SafeTrashService`, and `SafeFileMover` with pre-execution revalidation, persistent transaction journals, crash recovery, and batch undo.
- **Polkit-Backed Privilege Isolation (`lib/core/auth/`, `packaging/helper/`):** `DefaultAdminSessionService` communicates over UNIX D-Bus (`io.github.omkarkamat.storium.Maintenance`) with `storium-maintenance-helper` and `io.github.omkarkamat.storium.policy` (`auth_admin_keep`), enabling single-prompt bounded maintenance sessions without storing credentials or running Storium as root.
- **Consolidation & Migration (`CON-09`, `MIG-01`–`MIG-10`):** Retired the 6 unwired V1 services, unified Auto Care and systemd scheduling (`storium-auto-care`), moved Recovery into `Activity`, and migrated `storage_keeper` paths/DBs/timers to `storium` with WAL-safe `VACUUM INTO` backups.
