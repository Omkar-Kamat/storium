import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';
import 'package:storage_keeper/features/updates/domain/update_service.dart';
import 'package:storage_keeper/features/updates/ui/updates_controller.dart';
import 'package:storage_keeper/features/updates/ui/updates_page.dart';

void main() {
  testWidgets(
      'UpdatesPage supports selecting updates, installing, restart-later, cleanup, and history',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final now = DateTime.utc(2026, 12, 21, 21);
    final service = _WidgetFakeUpdateService(now);
    final controller = UpdatesController(
      service: service,
      enablePeriodicBackgroundChecks: false,
      clock: () => now,
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UpdatesPage(controller: controller),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('curl'), findsOneWidget);
    expect(find.text('Install All'), findsOneWidget);

    // Select curl via checkbox.
    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    expect(find.text('Install Selected (1)'), findsOneWidget);

    // Install selected -> shows logs, restart banner, and post-update cleanup card.
    await tester.tap(find.text('Install Selected (1)'));
    await tester.pumpAndSettle();

    expect(find.text('Restart needed to finish updates'), findsOneWidget);
    expect(find.text('Restart Later'), findsOneWidget);
    expect(find.text('Post-Update & System Cleanup (Admin)'), findsOneWidget);

    // Dismiss restart banner with 'Restart Later'.
    await tester.tap(find.text('Restart Later'));
    await tester.pumpAndSettle();
    expect(find.text('Restart needed to finish updates'), findsNothing);

    // Open History dialog.
    await tester.tap(find.textContaining('History'));
    await tester.pumpAndSettle();
    expect(find.text('Update & Cleanup History'), findsOneWidget);
    expect(find.text('Installed 1 update(s)'), findsOneWidget);
  });

  testWidgets(
      'UpdatesPage in Maintain mode shows unified System/Snap/Flatpak list, Update all, honest revert notice, and excludes dev toolchains',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final now = DateTime.utc(2026, 12, 22, 19);
    final service = _MaintainFakeUpdateService(now);
    final controller = UpdatesController(
      service: service,
      enablePeriodicBackgroundChecks: false,
      clock: () => now,
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UpdatesPage(
            controller: controller,
            isMaintainMode: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Maintain header and simplified controls.
    expect(find.text('Maintain'), findsOneWidget);
    expect(find.text('Update all'), findsOneWidget);
    expect(find.text('Check for updates'), findsOneWidget);
    expect(find.text('System Cleanup'), findsNothing);
    expect(find.text('Dev Toolchains'), findsNothing);

    // Unified list has System, Snap, Flatpak, but NOT developer toolchain.
    expect(find.text('OpenSSL'), findsOneWidget);
    expect(find.text('Firefox'), findsOneWidget);
    expect(find.text('GIMP'), findsOneWidget);
    expect(find.text('Flutter SDK'), findsNothing);

    // Security update badge is marked.
    expect(find.text('Security'), findsOneWidget);

    // Honest revert notice is shown (does not promise automatic rollback).
    expect(
      find.textContaining('Rollback is not automatic'),
      findsOneWidget,
    );
    expect(find.textContaining('snap revert'), findsOneWidget);

    // Clicking Update all installs only System, Snap, and Flatpak (3 items).
    await tester.tap(find.text('Update all'));
    await tester.pumpAndSettle();

    expect(service.lastInstalledIds, <String>[
      'system:openssl',
      'snap:firefox',
      'flatpak:org.gimp.GIMP',
    ]);
    expect(find.text('Restart needed to finish updates'), findsOneWidget);

    // History dialog uses Maintain title.
    await tester.tap(find.textContaining('History'));
    await tester.pumpAndSettle();
    expect(find.text('Update history'), findsOneWidget);
    expect(find.text('Installed 3 update(s)'), findsOneWidget);
  });
}

class _WidgetFakeUpdateService implements UpdateService {
  _WidgetFakeUpdateService(this.now);

  final DateTime now;
  final List<UpdateHistoryEntry> _history = <UpdateHistoryEntry>[];

  late final UpdateCheckSnapshot _snapshot = UpdateCheckSnapshot(
    updates: const [
      PendingUpdate(
        id: 'system:curl',
        name: 'curl',
        packageName: 'curl',
        source: UpdateSource.system,
        currentVersion: '8.18.0-1',
        newVersion: '8.18.0-2',
        requiresRestart: true,
      ),
    ],
    sourceStatuses: const [
      SourceCheckStatus(
        source: UpdateSource.system,
        status: PackageManagerStatus.available,
        updateCount: 1,
      ),
    ],
    checkedAt: now,
  );

  @override
  Future<UpdateCheckSnapshot> checkForUpdates() async => _snapshot;

  @override
  Future<DateTime?> getLastCheckedAt() async => now;

  @override
  Future<UpdateCheckSnapshot?> loadCachedSnapshot() async => _snapshot;

  @override
  Future<UpdateInstallResult> installUpdates(
    List<PendingUpdate> updates, {
    void Function(UpdateInstallProgress progress)? onProgress,
  }) async {
    const logs = ['> pkexec apt-get install -y --only-upgrade -- curl', 'Done'];
    onProgress?.call(
      const UpdateInstallProgress(
        phase: UpdateInstallPhase.completed,
        stepLabel: 'Installed 1 update(s) successfully.',
        completedSteps: 1,
        totalSteps: 1,
        logLines: logs,
      ),
    );
    _history.insert(
      0,
      UpdateHistoryEntry(
        id: '1',
        timestamp: now,
        kind: UpdateHistoryKind.install,
        summary: 'Installed ${updates.length} update(s)',
        outcome: UpdateHistoryOutcome.success,
        succeededCount: updates.length,
        failedCount: 0,
        packageNames: updates.map((u) => u.packageName).toList(),
        logExcerpt: logs,
      ),
    );
    return UpdateInstallResult(
      outcome: UpdateHistoryOutcome.success,
      targetedUpdates: updates,
      succeededIds: updates.map((u) => u.id).toList(),
      failedIds: const [],
      logs: logs,
      completedAt: now,
      rebootRequired: true,
    );
  }

  @override
  Future<List<PostUpdateCleanupOption>> scanPostUpdateCleanup() async => const [
        PostUpdateCleanupOption(
          kind: PostUpdateCleanupKind.aptPackageCache,
          title: 'Leftover package downloads (APT cache)',
          description: 'Cached .deb files',
          estimatedBytes: 2048,
          requiresAdmin: true,
          fromPrompt14: true,
          itemCount: 2,
        ),
      ];

  @override
  Future<PostUpdateCleanupResult> runPostUpdateCleanup(
    List<PostUpdateCleanupOption> options, {
    void Function(UpdateInstallProgress progress)? onProgress,
  }) async {
    return PostUpdateCleanupResult(
      outcome: UpdateHistoryOutcome.success,
      completedKinds: options.map((o) => o.kind).toList(),
      failedKinds: const [],
      reclaimedBytesEstimate: 2048,
      logs: const ['Cleaned'],
      completedAt: now,
    );
  }

  @override
  Future<List<UpdateHistoryEntry>> loadHistory() async => _history;

  @override
  Future<void> requestSystemRestart() async {}
}

class _MaintainFakeUpdateService implements UpdateService {
  _MaintainFakeUpdateService(this.now);

  final DateTime now;
  final List<UpdateHistoryEntry> _history = <UpdateHistoryEntry>[];
  List<String> lastInstalledIds = const <String>[];

  late final UpdateCheckSnapshot _snapshot = UpdateCheckSnapshot(
    updates: const [
      PendingUpdate(
        id: 'system:openssl',
        name: 'OpenSSL',
        packageName: 'openssl',
        source: UpdateSource.system,
        currentVersion: '3.0.1',
        newVersion: '3.0.2',
        isSecurity: true,
        requiresRestart: true,
        sizeBytes: 2048000,
      ),
      PendingUpdate(
        id: 'snap:firefox',
        name: 'Firefox',
        packageName: 'firefox',
        source: UpdateSource.snap,
        currentVersion: '132.0',
        newVersion: '133.0',
        sizeBytes: 51200000,
      ),
      PendingUpdate(
        id: 'flatpak:org.gimp.GIMP',
        name: 'GIMP',
        packageName: 'org.gimp.GIMP',
        source: UpdateSource.flatpak,
        currentVersion: '2.10.36',
        newVersion: '2.10.38',
        sizeBytes: 25600000,
      ),
      PendingUpdate(
        id: 'developer:flutter',
        name: 'Flutter SDK',
        packageName: 'flutter',
        source: UpdateSource.developer,
        currentVersion: '3.49.0',
        newVersion: '3.50.3',
      ),
    ],
    sourceStatuses: const [
      SourceCheckStatus(
        source: UpdateSource.system,
        status: PackageManagerStatus.available,
        updateCount: 1,
      ),
      SourceCheckStatus(
        source: UpdateSource.snap,
        status: PackageManagerStatus.available,
        updateCount: 1,
      ),
      SourceCheckStatus(
        source: UpdateSource.flatpak,
        status: PackageManagerStatus.available,
        updateCount: 1,
      ),
      SourceCheckStatus(
        source: UpdateSource.developer,
        status: PackageManagerStatus.available,
        updateCount: 1,
      ),
    ],
    checkedAt: now,
  );

  @override
  Future<UpdateCheckSnapshot> checkForUpdates() async => _snapshot;

  @override
  Future<DateTime?> getLastCheckedAt() async => now;

  @override
  Future<UpdateCheckSnapshot?> loadCachedSnapshot() async => _snapshot;

  @override
  Future<UpdateInstallResult> installUpdates(
    List<PendingUpdate> updates, {
    void Function(UpdateInstallProgress progress)? onProgress,
  }) async {
    lastInstalledIds = updates.map((u) => u.id).toList(growable: false);
    const logs = ['> pkexec apt-get install -y --only-upgrade -- openssl', 'Done'];
    onProgress?.call(
      UpdateInstallProgress(
        phase: UpdateInstallPhase.completed,
        stepLabel: 'Installed ${updates.length} update(s) successfully.',
        completedSteps: updates.length,
        totalSteps: updates.length,
        logLines: logs,
      ),
    );
    _history.insert(
      0,
      UpdateHistoryEntry(
        id: '1',
        timestamp: now,
        kind: UpdateHistoryKind.install,
        summary: 'Installed ${updates.length} update(s)',
        outcome: UpdateHistoryOutcome.success,
        succeededCount: updates.length,
        failedCount: 0,
        packageNames: updates.map((u) => u.packageName).toList(),
        logExcerpt: logs,
      ),
    );
    return UpdateInstallResult(
      outcome: UpdateHistoryOutcome.success,
      targetedUpdates: updates,
      succeededIds: lastInstalledIds,
      failedIds: const [],
      logs: logs,
      completedAt: now,
      rebootRequired: true,
    );
  }

  @override
  Future<List<PostUpdateCleanupOption>> scanPostUpdateCleanup() async =>
      const <PostUpdateCleanupOption>[];

  @override
  Future<PostUpdateCleanupResult> runPostUpdateCleanup(
    List<PostUpdateCleanupOption> options, {
    void Function(UpdateInstallProgress progress)? onProgress,
  }) async {
    return PostUpdateCleanupResult(
      outcome: UpdateHistoryOutcome.success,
      completedKinds: const <PostUpdateCleanupKind>[],
      failedKinds: const <PostUpdateCleanupKind>[],
      reclaimedBytesEstimate: 0,
      logs: const <String>[],
      completedAt: now,
    );
  }

  @override
  Future<List<UpdateHistoryEntry>> loadHistory() async => _history;

  @override
  Future<void> requestSystemRestart() async {}
}
