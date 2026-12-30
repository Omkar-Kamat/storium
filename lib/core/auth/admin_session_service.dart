import 'dart:async';

import 'package:storage_keeper/core/auth/admin_session_models.dart';
import 'package:storage_keeper/core/auth/privileged_maintenance_adapter.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/updates/data/update_command_runner.dart';

/// Pure-Dart service managing bounded Linux administrator sessions.
abstract interface class AdminSessionService {
  /// Current snapshot of the administrator session state.
  AdminSessionStatus get currentStatus;

  /// Broadcast stream of administrator session status changes.
  Stream<AdminSessionStatus> get statusStream;

  /// Loads persisted administrator authentication preferences.
  Future<AdminSessionPreferences> loadPreferences();

  /// Persists updated administrator authentication preferences.
  Future<void> savePreferences(AdminSessionPreferences preferences);

  /// Unlocks (or reuses, if in-scope) an administrator session for [plan].
  ///
  /// Background automation (such as Auto Care) must pass
  /// [isBackgroundAutomation] = `true` and is always rejected without
  /// acquiring, reusing, or extending a session.
  Future<AdminSessionStatus> unlockForPlan(
    MaintenancePlan plan, {
    bool isBackgroundAutomation = false,
  });

  /// Executes a single [request] belonging to [plan].
  Future<PrivilegedExecutionResult> executePlanStep({
    required MaintenancePlan plan,
    required PrivilegedOperationRequest request,
    void Function(String line)? onLogLine,
    bool unlockIfNeeded = true,
    bool isBackgroundAutomation = false,
  });

  /// Immediately locks and revokes any active administrator session.
  Future<void> lockNow();

  /// Releases resources and revokes any active session.
  Future<void> dispose();
}

/// Default [AdminSessionService] backed by [PrivilegedMaintenanceAdapter]
/// with safe per-operation `pkexec` fallback.
class DefaultAdminSessionService implements AdminSessionService {
  /// Creates a [DefaultAdminSessionService].
  DefaultAdminSessionService({
    required this._settingsService,
    PrivilegedMaintenanceAdapter? adapter,
    UpdateCommandRunner commandRunner = const ProcessUpdateCommandRunner(),
    DateTime Function()? clock,
  })  : _adapter = adapter ?? DbusPrivilegedMaintenanceAdapter(),
        _fallbackAdapter = PkexecFallbackAdapter(commandRunner: commandRunner),
        _clock = clock ?? DateTime.now {
    _revokedSub = _adapter.sessionRevokedEvents.listen((event) {
      if (_activeSessionId != null && event.sessionId == _activeSessionId) {
        _clearLocalSession(
          state: AdminSessionState.revoked,
          message: event.reason == 'screen_locked'
              ? 'Admin session locked automatically when the screen locked.'
              : 'Admin session locked.',
        );
      }
    });
  }

  /// Settings key for [AdminAuthMode].
  static const String authModeKey = 'admin_auth_mode';

  /// Settings key for inactivity timeout in minutes.
  static const String inactivityTimeoutKey = 'admin_inactivity_timeout_minutes';

  /// Settings key for screen-lock revocation toggle.
  static const String lockOnScreenLockKey = 'admin_lock_on_screen_lock';

  final SettingsService _settingsService;
  final PrivilegedMaintenanceAdapter _adapter;
  final PkexecFallbackAdapter _fallbackAdapter;
  final DateTime Function() _clock;
  final StreamController<AdminSessionStatus> _statusController =
      StreamController<AdminSessionStatus>.broadcast();

  StreamSubscription<({String sessionId, String reason})>? _revokedSub;
  String? _activeSessionId;
  AdminSessionStatus _status = const AdminSessionStatus(
    state: AdminSessionState.locked,
  );
  bool _disposed = false;

  @override
  AdminSessionStatus get currentStatus => _status;

  @override
  Stream<AdminSessionStatus> get statusStream => _statusController.stream;

  @override
  Future<AdminSessionPreferences> loadPreferences() async {
    final modeRaw = await _settingsService.getString(authModeKey);
    final timeoutRaw = await _settingsService.getInt(inactivityTimeoutKey);
    final lockScreen =
        await _settingsService.getBool(lockOnScreenLockKey) ?? true;

    final timeout =
        AdminSessionPreferences.allowedTimeoutMinutes.contains(timeoutRaw)
            ? timeoutRaw!
            : 15;
    return AdminSessionPreferences(
      mode: AdminAuthMode.fromWireName(modeRaw),
      inactivityTimeoutMinutes: timeout,
      lockOnScreenLock: lockScreen,
    );
  }

  @override
  Future<void> savePreferences(AdminSessionPreferences preferences) async {
    final timeout = AdminSessionPreferences.allowedTimeoutMinutes
            .contains(preferences.inactivityTimeoutMinutes)
        ? preferences.inactivityTimeoutMinutes
        : 15;
    await _settingsService.setString(authModeKey, preferences.mode.wireName);
    await _settingsService.setInt(inactivityTimeoutKey, timeout);
    await _settingsService.setBool(
      lockOnScreenLockKey,
      value: preferences.lockOnScreenLock,
    );
  }

  @override
  Future<AdminSessionStatus> unlockForPlan(
    MaintenancePlan plan, {
    bool isBackgroundAutomation = false,
  }) async {
    if (isBackgroundAutomation) {
      return AdminSessionStatus(
        state: AdminSessionState.locked,
        mode: _status.mode,
        inactivityTimeoutMinutes: _status.inactivityTimeoutMinutes,
        message:
            'Background Auto Care cannot open or extend an administrator session.',
      );
    }
    final prefs = await loadPreferences();
    final nowUtc = _clock().toUtc();

    if (_canReuseCurrentSession(plan, prefs, nowUtc)) {
      return _status;
    }

    if (_activeSessionId != null) {
      await _adapter.lockSession(_activeSessionId!);
      _activeSessionId = null;
    }

    _emitStatus(
      AdminSessionStatus(
        state: AdminSessionState.unlocking,
        mode: prefs.mode,
        inactivityTimeoutMinutes: prefs.inactivityTimeoutMinutes,
        message: 'Waiting for administrator authentication…',
      ),
    );

    final helperAvailable = await _adapter.isHelperAvailable();
    if (!helperAvailable) {
      final fallbackStatus = AdminSessionStatus(
        state: AdminSessionState.unavailable,
        mode: prefs.mode,
        inactivityTimeoutMinutes: prefs.inactivityTimeoutMinutes,
        isUsingFallback: true,
        message:
            'System maintenance helper is not installed; using per-operation authentication.',
      );
      _emitStatus(fallbackStatus);
      return fallbackStatus;
    }

    try {
      final opened = await _adapter.openSession(
        mode: prefs.mode,
        inactivityTimeoutMinutes: prefs.inactivityTimeoutMinutes,
        allowedOperations: plan.operationIds.toList(growable: false),
        planDigest: plan.planDigest,
        lockOnScreenLock: prefs.lockOnScreenLock,
      );
      _activeSessionId = opened.sessionId;
      final activeStatus = AdminSessionStatus(
        state: AdminSessionState.active,
        mode: prefs.mode,
        expiresAt: opened.expiresAt,
        inactivityTimeoutMinutes: prefs.inactivityTimeoutMinutes,
        approvedOperations: plan.operationIds,
        planDigest: plan.planDigest,
        message: 'Admin session active',
      );
      _emitStatus(activeStatus);
      return activeStatus;
    } on PrivilegedMaintenanceException catch (exc) {
      final nextState = switch (exc.failureKind) {
        AdminAuthFailureKind.helperUnavailable ||
        AdminAuthFailureKind.agentUnavailable =>
          AdminSessionState.unavailable,
        _ => AdminSessionState.locked,
      };
      final errStatus = AdminSessionStatus(
        state: nextState,
        mode: prefs.mode,
        inactivityTimeoutMinutes: prefs.inactivityTimeoutMinutes,
        isUsingFallback: exc.failureKind == AdminAuthFailureKind.helperUnavailable,
        message: exc.message,
      );
      _emitStatus(errStatus);
      return errStatus;
    }
  }

  @override
  Future<PrivilegedExecutionResult> executePlanStep({
    required MaintenancePlan plan,
    required PrivilegedOperationRequest request,
    void Function(String line)? onLogLine,
    bool unlockIfNeeded = true,
    bool isBackgroundAutomation = false,
  }) async {
    if (isBackgroundAutomation) {
      return const PrivilegedExecutionResult(
        exitCode: 126,
        failureKind: AdminAuthFailureKind.accessDenied,
        errorMessage:
            'Background Auto Care cannot acquire, reuse, or extend an administrator session.',
      );
    }
    final prefs = await loadPreferences();
    final nowUtc = _clock().toUtc();

    if (!_canReuseCurrentSession(plan, prefs, nowUtc)) {
      if (!unlockIfNeeded) {
        return const PrivilegedExecutionResult(
          exitCode: 126,
          failureKind: AdminAuthFailureKind.sessionExpired,
          errorMessage: 'Administrator session is locked or expired.',
        );
      }
      final unlocked = await unlockForPlan(plan);
      if (unlocked.isUsingFallback) {
        return _executeViaFallback(request, onLogLine: onLogLine);
      }
      if (unlocked.state != AdminSessionState.active ||
          _activeSessionId == null) {
        return PrivilegedExecutionResult(
          exitCode: 126,
          failureKind: unlocked.state == AdminSessionState.unavailable
              ? AdminAuthFailureKind.agentUnavailable
              : AdminAuthFailureKind.cancelled,
          errorMessage: unlocked.message ??
              'Administrator authentication was cancelled. No system changes were made.',
        );
      }
    }

    final sessionId = _activeSessionId!;
    try {
      final result = await _adapter.executeOperation(
        sessionId: sessionId,
        request: request,
        onLogLine: onLogLine,
      );
      if (prefs.mode == AdminAuthMode.perOperation) {
        _activeSessionId = null;
        _emitStatus(
          AdminSessionStatus(
            state: AdminSessionState.locked,
            mode: prefs.mode,
            inactivityTimeoutMinutes: prefs.inactivityTimeoutMinutes,
          ),
        );
      } else {
        _emitStatus(
          AdminSessionStatus(
            state: AdminSessionState.active,
            mode: _status.mode,
            expiresAt: _clock()
                .toUtc()
                .add(Duration(minutes: prefs.inactivityTimeoutMinutes)),
            inactivityTimeoutMinutes: prefs.inactivityTimeoutMinutes,
            approvedOperations: _status.approvedOperations,
            planDigest: _status.planDigest,
            message: 'Admin session active',
          ),
        );
      }
      return result;
    } on PrivilegedMaintenanceException catch (exc) {
      if (exc.failureKind == AdminAuthFailureKind.helperUnavailable) {
        _clearLocalSession(
          state: AdminSessionState.unavailable,
          message: exc.message,
          isUsingFallback: true,
        );
        return _executeViaFallback(request, onLogLine: onLogLine);
      }
      if (exc.failureKind == AdminAuthFailureKind.sessionExpired) {
        _clearLocalSession(
          state: AdminSessionState.expired,
          message: exc.message,
        );
      } else if (exc.failureKind == AdminAuthFailureKind.sessionRevoked) {
        _clearLocalSession(
          state: AdminSessionState.revoked,
          message: exc.message,
        );
      }
      return PrivilegedExecutionResult(
        exitCode: 1,
        failureKind: exc.failureKind,
        errorMessage: exc.message,
      );
    }
  }

  Future<PrivilegedExecutionResult> _executeViaFallback(
    PrivilegedOperationRequest request, {
    void Function(String line)? onLogLine,
  }) async {
    try {
      return await _fallbackAdapter.execute(request, onLogLine: onLogLine);
    } on FormatException catch (error) {
      return PrivilegedExecutionResult(
        exitCode: 1,
        failureKind: AdminAuthFailureKind.invalidArguments,
        errorMessage: error.message,
        usedFallback: true,
      );
    }
  }

  bool _canReuseCurrentSession(
    MaintenancePlan plan,
    AdminSessionPreferences prefs,
    DateTime nowUtc,
  ) {
    if (_activeSessionId == null || !_status.isActiveAt(nowUtc)) {
      return false;
    }
    if (prefs.mode == AdminAuthMode.perOperation) {
      return false;
    }
    if (prefs.mode == AdminAuthMode.perBatch &&
        _status.planDigest != plan.planDigest) {
      return false;
    }
    return _status.approvedOperations.containsAll(plan.operationIds);
  }

  @override
  Future<void> lockNow() async {
    final sid = _activeSessionId;
    if (sid != null) {
      await _adapter.lockSession(sid);
    }
    _clearLocalSession(
      state: AdminSessionState.revoked,
      message: 'Admin session locked.',
    );
  }

  void _clearLocalSession({
    required AdminSessionState state,
    String? message,
    bool isUsingFallback = false,
  }) {
    _activeSessionId = null;
    _emitStatus(
      AdminSessionStatus(
        state: state,
        mode: _status.mode,
        inactivityTimeoutMinutes: _status.inactivityTimeoutMinutes,
        message: message,
        isUsingFallback: isUsingFallback,
      ),
    );
  }

  void _emitStatus(AdminSessionStatus next) {
    _status = next;
    if (!_disposed && !_statusController.isClosed) {
      _statusController.add(next);
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    await lockNow();
    await _revokedSub?.cancel();
    await _adapter.dispose();
    await _statusController.close();
  }
}
