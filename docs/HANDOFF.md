# Handoff Log

## Entry 1 — 2026-12-19

- **Status:** Machine is ready for Flutter Linux desktop development (Ubuntu 26.04.1 LTS, Flutter `3.50.3` stable with `enable-linux-desktop: true`, Linux toolchain verified via `flutter doctor -v`, plus Git, curl, unzip, FFmpeg, and SQLite).
- **Environment Report:** See `docs/ENV_REPORT.md`.
- **Next:** Prompt 2 (Git repository).

## Entry 2 — 2026-12-19

- **Status:** Version control initialized on `main` and `develop` branches with Flutter `.gitignore`, `README.md`, `LICENSE` (MIT placeholder), `.github/pull_request_template.md`, and `.github/ISSUE_TEMPLATE/` (`bug_report.md`, `feature_request.md`). Committed as `chore: initial repository setup`.
- **Next:** Prompt 3 (Flutter scaffold).

## Entry 3 — 2026-12-19

- **Status:** Created Linux-only Flutter project `storage_keeper` on `feature/scaffold` and merged into `develop`. Configured strict lint rules in `analysis_options.yaml`, replaced the counter demo with a blank `Storage Keeper` window (`lib/app/app.dart` and `linux/runner/my_application.cc`), and verified `flutter analyze`, `flutter test`, and `flutter run -d linux`.
- **Folder Map:**

```text
lib/
├── main.dart
├── app/
│   └── app.dart
├── core/
│   ├── models/
│   ├── services/
│   └── utils/
└── features/
    ├── automation/
    │   ├── data/
    │   ├── domain/
    │   └── ui/
    ├── cleanup/
    │   ├── data/
    │   ├── domain/
    │   └── ui/
    ├── dashboard/
    │   ├── data/
    │   ├── domain/
    │   └── ui/
    ├── media_review/
    │   ├── data/
    │   ├── domain/
    │   └── ui/
    ├── settings/
    │   ├── data/
    │   ├── domain/
    │   └── ui/
    └── updates/
        ├── data/
        ├── domain/
        └── ui/
```

- **Next:** Prompt 4 (project rules).

## Entry 4 — 2026-12-19

- **Status:** Added permanent agent rules in `.agents/rules/project-rules.md` (with `trigger: always_on`) and mirrored them in `GEMINI.md` at the repository root, covering product summary & safety principles, layered architecture constraints, code style, definition of done, and agent process rules.
- **Next:** Prompt 5 (MCP servers).

## Entry 5 — 2026-12-19

- **Status:** Configured and tested all four project MCP servers in `~/.gemini/config/mcp_config.json` (`dart` via `/home/rythm/flutter/bin/dart mcp-server`, `github` via `@modelcontextprotocol/server-github`, `filesystem` scoped strictly to `/home/rythm/Desktop/storium`, and `context7` at `https://mcp.context7.com/mcp`), added local secret patterns to `.gitignore`, and documented configurations, access scopes, minimum-privilege GitHub PAT instructions, and test results in `docs/MCP_SETUP.md`.
- **Next:** Prompt 6 (workflows and skills).

## Entry 6 — 2026-12-19

- **Status:** Added five reusable workspace workflows in `.agents/workflows/` (`/new-feature`, `/review`, `/test`, `/handoff`, `/release`) and two project skills in `.agents/skills/` (`flutter-desktop-linux`, `safe-file-operations`), verified `flutter analyze` and `flutter test`, and committed as `chore: add workflows and skills`.
- **Next:** Prompt 7 (agent roles).

## Entry 7 — 2026-12-19

- **Status:** Defined five specialized agent roles (`Planner`, `Builder`, `Tester`, `Reviewer`, `Safety Auditor`) in `docs/AGENTS.md` with purpose, allowed actions, prohibitions, and ready-to-paste starter prompts, plus instructions for running `Builder` and `Tester` in parallel in the Agent Manager without file conflicts.
- **Next:** Prompt 8 (continuous integration).

## Entry 8 — 2026-12-19

- **Status:** Built the application shell, calm light/dark design system (`ThemeMode.system` with single accent `#2B6CB0` in `lib/core/theme/app_theme.dart` and `lib/core/theme/app_spacing.dart`), side navigation (`AppSidebar` + `AppDestination` + `AppShell` with `AnimatedSwitcher` fade/slide transitions), six placeholder feature pages (`DashboardPage`, `CleanupPage`, `MediaReviewPage`, `UpdatesPage`, `AutomationPage`, `SettingsPage`), and a `960x640` minimum window size in `linux/runner/my_application.cc`.
- **Reusable Widgets (`lib/core/widgets/`):**
  - `AppCard` (`app_card.dart`)
  - `StatTile` (`stat_tile.dart`)
  - `PrimaryButton` (`primary_button.dart`)
  - `EmptyState` (`empty_state.dart`)
  - `AppProgressBar` (`app_progress_bar.dart`)
- **Next:** Prompt 10 (local database).

## Entry 9 — 2026-12-19

- **Status:** Added local SQLite persistence (`sqlite3` package via pure Dart FFI) on branch `feature/local-database`, storing the database in the user's standard Linux app data directory (`$XDG_DATA_HOME/storage_keeper/storage_keeper.db` or `~/.local/share/storage_keeper/storage_keeper.db` via `AppDataPathResolver`), with `AppDatabase`, typed `SettingsService` (`DefaultSettingsService`), abstract repository interfaces + SQLite implementations for all 5 tables, and unit tests using `:memory:` databases (`flutter analyze` clean, all 13 tests passing).
- **Database Schema (v1, `PRAGMA foreign_keys = ON`):**
  - `action_log`: `id`, `action_type`, `target_path`, `destination_path`, `undo_data`, `status`, `created_at`, `undone_at`
  - `trash_index`: `id`, `original_path`, `holding_path` (unique), `size_bytes`, `deleted_at`, `expires_at`, `restored_at`, `action_log_id` (FK -> `action_log.id`)
  - `rules`: `id`, `name`, `rule_type`, `pattern`, `action`, `destination`, `is_enabled`, `priority`, `created_at`, `updated_at`
  - `settings`: `key` (PK), `value`, `value_type`, `updated_at`
  - `scan_cache`: `path` (PK), `size_bytes`, `modified_at`, `category`, `sha256`, `scanned_at`
- **Next:** Prompt 11 (sandbox data).

## Entry 10 — 2026-12-19

- **Status:** Added deterministic developer sandbox generator [`tool/sandbox.py`](../tool/sandbox.py) and one-step reset script [`tool/reset_sandbox.sh`](../tool/reset_sandbox.sh) targeting `~/StorageKeeperSandbox` (505 files across 2020–2026: 300 PNG images including unique, exact duplicates, resized copies, and blurry images; 20 FFmpeg videos; 30 audio clips; 100 PDFs/documents; 10 old installer stubs; and 45 messy `Downloads/` files). Documented usage in `docs/SANDBOX.md` and added the mandatory rule to `GEMINI.md` and `.agents/rules/project-rules.md` that all manual testing uses `~/StorageKeeperSandbox` only.
- **Next:** Prompt 12 (Safe Trash).

## Entry 11 — 2026-12-19

- **Status:** Built the pure-Dart `SafeTrashService` (`DefaultSafeTrashService`) and `SafeTrashFileSystem` (`LocalSafeTrashFileSystem`) on branch `feature/safe-trash` (`lib/core/services/safe_trash_service.dart`, `lib/core/services/safe_trash_file_system.dart`, `lib/core/services/safe_trash_models.dart`), handling holding-area name clashes, missing files, directories, cross-device `EXDEV` fallback (pre-flight disk space check, `.staging.<n>` copy, byte-for-byte verification, source deletion only after verification), permission errors (`EACCES`/`EPERM`), low disk space (`ENOSPC`), DB rollback, and recoverable undo/restore. Verified with `flutter analyze` (0 issues), `flutter test` (all 35 tests passing), and a **Safety Auditor** pass.
- **Public Interface (`SafeTrashService`):**
  - `Future<String> get holdingDirectoryPath`
  - `Future<int> getRetentionDays()` / `Future<void> setRetentionDays(int days)` (default `30` days via `SettingsService` key `trash_retention_days`)
  - `Future<TrashIndexEntry> moveToHolding(String filePath)`
  - `Future<TrashRestoreResult> restore(TrashIndexEntry item, {String? destinationPath, RestoreDestinationPrompt? onDestinationTaken})`
  - `Future<TrashPurgeResult> purgeExpired({DateTime? asOf})`
  - `Future<TrashUndoResult> undoLast({RestoreDestinationPrompt? onDestinationTaken})`
  - `Future<List<TrashIndexEntry>> listActive()`
- **Phase Status:** Phase 1 is complete.
- **Next:** Prompt 13 (storage dashboard).

## Entry 12 — 2026-12-19

- **Status:** Built the background isolate storage scanner (`IsolateStorageScanner`, `LinuxDiskSpaceProvider`, `ScanSnapshotAggregator`, `FileCategorizer`) and the Dashboard screen (`DashboardController`, `DashboardPage`, `CategoryBreakdownChart`, `BiggestFoldersCard`, `DashboardActionsRow`) on branch `feature/storage-dashboard`, wired to `AppShell`, `StorageKeeperApp`, and `lib/main.dart`. Added `ByteFormatter` and `ScanCacheRepository.getAll()` so cached scan results load instantaneously on reopen and refresh in the background with live progress and cooperative cancellation. Verified with `flutter analyze` (0 issues), `flutter test` (all 39 tests passing), and `flutter build linux --debug`.
- **Next:** Prompt 14 (junk cleaner).

## Entry 13 — 2026-12-19

- **Status:** Built the Cleanup screen (`CleanupPage`, `CleanupController`, `CleanupCategoryCard`, `CleanupPreviewCard`, `CleanupResultCard`) and background-isolate `LocalCleanupService` (`CleanupService`, `CleanupCategory`, `CleanupItem`, `CleanupExecutionResult`, `CleanupUndoResult`) on branch `feature/junk-cleaner`, wired into `AppShell`, `StorageKeeperApp`, and `lib/main.dart`. Scans all seven categories (user caches, thumbnails cache, desktop trash, browser caches, old logs, leftover package downloads, and old crash reports) with plain-language explanations, sizes, an always-visible exact removal preview, a dry-run toggle, Safe Trash integration for home-directory items, `'Handled in the Updates phase'` notices for admin-required system categories, and a post-cleanup result card with space recovered and batch Undo. Verified with `flutter analyze` (0 issues), `flutter test` (all 43 tests passing), and `flutter build linux --debug`.
- **Next:** Prompt 15 (large and old files).

## Entry 14 — 2026-12-19

- **Status:** Added **Biggest Files** and **Forgotten Files** tools to the Cleanup screen (`CleanupPage`, `FileFinderController`, `FileFinderView`, `FilePreviewPanel`, `FileFinderService`, `LocalFileFinderService`, and `file_finder_models.dart`) on branch `feature/large-and-old-files`, wired into `AppShell`, `StorageKeeperApp`, and `lib/main.dart`.
  - **Biggest Files:** Background-isolate file scanner, sortable list (`Size`, `Name`, `Type`, `Folder`, `Modified`, `Last opened`, asc/desc), filters by storage type and folder, inline image/text preview panel, and one-click `Show in folder` (`xdg-open`).
  - **Forgotten Files:** Configurable inactivity period (`30 days`, `90 days`, `6 months`, `1 year`, `2 years`) for files not opened or changed, plus heuristic detection for already-used installers and archives (extracted sibling folder/file, post-modification access, or aged `Downloads` packages).
  - **Performance & Safety:** Fixed-extent virtualized `ListView.builder` (`itemExtent: 64`) and cached controller filtering/sorting verified with 20,000+ rows; explicit confirmation dialog before moving selected files to `SafeTrashService` with post-move `CleanupResultCard` and batch `Undo`.
  - **Verification:** `flutter analyze` (0 issues), `flutter test` (all 49 tests passing), and `flutter build linux --debug` succeeded.
- **Next:** Prompt 16 (duplicates).

## Entry 15 — 2026-12-19

- **Status:** Built two-stage duplicate & similar photo detection (`PerceptualHasher`, `LocalDuplicateService`, `DuplicateService`, `duplicate_models.dart`, `DuplicateController`, `DuplicatesView`, `DuplicateGroupCard`) on branch `feature/duplicates`, wired into `CleanupPage` (`CleanupTab.duplicates`), `AppShell`, `StorageKeeperApp`, and `lib/main.dart`.
  - **Stage 1 (Exact Duplicates):** Groups regular files by exact byte size, filters by a fast 64-bit FNV-1a partial content fingerprint (head/middle/tail 8 KB slices), and confirms byte-for-byte equality with chunked comparison.
  - **Stage 2 (Similar Photos):** Computes a 128-bit bidirectional `dHash` (horizontal 9x8 + vertical 8x9) and 4x4 RGB color signature in a background isolate (pure-Dart PNG decoder with `ffmpeg` fallback for other formats), with an adjustable similarity slider (`75%`–`98%`, default `92%`) that re-clusters cached fingerprints instantaneously without rescanning disk.
  - **Side-by-Side Review & Safety:** Groups copies side by side with thumbnails, resolution, size, folder, and date; auto-suggests which copy to keep (highest quality, best location, oldest date) while letting the user override the keep copy or toggle individual removals; moves removed copies to `SafeTrashService` after explicit confirmation with batch `Undo`.
  - **Sandbox Accuracy (`~/StorageKeeperSandbox`, 505 files / 269 photos, 2.28 s):** Exact duplicates: 41 groups / 49 extra copies (100% precision & recall on `_copy_` PNGs and identical `VID_*.mp4`s). Similar photos: 40/40 (100%) `_resized_` recall across `85%`–`95%`; at `92%` default, 50 groups / 64 extra copies (40/64 precision on synthetic gradient images); at `95%`, 47 groups / 50 extra copies (40/50 precision).
  - **Verification:** `flutter analyze` (0 issues), `flutter test` (all 53 tests passing), and `flutter build linux --debug` succeeded.
- **Phase Status:** Phase 2 is complete.
- **Next:** Prompt 17 (media library).

## Entry 16 — 2026-12-19

- **Status:** Built the media library index (`SqliteMediaIndexRepository` with SQLite schema v2 `media_index` table, `MediaMetadataExtractor`, `MediaThumbnailGenerator`, `LocalMediaIndexService`, `MediaIndexService`, `media_models.dart`) and a virtualized verification grid (`MediaLibraryController`, `MediaReviewPage`, `MediaGridTile`, `MediaDetailDialog`, `MediaFoldersDialog`) on branch `feature/media-library`, wired into `AppShell`, `StorageKeeperApp`, and `lib/main.dart` (no swipe UI yet).
  - **Indexing & Metadata:** Background isolate (`Isolate.spawn`) scans user-selected included folders while strictly skipping never-touch excluded folders (including nested subfolders), extracting date, size, type (`photo`/`video`/`audio`), duration, and dimensions via pure-Dart header parsers + `ffprobe`.
  - **Thumbnails & Video Previews:** Generates and caches image thumbnails, representative video frames, and embedded audio cover art (falling back to a waveform icon when audio has no cover art) under `$XDG_CACHE_HOME/storage_keeper/media_thumbs/`, plus on-demand short video preview clips under `media_previews/`.
  - **10,000-Item Grid Verification:** Virtualized `GridView.builder` with bounded LRU in-memory thumbnail cache (`maxCachedThumbnails = 240`), type filters, search, and sorting verified with 10,000 items.
  - **Verification:** `flutter analyze` (0 issues), `flutter test` (all 59 tests passing), and `flutter build linux --debug` succeeded.
- **Next:** Prompt 18 (swipe review).

## Entry 17 — 2026-12-21

- **Status:** Built the full-screen Tinder-style Swipe Review screen (`SwipeReviewPage`, `SwipeCardView`, `ReviewTrayPanel`, `SwipeReviewController`, `SwipeMediaPlayer` / `MediaKitSwipeMediaPlayer`, `LocalSwipeReviewService`, `SwipeReviewService`, `swipe_review_models.dart`) on branch `feature/swipe-review`, wired into `MediaReviewPage`, `AppShell`, `StorageKeeperApp`, and `lib/main.dart` (with `MediaKit.ensureInitialized()`).
  - **Card Stack & Gestures:** Full-screen card stack with mouse, trackpad, and touch drag (`left` = Delete, `right` = Keep, `down` = Decide later), proportional card tilt, smooth fly-off/spring-back animations, and coloured `DELETE` / `KEEP` / `DECIDE LATER` stamps while dragging.
  - **Media Playback & Preloading:** Added `media_kit`, `media_kit_video`, and `media_kit_libs_linux` so videos autoplay muted with tap-to-unmute and an interactive scrubber, and audio files display a compact player with cover art/waveform fallback, play/pause, mute toggle, and scrubber. Preloads the next 3 cards (plus `precacheImage` for photos) for instant transitions.
  - **Keyboard Shortcuts & Controls:** `ArrowLeft`, `ArrowRight`, `ArrowDown`, and `Z` (one-step undo), plus progress bar, reviewed counter, and running `Space saved` total.
  - **Review Tray & Safe Trash:** Swiping left stages items in the Review Tray (showing thumbnails and staged size) without deleting; clicking `Confirm delete all` moves all staged items to `SafeTrashService` and removes them from `media_index` (`SqliteMediaIndexRepository.deleteByPaths`).
  - **Verification:** `flutter analyze` (0 issues), `flutter test` (all 64 tests passing), and `flutter build linux --debug` verified.
- **Next:** Prompt 19 (drag and drop folders).

## Entry 18 — 2026-12-21

- **Status:** Added drag-and-drop Folder Targets to the Swipe Review screen and Media Library grid (`FolderTargetsPanel`, `FolderTargetsController`, `LocalFolderTargetService`, `FolderTargetService`, `folder_target_models.dart`, `name_clash_dialog.dart`) on branch `feature/drag-drop-folders`, wired into `SwipeReviewPage`, `MediaReviewPage`, `AppShell`, `StorageKeeperApp`, and `lib/main.dart`.
  - **Folder Targets Side Panel:** Large `DragTarget<List<MediaItem>>` drop cards that users can add, rename, reorder (up/down), pin/unpin (pinned targets stay at the top), configure with optional date subfolders (`None`, `Year (YYYY)`, `Year / Month (YYYY/YYYY-MM)`), or remove, persisted via `SettingsService`.
  - **Swipe & Multi-Select Bulk Drag:** Dragging the current photo or video card onto a folder target in `SwipeReviewPage` files the item and immediately loads the next card; `MediaReviewPage` supports multi-select (`Select`, `Select all`, `Clear`, `Swipe selected`) and bulk dragging selected items onto any folder target. Works uniformly for photos, videos, and audio (extensible to documents).
  - **Safe Moves, Edge Cases & Undo:** `LocalFolderTargetService` handles atomic same-drive `rename`, cross-device `EXDEV` moves (pre-flight disk space check, staging copy, byte-for-byte verification, source deletion only after verification), read-only/permission errors (`EACCES`/`EPERM`/`EROFS`) with clear messages, and name clashes (`Keep both (rename)` / `Skip` / bulk `Keep all` / `Skip all`). Every move is logged to SQLite `action_log` (`move_to_folder`), keeps `media_index` in sync, and is undoable — undoing from `SwipeReviewPage` (`Z` / `Undo (Z)`) restores both the file on disk and the card back onto the stack.
  - **Verification:** `flutter analyze` (0 issues), `flutter test` (all 71 tests passing), and `flutter build linux --debug` verified.
- **Next:** Prompt 20 (smart sessions).

## Entry 19 — 2026-12-21

- **Status:** Added ready-made Smart Review Sessions (`SmartSessionKind`, `SmartSessionSummary`, `SmartSessionDeck`, `FolderSuggestion`, `SmartSessionService`, `LocalSmartSessionService`, `SmartSessionsController`, `SessionPickerDialog`) on branch `feature/smart-sessions`, wired into `MediaReviewPage`, `SwipeReviewPage`, `SwipeReviewController`, `AppShell`, `StorageKeeperApp`, and `lib/main.dart`.
  - **Six Ready-Made Sessions:** `Quick 20` (curated ~2-minute high-impact deck), `Screenshots` (filename/folder detection), `Blurry Photos` (background-isolate Laplacian variance sharpness scoring via `PerceptualHasher.computeSharpnessScore`), `Duplicates & Near-Duplicates` (exact byte verification + `PerceptualHasher` clustering), `Largest Videos` (sorted by size descending), and `This Month's New Media`.
  - **Session Picker & Summary Screen:** `SessionPickerDialog` displays item counts, combined sizes, and estimated review times for each preset; `SwipeReviewPage` now finishes with a Session Summary card showing items **Kept**, **Filed**, **Deleted**, and **Space saved** (plus `Confirm delete all` when items remain staged in the Review Tray).
  - **Confirmation-Gated Folder Suggestions:** `LocalSmartSessionService.suggestFolderForItem` proposes destination targets using file type and capture date (`YYYY/YYYY-MM` or configured date mode) and always requires an explicit `Confirm Move` click before moving any file.
  - **Verification:** `flutter analyze` (0 issues), `flutter test` (all 76 tests passing), and `flutter build linux --debug` verified.
- **Next:** Prompt 21 (audio, documents and Downloads inbox).

## Entry 20 — 2026-12-21

- **Status:** Extended sorting to Audio, Documents, Downloads Inbox, and Simple Rules on branch `feature/audio-docs-downloads`, wired into `MediaReviewPage`, `AutomationPage`, `AppShell`, `StorageKeeperApp`, and `lib/main.dart`:
  - **Audio Organizer (`AudioOrganizerView`, `AudioOrganizerController`, `LocalAudioOrganizerService`):** Background-isolate scan extracting tags and stream metadata (`ffprobe` + pure-Dart fallback), grouping by **Artist**, **Album**, **Podcasts**, **Voice Notes**, and **Flagged** (exact duplicates + low-quality `< 128 kbps` / `< 22050 Hz` copies), inline playback via `SwipeMediaPlayer` before deciding, and safe filing/trashing via `SafeFileMover` & `SafeTrashService` with Undo.
  - **Documents Organizer (`DocumentsOrganizerView`, `DocumentsOrganizerController`, `LocalDocumentOrganizerService`):** Background-isolate scan classifying PDFs, Text & Notes, Spreadsheets, Word & Slides, and Data & Config; sorting/filtering by type and age bucket (`Last 30 days` through `2+ years`); split-pane inline preview for PDFs (`pdftotext` + pure-Dart `BT...ET` fallback) and UTF-8 text files; and safe filing/trashing with confirmation & Undo.
  - **Downloads Inbox (`DownloadsInboxView`, `DownloadsInboxController`, `LocalDownloadsInboxService`):** One-by-one triage of new arrivals in Downloads (newest first) with quick **File**, **Keep**, **Delete** (`SafeTrashService`), and **Undo** actions, plus rule-suggested destinations.
  - **Simple Rules (`AutomationPage`, `AutomationController`, `RuleFormDialog`, `LocalSortingRuleService`):** Friendly rule builder (including quick presets like `"Receipts go to Finance"`), persisted in SQLite `rules` via `RulesRepository`, with dry-run folder preview, confirmation-gated batch apply, and Undo.
  - **Verification:** `flutter analyze` (0 issues), `flutter test` (all 84 tests passing), and `flutter build linux --debug` verified.
- **Phase Status:** Phase 3 is complete.
- **Next:** Prompt 22 (update manager, read only).

## Entry 21 — 2026-12-21

- **Status:** Built the read-only Updates screen (`UpdatesPage`, `UpdatesController`, `UpdateSummaryStrip`, `SourceStatusBanner`, `UpdateListTile`, `LocalUpdateService`, `UpdateService`, `UpdateParsers`, `UpdateCommandRunner`, `RebootStatusReader`, and `update_models.dart`) on branch `feature/update-manager-readonly`, wired into `AppShell`, `StorageKeeperApp`, and `lib/main.dart`:
  - **Multi-Source Read-Only Inspection:** Lists pending **System (APT)**, **Snap**, and **Flatpak** updates with display name, current version, new version, download size (`apt-cache show`, `snap refresh --list`, `flatpak remote-ls --updates`), and security flags (`-security` APT suites).
  - **Restart Detection:** Reads `/var/run/reboot-required` and `/var/run/reboot-required.pkgs`, marks kernel/systemd/glibc/dbus/core-snap/snapd updates with a `Restart required` badge, and shows a pending-reboot notice when applicable.
  - **On-Demand & Background Checks:** Hydrates cached snapshots immediately via `SettingsService`, triggers background refreshes when stale or on a periodic timer, supports on-demand `Check for Updates`, and displays the `Last checked` timestamp.
  - **Graceful Missing-Manager Handling & Separated Parsing:** `UpdateCommandRunner` isolates OS process execution from pure-Dart `UpdateParsers`, gracefully reporting `PackageManagerStatus.missing` (`Not installed`) or `PackageManagerStatus.error` per source without failing other sources.
  - **Verification:** `flutter analyze` (0 issues), `flutter test` (all 95 tests passing, including `update_parsers_test.dart`, `local_update_service_test.dart`, and `updates_controller_test.dart`), and `flutter build linux --debug` verified.
- **Next:** Prompt 23 (installing updates).

## Entry 22 — 2026-12-21

- **Status:** Implemented update installation, administrator-authenticated system cleanup, restart handling, and update history on branch `feature/install-updates`, wired into `UpdatesPage`, `UpdatesController`, `LocalUpdateService`, and `lib/main.dart`:
  - **Install Selected or All Updates with Live Progress & Logs:** Added multi-select checkboxes (`UpdateListTile`, `_SelectionBar`), `Install Selected (N)` / `Install All` actions, and `UpdateCommandRunner.runStreaming` (`Process.start`) feeding `UpdateInstallProgressCard` with live progress and scrollable monospace logs.
  - **Standard Ubuntu Authentication (`pkexec`):** Privileged APT and Snap operations invoke `pkexec` so the main Flutter app never runs as root, while Flatpak runs unprivileged with `--noninteractive` and polkit integration.
  - **Error Classification & Retry:** Added `UpdateErrorClassifier` and `UpdateCommandValidator` to classify locked package systems, interrupted downloads, and cancelled `pkexec` prompts (`exitCode == 126`) with clear messages and one-click `Retry`.
  - **Restart-Needed Banner:** Added `RestartNeededBanner` with a `Restart Later` dismissal choice and confirmation-gated `Restart Now` (`systemctl reboot`).
  - **Post-Update & Prompt 14 Admin Cleanup:** Added `PostUpdateCleanupCard` offering `apt-get autoremove --purge -y`, disabled Snap revision removal, `flatpak uninstall --unused`, and the three administrator-only categories deferred in Prompt 14 (`Leftover package downloads`, `Old system logs`, `Old crash reports`) through the same `pkexec` + live log flow.
  - **Update History & Safety Audit:** Persisted `UpdateHistoryEntry` records (viewed via `UpdateHistoryDialog`) and `ActionLogRepository` entries; ran the **Safety Auditor** pass on every executable command (**PASS**).
  - **Verification:** `flutter analyze` (0 issues), `flutter test` (all 106 tests passing, including `update_safety_test.dart` and `updates_page_test.dart`), and `flutter build linux --debug` verified.
- **Phase Status:** Phase 4 is complete.
- **Next:** Prompt 24 (automation).

## Entry 23 — 2026-12-21

- **Status:** Implemented automatic cleanup & update scheduling, headless CLI mode, and low disk space one-click cleaning on branch `feature/automation`, wired into `lib/main.dart`, `AutomationPage`, `AutomationController`, `DashboardPage`, and `DashboardController`:
  - **Headless CLI Mode (`HeadlessCliParser`, `HeadlessTaskRunner`):** Invoking `storage_keeper --task=<name> [--dry-run]` (or `--list-tasks` / `--help`) executes a single named task (`safe-junk-cleanup`, `purge-expired-trash`, `check-updates`, `install-updates`) in pure Dart without booting the Flutter UI and exits with a clear status code.
  - **User-Level Scheduled Jobs (`SystemdSchedulerService`):** Registers and unregisters `~/.config/systemd/user/storage-keeper-*.{service,timer}` units for `Daily`, `Weekly`, and `When idle` (`Nice=19`, `IOSchedulingClass=idle`) cadences via `systemctl --user`.
  - **Automation Screen (`AutomationPage`, `ScheduledAutomationSection`):** Added a `Scheduled Tasks` / `Sorting Rules` switcher with plain-language toggles for all 4 jobs, schedule dropdowns (`Daily`, `Weekly`, `When idle`), a **Dry-Run Preview** card, and a shared **Never Touch Folders** list (`media_excluded_folders`).
  - **Strict Safety Rule:** `LocalAutomationService` strictly restricts automatic cleanup to non-admin safe junk categories outside never-touch folders; personal media and documents are never auto-deleted (only queued for user review), and background update installation only runs non-interactive Flatpak updates while leaving system/Snap updates for user approval.
  - **Low Disk Space Alert (`DashboardPage`, `DashboardController`):** Displays a dismissible low-disk-space alert when free space drops below `10 GiB` or `10%`, offering one-click **Clean Safe Junk Now** via `SafeTrashService` and refreshing the dashboard scan.
  - **Verification:** `flutter analyze` (0 issues), `flutter test` (all 117 tests passing, including `automation_service_test.dart`, `automation_page_test.dart`, and `dashboard_page_test.dart`), and `flutter build linux --debug` verified.
- **Next:** Prompt 25 (notifications, tray and reports).

## Entry 24 — 2026-12-21

- **Status:** Finished the quiet-companion experience on branch `feature/quiet-companion`, wired into `AppShell`, `StorageKeeperApp`, `lib/main.dart`, and the Linux GTK runner:
  - **Desktop Notifications (`DesktopNotificationService`, `LocalDesktopNotificationService`):** Dispatches local `notify-send` alerts for weekly media review reminders (e.g., `'85 new photos, about 3 minutes'`), updates ready, low disk space, and automatic-run summaries (including headless CLI runs via `HeadlessTaskRunner`), with per-type cooldowns and toggle preferences.
  - **System Tray & Start Minimised (`TrayManager`, `SystemTrayService`, `MethodChannelSystemTrayService`, `my_application.cc`):** Added native D-Bus `org.kde.StatusNotifierItem` + `com.canonical.dbusmenu` tray icon with quick actions (`Open Storage Keeper`, `Quick Clean`, `Check for Updates`, `Swipe Review`, `Quit`), close-to-tray support, and `start_minimized` / `--minimized` startup support without adding external packages.
  - **Activity Screen & Weekly Report Card (`ActivityPage`, `ActivityController`, `WeeklyReportCard`, `LocalActivityService`):** Added the `Activity` destination displaying chronological `action_log` entries filterable by date (`All time`, `Today`, `Last 7 days`, `Last 30 days`) and type (`All`, `Cleanup & Trash`, `Sorting & Moves`, `Updates`, `Automation`), safe **Undo** for Safe Trash and file-move actions, and a 7-day **Weekly Report Card** summarizing space recovered, items sorted, and updates installed.
  - **Settings Screen (`SettingsPage`, `SettingsController`):** Added toggles for all four notification types (plus `Test Notification`), `Show system tray icon`, `Start minimised`, and Safe Trash retention days.
  - **Verification:** `flutter analyze` (0 issues), `flutter test` (all 125 tests passing, including `notification_service_test.dart`, `local_activity_service_test.dart`, `activity_page_test.dart`, `settings_page_test.dart`, and `widget_test.dart`), and `flutter build linux --debug` verified.
- **Phase Status:** Phase 5 is complete.
- **Next:** Prompt 26 (repository dashboard).

## Entry 25 — 2026-12-21

- **Status:** Added the read-only **Developer** section (`DeveloperPage`, `DeveloperController`, `RepoCard`, `LocalDeveloperRepoService`, `DeveloperRepoService`, `GitStatusParser`, `ProjectTypeDetector`, and `developer_models.dart`) on branch `feature/developer-repos`, wired into `AppDestination.developer`, `AppShell`, `StorageKeeperApp`, and `lib/main.dart`:
  - **Repository Discovery & Project Detection:** Background-isolate recursive scanner (`Isolate.spawn`) finds all Git repositories (including nested ones) inside user-selected folders, avoids double-counting nested repo sizes, and classifies projects (`Flutter / Dart`, `Node`, `Rust`, `Go`, `Java`, `Python`, `Other`).
  - **Read-Only Local Git Status:** Inspects repositories strictly via local `git` CLI (`status --porcelain=v2 --branch`, `log -1 --format=%ct`, `remote -v`) with `GIT_TERMINAL_PROMPT=0` and zero network calls, showing name, path, branch, remote, last commit date, uncommitted changes, unpushed commits, commits behind remote, total size on disk, and regenerable build/dependency size.
  - **Search, Sort & Filters:** Supports text search, sorting (`Name`, `Total size`, `Regenerable size`, `Last commit`, `Uncommitted changes`), project type dropdown, and quick filter chips (`Has uncommitted work`, `Not touched in 90 days`, `Unpushed commits`, `Behind remote`).
  - **Sandbox Generator Extension:** Extended [`tool/sandbox.py`](../tool/sandbox.py) (`generate_developer_repos`) to create 15 fake Git repositories under `~/StorageKeeperSandbox/Developer` with realistic build/dependency directories, nested repos, local-only bare remotes (ahead/behind/synced), dirty working trees, and stale commits.
  - **Verification:** `flutter analyze` (0 issues), `flutter test` (all 132 tests passing, including `git_status_parser_test.dart`, `local_developer_repo_service_test.dart`, `developer_page_test.dart`, and `widget_test.dart`), `flutter build linux --debug`, and `./tool/reset_sandbox.sh` verified.
- **Next:** Prompt 27 (developer cache cleaner).

## Entry 26 — 2026-12-22

- **Status:** Implemented the **Developer Cache & Build Cleaner** (`DeveloperCacheView`, `DeveloperCacheController`, `LocalDeveloperCacheService`, `DeveloperCacheService`, `ArtifactCatalog`, `DockerInspector`, and `developer_cache_models.dart`) on branch `feature/developer-cache-cleaner`, wired into `DeveloperPage`, `AppShell`, `StorageKeeperApp`, `SettingsController`, `SettingsPage`, and `lib/main.dart`:
  - **Per-Project Regenerable Artifacts:** Scans discovered repositories in a background isolate for dependency folders (`node_modules`, `.venv`, `venv`, `.pub-cache`), build outputs (`build`, `dist`, `target`, `coverage`), and tool caches (`.dart_tool`, `.next`, `.gradle`, `__pycache__`, `.pytest_cache`, etc.), displaying size, last activity, and the exact rebuild command (`flutter pub get`, `npm install`, `cargo build`, etc.).
  - **Strict Safety Rules:** Never touches source files, `.git` folders, or untracked files; dirty or untracked repositories are blocked by default and require explicit user confirmation before cleaning.
  - **Global Caches & Old SDK Versions:** Inspects local package manager caches (`~/.npm`, `~/.cache/yarn`, `~/.local/share/pnpm/store`, `~/.cache/pip`, `~/.cache/uv`, `~/.pub-cache`, `~/.cargo/registry/cache`), toolchain caches (`~/.cache/go-build`, `~/.gradle/caches`, `~/.m2/repository`), and older SDK versions (`~/.nvm/versions/node`, `~/.rustup/toolchains`, `~/.pyenv/versions`, always preserving the newest active version).
  - **Optional Docker Inspection & Preview:** Inspects stopped containers, images, and unused volumes using Docker's own CLI (`docker ps -a`, `docker images`, `docker volume ls`) with an explicit command preview (`docker rm`, `docker rmi`, `docker volume rm`) and confirmation before execution.
  - **Safe Trash with Shorter Dev Retention:** Extended `SafeTrashService` and `SafeTrashFileSystem` to support directory trashing/restoration/purging and a separate `dev_artifact_trash_retention_days` setting (default `7` days, configurable in both `DeveloperCacheView` and `SettingsPage`), plus one-click `Undo`.
  - **Stale Project Cleanup (`Clean projects not touched in N days`):** Added configurable inactivity threshold (`30`/`60`/`90`/`180` days) with a **Dry Run** preview and dirty-repo confirmation gate.
  - **Verification:** `flutter analyze` (0 issues), `flutter test -j 2` (all 139 tests passing, including `safe_trash_service_test.dart`, `docker_inspector_test.dart`, `local_developer_cache_service_test.dart`, and `developer_cache_view_test.dart`), and `flutter build linux --debug` verified.
- **Next:** Prompt 28 (Git housekeeping).

## Entry 27 — 2026-12-22

- **Status:** Added safe Git repository maintenance actions (`GitMaintenanceService`, `LocalGitMaintenanceService`, `GitMaintenanceParser`, `git_maintenance_models.dart`, `RepoMaintenanceDialog`, updated `DeveloperController`, `DeveloperPage`, `RepoCard`, `LocalActivityService`, and `lib/main.dart`) on branch `feature/git-housekeeping`:
  - **One-Click Fetch All:** Fetches all repositories with remotes in sequence, reporting live progress (`AppProgressBar`) and per-repository errors without aborting the batch.
  - **Clean Fast-Forward Pull Only:** Evaluates pull eligibility and runs `git pull --ff-only` only when the working tree is clean, HEAD is attached, a remote is configured, and no unpushed commits block a fast-forward.
  - **Merged & Stale Branch Cleanup with Action-Log Undo:** Lists merged and stale (90+ days) local branches while strictly excluding the checked-out, default, and protected branches (`main`, `master`, `develop`, `trunk`, `production`, `prod`, `staging`, `release/*`, `hotfix/*`). Records the branch's tip commit ID in `action_log` (`git_branch_delete`) before deletion so Undo (both in the Developer UI and `ActivityPage`) recreates the branch at that commit.
  - **Old Stashes & Unpushed-Work Warnings:** Lists stashes highlighting old entries (`30+` days) and displays prominent warnings whenever unpushed commits or uncommitted changes are present before risky actions.
  - **Large History Reporting & Safe Suggestions:** Reports `.git` folder size, pack size, and loose objects; flags unusually large history (`>= 100 MiB`) with copyable safe cleanup commands (`git gc --prune=now`, `git repack`, `git reflog expire`) and a manual-only `git filter-repo --analyze` note without ever rewriting history automatically.
  - **Existing Git Config & Credentials:** Invokes the user's `git` CLI with `GIT_TERMINAL_PROMPT=0` so existing SSH/credential helpers are used and no tokens or passwords are ever stored in the app.
  - **Verification:** `flutter analyze` (0 issues), `flutter test -j 2` (all 147 tests passing, including `git_maintenance_parser_test.dart`, `local_git_maintenance_service_test.dart`, and `git_maintenance_ui_test.dart`), and `flutter build linux --debug` verified.
- **Next:** Prompt 29 (dependency manager).

## Entry 28 — 2026-12-22

- **Status:** Implemented cross-project **Dependency Manager** (`DependencyManagerService`, `LocalDependencyManagerService`, `DependencyCommandRunner`, `DependencyParsers`, `dependency_models.dart`, `DependencyManagerController`, `DependencyManagerView`, `DependencyUpdateResultDialog`) on branch `feature/dependency-manager`, wired into `DeveloperPage` (`Dependencies` tab), `AppShell`, `StorageKeeperApp`, and `lib/main.dart`:
  - **Manifest, Lockfile & Outdated Inspection:** Detects manifests and lockfiles across Flutter/Dart (`pubspec.yaml`, `pubspec.lock`), Node (`package.json`, `package-lock.json`, `yarn.lock`, `pnpm-lock.yaml`), Rust (`Cargo.toml`, `Cargo.lock`), Go (`go.mod`, `go.sum`), Python (`pyproject.toml`, `requirements.txt`, `uv.lock`, `poetry.lock`, `Pipfile.lock`), and Java (`pom.xml`, `build.gradle.kts`, `gradle.lockfile`). Runs each ecosystem's official outdated CLI (`flutter/dart pub outdated --json`, `npm/yarn/pnpm outdated --json`, `cargo outdated --format json`, `go list -m -u -json all`, `pip list --outdated --format=json`, `mvn versions:display-dependency-updates`), displaying `Current`, `Wanted`, and `Latest` versions with `Patch` / `Minor` / `Major` classification.
  - **Security Advisories & Licenses:** Runs ecosystem audit and metadata tools (`npm audit --json`, `npm ls --json --long`, `cargo audit --json`, `cargo metadata`, `govulncheck -json`, `pip-audit --format json`) to show advisories with severity and package licenses.
  - **Cross-Project View & Shared Cache Space:** Aggregates packages used across multiple projects, highlights version mismatches, and calculates shared local cache space (`~/.pub-cache`, `~/.cargo/registry/cache`, `~/go/pkg/mod`).
  - **Safe Branch-Only Dependency Update & One-Click Revert:** Refuses if the working tree is dirty or HEAD is detached, creates a new `chore/update-<pkg>-<version>` branch (never commits to `main`), runs the ecosystem update and project test suite, displays `git diff` and test output in `DependencyUpdateResultDialog`, and provides one-click **Revert Update** logged in `action_log`.
  - **Separated Parsing & Unit Tests:** Isolated process execution (`DependencyCommandRunner`) from pure-Dart parsing (`DependencyParsers`) and unit-tested all parsers with saved sample outputs.
  - **Verification:** `flutter analyze` (0 issues), `flutter test -j 2` (all 159 tests passing, including `dependency_parsers_test.dart`, `local_dependency_manager_service_test.dart`, and `dependency_manager_ui_test.dart`), and `flutter build linux --debug` verified.
- **Next:** Prompt 30 (developer automation).

## Entry 29 — 2026-12-22

- **Status:** Integrated developer tasks into the **Updates** screen, **Automation** screen, **Notifications**, and **Activity Weekly Report** on branch `feature/developer-automation`, wired into `lib/main.dart` and `HeadlessTaskRunner`:
  - **Developer Toolchains in Updates (`DeveloperToolchainParsers`, `DeveloperToolchainService`, `LocalUpdateService`, `UpdateListTile`, `UpdatesPage`, `SourceStatusBanner`):** Added `UpdateSource.developer` (`Dev Toolchains`) covering **Flutter & Dart SDK** (`flutter --version --machine` + `git ls-remote`, updated unprivileged via `flutter upgrade`), **Node.js & version managers** (`nvm` / `fnm`), **Rust toolchain** (`rustup check` / `rustup update`), and **global CLI tools** (`npm outdated -g --json` / `npm install -g`), each displaying release notes and a safe rollback note in `UpdateListTile` plus a `Dev Toolchains` filter chip.
  - **Optional Developer Schedules in Automation (`AutomationTaskKind`, `AutomationSchedule.monthly`, `SystemdSchedulerService`, `LocalAutomationService`, `ScheduledAutomationSection`):** Added `Monthly` cadence (`OnCalendar=monthly`) and three optional developer tasks (`dev-fetch-repos` weekly, `dev-check-dependencies` weekly, `dev-stale-build-suggestion` monthly) obeying the strict safety rule: automation only fetches and reports, never pulls into a dirty tree, never updates dependencies, and never deletes anything from a repository without user review.
  - **Developer Notifications (`DesktopNotificationService`, `NotificationType.developerAlerts`):** Added `notifySecurityAdvisories` (e.g., `'Security advisory found in 2 projects'`) and `notifyUnpushedCommits` (e.g., `'3 repositories have unpushed commits'`).
  - **Developer Weekly Report (`DeveloperWeeklyReport`, `DeveloperWeeklyReportCard`, `LocalActivityService`, `ActivityPage`):** Added a 7-day Developer Weekly Report card showing **Space recovered**, **Repos needing attention**, and **Updates available**.
  - **Verification:** `flutter analyze` (0 issues), `flutter test -j 2` (all 167 tests passing, including `developer_toolchain_test.dart`, `developer_automation_test.dart`, `developer_weekly_report_test.dart`, and `notification_service_test.dart`), and `flutter build linux --debug` verified.
- **Phase Status:** Phase 6 is complete.
- **Next:** Prompt 31 (hardening).

## Entry 30 — 2026-12-22

- **Status:** Completed pre-release audit and hardening across four separate branches merged into `feature/hardening`:
  - **Safety Audit & Fixes (`fix/safety-hardening`):** Traced every delete, move, overwrite, and OS/Git/dependency/Docker command path in [`docs/SAFETY_AUDIT.md`](SAFETY_AUDIT.md). Fixed `LocalDependencyManagerService._safeRestoreBranch` so `git reset --hard HEAD` only runs when `HEAD` is on the update branch; added strict package/version validation in `_buildUpdateCommand` and leading-dash guards in `DockerInspector.removeItem`; added `--` separators to `git branch`, `df`, and `xdg-open`; added process timeouts to Docker, dependency, Git (`GIT_SSH_COMMAND='ssh -o BatchMode=yes'`), and `ffmpeg` runners; and added byte-for-byte + destination-existence checks to `SafeFileMover`'s cross-drive `EXDEV` path.
  - **Edge-Case Tests (`test/edge-case-hardening`):** Added [`test/hardening_edge_cases_test.dart`](../test/hardening_edge_cases_test.dart) covering missing files, branch-reset/flag-injection guards, `ENOSPC` full-disk abort, `chmod 000` unreadable directories, 10,000-file folders, concurrent mid-scan deletions, and unusual filenames (spaces, quotes, Unicode/emoji, newlines, leading `-`).
  - **100,000-File Performance (`fix/performance-100k`):** Benchmarked `~/StorageKeeperSandbox/perf_100k` (100,000 files) and optimized `IsolateStorageScanner` (`statSync` + periodic yields, `3,317 ms -> 1,698 ms`, peak RSS `300.1 MiB -> 212.9 MiB`), `LocalDuplicateService` (unreadable-dir-safe queue + synchronous buffer-reused `statSync`/`openSync`/`readIntoSync`, `17,399 ms -> 10,797 ms` even under 100% size-collision worst case, peak RSS `385.3 MiB -> 276.3 MiB`), and `DuplicateController.undoLastMove` (preserves `_lastRootPath` instead of falling back to `$HOME`).
  - **Accessibility (`fix/accessibility-hardening`):** Fixed dark-theme `error` contrast (`#E53E3E -> #C53030`, >= 4.5:1 WCAG AA with white text), scaled `itemExtent` in `FileFinderView` and `DocumentsOrganizerView` with `MediaQuery.textScalerOf`, added `Alt+1`..`Alt+8` keyboard shortcuts and `FocusTraversalGroup`s in `AppShell`, and added [`test/accessibility_test.dart`](../test/accessibility_test.dart) (contrast, `Alt+1..8`, `2.0x` text scale).
- **Open Risks:**
  - `DockerInspector.removeItem` and `LocalUpdateService` `pkexec` admin cleanup (`/var/log`, `/var/crash`, `apt-get autoremove`) are inherently non-recoverable OS/Docker actions, though both are explicit-confirmation-gated and logged.
  - `LocalDeveloperRepoService._defaultCommandRunner` (`git status`/`log`/`remote`) and `LocalDeveloperCacheService._hasUntrackedFiles` still use `Process.runSync` without a wall-clock timeout; in normal local repos this is instantaneous, but a corrupted/network-mounted `.git` folder could block the isolate.
  - Full-page `2.0x` text-scale overflow testing was verified on the `AppShell` / `DashboardPage` entrypoint; individual secondary tabs (e.g., dense developer tables) should be visually spot-checked on target DPI during packaging QA.
- **Next:** Prompt 32 (packaging).

## Entry 31 — 2026-12-22 (Release v1.0.0)

- **Status:** Prepared **Storium** `v1.0.0` (`storage_keeper` `1.0.0+1`) for release:
  - **App Identity, Icon, Desktop Entry & Metadata:** Updated `linux/CMakeLists.txt` (`APPLICATION_ID` `io.github.omkarkamat.storium`), `linux/runner/my_application.cc` (window title `Storium`, icon name `storage_keeper`), and `pubspec.yaml` (`1.0.0+1` + description). Added `linux/packaging/storium.svg`, generated `48x48`–`512x512` PNG icons via `packaging/generate_icons.py`, and created & validated `linux/packaging/storage_keeper.desktop` (`desktop-file-validate`) and `linux/packaging/io.github.omkarkamat.storium.metainfo.xml` (`appstreamcli validate --no-net`).
  - **`.deb` & Snap Packaging:** Added `packaging/deb/build_deb.sh` (producing `dist/storium_1.0.0_amd64.deb` with `libgtk-3-0t64 | libgtk-3-0`, `libglib2.0-0t64 | libglib2.0-0`, `libmpv2 | libmpv1`, `libgl1`, `libstdc++6`, desktop/icon/AppStream integration, and `postinst`/`postrm` cache hooks) and `snap/snapcraft.yaml` (`core24`, `gnome` extension, strict confinement). Verified `.deb` installation in a clean `ubuntu:24.04` Docker container (`apt-get install /dist/storium_1.0.0_amd64.deb` and `xvfb-run -a storage_keeper --list-tasks`).
  - **Release Docs, Screenshots & GitHub Actions:** Added `CHANGELOG.md` (`1.0.0`), `docs/USER_GUIDE.md`, `README.md` (with install steps and rendered screenshots in `docs/screenshots/{dashboard,cleanup,updates,developer}.png`), and `.github/workflows/release.yml` (triggered on `v*` tags to run `flutter analyze`, `flutter test`, build `.deb`, tarball, and `.snap` via `snapcore/action-build@v1`, generate `SHA256SUMS.txt`, and publish to GitHub Releases).
- **What Was Built (v1.0.0 Summary):**
  - Phases 1–6 + Pre-Release Hardening: Safe Trash + SQLite action log, Storage Dashboard, Safe Junk Cleaner, Biggest & Forgotten Files, Duplicate & Similar Photos, Media Library, Swipe Review + Folder Targets + Smart Sessions, Audio/Documents/Downloads Inbox + Sorting Rules, Unified Updates (APT/Snap/Flatpak/Dev Toolchains) with `pkexec`, Developer Repo Dashboard + Cache Cleaner + Git Housekeeping + Dependency Manager, User `systemd` Automation + Headless CLI + Notifications + D-Bus System Tray + Activity Weekly Reports, and 1.0.0 Linux Packaging.
- **What Was Deferred:**
  - **Local Snap build & VM install test:** `snapcraft`, `lxd`, and `multipass` are not installed on this host, so `snap/snapcraft.yaml` was authored and wired into `.github/workflows/release.yml` (`snapcore/action-build@v1`) rather than built/installed locally.
  - **APT PPA / Snap Store publishing & GPG signing:** Automated GitHub Release attachments (`SHA256SUMS.txt`) are ready; GPG-signed `.deb` apt repository / Snap Store credentials are left for post-1.0 distribution setup.
  - **Open Hardening Risks:** `Process.runSync` wall-clock timeouts in `LocalDeveloperRepoService` and `LocalDeveloperCacheService` (tracked from Entry 30).
- **Suggested Roadmap for v1.1:**
  - Publish signed `.deb` APT repository and Snap Store channel (`latest/stable`) with automated CI credentials.
  - Add wall-clock timeouts to remaining `LocalDeveloperRepoService` / `LocalDeveloperCacheService` `git` invocations.
  - Add Wayland native system tray fallback / `libappindicator` compatibility polish and `2.0x` DPI visual spot-checks on secondary Developer tables.
  - Add exportable CSV/JSON storage & activity reports and custom user-defined Smart Session filters.
- **Next:** Tag `v1.0.0` and push tag to trigger `.github/workflows/release.yml`.

## Entry 32 — 2026-12-22 (Fix Snap `libmpv-dev` Build Dependency)

- **Status:** Added `libmpv-dev` to `build-packages` in `snap/snapcraft.yaml` to fix the `PkgConfig::mpv` CMake failure in `media_kit_video` during the `build-snap` GitHub Actions job.
- **Next:** Merge/push to `main` and re-tag/push `v1.0.0` (or `v1.0.1`) to re-run `.github/workflows/release.yml`.

## Entry 33 — 2026-12-22 (Fix Snap `command: bin/storage_keeper` Path)

- **Status:** Updated `apps.storium.command` in `snap/snapcraft.yaml` from `storage_keeper` to `bin/storage_keeper` to match the `${CRAFT_PART_INSTALL}/bin/` install path during `snap pack`.
- **Next:** Push `main` and `v1.0.0` to re-run `.github/workflows/release.yml`.

---

# V2 Upgrade

## V2 Entry 1 — 2026-12-22 (V2 Codebase Audit)

- **Status:** Completed read-only audit of the V1 (`main`, v1.0.0) codebase against the Version 2 plan in [`docs/V2_AUDIT.md`](V2_AUDIT.md):
  - Mapped every core and feature service across `lib/app/`, `lib/core/`, and `lib/features/*/` with exact file paths.
  - Assigned V2 dispositions (keep, refactor, merge, hide behind a flag, retire) for the 4 main destinations, **File Inbox**, **Best Copy**, **Recovery**, **Auto Care**, **Project Hibernation**, and deferred advanced Git/dependency tools.
  - Documented per-service test coverage (baseline: `flutter analyze` 0 issues, `flutter test -j 2` 178 tests passing) and identified weak spots (`LinuxDiskSpaceProvider`, `MethodChannelSystemTrayService`, `SafeFileMover` rollback unit tests, `SystemdSchedulerService` unit output, `LocalSwipeReviewService` direct unit tests).
  - Highlighted V1 data-loss risks and all places assuming `SafeTrashService.moveToHolding` frees disk space (`recoveredBytes`, `spaceSavedBytes`, `freedBytes`, `bytesReclaimed`, `spaceRecoveredBytes`, and missing Recovery manual purge UI).
  - Proposed an 8-step V2 execution order with rough effort estimates.
- **Next:** Prompt 2 (V2 branch, rules and feature flags).

## V2 Entry 2 — 2026-12-22 (V2 Preparation, Feature Flags & Glossary)

- **Status:** Prepared the repository for the Version 2 upgrade on `release/2.0`:
  - **Git Tag & Long-Lived Branch:** Tagged `develop` (`be91320`) as `v1.0-final` and created long-lived branch `release/2.0` from `main` (`31928e1`, which carries `v1.0.0` and `docs/V2_AUDIT.md`). All V2 feature branches start from `release/2.0`.
  - **Feature-Flag Service (`lib/core/services/feature_flag_service.dart`):** Added `FeatureFlagService` / `DefaultFeatureFlagService` and `V2FeatureFlag` (`newHome`, `newStorage`, `fileInbox`, `recovery`, `autoCare`, `hibernation`, `labs`) backed by `SettingsService` (all defaulting to `false` so V1 and V2 screens can coexist during migration), with unit tests in `test/core/services/feature_flag_service_test.dart`.
  - **V2 Principles (`GEMINI.md` & `.agents/rules/project-rules.md`):** Added the V2 product & design principles (fewer screens, recommendations over tools, plain language, local only, safe by default, nothing deleted without approval) and documented `release/2.0` as the base branch for V2 feature branches.
  - **Plain-Language Glossary (`docs/GLOSSARY.md`):** Added plain wording rules and V1-to-V2 terminology mappings (e.g., *Similar photos* instead of *perceptual hash match*, *Clean unused build files* instead of *purge obsolete artifacts*, *Recovery* vs *Freed on disk*).
  - **Verification:** `flutter analyze` (0 issues) and `flutter test -j 2` (181 tests passing).
- **Next:** Prompt 3 (database migration).

## V2 Entry 3 — 2026-12-22 (V2 Database Migration & Recovery)

- **Status:** Extended the local SQLite database to schema version `3` (`AppDatabaseSchema`, `AppDatabase`, `DatabaseBackupManager`, `DatabaseMigrationException`) on branch `feature/v2-database-migration`, preserving all V1 (`v1` and `v2`) records without data loss:
  - **Versioned Migrations & Pre-Migration Backup:** `AppDatabase.openAtPath` checkpoints WAL and creates a versioned pre-migration backup (`<dbPath>.v<fromVersion>.<timestamp>.bak`) before running transactional `v0 -> v1 -> v2 -> v3` migrations.
  - **Migration Error Screen & Restore (`DatabaseMigrationErrorApp`, `DatabaseMigrationErrorScreen`):** Wired into `lib/main.dart` so any startup migration failure presents a plain-language recovery screen with one-click **Restore Backup**, **Try Again**, and expandable technical details.
  - **New V2 Schema Tables (v3) & Repositories (`lib/core/database/models/`, `lib/core/database/repositories/`):**
    - `recommendations`: `id`, `type`, `title`, `description`, `target_path`, `size_bytes`, `priority`, `status`, `snoozed_until`, `created_at`, `updated_at` (`SqliteRecommendationsRepository`)
    - `ignored_items`: `id`, `path`, `item_type`, `reason`, `ignored_at` (`SqliteIgnoredItemsRepository`)
    - `scan_snapshots`: `id`, `folder_path`, `snapshot_date`, `total_bytes`, `file_count`, `category_breakdown_json`, `created_at` (`SqliteScanSnapshotsRepository`, lightweight daily folder totals only)
    - `inbox_items`: `id`, `path` (unique), `source`, `name`, `media_type`, `size_bytes`, `modified_at`, `detected_at`, `review_status`, `reviewed_at`, `review_action`, `suggested_destination` (`SqliteInboxItemsRepository`)
    - `reviewed_markers`: `path` (PK), `marker_type`, `decision`, `reviewed_at` (`SqliteReviewedMarkersRepository`)
    - `filing_preferences`: `id`, `pattern`, `pattern_type`, `destination_path`, `usage_count`, `last_used_at`, `created_at` (`SqliteFilingPreferencesRepository`)
    - `protected_locations`: `path` (PK), `label`, `reason`, `is_system_default`, `created_at` (`SqliteProtectedLocationsRepository`)
    - `favourite_folders`: `path` (PK), `label`, `sort_order`, `date_subfolder_mode`, `created_at` (`SqliteFavouriteFoldersRepository`)
    - `auto_care_settings`: `key` (PK), `is_enabled`, `schedule`, `config_json`, `last_run_at`, `updated_at` (`SqliteAutoCareSettingsRepository`)
  - **Tests & Verification:** Added `test/core/database/v2_migration_test.dart` (verifying `v1 -> v3` and `v2 -> v3` sample database migrations with zero record loss, pre-migration backup creation, rollback & restore on simulated failure, and CRUD for all 9 V2 repositories) and `test/app/database_migration_error_screen_test.dart`. Verified `flutter analyze` (0 issues) and `flutter test -j 2` (192 tests passing).
- **Next:** Prompt 4 (navigation).

## V2 Entry 4 — 2026-12-22 (V2 Navigation Shell)

- **Status:** Replaced the V1 navigation with the V2 navigation structure behind `V2FeatureFlag.newNavigation` (`v2_flag_new_navigation`, defaulting to `false` so V1 remains intact) on branch `feature/v2-navigation`:
  - **V2 Sidebar & Destinations (`V2Destination`, `V2Sidebar`, `AppShell`):** Primary destinations (`Home`, `Storage`, `Organise`, `Maintain`) in the main list and footer destinations (`Activity`, `Settings`) pinned at the bottom, plus a hidden `Labs` area (`LabsPage`) reachable from `Settings` (`Open Labs`), `Alt+Shift+L`, or pinned to the footer when `V2FeatureFlag.labs` is enabled.
  - **Keyboard Shortcuts & Last Visited Destination:** Added `Alt+1..6` (plus `Alt+7` when `Labs` is pinned and `Alt+Shift+L` anytime) with `Focus(autofocus: true)` in `AppShell`, and persisted/restored the last visited V2 destination via `SettingsService` (`v2_last_destination`), falling back to `Home` if `Labs` is hidden.
  - **Old Screen to New Destination Mapping:**

| Old V1 Screen | V2 Destination / Area | Temporary Target / Notes |
| --- | --- | --- |
| `Dashboard` (`DashboardPage`) | **Home** (Primary) | Points to `DashboardPage` |
| `Cleanup` (`CleanupPage`) | **Storage** (Primary) | Points to `CleanupPage` |
| `Media Review` (`MediaReviewPage`) | **Organise** (Primary) | Points to `MediaReviewPage` |
| `Updates` (`UpdatesPage`) | **Maintain** (Primary) | Points to `UpdatesPage` |
| `Activity` (`ActivityPage`) | **Activity** (Footer) | Points to `ActivityPage` |
| `Settings` (`SettingsPage`) | **Settings** (Footer) | Points to `SettingsPage` (with `Open Labs` entry) |
| `Automation` (`AutomationPage`) | **Labs** (Hidden) | Hosted inside `LabsPage` (`Automation` tab) during transition |
| `Developer` (`DeveloperPage`) | **Labs** (Hidden) | Hosted inside `LabsPage` (`Developer` tab) during transition |

  - **Verification:** `flutter analyze` (0 issues), `flutter test -j 2` (all 199 tests passing, including `test/app/shell/v2_navigation_test.dart`), and `flutter build linux --debug` verified.
- **Next:** Prompt 5 (design refresh).

## V2 Entry 5 — 2026-12-22 (V2 Design System Refresh)

- **Status:** Refreshed the design system, shared desktop widgets, and plain-language UI copy on branch `feature/v2-design-refresh`:
  - **Calm Native Desktop Theme & Tokens (`lib/core/theme/app_theme.dart`, `lib/core/theme/app_spacing.dart`):** Neutral light (`#F6F7F9`) and dark (`#12151A`) surfaces, single calm accent (`#2B6CB0`), muted error/warning tones (`#B03A3A` meeting WCAG AA contrast), tighter desktop radii (`10`/`8`) and row heights (`48`), subtle `160ms` `easeOutCubic` motion tokens, compact typography scale (`headlineMedium` 20px), and native-styled dialog, popup menu, snackbar, checkbox, input, tooltip, and scrollbar themes.
  - **Shared Desktop Widgets (`lib/core/widgets/`):** Updated `AppCard`, `EmptyState`, and `V2Sidebar`/`_SidebarItem` for compact desktop proportions, and added `RecommendationCard`, `StatRow` (`StatRowItem`), `FileRow`, `SelectableListView`, `AppConfirmDialog` (`showAppConfirmDialog`), `showAppToast` (with Undo), and `AppContextMenuRegion` (`showAppContextMenu`, `AppContextMenuItem`) exported via `widgets.dart`.
  - **Plain-Language Glossary & Zero Gamification:** Rewrote visible UI copy across Dashboard, Cleanup, Duplicates, Media Review, Activity, and Automation to use `docs/GLOSSARY.md` terms (*Recovery*, *Moved to Recovery (still on disk)*, *Preview only (no changes)*, *Similar photos*, *Clean unused build files*), removed `"disk health"` wording and bright red summary chips, and confirmed zero streaks/rewards/health scores.
  - **Verification & Previews:** Added `test/core/widgets/v2_widgets_test.dart` and `test/core/widgets/design_refresh_preview_test.dart` (rendering light & dark theme previews in `test/core/widgets/goldens/v2_design_{light,dark}.png`); verified `flutter analyze` (0 issues), `flutter test -j 2` (all 204 tests passing), and `flutter build linux --debug`.
- **Phase Status:** Phase A is complete.
- **Next:** Prompt 6 (recommendation engine).

## V2 Entry 6 — 2026-12-22 (Attention Feed Recommendation Engine)

- **Status:** Built the offline, pure-Dart recommendation engine behind the Attention Feed (no UI yet) on branch `feature/v2-recommendation-engine`:
  - **Domain Contracts & Models (`lib/features/dashboard/domain/recommendation_models.dart`, `recommendation_provider.dart`, `attention_feed_engine.dart`):** Defined `RecommendationProvider` (`source`, `getRecommendations`), `AttentionFeedEngine` (`refresh`, `getActiveFeed`, `decide`), `RecommendationCandidate`, `RecommendationItem`, `RecommendationAction`, `RecommendationUrgency`, `RecommendationStatus`, and `RecommendationDecision` (`review`, `remindLater`, `ignore`).
  - **Deterministic Offline Ranking (`lib/features/dashboard/data/recommendation_ranker.dart`):** `RecommendationRanker` scores and sorts candidates deterministically using urgency (`critical > high > medium > low`) combined with bounded logarithmic size and item-count benefit and deterministic tie-breaking, without any AI model or network calls.
  - **Persistent Decisions (`lib/features/dashboard/data/default_attention_feed_engine.dart`):** `DefaultAttentionFeedEngine` persists state in `RecommendationsRepository` and `IgnoredItemsRepository`, isolates provider failures, wakes snoozed (`remindLater`) recommendations once `now >= snoozedUntil`, keeps ignored recommendations hidden across refreshes and restarts unless their `materialSignature` changes, and cleans up resolved stale items.
  - **Feature Providers (`lib/features/dashboard/data/providers/`):** Added concrete providers for all five feature areas: `CleanupRecommendationProvider`, `DuplicatesRecommendationProvider`, `DownloadsRecommendationProvider`, `UpdatesRecommendationProvider`, and `ProjectsRecommendationProvider`.
  - **Verification:** Added `test/features/dashboard/recommendation_ranker_test.dart`, `test/features/dashboard/attention_feed_engine_test.dart`, and `test/features/dashboard/feature_recommendation_providers_test.dart`; verified `flutter analyze` (0 issues) and `flutter test -j 2` (all 219 tests passing).
- **Next:** Prompt 7 (Home screen).

## V2 Entry 7 — 2026-12-22 (V2 Home Screen & Attention Feed)

- **Status:** Built the new V2 Home screen (`HomePage`, `HomeController`) on branch `feature/v2-home-screen`, wired behind `V2FeatureFlag.newHome` in `AppShell`, `StorageKeeperApp`, and `lib/main.dart`:
  - **Calm Overview & Summary Strip (`HomeController`, `HomePage`, `StatRow`):** Displays a time-appropriate calm greeting (`Good morning` / `Good afternoon` / `Good evening`), **Available storage**, **Potential savings**, and **Updates** status, plus a fixed-size header slot that refreshes in the background without clearing cards or making the screen jump.
  - **Attention Feed (`RecommendationCard`, `DefaultAttentionFeedEngine`):** Renders up to 4 ranked recommendation cards from the five offline providers (`CleanupRecommendationProvider`, `DuplicatesRecommendationProvider`, `DownloadsRecommendationProvider`, `UpdatesRecommendationProvider`, `ProjectsRecommendationProvider`), each supporting **Review**, **Remind me later**, and **Ignore**.
  - **Friendly Empty State & Quiet Footer:** Shows `EmptyState` (`Nothing needs your attention`) when the feed is clear, and a quiet footer line (`Auto Care is active · Personal files are protected` / `Auto Care is paused · Personal files are protected`).
  - **V1 Feature Connections (`AppShell._openRecommendation`):** Connects `Review` actions to existing V1 screens and sub-tabs (`Storage` / `CleanupTab.duplicates`, `Organise` / `MediaReviewSection.downloadsInbox`, `Maintain` / security filter, and `Labs`).
  - **Verification:** Added `test/features/dashboard/home_controller_test.dart` and `test/features/dashboard/home_page_test.dart`; verified `flutter analyze` (0 issues), `flutter test -j 2` (all 227 tests passing), and `flutter build linux --debug`.
- **Phase Status:** Phase B is complete.
- **Next:** Prompt 8 (incremental scanning).

## V2 Entry 8 — 2026-12-22 (Incremental Scanner, Folder Watching & Snapshots)

- **Status:** Upgraded the background storage scanner (`IsolateStorageScanner`, `LocalFolderWatcher`, `ProtectedLocationFilter`, `ScanCheckpoint`, `StreamingSnapshotAccumulator`, `DashboardController`) on branch `feature/v2-incremental-scanner`, wired to `SqliteScanSnapshotsRepository` and `SqliteProtectedLocationsRepository` in `lib/main.dart`:
  - **Incremental Scanning & Folder Watching:** Scans only changed/new/deleted files using cached file modification timestamps + sizes and `LocalFolderWatcher` (`inotify` per-directory watch tracking dirty directories with automatic overflow fallback to an mtime walk), plus a `forceFullRescan` option on `StorageScanner.startScan`.
  - **Pause, Resume, Cancel & Mid-Scan Survival:** Added `pause()`, `resume()`, `isPaused`, and `cancel()` on `StorageScanSession` and `DashboardController`, and persisted streaming `ScanCheckpoint` state (`dashboard_scan_checkpoint`) + SQLite batches so interrupted scans resume from where they left off after app restart.
  - **Lightweight Daily Snapshots:** `StreamingSnapshotAccumulator` computes category and top-level folder totals in O(categories + top-level folders) memory and persists lightweight daily rows to `scan_snapshots` (`ScanSnapshotsRepository`) without ever storing file copies.
  - **Low Memory & Protected Locations:** Streams worker results in 1,000-record batches, aggregates/loads `scan_cache` in 5,000-row pages (`SqliteScanCacheRepository.getPage`, `deleteByPaths`, `deleteByPrefix`), and skips default Linux system paths (`/proc`, `/sys`, `/dev`, `/run`, `/snap`, `/boot`, `/lost+found`) plus user-configured `ProtectedLocationsRepository` entries.
  - **100,000-File Sandbox & Suite Verification:** Tested against `~/StorageKeeperSandbox` at 100,000 files (`full=2063ms`, `watchZero=307ms`, `mtimeInc=1404ms` with 10 changed files, `maxRssFull=179.0MB`, `maxRssInc=208.3MB`, `10` lightweight snapshot rows saved; sandbox reset cleanly afterwards). Verified `flutter analyze` (0 issues) and `flutter test -j 2` (all 232 tests passing).
- **Next:** Prompt 9 (Storage Explorer).

## V2 Entry 9 — 2026-12-22 (Unified Storage Explorer)

- **Status:** Built the unified V2 Storage destination (`StorageExplorerPage`, `StorageExplorerController`, `StorageCategoryOverviewBar`, `ExplorerPreviewPanel`, `QuickLookDialog`, `LocalStorageExplorerService`, `StorageExplorerService`, and `storage_explorer_models.dart`) on branch `feature/v2-storage-explorer`, wired behind `V2FeatureFlag.newStorage` in `AppShell`, `StorageKeeperApp`, and `lib/main.dart`:
  - **Visual Category Overview & Drill-Down:** Interactive proportional stacked bar (`StorageCategoryOverviewBar`) and clickable category filter chips showing usage across `StorageCategory` values, with smooth drill-down from drive root -> folder -> file and clickable breadcrumb navigation.
  - **Search, Sort & Fast Virtualization:** Subtree search (`searchQuery`), sorting by `Size`, `Age`, `Type`, and `Name` (ascending/descending), and an in-memory parent/ancestor folder index built from paginated `scan_cache` queries (`5,000`-row pages) paired with a fixed-extent virtualized `ListView.builder`, verified with 20,000+ UI rows and 25,000 service rows.
  - **Inline Preview & Space Quick Look:** Side inspector (`ExplorerPreviewPanel`) for selected files (image bytes up to 5 MiB and UTF-8 text snippets up to 16 KiB) plus a `Space`-key modal `QuickLookDialog` (`Escape` / `Space` to close).
  - **Right-Click Context Actions (`AppContextMenuRegion`):** `Show in folder` (`xdg-open --`), `Add to protected locations` / `Remove from protected locations` (persisted via `ProtectedLocationsRepository` and blocking `Move to Recovery`), and confirmation-gated `Move to Recovery` via `SafeTrashService` with `Undo` toast.
  - **Verification:** Added `test/features/storage/local_storage_explorer_service_test.dart` and `test/features/storage/storage_explorer_page_test.dart`; verified `flutter analyze` (0 issues), `flutter test -j 2` (all 242 tests passing), and `flutter build linux --debug`.
- **Next:** Prompt 10 (Storage Timeline).

## V2 Entry 10 — 2026-12-22 (Storage Timeline — "Where did my free space go?")

- **Status:** Built the Storage Timeline view (`StorageTimelineView`, `StorageTimelineController`, `LocalStorageTimelineService`, `StorageTimelineService`, and `storage_timeline_models.dart`) on branch `feature/v2-storage-timeline`, integrated into `StorageExplorerPage` (`Where space went` mode) and wired through `AppShell`, `StorageKeeperApp`, and `lib/main.dart`:
  - **7, 30 & 90-Day Snapshot Comparisons:** Extended `ScanSnapshotsRepository` (`getDistinctDates`, `getInDateRange`) so `LocalStorageTimelineService` compares saved daily snapshots in `scan_snapshots` across 7, 30, and 90 days (handling partial windows clearly when fewer days are recorded), showing net growth or shrinkage and a daily total trend chart.
  - **Category & Folder Breakdowns Linked to Explorer:** Breaks down net change by `StorageCategory` and by top-level folder with friendly group labels (*Development projects*, *Videos*, *Downloads*, *Photos & images*, *Audio & music*, *Documents*, *Other files*); clicking any folder contributor switches to Explorer navigated directly to that folder (`StorageExplorerController.navigateTo`), and clicking a category filters Explorer to that category.
  - **Friendly Insufficient-History Handling & Auto-Recording:** When fewer than two snapshot dates exist (`none` or `singleSnapshot`), displays a plain-language empty state (`Not enough history yet` / `Recording started`) and automatically starts recording the first baseline snapshot via `dashboardController.startScan`.
  - **Verification:** Added `test/features/storage/local_storage_timeline_service_test.dart` and `test/features/storage/storage_timeline_view_test.dart`; verified `flutter analyze` (0 issues), `flutter test -j 2` (all 247 tests passing), and `flutter build linux --debug`.
- **Next:** Prompt 11 (Smart Cleanup).

## V2 Entry 11 — 2026-12-22 (Smart Cleanup in Storage)

- **Status:** Replaced the separate cleanup, large files, old files, and duplicates tools with one unified **Smart Cleanup** view (`SmartCleanupView`, `SmartCleanupController`, `LocalSmartCleanupService`, `SmartCleanupService`, and `smart_cleanup_models.dart`) inside `StorageExplorerPage` (`StorageViewMode.smartCleanup`) on branch `feature/v2-smart-cleanup`, wired into `AppShell`, `StorageKeeperApp`, and `lib/main.dart`:
  - **Three Safety Groups (`SmartCleanupGroup`):**
    - **Regenerable:** Verified user caches (`CleanupService`) and project build outputs (`ArtifactCatalog`), with a one-click **Preview & Clean** flow that shows exact items/sizes before moving to `SafeTrashService` and offering Undo.
    - **Needs review:** Exact duplicates and similar photos (`DuplicateService`), old downloads, and large files requiring explicit user approval before moving to Recovery.
    - **Protected:** Source code files, `.git` metadata, user-configured `ProtectedLocationsRepository` folders, and system paths (`ProtectedLocationFilter`), excluded by default and non-selectable.
  - **Inline Filters & Honest Last-Opened Handling:** Turned `Caches & build output`, `Large files`, `Old files`, `Duplicates`, and `Protected` into inline `FilterChip` filters with search and sorting (`Size`, `Last opened`, `Name`). Uses `FileStat.accessed` where reliably distinct from `modified`, never treats a recently opened file as unused solely because its modified date is old, and displays an explicit **`Unsure when last opened`** badge and note when `atime` is uncertain (`relatime` / cache-only).
  - **Recommendation Engine Integration (`SmartCleanupRecommendationProvider`):** Feeds `Regenerable` and `Needs review` groups into `DefaultAttentionFeedEngine` with deep links (`AppShell._openRecommendation`) directly to `StorageViewMode.smartCleanup` and the corresponding group/filter, while never recommending `Protected` items.
  - **Verification:** Added `test/features/storage/local_smart_cleanup_service_test.dart`, `test/features/dashboard/smart_cleanup_recommendation_provider_test.dart`, and `test/features/storage/smart_cleanup_view_test.dart`; verified `flutter analyze` (0 issues), `flutter test -j 2` (all 250 tests passing), and `flutter build linux --debug`.
- **Next:** Prompt 12 (Recovery).

## V2 Entry 12 — 2026-12-22 (Recovery Center & Honest Space Accounting)

- **Status:** Upgraded V1 Safe Trash into **Recovery** and fixed disk-space accounting across the app on branch `feature/v2-recovery`, wired into `StorageExplorerPage` (`StorageViewMode.recovery` behind `V2FeatureFlag.recovery`), `HomeController`/`HomePage`, `AppShell`, `StorageKeeperApp`, `LocalActivityService`/`WeeklyReportCard`, and `lib/main.dart`:
  - **Three Separate Space Numbers Everywhere (`RecoverySpaceSummary`):** Clearly separates **Could be recovered** (`potentialSavingsBytes`), **Held in Recovery** (`heldInRecoveryBytes`, still occupying disk space), and **Actually freed** (`actuallyRecoveredBytes`, permanently cleared on disk) across `RecoveryView`, `StorageExplorerPage`, `HomePage`, and `WeeklyReportCard`. Fixed `LocalActivityService.getWeeklyReport` so `trash` and `automation_safe-junk-cleanup` moves never count as freed disk space until permanently cleared (`purge`, `automation_purge-expired-trash`, `docker_clean`, `post_update_cleanup`).
  - **Standard Linux Trash + Own Index & Log (`DefaultSafeTrashService`, `AppDataPathResolver.resolveUserTrashDirectory`):** Stores trashed items in `$XDG_DATA_HOME/Trash/files` (or `~/.local/share/Trash/files`) with FreeDesktop `.trashinfo` metadata (`Path=` percent-encoded + `DeletionDate=`) while keeping `trash_index` and `action_log` as our authoritative restore index and history, cleaning up `.trashinfo` on restore or purge.
  - **V1 Holding-Area Migration (`migrateV1HoldingItems`):** Automatically and idempotently migrates active V1 `<appDataDir>/holding` items into standard Linux Trash (`Trash/files` + `.trashinfo`), updates `trash_index.holding_path` (`SqliteTrashIndexRepository.updateHoldingPath`), and logs `migrate_recovery` in `action_log`.
  - **Batch Restore, Safe Rename, Searchable History & Configurable Retention (`RecoveryController`, `RecoveryView`):** Supports multi-select batch restore (`restoreBatch` with `RestoreConflictStrategy.autoRename` creating `name (restored).ext` when the original name is taken), searchable Recovery history (`getRecoveryHistory`), original-location display, configurable retention (`7`–`90` days), and explicit-confirmation-gated permanent clearing (`purgeSelected(..., userConfirmed: true)` and `emptyRecovery(userConfirmed: true)` throwing `SafeTrashErrorCode.confirmationRequired` otherwise).
  - **Verification & Safety Audit:** Added `test/core/services/recovery_service_test.dart` and `test/features/storage/recovery_view_test.dart` and updated accounting assertions in `local_activity_service_test.dart`, `developer_weekly_report_test.dart`, and `home_page_test.dart`. Ran **Safety Auditor** (**PASS**), `flutter analyze` (0 issues), `flutter test -j 2 --no-pub` (all 256 tests passing), and `flutter build linux --debug`.
- **Phase Status:** Phase C is complete.
- **Next:** Prompt 13 (File Inbox).

## V2 Entry 13 — 2026-12-22 (Unified File Inbox)

- **Status:** Built the unified V2 **File Inbox** (`FileInboxPage`, `FileInboxController`, `FileInboxRow`, `FileInboxAudioPlayer`, `FileInboxFoldersDialog`, `LocalFileInboxService`, `FileInboxService`, and `file_inbox_models.dart`) on branch `feature/v2-file-inbox`, wired behind `V2FeatureFlag.fileInbox` in `AppShell` (`V2Destination.organise`), `StorageKeeperApp`, and `lib/main.dart`:
  - **Unified Discovery Across Chosen Folders:** Background-isolate scanner (`Isolate.run`) discovers files waiting to be organised across user-selected folders (`file_inbox_watched_folders` in `SettingsService`, migrating from `media_included_folders` or defaulting to `~/Downloads`), classifying photos, videos, audio, documents, archives, and other files while skipping hidden files and `ProtectedLocationFilter` / `ProtectedLocationsRepository` paths.
  - **Filter Chips, Counts, Sort & Search:** Displays filter chips with live counts (`All`, `Photos`, `Videos`, `Files`), search by name or folder, and sorting by `Newest`, `Largest`, or `Type`.
  - **Keep-in-Place Reviewed Markers & Re-Review:** Keeping a file where it is marks it reviewed in `inbox_items` (`SqliteInboxItemsRepository`) and `reviewed_markers` (`SqliteReviewedMarkersRepository`) so it does not reappear on rescan unless its size or modification timestamp changes on disk or the user clicks `Review kept (N)` (`requestAnotherReview`). Supports `Undo` and confirmation-gated `Move to Recovery` (`SafeTrashService`).
  - **Row Details & Retired Audio Screen:** Each row shows file name, source folder label, formatted size, and a small preview (cached photo/video/audio-art thumbnail via `MediaThumbnailGenerator` or category icon). Retired the dedicated audio library screen in V2; audio files appear directly in the inbox with a compact inline `FileInboxAudioPlayer`.
  - **Verification:** Added `test/features/file_inbox/local_file_inbox_service_test.dart` and `test/features/file_inbox/file_inbox_page_test.dart`; verified `flutter analyze` (0 issues), `flutter test -j 2 --no-pub` (all 261 tests passing), and `flutter build linux --debug`.
- **Next:** Prompt 14 (Swipe Review 2.0).

## V2 Entry 14 — 2026-12-22 (Desktop Swipe Review 2.0)

- **Status:** Upgraded Swipe Review for desktop reading directly from the unified V2 **File Inbox** (`InboxSwipeReviewPage`, `InboxSwipeReviewController`, `InboxSwipeCardView`, `InboxFolderTargetsPanel`, `InboxReviewTrayPanel`, `InboxFullPreviewDialog`, `InboxMediaPlayerView`, `LocalInboxSwipeReviewService`, `InboxSwipeReviewService`, and `inbox_swipe_review_models.dart`) on branch `feature/v2-swipe-review`, wired into `FileInboxPage`, `AppShell`, `StorageKeeperApp`, and `lib/main.dart`:
  - **Gestures, Visible Buttons & Full Keyboard Control:** Preserved card drag gestures (left = Remove to tray, right = Keep, down = Later) and added visible desktop action buttons plus keyboard shortcuts (`ArrowLeft` remove, `ArrowRight` keep, `ArrowDown` later, `Z` multi-step undo, `1`–`9` file into favourite folders, `Space` full-size preview, `G` single/grid toggle).
  - **Favourite Folder Targets & New Folder Option:** Added `InboxFolderTargetsPanel` backed by `FavouriteFoldersRepository` and `SafeFileMover` with `1`–`9` shortcut badges, click-to-file, drag-and-drop filing, and a `New folder` dialog to pick an existing folder or create a new subfolder on disk.
  - **Resumable Sessions & Multi-Step Undo:** Persists `InboxSwipeSessionState` (`v2_inbox_swipe_session` in `SettingsService`) after decisions, view switches, and tray updates so `FileInboxPage` offers `Resume review (X/Y)` from where the user stopped; replaced single-step undo with an undo stack supporting multi-step reversal across Remove, Keep, Later, and File (single and batch).
  - **Full-Size Preview & Single/Grid Mode Switch:** Added `InboxFullPreviewDialog` (zoomable `InteractiveViewer` photos, `SwipeMediaPlayer` video/audio, UTF-8/PDF text snippets, and quick Keep/Remove buttons) and a `Single` / `Grid` segmented switch with multi-select batch `Keep selected`, `Remove selected`, and `File selected to…`.
  - **Review Tray -> Recovery Confirmation:** Removals stage in `InboxReviewTrayPanel` first and move to `SafeTrashService` (Recovery) only after explicit confirmation via `showAppConfirmDialog`.
  - **Verification:** Added `test/features/file_inbox/local_inbox_swipe_review_service_test.dart` and `test/features/file_inbox/inbox_swipe_review_page_test.dart`; verified `flutter analyze` (0 issues), `flutter test -j 2 --no-pub` (all 268 tests passing), and `flutter build linux --debug`.
- **Next:** Prompt 15 (Best Copy).


## V2 Entry 15 — 2026-12-22 (Best Copy)

- **Status:** Upgraded the duplicate finder into **Best Copy** on branch `feature/v2-best-copy`, integrated across both `SmartCleanupView` (V2 Storage) and `DuplicatesView` (V1 Cleanup):
  - **Side-by-Side Comparison (`BestCopyGroupCard`, `DuplicateGroupCard`, `SmartCleanupView`):** Groups identical files and similar photos side by side with thumbnails, **Resolution**, **Size**, **Date**, and **Location** (with `Show in folder`), plus a plain-language suggestion explaining why the recommended copy should be kept (`keepExplanation`).
  - **Edited Photos Protected & Manual Approval Enforced (`LocalDuplicateService`, `DuplicateController`, `SmartCleanupController`):** Never penalizes edited photos (`_isEditedPhotoPath` / `isEditedHint`) relative to originals and flags groups containing edited versions for side-by-side comparison. Similar photos never auto-select any copy for removal and always require explicit manual approval; exact duplicates can be suggested (`Select extra copies` / `Select extra exact copies`) and still require explicit click + Recovery confirmation.
  - **Recovery Integration:** All removed copies move through `SafeTrashService` (Recovery) with explicit confirmation and Undo support.
  - **Recommendation Engine Summary (`BestCopySummaryBuilder`, `SmartCleanupRecommendationProvider`, `DuplicatesRecommendationProvider`):** Feeds plain-language summaries such as `"3 versions of one photo"` (or `"3 versions of one photo · N more sets"`) into the Attention Feed.
  - **Verification:** Added Best Copy unit and widget tests in `test/features/cleanup/duplicates_test.dart`, `test/features/storage/smart_cleanup_view_test.dart`, and `test/features/dashboard/smart_cleanup_recommendation_provider_test.dart`; verified `flutter analyze` (0 issues), `flutter test -j 2 --no-pub` (all 271 tests passing), and `flutter build linux --debug`.
- **Next:** Prompt 16 (learned filing habits).

## V2 Entry 16 — 2026-12-22 (Learned Filing Preferences)

- **Status:** Replaced the V2 manual rule builder workflow with local **Learned Filing Preferences** (`LocalLearnedFilingPreferencesService`, `LearnedFilingPreferencesService`, `learned_filing_preferences_models.dart`, `LearnedPreferencesCard`, and `SqliteFilingPreferencesRepository.update`) on branch `feature/v2-learned-preferences`, wired into `InboxSwipeReviewPage`, `InboxSwipeReviewController`, `LocalInboxSwipeReviewService`, `SettingsPage`, `SettingsController`, and `lib/main.dart`:
  - **Local Filing Metadata & Pattern Detection (`LocalLearnedFilingPreferencesService`):** Records each filing decision locally in `SettingsService` (`v2_filing_decision_history`) with file type, extension, source folder, name pattern, and chosen destination—with zero AI models and zero network calls.
  - **One-Time Pattern Offer (`FilingPreferenceOffer`):** When a clear consistent pattern emerges (e.g., repeated screenshots moved to one folder), surfaces a one-time banner in Swipe Review (`Remember this destination for future screenshots?` with **Remember** and **Not now**); dismissing via **Not now** records the offer key in `v2_filing_prompt_dismissed` so it is never re-offered.
  - **Confirmation-Gated Suggestions in Swipe Review (`InboxSwipeReviewController`, `InboxSwipeReviewPage`):** Matches incoming items against remembered preferences in `filing_preferences` (keyword > extension > source folder > file type) and displays a suggestion bar (`Suggested: <Folder>`) with an explicit **`Move to <Folder>`** confirmation button—never auto-moving files.
  - **Settings Management (`LearnedPreferencesCard`, `SettingsPage`, `SettingsController`):** Added a **Learned Filing Preferences** section in Settings to view, edit (match type, pattern, destination folder), and delete remembered preferences.
  - **Verification:** Added `test/core/services/learned_filing_preferences_service_test.dart` and widget tests in `test/features/file_inbox/inbox_swipe_review_page_test.dart` and `test/features/settings/settings_page_test.dart`; verified `flutter analyze` (0 issues), `flutter test -j 2 --no-pub` (all 276 tests passing), and `flutter build linux --debug`.
- **Phase Status:** Phase D is complete.
- **Next:** Prompt 17 (system updates).

## V2 Entry 17 — 2026-12-22 (Simplified Maintain Screen for System Updates)

- **Status:** Simplified the V2 **Maintain** screen (`UpdatesPage` with `isMaintainMode: true`, `UpdatesController`, `UpdateSummaryStrip`, `SourceStatusBanner`, `UpdateHistoryDialog`) on branch `feature/v2-system-updates`, wired into `AppShell` (`V2Destination.maintain`) and `UpdatesRecommendationProvider`:
  - **One Unified List & Update All:** Combines System packages (APT), Snap, and Flatpak into one unified list (excluding developer toolchains and admin cleanup clutter from Maintain), marks security updates clearly (`Security` badge), and provides an **Update all** primary button (`UpdatesController.installAllMaintainUpdates`).
  - **Native Package Tools & Standard Ubuntu Auth:** Uses native package tools (`apt-get`, `snap`, `flatpak`) via `pkexec` (standard Ubuntu PolicyKit authentication prompt) with no separate update engine and the app never running as root.
  - **Progress, Readable Errors, Restart Notice & Update History:** Retains live progress (`UpdateInstallProgressCard`), readable error classification (`UpdateErrorClassifier`), restart-needed banner (`RestartNeededBanner`), and persisted `Update history` (`UpdateHistoryDialog`).
  - **Honest Revert Description:** Never promises automatic rollback; clearly explains in `_HonestRevertNotice` that Snap keeps the previous version (`snap revert <name>`), while System (APT) and Flatpak updates cannot be reverted automatically.
  - **Attention Feed Integration (`UpdatesRecommendationProvider`, `AppShell._openRecommendation`):** Excludes `UpdateSource.developer` from `UpdatesRecommendationProvider` so Attention Feed counts and sizes match Maintain, and clears any stale `securityOnly` filter when opening non-security update recommendations.
  - **Verification:** Added widget and unit tests in `test/features/updates/updates_page_test.dart` and `test/features/dashboard/feature_recommendation_providers_test.dart`; verified `flutter analyze` (0 issues), `flutter test -j 2 --no-pub` (all 278 tests passing), and `flutter build linux --debug`.
- **Next:** Prompt 18 (Project Hibernation).

## V2 Entry 18 — 2026-12-22 (Project Hibernation)

- **Status:** Upgraded the developer cache cleaner into **Project Hibernation** (`ProjectHibernationView`, `DeveloperCacheController`, `LocalDeveloperCacheService`, `DeveloperCacheService`, `ArtifactCatalog`, and `developer_cache_models.dart`) on branch `feature/v2-project-hibernation`, surfaced as an optional module in V2 Storage (`StorageExplorerPage` -> `StorageViewMode.hibernation`) when the user chooses development folders in Settings (`SettingsPage._DevelopmentFoldersCard`) or enables `V2FeatureFlag.hibernation`, and as the upgraded `Project Hibernation` tab in `DeveloperPage`:
  - **Project-Level Summaries (`HibernationProjectSummary`):** Lists each project with **type**, **total size**, **last activity**, **recoverable space**, and **basic Git status awareness warnings** (uncommitted changes, unpushed commits, commits behind remote).
  - **Safe Regenerable Cleanup Only:** For projects inactive for a chosen period (`30`, `60`, `90`, `180` days) or hibernated individually, moves only verified regenerable directories (`ProjectTypeDetector.isRegenerableDirectory`) to Recovery (`SafeTrashService`) with Undo support while preserving source code, `.git` history, configuration, manifests, lock files (`_protectedFileNames`), and user-created files.
  - **Uncommitted-Changes Block:** Blocks hibernation at the UI, controller, and service (`hibernateProjects`) layers when a project has uncommitted or untracked changes unless the user explicitly confirms.
  - **Post-Hibernation Restoration Commands & Plain-Language Notice (`HibernatedProjectRecord`, `RestorationCommand`):** Persists hibernated project records (`v2_hibernated_projects`), displays restoration commands after hibernating, runs supported single-tool commands (`runRestorationCommand`) only with explicit user approval, and states plainly that restoring may need network access, compatible tools, and available packages, and that hibernation is not a backup.
  - **Verification & Safety Audit:** Updated `test/features/developer/developer_cache_view_test.dart` and added `test/features/developer/project_hibernation_test.dart`. Ran **Safety Auditor** (**PASS**), `flutter analyze --no-pub` (0 issues), `flutter test -j 2 --no-pub` (all 281 tests passing), and `flutter build linux --debug`.
- **Next:** Prompt 19 (developer labs).

## V2 Entry 19 — 2026-12-22 (Developer Labs)

- **Status:** Moved advanced developer features out of the main product without deleting any code or tests on branch `feature/v2-developer-labs`:
  - **Labs Consolidation (`LabsPage`, `DeveloperToolchainsView`, `AppShell`):** Added `LabsTab.toolchains` (`DeveloperToolchainsView`) to the hidden `LabsPage` (opened from **Settings -> Labs & Experimental Tools -> Open Labs**, off by default in navigation via `V2FeatureFlag.labs = false`) alongside `Developer` (advanced Git branch cleanup, bulk fetch and fast-forward pull, dependency manager, licence listing, and Docker tools), `Automation` (`showDeveloperTasks: true`), and `Feature Flags`.
  - **Main Product & Navigation Cleanup (`UpdatesPage`, `V2Sidebar`):** Kept `V2Sidebar` free of `Developer` and `Labs` by default, and added `showDeveloperToolchains = false` to `UpdatesPage` so `UpdateSource.developer` is excluded from main `Maintain` / `Updates` views.
  - **Removed from Attention Feed & Auto Care (`lib/main.dart`, `AutomationPage`, `ScheduledAutomationSection`):** Removed `ProjectsRecommendationProvider` from `DefaultAttentionFeedEngine` in `lib/main.dart` (`UpdatesRecommendationProvider` already excludes `UpdateSource.developer`) and defaulted `showDeveloperTasks: false` on `AutomationPage` / `ScheduledAutomationSection` so developer background tasks no longer appear in main Auto Care.
  - **Documentation (`docs/LABS.md`):** Documented all features moved to Labs, how they are gated, and the promotion criteria/process for graduating any Labs feature later.
  - **Verification:** Added `test/features/labs/labs_page_test.dart`; verified `flutter analyze --no-pub` (0 issues), `flutter test -j 2 --no-pub` (all 285 tests passing), and `flutter build linux --debug`.
- **Next:** Prompt 20 (Auto Care).

## V2 Entry 20 — 2026-12-22 (Auto Care)

- **Status:** Replaced the Automation screen with the optional **Auto Care** feature (`AutoCarePage`, `AutoCareCard`, `AutoCareController`, `LocalAutoCareService`, `AutoCareService`, `LinuxPowerIdleStateProvider`, and `auto_care_models.dart`) on branch `feature/v2-auto-care`, wired into `AppShell` (`AppDestination.automation` -> `Auto Care`), `SettingsPage`, `ActivityPage`, `HeadlessCliParser`/`HeadlessTaskRunner` (`--task=auto-care`), `StorageKeeperApp`, and `lib/main.dart`:
  - **Five Plain Switches & Sensible Defaults (`AutoCareSwitchKind`, `AutoCareCard`):** Replaced the schedule builder with an optional `Enable Auto Care` toggle and five plain switches with one-line descriptions: `Scan for clutter` (weekly recommendations, default on), `Check for updates` (default on), `Clean verified temporary files` (approved low-risk categories only, default off), `Prepare the File Inbox` (default on), and `Install security updates` (native mechanisms, default off).
  - **Idle/Battery Awareness & One Combined Notification (`LinuxPowerIdleStateProvider`, `LocalAutoCareService`):** Runs light work when idle, skips heavy work (`scanForClutter`, `cleanTempFiles`, `installSecurityUpdates`) when on battery, never removes personal files or source code automatically (approved low-risk caches move to Recovery via `SafeTrashService` with `ProtectedLocationFilter` and source-extension guards), and dispatches one combined notification only when something needs attention.
  - **Short Auto Care History in Activity (`LocalActivityService`, `ActivityController`, `ActivityPage`):** Logs `auto_care_run` entries to `action_log` and displays a compact **Auto Care history** card in `ActivityPage`.
  - **V1 Schedule Migration (`LocalAutoCareService._migrateV1SchedulesIfNeeded`):** Idempotently migrates V1 `automation_jobs_v1` settings into `auto_care_settings`, disables legacy V1 systemd timers, syncs the single idle `storage-keeper-auto-care` timer, and logs `auto_care_migrate_v1`.
  - **Verification:** Added `test/features/auto_care/local_auto_care_service_test.dart` and `test/features/auto_care/auto_care_page_test.dart` and updated shell/navigation tests; verified `flutter analyze --no-pub` (0 issues), `flutter test -j 2 --no-pub` (all 294 tests passing), and `flutter build linux --debug`.
- **Phase Status:** Phase E is complete.
- **Next:** Prompt 21 (search and command palette).

## V2 Entry 21 — 2026-12-22 (Fast Navigation — Command Palette & Universal Search)

- **Status:** Added keyboard-friendly, local-only **Fast Navigation** (`CommandPaletteDialog`, `LocalFastNavigationService`, `FastNavigationService`, and `fast_navigation_models.dart`) on branch `feature/v2-fast-navigation`, wired into `AppShell`, `AppSidebar`/`V2Sidebar`, `SettingsPage`, `StorageKeeperApp`, and `lib/main.dart`:
  - **`Ctrl+K` Command Palette (`CommandPaletteDialog`, `AppShell`):** Bound `Ctrl+K` globally in `AppShell` (plus a `Search or jump… Ctrl+K` trigger in `V2Sidebar` and `AppSidebar`) to run common actions (`Clean now`, `Start quick review`, `Check updates`, `Scan storage now`, `Open Recovery`, `Where space went`, `Configure Auto Care`) and jump directly to V2/V1 screens and Settings sections (`SettingsPage.initialSection` auto-scroll).
  - **Universal Local Search (`LocalFastNavigationService`, `SqliteScanCacheRepository.searchByPath`):** Searches actions, screens, settings, active Attention Feed recommendations, local folders, and local files from one box using SQLite `LIKE` queries with escaped wildcards and zero network calls.
  - **Keyboard Navigation:** Auto-focused search input, `ArrowUp`/`ArrowDown`/`Home`/`End` selection, `Enter` activation, `Escape` dismissal, and category filter chips (`All`, `Actions`, `Screens`, `Settings`, `Recommendations`, `Folders`, `Files`).
  - **Verification:** Added `test/features/fast_navigation/local_fast_navigation_service_test.dart` and `test/features/fast_navigation/command_palette_test.dart`; verified `flutter analyze --no-pub` (0 issues), `flutter test -j 2 --no-pub` (all 301 tests passing), and `flutter build linux --debug`.
- **Next:** Prompt 22 (favourites and protected locations).

## V2 Entry 22 — 2026-12-22 (Places — Favourite Folders & Protected Locations)

- **Status:** Gave users full control over **Places** on branch `feature/v2-places`, wired across cleanup, filing, automation, Settings, and the `Ctrl+K` command palette:
  - **Shared Protection Check & Sensible Defaults (`ProtectedLocationChecker`, `ProtectedLocationFilter`):** Added `lib/core/services/protected_location_checker.dart` with `ProtectedOperation` (`scan`, `cleanup`, `filing`, `automation`) and sensible default protections for **System folders** (`/proc`, `/sys`, `/dev`, `/run`, `/snap`, `/boot`, `/lost+found`, `/bin`, `/sbin`, `/lib`, `/lib64`, `/usr`, `/etc`), **Hidden configuration** (`~/.config`, `~/.ssh`, `~/.gnupg`, `~/.pki`, `~/.kube`, `~/.aws`, `~/.docker`, `~/.local/share/keyrings`, and sensitive dotfiles like `.env` / `.gitconfig`), and **Source code** (`.git` repositories, project manifests/locks, and source code files during cleanup and automation), merged with user-protected locations and legacy `never_touch_folders`. Wired the shared check into all cleanup (`LocalCleanupService`, `LocalDuplicateService`, `LocalFileFinderService`, `LocalSmartCleanupService`, `LocalStorageExplorerService`), filing (`LocalInboxSwipeReviewService`, `LocalFileInboxService`, `LocalFolderTargetService`), and automation (`LocalAutoCareService`, `LocalSortingRuleService`) services, plus `lib/main.dart`.
  - **Favourite Folders in Palette & Filing Targets (`LocalFastNavigationService`, `CommandPaletteDialog`, `AppShell`):** Added `FastNavigationCategory.favourite` with `1`–`9` numbered shortcut badges and `Alt+1`–`Alt+9` / `Ctrl+1`–`Ctrl+9` quick activation in `CommandPaletteDialog`, matching the `1`–`9` filing target shortcuts in `InboxFolderTargetsPanel`.
  - **Friendly Places Screen (`PlacesPage`, `PlacesController`, `LocalPlacesService`, `SettingsPage`):** Added `lib/features/places/` to manage both lists from one friendly screen (add, create, reorder up/down for `1`–`9` shortcuts, rename, and remove favourite folders without touching disk; add/remove custom protected folders alongside plain-language summaries of active default protections), reachable from **Settings -> Places -> Manage places** and `Ctrl+K` (`Places`).
  - **Verification:** Added `test/core/services/protected_location_checker_test.dart` and `test/features/places/places_page_test.dart`, and extended `test/features/fast_navigation/local_fast_navigation_service_test.dart` and `test/features/fast_navigation/command_palette_test.dart`; verified `flutter analyze --no-pub` (0 issues), `flutter test -j 2 --no-pub` (all 308 tests passing), and `flutter build linux --debug`.
- **Next:** Prompt 23 (external drives and integration).


## V2 Entry 23 — 2026-12-22 (External Drives, File Manager Integration & Settings Export/Import)

- **Status:** Added three desktop & portability integrations on branch `feature/v2-integrations`, wired through `StorageExplorerPage`, `FileInboxController`, `SettingsPage`, `AppShell`, `StorageKeeperApp`, and `lib/main.dart`:
  - **External Drives (`LinuxExternalDriveService`, `ExternalDriveService`, `ExternalDrivesController`, `ExternalDrivesStrip`):** Detects connected external/removable drives from `/proc/mounts` and `lsblk -J` (with `df -B1` fallback), filters out system/virtual mounts, surfaces connected drives in `StorageExplorerPage` with **Analyse** (`StorageExplorerController.browseRoot`) and **Organise** (`FileInboxController.addWatchedFolder`) actions, watches for connect/disconnect changes, and guards operations in `StorageExplorerController` and `FileInboxController` so mid-operation disconnects pause safely with a clear warning banner and a **Return to Home** action.
  - **Ubuntu File Manager Integration (`LocalFileManagerIntegrationService`, `FileManagerIntegrationService`, `HeadlessCliParser.parseOpenFolder`):** Adds user-level **Open in Storage Keeper** integration for GNOME Files (Nautilus) via `~/.local/share/nautilus/scripts/Open in Storage Keeper` and `~/.local/share/applications/storage-keeper-folder.desktop` (`MimeType=inode/directory;`), launches directly into `StorageExplorerPage` at the requested folder via `--open-folder=<path>`, and exposes install/remove controls in `SettingsPage`.
  - **Settings Export & Import (`LocalSettingsBundleService`, `SettingsBundleService`, `SettingsBundleSummary`):** Exports and restores protected locations, favourite folders, learned filing preferences, and Auto Care choices in a single versioned JSON file (`schemaVersion: 1`) from `SettingsPage` using native desktop file dialogs (`zenity`/`kdialog`), validating JSON structure and reporting missing-folder warnings on a new machine without failing import.
  - **Verification:** Added `test/features/external_drives/linux_external_drive_service_test.dart`, `test/features/external_drives/external_drives_strip_test.dart`, `test/core/services/file_manager_integration_service_test.dart`, and `test/features/settings/local_settings_bundle_service_test.dart`; verified `flutter analyze --no-pub` (0 issues), `flutter test -j 2 --no-pub` (all 316 tests passing), and `flutter build linux --debug`.
- **Next:** Prompt 24 (pause and resume).



## V2 Entry 24 — 2026-12-22 (Interrupt-Safe Long Operations: Pause, Resume & Rollback)

- **Status:** Made scans, large moves, and review sessions safe to interrupt on branch `feature/v2-pause-resume`, wired through `AppShell`, `StorageKeeperApp`, `InboxSwipeReviewController`/`InboxSwipeReviewPage`, `DashboardController`, and `lib/main.dart`:
  - **Persistent Operation Journal & Startup Recovery (`OperationJournalService`, `SettingsOperationJournalService`, `operation_recovery_models.dart`):** Tracks batch move/Recovery/restore operations in `v2_long_operations_journal`, detects interrupted batch operations, orphaned `pending` `action_log` entries, interrupted storage scans (`dashboard_scan_checkpoint`), and unfinished review sessions (`v2_inbox_swipe_session`) on startup, and cleans up orphaned `.staging.*` temp files.
  - **Interruptible Batch Move Runner (`ResumableBatchMoveRunner`, `ResumableBatchMoveSession`):** Supports `pause()`, `resume()`, and `cancel()` cleanly across app restarts, detects laptop sleep/wake clock jumps to re-verify destination accessibility, and pauses cleanly on disk-full (`ENOSPC`), permission changes (`EACCES`/`EPERM`/`EROFS`), or files modified mid-operation while skipping files that disappeared.
  - **Crash-Safe `SafeFileMover` (`SafeFileMover`, `SafeMoveFailureReason`):** Records `ActionLogStatus.pending` before mutating the filesystem and transitions to `applied` (or `failed`) afterward, checks free space before cross-device copies, verifies expected file size/mtime, and provides `cleanupOrphanedStagingFiles`.
  - **Scans & Review Sessions (`DashboardController`, `InboxSwipeReviewController`, `InboxSwipeReviewPage`):** Preserves paused scan checkpoints on dispose, adds explicit **Pause** (saves session for later) and **Cancel** (clears staging tray without deleting files) actions in `InboxSwipeReviewPage`, and surfaces `UnfinishedOperationBanner` in `AppShell` on startup to **Resume**, **Roll back** (reversing completed actions via `action_log`), or **Discard**.
  - **Verification:** Added `test/core/services/operation_journal_and_batch_runner_test.dart` and `test/app/unfinished_operation_banner_test.dart`; verified `flutter analyze --no-pub` (0 issues), `flutter test -j 2 --no-pub` (all 327 tests passing), and `flutter build linux --debug`.
- **Next:** Prompt 25 (retire old code).

## V2 Entry 25 — 2026-12-22 (Retire Old V1 Screens, Bridges & Feature Flags)

- **Status:** Cleaned up the codebase after the V2 migration on branch `feature/v2-retire-old-code` while keeping all Labs code intact:
  - **Removed V1 Screens, Controllers & Temporary Bridges:** Deleted V1 `DashboardPage` (and `BiggestFoldersCard`, `CategoryBreakdownChart`, `DashboardActionsRow`), V1 `CleanupPage` (and `CleanupController`, `CleanupCategoryCard`, `CleanupPreviewCard`, `CleanupResultCard`, `FileFinderController`, `FileFinderView`, `FilePreviewPanel`, `DuplicateController`, `DuplicatesView`, `DuplicateGroupCard`), V1 `MediaReviewPage` / `SwipeReviewPage` / `AudioOrganizerView` / `DocumentsOrganizerView` / `DownloadsInboxView` (and their V1-only controllers/dialogs/panels, while preserving `SwipeMediaPlayer`, `MediaThumbnailGenerator`, `MediaMetadataExtractor`, `MediaModels`, and `LocalDownloadsInboxService` used by V2), `AppDestination`, `AppSidebar`, and the unused V1 recommendation providers (`CleanupRecommendationProvider`, `DuplicatesRecommendationProvider`, `ProjectsRecommendationProvider`), plus `StorageExplorerPage.onOpenCleanupTools`.
  - **Removed Completed Rollout Feature Flags & V1 Routing Branches:** Removed `newNavigation`, `newHome`, `newStorage`, `fileInbox`, `recovery`, `autoCare`, and `hibernation` from `V2FeatureFlag` (retaining `V2FeatureFlag.labs` for optional Labs sidebar pinning in `LabsPage`), and simplified `AppShell`, `StorageKeeperApp`, `main.dart`, `FastNavigationService`/`LocalFastNavigationService`, and `CommandPaletteDialog` to target V2 directly.
  - **Removed Unused Packages:** Removed `cupertino_icons` from `pubspec.yaml` (no unused assets or V2 settings remained).
  - **Kept Labs Intact:** `LabsPage` (`DeveloperPage`, `DeveloperToolchainsView`, `AutomationPage`, and `Feature Flags` for `V2FeatureFlag.labs`) remains intact and accessible from Settings, `Ctrl+K`, and `Alt+Shift+L`.
  - **Verification:** Updated shell, navigation, accessibility, recommendation, and duplicate tests and removed V1-only screen/controller tests; verified `flutter analyze --no-pub` (0 issues) and `flutter test -j 2 --no-pub` (all 296 tests passing).
- **Next:** Prompt 26 (accessibility and performance).

## V2 Entry 26 — 2026-12-22 (Accessibility & 100,000-File Performance)

- **Status:** Completed quality, accessibility, and 100,000-file performance hardening without adding features across two separate branches (`fix/v2-accessibility` and `fix/v2-performance-100k`) merged into `feature/v2-accessibility-performance`:
  - **Accessibility (`fix/v2-accessibility`):**
    - **Contrast (`AppTheme`):** Updated dark-theme `primary` (`#2B6CB0 -> #68A4E6`, `onPrimary #0D1B2A`), dark-theme `error` (`#B03A3A -> #E57373`, `onError #2B0B0B`), and light-theme `warningLight` (`#9C6B16 -> #855A0E`) so all foreground/background pairs meet WCAG AA (>= 4.5:1) in both light and dark themes; updated `test/core/widgets/goldens/v2_design_dark.png`.
    - **Keyboard Navigation (`StorageExplorerPage`):** Added `ArrowUp`/`ArrowDown` list selection, `Enter` to open folders or toggle Quick Look, and `Backspace` to navigate up one folder.
    - **Scalable Text (`CommandPaletteDialog`, `StorageExplorerPage`):** Scaled `CommandPaletteDialog` row height (`_scaledRowExtent`) with `MediaQuery.textScalerOf` and replaced fixed `height: 38` on the Storage Explorer search field with `ConstrainedBox(minHeight: 38)`.
    - **Screen Reader Labels (`V2Sidebar`, `FileRow`, `StorageCategoryOverviewBar`, `UpdatesPage`, `StorageExplorerPage`):** Added `Semantics` labels/buttons/selected states on the sidebar search trigger, `FileRow`, and category overview bar segments, plus `tooltip: 'Clear search'` on `UpdatesPage` and `'Sort ascending'`/`'Sort descending'` on `StorageExplorerPage`.
  - **100,000-File Performance (`fix/v2-performance-100k`):**
    - Benchmarked `~/StorageKeeperSandbox/perf_100k` (100,000 files across 100 folders) and recorded before/after numbers in [`docs/PERFORMANCE.md`](PERFORMANCE.md).
    - Replaced $O(N^2)$ `OFFSET` pagination in `ScanCacheRepository`, `IsolateStorageScanner`, `LocalStorageExplorerService`, and `LocalSmartCleanupService` with $O(\log N)$ keyset pagination (`getPageAfter`), switched `_mapRow` to positional `row.columnAt(i)`, avoided redundant `ScanCacheEntry` allocations in `_rebuildIndex`, and switched `StorageExplorerPage._ExplorerRow` to lazy `contextMenuItemsBuilder`.
    - Results on 100,000 files: full scan `2,981 ms -> 2,630 ms` (-11.8%), startup cache load `327 ms -> 247 ms` (-24.5%), explorer root index `409 ms -> 328 ms` (-19.8%), peak RSS `232.3 MiB`.
  - **Verification:** Extended [`test/accessibility_test.dart`](../test/accessibility_test.dart); verified `flutter analyze --no-pub` (0 issues) and `flutter test -j 2 --no-pub` (all 297 tests passing).
- **Next:** Prompt 27 (safety and failure audit).

## V2 Entry 27 — 2026-12-22 (Pre-Release Safety & Failure Audit)

- **Status:** Completed pre-release Safety Auditor & Tester audit (no new features added) and documented all traced paths, fixes, and open risks in [`docs/SAFETY_AUDIT_V2.md`](SAFETY_AUDIT_V2.md):
  - **Serious Findings Fixed:**
    - Added `ProtectedLocationChecker` re-validation in `LocalSmartCleanupService.moveToRecovery` (`ProtectedOperation.cleanup`) and `LocalFileInboxService.moveToRecovery` (`ProtectedOperation.filing`).
    - Upgraded `LocalStorageExplorerService._isProtectedPath` / `_isSystemProtectedPath` to use `ProtectedLocationChecker.load(..., settingsService: _settingsService)` so `hiddenConfig` (`~/.ssh`, `~/.gnupg`, `~/.config`, `.env`), `.git`, and `never_touch_folders` are always protected.
    - Updated `LocalAutoCareService._cleanVerifiedTempFiles` to pass `settingsService: settingsService` to `ProtectedLocationFilter.load` and `ProtectedOperation.automation` to `isProtected`.
    - Added `destinationPath` rollback in `SafeFileMover._executeMove` if `File(sourcePath).delete()` fails after a cross-device rename.
    - Added `--` end-of-options delimiters before path arguments in `df` (`SafeFileMover`, `LinuxDiskSpaceProvider`, `LinuxExternalDriveService`) and `xdg-open` (`LocalFileInboxService`).
    - Triggered `HomeController.refreshInBackground()` when navigating back to `V2Destination.home` in `AppShell._selectV2Destination` so Recovery space accounting stays current after clearing Recovery.
  - **Open Risks:**
    - `SafeTrashService.getActuallyRecoveredBytes` sums over the most recent 5,000 `applied` `action_log` rows; long-lived installs with >5,000 actions could age out older `purge` totals.
    - `LocalSafeTrashFileSystem.copyDirectory` skips symlinks during cross-device directory moves before deleting the source directory.
    - Legacy Labs-only `AutomationTaskKind.purgeExpiredTrash` (`V2FeatureFlag.labs = false` by default) calls `purgeExpired` without an interactive dialog if explicitly enabled in Labs.
  - **Verification:** Added [`test/safety_audit_v2_test.dart`](../test/safety_audit_v2_test.dart) covering protection guards, real V1 SQLite DB upgrade + Recovery space accounting, interrupted batch rollback, full disk (`ENOSPC`), removed external drives, and unusual file names; verified `flutter analyze --no-pub` (0 issues) and `flutter test -j 2 --no-pub` (all 305 tests passing).
- **Next:** Prompt 28 (packaging and release).

## V2 Entry 28 — 2026-12-22 (Release 2.0.0)

- **Status:** Shipped **Storium 2.0.0** (`Clean, Organise, Maintain`) on `release/2.0`, merged into `main`, and tagged `v2.0.0`.
- **What Shipped in 2.0.0:**
  - **V2 Shell & Plain-Language Design:** Six focused destinations (`Home`, `Storage`, `Organise`, `Maintain`, `Activity`, `Settings`) with WCAG AA contrast in light/dark themes, `Ctrl+K` Fast Navigation command palette & universal local search, and plain-language copy aligned with [`docs/GLOSSARY.md`](GLOSSARY.md).
  - **Home & Attention Feed:** Ranked local recommendation engine surfacing clutter, unsorted files, and updates with snooze/ignore controls and honest disk-space accounting.
  - **Clean (`Storage`):** Instant-startup Storage Explorer (keyset-paginated for 100k+ files), Storage Timeline, Smart Cleanup, Best Copy similar/duplicate photo comparison, Project Hibernation, and Recovery (replacing Safe Trash with explicit **Empty Recovery** confirmation).
  - **Organise (`File Inbox` & `Swipe Review`):** Unified File Inbox, full-screen Swipe Review (`media_kit` video/audio playback), drag-and-drop Folder Targets (`1`–`9`), and local-only learned filing destination suggestions.
  - **Maintain (`Updates` & `Auto Care`):** Streamlined System (APT), Snap, and Flatpak updates with `pkexec` authentication and reboot detection, plus optional Auto Care (five plain switches, idle/battery awareness, one combined notification, and automatic migration of V1 `automation_jobs_v1` schedules).
  - **Safety, Integrations & Migration:** Shared `ProtectedLocationChecker` (system folders, hidden config, source code, and user Places), external drive disconnect protection, GNOME Files (`Open in Storage Keeper`) integration, JSON Settings Export/Import, interrupt-safe pause/resume/rollback operation journal, and automatic V1-to-V2 SQLite migration with pre-migration backup.
  - **Developer Labs:** Advanced Git actions, Dependency Manager & Licence Listing, Developer Toolchain Updater, Docker Tools, and developer automation preserved and tested in hidden **Labs** (`Settings -> Labs & Experimental Tools` or `Alt+Shift+L`).
  - **Release Assets & Docs:** Updated `pubspec.yaml` (`2.0.0+2`), `snap/snapcraft.yaml`, `packaging/deb/build_deb.sh` (adding `libgles2` and `libegl1` runtime dependencies discovered during clean-container testing), `.desktop`, AppStream metainfo, `CHANGELOG.md`, `README.md`, [`docs/MIGRATION_V1_TO_V2.md`](MIGRATION_V1_TO_V2.md), and four fresh `1280x800` V2 screenshots in `docs/screenshots/`.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 305 tests passing.
  - `desktop-file-validate` & `appstreamcli validate --no-net`: passed.
  - `flutter build linux --release --build-name=2.0.0 --build-number=2` & `./packaging/deb/build_deb.sh 2.0.0`: built `dist/storium_2.0.0_amd64.deb`.
  - Clean `ubuntu:24.04` Docker container tests: verified fresh `2.0.0` `.deb` install (`--help`, `--list-tasks`, `--task=auto-care --dry-run` under `xvfb-run`) and V1 (`1.0.0`) to V2 (`2.0.0`) upgrade with existing SQLite DB (`user_version=3`, pre-migration `.bak` created, `trash_index`/`rules`/`action_log` and `holding/old_note.txt` preserved).
- **What Is Deferred:**
  - Local Snap package build/test (`snapcraft` is not installed on this workstation; Snap build and GitHub Release publishing are handled by `.github/workflows/release.yml` on `v2.0.0` tag push).
  - Three low-severity open items documented in [`docs/SAFETY_AUDIT_V2.md`](SAFETY_AUDIT_V2.md): `getActuallyRecoveredBytes` 5,000-row cap, cross-device `copyDirectory` symlink skipping, and Labs-only `purgeExpiredTrash` unattended task.
- **Suggested Roadmap for 2.1:**
  - **2.1.0 — Snap Store & Automatic Updates:** Publish the Snap package to the Snap Store (`stable` channel) and add Snap confinement portal testing on clean Ubuntu 24.04/26.04 VMs.
  - **2.1.1 — Recovery & Storage Polish:** Remove the 5,000-row cap on `getActuallyRecoveredBytes` via a dedicated SQLite `SUM` query, add per-folder Storage Timeline drill-down, and support incremental background media thumbnailing.
  - **2.1.2 — Wayland & Labs Graduations:** Native XDG Desktop Portal file-picker refinements on Wayland and evaluate graduating high-demand Labs tools (e.g., selective Dependency Security Advisories) using the [`docs/LABS.md`](LABS.md) promotion checklist.

## V2 Entry 29 — 2026-12-22 (CI Golden Test Font Resolution Fix)

- **Status:** Fixed `test/core/widgets/design_refresh_preview_test.dart` failing in GitHub Actions (`Run flutter test -j 2`) due to a hardcoded local path (`/home/rythm/flutter/bin/cache/artifacts/material_fonts`) in `_loadPreviewFonts()`.
- **Changes:** Added `_resolveMaterialFontsDir()` in `test/core/widgets/design_refresh_preview_test.dart` to resolve `material_fonts` dynamically from `FLUTTER_ROOT` or by walking up from `Platform.resolvedExecutable`, throwing a clear `StateError` if unavailable.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 305 tests passing.
- **Next:** Push `main` (and re-tag/re-trigger the `v2.0.0` release workflow if publishing from the updated commit).

---

# Storium V3 Handoff

## V3 Entry 1 — 2026-12-26 (Documentation Setup)

- **Status:** Completed V3 documentation setup (no code changes):
  - Confirmed all seven V3 documents exist under `docs/`: `docs/AGENTS.md`, `docs/AUTHENTICATION_V3.md`, `docs/SCANNER_V3.md`, `docs/V3_ARCHITECTURE.md`, `docs/V3_ROADMAP.md`, `docs/V3_SPEC.md`, and `docs/V3_TESTING.md`.
  - Merged V3 `AGENTS.md` with `GEMINI.md` and `.agents/rules/project-rules.md` into root [`AGENTS.md`](../AGENTS.md), and synchronised `GEMINI.md` and `.agents/rules/project-rules.md` while keeping the stronger safety rules and leaving the user's working-tree `docs/AGENTS.md` untouched.
  - Created [`docs/V3_PROGRESS.md`](V3_PROGRESS.md) as an unchecked copy of all Phase 0–8 checklists from [`docs/V3_ROADMAP.md`](V3_ROADMAP.md).
  - Documented discrepancies between the V3 docs and the repository (e.g., `AGENTS.md` root vs `docs/AGENTS.md` placement, `release/2.0` vs V3 branching rule, suggested `V3_ARCHITECTURE.md` layout vs current `lib/` layout, and V2 export disclaimers vs audited `v2.0.0` repo state).
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 305 tests passing.
- **Next:** Prompt 2 (repository audit).

## V3 Entry 2 — 2026-12-26 (Repository Audit)

- **Status:** Completed Phase 0 repository audit in [`docs/V3_AUDIT.md`](V3_AUDIT.md) (no application code modified):
  - Verified which V2 features are actively wired (`Home`, `Storage`, `Organise`, `Maintain`, `Activity`, `Settings`, hidden `Labs`) and identified 7 unwired V1 services still present in `lib/features/media_review/data/` and `lib/features/cleanup/data/`.
  - Mapped all features, services, SQLite schema v3 (15 tables + settings-stored operational JSON blobs), Recovery records (XDG Trash + `trash_index` + V1 `holding/` migration + 5,000-row `action_log` cap), `.deb`/Snap/desktop/metainfo packaging, and every `pkexec`/`systemctl` privilege escalation call site in `LocalUpdateService` (9+ separate `pkexec` sites, no Polkit policy or session reuse).
  - Catalogued duplicated scanners (9 crawlers), previews (4 paths), thumbnail caches (3 paths), file lists/grids (5 implementations), mutators, and schedulers (`SystemdSchedulerService` vs `LocalAutoCareService._syncAutoCareTimer`).
  - Recorded test coverage per service, all leftover `Storage Keeper` / `storage_keeper` / `storage-keeper` identifiers, and gaps against the `docs/V3_SPEC.md` preserve and consolidate tables.
  - Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md) Phase 0 audit checkboxes.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 305 tests passing.
- **Next:** Prompt 3 (performance baseline).

## V3 Entry 3 — 2026-12-26 (V2 Release-Build Performance Baseline)

- **Status:** Built the reproducible release-mode benchmark harness in [`benchmarks/`](../benchmarks/) and recorded the unmodified V2 baseline (PRF-01 to PRF-06) in [`docs/V3_BASELINE.md`](V3_BASELINE.md) (no scanner or UI code modified):
  - **Fixture Generator (`benchmarks/fixture_generator.dart`):** Deterministic 10K, 100K, and 1M-file datasets across four workload profiles (`deep_trees`, `flat_dirs`, `mixed_media`, `dev_projects` including `.git/` exclusions) with ground-truth manifests and 1% incremental mutation support.
  - **Scanner & Stage Harness (`benchmarks/scanner_benchmark.dart`, `benchmarks/bench_stats.dart`, `benchmarks/run_benchmarks.sh`):** Compiled via `dart build cli` (AOT release with `sqlite3` native assets), measuring cold, warm (no-watcher & watcher fast-path), and incremental scans, isolated stage timings (enumeration, metadata, DB batch upserts, checkpoint writes, aggregation), startup (`loadCachedSnapshot`, `LocalStorageExplorerService.browse`), search latency (`searchByPath`, `LocalFastNavigationService.search`), and peak `VmHWM`.
  - **UI Frame Harness (`benchmarks/frame_benchmark.dart`):** Built via `flutter build linux --release -t benchmarks/frame_benchmark.dart`, recording `SchedulerBinding` build/raster/total frame timings during live 100K scan + `StorageExplorerPage` navigation.
  - **Key Baseline Findings (1M files, NVMe `ext4`, Ubuntu 26.04.1):** Cold scan median **58.25 s** (p95 **70.71 s**), warm no-watcher **44.98 s**, warm watcher 0-dirty **45.54 s** (due to `startWatching` walking all 215K dirs on finalize), incremental 1% **37.27 s**, cached startup **2.44 s**, explorer root index **5.32 s**, search **201.39 ms**, peak `VmHWM` **673.14 MiB**; 100K UI frame median **4.38 ms**, p95 **13.30 ms**, max **175.51 ms** (main-isolate SQLite/index stall).
  - Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md) Phase 0 baseline and profiling checkboxes.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 305 tests passing.
  - Release-build benchmarks (`dart build cli` + `flutter build linux --release -t benchmarks/frame_benchmark.dart`): 10K (5 runs), 100K (5 runs + 304 UI frames), and 1M (3 runs) completed with `correctnessVerified: true`.
- **Next:** Prompt 4 (migration inventory).

## V3 Entry 4 — 2026-12-26 (Phase 0 Exit: Migration Plan, Fixtures, Branch & Architecture Deviations)

- **Status:** Completed remaining Phase 0 deliverables on branch `v3/develop` (branched from `main` at `e41dca3`):
  - **Migration Inventory & Plan ([`docs/V3_MIGRATION_PLAN.md`](V3_MIGRATION_PLAN.md)):** Inventoried all V1 (`user_version = 1`) and V2 (`user_version = 3`) database tables and settings JSON blobs, XDG data/cache folders, Recovery locations (`holding/` vs. XDG `Trash/{files,info}`), app/IPC IDs, 8 `storage-keeper-*.{service,timer}` systemd units, `.desktop`/metainfo/Nautilus integration files, CLI flags (`HeadlessCliParser`), and settings export bundles (`storage-keeper-settings.json`). Documented WAL-safe backup gap and MIG-01..10 constraints.
  - **Seeded V1 & V2 Fixtures ([`test/fixtures/migration_install_fixture.dart`](../test/fixtures/migration_install_fixture.dart), [`test/core/database/migration_fixtures_test.dart`](../test/core/database/migration_fixtures_test.dart)):** Added isolated temporary XDG installation fixtures for V1 (`user_version = 1` + `holding/` + systemd unit + Nautilus + settings bundle) and V2 (`user_version = 3` WAL + XDG Trash + protected/favourite/filing/snapshot/auto_care + operation journal), verifying idempotent V1→V3 and V2→V3 migration.
  - **Architecture Deviations ([`docs/V3_ARCHITECTURE.md`](V3_ARCHITECTURE.md) §7):** Updated with audited layout/consolidation deviations, safety/Recovery/WAL-backup gaps, V2 1M release-baseline limits, and the exact root cause of repeated administrator password prompts (9+ uncoordinated `pkexec` calls in `LocalUpdateService` with no Polkit `.policy` or session reuse).
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off the final Phase 0 task.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 307 tests passing (including 2 new seeded V1/V2 fixture migration tests).
- **Next:** Stop at Phase 0 exit gate for user approval of architecture, performance limits, migration constraints, and `v3/develop` branch approach before starting Phase 1.

## V3 Entry 5 — 2026-12-26 (Shared Index Storage Layer — Schema v4)

- **Status:** Implemented the V3 shared index storage layer (`IDX-01` to `IDX-07`, `IDX-09`, `IDX-10`) on `v3/develop` without migrating existing features yet:
  - **SQLite Schema v4 ([`lib/core/database/app_database_schema.dart`](../lib/core/database/app_database_schema.dart), [`lib/core/database/app_database.dart`](../lib/core/database/app_database.dart)):** Bumped `AppDatabaseSchema.currentVersion` to `4` and added `createV4Statements` for `index_volumes`, `index_scan_sessions`, `index_entries`, `index_directory_aggregates`, and `index_entry_analysis` with covering indexes for parent/category/size/mtime keyset pagination, `(volume_id, device_id, inode)` hard-link/rename identity, generation pruning, and hash lookup.
  - **Pure-Dart Models & Repository Interfaces ([`lib/core/database/models/unified_index_models.dart`](../lib/core/database/models/unified_index_models.dart), [`lib/core/database/repositories/index_volume_repository.dart`](../lib/core/database/repositories/index_volume_repository.dart), [`lib/core/database/repositories/index_scan_session_repository.dart`](../lib/core/database/repositories/index_scan_session_repository.dart), [`lib/core/database/repositories/unified_index_repository.dart`](../lib/core/database/repositories/unified_index_repository.dart)):**
    - Separate `logical_size_bytes` and `allocated_size_bytes`, `link_count`/`is_hard_linked`, and hard-link-aware SQLite accounting (`computeVolumeAccounting`, `computeSubtreeAccounting` deduplicating `(device_id, inode)`).
    - Offline volume tracking (`is_online`, `last_seen_at`) preserving disconnected entries and blocking `pruneDeletedInGeneration` on offline volumes.
    - Keyset pagination (`listChildrenKeyset`, `queryEntriesKeyset`) across `nameAsc`, `logicalSizeDesc`, `allocatedSizeDesc`, and `modifiedAtDesc`.
    - Monotonic scan generations, durable checkpoints, and `markUnseenAsStale` for incomplete scans.
  - **Reference Fixture & Tests ([`test/fixtures/index_reference_fixture.dart`](../test/fixtures/index_reference_fixture.dart), [`test/core/database/unified_index_test.dart`](../test/core/database/unified_index_test.dart)):** Verified V3→V4 upgrade, sparse & hard-link accounting against ground-truth fixture totals, directory aggregates, analysis/hash lookup, keyset pagination without duplicates/gaps, incomplete scan staleness, and offline volume preservation.
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off `Implement unified persistent index, volume identities and directory aggregates`.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 313 tests passing.
- **Next:** Prompt 6 (enumeration core).

## V3 Entry 6 — 2026-12-28 (Bounded Parallel Directory Enumeration Core)

- **Status:** Implemented the V3 directory enumeration core (`SCN-03` to `SCN-06`, `SCN-19`, `SCN-20`, `SCN-23`, `SCN-26`) on `v3/develop`:
  - **Contracts & Models ([`lib/core/scanner/directory_enumerator.dart`](../lib/core/scanner/directory_enumerator.dart), [`lib/core/scanner/enumeration_models.dart`](../lib/core/scanner/enumeration_models.dart)):** Pure-Dart `DirectoryEnumerator` / `DirectoryEnumerationSession` interfaces, staged `EnumerationMetadataStage` (`discoveryOnly` vs `basicMetadata`), `StorageMediaClass`, `ScanPerformanceProfile`, `SkippedLocationReason`, `EnumerationCoverageStatus`, and bounded `EnumerationBatch` / `EnumerationProgress` / `EnumerationResult`.
  - **Linux Storage & Mount Inspector ([`lib/core/scanner/linux_storage_inspector.dart`](../lib/core/scanner/linux_storage_inspector.dart)):** Pure-Dart `/proc/self/mountinfo` and `/sys/dev/block` reader (zero shell processes) for virtual filesystem detection (`proc`, `sysfs`, `devtmpfs`, `devpts`, `cgroup*`, `fuse.gvfsd-fuse`, etc.) and `AdaptiveConcurrencyPolicy` (`1` for HDD, `2` for external, up to `4` for SSD, up to `6–8` for NVMe).
  - **Reusable-Buffer POSIX `lstat` ([`lib/core/scanner/posix_lstat.dart`](../lib/core/scanner/posix_lstat.dart)):** `dart:ffi` `lstat` on Linux `x86_64` with per-worker pre-allocated native buffers (zero per-file `FileStat`/`DateTime` heap allocations) collecting `st_dev`, `st_ino`, `st_nlink`, `st_mode`, `st_size`, `st_blocks`, and `st_mtime` in one syscall, with pure `dart:io` fallback.
  - **Bounded Parallel Enumerator ([`lib/core/scanner/parallel_directory_enumerator.dart`](../lib/core/scanner/parallel_directory_enumerator.dart)):** Coordinator + bounded worker isolate pool running off the UI isolate, enforcing `ProtectedLocationChecker`, virtual mount skipping, `followLinks: false` + `(st_dev, st_ino)` directory deduplication, `st_dev` mount-boundary guard, hard-link-aware physical byte deduplication, cooperative pause/resume/cancel, and accurate skipped/error/coverage reporting.
  - **Ground-Truth Tests & Release Benchmarks ([`test/core/scanner/parallel_directory_enumerator_test.dart`](../test/core/scanner/parallel_directory_enumerator_test.dart), [`benchmarks/enumeration_benchmark.dart`](../benchmarks/enumeration_benchmark.dart), [`docs/V3_ENUMERATION_BENCHMARK.md`](V3_ENUMERATION_BENCHMARK.md)):** Verified exact fixture ground truth at 10K, 100K, and 1M (`correctnessVerified: true` on all runs). 1M release-mode medians: Discovery-only **5.79 s** (4.49× faster than V2), Basic Metadata **8.53 s** (4.00× faster than V2), Peak `VmHWM` **225.15 MiB**.
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off `Optimise directory enumeration and metadata collection`.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 323 tests passing (including 10 new scanner & ground-truth tests).
- **Next:** Prompt 7 (batched writer).

## V3 Entry 7 — 2026-12-28 (Fast & Resumable Index Persistence)

- **Status:** Implemented batched SQLite persistence, incremental directory-size aggregates, durable checkpoints, and safe pause/resume/cancel handling (`SCN-12` to `SCN-16`, `SCN-22`, `IDX-09`) on `v3/develop`:
  - **Measured SQLite WAL Configuration ([`lib/core/database/app_database.dart`](../lib/core/database/app_database.dart), [`benchmarks/wal_writer_benchmark.dart`](../benchmarks/wal_writer_benchmark.dart), [`docs/V3_PERSISTENCE_BENCHMARK.md`](V3_PERSISTENCE_BENCHMARK.md)):** Benchmarked WAL PRAGMAs and batch sizes in release mode (`dart build cli`) on 100K and 1M entries; configured `PRAGMA journal_mode = WAL`, `synchronous = NORMAL`, `wal_autocheckpoint = 4000`, `cache_size = -16384`, `temp_store = MEMORY`, and `busy_timeout = 5000`, with `batchSize = 2500`.
  - **Bounded Batched Writer & Incremental Aggregates ([`lib/core/scanner/batched_index_writer.dart`](../lib/core/scanner/batched_index_writer.dart)):** Implemented `BatchedIndexWriter` with a bounded queue + high/low water backpressure callbacks, long-lived prepared statements inside `BEGIN IMMEDIATE ... COMMIT` transactions, bounded `32,768`-entry LRU directory caches, idempotent `new - old` incremental `index_directory_aggregates` propagation up ancestor chains, and `pruneStaleEntriesWithAggregates` for verified complete scans.
  - **Checkpoint Frontier & Cooperative Yielding ([`lib/core/scanner/enumeration_models.dart`](../lib/core/scanner/enumeration_models.dart), [`lib/core/scanner/parallel_directory_enumerator.dart`](../lib/core/scanner/parallel_directory_enumerator.dart)):** Added `resumeDirectories` and lossless `pendingDirPaths` frontier emission (`inFlight + pending`), plus periodic event-loop yielding in single-worker mode for immediate `pause()`/`cancel()` responsiveness.
  - **Resumable Scan Coordinator ([`lib/core/scanner/persistent_scan_service.dart`](../lib/core/scanner/persistent_scan_service.dart)):** Implemented `PersistentScanService` / `DefaultPersistentScanService` coordinating `startScan`, `resumeScan`, `pause`, `resume`, `cancel`, and `listIncompleteSessions`. Preserves all entries and marks unseen entries/sessions visibly stale (`IndexFreshnessState.stale`, `is_stale = true`) on partial scans, permission failures, or cancellations, and marks disconnected drives offline (`is_online = false`) without deleting or marking files missing.
  - **Tests & 1M-File Verification ([`test/core/scanner/persistent_scan_service_test.dart`](../test/core/scanner/persistent_scan_service_test.dart)):** Added 8 tests covering WAL PRAGMAs, incremental aggregates, backpressure, idempotent checkpoint resume, pause/resume/cancel, permission-error staleness, offline drive preservation, and complete-scan pruning. 1M-file release benchmark (`1,021,001` entries + aggregates) completed in `28,924 ms` (`35,299 entries/s`) with `67.7 MiB` peak `VmHWM` (`+3.8 MiB` vs 100K's `63.9 MiB`).
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off `Implement batched database writing and incremental aggregate updates`.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 331 tests passing (including 8 new persistence & resumability tests).
- **Next:** Prompt 8 (incremental scanning).

## V3 Entry 8 — 2026-12-28 (Incremental Scanning & Watcher Reconciliation)

- **Status:** Implemented incremental scanning, Linux `inotify` filesystem notifications, validated move/rename identity tracking, and missed-event reconciliation (`SCN-09` to `SCN-11`, `IDX-12`) on `v3/develop`:
  - **`st_ctim` Support ([`lib/core/scanner/posix_lstat.dart`](../lib/core/scanner/posix_lstat.dart), [`lib/core/scanner/enumeration_models.dart`](../lib/core/scanner/enumeration_models.dart), [`lib/core/scanner/parallel_directory_enumerator.dart`](../lib/core/scanner/parallel_directory_enumerator.dart), [`lib/core/scanner/batched_index_writer.dart`](../lib/core/scanner/batched_index_writer.dart)):** Added `changedAtMs` (`st_ctim`) extraction in `PosixLstat` (Linux x86_64 `struct stat` offsets `104`/`112`) and persisted it to `index_entries.changed_at`.
  - **Linux Filesystem Watcher ([`lib/core/scanner/filesystem_watcher.dart`](../lib/core/scanner/filesystem_watcher.dart)):** Added pure-Dart `FilesystemWatcher` interface and `InotifyFilesystemWatcher` using non-recursive `Directory.watch()` per directory, enforcing `ProtectedLocationChecker`, symlink/mount-boundary guards, dynamic watch attachment on new subdirectories, `/proc/sys/fs/inotify/max_user_watches`-bounded watch caps, and overflow/budget/stream-loss `needsReconciliation` flagging.
  - **Incremental Refresh & Reconciliation ([`lib/core/scanner/incremental_scan_service.dart`](../lib/core/scanner/incremental_scan_service.dart)):** Added `IncrementalScanService` / `DefaultIncrementalScanService` supporting:
    - Zero-dirty fast path (`noChangesFastPath`) when watcher is healthy with no events.
    - Targeted watcher refresh (`targetedWatcher`) inspecting only dirty directories/subtrees proportionally to changed data.
    - Full tree reconciliation (`fullReconciliation`) for overflow, watcher loss, offline changes, and changes during a scan, without assuming directory `mtime` proves file contents are unchanged.
    - Validated `(device_id, inode)` move/rename detection for files and directories (preserving `index_entry_analysis` and updating descendant paths and `index_directory_aggregates`), while guarding against inode reuse (requiring matching kind, `logical_size_bytes`, and `modified_at`, plus hard-link path check) and invalidating stale analysis on inode reuse or content change.
    - Offline/disconnected volume preservation (`offlineVolume`) and partial-scan staleness without pruning.
  - **Tests ([`test/core/scanner/incremental_scan_service_test.dart`](../test/core/scanner/incremental_scan_service_test.dart)):** Added 10 tests covering no-change fast path, created files/nested dirs, modified files without directory `mtime` reliance, validated file & directory moves preserving `index_entry_analysis`, inode reuse guard, deleted entries, watcher overflow/budget loss/offline changes, changes during a scan, offline volume preservation, and proportional targeted refresh.
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off `Implement incremental scanning and watcher reconciliation`.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 341 tests passing (including 10 new incremental scanning & reconciliation tests).
- **Next:** Prompt 9 (progressive results and profiles).

## V3 Entry 9 — 2026-12-28 (Progressive Results, Resource Profiles, Priority & Lazy Analysis)

- **Status:** Implemented instant cached startup, streaming partial initial scans, resource profiles, user-visible priority scheduling, and lazy revalidated content/media analysis (`SCN-07`, `SCN-08`, `SCN-17`, `SCN-18`, `SCN-21`, `SCN-24`) on `v3/develop`:
  - **Resource Profiles & Persistence ([`lib/core/scanner/scan_resource_profile.dart`](../lib/core/scanner/scan_resource_profile.dart)):** Added `ScanResourceProfileConfig` for `lowPower`, `balanced` (default), and `maxSpeed` (governing worker concurrency, writer batch sizes/watermarks, cooperative background delays, and lazy analysis concurrency without hardcoded CPU percentage promises), plus `ScanProfilePreferenceStore` backed by `SettingsService`.
  - **Instant Startup, Streaming Partial Results & Priority ([`lib/core/scanner/index_scan_coordinator.dart`](../lib/core/scanner/index_scan_coordinator.dart)):** Added `IndexScanCoordinator` / `DefaultIndexScanCoordinator` with `ScanCompletenessState` and `IndexScanSnapshot`:
    - Immediately emits cached SQLite volume accounting and top directory aggregates on startup (`cachedRefreshing`) while running `IncrementalScanService.refresh` in the background (`SCN-07`).
    - Streams live `scanningPartial` snapshots during first/incomplete scans with explicit `"Partial results — scan in progress (not complete)"` labelling (`isComplete: false`, `isPartial: true`) until verified completion (`SCN-08`).
    - Coordinates `runUserVisibleTask` / `beginUserVisibleWork` / `endUserVisibleWork` to pause/defer background indexing while user-visible work runs, resuming automatically afterward (`SCN-21`).
  - **Lazy Analysis & Revalidated Fingerprint Reuse ([`lib/core/scanner/lazy_analysis_service.dart`](../lib/core/scanner/lazy_analysis_service.dart)):** Added `LazyAnalysisService` / `DefaultLazyAnalysisService` with pure-Dart FNV-1a `partialHash` and FIPS 180-4 `sha256`, plus injectable `LazyMediaAnalysisDelegate` for on-demand perceptual hashing, media dimensions/duration, and thumbnails (`SCN-17`). Revalidates `(deviceId, inode, logicalSizeBytes, modifiedAtMs, changedAtMs)` before reusing cached `index_entry_analysis` rows and guards against mid-read file modifications (`SCN-18`).
  - **Tests ([`test/core/scanner/scan_coordinator_and_profiles_test.dart`](../test/core/scanner/scan_coordinator_and_profiles_test.dart), [`test/core/scanner/lazy_analysis_service_test.dart`](../test/core/scanner/lazy_analysis_service_test.dart)):** Added 9 tests covering resource profiles, preference persistence, instant cached startup + background refresh, streaming partial results labelling, user-visible priority pausing/resuming background scans, lazy-only analysis, revalidated fingerprint reuse, inode-reuse rejection, and on-demand media/thumbnail delegation.
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off `Add checkpoints, resource profiles and background scheduling`.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 350 tests passing (including 9 new coordinator, profile, priority, and lazy analysis tests).
- **Next:** Prompt 10 (move features onto the shared index).

## V3 Entry 10 — 2026-12-28 (Consumer Migration, Release Benchmarks & Phase 1 Report)

- **Status:** Migrated all discovery consumers onto the V3 shared index (`CON-01`, `CON-02`, `SCN-02`), removed redundant `listSync` crawlers after parity tests passed, ran 10K/100K/1M release benchmarks + 100K UI frame benchmark, and wrote [`docs/PHASE_1_REPORT.md`](PHASE_1_REPORT.md):
  - **Shared Scanner & History:** Added [`SharedIndexStorageScanner`](../lib/features/dashboard/data/shared_index_storage_scanner.dart) backed by `DefaultIndexScanCoordinator` and `UnifiedIndexRepository` (persisting `scan_snapshots` from `index_directory_aggregates` for `LocalStorageTimelineService`), wired into [`lib/main.dart`](../lib/main.dart).
  - **Migrated Consumers:** Updated `LocalStorageExplorerService` (Explorer), `LocalSmartCleanupService` (Cleanup), `LocalDuplicateService` (Duplicates + `LazyAnalysisService`), `LocalFileInboxService` (Inbox), `LocalFastNavigationService` (Search), `LocalDeveloperRepoService` & `LocalDeveloperCacheService` (Projects), and `LinuxExternalDriveService` (Drives online/offline volume reconciliation, fixing early-return when 0 drives are mounted).
  - **Watcher Correctness Fix ([`lib/core/scanner/filesystem_watcher.dart`](../lib/core/scanner/filesystem_watcher.dart)):** Fixed `InotifyFilesystemWatcher` so `_watchBudgetExhausted` persists across `drainEvents()`, ensuring partial-coverage watchers always trigger `fullReconciliation` instead of missing newly created files.
  - **Parity & Regression Tests ([`test/core/scanner/shared_index_consumer_parity_test.dart`](../test/core/scanner/shared_index_consumer_parity_test.dart), [`test/core/scanner/incremental_scan_service_test.dart`](../test/core/scanner/incremental_scan_service_test.dart)):** Verified parity across all 8 consumers + `SharedIndexStorageScanner` and persistent watch-budget reconciliation.
  - **Benchmarks ([`benchmarks/v3_scanner_benchmark.dart`](../benchmarks/v3_scanner_benchmark.dart), [`benchmarks/v3_frame_benchmark.dart`](../benchmarks/v3_frame_benchmark.dart), [`docs/PHASE_1_REPORT.md`](PHASE_1_REPORT.md)):** Verified `correctnessVerified: true` at 10K, 100K, and 1M. Cached startup (`0.26 ms` vs `2,444.81 ms`), Explorer open (`0.33 ms` vs `5,317.62 ms`), and Search (`148.74 ms` vs `206.27 ms`) beat V3 targets at 1M; documented unmet 1M cold-scan (`128.40 s` due to `computeVolumeAccounting` streaming contention), 100K/1M watcher-cap fallback (`8,192` watch cap), and 100K UI frame-time (`372.72 ms` max due to UI-isolate SQLite writes).
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off the remaining Phase 1 tasks.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 352 tests passing.
- **Next:** STOP at Phase 1 exit gate for user approval before starting Phase 2.

## V3 Entry 11 — 2026-12-29 (Central Safety Policy, Read-Only Mode & Revalidation)

- **Status:** Implemented the central safety policy across all entry points (`SAF-01` to `SAF-05`, `SAF-14`, `SAF-15`) on `v3/develop`:
  - **Safety Policy & Models ([`lib/core/safety/safety_policy.dart`](../lib/core/safety/safety_policy.dart), [`lib/core/safety/safety_models.dart`](../lib/core/safety/safety_models.dart), [`lib/core/safety/safety.dart`](../lib/core/safety/safety.dart)):** Added `SafetyPolicy` / `DefaultSafetyPolicy` enforcing Read-Only mode (`safety_read_only_mode`), protected locations, explicit user approval for destructive personal-file operations (`SAF-04`, blocking `automation` unconditionally and unconfirmed requests), `PosixLstat` identity revalidation (`SAF-02`), symlink race checks, and destination containment verification.
  - **Expanded Protection Rules ([`lib/core/services/protected_location_checker.dart`](../lib/core/services/protected_location_checker.dart)):** Added `ProtectedLocationCategory.backup` (`~/Backups`, `/timeshift`, `/var/backups`, `storage_keeper/backups`) and `ProtectedLocationCategory.syncFolder` (`~/Dropbox`, `~/Google Drive`, `~/OneDrive`, `~/Nextcloud`, `~/ownCloud`, `~/Sync`, `~/Syncthing`, sync markers) alongside system, personal, hidden config, `.git`, and source/manifest protections.
  - **Metadata Preservation ([`lib/core/safety/posix_metadata_preserver.dart`](../lib/core/safety/posix_metadata_preserver.dart)):** Added `PosixMetadataPreserver` (`chmod` and `utimensat` via `libc` FFI with `dart:io` fallback) and wired it into cross-device copies in `SafeFileMover` and `DefaultSafeTrashService` (`SAF-05`).
  - **All Entry Points Enforced (`SAF-14`, `SAF-15`):** Wired `SafetyPolicy` into UI/core mutators (`DefaultSafeTrashService`, `SafeFileMover`, `LocalCleanupService`, `LocalUpdateService`), CLI (`HeadlessCliParser` `--read-only` + `HeadlessTaskRunner`), Automation (`LocalAutomationService`, `LocalAutoCareService`, `LocalSortingRuleService`), Labs (`LocalDeveloperCacheService`, `LocalGitMaintenanceService`, `LocalDependencyManagerService`), and `lib/main.dart`.
  - **Tests ([`test/core/safety/safety_policy_test.dart`](../test/core/safety/safety_policy_test.dart)):** Added 9 tests verifying all protected location categories, identity revalidation, symlink race & destination containment checks, explicit personal-file approval, POSIX metadata preservation, and Read-Only mode blocking across UI, CLI, Automation, and Labs.
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off `Implement central safety policy, read-only mode and operation revalidation`.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 361 tests passing.
- **Next:** Prompt 12 (transactional operations).

## V3 Entry 12 — 2026-12-29 (Shared Operation Pipeline & Fault-Injection Recovery)

- **Status:** Implemented the shared V3 transactional operation pipeline (`SAF-05` to `SAF-08`, `SAF-12`, `SAF-13`, `IDX-11`, `OPS-08`) on `v3/develop`:
  - **Schema v5 Durable Journals ([`lib/core/database/app_database_schema.dart`](../lib/core/database/app_database_schema.dart), [`lib/core/database/app_database.dart`](../lib/core/database/app_database.dart), [`lib/core/database/repositories/operation_journal_repository.dart`](../lib/core/database/repositories/operation_journal_repository.dart)):** Added `operation_journals` and `operation_journal_steps` tables with `OperationJournalRepository` / `SqliteOperationJournalRepository` for atomic plan/step persistence and startup interrupted-operation queries.
  - **10-Stage Operation Pipeline ([`lib/core/operations/operation_pipeline.dart`](../lib/core/operations/operation_pipeline.dart), [`lib/core/operations/operation_models.dart`](../lib/core/operations/operation_models.dart), [`lib/core/operations/operation_file_system.dart`](../lib/core/operations/operation_file_system.dart), [`lib/core/operations/operations.dart`](../lib/core/operations/operations.dart)):**
    - Executes versioned plan (`planVersion = 1`), safety/conflict/space checks, preview (`SAF-13` separating `potentialSavingsBytes`, `heldInRecoveryBytes`, and `actuallyReclaimedBytes`), explicit approval (`SAF-04`), identity revalidation (`SAF-02`), durable SQLite journaling (`SAF-07`), execution, cross-drive SHA-256 + size verification before source removal (`SAF-06`) with POSIX metadata preservation (`SAF-05`), `action_log`/`trash_index` recording, and index update (`IDX-11`).
    - Never overwrites conflicting destination or undo paths silently.
    - Batch undo (`SAF-08`) reverses supported moves, renames, and recoverable removals in reverse order, and refuses/reports honestly for irreversible operations (`purge`, `packageMaintenance`).
    - Startup recovery (`OPS-08`) detects interrupted operations, cleans up orphaned `.staging.*` files, promotes `copiedVerified` steps whose move already completed on disk, and supports clean resume or acknowledgement.
  - **Unified Index Updater ([`lib/core/operations/index_operation_updater.dart`](../lib/core/operations/index_operation_updater.dart)):** Updates `index_entries` and `index_directory_aggregates` on move, rename, trash, restore, purge, and batch undo (`IDX-11`).
  - **Recovery Safety Fixes ([`lib/core/services/safe_trash_service.dart`](../lib/core/services/safe_trash_service.dart)):** Enforced `SAF-12` in `purgeExpired` (never automatically purges recoverable personal files) and removed the 5,000-row cap in `getActuallyRecoveredBytes` (`SAF-13`).
  - **Tests ([`test/core/operations/operation_pipeline_test.dart`](../test/core/operations/operation_pipeline_test.dart), [`test/core/operations/operation_fault_injection_test.dart`](../test/core/operations/operation_fault_injection_test.dart)):** Added 26 tests covering all 10 pipeline stages, `SAF-05`, `SAF-06`, `SAF-08`, `SAF-12`, `SAF-13`, `IDX-11`, `OPS-08`, crash fault-injection at all 13 journal boundaries and 5 write boundaries, plus `ENOSPC` (disk full), `EACCES` (permission denied), and `ENODEV` (drive disconnect).
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off `Implement transactional journals, recoverable steps and batch undo`.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 387 tests passing (including 26 new operation pipeline & fault-injection tests).
- **Next:** Prompt 13 (scheduler and migrating mutators).

## V3 Entry 13 — 2026-12-29 (Global Operation Scheduler & Mutator Pipeline Consolidation)

- **Status:** Implemented the global operation scheduler, mid-operation drive disconnection detection, unified progress/logging/errors, three-number space accounting widget, and routed all file mutators through `OperationPipeline` (`OPS-02`, `OPS-03`, `SAF-09`, `SAF-10`, `CON-03`, `CON-08`) on `v3/develop`:
  - **Global Operation Scheduler ([`lib/core/operations/operation_scheduler.dart`](../lib/core/operations/operation_scheduler.dart), [`lib/core/operations/operation_models.dart`](../lib/core/operations/operation_models.dart)):** Added `OperationScheduler` / `DefaultOperationScheduler` with `OperationPriority` (`userImmediate`, `userBatch`, `background`), path-overlap conflict queuing (`SAF-09`, `OPS-03`), cooperative pause/resume where supported (`OPS-02`), cancellation at safe step boundaries only, and broadcast `progressStream` + structured `logStream` / `recentLogs` (`CON-08`).
  - **Mid-Operation Drive Disconnect Detection ([`lib/core/operations/operation_file_system.dart`](../lib/core/operations/operation_file_system.dart), [`lib/core/operations/operation_pipeline.dart`](../lib/core/operations/operation_pipeline.dart)):** Added `VolumePresenceChecker` (`LinuxVolumePresenceChecker`) and `OperationExecutionControl` to `OperationPipeline.executePlan` / `resumeInterruptedOperation`, stopping remaining steps cleanly on volume disconnect (`SAF-10`) without deleting offline index records (`IDX-10`).
  - **Mutator Consolidation & Retirement (`CON-03`):**
    - Wired `SqliteOperationJournalRepository`, `SqliteIndexOperationUpdater`, `DefaultOperationPipeline`, and `DefaultOperationScheduler` in [`lib/main.dart`](../lib/main.dart) and [`lib/features/automation/data/headless_task_runner.dart`](../lib/features/automation/data/headless_task_runner.dart).
    - Routed [`DefaultSafeTrashService`](../lib/core/services/safe_trash_service.dart), [`SafeFileMover`](../lib/core/services/safe_file_mover.dart), [`LocalFileManagerIntegrationService`](../lib/core/services/file_manager_integration_service.dart), and [`LocalFolderTargetService`](../lib/features/media_review/data/local_folder_target_service.dart) through `OperationPipeline` + `OperationScheduler`, retiring their independent `_moveFileSafely` / `_executeMove` / direct `File.delete()` mutators after parity verification.
    - Propagated `SafetyEntryPoint.labs` from [`LocalDeveloperCacheService`](../lib/features/developer/data/local_developer_cache_service.dart) into `SafeTrashService.moveToHolding`.
  - **Three-Number Space Accounting (`SAF-13`):** Added [`SpaceAccountingStrip`](../lib/core/widgets/space_accounting_strip.dart) and clarified Recovery-held accounting in [`InboxSwipeReviewPage`](../lib/features/file_inbox/ui/inbox_swipe_review_page.dart).
  - **Tests ([`test/core/operations/operation_scheduler_test.dart`](../test/core/operations/operation_scheduler_test.dart), [`test/core/operations/mutator_pipeline_parity_test.dart`](../test/core/operations/mutator_pipeline_parity_test.dart)):** Added 9 tests covering priority scheduling, ancestor/descendant path conflict queuing, cooperative pause/resume, safe-boundary cancellation, mid-operation drive disconnect, and parity across `DefaultSafeTrashService`, `SafeFileMover`, `LocalFileManagerIntegrationService`, Labs, and Automation.
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off `Add global operation scheduling, priorities and conflict prevention`.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 396 tests passing.
- **Next:** Prompt 14 (authentication design).

## V3 Entry 14 — 2026-12-29 (Restricted Linux Maintenance Helper, Polkit Session & Auth Consolidation)

- **Status:** Designed and implemented the Phase 2 Linux privilege & authentication architecture (`AUTH-01`–`AUTH-14`, `CON-07`) on `v3/develop`:
  - **Authentication Design ([`docs/V3_AUTH_DESIGN.md`](V3_AUTH_DESIGN.md)):** Documented all 9 `pkexec` prompt paths in `LocalUpdateService`, explained why Polkit `auth_admin_keep` alone cannot share approval across action IDs or support app-controlled timeouts/revocation/plan-scope binding, and specified the restricted root-owned D-Bus helper + Polkit `auth_admin` gate + threat model.
  - **Restricted Root Helper & Packaging ([`packaging/helper/storium-maintenance-helper`](../packaging/helper/storium-maintenance-helper), [`packaging/helper/io.github.omkarkamat.storium.policy`](../packaging/helper/io.github.omkarkamat.storium.policy), [`packaging/helper/io.github.omkarkamat.storium.Maintenance.conf`](../packaging/helper/io.github.omkarkamat.storium.Maintenance.conf), [`packaging/helper/io.github.omkarkamat.storium.Maintenance.service`](../packaging/helper/io.github.omkarkamat.storium.Maintenance.service), [`packaging/helper/storium-maintenance.service`](../packaging/helper/storium-maintenance.service), [`packaging/deb/build_deb.sh`](../packaging/deb/build_deb.sh)):** Implemented typed operation IDs (`apt.refresh`, `apt.upgrade`, `apt.autoremove`, `apt.clean`, `snap.refresh`, `snap.remove_revision`, `flatpak.update`, `flatpak.uninstall_unused`, `logs.prune_rotated`, `crash.prune_reports`, `system.reboot`) with fail-closed validation, D-Bus peer identity verification (`UID`, `PID`, `/proc/<pid>/stat` `starttime`, `logind` session), in-memory bounded sessions, revocation on manual lock / `NameOwnerChanged` / `logind` screen lock, symlink-safe `/var/log` and `/var/crash` pruning (`O_NOFOLLOW`), and `.deb` packaging rules.
  - **Pure-Dart Auth & Restricted Adapter Layer ([`lib/core/auth/`](../lib/core/auth/auth.dart)):** Added `DbusSystemClient` / `DbusWireCodec` (persistent UNIX socket D-Bus client with zero new `pubspec.yaml` dependencies), `DbusPrivilegedMaintenanceAdapter`, `PkexecFallbackAdapter`, `DefaultAdminSessionService` (supporting `perSession`, `perBatch`, and `perOperation` modes, inactivity timeouts `5`/`15`/`30`/`60` min, screen-lock revocation, Auto Care `isBackgroundAutomation` isolation, and safe fallback), and `isRunningAsRoot` runtime guard in [`lib/main.dart`](../lib/main.dart).
  - **Updates & Settings Integration ([`lib/features/updates/data/local_update_service.dart`](../lib/features/updates/data/local_update_service.dart), [`lib/features/updates/ui/updates_controller.dart`](../lib/features/updates/ui/updates_controller.dart), [`lib/features/updates/ui/updates_page.dart`](../lib/features/updates/ui/updates_page.dart), [`lib/features/settings/ui/settings_controller.dart`](../lib/features/settings/ui/settings_controller.dart), [`lib/features/settings/ui/settings_page.dart`](../lib/features/settings/ui/settings_page.dart), [`lib/main.dart`](../lib/main.dart)):** Routed all privileged APT, Snap, log/crash cleanup, and reboot operations through `AdminSessionService` + `MaintenancePlan`; added `"Admin session active"` / `"Lock now"` banner in Maintain and Administrator Session preferences in Settings.
  - **Tests ([`test/core/auth/admin_session_service_test.dart`](../test/core/auth/admin_session_service_test.dart), [`test/helper/test_storium_maintenance_helper.py`](../test/helper/test_storium_maintenance_helper.py)):** Added 7 Dart tests + 8 Python helper unit tests covering D-Bus wire codec, session reuse, batch/per-op modes, inactivity & hard-max expiry, manual lock, screen-lock/disconnect revocation, scope changes, package lock error preservation, Auto Care isolation, root-UID guard, cancelled/missing-agent/fallback handling, spoofed caller, cross-user & PID-reuse rejection, argument injection (APT, Snap, system Flatpak), and symlink-safe pruning.
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off the remaining Phase 2 authentication & restricted adapter items.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 403 tests passing.
  - `python3 test/helper/test_storium_maintenance_helper.py -v`: all 8 tests passing.
- **Next:** STOP at Phase 2 exit gate for security review before Phase 3 (Desktop UI shell & workspace consolidation).

## V3 Entry 15 — 2026-12-29 (Desktop Shell Rebuild & Shared Building Blocks)

- **Status:** Rebuilt the desktop navigation shell and shared UI building blocks (`UI-01` to `UI-03`, `UI-05`, `UI-08`) on `v3/develop`:
  - **Strictly Six Top-Level Destinations (`UI-01`, Spec §2):** Removed `V2Destination.labs` and sidebar pinning from [`lib/app/shell/v2_destination.dart`](../lib/app/shell/v2_destination.dart) and [`lib/app/shell/app_sidebar.dart`](../lib/app/shell/app_sidebar.dart) (`Home`, `Storage`, `Organise`, `Maintain`, `Activity`, `Settings` only). Kept every V2 workflow reachable by pushing `LabsPage` via `Settings` ("Open Labs"), `Alt+Shift+L`, and `Ctrl+K`, and updated [`lib/features/labs/ui/labs_page.dart`](../lib/features/labs/ui/labs_page.dart) accordingly.
  - **Collapsible Navigation & Remembered Layout/Window/View Preferences (`UI-02`, `UI-05`):** Added pure-Dart [`WorkspacePreferencesService`](../lib/core/services/workspace_preferences_service.dart) (`DefaultWorkspacePreferencesService`) and [`WindowGeometryBridge`](../lib/core/services/window_geometry_bridge.dart) (`MethodChannelWindowGeometryBridge` + `storage_keeper/window_geometry` channel in [`linux/runner/my_application.cc`](../linux/runner/my_application.cc)). Updated [`V2Sidebar`](../lib/app/shell/app_sidebar.dart) with collapsible rail mode (`68px` vs `224px`), `Ctrl+B` shortcut, tooltips, and reduced-motion awareness, wired into [`AppShell`](../lib/app/shell/app_shell.dart), [`StorageKeeperApp`](../lib/app/app.dart), and [`lib/main.dart`](../lib/main.dart).
  - **Resizable Panels & Shared Components (`UI-02`, `UI-03`, `UI-08`):** Added [`ResizableSplitPane`](../lib/core/widgets/resizable_split_pane.dart) (wired into [`StorageExplorerPage`](../lib/features/storage/ui/storage_explorer_page.dart) with persisted `'storage_preview'` ratio), [`SelectionController`](../lib/core/widgets/selection_controller.dart), [`AppToolbar`](../lib/core/widgets/app_toolbar.dart), [`FileGridTile`](../lib/core/widgets/file_grid_tile.dart), [`SelectableCollectionView`](../lib/core/widgets/selectable_collection_view.dart) (delegated from [`SelectableListView`](../lib/core/widgets/selectable_list_view.dart)), [`DisclosureSection`](../lib/core/widgets/disclosure_section.dart), and `isDividerBefore` support in [`AppContextMenuItem`](../lib/core/widgets/app_context_menu.dart).
  - **Tests & Goldens:** Updated [`test/app/shell/v2_navigation_test.dart`](../test/app/shell/v2_navigation_test.dart) and `V2Sidebar` goldens, and added [`test/core/services/workspace_preferences_service_test.dart`](../test/core/services/workspace_preferences_service_test.dart) and [`test/core/widgets/v3_shared_components_test.dart`](../test/core/widgets/v3_shared_components_test.dart).
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off `Implement redesigned shell and existing destination layout` and `Build shared file list/grid, toolbar, context menus and selection`.
- **Limitations:** Window geometry persistence is wired end-to-end via GTK `configure-event`/`window-state-event` and `storage_keeper/window_geometry`, but interactive window-manager resize/maximize behaviour was verified via Linux debug build compilation and unit/widget tests rather than a live display server session.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 411 tests passing.
  - `flutter build linux --debug --no-pub`: built `build/linux/x64/debug/bundle/storage_keeper` cleanly.
- **Next:** Prompt 17 (operation centre).

## V3 Entry 16 — 2026-12-29 (Global Operation Centre & Recovery in Activity)

- **Status:** Built the Global Operation Centre inside Activity (`OPS-01`, `OPS-02`, `OPS-04` to `OPS-07`, `OPS-09`, `UI-07`) on `v3/develop`:
  - **Unified Operation Centre & Non-blocking Indicators (`OPS-01`, `OPS-02`, `OPS-07`, `UI-07`):**
    - Extended [`OperationScheduler`](../lib/core/operations/operation_scheduler.dart) (`DefaultOperationScheduler`) with `pauseOperation`, `resumeOperation`, and `cancelOperation` by operation ID plus live progress metadata on [`ScheduledOperationSnapshot`](../lib/core/operations/operation_scheduler.dart).
    - Upgraded [`ActivityController`](../lib/features/activity/ui/activity_controller.dart), [`LiveOperationsCard`](../lib/features/activity/ui/operation_centre_panel.dart), and [`ActivityPage`](../lib/features/activity/ui/activity_page.dart) to aggregate active/queued scans, cleanup, organisation, and maintenance operations with progress bars, Pause/Resume (where supported), Cancel, queued states, affected paths, errors, and recent outcomes.
    - Added [`_NonBlockingOperationsStrip`](../lib/app/shell/app_shell.dart) in [`AppShell`](../lib/app/shell/app_shell.dart) so active tasks remain visible and controllable without blocking modal progress dialogs.
  - **Searchable, Grouped History & Batch Undo (`OPS-04`, `OPS-06`, `OPS-07`):**
    - Added `batchUndo` to [`ActivityService`](../lib/features/activity/domain/activity_service.dart) and [`LocalActivityService`](../lib/features/activity/data/local_activity_service.dart), plus `affectedFiles`, `errorMessage`, and `outcomeSummary` on [`ActivityItem`](../lib/features/activity/domain/activity_models.dart).
    - Added live search, date-grouped history (`Today`, `Yesterday`, `This week`, `Earlier`), and batch undo selection in [`ActivityPage`](../lib/features/activity/ui/activity_page.dart).
  - **Recovery Integrated into Activity (`OPS-05`, `OPS-06`):**
    - Added the `Operations & History` / `Recovery` tab switcher in [`ActivityPage`](../lib/features/activity/ui/activity_page.dart), routed `FastNavigationActionKind.openRecovery` and `FastNavigationScreenTarget.recovery` in [`AppShell`](../lib/app/shell/app_shell.dart) to Activity's Recovery tab, and removed the Recovery segment from [`StorageExplorerPage`](../lib/features/storage/ui/storage_explorer_page.dart).
    - Updated [`RecoveryView`](../lib/features/storage/ui/recovery_view.dart) to group Recovery history by date, remove the automatic retention dropdown, and show explicit `Empty Recovery` / `Delete permanently` only (`"Nothing purges Recovery automatically"`).
  - **Consolidated, Actionable Notifications (`OPS-09`) & Admin Session Strip:**
    - Added [`ConsolidatedNotificationFeed`](../lib/core/services/notification_service.dart) on [`LocalDesktopNotificationService`](../lib/core/services/notification_service.dart) to merge repeated notifications by category with occurrence counts and destination actions, rendered via [`ConsolidatedNotificationsCard`](../lib/features/activity/ui/operation_centre_panel.dart).
    - Added [`AdminSessionStatusStrip`](../lib/features/activity/ui/operation_centre_panel.dart) in Activity showing active/locked session state and `Lock now`.
  - **Tests:** Added unit and widget tests in [`test/core/operations/operation_scheduler_test.dart`](../test/core/operations/operation_scheduler_test.dart), [`test/core/services/consolidated_notification_feed_test.dart`](../test/core/services/consolidated_notification_feed_test.dart), and [`test/features/activity/activity_page_test.dart`](../test/features/activity/activity_page_test.dart).
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off `Implement global operation centre interface` and `Integrate Recovery into Activity`.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 414 tests passing.
  - `flutter build linux --debug --no-pub`: built `build/linux/x64/debug/bundle/storage_keeper` cleanly.
- **Next:** Prompt 18 (keyboard, themes and states).

## V3 Entry 17 — 2026-12-29 (Desktop Polish: Keyboard, Accessibility, Themes & Destination States)

- **Status:** Completed Phase 3 desktop polish (`UI-04`, `UI-06`, `UI-09`) on `v3/develop`:
  - **Keyboard Navigation & `Ctrl+K` Shared Actions (`UI-04`):**
    - Extended `FastNavigationActionKind` and [`LocalFastNavigationService`](../lib/features/fast_navigation/data/local_fast_navigation_service.dart) with shared shell actions (`toggleSidebar`, `refreshCurrent`, `openActivity`, `openSettings`, `openPlaces`) and wired them in [`AppShell`](../lib/app/shell/app_shell.dart).
    - Added `F5` / `Ctrl+R` (refresh current destination with non-blocking `showAppToast` feedback) and `Ctrl+,` (jump to Settings) alongside `Ctrl+K`, `Ctrl+B`, `Alt+1..6`, and `Alt+Shift+L`.
    - Added `Semantics` labels for the search input and result rows in [`CommandPaletteDialog`](../lib/features/fast_navigation/ui/command_palette_dialog.dart), plus `focusColor` on sidebar items in [`V2Sidebar`](../lib/app/shell/app_sidebar.dart).
  - **Light/Dark Themes, Contrast, Scalable Text & Reduced Motion (`UI-06`):**
    - Enhanced [`AppTheme`](../lib/core/theme/app_theme.dart) with explicit `focusColor`, `hoverColor`, `SegmentedButtonThemeData`, `ChipThemeData`, and `ListTileThemeData` for clear keyboard focus rings and consistent contrast in both light and dark modes.
    - Propagated `MediaQuery.disableAnimationsOf(context)` to [`FileRow`](../lib/core/widgets/file_row.dart), [`ResizableSplitPane`](../lib/core/widgets/resizable_split_pane.dart), [`RecommendationCard`](../lib/core/widgets/recommendation_card.dart), [`StorageCategoryOverviewBar`](../lib/features/storage/ui/storage_category_overview_bar.dart), [`FileInboxRow`](../lib/features/file_inbox/ui/file_inbox_row.dart), and [`SettingsPage`](../lib/features/settings/ui/settings_page.dart) (`Scrollable.ensureVisible`).
  - **Empty, Loading, Disconnected & Error States (`UI-09`):**
    - Added `EmptyState.loading`, `EmptyState.error`, and `EmptyState.disconnected` variants with accessible `Semantics` (`liveRegion: isLoading || isError`) in [`EmptyState`](../lib/core/widgets/empty_state.dart).
    - Wired `errorMessage` + `hasConnectedSources` in [`HomeController`](../lib/features/dashboard/ui/home_controller.dart) and consistent loading/disconnected/error+retry states across [`HomePage`](../lib/features/dashboard/ui/home_page.dart), [`StorageExplorerPage`](../lib/features/storage/ui/storage_explorer_page.dart), [`FileInboxPage`](../lib/features/file_inbox/ui/file_inbox_page.dart), [`UpdatesPage`](../lib/features/updates/ui/updates_page.dart), [`ActivityPage`](../lib/features/activity/ui/activity_page.dart), and [`SettingsPage`](../lib/features/settings/ui/settings_page.dart).
  - **Harmless vs Destructive Confirmations:** Verified harmless actions (refresh, snooze/dismiss, keep in place, sidebar toggle) use non-blocking `showAppToast` feedback while destructive operations (Move to Recovery, Empty Recovery, Delete permanently, Restart) retain explicit confirmation dialogs.
  - **Visual & Accessibility Suite:** Added [`test/core/widgets/visual_accessibility_suite_test.dart`](../test/core/widgets/visual_accessibility_suite_test.dart) covering light/dark themes at compact `960x640`, `2.0x` text scaling, keyboard-only navigation, `Ctrl+K` shared actions, screen reader `Semantics`, reduced motion, and destination states.
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off `Improve keyboard navigation, accessibility and workspace persistence`.
- **Phase 3 Exit Gate:**
  - Existing V2 workflows accessible via redesigned 6-destination navigation (`Home`, `Storage`, `Organise`, `Maintain`, `Activity`, `Settings`, plus `Places` and `Labs` via Settings/palette).
  - Active tasks visible and non-blocking via `_NonBlockingOperationsStrip` and Activity's `Operations & History`.
  - Consistent controls, keyboard shortcuts, reduced-motion, contrast/semantics, and safe confirmation semantics verified.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 422 tests passing.
  - `flutter build linux --debug --no-pub`: built `build/linux/x64/debug/bundle/storage_keeper` cleanly.
- **Next:** STOP at Phase 3 exit gate for user approval before Phase 4 (Storage intelligence).

## V3 Entry 18 — 2026-12-29 (Interactive Storage Treemap, Filters & Space Accounting)

- **Status:** Implemented the interactive Storage Treemap (`EXP-01` to `EXP-07`) on `v3/develop` reading from the shared index (`UnifiedIndexRepository` + `IndexScanSessionRepository`):
  - **Squarified Treemap & 1M-File Smoothness ([`lib/features/storage/domain/treemap_layout.dart`](../lib/features/storage/domain/treemap_layout.dart), [`lib/features/storage/ui/storage_treemap_view.dart`](../lib/features/storage/ui/storage_treemap_view.dart)):** Added pure-Dart `SquarifiedTreemapLayout` computing proportional areas from `index_directory_aggregates` and entries (`EXP-01`) with tail aggregation (`maxTiles = 48`) and a `CustomPainter`-backed `StorageTreemapView` for sub-millisecond layout and smooth interaction even with 1,000,000 indexed files.
  - **Drill-Down, Breadcrumbs & List Synchronisation ([`lib/features/storage/ui/storage_explorer_page.dart`](../lib/features/storage/ui/storage_explorer_page.dart), [`lib/features/storage/ui/storage_explorer_controller.dart`](../lib/features/storage/ui/storage_explorer_controller.dart)):** Added `Split` / `Treemap` / `List` layout modes in Explorer; selecting a tile highlights and scrolls the ordinary file list in sync (`EXP-03`), while double-clicking or clicking `Open` on a folder drills down and updates breadcrumbs (`EXP-02`).
  - **Counts, Sizes, Metadata & Filters ([`lib/features/storage/ui/explorer_preview_panel.dart`](../lib/features/storage/ui/explorer_preview_panel.dart), [`lib/core/database/models/unified_index_models.dart`](../lib/core/database/models/unified_index_models.dart), [`lib/core/database/repositories/unified_index_repository.dart`](../lib/core/database/repositories/unified_index_repository.dart)):** Extended `ExplorerPreviewPanel` and the treemap info bar to show counts, sizes, share of view, category, and modified date for both selected files and folders (`EXP-04`); added `ExplorerSizeFilter`, `ExplorerAgeFilter`, `StorageCategory`, and `locationFilter` (`pathPrefix` / `maxLogicalSizeBytes` / `minModifiedAt` in SQLite keyset queries) (`EXP-05`).
  - **Review Workflow Integration ([`lib/features/storage/data/local_storage_explorer_service.dart`](../lib/features/storage/data/local_storage_explorer_service.dart), [`lib/app/shell/app_shell.dart`](../lib/app/shell/app_shell.dart)):** Added `collectFilesForReview` and wired selected files/folders into **Swipe Review**, **File Inbox (Organise)**, and **Smart Cleanup** from the treemap info bar, inspector panel, and right-click context menu (`EXP-06`).
  - **Honest Space Accounting ([`lib/features/storage/ui/storage_space_accounting_bar.dart`](../lib/features/storage/ui/storage_space_accounting_bar.dart), [`lib/main.dart`](../lib/main.dart)):** Added `StorageSpaceBreakdown` and `StorageSpaceAccountingBar` clearly separating **Indexed**, **Inaccessible** (`skippedCount` unreadable locations), **Unaccounted** (`usedBytes - volumeIndexedBytes`), and **Free** space (`EXP-07`).
  - **Tests ([`test/features/storage/treemap_layout_test.dart`](../test/features/storage/treemap_layout_test.dart), [`test/features/storage/storage_treemap_unified_index_test.dart`](../test/features/storage/storage_treemap_unified_index_test.dart), [`test/features/storage/storage_treemap_widget_test.dart`](../test/features/storage/storage_treemap_widget_test.dart)):** Added unit, 1,000,000-file SQLite shared-index, and widget tests covering `EXP-01` to `EXP-07`.
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off `Interactive treemap with drill-down and list synchronisation`.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 427 tests passing.
  - `flutter build linux --debug --no-pub`: built `build/linux/x64/debug/bundle/storage_keeper` cleanly.
- **Next:** Prompt 20 (snapshot comparison).

## V3 Entry 19 — 2026-12-29 (Snapshot Comparison & Historical Delta Attribution)

- **Status:** Implemented V3 compact historical snapshots and arbitrary two-snapshot comparison (`SNP-01` to `SNP-06`) on `v3/develop`:
  - **Compact Snapshot Persistence (`SNP-01`, Schema v6):** Added `storage_snapshots` and `storage_snapshot_files` in [`AppDatabaseSchema`](../lib/core/database/app_database_schema.dart) / [`AppDatabase`](../lib/core/database/app_database.dart) (`currentVersion = 6`), [`StorageSnapshotRecord`](../lib/core/database/models/storage_snapshot_record.dart), and [`SqliteStorageSnapshotsRepository`](../lib/core/database/repositories/storage_snapshots_repository.dart). Updated [`SharedIndexStorageScanner`](../lib/features/dashboard/data/shared_index_storage_scanner.dart) to record compact V3 snapshots (bounded notable file records + folder & category summaries + `skippedCount` / `isStale`) alongside legacy `scan_snapshots`.
  - **Comparison Engine & Honest Aggregate Gating (`SNP-02` to `SNP-05`):** Upgraded [`StorageTimelineService`](../lib/features/storage/domain/storage_timeline_service.dart), [`storage_timeline_models.dart`](../lib/features/storage/domain/storage_timeline_models.dart), and [`LocalStorageTimelineService`](../lib/features/storage/data/local_storage_timeline_service.dart) to compare any two snapshots by volume, folder, and category; surface `addedFiles`, `removedFiles`, and `grownFiles` **only** when both compared snapshots are `detailed` (returning `SnapshotFileDetailStatus.aggregateOnly` with empty file lists and an honest notice for compacted or legacy V2 snapshots); compute `largestContributors`; and check `existsCurrently` via `SnapshotPathExistenceChecker`.
  - **Configurable Retention, Data Health & Explorer Navigation (`SNP-05`, `SNP-06`):** Added [`SnapshotRetentionPolicy`](../lib/features/storage/domain/snapshot_retention_policy.dart) and [`LocalSnapshotRetentionService`](../lib/features/storage/data/local_snapshot_retention_service.dart) (configurable `detailedRetentionDays`, `maxRetentionDays`, `autoCompact`, and manual compaction/pruning). Updated [`StorageTimelineController`](../lib/features/storage/ui/storage_timeline_controller.dart), [`StorageTimelineView`](../lib/features/storage/ui/storage_timeline_view.dart), [`StorageExplorerController`](../lib/features/storage/ui/storage_explorer_controller.dart) (`navigateToFile`), [`StorageExplorerPage`](../lib/features/storage/ui/storage_explorer_page.dart), and [`lib/main.dart`](../lib/main.dart) with volume/snapshot pickers, stale/inaccessible data health banners, retention settings dialog, and direct Explorer navigation for existing paths.
  - **Tests:** Extended [`test/features/storage/local_storage_timeline_service_test.dart`](../test/features/storage/local_storage_timeline_service_test.dart) and [`test/features/storage/storage_timeline_view_test.dart`](../test/features/storage/storage_timeline_view_test.dart) covering `SNP-01` to `SNP-06`.
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off `Snapshot comparison and historical delta attribution`.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 430 tests passing.
  - `flutter build linux --debug --no-pub`: built `build/linux/x64/debug/bundle/storage_keeper` cleanly.
- **Next:** Prompt 21 (application-aware cleanup).

## V3 Entry 20 — 2026-12-29 (Application-Aware Smart Cleanup)

- **Status:** Upgraded Smart Cleanup (`CLN-01` to `CLN-10`) on `v3/develop` using the shared index, shared operation pipeline, and unified administrator session:
  - **Application-Aware Cache & State Separation (`CLN-01`, `CLN-02`, `CLN-05`):** Added [`AppAwareCleanupCatalog`](../lib/features/storage/data/app_aware_cleanup_catalog.dart) and [`LinuxInstalledAppDetector`](../lib/features/storage/data/app_aware_cleanup_catalog.dart) to recognise supported application caches (browsers, VS Code/VSCodium, JetBrains, Flatpak, Snap, desktop thumbnails, dev caches) as `Regenerable`, separate important application state (profiles, bookmarks, logins, settings, Flatpak `data`/`config`) into `Protected`, and surface potentially abandoned app data in `Needs review` for manual review.
  - **Installers, Incomplete Downloads, Temp Files & Native Package Artifacts (`CLN-03`, `CLN-04`, `CLN-10`):** Extended [`LocalSmartCleanupService`](../lib/features/storage/data/local_smart_cleanup_service.dart) and [`smart_cleanup_models.dart`](../lib/features/storage/domain/smart_cleanup_models.dart) to surface old installers, incomplete downloads (`.part`, `.crdownload`, `.download`, `.partial`, `.aria2`, `.opdownload`), and temporary files under `Installers & temp`, plus native package manager artifacts via `UpdateService.scanPostUpdateCleanup()` and `UpdateService.runPostUpdateCleanup()` (routed through `AdminSessionService` when administrator authorisation is required).
  - **Active Process & File Protection (`CLN-06`):** Added [`ActiveRuntimeDetector`](../lib/features/storage/data/active_runtime_detector.dart) (`LinuxActiveRuntimeDetector`) inspecting `/proc` processes, active dev working directories, and app lock files (`SingletonLock`) so caches, build outputs, and files belonging to running apps or active dev processes are classified as `Protected` (`isProtectedByActiveProcess: true`).
  - **Consequences, Deduplicated Plan & Measured Reclaimed Space (`CLN-07`, `CLN-08`, `CLN-09`):** Added `buildCleanupPlan` and `executeCleanupPlan` on [`SmartCleanupService`](../lib/features/storage/domain/smart_cleanup_service.dart) with path + parent-child subsumption deduplication, plain-language consequence/regeneration notes, explicit approval enforcement, shared [`OperationPipeline`](../lib/core/operations/operation_pipeline.dart) / [`OperationScheduler`](../lib/core/operations/operation_scheduler.dart) execution for recoverable items, and pre/post `DiskSpaceProvider` measurement separating `heldInRecoveryBytes` from `actuallyReclaimedBytes`.
  - **Controller, View & Wiring ([`smart_cleanup_controller.dart`](../lib/features/storage/ui/smart_cleanup_controller.dart), [`smart_cleanup_view.dart`](../lib/features/storage/ui/smart_cleanup_view.dart), [`lib/main.dart`](../lib/main.dart)):** Unified preview/approval into `_CleanupPlanApprovalDialog` and added `_ExecutionResultBanner` reporting Recovery vs actual reclaimed disk space.
  - **Tests:** Extended [`test/features/storage/local_smart_cleanup_service_test.dart`](../test/features/storage/local_smart_cleanup_service_test.dart) and [`test/features/storage/smart_cleanup_view_test.dart`](../test/features/storage/smart_cleanup_view_test.dart) covering `CLN-01` to `CLN-10`.
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off `Application-aware Smart Cleanup and deduplicated previews`.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 431 tests passing.
  - `flutter build linux --debug --no-pub`: built `build/linux/x64/debug/bundle/storage_keeper` cleanly.
- **Next:** Prompt 22 (duplicate engine).

## V3 Entry 21 — 2026-12-29 (Optimised Exact Duplicate & Photo Similarity Engine)

- **Status:** Optimised the duplicate detection engine (`DUP-01` to `DUP-05`, `DUP-10`, `DUP-11`) on `v3/develop` without modifying UI screens:
  - **Multi-Orientation & Visually Tolerant Perceptual Matching ([`PerceptualHasher`](../lib/features/cleanup/data/perceptual_hash.dart), [`PhotoFingerprint`](../lib/features/cleanup/domain/duplicate_models.dart)):** Upgraded `fingerprintsFromPixels` to compute `0°`, `90°`, `180°`, and `270°` bidirectional `dHash` + `dHashVertical` and a `4x4` RGB `colorSignature` from a single `32x32` area-downsampled pass; upgraded `_hashWithFfmpeg` to decode `32x32` RGB24 concurrently with `ffprobe` so JPEG/WebP/HEIC/BMP/TIFF images use the exact same perceptual pipeline as PNGs; upgraded `combinedSimilarity` with fast integer rotation pre-filtering and brightness/contrast-normalized `4x4` color pattern + mean color scoring.
  - **Revalidated Cached Fingerprint Reuse (`DUP-05`):** Added `v2:` fingerprint serialization (`encodeFingerprint` / `tryDecodeFingerprint`), implemented [`PerceptualMediaAnalysisDelegate`](../lib/features/cleanup/data/perceptual_media_analysis_delegate.dart), and wired it into `DefaultLazyAnalysisService` in [`lib/main.dart`](../lib/main.dart) so [`LocalDuplicateService`](../lib/features/cleanup/data/local_duplicate_service.dart) reuses valid cached `partialHash`, `sha256`, `perceptualHash`, and `mediaWidth`/`mediaHeight` after identity revalidation (`sizeBytes`, `mtime`, `inode`, `deviceId`, `changedAt`), decoding only uncached/stale images in a background `Isolate.run`.
  - **Pre-Modification Revalidation & Exact/Similar Separation (`DUP-01` to `DUP-03`, `DUP-10`, `DUP-11`):** Recorded scanned candidate identity, SHA-256, and exact-group peers during `scanDuplicates`, and updated `moveToSafeTrash` to revalidate on-disk identity, SHA-256 (when recorded), and at least one intact surviving exact peer right before moving any file to Safe Trash. Kept `exactGroups` and `similarPhotoGroups` strictly separate with no automatic removal of similar photos.
  - **Tests & Benchmarks ([`test/features/cleanup/duplicates_test.dart`](../test/features/cleanup/duplicates_test.dart)):** Added tests for 90°/180°/270° rotated and brightness/contrast/warm-tinted photos, false-positive rejection, `moveToSafeTrash` pre-removal revalidation, `LazyAnalysisService` cached fingerprint reuse/invalidation, and a fixture benchmark (cold scan `87ms`, warm cached scan `15ms`, 1,000-photo clustering `253ms`, 100% precision/recall on 10 exact + 10 partial-collision + 4x4 similar + 8 unrelated fixtures).
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off `Optimise exact duplicate detection and photo similarity`.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 435 tests passing.
  - `flutter build linux --debug --no-pub`: built `build/linux/x64/debug/bundle/storage_keeper` cleanly.
- **Next:** Prompt 23 (Best Copy).

## V3 Entry 22 — 2026-12-29 (Best Copy Comparison, Reasoning & Protection)

- **Status:** Upgraded the Best Copy experience (`DUP-06` to `DUP-11`) on `v3/develop`:
  - **Multi-Factor Recommendation & Plain-Language Reasoning (`DUP-06`, `DUP-07`):** Extended [`DuplicateItem`](../lib/features/cleanup/domain/duplicate_models.dart) and [`DuplicateGroup`](../lib/features/cleanup/domain/duplicate_models.dart) with `isPreferredLocation`, `isProtectedCopy`, `protectionReason`, `qualityLabel`, `metadataSummary`, and `recommendationReasons`; wired `FavouriteFoldersRepository` into [`LocalDuplicateService`](../lib/features/cleanup/data/local_duplicate_service.dart) (`lib/main.dart`) so ranking considers protection, resolution, image quality/detail, metadata/naming, and preferred folders while never penalizing edited photos and explaining reasons in plain language.
  - **Side-by-Side Comparison with Synchronised Zoom (`DUP-08`):** Added [`BestCopyCompareDialog`](../lib/features/cleanup/ui/best_copy_compare_dialog.dart) with dual `InteractiveViewer` panes, synchronised zoom & pan (`Sync zoom` toggle, `Zoom in`/`Zoom out`/`Fit (100%)`/`200%`), full metadata comparison, and direct `Keep this`, `Protect copy`, and `Move to Recovery` controls; integrated into [`BestCopyGroupCard`](../lib/features/cleanup/ui/best_copy_group_card.dart) and [`SmartCleanupView`](../lib/features/storage/ui/smart_cleanup_view.dart).
  - **Protect Intentional Backups & Preferred Copies (`DUP-09`, `DUP-11`):** Preserved backup, sync, and user-protected copies inside duplicate groups as locked `isProtectedCopy` entries (`LocalDuplicateService`, [`LocalSmartCleanupService`](../lib/features/storage/data/local_smart_cleanup_service.dart)) and added `protectAsPreferredCopy` in [`SmartCleanupController`](../lib/features/storage/ui/smart_cleanup_controller.dart) (persisted via `ProtectedLocationsRepository`). Protected copies and similar photos are never auto-selected; personal media removal requires manual approval and routes through `OperationPipeline` / `OperationScheduler` into Recovery.
  - **Tests:** Added unit and widget tests in [`test/features/cleanup/duplicates_test.dart`](../test/features/cleanup/duplicates_test.dart) and [`test/features/storage/smart_cleanup_view_test.dart`](../test/features/storage/smart_cleanup_view_test.dart) covering `DUP-06`–`DUP-11`.
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off `Upgrade Best Copy comparison and reasoning`.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 438 tests passing.
  - `flutter build linux --debug --no-pub`: built `build/linux/x64/debug/bundle/storage_keeper` cleanly.
- **Next:** Prompt 24 (Home and Quick Care).

## V3 Entry 23 — 2026-12-29 (Intelligent Home & Reviewable Quick Care)

- **Status:** Upgraded Home (`HOM-01` to `HOM-08`, `UI-09`) on `v3/develop` and reached the Phase 4 exit gate:
  - **Connected Drives Overview (`HOM-01`):** Added `HomeDriveOverview` ([`home_models.dart`](../lib/features/dashboard/domain/home_models.dart)) and [`HomeDrivesStrip`](../lib/features/dashboard/ui/home_drives_strip.dart), wired to `DiskSpaceProvider` and `ExternalDriveService` (`listConnectedDrives` + `watchDrives`) in [`HomeController`](../lib/features/dashboard/ui/home_controller.dart) and [`lib/main.dart`](../lib/main.dart), showing primary and removable drives, capacity bars, free space, filesystem types, and read-only badges.
  - **Confidence-Aware Ranking, Explanations & Deduplication (`HOM-02`, `HOM-03`, `HOM-05`):** Added `RecommendationConfidence`, `coveredPaths`, `reasons`, and `isReclaimableSavings` to [`RecommendationCandidate`](../lib/features/dashboard/domain/recommendation_models.dart); updated [`RecommendationRanker`](../lib/features/dashboard/data/recommendation_ranker.dart) to rank by urgency, confidence, and potential benefit; added [`RecommendationDeduplicator`](../lib/features/dashboard/data/recommendation_deduplicator.dart) into [`DefaultAttentionFeedEngine`](../lib/features/dashboard/data/default_attention_feed_engine.dart) and [`HomeController`](../lib/features/dashboard/ui/home_controller.dart) to collapse overlapping paths and exclude non-reclaimable update download sizes; updated [`SmartCleanupRecommendationProvider`](../lib/features/dashboard/data/providers/smart_cleanup_recommendation_provider.dart), [`DownloadsRecommendationProvider`](../lib/features/dashboard/data/providers/downloads_recommendation_provider.dart), and [`UpdatesRecommendationProvider`](../lib/features/dashboard/data/providers/updates_recommendation_provider.dart).
  - **Reviewable Quick Care Reusing Existing Engines (`HOM-04`):** Added [`QuickCareService`](../lib/features/dashboard/domain/quick_care_service.dart), [`LocalQuickCareService`](../lib/features/dashboard/data/local_quick_care_service.dart), and [`showQuickCareDialog`](../lib/features/dashboard/ui/quick_care_dialog.dart), composing `SmartCleanupService`, `UpdateService`, and `DownloadsInboxService` without creating a separate scanner or cleanup engine. Requires explicit confirmation (`Approve & Run Quick Care`), excludes similar photo groups with an honest warning, keeps protected copies untouched, and reports `Held in Recovery` separately from `Actually freed`.
  - **Changes Since Last Visit, Snooze/Dismiss & Quiet All-Clear (`HOM-06`, `HOM-07`, `HOM-08`, `UI-09`):** Added `HomeChangeSummary` in [`HomeController`](../lib/features/dashboard/ui/home_controller.dart) comparing against `SettingsService` last-visit baselines and `StorageTimelineService`; retained snooze/dismiss; updated [`HomePage`](../lib/features/dashboard/ui/home_page.dart) with the quiet all-clear state and loading/disconnected/error+retry states.
  - **Tests:** Added [`test/features/dashboard/home_v3_test.dart`](../test/features/dashboard/home_v3_test.dart) covering `HOM-01` to `HOM-08`.
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off `Implement intelligent Home and Quick Care`.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 442 tests passing.
  - `flutter build linux --debug --no-pub`: built `build/linux/x64/debug/bundle/storage_keeper` cleanly.
- **Next:** STOP at Phase 4 exit gate for user approval (precise duplicate verification, honest accounting, explicit confirmation) before Phase 5 (Intelligent file organisation).

## V3 Entry 24 — 2026-12-29 (Smart Inbox & Batch Organisation Plans)

- **Status:** Upgraded the Smart Inbox (`INB-01` to `INB-11`) on `v3/develop`:
  - **Source Consolidation & Sidecar Grouping (`INB-01`, `INB-02`, `INB-08`):** Added [`InboxSidecarGrouper`](../lib/features/file_inbox/domain/inbox_sidecar_grouper.dart) and updated [`LocalFileInboxService`](../lib/features/file_inbox/data/local_file_inbox_service.dart) and [`FileInboxItem`](../lib/features/file_inbox/domain/file_inbox_models.dart) to keep recognised sidecars and paired files (`.xmp`, `.aae`, `.thm`, `.pp3`, `.dop`, `.on1`, `.cos`, `.srt`, `.vtt`, `.ass`, `.ssa`, `.sub`, `.idx`, `.nfo`, `.lrc`, and RAW+JPEG/HEIC pairs) together with their primary item; added `FileInboxGroupBy` (`none`, `date`, `type`, `source`, `metadata`) in [`FileInboxController`](../lib/features/file_inbox/ui/file_inbox_controller.dart) and [`FileInboxPage`](../lib/features/file_inbox/ui/file_inbox_page.dart).
  - **Local Learned Filing Suggestions & Folder Creation (`INB-03`, `INB-05`):** Enhanced [`LocalLearnedFilingPreferencesService`](../lib/core/services/learned_filing_preferences_service.dart) to learn from recent local decision history as well as saved preferences; implemented [`InboxBatchService`](../lib/features/file_inbox/domain/inbox_batch_service.dart) and [`LocalInboxBatchService`](../lib/features/file_inbox/data/local_inbox_batch_service.dart) to suggest destinations (applying `DateSubfolderMode` when matching Folder Targets) and compute exact `foldersToCreate` before execution.
  - **Reviewable Batch Plan, Conflict Resolution & Editing (`INB-04`, `INB-09`, `INB-10`):** Added [`inbox_batch_plan_models.dart`](../lib/features/file_inbox/domain/inbox_batch_plan_models.dart) and [`InboxBatchPlanDialog`](../lib/features/file_inbox/ui/inbox_batch_plan_dialog.dart) supporting per-item editing, rejection/restoration, destination browsing, and pre-execution detection/resolution of on-disk and intra-batch collisions (with aligned sidecar renaming) plus blocking unresolved conflicts.
  - **Folder Targets, Keyboard Filing, Multi-Select & Drag-and-Drop (`INB-06`, `INB-07`):** Added [`InboxTargetsSidebar`](../lib/features/file_inbox/ui/inbox_targets_sidebar.dart), multi-selection checkboxes/`Ctrl+A`/`Shift+Click`/`1`–`9` keyboard filing in [`FileInboxPage`](../lib/features/file_inbox/ui/file_inbox_page.dart), and `Draggable<List<FileInboxItem>>` rows in [`FileInboxRow`](../lib/features/file_inbox/ui/file_inbox_row.dart).
  - **Shared Operation Pipeline Execution & Batch Undo (`INB-11`):** Wired [`LocalInboxBatchService`](../lib/features/file_inbox/data/local_inbox_batch_service.dart) in [`lib/main.dart`](../lib/main.dart) to execute approved move batches as single transactional `OperationPipeline` / `OperationScheduler` operations with `undoBatch` support.
  - **Tests:** Added [`test/features/file_inbox/inbox_batch_organisation_test.dart`](../test/features/file_inbox/inbox_batch_organisation_test.dart) and [`test/features/file_inbox/inbox_v3_ui_test.dart`](../test/features/file_inbox/inbox_v3_ui_test.dart) covering `INB-01` to `INB-11`.
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off `Upgrade Smart Inbox and batch organisation plans`.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 447 tests passing.
  - `flutter build linux --debug --no-pub`: built `build/linux/x64/debug/bundle/storage_keeper` cleanly.
- **Next:** Prompt 26 (unified review).

## V3 Entry 25 — 2026-12-29 (Unified Swipe, Grid & Filmstrip Review Workspace)

- **Status:** Unified Swipe, Grid, and Filmstrip review into one workspace (`REV-01` to `REV-09`) on `v3/develop`:
  - **Shared Multi-View Workspace & Progress Retention (`REV-01`, `REV-02`):** Extended `InboxReviewMode` with `filmstrip` alongside `single` and `grid`, added [`InboxFilmstripView`](../lib/features/file_inbox/ui/inbox_filmstrip_view.dart) (large shared preview stage + horizontal thumbnail strip with staged-decision badges), and preserved `currentIndex`, `selectedPaths`, staged decisions, and active group/session state across view switches in [`InboxSwipeReviewController`](../lib/features/file_inbox/ui/inbox_swipe_review_controller.dart) and [`InboxSwipeReviewPage`](../lib/features/file_inbox/ui/inbox_swipe_review_page.dart).
  - **Keyboard Review & Smart Sessions (`REV-03`):** Preserved `←`/`→`/`↓`/`1`–`9`/`Space`/`G` shortcuts and added `Y` / `Ctrl+Shift+Z` (Redo) and `F` (Filmstrip); wired [`LocalSmartSessionService`](../lib/features/media_review/data/local_smart_session_service.dart) through [`lib/main.dart`](../lib/main.dart), [`StorageKeeperApp`](../lib/app/app.dart), [`AppShell`](../lib/app/shell/app_shell.dart), and [`FileInboxPage`](../lib/features/file_inbox/ui/file_inbox_page.dart) so users can switch between all items and curated Smart Sessions (`Quick 20`, `Screenshots`, `Blurry Photos`, `Duplicates & Near-Duplicates`, `Largest Videos`, `This Month's New Media`).
  - **Grouped Review of Related & Similar Items (`REV-04`):** Added pure-Dart [`ReviewItemGrouper`](../lib/features/file_inbox/domain/review_item_grouper.dart) clustering matching-size candidates, filename-stem variants, sidecar pairs, and same-folder/same-day batches, with group banners and group-level actions (`Keep group`, `Keep 1st, stage rest`, `Stage group`, `Select group`) in Single, Filmstrip, and Grid views.
  - **Persistent Sessions, Staged Decisions, Multi-Step Undo/Redo & Final Commit Summary (`REV-05`, `REV-06`, `REV-07`, `REV-09`):** Updated [`InboxSwipeReviewController`](../lib/features/file_inbox/ui/inbox_swipe_review_controller.dart) and [`InboxSwipeSessionState`](../lib/features/file_inbox/domain/inbox_swipe_review_models.dart) so Remove, Keep, File-to-folder, and Later decisions are staged and persisted without mutating files until commit, with full multi-step Undo and Redo; updated [`InboxReviewTrayPanel`](../lib/features/file_inbox/ui/inbox_review_tray_panel.dart) and added [`ReviewCommitSummaryDialog`](../lib/features/file_inbox/ui/review_commit_summary_dialog.dart) listing every affected file before commit.
  - **Shared Media Preview & Thumbnails (`REV-08`):** Reused `MediaThumbnailGenerator`-backed `loadPreviewBytes`, `InboxSwipeCardView`, `InboxFullPreviewDialog`, and `SwipeMediaPlayer` across Single, Grid, Filmstrip, and Staged Changes panels.
  - **Tests:** Updated and expanded [`test/features/file_inbox/inbox_swipe_review_page_test.dart`](../test/features/file_inbox/inbox_swipe_review_page_test.dart) covering `REV-01` to `REV-09`.
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off `Unify swipe, grid and filmstrip review`.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 448 tests passing.
  - `flutter build linux --debug --no-pub`: built `build/linux/x64/debug/bundle/storage_keeper` cleanly.
- **Next:** Prompt 27 (bulk rename).

## V3 Entry 26 — 2026-12-29 (Bulk Rename Workflow)

- **Status:** Built the Bulk Rename workflow (`REN-01` to `REN-08`) on `v3/develop`:
  - **Domain & Pure-Dart Rule Engine ([`bulk_rename_models.dart`](../lib/features/bulk_rename/domain/bulk_rename_models.dart), [`bulk_rename_service.dart`](../lib/features/bulk_rename/domain/bulk_rename_service.dart), [`rename_rule_engine.dart`](../lib/features/bulk_rename/data/rename_rule_engine.dart)):** Implemented find/replace (plain, case-sensitive, regex, optional extension scope), prefix/suffix, case conversion (`lowercase`, `uppercase`, `Title Case`, `Sentence case`), sequential numbering, date-based naming (preferring media `dateTaken` with `modifiedAt` fallback), and metadata templates (`{stem}`, `{ext}`, `{parent}`, `{date}`, `{seq}`, `{resolution}`, `{duration}`, `{category}`, `{size}`). Added validation for invalid names (`/`, `\0`, control chars, `.`/`..`, >255 UTF-8 bytes), intra-batch/disk collisions, protected paths, and case-sensitivity warnings vs case-insensitive filesystem blocks (`REN-02`–`REN-06`).
  - **Safe Cycle & Case-Sensitivity Planner ([`rename_cycle_planner.dart`](../lib/features/bulk_rename/data/rename_cycle_planner.dart), [`operation_pipeline.dart`](../lib/core/operations/operation_pipeline.dart)):** Ordered chained renames topologically and decomposed cyclic renames (`A <-> B`, `A -> B -> C -> A`) and case-only renames on case-insensitive filesystems through temporary staging paths inside a single `OperationPipeline` batch, with intra-batch virtual path tracking in `DefaultOperationPipeline.runChecks` so both forward execution and reverse-order `undoBatch` complete safely (`REN-07`, `REN-08`).
  - **Local Service, Dialog & Entry Points ([`local_bulk_rename_service.dart`](../lib/features/bulk_rename/data/local_bulk_rename_service.dart), [`bulk_rename_controller.dart`](../lib/features/bulk_rename/ui/bulk_rename_controller.dart), [`bulk_rename_dialog.dart`](../lib/features/bulk_rename/ui/bulk_rename_dialog.dart)):** Wired `LocalBulkRenameService` (with read-only case-sensitivity probing, `UnifiedIndexRepository` + `MediaMetadataExtractor` metadata enrichment, and `OperationScheduler`/`OperationPipeline` execution + batch undo) into [`lib/main.dart`](../lib/main.dart), [`StorageKeeperApp`](../lib/app/app.dart), [`AppShell`](../lib/app/shell/app_shell.dart), [`FileInboxPage`](../lib/features/file_inbox/ui/file_inbox_page.dart) (selection bar & row context menu), and [`StorageExplorerPage`](../lib/features/storage/ui/storage_explorer_page.dart) (context menu) (`REN-01`, `REN-05`, `REN-08`).
  - **Tests:** Added [`test/features/bulk_rename/bulk_rename_service_test.dart`](../test/features/bulk_rename/bulk_rename_service_test.dart) and [`test/features/bulk_rename/bulk_rename_dialog_test.dart`](../test/features/bulk_rename/bulk_rename_dialog_test.dart) covering `REN-01`–`REN-08`, unusual filenames (spaces, quotes, unicode/emoji, dotfiles, multi-dot), cyclic renames, simulated case-insensitive filesystems, and batch undo.
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off `Implement Bulk Rename (collisions, cycles, preview, undo)`.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 458 tests passing.
  - `flutter build linux --debug --no-pub`: built `build/linux/x64/debug/bundle/storage_keeper` cleanly.
- **Next:** Prompt 28 (Quick Look).

## V3 Entry 27 — 2026-12-29 (Universal Quick Look)

- **Status:** Implemented Universal Quick Look (`QLK-01` to `QLK-08`) across Storium on `v3/develop`:
  - **Shared Pure-Dart Preview Service & Thumbnail Cache ([`quick_look_models.dart`](../lib/core/preview/domain/quick_look_models.dart), [`quick_look_service.dart`](../lib/core/preview/domain/quick_look_service.dart), [`shared_thumbnail_cache.dart`](../lib/core/preview/data/shared_thumbnail_cache.dart), [`local_quick_look_service.dart`](../lib/core/preview/data/local_quick_look_service.dart)):** Built one shared preview service for images, video, audio, PDF (`pdftotext` + pure-Dart fallback), and text, backed by `SharedThumbnailCache` (bounded 240-entry / 64 MB LRU in-memory cache + disk cache + in-flight deduplication).
  - **Native Open With Actions & Script Safety ([`native_open_with_service.dart`](../lib/core/preview/data/native_open_with_service.dart)):** Added `LinuxOpenWithService` (`gio info`, `gio mime`, `.desktop` `Name=` discovery, `xdg-open`, `gio launch` / `gtk-launch`) for native **Open**, **Open With**, and **Show in folder** actions (`QLK-03`). Scripts, HTML, and SVG files are classified strictly as read-only plain text and never executed (`QLK-08`).
  - **Universal Quick Look Dialog & Resource Disposal ([`quick_look_dialog.dart`](../lib/core/preview/ui/quick_look_dialog.dart), [`quick_look_service_scope.dart`](../lib/core/preview/ui/quick_look_service_scope.dart)):** Added `QuickLookDialog` and `showQuickLookDialog` with consistent metadata chips, keyboard navigation (`ArrowLeft`/`ArrowUp`, `ArrowRight`/`ArrowDown`, `Space`/`Escape` to close), lazy loading with stale-sequence cancellation, graceful handling of disconnected/corrupt/unsupported files (`QLK-07`), and immediate `SwipeMediaPlayer` disposal on item switch and dialog close (`QLK-06`).
  - **Space Preview Everywhere & Legacy Consolidation (`QLK-01`):** Wired `QuickLookServiceScope` in [`lib/main.dart`](../lib/main.dart) and [`lib/app/app.dart`](../lib/app/app.dart); delegated [`LocalStorageExplorerService`](../lib/features/storage/data/local_storage_explorer_service.dart), [`LocalFileInboxService`](../lib/features/file_inbox/data/local_file_inbox_service.dart), and [`LocalInboxSwipeReviewService`](../lib/features/file_inbox/data/local_inbox_swipe_review_service.dart) to the shared service/cache; enabled `Space` preview across [`StorageExplorerPage`](../lib/features/storage/ui/storage_explorer_page.dart), [`FileInboxPage`](../lib/features/file_inbox/ui/file_inbox_page.dart), [`InboxSwipeReviewPage`](../lib/features/file_inbox/ui/inbox_swipe_review_page.dart) (including Grid mode), [`SmartCleanupView`](../lib/features/storage/ui/smart_cleanup_view.dart), [`RecoveryView`](../lib/features/storage/ui/recovery_view.dart), and [`StorageTimelineView`](../lib/features/storage/ui/storage_timeline_view.dart); and removed the obsolete `InboxFullPreviewDialog` and old Explorer `QuickLookDialog`.
  - **Tests:** Added [`test/core/preview/local_quick_look_service_test.dart`](../test/core/preview/local_quick_look_service_test.dart) and [`test/core/preview/quick_look_dialog_test.dart`](../test/core/preview/quick_look_dialog_test.dart), and verified parity in [`test/features/storage/storage_explorer_page_test.dart`](../test/features/storage/storage_explorer_page_test.dart) and [`test/features/file_inbox/inbox_swipe_review_page_test.dart`](../test/features/file_inbox/inbox_swipe_review_page_test.dart).
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off `Implement Universal Quick Look (safe, lazy, existing formats)`.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 465 tests passing.
  - `flutter build linux --debug --no-pub`: built `build/linux/x64/debug/bundle/storage_keeper` cleanly.
- **Next:** Prompt 29 (advanced search).

## V3 Entry 28 — 2026-12-29 (Extended Ctrl+K Search & Deterministic Natural-Language Filters)

- **Status:** Extended `Ctrl+K` universal search (`IDX-08`, `SRC-01` to `SRC-09`) on `v3/develop`:
  - **SQLite FTS5 Index (`IDX-08`):** Upgraded [`AppDatabaseSchema`](../lib/core/database/app_database_schema.dart) and [`AppDatabase`](../lib/core/database/app_database.dart) to schema version `7` with `index_entries_fts` (FTS5 over `name`, `path`, `category` only — no document-content indexing and no embeddings), synchronized via `INSERT`/`UPDATE`/`DELETE` triggers and backfilled on migration; added `searchFts` and `nameSuffix` filtering to [`UnifiedIndexRepository`](../lib/core/database/repositories/unified_index_repository.dart).
  - **Projects, Apps & Fast Fuzzy Matching (`SRC-01`, `SRC-02`, `SRC-03`):** Extended `FastNavigationCategory` with `project` and `app`, added [`LinuxInstalledAppsCatalog`](../lib/features/fast_navigation/data/installed_apps_catalog.dart) for local `.desktop` app discovery, wired cached repositories from `DeveloperRepoService` and volumes from `IndexVolumeRepository`, and added pure-Dart [`FuzzyMatcher`](../lib/features/fast_navigation/domain/fuzzy_matcher.dart) (exact, prefix, token, substring, subsequence, and bounded Damerau-Levenshtein typo matching).
  - **Structured Filters & Deterministic Local NL Parser (`SRC-04`, `SRC-05`, `SRC-06`):** Added `SearchFilters`, `ParsedSearchQuery`, and [`NaturalLanguageSearchParser`](../lib/features/fast_navigation/domain/natural_language_search_parser.dart) supporting type/extension, size, date, location (with explicit `downloaded` approximation note), and drive/offline filters. Unsupported natural-language qualifiers are explicitly flagged without guessing.
  - **Pagination, Offline Drive Labels & Exclusions (`SRC-07`, `SRC-08`, `SRC-09`):** Added offset pagination (`hasMore`, `nextOffset`, `"Load more results"`), `Offline drive` badges on disconnected-volume items, and filtering via `ProtectedLocationChecker` (`ProtectedOperation.scan`) + `media_excluded_folders` in [`LocalFastNavigationService`](../lib/features/fast_navigation/data/local_fast_navigation_service.dart).
  - **UI & Shell Integration:** Updated [`CommandPaletteDialog`](../lib/features/fast_navigation/ui/command_palette_dialog.dart) (removable interpreted filter chips, unsupported query notice, expandable structured filter bar, offline badges, pagination), [`AppShell`](../lib/app/shell/app_shell.dart), and [`lib/main.dart`](../lib/main.dart).
  - **Tests:** Added [`test/features/fast_navigation/advanced_search_test.dart`](../test/features/fast_navigation/advanced_search_test.dart) and expanded [`test/features/fast_navigation/command_palette_test.dart`](../test/features/fast_navigation/command_palette_test.dart) covering `IDX-08` and `SRC-01`–`SRC-09`.
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off `Implement advanced search and deterministic natural-language filters`.
- **Phase 5 Exit Gate Check:**
  - Completed: Smart Inbox & batch organisation plans (`INB-01`–`INB-11`), Unified Swipe/Grid/Filmstrip review (`REV-01`–`REV-09`), Bulk Rename (`REN-01`–`REN-08`), Universal Quick Look (`QLK-01`–`QLK-08`), and Advanced Search (`SRC-01`–`SRC-09`, `IDX-08`).
  - Remaining Phase 5 checklist item: `Integrate all organisation actions with operation engine` (batch plans and bulk rename use `OperationPipeline`/`OperationScheduler`, while `LocalFileInboxService` / `LocalInboxSwipeReviewService` still invoke `SafeTrashService` / `SafeFileMover` directly).
- **Next:** STOP at Phase 5 exit gate for user approval (or decision on migrating remaining swipe/inbox actions onto `OperationPipeline` before Phase 6).

## V3 Entry 29 — 2026-12-29 (Applications Area in Maintain)

- **Status:** Built the Applications area in Maintain (`APP-01` to `APP-10`) on `v3/develop`:
  - **Restricted Removal Operations & Helper Parity (`APP-04`, `APP-08`):** Added `aptRemove` (`apt.remove`), `snapRemove` (`snap.remove`), and `flatpakUninstall` (`flatpak.uninstall`) to [`PrivilegedOperationId`](../lib/core/auth/admin_session_models.dart), [`PkexecFallbackAdapter`](../lib/core/auth/privileged_maintenance_adapter.dart), and [`packaging/helper/storium-maintenance-helper`](../packaging/helper/storium-maintenance-helper) with strict package/ID allowlist validation.
  - **Inventory, Multi-Format Detection & Previews ([`application_models.dart`](../lib/features/applications/domain/application_models.dart), [`application_service.dart`](../lib/features/applications/domain/application_service.dart), [`application_parsers.dart`](../lib/features/applications/data/application_parsers.dart), [`local_application_service.dart`](../lib/features/applications/data/local_application_service.dart)):** Inventoried APT (`dpkg-query` + `apt-mark showmanual`), Snap (`snap list` + `/var/lib/snapd/snaps` sizes), Flatpak (`flatpak list --app` system/user scopes), and indexed `.AppImage` files via `UnifiedIndexRepository` (`APP-01`, `APP-02`); flagged apps installed in more than one format (`APP-03`); added dry-run removal previews (`apt-get remove --simulate`, `flatpak uninstall --assumeno`, Snap snapshot notes, AppImage Recovery notes) with explicit non-rollback notices (`APP-05`); added prerequisite checks for free disk space (`df -Pk /`), APT/dpkg/Snap locks, Read-Only Mode, and helper availability (`APP-07`); and grouped privileged removals into a single reviewed `MaintenancePlan` executed via `AdminSessionService`, while keeping user-scoped Flatpak and AppImage (`SafeTrashService.moveToHolding`) removals password-free (`APP-04`, `APP-08`, `APP-09`, `APP-10`).
  - **Maintain UI Integration ([`applications_controller.dart`](../lib/features/applications/ui/applications_controller.dart), [`applications_view.dart`](../lib/features/applications/ui/applications_view.dart), [`application_removal_plan_dialog.dart`](../lib/features/applications/ui/application_removal_plan_dialog.dart), [`maintain_page.dart`](../lib/features/updates/ui/maintain_page.dart)):** Added `MaintainPage` with `Updates` and `Applications` segments, preserving existing system/app updates and reboot detection (`APP-06`, `APP-10`), wired through [`lib/main.dart`](../lib/main.dart), [`StorageKeeperApp`](../lib/app/app.dart), and [`AppShell`](../lib/app/shell/app_shell.dart).
  - **Tests:** Added [`test/features/applications/local_application_service_test.dart`](../test/features/applications/local_application_service_test.dart), [`test/features/applications/applications_view_test.dart`](../test/features/applications/applications_view_test.dart), and `test_app_removal_operations_validated` in [`test/helper/test_storium_maintenance_helper.py`](../test/helper/test_storium_maintenance_helper.py).
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off `Application inventory, removal preview and maintenance improvements` and `Integrate administrator session into supported maintenance workflows`.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 480 tests passing.
  - `python3 -m unittest discover -s test/helper`: all 9 helper tests passing.
  - `flutter build linux --debug --no-pub`: built `build/linux/x64/debug/bundle/storage_keeper` cleanly.
- **Next:** Prompt 31 (Project Hibernation).

## V3 Entry 30 — 2026-12-29 (Project Hibernation & Wake Project)

- **Status:** Upgraded Project Hibernation and implemented Wake Project (`DEV-01` to `DEV-10`) on `v3/develop`:
  - **Shared-Index Project Discovery (`DEV-01`, `DEV-02`):** Added [`discoverProjectsFromIndex`](../lib/features/developer/data/local_developer_repo_service.dart) to [`LocalDeveloperRepoService`](../lib/features/developer/data/local_developer_repo_service.dart) using `UnifiedIndexRepository` (`.git` directories and ecosystem manifests `pubspec.yaml`, `package.json`, `Cargo.toml`, `go.mod`, `pom.xml`, `build.gradle`, `pyproject.toml`, `requirements.txt`), surfacing ecosystem, storage size, last activity, and verified regenerable directories, with isolate fallback only for unindexed folders.
  - **Verified Regenerable Items & Strict Protection (`DEV-03`, `DEV-04`):** Added [`ProjectTypeDetector.isVerifiedRegenerableForProject`](../lib/features/developer/data/project_type_detector.dart) and [`ProjectProtectionGuard`](../lib/features/developer/data/project_protection_guard.dart) to enforce protection of source code, configuration, manifests/lockfiles, secrets (`.env*`, `*.pem`, `*.key`, `credentials.*`, `secrets.*`, SSH keys), symlinks, and repository data (`.git`, `.hg`, `.svn`).
  - **Reviewable Hibernation Plan, Persistent Manifest & States (`DEV-05` to `DEV-07`):** Wired `OperationPipeline` and `OperationScheduler` into [`LocalDeveloperCacheService`](../lib/features/developer/data/local_developer_cache_service.dart) and [`lib/main.dart`](../lib/main.dart), added `ProjectHibernationState` (`active`, `hibernated`, `partiallyRestored`), `HibernatedArtifactRecord`, `RestorationStepState`, `HibernationPlan` (`prepareHibernationPlan` / `executeHibernationPlan` / `undoHibernation`), and persisted per-step manifest state in [`developer_cache_models.dart`](../lib/features/developer/domain/developer_cache_models.dart).
  - **Wake Project & Explicit Approval (`DEV-08`, `DEV-09`):** Added `buildWakeProjectPlan` and `executeWakeProject` (refusing execution without `approved: true`, tracking step outcomes, and transitioning `hibernated` -> `partiallyRestored` -> `active`), plus state filter chips, Wake Project review dialog, and plain-language notices (*"Waking may need network access, installed tools, and available packages. Project Hibernation is not a backup."*) in [`ProjectHibernationView`](../lib/features/developer/ui/project_hibernation_view.dart) and [`DeveloperCacheController`](../lib/features/developer/ui/developer_cache_controller.dart).
  - **Labs Preserved (`DEV-10`):** Kept existing developer tools in `LabsPage` and `DeveloperPage` without adding new ones.
  - **Tests:** Expanded [`test/features/developer/project_hibernation_test.dart`](../test/features/developer/project_hibernation_test.dart) and updated test fakes across developer/activity/automation tests to verify `DEV-01`–`DEV-09`.
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md) and [`docs/V3_ROADMAP.md`](V3_ROADMAP.md):** Checked off `Upgrade Project Hibernation and implement Wake Project`.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 483 tests passing.
  - `flutter build linux --debug --no-pub`: built `build/linux/x64/debug/bundle/storage_keeper` cleanly.
- **Next:** Prompt 32 (unified Auto Care).

## V3 Entry 31 — 2026-12-30 (Unified Auto Care & Legacy Automation Engine)

- **Status:** Merged Auto Care and legacy automation into one unified engine (`AUT-01` to `AUT-10`, `CON-04`) on `v3/develop`:
  - **One Scheduler & Duplicate-Free Migration (`AUT-01`, `CON-04`):** Consolidated systemd user scheduling into [`SystemdSchedulerService`](../lib/features/automation/data/systemd_scheduler_service.dart) (`syncAutoCare` / `isAutoCareRegistered`), retiring the separate `syncSystemdAutoCareUnit` writer in [`local_auto_care_service.dart`](../lib/features/auto_care/data/local_auto_care_service.dart), cleaning up legacy per-task `storage-keeper-*.timer`/`.service` units without duplicate schedules, and blocking automatic Recovery purge scheduling.
  - **Battery, Idle, System Load, Maintenance Windows & Temporary Pause (`AUT-02`, `AUT-07`):** Extended [`LinuxPowerIdleStateProvider`](../lib/features/auto_care/data/linux_power_idle_state_provider.dart) to read `/proc/loadavg` (`loadAverage1m` / `loadRatio`) alongside `/sys/class/power_supply` and `loginctl`; added [`AutoCarePreferences`](../lib/features/auto_care/domain/auto_care_models.dart) (`allowOnBattery`, `requireIdle`, `maxLoadRatio`, `maintenanceWindowEnabled`, `maintenanceWindowStartHour`/`EndHour`, `pausedUntil`), `pauseAutoCare`/`resumeAutoCare`/`updatePreferences` in [`AutoCareService`](../lib/features/auto_care/domain/auto_care_service.dart) and [`AutoCareController`](../lib/features/auto_care/ui/auto_care_controller.dart), and progressive-disclosure controls in [`AutoCareCard`](../lib/features/auto_care/ui/auto_care_card.dart).
  - **File-Change Triggers for Indexing & Recommendations (`AUT-03`):** Added [`AutoCareFileChangeTrigger`](../lib/features/auto_care/data/auto_care_file_change_trigger.dart) and wired it in [`lib/main.dart`](../lib/main.dart) to debounce `FilesystemWatcher` events, filter internal DB/WAL/Recovery/`.git` paths, and trigger incremental indexing + Attention Feed recommendation refreshes.
  - **Conservative Defaults, Limits, Protection & Failure Backoff (`AUT-04`, `AUT-06`):** Enforced per-run cleanup caps (`maxCleanupItemsPerRun`, `maxCleanupBytesPerRun`), symlink/protected/personal/source-code guards, and persisted per-task exponential backoff (`AutoCareFailureState`, 15 min to 24 h cap, reset on success).
  - **Rule & Preference Reuse, Approval Queue, Activity Logging & Admin Safety (`AUT-05`, `AUT-08`, `AUT-09`, `AUT-10`):** Reused `SortingRuleService` and `LearnedFilingPreferencesService` in [`LocalAutoCareService`](../lib/features/auto_care/data/local_auto_care_service.dart) to queue personal-file suggestions (`AutoCarePendingApproval`) for explicit user approval (`approvePendingChange` / `dismissPendingChange`) without auto-moving or deleting personal files; logged runs to `ActionLogRepository` for Activity; enforced that `AdminSessionService` is never used when expired or in background runs; and blocked automatic live `purgeExpiredTrash` in [`LocalAutomationService`](../lib/features/automation/data/local_automation_service.dart).
  - **Tests:** Added [`test/features/auto_care/unified_auto_care_test.dart`](../test/features/auto_care/unified_auto_care_test.dart) (`AUT-01`–`AUT-10`, `CON-04`) and updated [`test/features/automation/automation_service_test.dart`](../test/features/automation/automation_service_test.dart), [`test/features/auto_care/auto_care_page_test.dart`](../test/features/auto_care/auto_care_page_test.dart), and [`test/core/safety/safety_policy_test.dart`](../test/core/safety/safety_policy_test.dart).
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off `Consolidate Auto Care and legacy automation`.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 490 tests passing.
  - `flutter build linux --debug --no-pub`: built `build/linux/x64/debug/bundle/storage_keeper` cleanly.
- **Next:** Prompt 33 (external drive profiles).

## V3 Entry 32 — 2026-12-30 (First-Class External Drives & Phase 6 Exit Gate)

- **Status:** Made external drives first-class (`DRV-01` to `DRV-10`) on `v3/develop`:
  - **Persistent Drive Profiles & Schema v8 ([`app_database_schema.dart`](../lib/core/database/app_database_schema.dart), [`app_database.dart`](../lib/core/database/app_database.dart), [`drive_profile_repository.dart`](../lib/core/database/repositories/drive_profile_repository.dart)):** Added `drive_profiles` table (schema v8) storing filesystem UUID, `PARTUUID`, hardware `SERIAL`/`WWN`, model/vendor, display name, filesystem type, capacity, per-drive scan preferences (`autoScanOnConnect`, `includeHidden`, `maxDepth`, `excludedPaths`, `resourceProfile`), last mount path, and last reconciled timestamp.
  - **Stable Identity, Collision Handling & Mismatch Guard (`DRV-01`, `DRV-06`):** Extended `lsblk` parsing in [`LinuxExternalDriveService`](../lib/features/external_drives/data/linux_external_drive_service.dart) to inherit parent disk `SERIAL`/`WWN`/`MODEL`/`VENDOR`, derive composite stable keys (`fs:<uuid>|hw:<serial>` / `part:<partuuid>`), disambiguate identical identifiers across simultaneously connected drives (`hasIdentityCollision`), and detect hardware/capacity/filesystem mismatches against saved profiles (`hasIdentityMismatch`).
  - **Reconnect Restore, Mount-Path Remapping & Reconciliation (`DRV-02`, `DRV-03`, `DRV-08`):** Added `remapMountPath` to [`UnifiedIndexRepository`](../lib/core/database/repositories/unified_index_repository.dart) (keeping FTS5 triggers in sync), restored `IndexVolume.isOnline` on recognised reconnect, and wired `onReconcileDrive` in [`lib/main.dart`](../lib/main.dart) to run `DefaultIncrementalScanService.refresh` with each drive's exclusions and resource profile.
  - **Searchable Offline Metadata & Clear Offline Marking (`DRV-04`, `DRV-05`):** Preserved offline `index_entries` on disconnect/eject (never treated as deleted); offline items remain searchable via `index_entries_fts` (`isVolumeOnline == false`) and are surfaced in `CommandPaletteDialog` (`Offline · <drive>`) and [`ExternalDrivesStrip`](../lib/features/external_drives/ui/external_drives_strip.dart) (`Offline` badge).
  - **Filesystem Capabilities & Operation Guard (`DRV-06`, `DRV-07`):** Added [`FilesystemCapabilities`](../lib/features/external_drives/domain/external_drive_models.dart) (`vfat` 4 GB max file size & forbidden chars, case-insensitive `vfat`/`exfat`/`ntfs`, read-only `iso9660`/`udf`/ro mounts, POSIX perms/hard-link/symlink flags) and wired `driveVerifier` into [`DefaultOperationPipeline`](../lib/core/operations/operation_pipeline.dart) to block disconnected, read-only, and mismatched drives both pre-flight and mid-operation.
  - **Safe Eject, Forget Drive & UI ([`external_drives_controller.dart`](../lib/features/external_drives/ui/external_drives_controller.dart), [`drive_settings_dialog.dart`](../lib/features/external_drives/ui/drive_settings_dialog.dart), [`storage_explorer_page.dart`](../lib/features/storage/ui/storage_explorer_page.dart)):** Added `safeEjectDrive` (`udisksctl unmount` / `gio mount -u`, blocked when active operations/scans are running), `forgetDrive` (explicit confirmation, cascades profile + catalogue removal without touching drive files), and per-drive scan settings UI.
  - **Tests:** Added [`test/features/external_drives/external_drive_profiles_test.dart`](../test/features/external_drives/external_drive_profiles_test.dart) (`DRV-01`–`DRV-10`, mid-operation disconnect, reconnect remapping, eject, forget) and updated [`test/core/scanner/shared_index_consumer_parity_test.dart`](../test/core/scanner/shared_index_consumer_parity_test.dart).
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off `Persistent external-drive profiles and offline catalogue`.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 498 tests passing.
  - `flutter build linux --debug --no-pub`: built `build/linux/x64/debug/bundle/storage_keeper` cleanly.
- **Phase 6 Exit Gate Check:**
  - All 16 core capabilities (`3.1`–`3.16` in `docs/V3_SPEC.md`) implemented.
  - One password prompt per supported authorised session (`DefaultAdminSessionService` + Polkit helper).
  - No automatic privilege use (`AUT-10`, `LocalAutoCareService` / `LocalAutomationService` block background/expired admin execution).
  - External disconnections and identity mismatches handled safely (`DRV-01`–`DRV-10`).
- **Next:** STOP at Phase 6 exit gate for user approval before Phase 7 (migration & consolidation).

## V3 Entry 33 — 2026-12-30 (V1/V2-to-V3 Safe Migration & Recovery, MIG-01 to MIG-10)

- **Status:** Completed V1/V2-to-V3 installation migration (`MIG-01` to `MIG-10`) on `v3/develop`:
  - **WAL-Safe Pre-Migration Backup (`MIG-02`):** Updated [`DatabaseBackupManager.createPreMigrationBackup`](../lib/core/database/database_backup_manager.dart) and [`AppDatabase`](../lib/core/database/app_database.dart) to run `PRAGMA wal_checkpoint(TRUNCATE)` and `VACUUM INTO` so pre-migration `.bak` snapshots capture uncheckpointed `-wal` state self-containedly (with raw copy fallback on non-vacuumable files).
  - **Detection, Resumable Multi-Step Migration & Verification (`MIG-01`, `MIG-03` to `MIG-09`):** Added [`InstallationMigrationService`](../lib/core/database/installation_migration_service.dart) (exported via [`database.dart`](../lib/core/database/database.dart) and wired into [`lib/main.dart`](../lib/main.dart)) to detect `fresh`, `v1`, `v1Media`, `v2`, `v3Intermediate`, and `current` installs; persist durable step state (`v3_install_migration_state` in `settings`) for safe resume after interruption; migrate compatible `scan_cache` and `media_index` rows into `index_entries` (`freshness_state = 'stale'`) + `index_entry_analysis`; rebuild incompatible `media_thumbs/` and `media_previews/` caches without touching originals or Recovery; preserve settings, `protected_locations`, `favourite_folders`, `filing_preferences`, `rules`, `auto_care_settings`, `scan_snapshots`, `v2_long_operations_journal`, and Recovery records (`holding/` -> XDG Trash with `.trashinfo`); and verify schema version, required tables, `PRAGMA foreign_key_check`, `PRAGMA quick_check`, non-regressed row counts, and journal validity.
  - **Failed-Upgrade Recovery Documentation (`MIG-10`):** Added [`docs/MIGRATION_RECOVERY.md`](MIGRATION_RECOVERY.md) and linked it from [`docs/V3_MIGRATION_PLAN.md`](V3_MIGRATION_PLAN.md), documenting automatic `.bak` creation, `DatabaseMigrationErrorScreen` restore, interrupted migration resume, and manual CLI recovery.
  - **Seeded Fixture & Interruption Tests:** Expanded [`test/core/database/migration_fixtures_test.dart`](../test/core/database/migration_fixtures_test.dart) to test fresh install, seeded V1 upgrade + double restart, seeded V2 upgrade with active WAL-only rows + double restart, schema failure rollback/restore, and mid-migration interruption + safe resume + idempotent restart.
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off Phase 7 migration, preservation, and fresh/upgrade validation items.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 500 tests passing.
  - `flutter build linux --debug --no-pub`: built `build/linux/x64/debug/bundle/storage_keeper` cleanly.
- **Next:** Prompt 35 (consolidation).

## V3 Entry 34 — 2026-12-30 (Consolidation & Storage Keeper → Storium Rename, CON-09, CON-10)

- **Status:** Completed Phase 7 consolidation (`CON-09`, `CON-10`) and Storage Keeper → Storium rename on `v3/develop`:
  - **Obsolete V1 Service Removal (`CON-09`, `CON-10`):** Verified dependencies and V3 parity, then removed the 6 unwired V1 services and their V1-only interfaces/models/tests (`LocalFileFinderService`, `LocalMediaIndexService`, `LocalSwipeReviewService`, `LocalFolderTargetService`, `LocalAudioOrganizerService`, `LocalDocumentOrganizerService`), while keeping active services (`LocalSmartSessionService`, `LocalDownloadsInboxService`, `MediaIndexRepository`, `MediaMetadataExtractor`, `MediaThumbnailGenerator`, `SwipeMediaPlayer`) and Labs (`V2FeatureFlag.labs`, `LabsPage`) intact. Updated [`test/core/services/protected_location_checker_test.dart`](../test/core/services/protected_location_checker_test.dart) to test protection via active V3 services.
  - **UI, App ID, Runner & Packaging Rename:** Renamed user-facing branding, tray, notifications, CLI usage, Nautilus integration (`Open in Storium`, `storium-folder.desktop`), settings export (`storium-settings.json`, while retaining import compatibility for `storage_keeper`), Linux binary (`storium`), method channels (`storium/window_tray`, `storium/window_geometry`), `.desktop` (`io.github.omkarkamat.storium.desktop`), icons (`storium.png` / `storium.svg`), metainfo, `.deb` packaging (with `/usr/bin/storage_keeper` symlink), and Snap manifest.
  - **Safe History, Path, Cache & Timer Migration:** Updated [`AppDataPathResolver`](../lib/core/database/app_data_path_resolver.dart) (`$XDG_DATA_HOME/storium/storium.db`), [`MediaThumbnailGenerator`](../lib/features/media_review/data/media_thumbnail_generator.dart) (`$XDG_CACHE_HOME/storium`), and [`SystemdSchedulerService`](../lib/features/automation/data/systemd_scheduler_service.dart) (`storium-auto-care`, `storium-<task>`). Extended [`InstallationMigrationService`](../lib/core/database/installation_migration_service.dart) and [`DefaultSafeTrashService`](../lib/core/services/safe_trash_service.dart) to back up and `VACUUM INTO`-migrate legacy `storage_keeper/storage_keeper.db` (plus WAL state, backups, and `storage_keeper/holding/`) into `storium/storium.db` and XDG Trash, clean up legacy `storage-keeper-*.{service,timer}` units and `storage_keeper` derived caches, and remove legacy DB/cache files only after verification passes.
  - **Fresh Install & Upgrade Validation:** Updated [`test/core/database/migration_fixtures_test.dart`](../test/core/database/migration_fixtures_test.dart), [`test/core/database/local_database_test.dart`](../test/core/database/local_database_test.dart), [`test/app/shell/v2_navigation_test.dart`](../test/app/shell/v2_navigation_test.dart), [`test/features/automation/automation_service_test.dart`](../test/features/automation/automation_service_test.dart), [`test/features/automation/developer_automation_test.dart`](../test/features/automation/developer_automation_test.dart), [`test/features/auto_care/unified_auto_care_test.dart`](../test/features/auto_care/unified_auto_care_test.dart), and [`test/core/widgets/design_refresh_preview_test.dart`](../test/core/widgets/design_refresh_preview_test.dart) goldens.
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off all Phase 7 items.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `desktop-file-validate linux/packaging/io.github.omkarkamat.storium.desktop`: passed.
  - `python3 -m unittest discover -s test/helper`: all 9 helper tests passing.
  - `flutter build linux --debug --no-pub`: built `build/linux/x64/debug/bundle/storium` cleanly.
  - `flutter test -j 2 --no-pub`: all 490 tests passing.
- **Phase 7 Exit Gate Check:**
  - Safe upgrade, tested interruption and restore path (`migration_fixtures_test.dart`).
  - No loss of important preferences, history, or recoverable files; no duplicate timers or orphaned data.
  - V2 feature parity and Labs preserved.
- **Next:** STOP at Phase 7 exit gate for user approval before Phase 8 (testing, optimisation, and release).

## V3 Entry 35 — 2026-12-30 (Phase 8 Test Suites: End-to-End, Filesystem Compatibility & Fault Injection)

- **Status:** Completed the Phase 8 test suites on `v3/develop` (no new features):
  - **End-to-End Workflows ([`test/integration/end_to_end_workflows_test.dart`](../test/integration/end_to_end_workflows_test.dart)):** Verified `scan -> review -> bulk rename & organise -> undo` (disk + `UnifiedIndexRepository` + `ActionLogRepository`), `cleanup -> Recovery -> restore & purge`, and `maintenance` (`DefaultAdminSessionService` + `MaintenancePlan` single-auth batch, session reuse, and `lockNow()` revocation).
  - **Filesystem Compatibility ([`test/core/operations/filesystem_compatibility_test.dart`](../test/core/operations/filesystem_compatibility_test.dart)):** Verified real POSIX `ext4`/`tmpfs` symlink loops (`SCN-20`), symlink escape blocking (`SAF-03`, `SAF-04`), hard-link deduplication (`IDX-03`), sparse file accounting (`IDX-03`), odd filenames, and `chmod` permission handling (`SCN-23`), plus `FilesystemCapabilities` and `BulkRenameService`/`OperationPipeline` constraints for `ext4`, `btrfs`, `ntfs`, `exfat`, and read-only `iso9660` (`DRV-06`, `DRV-07`). Note: native kernel mounts for `btrfs`, `ntfs`, and `exfat` are not mounted in this environment, so those filesystem semantics are verified via `FilesystemCapabilities` and `caseInsensitiveProbe` alongside real `ext4`/`tmpfs` I/O.
  - **Fault Injection & Crash Recovery ([`test/core/operations/operation_fault_injection_test.dart`](../test/core/operations/operation_fault_injection_test.dart)):** Expanded coverage to all 6 `PipelineOperationKind` values (`move`, `rename`, `trash`, `restore`, `purge`, `packageMaintenance`) across journal boundaries, write boundaries, and OS failure modes (`ENOSPC`, `EACCES`, `ENODEV`) (`SAF-06`, `SAF-07`, `SAF-08`, `OPS-08`).
  - **Defect Fixes:** Fixed 2 `unnecessary_lambdas` analyzer issues in [`test/core/database/migration_fixtures_test.dart`](../test/core/database/migration_fixtures_test.dart).
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off `End-to-end, filesystem compatibility and failure tests.` and recorded evidence by requirement ID.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 508 tests passing.
  - `python3 -m unittest discover -s test/helper`: all 9 helper tests passing.
  - `flutter build linux --debug --no-pub`: built `build/linux/x64/debug/bundle/storium` cleanly.
- **Next:** Prompt 37 (final benchmarks).

## V3 Entry 36 — 2026-12-30 (Final Performance Evidence & Automated Regression Gates, PRF-04 to PRF-10)

- **Status:** Completed final V3 release-mode performance benchmarks and automated regression gates on `v3/develop` (no new features):
  - **10K, 100K & 1M Scanner Benchmarks (`PRF-04`, `PRF-06`, `PRF-10`):** Re-ran [`benchmarks/v3_scanner_benchmark.dart`](../benchmarks/v3_scanner_benchmark.dart) (`dart build cli` AOT release) on identical 4-profile `/var/tmp` `ext4` NVMe fixtures (10K×5, 100K×5, 1M×3). Ground-truth `correctnessVerified: true` on all runs (`9,774` / `97,728` / `977,274` scannable files).
    - **Met targets:** Cached startup `0.25 ms` at 1M (`< 1 s`, `9,779×` vs V2), Explorer root open `0.34 ms` at 1M (`< 100 ms`, `15,640×` vs V2), `Ctrl+K` search `98.98 ms` median (`< 200 ms`, `2.08×` vs V2), SQLite keyset search `174.82 ms` median (`< 200 ms`), bounded memory `636.08 MiB` `VmHWM` (vs V2 `673.14 MiB`), and 10K watcher fast path `17.73 ms` (`33.61×`) / 1% incremental `86.72 ms` (`6.86×`).
    - **Unmet targets (documented without relaxing gates):** End-to-end initial cold scan at 100K (`7,364.46 ms` vs V2 `5,951.51 ms`) and 1M (`141,211.20 ms` vs V2 `58,254.41 ms`) due to periodic `computeVolumeAccounting` `GROUP BY` scans during active writes + FTS5 trigger write cost; 100K/1M proportional incremental refresh due to `maxWatchedDirectories = 8192` safe fallback to `fullReconciliation`; and 60 FPS during active 100K initial scan (`v3_frame_benchmark`: `2/2` frames > `16.67 ms`, max `463.14 ms`) due to UI-isolate SQLite batch writes.
  - **Stage Breakdown (`PRF-05`):** Re-ran [`benchmarks/enumeration_benchmark.dart`](../benchmarks/enumeration_benchmark.dart) (`50.34 ms` / `565.90 ms` / `5,638.69 ms` discovery; `70.51 ms` / `798.69 ms` / `8,450.69 ms` enum+metadata, `4.04×`–`7.71×` vs V2) and [`benchmarks/wal_writer_benchmark.dart`](../benchmarks/wal_writer_benchmark.dart) (`336 ms` / `4,241 ms` / `52,476 ms`, `VmHWM` `67.2 MiB` at 1M).
  - **Hardware Limitation (`PRF-07`):** `lsblk` confirmed no physical HDD, SATA SSD, or external USB drive is attached; only NVMe `ext4` was tested.
  - **Automated Regression Gates (`PRF-08`):** Added [`benchmarks/regression_baselines.json`](../benchmarks/regression_baselines.json) (empirical tolerances from repeat-run variance), [`benchmarks/regression_gate.dart`](../benchmarks/regression_gate.dart) (`30/30` checks passed), [`benchmarks/run_v3_benchmarks.sh`](../benchmarks/run_v3_benchmarks.sh), and [`test/core/scanner/performance_regression_gate_test.dart`](../test/core/scanner/performance_regression_gate_test.dart).
  - **Final Report & Progress:** Published [`docs/V3_PERFORMANCE_REPORT.md`](V3_PERFORMANCE_REPORT.md) and updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md).
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `flutter test -j 2 --no-pub`: all 512 tests passing.
  - `dart run benchmarks/regression_gate.dart ...`: 30/30 checks passed.
- **Next:** Prompt 38 (security and accessibility review).

## V3 Entry 37 — 2026-12-30 (Pre-Release Security, Privacy, Visual & Accessibility Review)

- **Status:** Completed pre-release security, privacy, visual, and accessibility review on `v3/develop` (no new features):
  - **Security & Helper Audit ([`docs/V3_SECURITY_REVIEW.md`](V3_SECURITY_REVIEW.md)):** Traced all file-mutating paths (`DefaultOperationPipeline`, `LocalOperationFileSystem`, `SafeTrashService`, `SafeFileMover`, `DatabaseBackupManager`, `InstallationMigrationService`, `SystemdSchedulerService`, `FileManagerIntegrationService`, developer cache/git/dependency services, `LocalAutoCareService`, `HeadlessTaskRunner`) and the full `io.github.omkarkamat.storium.Maintenance` D-Bus helper interface (`storium-maintenance-helper`, Polkit `.policy`, systemd unit, `PkexecFallbackAdapter`). Confirmed no unrestricted root endpoint, no stored credentials, `isRunningAsRoot()` guard in `lib/main.dart`, and protected targets blocked on every path.
  - **Privacy Audit:** Confirmed personal-file analysis stays strictly local (only UNIX domain socket `/run/dbus/system_bus_socket` in `DbusSystemClient` and static release-notes URL constants in `developer_toolchain_parsers.dart`) and exclusions (`ProtectedLocationChecker`, `never_touch_folders`, `media_excluded_folders`) are enforced.
  - **Accessibility & Visual Audit:** Verified light/dark WCAG AA contrast (`>= 4.5:1`), compact `960x640` rendering across all 6 destinations, `2.0x` text scale, keyboard-only navigation (`Alt+1..6`, `Ctrl+K`, `Ctrl+,`, `F5`), screen reader `Semantics`, and `MediaQuery.disableAnimationsOf(context)` reduced motion.
  - **Critical Findings Fixed:**
    1. `SafeFileMover.moveFile` & `undoMove` ([`lib/core/services/safe_file_mover.dart`](../lib/core/services/safe_file_mover.dart)): Added `SafetyPolicy.validateOperation` before `Directory.create(recursive: true)` so non-existent subdirectories inside protected locations are never created before blocking.
    2. `SafeTrashService` ([`lib/core/services/safe_trash_service.dart`](../lib/core/services/safe_trash_service.dart)): Forwarded `entryPoint` in `purgeExpired`, `purgeSelected`, and `emptyRecovery` to `_purgeEntries`.
    3. `storium-maintenance-helper` ([`packaging/helper/storium-maintenance-helper`](../packaging/helper/storium-maintenance-helper)): `_verify_snap_revisions_disabled` now fails closed (`HelperError`) when `snap list --all` exits non-zero.
  - **Regression Tests Added:** Added `SafeFileMover` protected-directory test in [`test/core/safety/safety_policy_test.dart`](../test/core/safety/safety_policy_test.dart) and fail-closed Snap revision test in [`test/helper/test_storium_maintenance_helper.py`](../test/helper/test_storium_maintenance_helper.py).
  - **Updated [`docs/V3_PROGRESS.md`](V3_PROGRESS.md):** Checked off `Authentication and file-operation security review.` and `Resolve usability, visual, accessibility and reliability regressions.`
- **Verification:**
  - `flutter analyze`: 0 issues.
  - `python3 test/helper/test_storium_maintenance_helper.py -v`: 10/10 passed.
  - `flutter test` (security, safety, and visual/a11y suites): 59/59 passed (full 512-test suite also passed prior to final test additions).
- **Next:** Prompt 39 (packaging and release).

## V3 Entry 38 — 2026-12-30 (Storium 3.0.0 Release Packaging, Documentation & Release Gate Audit)

- **Status:** Prepared Storium `3.0.0` release artifacts, documentation, and release-gate audit on `v3/develop` (**tag `v3.0.0` NOT created yet**, awaiting user approval of documented deviations):
  - **Version & Release Artifacts (`3.0.0`):** Updated version to `3.0.0` (`3.0.0+3`) in [`pubspec.yaml`](../pubspec.yaml), [`packaging/deb/build_deb.sh`](../packaging/deb/build_deb.sh), [`snap/snapcraft.yaml`](../snap/snapcraft.yaml), [`linux/packaging/io.github.omkarkamat.storium.metainfo.xml`](../linux/packaging/io.github.omkarkamat.storium.metainfo.xml), [`.github/workflows/release.yml`](../.github/workflows/release.yml), and [`README.md`](../README.md). Built `build/linux/x64/release/bundle/storium`, `dist/storium_3.0.0_amd64.deb` (`11M`), and `dist/storium-3.0.0-linux-amd64.tar.gz` (`13M`). Validated `.desktop` with `desktop-file-validate` and `.metainfo.xml` with `appstreamcli validate --no-net`.
  - **Clean Ubuntu `24.04` `.deb` Verification (Docker `ubuntu:24.04`):**
    - **Fresh install:** Installed `storium_3.0.0_amd64.deb` via `apt-get install`; verified `/opt/storium/storium`, `/usr/bin/storium` and `/usr/bin/storage_keeper` symlinks, `/usr/libexec/storium/storium-maintenance-helper` (`python3 -m py_compile` OK), `/usr/share/polkit-1/actions/io.github.omkarkamat.storium.policy`, D-Bus conf/service, and `storium-maintenance.service`.
    - **Upgrade from V2 (`2.0.0` -> `3.0.0`) with real data:** Installed `dist/storium_2.0.0_amd64.deb`, seeded `~/.local/share/storage_keeper/storage_keeper.db` (schema v3 WAL with settings, protected locations, favourites, action log, trash index), `holding/v2_deleted_note.txt`, and `~/Documents/personal_keep.txt`, then upgraded to `storium_3.0.0_amd64.deb`. Confirmed helper/policy upgraded cleanly and `xvfb-run -a storium --list-tasks`, `storage_keeper --list-tasks`, and `storium --task=safe-junk-cleanup --dry-run` ran as non-root `testuser` (creating schema v8 `storium.db`).
    - **Uninstall & purge:** Ran `apt-get remove` and `apt-get purge storium`; confirmed `/opt/storium`, helper, policy, and `/usr/bin/*` symlinks were removed while personal files and recoverable data remained intact.
  - **Documentation Updated:** Updated [`docs/USER_GUIDE.md`](USER_GUIDE.md), [`docs/V3_ARCHITECTURE.md`](V3_ARCHITECTURE.md), [`CHANGELOG.md`](../CHANGELOG.md), and [`docs/V3_PROGRESS.md`](V3_PROGRESS.md) with V3.0.0 workflows, supported platforms (`Ubuntu 24.04 LTS+ amd64`), measured performance, and known limitations.
  - **Deviations Requiring Explicit User Approval (`docs/V3_TESTING.md` §3):**
    1. **Snap packaging:** `snapcraft` is not installed locally (and `AGENTS.md` forbids installing system packages without asking), and strict Snap confinement cannot install host-wide `/usr/share/polkit-1/actions/` or `/usr/share/dbus-1/system.d/` files. Only `.deb` and `.tar.gz` were built and tested locally.
    2. **Scanner performance (`docs/V3_PERFORMANCE_REPORT.md`):** Cold full scan at 100K (`7.36 s` vs V2 `5.95 s`) and 1M (`141.21 s` vs V2 `58.25 s`) is slower than V2; 100K/1M incremental refresh falls back to `fullReconciliation` (`maxWatchedDirectories = 8192`); active 100K scan drops below 60 FPS (`max 463.14 ms`); and `PRF-07` benchmarked NVMe `ext4` only (no HDD/SATA/USB hardware attached).
    3. **Non-`ext4` kernel mounts:** Real `ext4`/`tmpfs` I/O tested; `btrfs`, `ntfs`, `exfat`, and `iso9660` verified via `FilesystemCapabilities` and `caseInsensitiveProbe`.
  - **Deferred for Later Version (`docs/V3_SPEC.md` §6):** Similar-video detection, acoustic fingerprinting, face grouping, transcription; OCR/content indexing/semantic embeddings; tags & smart collections; media compression/conversion/editing; expanded Docker/AI/Git/SDK/licence expansion; storage forecasting; network-drive indexing & full backup suite; native Rust/C++ scanner; Windows/macOS/other distros/architectures; accounts/cloud sync/chatbot/plugin marketplace; full file manager/media player/app store/process manager.
- **Next:** Await user approval of deviations (and optional Snap build environment / `snapcraft` decision) before creating the `v3.0.0` release tag.

## V3 Entry 39 — 2026-12-30 (CI Workflow, `main` Merge & `v3.0.0` Release Tag)

- **Status:** User approved proceeding with the `v3.0.0` release:
  - Added [`.github/workflows/ci.yml`](../.github/workflows/ci.yml) to run `flutter analyze`, `flutter test -j 2`, `python3 -m unittest discover -s test/helper`, `desktop-file-validate`, and `appstreamcli validate --no-net` on pushes and pull requests to `main`, `develop`, and `v3/develop` (plus `workflow_dispatch`).
  - Fast-forwarded `main` to `v3/develop`, created annotated tag `v3.0.0`, and pushed `v3/develop`, `main`, and `v3.0.0` to `origin` to trigger both `CI` and `Release` GitHub Actions workflows.
- **Verification:**
  - `flutter analyze --no-pub`: 0 issues.
  - `python3 -m unittest discover -s test/helper`: 10/10 passed.
  - `flutter test -j 2 --no-pub`: all 513 tests passed (verified on `06f4234`; only `.github/workflows/ci.yml` and `docs/HANDOFF.md` added on top).
