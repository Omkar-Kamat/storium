# Safety Audit Report — Storium (`storage_keeper`)

**Audit Date:** 2026-12-22  
**Scope:** Every code path that deletes, moves, overwrites, or executes a system command (including OS updates, `systemd`, `xdg-open`, `zenity`/`kdialog`, `ffmpeg`/`ffprobe`/`pdftotext`, `git`, package managers/dependency tools, and `docker`).  
**Baseline:** `feature/developer-automation` (`1d86033`)

---

## 1. Executive Summary

Storium's core safety architecture is strong:
- **Recoverable deletion only:** User and developer artifact deletions route through `SafeTrashService` (`DefaultSafeTrashService`) into a holding directory with SQLite `trash_index` and `action_log` metadata for restore/undo. Permanent `File.delete` / `Directory.delete(recursive: true)` only occurs inside `SafeTrashService.purgeExpired` (after retention expiry or explicit purge) and for internal cache/staging cleanup (`MediaThumbnailGenerator`, `SystemdSchedulerService` unit removal, and cross-device `EXDEV` rollback).
- **UI isolation:** Zero files under `lib/app/` or `lib/features/*/ui/` import `dart:io`.
- **Update & privilege separation:** `UpdateCommandValidator` enforces strict allowlists for APT, Snap, and Flatpak identifiers; privileged system actions use `pkexec` on demand; the main app never runs as root.
- **Automation safety:** `LocalAutomationService` never auto-deletes personal files and restricts background updates to non-interactive Flatpak updates while developer automation only runs `git fetch` and read-only dependency/stale-artifact reports.

However, the audit identified **8 concrete hardening findings** (3 High, 4 Medium, 1 Low) that must be fixed before release:

| ID | Severity | Component | Summary | Status |
|---|---|---|---|---|
| **SA-01** | **High** | `LocalDependencyManagerService._safeRestoreBranch` | Runs `git reset --hard HEAD` without verifying HEAD is still on `tempBranch`. | Fixed on `fix/safety-hardening` |
| **SA-02** | **High** | `LocalDependencyManagerService._buildUpdateCommand` | `packageName` and `targetVersion` are passed to `pub`/`npm`/`yarn`/`pnpm`/`cargo`/`go`/`pip` without leading-dash or character validation. | Fixed on `fix/safety-hardening` |
| **SA-03** | **High** | Multiple CLI runners (`git branch`, `df`, `xdg-open`, `docker`) | Missing `--` end-of-options separator or leading-dash guard on file paths, branch names, and Docker IDs/volumes. | Fixed on `fix/safety-hardening` |
| **SA-04** | **Medium** | `SafeFileMover._executeMove` / `_copyVerified` | Cross-device `EXDEV` fallback only checks byte length, not byte-for-byte content, and does not re-check destination existence right before `rename`. | Fixed on `fix/safety-hardening` |
| **SA-05** | **Medium** | `DockerInspector` (`LocalDockerCommandRunner`) | No process timeout on `docker` CLI calls; a hung daemon blocks indefinitely. | Fixed on `fix/safety-hardening` |
| **SA-06** | **Medium** | `DependencyCommandRunner` (`defaultDependencyProcessRunner`) | No process timeout on ecosystem CLI / test commands. | Fixed on `fix/safety-hardening` |
| **SA-07** | **Medium** | `LocalGitMaintenanceService._defaultCommandRunner` | No process timeout and no `GIT_SSH_COMMAND='ssh -o BatchMode=yes'` to prevent interactive SSH passphrase hangs. | Fixed on `fix/safety-hardening` |
| **SA-08** | **Low** | `MediaThumbnailGenerator._runFfmpeg` | No process timeout on `ffmpeg` thumbnail/preview generation. | Fixed on `fix/safety-hardening` |

---

## 2. Traced File Mutation Paths (Delete, Move, Overwrite)

### 2.1 Core Trash & Move Primitives
- **`lib/core/services/safe_trash_service.dart` & `safe_trash_file_system.dart`:**
  - `moveToHolding`: Verifies source exists, handles directories and files, checks `availableSpaceBytes` (`df -Pk`) before cross-device `EXDEV` copy, copies to `.staging.<n>`, runs byte-for-byte `verifyIdentical` / `verifyDirectoryIdentical`, records `action_log` + `trash_index` in SQLite, and deletes source only after verification succeeds (rolling back staging/DB on failure).
  - `restore` / `undoLast`: Restores from holding back to original path; handles destination collisions via `RestoreDestinationPrompt` or unique suffix without silently overwriting.
  - `purgeExpired`: Only deletes expired holding entries (`expires_at <= asOf`) after retention period (`30` days default, `7` days for dev artifacts).
  - **Finding SA-03:** `LocalSafeTrashFileSystem.availableSpaceBytes` ran `Process.run('df', ['-Pk', directoryPath])` without `'--'`.
- **`lib/core/services/safe_file_mover.dart`:**
  - `moveFile` / `undoMove`: Moves files with `File.rename`, falling back on `EXDEV` (`errorCode == 18`) to staging copy + rename + source delete, and logs `action_log` entry.
  - **Finding SA-04:** `_copyVerified` only checked `actualBytes == expectedBytes` instead of byte-for-byte equality, and `_executeMove` did not re-check destination non-existence before `staging.rename(destinationPath)`.

### 2.2 Feature Consumers of Trash & Moves
- **`LocalCleanupService` (`lib/features/cleanup/data/local_cleanup_service.dart`):** Moves user-space junk items via `SafeTrashService.moveToHolding` with undo.
- **`LocalFileFinderService` & `LocalDuplicateService` (`lib/features/cleanup/data/`):** Moves selected large/forgotten/duplicate files via `SafeTrashService.moveToHolding` after explicit confirmation.
- **`LocalFolderTargetService`, `LocalAudioOrganizerService`, `LocalDocumentOrganizerService`, `LocalDownloadsInboxService`, `LocalSmartSessionService` (`lib/features/media_review/data/`):** Use `SafeFileMover` / `SafeTrashService` with collision handling and `action_log` undo.
- **`LocalDeveloperCacheService` (`lib/features/developer/data/local_developer_cache_service.dart`):** Moves regenerable project artifacts and global caches via `SafeTrashService.moveToHolding` with `dev_artifact_trash_retention_days` (`7` days). Strictly blocks `.git` and source paths and gates dirty repos behind `confirmedDirtyRepos`.
- **`MediaThumbnailGenerator` (`lib/features/media_review/data/media_thumbnail_generator.dart`):** `outFile.deleteSync()` only cleans up failed/empty cache output files under `$XDG_CACHE_HOME/storage_keeper/`.
- **`SystemdSchedulerService` (`lib/features/automation/data/systemd_scheduler_service.dart`):** Writes/deletes only `storage-keeper-*.{service,timer}` under `~/.config/systemd/user/`.

---

## 3. Traced System, Git, Dependency & Docker Commands

### 3.1 OS Updates & System Restart
- **`lib/features/updates/data/update_command_validator.dart`:** Strict regex allowlists for APT, Snap, and Flatpak package names; rejects leading `-` and `..`.
- **`lib/features/updates/data/update_command_runner.dart`:** Uses `Process.run` (30s timeout) and `Process.start` (20m timeout) with `LC_ALL=C` and no shell (`runInShell` default `false`).
- **`lib/features/updates/data/local_update_service.dart`:**
  - Read-only checks: `apt-get -s upgrade`, `apt-cache show`, `snap refresh --list`, `flatpak remote-ls --updates`.
  - Installs: `pkexec apt-get install --only-upgrade -y -- <validated>`, `pkexec snap refresh -- <validated>`, `flatpak update -y --noninteractive -- <validated>`.
  - Admin cleanup: `pkexec apt-get autoremove --purge -y`, `pkexec snap remove <name> --revision=<rev>`, `flatpak uninstall --unused -y --noninteractive`, `pkexec find /var/log -maxdepth 3 -type f (...) -delete`, `pkexec find /var/crash -maxdepth 1 -type f (...) -delete`.
  - Restart: `systemctl reboot` (confirmation-gated).
- **`lib/features/updates/data/developer_toolchain_service.dart`:** Validates `rustup` toolchain names and `npm` global package specs (`name@version`) against strict regexes and leading `-`. Note: `node-nvm` runs a hardcoded static `bash -c` snippet with no interpolated user input.

### 3.2 Git Commands
- **`LocalDeveloperRepoService` (`lib/features/developer/data/local_developer_repo_service.dart`):** Read-only `git status --porcelain=v2 --branch`, `git log -1 --format=%ct`, `git remote -v` with `GIT_TERMINAL_PROMPT=0`.
- **`LocalGitMaintenanceService` (`lib/features/developer/data/local_git_maintenance_service.dart`):**
  - `fetch --all --prune`, `status --porcelain`, `pull --ff-only`, `symbolic-ref`, `for-each-ref`, `branch --merged`, `stash list`, `count-objects -v`, `rev-parse`, `branch -d/-D`, `branch <name> <commit>`.
  - Protected branches (`main`, `master`, `develop`, `trunk`, `production`, `prod`, `staging`, `release/*`, `hotfix/*`, plus current/default branch) cannot be deleted. Deleted branch tip commit is recorded in `action_log` for undo.
  - **Findings SA-03 & SA-07:** Missing `--` before `branchName` in `branch -d/-D` and `branch <name> <commit>`, and no timeout / `GIT_SSH_COMMAND='ssh -o BatchMode=yes'` in `_defaultCommandRunner`.

### 3.3 Dependency Manager Commands
- **`LocalDependencyManagerService` & `DependencyCommandRunner` (`lib/features/developer/data/`):**
  - Runs `flutter`/`dart`, `npm`/`yarn`/`pnpm`, `cargo`, `go`, `pip`/`pip-audit`, `mvn`/`./gradlew`, and `git` (`status`, `rev-parse`, `checkout -b`, `diff`, `reset --hard HEAD`, `checkout`, `branch -D`).
  - **Finding SA-01 (High):** `_safeRestoreBranch` executed `git reset --hard HEAD` unconditionally without verifying `HEAD` is currently on `tempBranch`. If invoked later when the user had switched branches, uncommitted work on that branch would be lost.
  - **Finding SA-02 (High):** `_buildUpdateCommand` passed `packageName` and `targetVersion` without regex/leading-dash validation.
  - **Finding SA-06 (Medium):** `defaultDependencyProcessRunner` had no process timeout.

### 3.4 Docker Commands
- **`DockerInspector` (`lib/features/developer/data/docker_inspector.dart`):**
  - Read-only `docker version`, `docker ps -a`, `docker images`, `docker volume ls`.
  - Removal via `docker rm <id>`, `docker rmi <id>`, `docker volume rm <name>`, gated by command preview + user confirmation and logged via `action_log` in `LocalDeveloperCacheService.executeDockerCleanup`.
  - **Findings SA-03 & SA-05:** Missing leading-dash validation on Docker IDs/volume names, and no timeout on `LocalDockerCommandRunner.run`.

### 3.5 Desktop Helpers (`xdg-open`, `zenity`, `kdialog`, `notify-send`, `df`, `ffmpeg`, `ffprobe`, `pdftotext`)
- **Finding SA-03:** `xdg-open` in `local_duplicate_service.dart`, `local_file_finder_service.dart`, `local_media_index_service.dart`, and `local_activity_service.dart` passed paths without `'--'`.
- **Finding SA-08:** `MediaThumbnailGenerator._runFfmpeg` had no timeout.
