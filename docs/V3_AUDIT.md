# Storium V3 — Phase 0 Repository Audit (`docs/V3_AUDIT.md`)

**Date:** 2026-12-26
**Branch:** `main` (v2.0.0 baseline)
**Scope:** Phase 0 audit of the real repository (`lib/`, `test/`, `linux/`, `packaging/`, `snap/`, `.github/`). No application code was modified.
**Verification baseline:** `flutter analyze --no-pub` exited with `0` issues; `flutter test -j 2 --no-pub` passed all `305` tests (`01:28`).

---

## 1. Executive Summary & V2 Feature Verification

Do not assume "documented" means "complete" or "actively wired". Auditing `lib/main.dart`, `lib/app/shell/app_shell.dart`, and all feature directories reveals:

1. **V2 Shell & Core Workflows Exist and Are Tested:**
   - **Destinations (`V2Destination`):** `home`, `storage`, `organise`, `maintain`, `activity`, `settings`, plus hidden `labs` (`V2FeatureFlag.labs = false` by default). Zero `dart:io` imports exist in `lib/features/*/ui/`, `lib/app/`, or `lib/core/widgets/`.
   - **Home & Attention Feed (`HomePage`, `HomeController`, `DefaultAttentionFeedEngine`):** Wired with `StorageRecommendationProvider`, `SmartCleanupRecommendationProvider`, `DownloadsRecommendationProvider`, and `UpdatesRecommendationProvider`. Supports snooze/ignore and honest disk accounting.
   - **Storage (`StorageExplorerPage`):** Five `StorageViewMode` tabs (`explorer`, `smartCleanup`, `timeline`, `recovery`, `hibernation`). Explorer uses keyset-paginated `scan_cache` queries; Smart Cleanup includes Best Copy duplicate/similar photo review; Timeline compares `scan_snapshots`; Recovery manages active Linux Trash + `trash_index` items; Hibernation appears when developer folders are configured.
   - **Organise (`FileInboxPage`, `InboxSwipeReviewPage`):** Unified File Inbox + full-screen Swipe Review (`media_kit` playback), numbered Folder Targets (`1`–`9`), learned filing suggestions, pause/resume, and multi-step undo.
   - **Maintain (`UpdatesPage` in `isMaintainMode: true`):** Lists APT, Snap, and Flatpak updates (excluding `UpdateSource.developer` from Maintain), detects `/var/run/reboot-required`, installs via `pkexec`, runs post-update cleanup, and embeds `AutoCareCard`.
   - **Activity (`ActivityPage`):** Displays `action_log` with date/type filters, Undo for trash/moves, 7-day `WeeklyReportCard`, `DeveloperWeeklyReportCard`, and `AutoCareHistory`.
   - **Settings & Integrations (`SettingsPage`, `PlacesPage`):** Notifications, system tray (`MethodChannelSystemTrayService` + GTK `TrayManager`), Recovery retention, Places (favourites + protected locations), GNOME Files integration, JSON Settings Export/Import, and `Ctrl+K` Command Palette (`CommandPaletteDialog`).
   - **Labs (`LabsPage`):** Preserves `DeveloperPage`, `DeveloperToolchainsView`, `AutomationPage`, and `V2FeatureFlag.labs` toggle.

2. **Orphaned / Unwired V1 Services Still Present in `lib/`:**
   Several V1 services remain in the repository with no UI or `lib/main.dart` wiring after V2's `feature/v2-retire-old-code` pass:
   - `LocalFileFinderService` (`lib/features/cleanup/data/local_file_finder_service.dart`) — superseded by `LocalStorageExplorerService`.
   - `LocalMediaIndexService` (`lib/features/media_review/data/local_media_index_service.dart`) — superseded by `scan_cache` + `LocalFileInboxService` (`media_index` table is still in schema v2/v3).
   - `LocalSwipeReviewService` (`lib/features/media_review/data/local_swipe_review_service.dart`) — superseded by `LocalInboxSwipeReviewService`.
   - `LocalSmartSessionService` (`lib/features/media_review/data/local_smart_session_service.dart`) — unreferenced in `main.dart` or V2 UI.
   - `LocalAudioOrganizerService` (`lib/features/media_review/data/local_audio_organizer_service.dart`) — unreferenced in `main.dart` or V2 UI.
   - `LocalDocumentOrganizerService` (`lib/features/media_review/data/local_document_organizer_service.dart`) — unreferenced in `main.dart` or V2 UI.
   - `LocalFolderTargetService` (`lib/features/media_review/data/local_folder_target_service.dart`) — unreferenced in `main.dart` or V2 UI (`FileInbox` manages its own folder targets).
   - Note: `LocalDownloadsInboxService` *is* still instantiated in `lib/main.dart` (`DownloadsRecommendationProvider` uses `LocalSortingRuleService`, etc.), and `LocalCleanupService` is still used by `HeadlessTaskRunner` and `LocalAutoCareService`.

3. **Known V2 Limitations & Gaps Observed in Code:**
   - **No interactive treemap:** `StorageExplorerPage` has a category overview bar (`StorageCategoryOverviewBar`) and folder list, not a proportional treemap.
   - **No Bulk Rename:** Not implemented anywhere in `lib/`.
   - **No Wake Project execution:** `ProjectHibernationView` displays static restoration command strings (`_RestorationCommandsCard`) and `DeveloperCacheController` has `restoreProject` / `hibernatedRecords`, but V3's full persistent restoration manifest, partial-restore state, and ecosystem-specific Wake Project workflows are incomplete.
   - **No External Drive offline catalogue/profiles:** `LinuxExternalDriveService` only polls `/proc/mounts` + `lsblk -J` live; no persistent drive profiles or offline metadata search.
   - **No unified Recovery in Activity:** Recovery lives inside `StorageExplorerPage` (`StorageViewMode.recovery`), not in `ActivityPage`.
   - **5,000-row cap in `getActuallyRecoveredBytes`:** `DefaultSafeTrashService` sums `purge` entries over the latest 5,000 `action_log` rows.
   - **Cross-device `copyDirectory` symlink skip:** `LocalSafeTrashFileSystem.copyDirectory` skips symlinks before deleting the source directory.

---

## 2. Architecture Map

### 2.1 Features & Services

| Feature | Domain Interface(s) | Data Implementation(s) | UI / Entry Point |
|---|---|---|---|
| **Core Safety & Ops** | `SafeTrashService`, `SafeTrashFileSystem`, `OperationJournalService`, `SettingsService`, `DesktopNotificationService`, `SystemTrayService`, `FileManagerIntegrationService`, `LearnedFilingPreferencesService`, `FeatureFlagService` | `DefaultSafeTrashService`, `LocalSafeTrashFileSystem`, `SafeFileMover`, `ResumableBatchMoveRunner`, `SettingsOperationJournalService`, `ProtectedLocationChecker`, `DefaultSettingsService`, `LocalDesktopNotificationService`, `MethodChannelSystemTrayService`, `NoopSystemTrayService`, `LocalFileManagerIntegrationService` | `UnfinishedOperationBanner`, `AppShell` |
| **Dashboard / Home** | `StorageScanner`, `AttentionFeedEngine`, `RecommendationProvider` | `IsolateStorageScanner`, `LinuxDiskSpaceProvider`, `LocalFolderWatcher`, `ScanSnapshotAggregator`, `ProtectedLocationFilter`, `DefaultAttentionFeedEngine`, `RecommendationRanker` | `HomePage`, `HomeController` |
| **Storage** | `StorageExplorerService`, `SmartCleanupService`, `StorageTimelineService` | `LocalStorageExplorerService`, `LocalSmartCleanupService`, `LocalStorageTimelineService` | `StorageExplorerPage`, `SmartCleanupView`, `StorageTimelineView`, `RecoveryView`, `ExplorerPreviewPanel` |
| **Cleanup (V1/Shared)** | `CleanupService`, `DuplicateService`, `FileFinderService` | `LocalCleanupService`, `LocalDuplicateService`, `LocalFileFinderService` (unwired), `PerceptualHasher` | Used by `SmartCleanupView` (`BestCopyGroupCard`), `LocalAutoCareService`, `HeadlessTaskRunner` |
| **File Inbox & Organise** | `FileInboxService`, `InboxSwipeReviewService` | `LocalFileInboxService`, `LocalInboxSwipeReviewService` | `FileInboxPage`, `InboxSwipeReviewPage`, `InboxFullPreviewDialog`, `InboxFolderTargetsPanel` |
| **Media Review (V1)** | `MediaIndexService`, `SwipeReviewService`, `FolderTargetService`, `SmartSessionService`, `AudioOrganizerService`, `DocumentOrganizerService`, `DownloadsInboxService` | `LocalMediaIndexService`, `LocalSwipeReviewService`, `LocalFolderTargetService`, `LocalSmartSessionService`, `LocalAudioOrganizerService`, `LocalDocumentOrganizerService`, `LocalDownloadsInboxService`, `MediaMetadataExtractor`, `MediaThumbnailGenerator` | Only `SwipeMediaPlayer`, `MediaThumbnailGenerator`, `MediaMetadataExtractor`, `LocalDownloadsInboxService` are used in V2 |
| **Updates / Maintain** | `UpdateService`, `UpdateCommandRunner`, `RebootStatusReader` | `LocalUpdateService`, `ProcessUpdateCommandRunner`, `LinuxRebootStatusReader`, `UpdateParsers`, `UpdateCommandValidator`, `UpdateErrorClassifier`, `DeveloperToolchainService` | `UpdatesPage`, `UpdatesController`, `PostUpdateCleanupCard`, `RestartNeededBanner`, `UpdateHistoryDialog` |
| **Auto Care** | `AutoCareService`, `PowerIdleStateProvider` | `LocalAutoCareService`, `LinuxPowerIdleStateProvider` | `AutoCarePage`, `AutoCareCard` (embedded in Maintain & Settings) |
| **Automation (Labs)** | `AutomationService`, `AutomationSchedulerService`, `SortingRuleService` | `LocalAutomationService`, `SystemdSchedulerService`, `LocalSortingRuleService`, `HeadlessCliParser`, `HeadlessTaskRunner` | `AutomationPage` (in Labs), CLI `--task=` |
| **Activity** | `ActivityService` | `LocalActivityService` | `ActivityPage`, `WeeklyReportCard`, `DeveloperWeeklyReportCard` |
| **Fast Navigation** | `FastNavigationService` | `LocalFastNavigationService` | `CommandPaletteDialog` (`Ctrl+K`) |
| **Places** | `PlacesService` | `LocalPlacesService` | `PlacesPage` (from Settings) |
| **External Drives** | `ExternalDriveService` | `LinuxExternalDriveService` | `ExternalDrivesStrip` (in Storage) |
| **Developer (Labs/Hibernation)** | `DeveloperRepoService`, `DeveloperCacheService`, `DependencyManagerService`, `GitMaintenanceService` | `LocalDeveloperRepoService`, `LocalDeveloperCacheService`, `LocalDependencyManagerService`, `LocalGitMaintenanceService`, `DockerInspector`, `ArtifactCatalog`, `ProjectTypeDetector` | `DeveloperPage` (Labs), `ProjectHibernationView` (Storage + Labs), `LabsPage` |
| **Settings** | `SettingsBundleService` | `LocalSettingsBundleService` | `SettingsPage`, `LearnedPreferencesCard` |

### 2.2 Database Schema (`AppDatabaseSchema.currentVersion = 3`)

- **Location:** `$XDG_DATA_HOME/storage_keeper/storage_keeper.db` (fallback `~/.local/share/storage_keeper/storage_keeper.db`) via `AppDataPathResolver`.
- **Journal mode:** `WAL`, `PRAGMA foreign_keys = ON`.
- **Pre-migration backup:** `DatabaseBackupManager.createPreMigrationBackup` creates a `.bak` copy before running transactional v1→v2→v3 migrations (`AppDatabase._configureAndMigrate`).
- **Tables (15 total):**
  - **v1 (5 tables):** `action_log`, `trash_index` (FK `action_log_id -> action_log.id ON DELETE SET NULL`), `rules`, `settings`, `scan_cache`.
  - **v2 (1 table):** `media_index` (currently unused by V2 `FileInbox` except via legacy `LocalActivityService` thumbnail lookup).
  - **v3 (9 tables):** `recommendations`, `ignored_items`, `scan_snapshots`, `inbox_items`, `reviewed_markers`, `filing_preferences`, `protected_locations`, `favourite_folders`, `auto_care_settings`.
- **Settings-stored operational state (JSON blobs in `settings` table):**
  - `v2_long_operations_journal` (`SettingsOperationJournalService`)
  - `dashboard_scan_checkpoint` (`DashboardController` / `ScanCheckpoint`)
  - `v2_inbox_swipe_session` (`LocalInboxSwipeReviewService`)
  - `update_history_entries` (`LocalUpdateService`)
  - `automation_jobs_v1` (legacy V1 schedules, migrated idempotently by `LocalAutoCareService._migrateV1SchedulesIfNeeded`)

### 2.3 Recovery Records

- **Primary Engine:** `DefaultSafeTrashService` (`lib/core/services/safe_trash_service.dart`) + `LocalSafeTrashFileSystem` (`safe_trash_file_system.dart`).
- **Storage Location:** Standard XDG Linux Trash (`$XDG_DATA_HOME/Trash/files` + `$XDG_DATA_HOME/Trash/info/*.trashinfo`, or `~/.local/share/Trash/`).
- **V1 Migration:** `migrateV1HoldingItems()` lazily migrates legacy `~/.local/share/storage_keeper/holding/` items into XDG Trash on `listActive()`, logging `migrate_recovery` in `action_log`.
- **Database & Audit Trail:** Every `moveToHolding`, `restore`, `purgeSelected`, `emptyRecovery`, `purgeExpired`, and `undoLast` writes to `trash_index` and `action_log`.
- **Space Accounting:** `getRecoveryStats()` reports three honest numbers: potential savings, held in Recovery (`trash_index` active sum), and actually recovered (`action_log` `purge` sum, currently capped at the latest 5,000 `applied` rows).
- **Safety Gate:** `purgeSelected` and `emptyRecovery` require `userConfirmed: true` or throw `SafeTrashException(SafeTrashErrorCode.confirmationRequired)`.

### 2.4 Packaging

- **Debian (`.deb`):** `packaging/deb/build_deb.sh` packages `build/linux/x64/release/bundle/` into `dist/storium_<version>_amd64.deb`, installing binary to `/opt/storage_keeper/storage_keeper` with symlink `/usr/bin/storage_keeper`, desktop file `storage_keeper.desktop`, metainfo `io.github.omkarkamat.storium.metainfo.xml`, and `storage_keeper` icons. `Recommends: ffmpeg, libnotify-bin, xdg-utils, pkexec | policykit-1`.
- **Snap:** `snap/snapcraft.yaml` (`name: storium`, `base: core24`, `confinement: strict`, `grade: stable`) exposes `apps.storium.command: bin/storage_keeper` and `desktop: usr/share/applications/storage_keeper.desktop`.
- **Desktop & Metainfo:** `linux/packaging/storage_keeper.desktop` (`StartupWMClass=io.github.omkarkamat.storium`, `Exec=storage_keeper %U`, `Icon=storage_keeper`) and `linux/packaging/io.github.omkarkamat.storium.metainfo.xml` (`<launchable type="desktop-id">storage_keeper.desktop</launchable>`, `<binary>storage_keeper</binary>`).
- **CI (`.github/workflows/release.yml`):** Validates `.desktop` (`desktop-file-validate`) and builds `.deb` + Snap on release tags.

### 2.5 Privilege Escalation & Administrator Rights Paths

Every privileged path lives in `lib/features/updates/data/local_update_service.dart`:

| Call Site (`local_update_service.dart`) | Command Invoked | Notes |
|---|---|---|
| Lines 386–392 (`installUpdates` - APT refresh) | `pkexec env DEBIAN_FRONTEND=noninteractive apt-get update` | Separate `pkexec` prompt #1 |
| Lines 434–435 (`installUpdates` - APT upgrade) | `pkexec env DEBIAN_FRONTEND=noninteractive apt-get install -y --only-upgrade -- <pkgs>` | Separate `pkexec` prompt #2 |
| Lines 481–482 (`installUpdates` - Snap refresh) | `pkexec snap refresh -- <snaps>` | Separate `pkexec` prompt #3 |
| Lines 917–918 (`runPostUpdateCleanup` - extra Snap revisions) | `pkexec snap remove <name> --revision=<rev>` | Separate `pkexec` prompt **per revision** in a loop |
| Lines 1038–1046 (`_cleanupCommandFor` - autoremove) | `pkexec env DEBIAN_FRONTEND=noninteractive apt-get autoremove --purge -y` | Separate `pkexec` prompt |
| Lines 1049–1055 (`_cleanupCommandFor` - apt clean) | `pkexec env DEBIAN_FRONTEND=noninteractive apt-get clean` | Separate `pkexec` prompt |
| Lines 1063–1069 (`_cleanupCommandFor` - first Snap revision) | `pkexec snap remove <name> --revision=<rev>` | Separate `pkexec` prompt |
| Lines 1073–1092 (`_cleanupCommandFor` - system logs) | `pkexec find /var/log -maxdepth 3 -type f ( -name *.gz -o -name *.old -o -regex .*\.[0-9]+$ ) -delete` | Separate `pkexec` prompt |
| Lines 1095–1114 (`_cleanupCommandFor` - crash reports) | `pkexec find /var/crash -maxdepth 1 -type f ( -name *.crash -o -name *.upload -o -name *.uploaded ) -delete` | Separate `pkexec` prompt |
| Lines 1141–1144 (`requestSystemRestart`) | `systemctl reboot` | Direct `systemctl` (no `pkexec`; relies on logind) |

**Gap:** There is **no** Polkit `.policy` file, **no** restricted privileged helper/adapter, and **no** session/batch authorisation reuse. Installing APT + Snap updates + running post-update cleanup triggers 3 to 8+ separate password prompts.

---

## 3. Duplicated Components Inventory

### 3.1 Scanners & Directory Enumerators (9 separate implementations)
1. `IsolateStorageScanner` (`lib/features/dashboard/data/isolate_storage_scanner.dart`) — spawns isolate, populates `scan_cache` & `scan_snapshots`.
2. `LocalCleanupService` (`lib/features/cleanup/data/local_cleanup_service.dart:449`) — own `listSync` crawler for caches/logs/trash.
3. `LocalDuplicateService` (`lib/features/cleanup/data/local_duplicate_service.dart:221`) — own `listSync` crawler for duplicate candidates.
4. `LocalFileFinderService` (`lib/features/cleanup/data/local_file_finder_service.dart:327`) — own `listSync` crawler (unwired V1).
5. `LocalSmartCleanupService` (`lib/features/storage/data/local_smart_cleanup_service.dart:549,691`) — own `listSync` crawlers alongside `scan_cache` keyset queries.
6. `LocalFileInboxService` (`lib/features/file_inbox/data/local_file_inbox_service.dart:591`) — own `listSync` crawler for watched inbox folders.
7. `LocalMediaIndexService` (`lib/features/media_review/data/local_media_index_service.dart:228,515`) — own `Isolate.spawn` + `listSync` crawler (unwired V1).
8. `LocalDeveloperCacheService` (`lib/features/developer/data/local_developer_cache_service.dart:653,721,829`) — own `listSync` crawlers for build artifacts & global caches.
9. `LocalDeveloperRepoService` (`lib/features/developer/data/local_developer_repo_service.dart:154,312,363,472`) — own `Isolate.spawn` + `listSync` crawlers for `.git` discovery & repo sizing.

### 3.2 Previews
1. `LocalStorageExplorerService.loadPreview` + `ExplorerPreviewPanel`: supports only images (`<= 5 MB` raw read) and text snippets; no PDF, video, or audio.
2. `LocalInboxSwipeReviewService.loadFullPreview` + `InboxFullPreviewDialog` + `InboxMediaPlayerView`: supports photos (`<= 25 MB`), PDF (`pdftotext -l 3`), text, and video/audio via `SwipeMediaPlayer` (`media_kit`).
3. `LocalDocumentOrganizerService` (unwired V1): duplicates `pdftotext` + pure-Dart `BT...ET` PDF text fallback.
4. `LocalDuplicateService.loadThumbnail`: reads raw image bytes up to `25 MB` directly into memory (`file.readAsBytes()`).

### 3.3 Thumbnail Caches
1. `MediaThumbnailGenerator` (`lib/features/media_review/data/media_thumbnail_generator.dart`): disk cache under `$XDG_CACHE_HOME/storage_keeper/media_thumbs/` and `media_previews/` via `ffmpeg`.
2. `LocalFileInboxService.loadPreviewBytes`: uses `MediaThumbnailGenerator` with a raw-file fallback (`<= _maxDirectPhotoFallbackBytes`).
3. `SmartCleanupController._thumbnailCache` (`Map<String, Uint8List?>`): unbounded in-memory map backed by `LocalDuplicateService.loadThumbnail` (no disk thumbnail cache, no downscaling).

### 3.4 File Lists & Grids
1. `SelectableListView<T>` + `FileRow` (`lib/core/widgets/`) — shared widgets, but underused.
2. `StorageExplorerPage` (`lib/features/storage/ui/storage_explorer_page.dart:926`) — custom `ListView.builder` with `_ExplorerRow`.
3. `FileInboxPage` + `FileInboxRow` (`lib/features/file_inbox/ui/`) — custom list/row.
4. `InboxSwipeReviewPage` (`lib/features/file_inbox/ui/inbox_swipe_review_page.dart:864`) — custom `GridView.builder` alongside swipe stack.
5. `CommandPaletteDialog` (`lib/features/fast_navigation/ui/command_palette_dialog.dart:321`) — custom `ListView.builder`.

### 3.5 File Mutators
1. `DefaultSafeTrashService` (`lib/core/services/safe_trash_service.dart`) — central Recovery/trash mutator with `SafeTrashFileSystem` (`rename`, cross-device copy+verify, `delete`).
2. `SafeFileMover` (`lib/core/services/safe_file_mover.dart`) — central move mutator with `pending` -> `applied` `action_log` and `EXDEV` fallback.
3. `LocalFolderTargetService._moveFileSafely` (`lib/features/media_review/data/local_folder_target_service.dart:354`) — duplicated custom rename/`EXDEV` copy logic (unwired V1).
4. `LocalFileManagerIntegrationService` (`lib/core/services/file_manager_integration_service.dart:121,125`) — direct `File.delete()` for Nautilus script/desktop file removal.

### 3.6 Schedulers & Timers
1. `SystemdSchedulerService` (`lib/features/automation/data/systemd_scheduler_service.dart`) — manages per-task `storage-keeper-<task>.{service,timer}` units in `~/.config/systemd/user/` (Labs/CLI).
2. `LocalAutoCareService._syncAutoCareTimer` (`lib/features/auto_care/data/local_auto_care_service.dart:741`) — directly writes `storage-keeper-auto-care.{service,timer}` and runs `Process.run('systemctl', ...)` outside `SystemdSchedulerService`.
3. In-app `Timer.periodic` pollers: `LinuxExternalDriveService` (`lib/features/external_drives/data/linux_external_drive_service.dart:275`) and `UpdatesController` (`lib/features/updates/ui/updates_controller.dart:226`).

---

## 4. Test Coverage Per Service

All `305` tests in `test/` pass (`flutter test -j 2 --no-pub`). Mapping services to test files:

- **Well-covered with dedicated unit/widget tests:**
  - `AppDatabase` & repositories (`local_database_test.dart`, `v2_migration_test.dart`)
  - `DefaultSafeTrashService` (`safe_trash_service_test.dart`, `recovery_service_test.dart`, `safety_audit_v2_test.dart`)
  - `OperationJournalService` & `ResumableBatchMoveRunner` (`operation_journal_and_batch_runner_test.dart`, `safety_audit_v2_test.dart`)
  - `ProtectedLocationChecker` (`protected_location_checker_test.dart`, `safety_audit_v2_test.dart`)
  - `IsolateStorageScanner`, `FileCategorizer`, `DefaultAttentionFeedEngine`, `RecommendationRanker` (`test/features/dashboard/*`)
  - `LocalStorageExplorerService`, `LocalSmartCleanupService`, `LocalStorageTimelineService` (`test/features/storage/*`)
  - `LocalCleanupService`, `LocalDuplicateService`, `LocalFileFinderService` (`test/features/cleanup/*`)
  - `LocalFileInboxService`, `LocalInboxSwipeReviewService` (`test/features/file_inbox/*`)
  - `LocalUpdateService`, `UpdateParsers`, `UpdateCommandValidator`, `UpdateErrorClassifier`, `DeveloperToolchainService` (`test/features/updates/*`)
  - `LocalAutoCareService`, `LocalAutomationService`, `LocalSortingRuleService` (`test/features/auto_care/*`, `test/features/automation/*`)
  - `LocalActivityService`, `LocalFastNavigationService`, `LinuxExternalDriveService`, `LocalSettingsBundleService`, `LocalFileManagerIntegrationService`, `LocalDesktopNotificationService`, `LearnedFilingPreferencesService`, `FeatureFlagService`
  - All `LocalDeveloper*` services (`test/features/developer/*`)
- **Indirectly tested or missing dedicated unit tests:**
  - `DefaultSettingsService` (tested via `local_database_test.dart` / callers; no `settings_service_test.dart`)
  - `SafeFileMover` (tested via `operation_journal_and_batch_runner_test.dart` and `safety_audit_v2_test.dart`; no standalone `safe_file_mover_test.dart`)
  - `MethodChannelSystemTrayService` (no unit test)
  - `HeadlessCliParser` / `HeadlessTaskRunner` (`parseOpenFolder` tested in `file_manager_integration_service_test.dart`; no standalone CLI runner test)
  - `LocalPlacesService` (tested via `places_page_test.dart`; no service-level unit test)
  - Orphaned V1 services (`LocalAudioOrganizerService`, `LocalDocumentOrganizerService`, `LocalDownloadsInboxService`, `LocalSwipeReviewService`) — no dedicated unit tests in `test/features/media_review/`.

---

## 5. Leftover "Storage Keeper" Branding, Paths, IDs, Timers & CLI

Despite `linux/CMakeLists.txt` (`APPLICATION_ID "io.github.omkarkamat.storium"`), `my_application.cc` (`gtk_window_set_title(window, "Storium")`), and `storage_keeper.desktop` (`Name=Storium`), legacy `Storage Keeper` / `storage_keeper` / `storage-keeper` identifiers remain throughout:

- **Dart package & app symbol:** `pubspec.yaml` (`name: storage_keeper`), all `package:storage_keeper/...` imports, `StorageKeeperApp` (`lib/app/app.dart`), `AppSidebar` (`'Storage Keeper'` title in `lib/app/shell/app_sidebar.dart:147`).
- **Database & cache paths:** `AppDataPathResolver` (`storage_keeper/storage_keeper.db`), `MediaThumbnailGenerator` (`$XDG_CACHE_HOME/storage_keeper` / `.storage_keeper_cache`), `LocalDuplicateService` (`/.local/share/storage_keeper/trash_holding` check).
- **Systemd timers:** `SystemdSchedulerService` (`storage-keeper-<task>.{service,timer}`), `LocalAutoCareService` (`storage-keeper-auto-care.{service,timer}`, `Description=Storage Keeper Auto Care`).
- **CLI & Packaging:** `BINARY_NAME "storage_keeper"` (`linux/CMakeLists.txt`), `/opt/storage_keeper/storage_keeper` & `/usr/bin/storage_keeper` (`packaging/deb/build_deb.sh`), `bin/storage_keeper` (`snap/snapcraft.yaml`), `storage_keeper.desktop`, `HeadlessCliParser.usageText()` (`Storage Keeper — Headless Automation Mode`, `storage_keeper --task=<name>`).
- **Desktop integration & IPC:** `MethodChannel('storage_keeper/window_tray')`, `tray_manager.cc` (`"Open Storage Keeper"`, icon/app name `"storage_keeper"` / `"Storage Keeper"`), `LocalDesktopNotificationService` (`'--app-name=Storage Keeper'`), `LocalFileManagerIntegrationService` (`'Open in Storage Keeper'`, `storage-keeper-folder.desktop`), `LocalSettingsBundleService` (`'app': 'storage_keeper'`, `'storage-keeper-settings.json'`), and UI copy in `SettingsPage`, `SettingsController`, `LearnedPreferencesCard`, `ActivityPage`.

---

## 6. Comparison Against `docs/V3_SPEC.md` (Preserve & Consolidate Tables)

### 6.1 Preserve Table (§4) Gaps
- **Attention Feed / Honest disk accounting:** Present; needs Quick Care combined plan (`HOM-04`), deduplicated savings (`HOM-05`), and change-since-last-visit summary (`HOM-06`).
- **Storage Explorer and Timeline:** Present, but lacks shared persistent index across features (`SCN`/`IDX`), interactive treemap (`EXP-01`–`EXP-07`), and file-level snapshot delta attribution (`SNP-03`).
- **Smart Cleanup, duplicates, Best Copy:** Present, but uses separate crawlers and raw-byte thumbnail loading (`LocalDuplicateService.loadThumbnail`), and lacks app-aware state separation (`CLN-02`, `CLN-06`) and synchronised zoom (`DUP-08`).
- **File Inbox, Folder Targets, Swipe Review:** Present, but `Organise` is missing unified swipe/grid/filmstrip workspace (`REV-01`), batch organisation plans (`INB-04`), sidecar grouping (`INB-08`), and Bulk Rename (`REN-01`–`REN-08`).
- **PDF and text previews:** Present in `InboxFullPreviewDialog`, missing in `StorageExplorerPage` (`ExplorerPreviewPanel` lacks PDF/video/audio) — needs Universal Quick Look (`QLK-01`–`QLK-08`).
- **APT/Snap/Flatpak updates & reboot detection:** Present, but lacks app inventory with AppImage & multi-format detection (`APP-01`–`APP-05`) and unified admin session (`APP-08`).
- **Recovery & protected locations:** Present, but Recovery is in Storage instead of Activity (`OPS-05`), and `getActuallyRecoveredBytes` has the 5,000-row cap.
- **Auto Care, sorting rules, scheduler:** Present, but split across `LocalAutoCareService` and Labs `SystemdSchedulerService` / `LocalSortingRuleService`.
- **Ctrl+K search, favourites/Places:** Present, but lacks fuzzy matching (`SRC-03`), structured/natural-language filters (`SRC-04`–`SRC-06`), and offline drive markers (`SRC-08`).
- **External-drive detection:** Present (live polling only); lacks persistent profiles, offline catalogue, and safe-eject (`DRV-01`–`DRV-10`).
- **Project Hibernation:** Present (hibernate + static command hints); lacks full Wake Project restoration manifest and approved execution (`DEV-06`–`DEV-09`).
- **GNOME Files, JSON import/export, CLI, tray, pause/resume, Developer Labs, V1 DB migration:** Present and working.

### 6.2 Consolidate / Remove Table (§5) Gaps
- **Independent scanners → shared index:** 9 separate crawlers still exist; `media_index` and `scan_cache` are separate.
- **Privilege escalation → restricted admin session:** 9+ uncoordinated `pkexec` call sites exist with no Polkit policy or session reuse.
- **Feature-specific safety/execution → shared pipeline:** `SafeTrashService` and `SafeFileMover` exist, but `LocalFolderTargetService` duplicates move logic and `LocalFileManagerIntegrationService` deletes directly.
- **Preview implementations & thumbnail caches → Quick Look & shared cache:** 4 preview paths and 3 thumbnail/cache strategies exist.
- **Duplicate file-list/review implementations → shared workspace:** Explorer, File Inbox, Swipe Grid, and Command Palette each build custom lists/grids.
- **Auto Care & legacy automation → one scheduler:** `LocalAutoCareService` and `SystemdSchedulerService` both write systemd user units independently.
- **Places → favourites in Organise; protection in Settings:** Currently both live together in `PlacesPage`.
- **Recovery → Activity:** Currently inside `StorageExplorerPage`.
- **Obsolete compatibility services → remove:** 7 unwired V1 services in `lib/features/media_review/data/` and `lib/features/cleanup/data/` remain in `lib/`.
- **Remaining Storage Keeper branding → Storium:** Present across package name, DB/cache paths, systemd units, CLI, tray, desktop/metainfo, and UI strings.
