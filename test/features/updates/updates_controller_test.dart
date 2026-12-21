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

  @override
  Future<UpdateCheckSnapshot> checkForUpdates() async {
    checkCount++;
    return fresh;
  }

  @override
  Future<DateTime?> getLastCheckedAt() async => cached?.checkedAt;

  @override
  Future<UpdateCheckSnapshot?> loadCachedSnapshot() async => cached;
}
