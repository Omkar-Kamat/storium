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
