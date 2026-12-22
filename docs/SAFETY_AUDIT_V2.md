# Storium V2 Pre-Release Safety & Failure Audit

**Date:** 2026-12-22  
**Roles:** Safety Auditor & Tester  
**Scope:** Pre-release audit of V2 file-mutating paths, system commands, protection guards, failure modes, V1 database upgrade, and Recovery space accounting.

---

## 1. File-Mutating & System Command Paths Traced

### 1.1 Delete, Move, Restore, and Overwrite Paths

| Component | File | Operations & Safety Controls |
| --- | --- | --- |
| **Recovery / Safe Trash** | `lib/core/services/safe_trash_service.dart` (`DefaultSafeTrashService`) | `moveToHolding`, `restore`, `restoreBatch`, `undoLast`, `purgeSelected`, `emptyRecovery`, `purgeExpired`. Writes `pending` `action_log` before filesystem mutation; atomic `rename` on same filesystem; cross-device `EXDEV` fallback checks `availableSpaceBytes`, copies to `.staging.<n>`, verifies byte-for-byte (`verifyIdentical` / `verifyDirectoryIdentical`), promotes, and deletes source only after verification (rolling back destination if source deletion fails). Permanent deletion (`_purgeEntries`) requires `userConfirmed: true` for `purgeSelected` and `emptyRecovery`. |
| **Trash Filesystem Adapter** | `lib/core/services/safe_trash_file_system.dart` (`LocalSafeTrashFileSystem`) | Executes `rename`, `copyFile`, `copyDirectory`, `deleteFile`, `deleteDirectory`, `writeString` (`.trashinfo`), and `df -Pk -- <dir>` free-space checks. |
| **Safe File Mover** | `lib/core/services/safe_file_mover.dart` (`SafeFileMover`) | `moveFile`, `undoMove`, `cleanupOrphanedStagingFiles`. Logs `ActionLogStatus.pending` -> `applied`/`failed`; handles name collisions via `_nextAvailablePath` (never overwrites); cross-device `EXDEV` checks `df -B1 -P -- <dir>`, copies to `.staging.<n>`, verifies bytes, renames, and unlinks source (now rolls back `destinationPath` if source unlink fails). |
| **Batch Move & Journal** | `lib/core/services/resumable_batch_move_runner.dart`, `lib/core/services/operation_journal_service.dart` | Persists batch progress in `v2_long_operations_journal`; supports pause, resume, sleep-jump re-verification, and `rollbackOperation` via `action_log`. |
| **Folder Target Mover** | `lib/features/media_review/data/local_folder_target_service.dart` (`LocalFolderTargetService`) | Moves media items to user-chosen folders with `ProtectedLocationChecker` (`ProtectedOperation.filing`), collision prompts/auto-rename, `EXDEV` staging, and `action_log` undo. |
| **DB Backup & Restore** | `lib/core/database/database_backup_manager.dart` (`DatabaseBackupManager`) | `createPreMigrationBackup` copies DB to `.tmp` then renames atomically to `.v<ver>.<ts>.bak`; `restoreFromBackup` removes stale `-wal`/`-shm` sidecars and restores atomically via `.restore.tmp`. |
| **Storage Explorer** | `lib/features/storage/data/local_storage_explorer_service.dart` (`LocalStorageExplorerService`) | `moveToRecovery` and `undoMoveToRecovery` delegate exclusively to `SafeTrashService`; guarded by `ProtectedLocationChecker` (`ProtectedOperation.filing`). |
| **Smart Cleanup & Best Copy** | `lib/features/storage/data/local_smart_cleanup_service.dart`, `lib/features/cleanup/data/local_duplicate_service.dart`, `lib/features/cleanup/data/local_file_finder_service.dart`, `lib/features/cleanup/data/local_cleanup_service.dart` | All removals route through `SafeTrashService.moveToHolding` with explicit user confirmation and `ProtectedLocationChecker` (`ProtectedOperation.cleanup`). |
| **File Inbox & Swipe Review** | `lib/features/file_inbox/data/local_file_inbox_service.dart`, `lib/features/file_inbox/data/local_inbox_swipe_review_service.dart` | Filing uses `SafeFileMover`; removals stage in tray and move to `SafeTrashService` only after confirmation; both check `ProtectedLocationChecker` (`ProtectedOperation.filing`). |
| **Auto Care (V2)** | `lib/features/auto_care/data/local_auto_care_service.dart` (`LocalAutoCareService`) | Only cleans `_approvedTempCategories` (`userCaches`, `thumbnailsCache`) into `SafeTrashService.moveToHolding` when enabled; never purges Recovery; enforces `ProtectedLocationFilter` (`ProtectedOperation.automation`), `never_touch_folders`, `media_excluded_folders`, personal directory markers, `.git`, and source extensions. Legacy V1 systemd unit cleanup deletes only `storage-keeper-*` unit files in `~/.config/systemd/user/`. |
| **Project Hibernation** | `lib/features/developer/data/local_developer_cache_service.dart` | Moves only verified regenerable directories (`node_modules`, `.dart_tool`, `build`, `target`, etc.) to `SafeTrashService`; blocks uncommitted/untracked changes unless explicitly confirmed; preserves `.git`, manifests, locks, and source files. |
| **File Manager Integration** | `lib/core/services/file_manager_integration_service.dart` | Installs/removes only `~/.local/share/nautilus/scripts/Open in Storage Keeper` and `~/.local/share/applications/storage-keeper-folder.desktop`. |
| **Settings Export/Import** | `lib/features/settings/data/local_settings_bundle_service.dart` | Writes JSON bundle to user-selected export path only. |
| **Thumbnail Generator** | `lib/features/media_review/data/media_thumbnail_generator.dart` | Deletes only stale/empty output thumbnail files inside Storium's thumbnail cache directory. |

### 1.2 System Command Paths

All `Process.run`, `Process.start`, and `Process.runSync` calls use explicit executable names and `List<String>` argument arrays. **Zero** calls use `runInShell: true`, `/bin/sh`, `/bin/bash`, or `sudo`.

- **Privilege elevation:** `pkexec` is used only in `lib/features/updates/data/local_update_service.dart` for user-triggered `apt-get`, `snap`, and `flatpak` operations.
- **Disk & drive inspection:** `df` (`safe_file_mover.dart`, `safe_trash_file_system.dart`, `disk_space_provider.dart`, `linux_external_drive_service.dart`) and `lsblk -J` (`linux_external_drive_service.dart`). All `df` invocations now pass `--` before the path argument.
- **Desktop integration & dialogs:** `xdg-open -- <dir>`, `zenity`, `kdialog`, `notify-send`, `chmod +x` (Nautilus script), `which nautilus`, `systemctl --user`, `loginctl`.
- **Media/document inspection:** `ffmpeg`, `ffprobe`, `pdftotext`.
- **Labs developer tools (hidden behind `V2FeatureFlag.labs`):** `git`, `docker`, and package-manager CLI (`DependencyCommandRunner`, `LocalGitMaintenanceService`, `LocalDeveloperRepoService`).

---

## 2. Personal Files, Source Code & Protected Locations Verification

- **Shared Protection Guard (`lib/core/services/protected_location_checker.dart`):**
  - Protects Linux system folders (`/proc`, `/sys`, `/dev`, `/run`, `/snap`, `/boot`, `/lost+found`, `/bin`, `/sbin`, `/lib`, `/lib64`, `/usr`, `/etc`) for all operations.
  - Protects hidden configuration & keys (`~/.config`, `~/.ssh`, `~/.gnupg`, `~/.pki`, `~/.kube`, `~/.aws`, `~/.docker`, `~/.local/share/keyrings`, `.env*`, `.gitconfig`, `.netrc`, etc.) for all operations.
  - Protects `.git` repository metadata for all operations, and protects source code extensions (`.dart`, `.py`, `.js`, `.ts`, `.rs`, `.go`, `.c`, `.cpp`, etc.) and project manifests/locks (`pubspec.yaml`, `package.json`, `Cargo.toml`, etc.) for `ProtectedOperation.cleanup` and `ProtectedOperation.automation`.
  - Merges user-protected folders (`protected_locations` table) and legacy `never_touch_folders`.
- **No Automatic Removal of Personal Files or Source Code:**
  - `LocalAutoCareService` never calls `purgeExpired` or `emptyRecovery`, never cleans outside `userCaches` and `thumbnailsCache`, and blocks personal directory markers, `.git`, source extensions, `media_excluded_folders`, and `ProtectedLocationFilter` (`ProtectedOperation.automation`).
  - `Best Copy` (`LocalDuplicateService`) never auto-selects similar photos for removal and never penalizes edited photos.

---

## 3. Serious Findings Found & Fixed

1. **`LocalSmartCleanupService.moveToRecovery` bypassed `ProtectedLocationChecker` (`lib/features/storage/data/local_smart_cleanup_service.dart`):**
   - *Risk:* If items were passed directly or protected after scanning, `moveToRecovery` did not re-check `ProtectedLocationChecker` before calling `moveToHolding`.
   - *Fix:* Added `ProtectedLocationChecker.load(protectedLocationsRepository, settingsService: settingsService)` check inside `moveToRecovery`, failing and skipping any protected item.
2. **`LocalFileInboxService.moveToRecovery` lacked `ProtectedLocationChecker` guard (`lib/features/file_inbox/data/local_file_inbox_service.dart`):**
   - *Risk:* Could stage a protected file if passed in a `FileInboxItem`.
   - *Fix:* Added `checker.ensureAllowed(item.path, operation: ProtectedOperation.filing)` before `moveToHolding`.
3. **`LocalStorageExplorerService._isProtectedPath` ignored `hiddenConfig`, `.git`, and `never_touch_folders` (`lib/features/storage/data/local_storage_explorer_service.dart`):**
   - *Risk:* Only checked `defaultSystemPaths` and `protected_locations`, leaving `~/.ssh`, `~/.gnupg`, `~/.config`, `.git`, and `never_touch_folders` unprotected in Storage Explorer.
   - *Fix:* Switched `_refreshProtectedSet`, `_isProtectedPath`, and `_isSystemProtectedPath` to `ProtectedLocationChecker.load(..., settingsService: _settingsService)` with `ProtectedOperation.filing`.
4. **`LocalAutoCareService._cleanVerifiedTempFiles` omitted `settingsService` and `ProtectedOperation.automation` (`lib/features/auto_care/data/local_auto_care_service.dart`):**
   - *Risk:* `never_touch_folders` was not loaded into `ProtectedLocationFilter`, and `isProtected` defaulted to `ProtectedOperation.scan` instead of `ProtectedOperation.automation`.
   - *Fix:* Passed `settingsService: settingsService` to `ProtectedLocationFilter.load` and `operation: ProtectedOperation.automation` to `isProtected`.
5. **`SafeFileMover._executeMove` did not roll back `destinationPath` if `sourcePath.delete()` failed (`lib/core/services/safe_file_mover.dart`):**
   - *Risk:* On cross-device `EXDEV` move, if `stagingPath` was renamed to `destinationPath` and `sourcePath.delete()` threw, the catch block tried to delete `stagingPath` (already moved) and left a duplicate at `destinationPath`.
   - *Fix:* Added explicit `try/catch` around `File(sourcePath).delete()` that deletes `destinationPath` on failure.
6. **Missing `--` end-of-options delimiter in `df` / `xdg-open` calls (`safe_file_mover.dart`, `disk_space_provider.dart`, `linux_external_drive_service.dart`, `local_file_inbox_service.dart`):**
   - *Risk:* Paths starting with `-` could be parsed as CLI flags.
   - *Fix:* Added `'--'` before path arguments in all four locations.
7. **Stale Home Recovery stats after clearing Recovery (`lib/app/shell/app_shell.dart`):**
   - *Risk:* Returning to Home after emptying Recovery showed cached `heldInRecoveryBytes` / `actuallyRecoveredBytes` until manual refresh.
   - *Fix:* Triggered `widget.homeController?.refreshInBackground()` when navigating to `V2Destination.home`.

---

## 4. Failure-Mode, Upgrade & Space Accounting Verification

Verified via `test/safety_audit_v2_test.dart`, `test/hardening_edge_cases_test.dart`, `test/core/database/v2_migration_test.dart`, `test/core/services/operation_journal_and_batch_runner_test.dart`, `test/core/services/recovery_service_test.dart`, and `test/features/external_drives/linux_external_drive_service_test.dart`:

- **Real V1 Database Upgrade:** Opens a real SQLite v1 file on disk (`PRAGMA user_version = 1`), creates `.v1.<ts>.bak`, migrates to v3 with zero data loss, and preserves `trash_index` / `action_log` entries.
- **Interrupted Operations:** `ResumableBatchMoveRunner` + `OperationJournalService` tracks `pending` -> `applied` `action_log` rows and rolls back moved files cleanly.
- **Full Disk (`ENOSPC`):** `SafeTrashService` and `SafeFileMover` abort cross-device copies before writing when `availableSpaceBytes < expectedBytes`, and clean up `.staging.*` files.
- **Removed External Drives:** `ExternalDrivesController.verifyActiveDriveConnected()` detects mid-operation disconnects and surfaces a safe pause warning with `Return to Home`.
- **Unusual File Names:** Tested leading `-` (`-rf --no-preserve-root.txt`), single/double quotes, Unicode/emoji (`emoji_📦_café.pdf`), and embedded newlines (`line1\nline2.txt`) through `SafeTrashService` move/restore and `SafeFileMover`.
- **Recovery Space Accounting:** Confirmed `heldInRecoveryBytes` drops to `0`, `activeItemCount` drops to `0`, `actuallyRecoveredBytes` increments by `freedBytes`, and `potentialSavingsBytes` remains independent after `emptyRecoveryConfirmed()`.

---

## 5. Open Risks

1. **`getActuallyRecoveredBytes` 5,000-row window (`lib/core/services/safe_trash_service.dart:947`):** Queries `getRecent(limit: 5000, status: ActionLogStatus.applied)` and sums `purge` entries in memory. On heavy long-term installations with >5,000 applied actions, older `purge` totals could age out of the summary; a dedicated SQL `SUM` query in `ActionLogRepository` is recommended post-release.
2. **Cross-device directory move with symlinks (`lib/core/services/safe_trash_file_system.dart:119`):** `copyDirectory` only copies regular files and subdirectories, skipping symlinks before deleting the source directory. Avoid moving directories containing symlinks across filesystems.
3. **Labs-only `AutomationTaskKind.purgeExpiredTrash` (`lib/features/automation/data/local_automation_service.dart:397`):** Off and hidden in V2 (`V2FeatureFlag.labs = false`), but if a user enables Labs Automation and configures that legacy task, it calls `purgeExpired` without an interactive dialog.
