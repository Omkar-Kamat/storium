import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/auth/auth.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/updates/data/local_update_service.dart';
import 'package:storage_keeper/features/updates/data/update_command_runner.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';

class _InMemorySettingsService implements SettingsService {
  final Map<String, Object?> _values = <String, Object?>{};

  @override
  Future<bool> containsKey(String key) async => _values.containsKey(key);

  @override
  Future<bool?> getBool(String key) async => _values[key] as bool?;

  @override
  Future<DateTime?> getDateTime(String key) async => _values[key] as DateTime?;

  @override
  Future<double?> getDouble(String key) async => _values[key] as double?;

  @override
  Future<int?> getInt(String key) async => _values[key] as int?;

  @override
  Future<String?> getString(String key) async => _values[key] as String?;

  @override
  Future<void> remove(String key) async => _values.remove(key);

  @override
  Future<void> setBool(String key, {required bool value}) async =>
      _values[key] = value;

  @override
  Future<void> setDateTime(String key, DateTime value) async =>
      _values[key] = value;

  @override
  Future<void> setDouble(String key, double value) async =>
      _values[key] = value;

  @override
  Future<void> setInt(String key, int value) async => _values[key] = value;

  @override
  Future<void> setString(String key, String value) async =>
      _values[key] = value;
}

class _FakePrivilegedAdapter implements PrivilegedMaintenanceAdapter {
  _FakePrivilegedAdapter({required this.nowFn});

  final DateTime Function() nowFn;
  final StreamController<({String sessionId, String reason})> _revoked =
      StreamController<({String sessionId, String reason})>.broadcast();

  bool helperAvailable = true;
  AdminAuthFailureKind? failOpenWith;
  AdminAuthFailureKind? failExecWith;

  int openCount = 0;
  int lockCount = 0;
  final List<PrivilegedOperationRequest> executed =
      <PrivilegedOperationRequest>[];
  String? currentSessionId;
  Set<PrivilegedOperationId> currentAllowed = <PrivilegedOperationId>{};

  void emitRevoked(String sessionId, String reason) {
    _revoked.add((sessionId: sessionId, reason: reason));
  }

  @override
  Stream<({String sessionId, String reason})> get sessionRevokedEvents =>
      _revoked.stream;

  @override
  Future<bool> isHelperAvailable() async => helperAvailable;

  @override
  Future<({String sessionId, DateTime expiresAt})> openSession({
    required AdminAuthMode mode,
    required int inactivityTimeoutMinutes,
    required List<PrivilegedOperationId> allowedOperations,
    required String planDigest,
    required bool lockOnScreenLock,
  }) async {
    if (failOpenWith != null) {
      throw PrivilegedMaintenanceException(
        failureKind: failOpenWith!,
        message: 'Simulated failure: $failOpenWith',
      );
    }
    openCount++;
    final sid = 'sess-$openCount';
    currentSessionId = sid;
    currentAllowed = allowedOperations.toSet();
    return (
      sessionId: sid,
      expiresAt:
          nowFn().toUtc().add(Duration(minutes: inactivityTimeoutMinutes)),
    );
  }

  @override
  Future<PrivilegedExecutionResult> executeOperation({
    required String sessionId,
    required PrivilegedOperationRequest request,
    void Function(String line)? onLogLine,
  }) async {
    if (failExecWith != null) {
      throw PrivilegedMaintenanceException(
        failureKind: failExecWith!,
        message: 'Simulated exec failure: $failExecWith',
      );
    }
    if (sessionId != currentSessionId) {
      throw const PrivilegedMaintenanceException(
        failureKind: AdminAuthFailureKind.sessionExpired,
        message: 'Unknown session',
      );
    }
    if (!currentAllowed.contains(request.operationId)) {
      throw const PrivilegedMaintenanceException(
        failureKind: AdminAuthFailureKind.scopeExceeded,
        message: 'Out of scope',
      );
    }
    executed.add(request);
    onLogLine?.call('ran ${request.operationId.wireId}');
    return const PrivilegedExecutionResult(exitCode: 0, stdout: 'ok');
  }

  @override
  Future<bool> lockSession(String sessionId) async {
    lockCount++;
    if (sessionId == currentSessionId) {
      currentSessionId = null;
      return true;
    }
    return false;
  }

  @override
  Future<void> dispose() async {
    await _revoked.close();
  }
}

class _FakeCommandRunner implements UpdateCommandRunner {
  final List<(String, List<String>)> calls = <(String, List<String>)>[];

  @override
  Future<CommandOutput> run(String executable, List<String> arguments) async {
    calls.add((executable, arguments));
    return const CommandOutput(exitCode: 0, stdout: '', stderr: '');
  }

  @override
  Future<CommandOutput> runStreaming(
    String executable,
    List<String> arguments, {
    void Function(String line)? onLine,
    Duration timeout = const Duration(minutes: 10),
  }) async {
    calls.add((executable, arguments));
    return const CommandOutput(exitCode: 0, stdout: '', stderr: '');
  }
}

void main() {
  group('DbusWireCodec', () {
    test('encodes and decodes METHOD_CALL with typed arguments', () {
      final bytes = DbusWireCodec.encodeMethodCall(
        serial: 7,
        destination: 'io.github.omkarkamat.storium.Maintenance',
        path: '/io/github/omkarkamat/storium/Maintenance',
        interfaceName: 'io.github.omkarkamat.storium.Maintenance',
        member: 'OpenSession',
        args: const <DbusArg>[
          DbusString('per_session'),
          DbusUint32(15),
          DbusStringArray(<String>['apt.refresh', 'apt.upgrade']),
          DbusString('deadbeef'),
          DbusBoolean(true),
        ],
      );

      final decoded = DbusWireCodec.tryDecodeMessage(bytes);
      expect(decoded, isNotNull);
      final (msg, consumed) = decoded!;
      expect(consumed, bytes.length);
      expect(msg.type, DbusWireCodec.messageTypeMethodCall);
      expect(msg.serial, 7);
      expect(msg.member, 'OpenSession');
      expect(msg.signature, 'suassb');
      expect(msg.body[0], 'per_session');
      expect(msg.body[1], 15);
      expect(msg.body[2], <String>['apt.refresh', 'apt.upgrade']);
      expect(msg.body[3], 'deadbeef');
      expect(msg.body[4], isTrue);
    });
  });

  group('DefaultAdminSessionService', () {
    late _InMemorySettingsService settings;
    late DateTime now;
    late _FakePrivilegedAdapter adapter;
    late _FakeCommandRunner fallbackRunner;
    late DefaultAdminSessionService service;

    setUp(() {
      settings = _InMemorySettingsService();
      now = DateTime.utc(2026, 12, 29, 10);
      adapter = _FakePrivilegedAdapter(nowFn: () => now);
      fallbackRunner = _FakeCommandRunner();
      service = DefaultAdminSessionService(
        settingsService: settings,
        adapter: adapter,
        commandRunner: fallbackRunner,
        clock: () => now,
      );
    });

    tearDown(() async {
      await service.dispose();
    });

    test('reuses one session across multiple operations in perSession mode',
        () async {
      final plan = MaintenancePlan(
        requests: const <PrivilegedOperationRequest>[
          PrivilegedOperationRequest(
            operationId: PrivilegedOperationId.aptRefresh,
            label: 'Refresh',
          ),
          PrivilegedOperationRequest(
            operationId: PrivilegedOperationId.aptUpgrade,
            label: 'Upgrade',
            payload: <String, Object?>{
              'packages': <String>['curl'],
            },
          ),
          PrivilegedOperationRequest(
            operationId: PrivilegedOperationId.snapRefresh,
            label: 'Snap',
            payload: <String, Object?>{
              'snaps': <String>['firefox'],
            },
          ),
        ],
        summary: 'Test updates',
      );

      for (final req in plan.requests) {
        final res = await service.executePlanStep(plan: plan, request: req);
        expect(res.isSuccess, isTrue);
      }

      expect(adapter.openCount, 1);
      expect(adapter.executed.length, 3);
      expect(service.currentStatus.state, AdminSessionState.active);
    });

    test('re-prompts on plan change in perBatch mode and every step in perOperation mode',
        () async {
      await service.savePreferences(
        const AdminSessionPreferences(mode: AdminAuthMode.perBatch),
      );
      final planA = MaintenancePlan(
        requests: const <PrivilegedOperationRequest>[
          PrivilegedOperationRequest(
            operationId: PrivilegedOperationId.aptRefresh,
            label: 'Refresh',
          ),
        ],
        summary: 'Batch A',
      );
      final planB = MaintenancePlan(
        requests: const <PrivilegedOperationRequest>[
          PrivilegedOperationRequest(
            operationId: PrivilegedOperationId.aptClean,
            label: 'Clean',
          ),
        ],
        summary: 'Batch B',
      );

      await service.executePlanStep(plan: planA, request: planA.requests.first);
      await service.executePlanStep(plan: planA, request: planA.requests.first);
      expect(adapter.openCount, 1);

      await service.executePlanStep(plan: planB, request: planB.requests.first);
      expect(adapter.openCount, 2);

      await service.savePreferences(
        const AdminSessionPreferences(mode: AdminAuthMode.perOperation),
      );
      await service.executePlanStep(plan: planB, request: planB.requests.first);
      await service.executePlanStep(plan: planB, request: planB.requests.first);
      expect(adapter.openCount, 4);
    });

    test('handles expiry, manual lockNow, and screen-lock revocation',
        () async {
      final plan = MaintenancePlan(
        requests: const <PrivilegedOperationRequest>[
          PrivilegedOperationRequest(
            operationId: PrivilegedOperationId.aptRefresh,
            label: 'Refresh',
          ),
        ],
        summary: 'Refresh',
      );

      await service.executePlanStep(plan: plan, request: plan.requests.first);
      expect(service.currentStatus.state, AdminSessionState.active);

      // Expiry after 15 minutes
      now = now.add(const Duration(minutes: 16));
      await service.executePlanStep(plan: plan, request: plan.requests.first);
      expect(adapter.openCount, 2);

      // Manual lock
      await service.lockNow();
      expect(service.currentStatus.state, AdminSessionState.revoked);
      expect(adapter.lockCount, greaterThanOrEqualTo(1));

      // Re-unlock then screen-lock event from helper
      await service.executePlanStep(plan: plan, request: plan.requests.first);
      expect(service.currentStatus.state, AdminSessionState.active);
      adapter.emitRevoked(adapter.currentSessionId!, 'screen_locked');
      await Future<void>.delayed(Duration.zero);
      expect(service.currentStatus.state, AdminSessionState.revoked);
      expect(
        service.currentStatus.message,
        contains('screen locked'),
      );
    });

    test('handles cancelled prompt, missing agent, and helper-unavailable fallback',
        () async {
      final plan = MaintenancePlan(
        requests: const <PrivilegedOperationRequest>[
          PrivilegedOperationRequest(
            operationId: PrivilegedOperationId.aptRefresh,
            label: 'Refresh',
          ),
        ],
        summary: 'Refresh',
      );

      adapter.failOpenWith = AdminAuthFailureKind.cancelled;
      final cancelledRes =
          await service.executePlanStep(plan: plan, request: plan.requests.first);
      expect(cancelledRes.isSuccess, isFalse);
      expect(cancelledRes.failureKind, AdminAuthFailureKind.cancelled);

      adapter.failOpenWith = AdminAuthFailureKind.agentUnavailable;
      final agentRes =
          await service.executePlanStep(plan: plan, request: plan.requests.first);
      expect(agentRes.isSuccess, isFalse);
      expect(agentRes.failureKind, AdminAuthFailureKind.agentUnavailable);

      adapter.failOpenWith = null;
      adapter.helperAvailable = false;
      final fallbackRes =
          await service.executePlanStep(plan: plan, request: plan.requests.first);
      expect(fallbackRes.isSuccess, isTrue);
      expect(fallbackRes.usedFallback, isTrue);
      expect(fallbackRunner.calls.single.$1, 'pkexec');
    });
  });

  group('LocalUpdateService + AdminSessionService', () {
    test('installUpdates and multi-revision cleanup reuse one session without extra pkexec prompts',
        () async {
      final settings = _InMemorySettingsService();
      final now = DateTime.utc(2026, 12, 29, 10);
      final adapter = _FakePrivilegedAdapter(nowFn: () => now);
      final runner = _FakeCommandRunner();
      final adminService = DefaultAdminSessionService(
        settingsService: settings,
        adapter: adapter,
        commandRunner: runner,
        clock: () => now,
      );
      final updateService = LocalUpdateService(
        settingsService: settings,
        commandRunner: runner,
        adminSessionService: adminService,
      );

      final installResult = await updateService.installUpdates(
        const <PendingUpdate>[
          PendingUpdate(
            id: 'apt:curl',
            source: UpdateSource.system,
            name: 'curl',
            packageName: 'curl',
            currentVersion: '1.0',
            newVersion: '1.1',
          ),
          PendingUpdate(
            id: 'snap:firefox',
            source: UpdateSource.snap,
            name: 'firefox',
            packageName: 'firefox',
            currentVersion: '119',
            newVersion: '120',
          ),
          PendingUpdate(
            id: 'flatpak:org.gimp.GIMP',
            source: UpdateSource.flatpak,
            name: 'GIMP',
            packageName: 'org.gimp.GIMP',
            currentVersion: '2.10',
            newVersion: '3.0',
          ),
        ],
      );

      expect(installResult.outcome, UpdateHistoryOutcome.success);
      expect(adapter.openCount, 1);
      expect(
        adapter.executed.map((e) => e.operationId),
        <PrivilegedOperationId>[
          PrivilegedOperationId.aptRefresh,
          PrivilegedOperationId.aptUpgrade,
          PrivilegedOperationId.snapRefresh,
        ],
      );
      // Flatpak ran unprivileged via runner without pkexec.
      expect(runner.calls.any((c) => c.$1 == 'pkexec'), isFalse);
      expect(runner.calls.any((c) => c.$1 == 'flatpak'), isTrue);

      // Now run post-update cleanup with 2 Snap revisions + logs + crash + flatpak.
      final cleanupResult = await updateService.runPostUpdateCleanup(
        const <PostUpdateCleanupOption>[
          PostUpdateCleanupOption(
            kind: PostUpdateCleanupKind.oldSnapRevisions,
            title: 'Old Snap revisions',
            description: '2 disabled revisions',
            estimatedBytes: 2048,
            requiresAdmin: true,
            snapRevisions: <SnapRevisionTarget>[
              SnapRevisionTarget(name: 'firefox', revision: '98'),
              SnapRevisionTarget(name: 'firefox', revision: '99'),
            ],
          ),
          PostUpdateCleanupOption(
            kind: PostUpdateCleanupKind.oldSystemLogs,
            title: 'Old system logs',
            description: 'Rotated logs',
            estimatedBytes: 1024,
            requiresAdmin: true,
          ),
          PostUpdateCleanupOption(
            kind: PostUpdateCleanupKind.unusedFlatpakRuntimes,
            title: 'Unused Flatpak runtimes',
            description: 'Unused runtimes',
            estimatedBytes: 512,
            requiresAdmin: false,
          ),
        ],
      );

      expect(cleanupResult.outcome, UpdateHistoryOutcome.success);
      expect(
        adapter.executed.skip(3).map((e) => e.operationId),
        <PrivilegedOperationId>[
          PrivilegedOperationId.snapRemoveRevision,
          PrivilegedOperationId.snapRemoveRevision,
          PrivilegedOperationId.logsPruneRotated,
        ],
      );
      expect(runner.calls.last.$1, 'flatpak');
      await adminService.dispose();
    });

    test(
        'DefaultAdminSessionService enforces scope changes, preserves session on package lock, blocks Auto Care, and rejects root',
        () async {
      final now = DateTime.utc(2026, 12, 29, 12);
      final settings = _InMemorySettingsService();
      final adapter = _FakePrivilegedAdapter(nowFn: () => now);
      final service = DefaultAdminSessionService(
        settingsService: settings,
        adapter: adapter,
        clock: () => now,
      );

      final updatePlan = MaintenancePlan(
        summary: 'APT refresh only',
        requests: const <PrivilegedOperationRequest>[
          PrivilegedOperationRequest(
            operationId: PrivilegedOperationId.aptRefresh,
            label: 'Refresh',
          ),
        ],
      );
      await service.unlockForPlan(updatePlan);
      expect(adapter.openCount, 1);

      // Auto Care / background automation cannot obtain, reuse, or extend session.
      final autoCareUnlock = await service.unlockForPlan(
        updatePlan,
        isBackgroundAutomation: true,
      );
      expect(autoCareUnlock.state, AdminSessionState.locked);
      final autoCareExec = await service.executePlanStep(
        plan: updatePlan,
        request: updatePlan.requests.first,
        isBackgroundAutomation: true,
      );
      expect(autoCareExec.failureKind, AdminAuthFailureKind.accessDenied);
      expect(adapter.openCount, 1);
      expect(adapter.executed, isEmpty);

      // Package lock error returns lockedPackageSystem without invalidating active session.
      adapter.failExecWith = AdminAuthFailureKind.lockedPackageSystem;
      final lockedRes = await service.executePlanStep(
        plan: updatePlan,
        request: updatePlan.requests.first,
      );
      expect(lockedRes.failureKind, AdminAuthFailureKind.lockedPackageSystem);
      expect(service.currentStatus.state, AdminSessionState.active);
      adapter.failExecWith = null;

      // Out-of-scope operation in perSession mode triggers a fresh Polkit prompt.
      final cleanupPlan = MaintenancePlan(
        summary: 'APT autoremove',
        requests: const <PrivilegedOperationRequest>[
          PrivilegedOperationRequest(
            operationId: PrivilegedOperationId.aptAutoremove,
            label: 'Autoremove',
          ),
        ],
      );
      final scopeRes = await service.executePlanStep(
        plan: cleanupPlan,
        request: cleanupPlan.requests.first,
      );
      expect(scopeRes.isSuccess, isTrue);
      expect(adapter.openCount, 2);

      // Root guard checks effective UID 0.
      expect(isRunningAsRoot(effectiveUidProvider: () => 0), isTrue);
      expect(isRunningAsRoot(effectiveUidProvider: () => 1000), isFalse);

      await service.dispose();
    });
  });
}
