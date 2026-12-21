import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';
import 'package:storage_keeper/features/updates/domain/update_service.dart';
import 'package:storage_keeper/features/updates/ui/updates_controller.dart';

void main() {
  group('UpdatesController', () {
    test('loads cached snapshot and refreshes in background when stale',
        () async {
      final oldTime = DateTime.utc(2026, 12, 20, 10);
      final newTime = DateTime.utc(2026, 12, 21, 18);

      final cachedSnapshot = UpdateCheckSnapshot(
        updates: const [
          PendingUpdate(
            id: 'system:curl',
            name: 'curl',
            packageName: 'curl',
            source: UpdateSource.system,
            currentVersion: '1.0',
            newVersion: '1.1',
            isSecurity: true,
          ),
        ],
        sourceStatuses: const [],
        checkedAt: oldTime,
      );

      final freshSnapshot = UpdateCheckSnapshot(
        updates: const [
          PendingUpdate(
            id: 'system:curl',
            name: 'curl',
            packageName: 'curl',
            source: UpdateSource.system,
            currentVersion: '1.0',
            newVersion: '1.1',
            isSecurity: true,
          ),
          PendingUpdate(
            id: 'snap:core24',
            name: 'core24',
            packageName: 'core24',
            source: UpdateSource.snap,
            currentVersion: '1',
            newVersion: '2',
            requiresRestart: true,
          ),
        ],
        sourceStatuses: const [],
        checkedAt: newTime,
      );

      final service = _FakeUpdateService(
        cached: cachedSnapshot,
        fresh: freshSnapshot,
      );
      final controller = UpdatesController(
        service: service,
        enablePeriodicBackgroundChecks: false,
        clock: () => newTime,
      );
      addTearDown(controller.dispose);

      await controller.initialize();
      await Future<void>.delayed(Duration.zero);

      expect(service.checkCount, 1);
      expect(controller.snapshot?.totalCount, 2);
      expect(controller.lastCheckedAt, newTime);
    });

    test('filters by source, security, restart, and search query', () async {
      final now = DateTime.utc(2026, 12, 21, 18);
      final service = _FakeUpdateService(
        fresh: UpdateCheckSnapshot(
          updates: const [
            PendingUpdate(
              id: 'system:curl',
              name: 'curl',
              packageName: 'curl',
              source: UpdateSource.system,
              currentVersion: '1.0',
              newVersion: '1.1',
              isSecurity: true,
            ),
            PendingUpdate(
              id: 'snap:core24',
              name: 'core24',
              packageName: 'core24',
              source: UpdateSource.snap,
              currentVersion: '1',
              newVersion: '2',
              requiresRestart: true,
            ),
            PendingUpdate(
              id: 'flatpak:md.obsidian.Obsidian',
              name: 'Obsidian',
              packageName: 'md.obsidian.Obsidian',
              source: UpdateSource.flatpak,
              currentVersion: '1.7',
              newVersion: '1.8',
            ),
          ],
          sourceStatuses: const [],
          checkedAt: now,
        ),
      );
      final controller = UpdatesController(
        service: service,
        enablePeriodicBackgroundChecks: false,
        clock: () => now,
      );
      addTearDown(controller.dispose);

      await controller.checkNow();
      expect(controller.filteredUpdates, hasLength(3));

      controller.setSourceFilter(UpdateSource.snap);
      expect(controller.filteredUpdates.map((u) => u.name), ['core24']);

      controller.setSourceFilter(null);
      controller.setSecurityOnly(true);
      expect(controller.filteredUpdates.map((u) => u.name), ['curl']);

      controller.setSecurityOnly(false);
      controller.setRestartOnly(true);
      expect(controller.filteredUpdates.map((u) => u.name), ['core24']);

      controller.clearFilters();
      controller.setSearchQuery('obsidian');
      expect(controller.filteredUpdates.map((u) => u.name), ['Obsidian']);
    });

    test('supports selection, installSelected, retry, restart-later, and cleanup',
        () async {
      final now = DateTime.utc(2026, 12, 21, 20);
      final updates = <PendingUpdate>[
        const PendingUpdate(
          id: 'system:curl',
          name: 'curl',
          packageName: 'curl',
          source: UpdateSource.system,
          currentVersion: '1.0',
          newVersion: '2.0',
          requiresRestart: true,
        ),
        const PendingUpdate(
          id: 'snap:core24',
          name: 'core24',
          packageName: 'core24',
          source: UpdateSource.snap,
          currentVersion: '1.0',
          newVersion: '2.0',
        ),
      ];
      final service = _FakeUpdateService(
        cached: UpdateCheckSnapshot(
          updates: updates,
          sourceStatuses: const [],
          checkedAt: now,
        ),
        fresh: UpdateCheckSnapshot(
          updates: updates,
          sourceStatuses: const [],
          checkedAt: now,
        ),
      );
      final controller = UpdatesController(
        service: service,
        enablePeriodicBackgroundChecks: false,
        clock: () => now,
      );
      addTearDown(controller.dispose);
      await controller.initialize();

      controller.toggleSelection('system:curl');
      expect(controller.selectedIds, {'system:curl'});

      // First attempt fails -> canRetryInstall is true.
      service.failNextInstall = true;
      await controller.installSelected();
      expect(controller.canRetryInstall, isTrue);
      expect(controller.lastInstallResult?.isSuccess, isFalse);

      // Retry succeeds and triggers restart banner + cleanup panel.
      service.failNextInstall = false;
      await controller.retryLastInstall();
      expect(controller.lastInstallResult?.isSuccess, isTrue);
      expect(controller.showRestartBanner, isTrue);

      controller.dismissRestartBanner();
      expect(controller.showRestartBanner, isFalse);

      await controller.scanPostUpdateCleanup();
      expect(controller.cleanupOptions, isNotEmpty);
      await controller.runSelectedCleanup();
      expect(controller.lastCleanupResult?.isSuccess, isTrue);
    });
  });
}

class _FakeUpdateService implements UpdateService {
  _FakeUpdateService({
    required this.fresh,
    this.cached,
  });

  final UpdateCheckSnapshot? cached;
  final UpdateCheckSnapshot fresh;
  int checkCount = 0;
  bool failNextInstall = false;
  final List<UpdateHistoryEntry> _history = <UpdateHistoryEntry>[];

  @override
  Future<UpdateCheckSnapshot> checkForUpdates() async {
    checkCount++;
    return fresh;
  }

  @override
  Future<DateTime?> getLastCheckedAt() async => cached?.checkedAt;

  @override
  Future<UpdateCheckSnapshot?> loadCachedSnapshot() async => cached;

  @override
  Future<UpdateInstallResult> installUpdates(
    List<PendingUpdate> updates, {
    void Function(UpdateInstallProgress progress)? onProgress,
  }) async {
    onProgress?.call(
      const UpdateInstallProgress(
        phase: UpdateInstallPhase.installing,
        stepLabel: 'Installing…',
        completedSteps: 1,
        totalSteps: 1,
        logLines: ['Installing...'],
      ),
    );
    if (failNextInstall) {
      return UpdateInstallResult(
        outcome: UpdateHistoryOutcome.failed,
        targetedUpdates: updates,
        succeededIds: const [],
        failedIds: updates.map((u) => u.id).toList(),
        logs: const ['Locked'],
        completedAt: DateTime.utc(2026, 12, 21, 20),
        failureKind: UpdateFailureKind.lockedPackageSystem,
        errorMessage: 'Package system locked',
      );
    }
    return UpdateInstallResult(
      outcome: UpdateHistoryOutcome.success,
      targetedUpdates: updates,
      succeededIds: updates.map((u) => u.id).toList(),
      failedIds: const [],
      logs: const ['Done'],
      completedAt: DateTime.utc(2026, 12, 21, 20),
      rebootRequired: updates.any((u) => u.requiresRestart),
    );
  }

  @override
  Future<List<PostUpdateCleanupOption>> scanPostUpdateCleanup() async => const [
        PostUpdateCleanupOption(
          kind: PostUpdateCleanupKind.aptPackageCache,
          title: 'Leftover package downloads',
          description: 'APT cache',
          estimatedBytes: 1024,
          requiresAdmin: true,
          fromPrompt14: true,
          itemCount: 1,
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
      reclaimedBytesEstimate: 1024,
      logs: const ['Cleaned'],
      completedAt: DateTime.utc(2026, 12, 21, 20),
    );
  }

  @override
  Future<List<UpdateHistoryEntry>> loadHistory() async => _history;

  @override
  Future<void> requestSystemRestart() async {}
}
