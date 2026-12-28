import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/models/unified_index_models.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/scanner/enumeration_models.dart';
import 'package:storage_keeper/core/scanner/index_scan_coordinator.dart';
import 'package:storage_keeper/core/scanner/persistent_scan_service.dart';
import 'package:storage_keeper/core/scanner/scan_resource_profile.dart';
import 'package:storage_keeper/core/services/settings_service.dart';

void main() {
  group('ScanResourceProfile & ScanProfilePreferenceStore (SCN-24)', () {
    test('provides distinct lowPower, balanced, and maxSpeed configs', () {
      final low = ScanResourceProfileConfig.forProfile(
        ScanPerformanceProfile.lowPower,
        cpuCount: 8,
      );
      final balanced = ScanResourceProfileConfig.forProfile(
        ScanPerformanceProfile.balanced,
        cpuCount: 8,
      );
      final max = ScanResourceProfileConfig.forProfile(
        ScanPerformanceProfile.maxSpeed,
        cpuCount: 8,
      );

      expect(low.writerBatchSize, lessThan(balanced.writerBatchSize));
      expect(balanced.writerBatchSize, lessThan(max.writerBatchSize));
      expect(low.backgroundBatchDelay, greaterThan(Duration.zero));
      expect(balanced.backgroundBatchDelay, Duration.zero);
      expect(max.backgroundBatchDelay, Duration.zero);
      expect(
        low.workerCountFor(StorageMediaClass.nvme, cpuCount: 8),
        lessThan(balanced.workerCountFor(StorageMediaClass.nvme, cpuCount: 8)),
      );
      expect(
        balanced.workerCountFor(StorageMediaClass.nvme, cpuCount: 8),
        lessThanOrEqualTo(
          max.workerCountFor(StorageMediaClass.nvme, cpuCount: 8),
        ),
      );
    });

    test('persists profile preference with balanced as default', () async {
      final db = AppDatabase.openInMemory();
      addTearDown(db.close);
      final settings = DefaultSettingsService(SqliteSettingsRepository(db));
      final store = ScanProfilePreferenceStore(settings);

      expect(await store.load(), ScanPerformanceProfile.balanced);

      await store.save(ScanPerformanceProfile.lowPower);
      expect(await store.load(), ScanPerformanceProfile.lowPower);

      await store.save(ScanPerformanceProfile.maxSpeed);
      expect(await store.load(), ScanPerformanceProfile.maxSpeed);
    });
  });

  group('IndexScanCoordinator (SCN-07, SCN-08, SCN-21)', () {
    late Directory tempDir;
    late AppDatabase db;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('storium_coord_test_');
      db = AppDatabase.openInMemory();
    });

    tearDown(() async {
      db.close();
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'SCN-08: streams partial results during first scan clearly labelled not complete',
      () async {
        final subDir = Directory('${tempDir.path}/docs')..createSync();
        for (var i = 0; i < 40; i++) {
          File('${subDir.path}/file_$i.txt').writeAsStringSync('hello $i');
        }

        final coordinator = DefaultIndexScanCoordinator(database: db);
        final snapshots = await coordinator
            .openRoot(
              IndexScanCoordinatorRequest(
                rootPath: tempDir.path,
                streamingSnapshotInterval: Duration.zero,
                concurrencyOverride: 1,
              ),
            )
            .toList();

        expect(snapshots.length, greaterThanOrEqualTo(2));
        expect(snapshots.first.completeness, ScanCompletenessState.scanningPartial);
        expect(snapshots.first.isComplete, isFalse);
        expect(snapshots.first.isPartial, isTrue);
        expect(
          snapshots.first.completenessLabel.toLowerCase(),
          contains('not complete'),
        );

        final last = snapshots.last;
        expect(last.completeness, ScanCompletenessState.cachedComplete);
        expect(last.isComplete, isTrue);
        expect(last.isPartial, isFalse);
        expect(last.isStale, isFalse);
        expect(last.accounting?.entryCount, 40);
      },
    );

    test(
      'SCN-07: shows cached results immediately on startup and refreshes in background',
      () async {
        for (var i = 0; i < 10; i++) {
          File('${tempDir.path}/item_$i.bin').writeAsBytesSync(<int>[1, 2, 3]);
        }

        final firstCoordinator = DefaultIndexScanCoordinator(database: db);
        final firstRun = await firstCoordinator
            .openRoot(
              IndexScanCoordinatorRequest(
                rootPath: tempDir.path,
                concurrencyOverride: 1,
              ),
            )
            .toList();
        expect(firstRun.last.isComplete, isTrue);
        expect(firstRun.last.accounting?.entryCount, 10);

        // Add a new file between app sessions.
        File('${tempDir.path}/new_after_restart.bin')
            .writeAsBytesSync(<int>[4, 5, 6, 7]);

        final secondCoordinator = DefaultIndexScanCoordinator(database: db);
        final secondRun = await secondCoordinator
            .openRoot(
              IndexScanCoordinatorRequest(
                rootPath: tempDir.path,
                concurrencyOverride: 1,
              ),
            )
            .toList();

        expect(secondRun.length, greaterThanOrEqualTo(2));
        final immediate = secondRun.first;
        expect(immediate.completeness, ScanCompletenessState.cachedRefreshing);
        expect(immediate.hasCachedData, isTrue);
        expect(immediate.isRefreshing, isTrue);
        expect(immediate.accounting?.entryCount, 10);

        final refreshed = secondRun.last;
        expect(refreshed.completeness, ScanCompletenessState.cachedComplete);
        expect(refreshed.isComplete, isTrue);
        expect(refreshed.isRefreshing, isFalse);
        expect(refreshed.accounting?.entryCount, 11);
      },
    );

    test(
      'SCN-21: user-visible work pauses active background scan and resumes afterward',
      () async {
        final fakePersistent = _FakeControllablePersistentScanService();
        final coordinator = DefaultIndexScanCoordinator(
          database: db,
          persistentScanService: fakePersistent,
        );

        final stream = coordinator.openRoot(
          IndexScanCoordinatorRequest(rootPath: tempDir.path),
        );
        final events = <IndexScanSnapshot>[];
        final done = Completer<void>();
        stream.listen(events.add, onDone: done.complete);

        await fakePersistent.started.future;
        expect(fakePersistent.pauseCalls, 0);

        await coordinator.runUserVisibleTask(() async {
          expect(coordinator.hasActiveUserWork, isTrue);
          expect(fakePersistent.pauseCalls, 1);
          expect(fakePersistent.resumeCalls, 0);
        });

        expect(coordinator.hasActiveUserWork, isFalse);
        expect(fakePersistent.resumeCalls, 1);

        fakePersistent.complete();
        await done.future;
        expect(events, isNotEmpty);
      },
    );
  });
}

class _FakeControllablePersistentScanService implements PersistentScanService {
  final Completer<void> started = Completer<void>();
  final Completer<PersistentScanResult> _resultCompleter =
      Completer<PersistentScanResult>();
  final StreamController<PersistentScanProgress> _progress =
      StreamController<PersistentScanProgress>.broadcast();

  int pauseCalls = 0;
  int resumeCalls = 0;

  void complete() {
    if (!_resultCompleter.isCompleted) {
      _resultCompleter.complete(
        const PersistentScanResult(
          sessionId: 1,
          volumeId: 1,
          generation: 1,
          status: ScanSessionStatus.completed,
          coverageStatus: EnumerationCoverageStatus.complete,
          isStale: false,
          isVolumeOffline: false,
          filesDiscovered: 0,
          dirsDiscovered: 0,
          writtenEntries: 0,
          prunedEntries: 0,
          markedStaleEntries: 0,
          errorCount: 0,
          skippedCount: 0,
          elapsedMs: 1,
        ),
      );
      _progress.close();
    }
  }

  @override
  Future<List<IndexScanSession>> listIncompleteSessions() async =>
      const <IndexScanSession>[];

  @override
  Future<PersistentScanHandle> resumeScan(
    int sessionId, {
    PersistentScanOptions options = const PersistentScanOptions(),
  }) {
    throw UnimplementedError();
  }

  @override
  Future<PersistentScanHandle> startScan(PersistentScanRequest request) async {
    if (!started.isCompleted) {
      started.complete();
    }
    return _FakeHandle(this);
  }
}

class _FakeHandle implements PersistentScanHandle {
  _FakeHandle(this._service);

  final _FakeControllablePersistentScanService _service;

  @override
  Future<void> cancel() async => _service.complete();

  @override
  int get generation => 1;

  @override
  Future<void> pause() async {
    _service.pauseCalls++;
  }

  @override
  Stream<PersistentScanProgress> get progress => _service._progress.stream;

  @override
  Future<PersistentScanResult> get result => _service._resultCompleter.future;

  @override
  Future<void> resume() async {
    _service.resumeCalls++;
  }

  @override
  int get sessionId => 1;

  @override
  int get volumeId => 1;
}
