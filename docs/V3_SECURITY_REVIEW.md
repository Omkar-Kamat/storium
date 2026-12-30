# Storium V3 — Pre-Release Security, Privacy, Visual & Accessibility Review

**Review scope:** Pre-release verification of Storium V3 (`v3/develop`) against [AGENTS.md](../AGENTS.md), [AUTHENTICATION_V3.md](AUTHENTICATION_V3.md), and [V3_TESTING.md](V3_TESTING.md) (security, privacy, and visual/accessibility release gates). No new features were added.

---

## 1. Security Review

### 1.1 Unprivileged Flutter Process & Credential Handling (AUTH-05, AUTH-06)

- **No root Flutter process:** `lib/main.dart` (`main()`) invokes `isRunningAsRoot()` (`lib/core/auth/root_guard.dart`) via `libc.so.6` `geteuid()` (with `EUID`/`UID` environment fallback) before initializing Flutter or headless tasks. If `geteuid() == 0`, the process writes an error to `stderr` and exits immediately with code `1`.
- **No stored credentials:** Audited `lib/` for `password`, `passwd`, `sudo`, and `credential`. Zero password prompts, password caches, `sudo` pipes, or `NOPASSWD` rules exist. All elevated operations delegate to native Polkit (`auth_admin`) via the restricted D-Bus helper or per-operation `pkexec` fallback.
- **No background privilege acquisition:** `DefaultAdminSessionService.unlockForPlan` and `executePlanStep` (`lib/core/auth/admin_session_service.dart`) reject `isBackgroundAutomation: true` immediately without acquiring, reusing, or extending any administrator session. `LocalUpdateService` passes `isBackgroundAutomation: entryPoint == SafetyEntryPoint.automation`.

### 1.2 Restricted Maintenance Helper Interface (`storium-maintenance-helper`)

Audited `packaging/helper/storium-maintenance-helper`, `packaging/helper/io.github.omkarkamat.storium.Maintenance.conf`, `packaging/helper/io.github.omkarkamat.storium.Maintenance.service`, `packaging/helper/io.github.omkarkamat.storium.policy`, and `packaging/helper/storium-maintenance.service`:

- **D-Bus surface (`io.github.omkarkamat.storium.Maintenance` at `/io/github/omkarkamat/storium/Maintenance`):**
  - `OpenSession(mode, inactivity_timeout_minutes, allowed_operations, plan_digest, lock_on_screen_lock) -> (session_id, expires_at_epoch_ms)`
  - `ExecuteOperation(session_id, operation_id, payload_json) -> (exit_code, stdout_text, stderr_text)`
  - `LockSession(session_id) -> (revoked)`
  - `GetSessionStatus(session_id) -> (active, expires_at_epoch_ms, state)`
  - Signal: `SessionRevoked(session_id, reason)`
- **No unrestricted root endpoint:** Every `ExecuteOperation` call must match an `operation_id` in `ALLOWED_OPERATIONS` (`apt.refresh`, `apt.upgrade`, `apt.autoremove`, `apt.clean`, `apt.remove`, `snap.refresh`, `snap.remove`, `snap.remove_revision`, `flatpak.update`, `flatpak.uninstall`, `flatpak.uninstall_unused`, `logs.prune_rotated`, `crash.prune_reports`, `system.reboot`) and within the session's approved `allowed_operations`. No arbitrary command execution, shell strings (`shell=False`), arbitrary file-write endpoints, or caller-supplied executable paths exist.
- **Argument & environment restriction:** Package names (`APT_PACKAGE_RE`), Snap names (`SNAP_NAME_RE`), Snap revisions (`SNAP_REVISION_RE`), and Flatpak IDs (`FLATPAK_ID_RE`) are strictly validated against allowlists and bounded counts (`MAX_APT_PACKAGES=500`, `MAX_SNAP_NAMES=200`, `MAX_SNAP_REVISIONS=200`, `MAX_FLATPAK_IDS=200`). Commands execute with `CLEAN_ENV` (`PATH=/usr/sbin:/usr/bin:/sbin:/bin`, `DEBIAN_FRONTEND=noninteractive`, `LC_ALL=C.UTF-8`, `LANG=C.UTF-8`).
- **Caller identity binding & revocation:** Every call resolves the real D-Bus peer (`GetConnectionUnixUser`, `GetConnectionUnixProcessID`, `/proc/<pid>/stat` field 22 `starttime`, and `org.freedesktop.login1.Manager.GetSessionByPID`) and binds sessions to `(sender, uid, pid, proc_starttime, logind_session_id)`. Sessions are revoked on `LockSession`, inactivity timeout (`5/15/30/60` min), hard max lifetime (`HARD_MAX_LIFETIME_SECONDS`), D-Bus `NameOwnerChanged` disconnect, and `org.freedesktop.login1.Session.Lock` screen lock.
- **Polkit & systemd hardening:** All three Polkit actions (`session`, `per-op`, `system-destructive`) require `allow_any=no`, `allow_inactive=no`, `allow_active=auth_admin`. The systemd unit enforces `PrivateTmp=yes`, `ProtectHome=yes`, `ProtectKernelTunables=yes`, `ProtectControlGroups=yes`, `RestrictRealtime=yes`, `RestrictSUIDSGID=yes`, and `MemoryDenyWriteExecute=yes`.
- **Safe log/crash pruning:** `safe_prune_directory` walks `/var/log` (max depth 3) and `/var/crash` (max depth 1) using `os.open(..., O_RDONLY | O_DIRECTORY | O_NOFOLLOW)`, `os.lstat(..., dir_fd=...)`, and `os.unlink(..., dir_fd=...)`, skipping all symlinks.
- **Fallback (`PkexecFallbackAdapter`):** When the D-Bus helper is absent, `PkexecFallbackAdapter` (`lib/core/auth/privileged_maintenance_adapter.dart`) validates arguments via `UpdateCommandValidator` and invokes `pkexec` with fixed argument arrays for the same bounded operation set (or `systemctl reboot`).

### 1.3 File Mutation & System Command Paths

| Path / Component | Operations | Safety Enforcement |
|---|---|---|
| `DefaultOperationPipeline` (`lib/core/operations/operation_pipeline.dart`) | Move, rename, trash, restore, purge | Calls `SafetyPolicy.ensureWritable`, `SafetyPolicy.validateOperation` in `runChecks` and again immediately before `_executeSingleStep` (symlink/identity revalidation, protected targets, containment, explicit personal-file approval). |
| `LocalOperationFileSystem` (`lib/core/operations/operation_file_system.dart`) | Rename, cross-device staged copy + SHA-256 verify + delete, purge | Only invoked by `OperationPipeline` after stage 6 revalidation. Never overwrites existing destinations silently. |
| `SafeTrashService` (`lib/core/services/safe_trash_service.dart`) | Move to Recovery, restore, undo, purge | Routes moves/restores/purges through `SafetyPolicy` + `OperationPipeline`. `purgeExpired` skips personal paths (`SAF-12`). |
| `SafeFileMover` (`lib/core/services/safe_file_mover.dart`) | Move, undoMove | Routes through `SafetyPolicy` + `OperationPipeline`; destination directories validated before creation. |
| `DatabaseBackupManager` & `InstallationMigrationService` (`lib/core/database/`) | DB backup, restore, V1/V2 migration | Operates strictly within Storium's app data/cache directories using atomic temp-file copy + rename. |
| `SystemdSchedulerService` (`lib/features/automation/data/systemd_scheduler_service.dart`) | Write/delete `~/.config/systemd/user/storium-*.{service,timer}` | Scoped to user systemd directory; explicitly refuses to schedule `AutomationTaskKind.purgeExpiredTrash`. |
| `FileManagerIntegrationService` (`lib/core/services/file_manager_integration_service.dart`) | Install/remove Nautilus script & desktop entry | Scoped to XDG data home (`nautilus/scripts`, `applications`). |
| `LocalDeveloperCacheService` / `LocalGitMaintenanceService` / `LocalDependencyManagerService` | Dev cache clean, git gc, dependency clean | All file removals route through `SafeTrashService.moveToHolding` or `OperationPipeline` and check `SafetyPolicy.ensureWritable`. |
| `LocalAutoCareService` & `HeadlessTaskRunner` | Background maintenance | Enforce `SafetyPolicy.ensureWritable(entryPoint: SafetyEntryPoint.automation)`, never delete personal files automatically, never purge Recovery, and cannot acquire admin sessions. |

### 1.4 Critical Findings Fixed During Review

1. **`SafeFileMover.moveFile` & `undoMove` pre-validation (`lib/core/services/safe_file_mover.dart`):** `Directory(destinationDir).create(recursive: true)` (and `originalDir` in `undoMove`) previously ran before `OperationPipeline.runChecks`, which could create an empty subdirectory inside a protected location before the move was blocked. **Fixed:** Added `SafetyPolicy.validateOperation` before directory creation in both `moveFile` and `undoMove`.
2. **`SafeTrashService` `entryPoint` forwarding (`lib/core/services/safe_trash_service.dart`):** `purgeExpired`, `purgeSelected`, and `emptyRecovery` did not forward `entryPoint` to `_purgeEntries`, causing `OperationRequest.entryPoint` to default to `SafetyEntryPoint.ui`. **Fixed:** Forwarded `entryPoint: entryPoint` in all three methods.
3. **Helper Snap revision verification fail-open (`packaging/helper/storium-maintenance-helper`):** `_verify_snap_revisions_disabled` previously returned without error if `snap list --all` exited non-zero. **Fixed:** Now raises `HelperError` (`CommandFailed`) to fail closed.

---

## 2. Privacy Review

- **Local-only analysis:** Audited `lib/` for `http://`, `https://`, `HttpClient`, `Socket.connect`, and `InternetAddress`.
  - The only `Socket.connect` call is `DbusSystemClient` (`lib/core/auth/dbus_system_client.dart`) connecting to the local UNIX domain socket `/run/dbus/system_bus_socket`.
  - The only `https://` strings are static documentation/release-notes URL constants in `lib/features/updates/data/developer_toolchain_parsers.dart`.
  - Zero file contents, paths, hashes, thumbnails, or telemetry are transmitted off-device.
- **Exclusions respected:**
  - `ParallelDirectoryEnumerator`, `PersistentScanService`, `IncrementalScanService`, `IndexScanCoordinator`, and `FilesystemWatcher` enforce `ProtectedLocationChecker` (system paths, hidden config/keys, `.git`, user-protected places, `never_touch_folders`).
  - `LocalFastNavigationService` enforces both `ProtectedLocationChecker` and `media_excluded_folders`.
  - `LocalCleanupService` and `LocalSmartCleanupService` exclude protected paths and application state by default.

---

## 3. Accessibility & Visual Review

Verified via static inspection and `test/accessibility_test.dart` + `test/core/widgets/visual_accessibility_suite_test.dart`:

- **Light & dark themes:** Both `AppTheme.light()` and `AppTheme.dark()` pass WCAG AA contrast (`>= 4.5:1`) across `onSurface`, `onSurfaceVariant`, `onPrimary`, `onPrimaryContainer`, `onError`, `primary`, `error`, `warning`, and `positive`.
- **Compact windows:** All 6 primary destinations render at `960x640` in both light and dark themes without overflow or exceptions.
- **2.0x text scaling:** Shell, all destinations, and `CommandPaletteDialog` render at `2.0x` text scale without overflow.
- **Keyboard-only navigation:** `Alt+1..6` destination switching, `Ctrl+K` command palette, `Ctrl+,` Settings, `F5` non-blocking refresh, and shared shell actions work via keyboard.
- **Screen reader semantics:** Sidebar search trigger, `CommandPaletteDialog`, and `EmptyState` (`loading`, `disconnected`, `error`) expose explicit `Semantics` labels.
- **Reduced motion:** All `AnimatedContainer`, `AnimatedSwitcher`, `AnimatedCrossFade`, and `AnimatedOpacity` widgets in `lib/` check `MediaQuery.disableAnimationsOf(context)` and collapse durations to `Duration.zero`.

---

## 4. Verification Summary

- `flutter analyze`: 0 issues.
- `python3 test/helper/test_storium_maintenance_helper.py -v`: 9/9 passed.
- `flutter test`: All suites passed (including security, safety, privacy/exclusions, and visual/accessibility suites).
