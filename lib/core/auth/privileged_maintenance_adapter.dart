import 'dart:async';

import 'package:storage_keeper/core/auth/admin_session_models.dart';
import 'package:storage_keeper/core/auth/dbus_system_client.dart';
import 'package:storage_keeper/features/updates/data/update_command_runner.dart';
import 'package:storage_keeper/features/updates/data/update_command_validator.dart';
import 'package:storage_keeper/features/updates/data/update_error_classifier.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';

/// Typed exception thrown by [PrivilegedMaintenanceAdapter] implementations.
class PrivilegedMaintenanceException implements Exception {
  /// Creates a [PrivilegedMaintenanceException].
  const PrivilegedMaintenanceException({
    required this.failureKind,
    required this.message,
  });

  /// Structured failure category.
  final AdminAuthFailureKind failureKind;

  /// Plain-language error message.
  final String message;

  @override
  String toString() => 'PrivilegedMaintenanceException($failureKind: $message)';
}

/// Abstract adapter for executing restricted privileged maintenance actions.
abstract interface class PrivilegedMaintenanceAdapter {
  /// Returns `true` if the restricted system helper is reachable.
  Future<bool> isHelperAvailable();

  /// Broadcast stream of `(sessionId, reason)` revocation events from the helper.
  Stream<({String sessionId, String reason})> get sessionRevokedEvents;

  /// Opens a bounded administrator session via native Polkit authorization.
  Future<({String sessionId, DateTime expiresAt})> openSession({
    required AdminAuthMode mode,
    required int inactivityTimeoutMinutes,
    required List<PrivilegedOperationId> allowedOperations,
    required String planDigest,
    required bool lockOnScreenLock,
  });

  /// Executes a single typed operation within an active [sessionId].
  Future<PrivilegedExecutionResult> executeOperation({
    required String sessionId,
    required PrivilegedOperationRequest request,
    void Function(String line)? onLogLine,
  });

  /// Revokes [sessionId] immediately.
  Future<bool> lockSession(String sessionId);

  /// Releases underlying transport resources.
  Future<void> dispose();
}

/// D-Bus client adapter talking to `io.github.omkarkamat.storium.Maintenance`.
class DbusPrivilegedMaintenanceAdapter implements PrivilegedMaintenanceAdapter {
  /// Creates a [DbusPrivilegedMaintenanceAdapter].
  DbusPrivilegedMaintenanceAdapter({
    DbusSystemClient? client,
  }) : _client = client ?? DbusSystemClient() {
    _signalSub = _client.signals.listen((msg) {
      if (msg.interfaceName == interfaceName &&
          msg.member == 'SessionRevoked' &&
          msg.body.length >= 2) {
        final sid = msg.body[0] as String? ?? '';
        final reason = msg.body[1] as String? ?? 'revoked';
        if (sid.isNotEmpty && !_revokedController.isClosed) {
          _revokedController.add((sessionId: sid, reason: reason));
        }
      }
    });
  }

  /// System bus destination name.
  static const String busName = 'io.github.omkarkamat.storium.Maintenance';

  /// D-Bus object path.
  static const String objectPath = '/io/github/omkarkamat/storium/Maintenance';

  /// D-Bus interface name.
  static const String interfaceName =
      'io.github.omkarkamat.storium.Maintenance';

  final DbusSystemClient _client;
  final StreamController<({String sessionId, String reason})>
      _revokedController =
      StreamController<({String sessionId, String reason})>.broadcast();
  StreamSubscription<DbusMessage>? _signalSub;

  @override
  Stream<({String sessionId, String reason})> get sessionRevokedEvents =>
      _revokedController.stream;

  @override
  Future<bool> isHelperAvailable() async {
    try {
      await _client.callMethod(
        destination: busName,
        path: objectPath,
        interfaceName: 'org.freedesktop.DBus.Introspectable',
        member: 'Introspect',
        timeout: const Duration(seconds: 3),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<({String sessionId, DateTime expiresAt})> openSession({
    required AdminAuthMode mode,
    required int inactivityTimeoutMinutes,
    required List<PrivilegedOperationId> allowedOperations,
    required String planDigest,
    required bool lockOnScreenLock,
  }) async {
    try {
      final reply = await _client.callMethod(
        destination: busName,
        path: objectPath,
        interfaceName: interfaceName,
        member: 'OpenSession',
        args: <DbusArg>[
          DbusString(mode.wireName),
          DbusUint32(inactivityTimeoutMinutes),
          DbusStringArray(
            allowedOperations.map((op) => op.wireId).toList(growable: false),
          ),
          DbusString(planDigest),
          DbusBoolean(lockOnScreenLock),
        ],
        timeout: const Duration(minutes: 2),
      );
      final sid = reply.body.isNotEmpty ? reply.body[0] as String? ?? '' : '';
      final expMs = reply.body.length > 1 ? reply.body[1] as int? ?? 0 : 0;
      if (sid.isEmpty) {
        throw const PrivilegedMaintenanceException(
          failureKind: AdminAuthFailureKind.helperUnavailable,
          message: 'Helper returned an empty session identifier.',
        );
      }
      return (
        sessionId: sid,
        expiresAt: DateTime.fromMillisecondsSinceEpoch(expMs, isUtc: true),
      );
    } on DbusRemoteException catch (exc) {
      throw _mapDbusException(exc);
    } on PrivilegedMaintenanceException {
      rethrow;
    } catch (exc) {
      throw PrivilegedMaintenanceException(
        failureKind: AdminAuthFailureKind.helperUnavailable,
        message: 'Unable to reach maintenance helper: $exc',
      );
    }
  }

  @override
  Future<PrivilegedExecutionResult> executeOperation({
    required String sessionId,
    required PrivilegedOperationRequest request,
    void Function(String line)? onLogLine,
  }) async {
    try {
      final reply = await _client.callMethod(
        destination: busName,
        path: objectPath,
        interfaceName: interfaceName,
        member: 'ExecuteOperation',
        args: <DbusArg>[
          DbusString(sessionId),
          DbusString(request.operationId.wireId),
          DbusString(request.toPayloadJson()),
        ],
        timeout: const Duration(minutes: 15),
      );
      final exitCode = reply.body.isNotEmpty ? reply.body[0] as int? ?? 1 : 1;
      final stdoutText =
          reply.body.length > 1 ? reply.body[1] as String? ?? '' : '';
      final stderrText =
          reply.body.length > 2 ? reply.body[2] as String? ?? '' : '';

      if (onLogLine != null) {
        for (final line in stdoutText.split('\n')) {
          if (line.trim().isNotEmpty) {
            onLogLine(line);
          }
        }
        for (final line in stderrText.split('\n')) {
          if (line.trim().isNotEmpty) {
            onLogLine(line);
          }
        }
      }

      if (exitCode == 0) {
        return PrivilegedExecutionResult(
          exitCode: 0,
          stdout: stdoutText,
          stderr: stderrText,
        );
      }

      final classified = UpdateErrorClassifier.classify(
        CommandOutput(
          exitCode: exitCode,
          stdout: stdoutText,
          stderr: stderrText,
        ),
      );
      return PrivilegedExecutionResult(
        exitCode: exitCode,
        stdout: stdoutText,
        stderr: stderrText,
        failureKind: switch (classified.kind) {
          UpdateFailureKind.lockedPackageSystem =>
            AdminAuthFailureKind.lockedPackageSystem,
          UpdateFailureKind.interruptedDownload =>
            AdminAuthFailureKind.interruptedDownload,
          _ => AdminAuthFailureKind.commandFailed,
        },
        errorMessage: classified.message,
      );
    } on DbusRemoteException catch (exc) {
      throw _mapDbusException(exc);
    }
  }

  @override
  Future<bool> lockSession(String sessionId) async {
    try {
      final reply = await _client.callMethod(
        destination: busName,
        path: objectPath,
        interfaceName: interfaceName,
        member: 'LockSession',
        args: <DbusArg>[DbusString(sessionId)],
        timeout: const Duration(seconds: 5),
      );
      return reply.body.isNotEmpty && (reply.body[0] as bool? ?? false);
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> dispose() async {
    await _signalSub?.cancel();
    await _revokedController.close();
    await _client.close();
  }

  PrivilegedMaintenanceException _mapDbusException(DbusRemoteException exc) {
    final name = exc.errorName;
    if (name.endsWith('AuthenticationCancelled')) {
      return const PrivilegedMaintenanceException(
        failureKind: AdminAuthFailureKind.cancelled,
        message:
            'Administrator authentication was cancelled. No system changes were made.',
      );
    }
    if (name.endsWith('AgentUnavailable')) {
      return const PrivilegedMaintenanceException(
        failureKind: AdminAuthFailureKind.agentUnavailable,
        message:
            'No system authentication prompt is available in this desktop session.',
      );
    }
    if (name.endsWith('SessionExpired')) {
      return const PrivilegedMaintenanceException(
        failureKind: AdminAuthFailureKind.sessionExpired,
        message: 'Your administrator session has expired. Unlock again to continue.',
      );
    }
    if (name.endsWith('SessionRevoked')) {
      return const PrivilegedMaintenanceException(
        failureKind: AdminAuthFailureKind.sessionRevoked,
        message: 'Your administrator session was locked.',
      );
    }
    if (name.endsWith('ScopeExceeded')) {
      return PrivilegedMaintenanceException(
        failureKind: AdminAuthFailureKind.scopeExceeded,
        message: exc.message,
      );
    }
    if (name.endsWith('InvalidArguments')) {
      return PrivilegedMaintenanceException(
        failureKind: AdminAuthFailureKind.invalidArguments,
        message: exc.message,
      );
    }
    if (name.endsWith('AccessDenied')) {
      return PrivilegedMaintenanceException(
        failureKind: AdminAuthFailureKind.accessDenied,
        message: exc.message,
      );
    }
    if (name.endsWith('ServiceUnknown') ||
        name.endsWith('NameHasNoOwner') ||
        name.endsWith('Disconnected')) {
      return PrivilegedMaintenanceException(
        failureKind: AdminAuthFailureKind.helperUnavailable,
        message: exc.message,
      );
    }
    return PrivilegedMaintenanceException(
      failureKind: AdminAuthFailureKind.commandFailed,
      message: exc.message,
    );
  }
}

/// Safe per-operation `pkexec` fallback when the D-Bus helper is not installed.
class PkexecFallbackAdapter {
  /// Creates a [PkexecFallbackAdapter].
  const PkexecFallbackAdapter({
    required this._commandRunner,
  });

  final UpdateCommandRunner _commandRunner;

  /// Executes a single validated [request] via `pkexec` (or `systemctl`).
  Future<PrivilegedExecutionResult> execute(
    PrivilegedOperationRequest request, {
    void Function(String line)? onLogLine,
  }) async {
    final (executable, args, usedPkexec) = _buildCommand(request);
    final out = await _commandRunner.runStreaming(
      executable,
      args,
      onLine: (line) => onLogLine?.call(line),
    );
    if (out.executableMissing) {
      return const PrivilegedExecutionResult(
        exitCode: 127,
        failureKind: AdminAuthFailureKind.agentUnavailable,
        errorMessage:
            'Administrator authentication tool (pkexec) is not installed.',
        usedFallback: true,
      );
    }
    if (out.exitCode == 0) {
      return PrivilegedExecutionResult(
        exitCode: 0,
        stdout: out.stdout,
        stderr: out.stderr,
        usedFallback: true,
      );
    }
    final classified = UpdateErrorClassifier.classify(
      out,
      usedPkexec: usedPkexec,
    );
    final failureKind = switch (classified.kind) {
      UpdateFailureKind.authenticationCancelled =>
        AdminAuthFailureKind.cancelled,
      UpdateFailureKind.lockedPackageSystem =>
        AdminAuthFailureKind.lockedPackageSystem,
      UpdateFailureKind.interruptedDownload =>
        AdminAuthFailureKind.interruptedDownload,
      _ => AdminAuthFailureKind.commandFailed,
    };
    return PrivilegedExecutionResult(
      exitCode: out.exitCode,
      stdout: out.stdout,
      stderr: out.stderr,
      failureKind: failureKind,
      errorMessage: classified.message,
      usedFallback: true,
    );
  }

  (String, List<String>, bool) _buildCommand(
    PrivilegedOperationRequest request,
  ) {
    switch (request.operationId) {
      case PrivilegedOperationId.aptRefresh:
        return (
          'pkexec',
          const <String>[
            'env',
            'DEBIAN_FRONTEND=noninteractive',
            'apt-get',
            'update',
          ],
          true,
        );
      case PrivilegedOperationId.aptUpgrade:
        final raw = (request.payload['packages'] as List<Object?>? ?? const [])
            .whereType<String>()
            .toList(growable: false);
        final pkgs = UpdateCommandValidator.validateAptPackages(raw);
        if (pkgs.isEmpty) {
          throw const FormatException('No APT packages specified.');
        }
        return (
          'pkexec',
          <String>[
            'env',
            'DEBIAN_FRONTEND=noninteractive',
            'apt-get',
            'install',
            '-y',
            '--only-upgrade',
            '--',
            ...pkgs,
          ],
          true,
        );
      case PrivilegedOperationId.aptAutoremove:
        return (
          'pkexec',
          const <String>[
            'env',
            'DEBIAN_FRONTEND=noninteractive',
            'apt-get',
            'autoremove',
            '--purge',
            '-y',
          ],
          true,
        );
      case PrivilegedOperationId.aptClean:
        return (
          'pkexec',
          const <String>[
            'env',
            'DEBIAN_FRONTEND=noninteractive',
            'apt-get',
            'clean',
          ],
          true,
        );
      case PrivilegedOperationId.aptRemove:
        final raw = (request.payload['packages'] as List<Object?>? ?? const [])
            .whereType<String>()
            .toList(growable: false);
        final pkgs = UpdateCommandValidator.validateAptPackages(raw);
        if (pkgs.isEmpty) {
          throw const FormatException('No APT packages specified.');
        }
        return (
          'pkexec',
          <String>[
            'env',
            'DEBIAN_FRONTEND=noninteractive',
            'apt-get',
            'remove',
            '-y',
            '--',
            ...pkgs,
          ],
          true,
        );
      case PrivilegedOperationId.snapRefresh:
        final raw = (request.payload['snaps'] as List<Object?>? ?? const [])
            .whereType<String>()
            .toList(growable: false);
        final snaps = UpdateCommandValidator.validateSnapNames(raw);
        if (snaps.isEmpty) {
          throw const FormatException('No Snap packages specified.');
        }
        return (
          'pkexec',
          <String>['snap', 'refresh', '--', ...snaps],
          true,
        );
      case PrivilegedOperationId.snapRemove:
        final raw = (request.payload['snaps'] as List<Object?>? ?? const [])
            .whereType<String>()
            .toList(growable: false);
        final snaps = UpdateCommandValidator.validateSnapNames(raw);
        if (snaps.isEmpty) {
          throw const FormatException('No Snap packages specified.');
        }
        return (
          'pkexec',
          <String>['snap', 'remove', '--', ...snaps],
          true,
        );
      case PrivilegedOperationId.snapRemoveRevision:
        final rawTargets =
            (request.payload['targets'] as List<Object?>? ?? const [])
                .whereType<Map<String, Object?>>()
                .toList(growable: false);
        if (rawTargets.length != 1) {
          throw const FormatException(
            'snap.remove_revision requires exactly 1 target.',
          );
        }
        final name = rawTargets.first['name'] as String? ?? '';
        final rev = rawTargets.first['revision'] as String? ?? '';
        if (!UpdateCommandValidator.isValidSnapName(name) ||
            !UpdateCommandValidator.isValidSnapRevision(rev)) {
          throw FormatException('Invalid Snap target: $name ($rev)');
        }
        return (
          'pkexec',
          <String>['snap', 'remove', name, '--revision=$rev'],
          true,
        );
      case PrivilegedOperationId.flatpakUpdate:
        final raw = (request.payload['packages'] as List<Object?>? ?? const [])
            .whereType<String>()
            .toList(growable: false);
        final ids = UpdateCommandValidator.validateFlatpakIds(raw);
        if (ids.isEmpty) {
          throw const FormatException('No Flatpak IDs specified.');
        }
        return (
          'pkexec',
          <String>['flatpak', 'update', '--system', '-y', '--noninteractive', '--', ...ids],
          true,
        );
      case PrivilegedOperationId.flatpakUninstall:
        final raw = (request.payload['packages'] as List<Object?>? ?? const [])
            .whereType<String>()
            .toList(growable: false);
        final ids = UpdateCommandValidator.validateFlatpakIds(raw);
        if (ids.isEmpty) {
          throw const FormatException('No Flatpak IDs specified.');
        }
        return (
          'pkexec',
          <String>['flatpak', 'uninstall', '--system', '-y', '--noninteractive', '--', ...ids],
          true,
        );
      case PrivilegedOperationId.flatpakUninstallUnused:
        return (
          'pkexec',
          const <String>[
            'flatpak',
            'uninstall',
            '--system',
            '--unused',
            '-y',
            '--noninteractive',
          ],
          true,
        );
      case PrivilegedOperationId.logsPruneRotated:
        return (
          'pkexec',
          const <String>[
            'find',
            '/var/log',
            '-maxdepth',
            '3',
            '-type',
            'f',
            '(',
            '-name',
            '*.gz',
            '-o',
            '-name',
            '*.old',
            '-o',
            '-regex',
            r'.*\.[0-9]+$',
            ')',
            '-delete',
          ],
          true,
        );
      case PrivilegedOperationId.crashPruneReports:
        return (
          'pkexec',
          const <String>[
            'find',
            '/var/crash',
            '-maxdepth',
            '1',
            '-type',
            'f',
            '(',
            '-name',
            '*.crash',
            '-o',
            '-name',
            '*.upload',
            '-o',
            '-name',
            '*.uploaded',
            ')',
            '-delete',
          ],
          true,
        );
      case PrivilegedOperationId.systemReboot:
        return ('systemctl', const <String>['reboot'], false);
    }
  }
}
