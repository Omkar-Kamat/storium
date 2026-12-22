# Storage Keeper — Version 2 Codebase Audit

**Audit Date:** 2026-12-22  
**Baseline:** `main` (v1.0.0)  
**Scope:** Read-only audit of all V1 features, services, tests, and safety risks against the Version 2 plan.

---

## 1. Current Feature & Service Map

### 1.1 App Shell, Navigation & Core Infrastructure

| Component | Purpose | File Paths |
|---|---|---|
| **App Entry & Headless Dispatch** | Boots Flutter UI or runs `--task=` headless CLI | `lib/main.dart`, `lib/app/app.dart` |
| **Navigation Shell (8 destinations)** | `Dashboard`, `Cleanup`, `Media Review`, `Updates`, `Automation`, `Activity`, `Developer`, `Settings` | `lib/app/shell/app_destination.dart`, `lib/app/shell/app_shell.dart`, `lib/app/shell/app_sidebar.dart` |
| **System Tray** | Native D-Bus `StatusNotifierItem` bridge | `lib/core/services/system_tray_service.dart`, `lib/app/shell/method_channel_system_tray_service.dart`, `linux/runner/my_application.cc` |
| **Local Database (SQLite v2)** | 6 tables (`action_log`, `trash_index`, `rules`, `settings`, `scan_cache`, `media_index`) | `lib/core/database/app_database.dart`, `lib/core/database/app_database_schema.dart`, `lib/core/database/app_data_path_resolver.dart`, `lib/core/database/repositories/*.dart`, `lib/core/database/models/*.dart` |
| **Safe Trash (Holding Area)** | Recoverable delete/restore/purge/undo with `trash_index` + `action_log` | `lib/core/services/safe_trash_service.dart`, `lib/core/services/safe_trash_file_system.dart`, `lib/core/services/safe_trash_models.dart` |
| **Safe File Mover** | Atomic rename + `EXDEV` verified copy/delete + `action_log` undo | `lib/core/services/safe_file_mover.dart` |
| **Settings Service** | Typed key-value persistence over `settings` table | `lib/core/services/settings_service.dart` |
| **Desktop Notifications** | `notify-send` alerts with cooldowns & toggles | `lib/core/services/notification_service.dart` |
| **Theme & Shared Widgets** | Light/dark theme, spacing, `AppCard`, `StatTile`, `PrimaryButton`, `EmptyState`, `AppProgressBar`, `ByteFormatter` | `lib/core/theme/*.dart`, `lib/core/widgets/*.dart`, `lib/core/utils/byte_formatter.dart` |

### 1.2 Feature Modules (`lib/features/`)

| Feature | Sub-Feature / Service | File Paths |
|---|---|---|
| **Dashboard** | Storage scanner isolate, disk space (`df`), category breakdown, low-disk alert | `lib/features/dashboard/domain/{storage_scanner.dart,storage_category.dart,storage_scan_models.dart,file_categorizer.dart}`, `lib/features/dashboard/data/{isolate_storage_scanner.dart,disk_space_provider.dart,scan_snapshot_aggregator.dart}`, `lib/features/dashboard/ui/{dashboard_page.dart,dashboard_controller.dart,category_breakdown_chart.dart,biggest_folders_card.dart,dashboard_actions_row.dart}` |
| **Cleanup** | Safe Junk Cleaner (7 categories: 4 user, 3 admin-deferred) | `lib/features/cleanup/domain/{cleanup_service.dart,cleanup_models.dart}`, `lib/features/cleanup/data/local_cleanup_service.dart`, `lib/features/cleanup/ui/{cleanup_page.dart,cleanup_controller.dart,cleanup_category_card.dart,cleanup_preview_card.dart,cleanup_result_card.dart}` |
| **Cleanup** | Biggest Files & Forgotten Files | `lib/features/cleanup/domain/{file_finder_service.dart,file_finder_models.dart}`, `lib/features/cleanup/data/local_file_finder_service.dart`, `lib/features/cleanup/ui/{file_finder_controller.dart,file_finder_view.dart,file_preview_panel.dart}` |
| **Cleanup** | Exact Duplicates & Similar Photos (`dHash` + RGB) | `lib/features/cleanup/domain/{duplicate_service.dart,duplicate_models.dart}`, `lib/features/cleanup/data/{local_duplicate_service.dart,perceptual_hash.dart}`, `lib/features/cleanup/ui/{duplicate_controller.dart,duplicates_view.dart,duplicate_group_card.dart}` |
| **Media Review** | Media Library Index, Metadata & Thumbnails | `lib/features/media_review/domain/{media_index_service.dart,media_models.dart}`, `lib/features/media_review/data/{local_media_index_service.dart,media_metadata_extractor.dart,media_thumbnail_generator.dart}`, `lib/features/media_review/ui/{media_library_controller.dart,media_review_page.dart,media_grid_tile.dart,media_detail_dialog.dart,media_folders_dialog.dart}` |
| **Media Review** | Swipe Review (`media_kit` playback + Review Tray) | `lib/features/media_review/domain/{swipe_review_service.dart,swipe_review_models.dart}`, `lib/features/media_review/data/local_swipe_review_service.dart`, `lib/features/media_review/ui/{swipe_review_page.dart,swipe_review_controller.dart,swipe_card_view.dart,swipe_media_player.dart,review_tray_panel.dart}` |
| **Media Review** | Drag-and-Drop Folder Targets | `lib/features/media_review/domain/{folder_target_service.dart,folder_target_models.dart}`, `lib/features/media_review/data/local_folder_target_service.dart`, `lib/features/media_review/ui/{folder_targets_panel.dart,folder_targets_controller.dart,name_clash_dialog.dart}` |
| **Media Review** | Smart Sessions (6 presets + folder suggestions) | `lib/features/media_review/domain/{smart_session_service.dart,smart_session_models.dart}`, `lib/features/media_review/data/local_smart_session_service.dart`, `lib/features/media_review/ui/{smart_sessions_controller.dart,session_picker_dialog.dart}` |
| **Media Review** | Audio Organizer | `lib/features/media_review/domain/{audio_organizer_service.dart,audio_organizer_models.dart}`, `lib/features/media_review/data/local_audio_organizer_service.dart`, `lib/features/media_review/ui/{audio_organizer_view.dart,audio_organizer_controller.dart}` |
| **Media Review** | Documents Organizer | `lib/features/media_review/domain/{document_organizer_service.dart,document_models.dart}`, `lib/features/media_review/data/local_document_organizer_service.dart`, `lib/features/media_review/ui/{documents_organizer_view.dart,documents_organizer_controller.dart}` |
| **Media Review** | Downloads Inbox | `lib/features/media_review/domain/{downloads_inbox_service.dart,downloads_inbox_models.dart}`, `lib/features/media_review/data/local_downloads_inbox_service.dart`, `lib/features/media_review/ui/{downloads_inbox_view.dart,downloads_inbox_controller.dart}` |
| **Updates** | APT / Snap / Flatpak Updates, `pkexec` Install, Post-Update Admin Cleanup | `lib/features/updates/domain/{update_service.dart,update_models.dart}`, `lib/features/updates/data/{local_update_service.dart,update_command_runner.dart,update_command_validator.dart,update_error_classifier.dart,update_parsers.dart}`, `lib/features/updates/ui/{updates_page.dart,updates_controller.dart,update_summary_strip.dart,source_status_banner.dart,update_list_tile.dart,update_install_progress_card.dart,restart_needed_banner.dart,post_update_cleanup_card.dart,update_history_dialog.dart}` |
| **Updates** | Developer Toolchains (Flutter, `nvm`, `rustup`, global `npm`) | `lib/features/updates/data/{developer_toolchain_service.dart,developer_toolchain_parsers.dart}` |
| **Automation** | Scheduled Tasks, `systemd --user` & Headless CLI | `lib/features/automation/domain/{automation_service.dart,automation_scheduler_service.dart,automation_models.dart}`, `lib/features/automation/data/{local_automation_service.dart,systemd_scheduler_service.dart,headless_cli_parser.dart,headless_task_runner.dart}`, `lib/features/automation/ui/{automation_page.dart,automation_controller.dart,scheduled_automation_section.dart}` |
| **Automation** | Simple Sorting Rules | `lib/features/automation/domain/{sorting_rule_service.dart,sorting_rule_models.dart}`, `lib/features/automation/data/local_sorting_rule_service.dart`, `lib/features/automation/ui/rule_form_dialog.dart` |
| **Activity** | Action Log Timeline, Undo & Weekly Report Cards | `lib/features/activity/domain/{activity_service.dart,activity_models.dart}`, `lib/features/activity/data/local_activity_service.dart`, `lib/features/activity/ui/{activity_page.dart,activity_controller.dart,weekly_report_card.dart,developer_weekly_report_card.dart}` |
| **Developer** | Repo Discovery & Git Status | `lib/features/developer/domain/{developer_repo_service.dart,developer_models.dart}`, `lib/features/developer/data/{local_developer_repo_service.dart,git_status_parser.dart,project_type_detector.dart}`, `lib/features/developer/ui/{developer_page.dart,developer_controller.dart,repo_card.dart}` |
| **Developer** | Developer Cache & Build Cleaner + Docker Inspector | `lib/features/developer/domain/{developer_cache_service.dart,developer_cache_models.dart}`, `lib/features/developer/data/{local_developer_cache_service.dart,artifact_catalog.dart,docker_inspector.dart}`, `lib/features/developer/ui/{developer_cache_view.dart,developer_cache_controller.dart}` |
| **Developer** | Git Maintenance (Fetch, FF-Pull, Branch Delete, Stashes, `.git` Size) | `lib/features/developer/domain/{git_maintenance_service.dart,git_maintenance_models.dart}`, `lib/features/developer/data/{local_git_maintenance_service.dart,git_maintenance_parser.dart}`, `lib/features/developer/ui/repo_maintenance_dialog.dart` |
| **Developer** | Cross-Project Dependency Manager (Outdated, Audit, Branch Update) | `lib/features/developer/domain/{dependency_manager_service.dart,dependency_models.dart}`, `lib/features/developer/data/{local_dependency_manager_service.dart,dependency_command_runner.dart,dependency_parsers.dart}`, `lib/features/developer/ui/{dependency_manager_view.dart,dependency_manager_controller.dart,dependency_update_result_dialog.dart}` |
| **Settings** | App Preferences & Notification/Tray/Retention Toggles | `lib/features/settings/ui/{settings_page.dart,settings_controller.dart}` |

---

## 2. V2 Disposition Matrix

V2 decisions: **four main destinations**, **File Inbox**, **Best Copy**, **Recovery**, **Auto Care**, **Project Hibernation**, and **advanced Git and dependency tools deferred**.

| V1 Feature / Service | V2 Disposition | Target V2 Area / Rationale |
|---|---|---|
| `AppDestination` (8 tabs) & `AppShell` | **Refactor** | Reduce 8 top-level destinations to **4 main destinations** (e.g., **Home / Auto Care**, **File Inbox**, **Best Copy / Hibernation**, **Recovery** — with Settings accessible from header/footer). |
| `AppDatabase`, `SettingsService`, `SafeTrashService`, `SafeFileMover`, `DesktopNotificationService`, `SystemTrayService` | **Keep as is** (with minor extensions) | Core infrastructure remains the backbone; add feature-flag storage in `SettingsService` and explicit holding-area purge/reclaim reporting in `SafeTrashService`. |
| `IsolateStorageScanner`, `LinuxDiskSpaceProvider`, `DashboardPage` | **Keep / Refactor** | Fold disk overview and low-disk alerts into the primary **Home / Auto Care** destination. |
| `LocalCleanupService` (user junk) + `LocalUpdateService` (APT/Snap/Flatpak) + `LocalAutomationService` + `SystemdSchedulerService` + `HeadlessTaskRunner` | **Merge** | Combine into **Auto Care** (unified system health, safe junk, OS updates, and scheduled maintenance). |
| `LocalDownloadsInboxService`, `LocalDocumentOrganizerService`, `LocalAudioOrganizerService`, `LocalSortingRuleService` | **Merge** | Merge into **File Inbox** (single triage flow for Downloads, documents, audio, and rule-assisted filing). |
| `LocalMediaIndexService`, `LocalSwipeReviewService`, `LocalFolderTargetService`, `LocalSmartSessionService` | **Refactor / Merge** | Integrate media indexing, swipe triage, and folder targets with **File Inbox**; move duplicate/blurry Smart Sessions into **Best Copy**. |
| `LocalDuplicateService`, `PerceptualHasher`, `LocalFileFinderService` (Forgotten/Biggest) | **Refactor** | Evolve `LocalDuplicateService` + `PerceptualHasher` + blurry/quality scoring into **Best Copy** (keep-best recommendation + safe trash of extras). Fold large/old file discovery into **File Inbox** / **Auto Care** filters. |
| `LocalActivityService`, `SafeTrashService.listActive` / `purgeExpired` | **Refactor / Merge** | Elevate into **Recovery** (dedicated destination to browse `trash_index` holding items, restore files, undo `action_log` moves, and explicitly empty/purge holding to actually free disk space). |
| `LocalDeveloperRepoService`, `LocalDeveloperCacheService`, `ArtifactCatalog`, `ProjectTypeDetector` | **Refactor** | Refocus into **Project Hibernation** (detect stale projects, show regenerable build/cache sizes, archive/clean artifacts safely to holding with rebuild instructions). |
| `DeveloperToolchainService` (`UpdateSource.developer`) | **Hide behind a flag** | Keep parser/service intact behind a V2 feature flag (`dev_toolchains_enabled`) so Auto Care stays focused for general users. |
| `DockerInspector` (`LocalDeveloperCacheService.inspectDocker`) | **Hide behind a flag** | Optional advanced cleanup behind `docker_cleanup_enabled`; never auto-run. |
| `LocalGitMaintenanceService` (`RepoMaintenanceDialog`) | **Hide behind a flag / Defer** | Advanced Git housekeeping (branch cleanup, stash inspection, `.git` size) deferred from V2 core; gate behind `advanced_git_tools_enabled`. |
| `LocalDependencyManagerService` (`DependencyManagerView`) | **Hide behind a flag / Defer** | Cross-project dependency updates/audits deferred from V2 core; gate behind `dependency_manager_enabled`. |
| `DeveloperWeeklyReportCard` & `AutomationTaskKind.dev*` | **Hide behind a flag / Retire** | Retire developer-specific scheduled fetch/dependency tasks from default Auto Care; keep behind developer feature flag if needed. |

---

## 3. Test Coverage & Weak Spots

Baseline: `flutter analyze` (0 issues) and `flutter test -j 2` (178 tests passing across `test/`).

### 3.1 Coverage by Service

| Service / Component | Test Files | Coverage Assessment |
|---|---|---|
| `AppDatabase` & Repositories | `test/core/database/local_database_test.dart` | **Good** — CRUD, FKs, `:memory:` DBs. |
| `SafeTrashService` | `test/core/services/safe_trash_service_test.dart`, `test/hardening_edge_cases_test.dart` | **Strong** — `EXDEV`, `ENOSPC`, `EACCES`, clashes, dirs, restore, purge, undo. |
| `SafeFileMover` | `test/hardening_edge_cases_test.dart` (indirectly via `FolderTarget` / `AudioDocsDownloads`) | **Moderate** — needs dedicated unit tests for `EXDEV` byte-mismatch rollback, concurrent destination appearance, and `undoMove` edge cases. |
| `DesktopNotificationService` | `test/core/services/notification_service_test.dart` | **Good** — cooldowns, toggles, mock runner. |
| `SystemTrayService` (`MethodChannelSystemTrayService`) | `test/widget_test.dart` (indirect) | **Weak** — no unit tests for method channel callbacks or GTK D-Bus menu actions. |
| `IsolateStorageScanner` & `FileCategorizer` | `test/features/dashboard/{isolate_storage_scanner_test.dart,file_categorizer_test.dart,dashboard_page_test.dart}` | **Good** — isolate scan + categorizer. |
| `LinuxDiskSpaceProvider` | None | **Weak** — `df -B1 -P` parsing has no unit tests (unlike `UpdateParsers` or `GitStatusParser`). |
| `LocalCleanupService` | `test/features/cleanup/{local_cleanup_service_test.dart,cleanup_page_test.dart}` | **Good** — dry-run, safe categories, undo. |
| `LocalFileFinderService` | `test/features/cleanup/{local_file_finder_service_test.dart,file_finder_controller_test.dart}` | **Good** — sorting, filtering, 20k row controller perf. |
| `LocalDuplicateService` & `PerceptualHasher` | `test/features/cleanup/duplicates_test.dart`, `test/hardening_edge_cases_test.dart` | **Good** — exact + `dHash` + unreadable dirs. |
| `LocalMediaIndexService` | `test/features/media_review/{media_index_service_test.dart,media_review_page_test.dart}` | **Good** — 10k grid, excluded folders, metadata. |
| `LocalSwipeReviewService` & `SwipeReviewController` | `test/features/media_review/{swipe_review_controller_test.dart,swipe_review_page_test.dart}` | **Moderate** — controller/page tested with fakes; `LocalSwipeReviewService.confirmDeleteAll` partial-failure & `media_index` sync lack direct unit tests. |
| `LocalFolderTargetService` | `test/features/media_review/{folder_targets_service_test.dart,folder_targets_ui_test.dart}` | **Good** — clashes, date subfolders, undo. |
| `LocalSmartSessionService` | `test/features/media_review/{smart_session_service_test.dart,smart_sessions_ui_test.dart}` | **Good** — 6 presets, sharpness scoring. |
| `LocalAudioOrganizerService`, `LocalDocumentOrganizerService`, `LocalDownloadsInboxService` | `test/features/media_review/audio_docs_downloads_test.dart` | **Moderate** — single combined test file; limited error-path and PDF/tag edge-case coverage. |
| `LocalUpdateService` & `DeveloperToolchainService` | `test/features/updates/{update_parsers_test.dart,local_update_service_test.dart,update_safety_test.dart,updates_controller_test.dart,updates_page_test.dart,developer_toolchain_test.dart}` | **Strong** — parsers, validators, error classifier, `pkexec` safety. |
| `LocalAutomationService` & `LocalSortingRuleService` | `test/features/automation/{automation_service_test.dart,automation_page_test.dart,sorting_rule_service_test.dart,developer_automation_test.dart}` | **Good** — rule matching, safety gates, headless CLI. |
| `SystemdSchedulerService` | `test/features/automation/automation_service_test.dart` (mocked) | **Weak** — generated `.service`/`.timer` unit file content and `systemctl --user` error handling have minimal direct verification. |
| `LocalActivityService` | `test/features/activity/{local_activity_service_test.dart,developer_weekly_report_test.dart,activity_page_test.dart}` | **Good** — filtering, undo, 7-day reports. |
| `LocalDeveloperRepoService` | `test/features/developer/{git_status_parser_test.dart,local_developer_repo_service_test.dart,developer_page_test.dart}` | **Good** — parser & nested repo size avoidance. |
| `LocalDeveloperCacheService` & `DockerInspector` | `test/features/developer/{docker_inspector_test.dart,local_developer_cache_service_test.dart,developer_cache_view_test.dart}` | **Good** — dirty repo gate, leading-dash guards, retention. |
| `LocalGitMaintenanceService` & `LocalDependencyManagerService` | `test/features/developer/{git_maintenance_parser_test.dart,local_git_maintenance_service_test.dart,git_maintenance_ui_test.dart,dependency_parsers_test.dart,local_dependency_manager_service_test.dart,dependency_manager_ui_test.dart}` | **Good** (deferred in V2). |
| Accessibility & Edge Cases | `test/accessibility_test.dart`, `test/hardening_edge_cases_test.dart` | **Good** — `Alt+1..8`, `2.0x` scale on shell, `ENOSPC`, `chmod 000`. |

---

## 4. Risks: Data Loss & Holding-Area Disk Space Assumptions

### 4.1 Places Where V1 Could Lose Data

1. **Non-recoverable admin & Docker deletions (`LocalUpdateService` / `DockerInspector`):**
   - `pkexec find /var/log ... -delete`, `pkexec find /var/crash ... -delete`, `pkexec apt-get autoremove --purge -y`, `pkexec snap remove`, and `DockerInspector.removeItem` (`docker rm`/`rmi`/`volume rm`) bypass `SafeTrashService` and cannot be undone.
2. **Heuristic artifact deletion in `ArtifactCatalog` / `LocalDeveloperCacheService`:**
   - Cleaning `build/`, `dist/`, `target/`, `.venv/`, or `node_modules/` moves the entire directory to holding. If a user placed non-regenerable assets or custom `.env`/SQLite files inside a matched directory, they are swept up (recoverable for only 7 days by default via `dev_artifact_trash_retention_days`).
3. **Symlink / special-file handling in `SafeFileMover` vs `SafeTrashService`:**
   - `SafeFileMover.moveFile` rejects non-regular files (`stat.type != FileSystemEntityType.file`), which is safe, but `LocalSafeTrashFileSystem.directorySize` uses `followLinks: false` while `copyDirectory` / `deleteDirectory` should be audited for symlink targets when hibernating project folders.
4. **Blocking `Process.runSync` without timeout in Developer services:**
   - `LocalDeveloperRepoService` (`lib/features/developer/data/local_developer_repo_service.dart:433`) and `LocalDeveloperCacheService` (`lib/features/developer/data/local_developer_cache_service.dart:476`) call `Process.runSync` without a wall-clock timeout; a hung or network-mounted `.git` repo can freeze the worker isolate indefinitely.
5. **Cross-index desync on Undo (`media_index` vs `SafeTrashService`):**
   - `LocalSwipeReviewService.confirmDeleteAll` removes entries from `media_index` (`mediaIndexRepository.deleteByPaths`). Restoring those files later via `SafeTrashService.restore` or `ActivityPage` Undo brings the file back on disk, but does not automatically re-insert it into `media_index` until the next media scan.
6. **Non-atomic `SafeFileMover` log failure:**
   - In `SafeFileMover.moveFile` (`lib/core/services/safe_file_mover.dart`), the file is moved on disk before `actionLogRepository.insert`. If the SQLite insert fails, the file has moved without an undo record.

### 4.2 Assumptions That Moving to Holding Frees Disk Space

`SafeTrashService.moveToHolding` moves files to `$XDG_DATA_HOME/storage_keeper/holding` (typically on the same filesystem as `$HOME`). **Moving a file into holding frees 0 bytes of disk space** until `SafeTrashService.purgeExpired` runs (30 days later for user files, 7 days for dev artifacts) or the user explicitly purges it.

V1 misleads the user in **every** consumer of `SafeTrashService`:

| Location | V1 Symbol / UI Text | Problem |
|---|---|---|
| `lib/features/cleanup/domain/cleanup_models.dart` & `lib/features/cleanup/ui/cleanup_result_card.dart` | `recoveredBytes` / `'Space recovered: ...'` | Reports bytes moved to holding as recovered space. |
| `lib/features/cleanup/data/local_file_finder_service.dart` | `recoveredBytes` | Counts `entry.sizeBytes` moved to holding as recovered. |
| `lib/features/cleanup/data/local_duplicate_service.dart` | `recoveredBytes` | Counts `entry.sizeBytes` moved to holding as recovered. |
| `lib/features/media_review/ui/swipe_review_controller.dart` & `swipe_review_page.dart` | `spaceSavedBytes` / `'Space saved: ...'` | Sums staged tray bytes + moved-to-holding bytes as "Space saved". |
| `lib/features/developer/data/local_developer_cache_service.dart` & `developer_cache_view.dart` | `freedBytes` / `'Cleaned N item(s), freed ...'` | Calls holding moves "freed". |
| `lib/features/automation/data/local_automation_service.dart` & `scheduled_automation_section.dart` | `bytesReclaimed` / `totalEstimatedBytesReclaimed` | Mixes holding moves (`safeJunkCleanup`) with actual deletion (`purgeExpiredTrash`). |
| `lib/features/activity/data/local_activity_service.dart`, `weekly_report_card.dart`, `developer_weekly_report_card.dart` | `spaceRecoveredBytes` / `'Space recovered'` | Aggregates `trash` + `dev_artifact_trash` + `purge` as if all freed disk space. |
| **Missing Recovery / Manual Purge UI** | `SafeTrashService.listActive()` | No V1 screen lets users inspect holding size or permanently empty holding when disk space is actually low (e.g., from the Dashboard low-disk alert). |
| **Cross-partition holding `ENOSPC`** | `SafeTrashService.moveToHolding` | If `holding` is on a different mount than the source file, moving a large file requires *extra* temporary space on `holding` before the source is unlinked. |

**V2 Fix:** Distinguish **"Staged in Recovery"** (recoverable, still on disk) from **"Permanently Freed"** (purged from holding), and surface a first-class **Recovery** view with one-click **Empty Recovery** / selective permanent delete (with explicit confirmation).

---

## 5. Suggested Order of Work & Rough Effort

| Order | Work Item | Scope & Key Changes | Rough Effort |
|---|---|---|---|
| **1** | **Prompt 2: V2 Branch, Rules & Feature Flags** | Create `v2` branch, update `GEMINI.md` / project rules for V2, add `FeatureFlagService` backed by `SettingsService` (gating `dev_toolchains`, `docker_cleanup`, `advanced_git_tools`, `dependency_manager`). | **S** (0.5–1 day) |
| **2** | **Shell Refactor (4 Destinations)** | Replace 8 `AppDestination` entries with 4 V2 destinations (**Auto Care**, **File Inbox**, **Best Copy**, **Recovery** + header/modal Settings & Project Hibernation entry). Update `Alt+1..4` shortcuts. | **S** (1 day) |
| **3** | **Recovery Destination & Holding Space Honesty** | Build **Recovery** page over `SafeTrashService.listActive`, `restore`, `purgeExpired`/manual `purgeItems`, and `LocalActivityService` undo. Rename "Space saved/recovered" labels across services/UI to distinguish *In Recovery* vs *Freed on disk*. | **M** (2 days) |
| **4** | **Best Copy (Unified Duplicate & Quality Triage)** | Merge `LocalDuplicateService`, `PerceptualHasher`, and `LocalSmartSessionService` duplicate/blurry detection into **Best Copy** with clear keep-best scoring and Recovery integration. | **M** (2 days) |
| **5** | **File Inbox (Unified Triage)** | Consolidate `LocalDownloadsInboxService`, `LocalDocumentOrganizerService`, `LocalAudioOrganizerService`, `LocalMediaIndexService`, `SwipeReview`, `FolderTargets`, and `LocalSortingRuleService` into **File Inbox**. | **L** (3–4 days) |
| **6** | **Auto Care (Unified System Health & Updates)** | Merge `Dashboard` disk overview, `LocalCleanupService` (safe junk), `LocalUpdateService` (APT/Snap/Flatpak), and `LocalAutomationService` (`systemd --user` + headless CLI) into **Auto Care**. | **M–L** (2–3 days) |
| **7** | **Project Hibernation** | Refactor `LocalDeveloperRepoService` + `LocalDeveloperCacheService` + `ArtifactCatalog` into **Project Hibernation** (add `Process.runSync` timeouts, stale-project hibernation workflow). Gate Git maintenance & Dependency Manager behind feature flags. | **M** (2 days) |
| **8** | **Test & Hardening Pass** | Add missing unit tests (`SafeFileMover` rollback, `LinuxDiskSpaceProvider`, `SystemdSchedulerService`, `LocalSwipeReviewService`, feature flags, Recovery purge), verify `2.0x` DPI & `100k` perf, and update `docs/USER_GUIDE.md`. | **M** (2 days) |

*Total estimated effort: ~13–15 focused working days.*
