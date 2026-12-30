import 'dart:convert';

/// Authentication reuse mode for privileged system maintenance.
enum AdminAuthMode {
  /// One Polkit prompt unlocks a bounded session for in-scope operations.
  perSession('per_session', 'Once per session (Recommended)'),

  /// One Polkit prompt unlocks only the currently reviewed maintenance plan.
  perBatch('per_batch', 'Once per approved batch'),

  /// Every privileged operation requires a fresh Polkit prompt.
  perOperation('per_operation', 'Every operation');

  const AdminAuthMode(this.wireName, this.label);

  /// Wire identifier used by D-Bus helper and settings storage.
  final String wireName;

  /// Plain-language label for Settings UI.
  final String label;

  /// Parses a persisted or wire [AdminAuthMode], defaulting to [perSession].
  static AdminAuthMode fromWireName(String? value) {
    for (final mode in values) {
      if (mode.wireName == value) {
        return mode;
      }
    }
    return AdminAuthMode.perSession;
  }
}

/// Current lifecycle state of the administrator maintenance session.
enum AdminSessionState {
  /// No active administrator session.
  locked,

  /// Waiting for native Polkit authentication.
  unlocking,

  /// An active, bounded administrator session is unlocked.
  active,

  /// The previous session expired due to inactivity or max lifetime.
  expired,

  /// The previous session was revoked (manual lock, exit, or screen lock).
  revoked,

  /// System helper and/or authentication agent is unavailable.
  unavailable,
}

/// Structured failure classification for privileged maintenance operations.
enum AdminAuthFailureKind {
  /// Operation succeeded.
  none,

  /// User cancelled or dismissed the Polkit prompt.
  cancelled,

  /// No Polkit authentication agent is available on the desktop session.
  agentUnavailable,

  /// The D-Bus maintenance helper is not installed or unreachable.
  helperUnavailable,

  /// Caller identity or authorization was denied.
  accessDenied,

  /// Session expired before or during request.
  sessionExpired,

  /// Session was revoked (manual lock, screen lock, or disconnect).
  sessionRevoked,

  /// Requested operation is outside the approved session/plan scope.
  scopeExceeded,

  /// Invalid or unsafe arguments were rejected.
  invalidArguments,

  /// Underlying package manager lock is held by another process.
  lockedPackageSystem,

  /// Network or repository download was interrupted.
  interruptedDownload,

  /// Command executed but exited with a non-zero status.
  commandFailed,
}

/// Typed operation identifiers accepted by the restricted maintenance helper.
enum PrivilegedOperationId {
  /// `apt-get update`
  aptRefresh('apt.refresh'),

  /// `apt-get install -y --only-upgrade -- <packages>`
  aptUpgrade('apt.upgrade'),

  /// `apt-get autoremove --purge -y`
  aptAutoremove('apt.autoremove'),

  /// `apt-get clean`
  aptClean('apt.clean'),

  /// `apt-get remove -y -- <packages>`
  aptRemove('apt.remove'),

  /// `snap refresh -- <snaps>`
  snapRefresh('snap.refresh'),

  /// `snap remove -- <snaps>`
  snapRemove('snap.remove'),

  /// `snap remove <name> --revision=<rev>` (disabled revisions only)
  snapRemoveRevision('snap.remove_revision'),

  /// `flatpak update --system -y --noninteractive -- <packages>`
  flatpakUpdate('flatpak.update'),

  /// `flatpak uninstall --system -y --noninteractive -- <packages>`
  flatpakUninstall('flatpak.uninstall'),

  /// `flatpak uninstall --system --unused -y --noninteractive`
  flatpakUninstallUnused('flatpak.uninstall_unused'),

  /// Safe pruning of rotated logs under `/var/log`
  logsPruneRotated('logs.prune_rotated'),

  /// Safe pruning of crash reports under `/var/crash`
  crashPruneReports('crash.prune_reports'),

  /// System restart request.
  systemReboot('system.reboot');

  const PrivilegedOperationId(this.wireId);

  /// Exact operation identifier expected by the root maintenance helper.
  final String wireId;
}

/// Single typed privileged operation request.
class PrivilegedOperationRequest {
  /// Creates a [PrivilegedOperationRequest].
  const PrivilegedOperationRequest({
    required this.operationId,
    required this.label,
    this.payload = const <String, Object?>{},
  });

  /// Typed operation identifier.
  final PrivilegedOperationId operationId;

  /// Human-readable description for logs and UI progress.
  final String label;

  /// Structured JSON-serialisable parameters validated by the helper.
  final Map<String, Object?> payload;

  /// Canonical JSON string for D-Bus transport.
  String toPayloadJson() => jsonEncode(payload);
}

/// User-reviewed maintenance plan binding operations to a scope digest.
class MaintenancePlan {
  /// Creates a [MaintenancePlan].
  MaintenancePlan({
    required List<PrivilegedOperationRequest> requests,
    required this.summary,
  })  : requests = List<PrivilegedOperationRequest>.unmodifiable(requests),
        operationIds = Set<PrivilegedOperationId>.unmodifiable(
          requests.map((r) => r.operationId),
        ),
        planDigest = _computeDigest(requests);

  /// Ordered requests in this approved plan.
  final List<PrivilegedOperationRequest> requests;

  /// Plain-language summary of what the user approved.
  final String summary;

  /// Distinct typed operation IDs included in this plan.
  final Set<PrivilegedOperationId> operationIds;

  /// Deterministic FNV-1a 64-bit hex digest of the plan's operations & payloads.
  final String planDigest;

  static String _computeDigest(List<PrivilegedOperationRequest> requests) {
    var hash = 0xcbf29ce484222325;
    const prime = 0x100000001b3;
    for (final req in requests) {
      final canonical = '${req.operationId.wireId}:${req.toPayloadJson()}\n';
      for (final byte in utf8.encode(canonical)) {
        hash ^= byte;
        hash = (hash * prime) & 0xFFFFFFFFFFFFFFFF;
      }
    }
    return hash.toRadixString(16).padLeft(16, '0');
  }
}

/// User preferences for administrator session behaviour.
class AdminSessionPreferences {
  /// Creates [AdminSessionPreferences].
  const AdminSessionPreferences({
    this.mode = AdminAuthMode.perSession,
    this.inactivityTimeoutMinutes = 15,
    this.lockOnScreenLock = true,
  });

  /// Valid inactivity timeout choices in minutes.
  static const List<int> allowedTimeoutMinutes = <int>[5, 15, 30, 60];

  /// Selected authentication reuse mode.
  final AdminAuthMode mode;

  /// Inactivity timeout in minutes (`5`, `15`, `30`, or `60`).
  final int inactivityTimeoutMinutes;

  /// Whether locking the desktop screen immediately revokes the session.
  final bool lockOnScreenLock;

  /// Returns a copy with updated fields.
  AdminSessionPreferences copyWith({
    AdminAuthMode? mode,
    int? inactivityTimeoutMinutes,
    bool? lockOnScreenLock,
  }) {
    return AdminSessionPreferences(
      mode: mode ?? this.mode,
      inactivityTimeoutMinutes:
          inactivityTimeoutMinutes ?? this.inactivityTimeoutMinutes,
      lockOnScreenLock: lockOnScreenLock ?? this.lockOnScreenLock,
    );
  }
}

/// Snapshot of the current administrator session status for UI and services.
class AdminSessionStatus {
  /// Creates an [AdminSessionStatus].
  const AdminSessionStatus({
    required this.state,
    this.mode = AdminAuthMode.perSession,
    this.expiresAt,
    this.inactivityTimeoutMinutes = 15,
    this.approvedOperations = const <PrivilegedOperationId>{},
    this.planDigest,
    this.message,
    this.isUsingFallback = false,
  });

  /// Current session state.
  final AdminSessionState state;

  /// Active authentication mode.
  final AdminAuthMode mode;

  /// UTC timestamp when the current session expires, if active.
  final DateTime? expiresAt;

  /// Configured inactivity timeout in minutes.
  final int inactivityTimeoutMinutes;

  /// Operations permitted under the current session.
  final Set<PrivilegedOperationId> approvedOperations;

  /// Plan digest bound to the current session, if any.
  final String? planDigest;

  /// Optional plain-language status or notice message.
  final String? message;

  /// Whether the service is currently using per-operation `pkexec` fallback.
  final bool isUsingFallback;

  /// Returns `true` if a bounded session is currently active and unexpired.
  bool isActiveAt(DateTime nowUtc) {
    if (state != AdminSessionState.active || expiresAt == null) {
      return false;
    }
    return nowUtc.isBefore(expiresAt!);
  }
}

/// Result of executing a single privileged operation.
class PrivilegedExecutionResult {
  /// Creates a [PrivilegedExecutionResult].
  const PrivilegedExecutionResult({
    required this.exitCode,
    this.stdout = '',
    this.stderr = '',
    this.failureKind = AdminAuthFailureKind.none,
    this.errorMessage,
    this.usedFallback = false,
  });

  /// Process exit code (`0` on success).
  final int exitCode;

  /// Standard output text.
  final String stdout;

  /// Standard error text.
  final String stderr;

  /// Structured failure category.
  final AdminAuthFailureKind failureKind;

  /// Plain-language error message when [exitCode] != 0.
  final String? errorMessage;

  /// Whether per-operation `pkexec` fallback was used.
  final bool usedFallback;

  /// Whether the operation succeeded.
  bool get isSuccess =>
      exitCode == 0 && failureKind == AdminAuthFailureKind.none;
}
