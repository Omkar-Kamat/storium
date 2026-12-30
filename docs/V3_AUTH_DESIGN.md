# Storium V3 — Linux Privilege & Authentication Design (`docs/V3_AUTH_DESIGN.md`)

**Status:** Proposed Design (Phase 0 / Pre-Phase 2) — **Awaiting Review & Approval**  
**Scope:** Design-only specification for eliminating repeated Linux administrator password prompts while preserving least-privilege security, auditability, and safe fallbacks. No helper code is implemented in this document.  
**Related Docs:** [`AGENTS.md`](../AGENTS.md), [`docs/AUTHENTICATION_V3.md`](AUTHENTICATION_V3.md), [`docs/V3_AUDIT.md`](V3_AUDIT.md)

---

## 1. Root Cause Analysis: Why Storium Prompts Repeatedly Today

An audit of [`lib/features/updates/data/local_update_service.dart`](../lib/features/updates/data/local_update_service.dart) confirms there is currently **no** custom Polkit `.policy` file, **no** restricted privileged helper service, and **no** session or batch authorization reuse.

Every privileged operation spawns a brand-new `pkexec` child process via `_commandRunner.runStreaming('pkexec', ...)`:

| # | Call Site (`local_update_service.dart`) | Method / Context | Exact Command Invoked | Prompt Behaviour Today |
|---|---|---|---|---|
| 1 | Lines 394–409 | `installUpdates` (APT refresh) | `pkexec env DEBIAN_FRONTEND=noninteractive apt-get update` | Prompt #1 |
| 2 | Lines 432–452 | `installUpdates` (APT upgrade) | `pkexec env DEBIAN_FRONTEND=noninteractive apt-get install -y --only-upgrade -- <pkgs>` | Prompt #2 (separate `pkexec` process) |
| 3 | Lines 488–499 | `installUpdates` (Snap refresh) | `pkexec snap refresh -- <snaps>` | Prompt #3 (separate `pkexec` process) |
| 4 | Lines 1052–1061 | `runPostUpdateCleanup` (`autoremoveOldPackages`) | `pkexec env DEBIAN_FRONTEND=noninteractive apt-get autoremove --purge -y` | Prompt #4 |
| 5 | Lines 1063–1070 | `runPostUpdateCleanup` (`aptPackageCache`) | `pkexec env DEBIAN_FRONTEND=noninteractive apt-get clean` | Prompt #5 |
| 6 | Lines 1076–1085 | `runPostUpdateCleanup` (`oldSnapRevisions` — 1st revision) | `pkexec snap remove <name> --revision=<rev>` | Prompt #6 |
| 7 | Lines 919–941 | `runPostUpdateCleanup` (`oldSnapRevisions` — loop for `skip(1)`) | `pkexec snap remove <name> --revision=<rev>` | **1 new prompt per extra Snap revision** |
| 8 | Lines 1087–1108 | `runPostUpdateCleanup` (`oldSystemLogs`) | `pkexec find /var/log -maxdepth 3 -type f ( -name *.gz -o -name *.old -o -regex .*\.[0-9]+$ ) -delete` | Separate prompt |
| 9 | Lines 1095–1130 | `runPostUpdateCleanup` (`systemCrashReports`) | `pkexec find /var/crash -maxdepth 1 -type f ( -name *.crash -o -name *.upload -o -name *.uploaded ) -delete` | Separate prompt |

*(Note: `LocalUpdateService.requestSystemRestart` at lines 1154–1165 invokes `systemctl reboot` directly without `pkexec`, relying on `systemd-logind` policy; `flatpak update` at lines 535–552 and `flatpak uninstall --unused` at lines 1072–1075 run without `pkexec`.)*

### Why `pkexec` Prompts Every Time
1. **Unconfigured generic action (`org.freedesktop.policykit.exec`):** Because Storium ships no `.policy` file, `pkexec` falls back to Polkit's default `org.freedesktop.policykit.exec` action, which is configured as `<allow_active>auth_admin</allow_active>` (never `auth_admin_keep`).
2. **Process-per-command isolation:** Each `pkexec` invocation is an independent process requesting authorization from `polkitd`. Once `pkexec` exits, nothing in the system retains the grant.
3. **Looping over items:** Removing $N$ old Snap revisions executes $N$ separate `pkexec snap remove` calls, causing $N$ consecutive password prompts in a single cleanup run.
4. **Auto Care & Automation:** `LocalAutoCareService` (`local_auto_care_service.dart:321`) and `LocalAutomationService` (`local_automation_service.dart:546`) also call `updateService.installUpdates(...)`, which would trigger interactive `pkexec` prompts if run with system updates.

---

## 2. Polkit Investigation: Can Polkit Alone Retain One Authorisation?

### Honest Assessment of Polkit Capabilities
Polkit (`polkitd`) supports two relevant active-session outcomes in `.policy` XML:
- `auth_admin`: Prompts for an administrator password **every time** the action is checked.
- `auth_admin_keep`: Grants a **temporary authorization** cached inside `polkitd` for a fixed, system-defined duration (typically 5 minutes on Ubuntu/Debian) before expiring.

However, relying on Polkit's `auth_admin_keep` alone **cannot** satisfy Storium's security and product requirements (`AUTH-03` through `AUTH-14`):

1. **Polkit does NOT share approval across different action IDs:**  
   Temporary authorization for `...apt.upgrade` does not authorize `...snap.refresh` or `...logs.prune`. To get one prompt via Polkit alone, Storium would have to collapse all privileged operations into a single coarse action (e.g., `exec`), which violates least privilege (`AUTH-07`) and prevents requiring fresh approval for higher-risk or out-of-scope operations (`AUTH-13`).
2. **No application-controlled timeout or hard cap:**  
   `auth_admin_keep` uses a hardcoded daemon timeout (~5 minutes). Storium cannot enforce user-configured inactivity timeouts (5, 15, 30, or 60 minutes) or a hard maximum session lifetime (`AUTH-10`).
3. **No reliable revocation on "Lock now", exit, or screen lock:**  
   While `polkitd` ties temporary authorizations to a `logind` session or subject PID, an unprivileged app cannot reliably revoke a `polkitd`-cached `auth_admin_keep` grant on manual "Lock now" (`AUTH-09`), on app exit/disconnect, or immediately when the desktop screen locks (`AUTH-10`).
4. **No plan/scope binding:**  
   Polkit evaluates `(action_id, subject)` — it has no knowledge of the user-reviewed `MaintenancePlan` (specific packages, revisions, or cleanup kinds). A compromised or buggy UI call could invoke the same action with different arguments without re-approval.

### Architectural Conclusion
**A restricted, root-owned system helper service with its own bounded in-memory session is required**, using **Polkit (`auth_admin`) as the native authentication gate** to open that session (or approve a batch).

```
Unprivileged Storium UI / CLI
  │  1. User reviews MaintenancePlan (packages, cleanup kinds, consequences)
  │  2. Calls D-Bus: OpenSession(mode, timeoutMinutes, planDigest)
  ▼
Root-owned D-Bus Helper (io.github.omkarkamat.storium.Maintenance)
  │  3. Verifies real caller UID, PID, start-time, logind session
  │  4. Calls org.freedesktop.PolicyKit1.Authority.CheckAuthorization
  │     (action: io.github.omkarkamat.storium.maintenance.session, auth_admin)
  ▼
Polkit + Native Desktop Auth Agent (1 native password prompt)
  │  5. Returns authorized = true
  ▼
Root-owned D-Bus Helper
  │  6. Mints in-memory MaintenanceSession (bound to caller + scope + timers)
  │  7. Executes typed operations with validated args (apt-get, snap, etc.)
  │  8. Streams redacted progress/logs back to UI; revokes on lock/exit/screen-lock
```

---

## 3. Typed Operations & Argument Validation

The helper **never** accepts shell strings, arbitrary command arrays, executable paths, or arbitrary filesystem paths. It exposes only fixed, typed operation IDs mapped internally to hardcoded absolute binary paths (`/usr/bin/apt-get`, `/usr/bin/snap`, etc.) with a sanitized environment (`PATH=/usr/sbin:/usr/bin:/sbin:/bin`, `DEBIAN_FRONTEND=noninteractive`, `LC_ALL=C.UTF-8`).

| Operation ID | Purpose | Typed Parameters | Validation Rules (Helper-Side, Fail-Closed) |
|---|---|---|---|
| `apt.refresh` | Refresh APT package lists | *(none)* | No arguments accepted. Runs `/usr/bin/apt-get update`. |
| `apt.upgrade` | Upgrade specific APT packages | `packages: List<String>` | Non-empty, max 500 items; each matches `^[a-zA-Z0-9][a-zA-Z0-9.+\-:]{0,127}$`, no leading `-`, no `..`. Runs `apt-get install -y --only-upgrade -- <packages>`. |
| `apt.autoremove` | Remove unused dependencies | *(none)* | No arguments accepted. Runs `apt-get autoremove --purge -y`. |
| `apt.clean` | Clear `/var/cache/apt/archives` | *(none)* | No arguments accepted. Runs `apt-get clean`. |
| `snap.refresh` | Update specific Snap packages | `snaps: List<String>` | Non-empty, max 200 items; each matches `^[a-z0-9][a-z0-9\-]{0,63}$`, no leading `-`. Runs `/usr/bin/snap refresh -- <snaps>`. |
| `snap.remove_revision` | Remove old disabled Snap revisions | `targets: List<{name: String, revision: String}>` | Non-empty, max 200 items; `name` matches Snap pattern, `revision` matches `^[0-9]{1,12}$`. Helper verifies via `snap list --all` that the target revision is `disabled` before removing. |
| `flatpak.update` | Update system-wide Flatpak apps/runtimes | `packages: List<String>` | Non-empty, max 200 items; each matches `^[a-zA-Z0-9][a-zA-Z0-9._\-]{0,254}$`, no leading `-`, no `..`. Runs `/usr/bin/flatpak update --system -y --noninteractive -- <packages>`. |
| `flatpak.uninstall_unused` | Remove unused system Flatpak runtimes | *(none)* | No arguments accepted. Runs `/usr/bin/flatpak uninstall --system --unused -y --noninteractive`. |
| `logs.prune_rotated` | Remove rotated logs in `/var/log` | *(none)* | No caller paths accepted. Helper enumerates `/var/log` safely in code (`O_NOFOLLOW`, `maxdepth <= 3`, regular files only, no symlinks) matching `*.gz`, `*.old`, `*.[0-9]+`. |
| `crash.prune_reports` | Remove crash dumps in `/var/crash` | *(none)* | No caller paths accepted. Helper enumerates `/var/crash` safely (`O_NOFOLLOW`, `maxdepth == 1`, regular files only) matching `*.crash`, `*.upload`, `*.uploaded`. |
| `system.reboot` | Request system restart (optional) | *(none)* | Separate high-impact confirmation; delegates to `org.freedesktop.login1.Manager.Reboot(false)` or `/usr/bin/systemctl reboot`. |

**Note on `logs.prune_rotated` & `crash.prune_reports`:** Replacing `pkexec find ... -delete` with in-helper directory traversal using `O_NOFOLLOW` / `lstat` eliminates `find` argument-parsing risks and symlink-following attacks.

---

## 4. Polkit Policy Design

Install `/usr/share/polkit-1/actions/io.github.omkarkamat.storium.policy` owned by `root:root` (`0644`):

| Action ID | Purpose | `allow_any` | `allow_inactive` | `allow_active` |
|---|---|---|---|---|
| `io.github.omkarkamat.storium.maintenance.session` | Open a bounded maintenance session or approved batch | `no` | `no` | `auth_admin` |
| `io.github.omkarkamat.storium.maintenance.per-op` | Fallback single-operation execution when session mode is off/unavailable | `no` | `no` | `auth_admin` |
| `io.github.omkarkamat.storium.maintenance.system-destructive` | Optional higher-risk operations (e.g., `apt.autoremove` if not in initial plan, or `system.reboot`) | `no` | `no` | `auth_admin` |

- **`allow_any = no` and `allow_inactive = no`:** Prevents remote SSH/inactive-seat sessions or background non-active sessions from authenticating.
- **`auth_admin` (not `auth_admin_keep`):** Ensures Polkit always prompts cleanly when a new Storium session/batch is requested, rather than silently reusing a stale `polkitd` cache after the user clicked "Lock now" in Storium.

---

## 5. Caller Identity, Session Scope, Lifetime & Revocation

### 5.1 Caller Identity Verification (Every Request)
The helper **never** trusts UID, PID, username, or "authenticated" flags passed in D-Bus method arguments. On `OpenSession` and on every subsequent `ExecuteOperation(session_id, ...)` / `LockSession(session_id)`:

1. Query `org.freedesktop.DBus` for the real peer of the D-Bus message `sender` (`:1.xxx`):
   - `GetConnectionUnixUser(sender)` → `caller_uid`
   - `GetConnectionUnixProcessID(sender)` → `caller_pid`
2. Read `/proc/<caller_pid>/stat` (field 22: `starttime`) to bind the grant to the exact process instance (defeating PID reuse).
3. Query `org.freedesktop.login1.Manager.GetSessionByPID(caller_pid)` to verify:
   - The caller belongs to an active, local graphical seat (`Active == true`, `State == "active"`, `LockedHint == false`).
4. Bind the minted `session_id` (128-bit CSPRNG hex token, held only in helper RAM, never written to disk) to `(sender_bus_name, caller_uid, caller_pid, proc_starttime, logind_session_id)`.
5. Reject any request where any bound attribute mismatches (`403 / AccessDenied`, fail-closed).

### 5.2 Session Scope & Plan Binding
- **Authentication modes (Settings):**
  - `per_session` *(recommended default)*: One Polkit prompt unlocks a bounded session for operations matching the approved scope.
  - `per_batch`: One Polkit prompt unlocks **only** the exact `MaintenancePlan` (exact set of operation IDs and validated target package/revision lists) reviewed by the user; session auto-closes when the batch completes.
  - `per_operation`: Every operation triggers a fresh `auth_admin` check (`...maintenance.per-op`).
- **Scope enforcement (`AUTH-13`):**
  - `OpenSession` records the approved `allowed_operations` set and target digest.
  - Adding new operation types not in the approved plan, or switching from updates to destructive cleanup not previously approved, is a **material scope change** and requires fresh user plan approval + fresh Polkit authorization.
- **Auto Care isolation:**
  - Background `LocalAutoCareService` / `systemd --user` timers **cannot** open, extend, or reuse an interactive admin session. If unattended security updates are enabled in Auto Care, they must either use unprivileged/native OS mechanisms (e.g. `unattended-upgrades`) or defer to interactive user review in Maintain.

### 5.3 Lifetime, Expiry & Revocation
- **Inactivity timeout:** Configurable in Settings: `5`, `15` *(default)*, `30`, or `60` minutes. Reset only on explicit user-initiated `ExecuteOperation` calls (never by background polling).
- **Hard maximum lifetime:** `60` minutes (or `120` minutes max if inactivity is set to `60` min) from `OpenSession`, regardless of activity.
- **Immediate revocation triggers (`AUTH-09`, `AUTH-10`):**
  1. **Manual "Lock now":** UI calls `LockSession(session_id)`; helper zeroizes and deletes the session immediately.
  2. **App exit / crash / D-Bus disconnect:** Helper subscribes to `org.freedesktop.DBus.NameOwnerChanged` for `sender_bus_name`. When `new_owner == ""`, the session is immediately revoked.
  3. **Screen lock:** Helper subscribes to `org.freedesktop.login1.Session` `Lock` signal / `PropertiesChanged` (`LockedHint == true`) for the bound `logind_session_id` (and `org.freedesktop.ScreenSaver` `ActiveChanged(true)` as a secondary signal). On lock, the session is immediately revoked.
- **In-flight operation safety:** If a session expires or is revoked while `apt-get` or `snap` is already executing, the helper **must not** `SIGKILL` the package manager mid-transaction (which could corrupt `dpkg` or Snap state). Instead, the helper blocks any *new* operations, lets the current atomic command finish cleanly, reports its outcome, and tears down the session.

---

## 6. Safe Fallbacks & Degradation (`AUTH-14`)

| Failure / Environment Condition | Helper / App Behaviour | User Experience |
|---|---|---|
| **User cancels Polkit prompt** | `CheckAuthorization` returns `is_authorized=false, is_challanged=true`. No session minted. | Plain-language message: *"Administrator permission was cancelled. No system changes were made."* App remains fully usable. |
| **Polkit authentication agent missing** (e.g. minimal WM / headless) | `CheckAuthorization` fails with `PolkitError.Failed` / no agent. Helper returns `AgentUnavailable`. | Clear notice explaining that no system authentication prompt is available; offers to skip privileged steps while keeping unprivileged updates (Flatpak user, developer toolchains) available. |
| **Helper not installed / D-Bus service unavailable** (e.g. Snap strict confinement, unpackaged dev build) | Client detects `ServiceUnknown` / missing system bus service. | Degrades safely: either falls back to per-operation `pkexec` (if `pkexec` is present on host) or disables system-wide APT/Snap actions with a clear explanation. |
| **Session expired or revoked mid-workflow** | Helper returns `SessionExpired` / `SessionRevoked`. | UI updates status from *"Admin session active"* to *"Admin session locked"* and prompts to unlock again if the user wants to continue. |
| **Package manager lock held** (`dpkg` / `snap` busy) | Helper surfaces structured `LockedPackageSystem` error without invalidating the session prematurely. | Plain-language *"Wait and Retry"* message preserving existing `UpdateErrorClassifier` guidance. |

---

## 7. Threat Model

| Threat | Attack Vector | Mitigation in V3 Design |
|---|---|---|
| **Spoofed callers** | A malicious local process sends a fake UID/PID or `"authenticated": true` flag over D-Bus, or calls `ExecuteOperation` directly. | Helper ignores all client-supplied identity fields; verifies `sender` via `dbus-daemon` (`GetConnectionUnixUser`, `GetConnectionUnixProcessID`), `/proc/<pid>/stat` `starttime`, and `logind` session on every call. |
| **Replay attacks** | An attacker captures a `session_id` and replays it from another process or after the session ends. | `session_id` is bound to the exact D-Bus unique `sender` name (`:1.xxx`) and `(UID, PID, starttime)`. Another process on the bus has a different `sender` and cannot use the token. |
| **Cross-user use** | User B on a multi-user system tries to use User A's active maintenance session. | D-Bus `sender` UID must match the session's `caller_uid`, and `logind` session must be active and unlocked for that user. |
| **Argument injection** | Crafted package names (e.g. `--option=...`, `; rm -rf /`, `../`) passed to `apt-get` or `snap`. | No shell is ever invoked (`execve`-style arg array). Strict regex allowlists, no leading `-`, no `..`, `--` end-of-options separator before package names, and `snap list --all` state verification before `snap remove`. |
| **Path & environment tricks** | Caller manipulates `PATH`, `LD_PRELOAD`, `APT_CONFIG`, `DEBIAN_FRONTEND`, or plants symlinks in `/var/log` or `/var/crash`. | Helper runs as a separate root service with a clean, hardcoded environment (`PATH=/usr/sbin:/usr/bin:/sbin:/bin`, no inherited `LD_*` or `APT_*` vars) and hardcoded `/usr/bin/*` paths. `/var/log` and `/var/crash` pruning uses `O_NOFOLLOW` / `lstat` and never follows symlinks. |
| **PID reuse** | Original Storium PID exits and a new process inherits the same PID before cleanup. | Helper watches `NameOwnerChanged` for immediate revocation on disconnect **and** checks `/proc/<pid>/stat` `starttime` against the value captured at `OpenSession`. |
| **Background Auto Care escalation** | Unattended `AutoCare` / `systemd --user` timer piggybacks on an open admin session. | `AutoCare` runs in a separate process (different `sender`, `PID`, `starttime`), so it is rejected by session binding and cannot silently acquire or extend admin sessions. |

---

## 8. What Stays Password-Free (`AUTH-11`)

The following workflows operate strictly within the user's own permissions and **never** invoke the privileged helper or Polkit:

1. **All storage scanning & analysis:**
   - `IsolateStorageScanner`, `StorageExplorerService`, `StorageTimelineService`, `SmartCleanupService`, `DuplicateService`, `PerceptualHasher`, and disk-space / mount inspection (`LinuxDiskSpaceProvider`, `LinuxExternalDriveService`).
2. **All file organisation & Recovery:**
   - `FileInboxService`, `InboxSwipeReviewService`, Bulk Rename, `SafeTrashService` (moving to XDG Trash, restoring, purging user-owned Recovery items), `SafeFileMover`, `ResumableBatchMoveRunner`, and `PlacesService`.
3. **All user-level maintenance & update checks:**
   - Read-only update discovery (`checkForUpdates` for APT `apt list`/`apt-cache`, `snap refresh --list`, `flatpak remote-ls --updates`, and `DeveloperToolchainService`).
   - User-scoped Flatpak updates and unused runtime cleanup (`flatpak --user update`, `flatpak --user uninstall --unused`).
   - Developer toolchain maintenance in user space (`npm`, `pip`, `cargo`, `flutter`, project hibernation/wake).
   - User-level `AutoCare` cleanup (user caches, thumbnails, user trash retention, File Inbox preparation) and `systemd --user` scheduling.

---

**Next Step:** Please review and approve this design (`docs/V3_AUTH_DESIGN.md`) before any Phase 2 helper, Polkit policy, or Dart D-Bus client code is written.
