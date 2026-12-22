import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/dashboard/data/disk_space_provider.dart';
import 'package:storage_keeper/features/dashboard/data/folder_watcher.dart';
import 'package:storage_keeper/features/dashboard/data/isolate_storage_scanner.dart';
import 'package:storage_keeper/features/dashboard/data/scan_checkpoint.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_category.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_scan_models.dart';

class _FakeDiskSpaceProvider implements DiskSpaceProvider {
  const _FakeDiskSpaceProvider(this.stats);

  final DiskVolumeStats stats;

  @override
  Future<DiskVolumeStats> getVolumeStats(String path) async => stats;
}

void main() {
  group('IsolateStorageScanner', () {
    late AppDatabase database;
    late SqliteScanCacheRepository scanCacheRepository;
    late SqliteScanSnapshotsRepository scanSnapshotsRepository;
    late SqliteProtectedLocationsRepository protectedLocationsRepository;
    late DefaultSettingsService settingsService;
    late Directory tempDir;

    setUp(() async {
      database = AppDatabase.openInMemory();
      scanCacheRepository = SqliteScanCacheRepository(database);
      scanSnapshotsRepository = SqliteScanSnapshotsRepository(database);
      protectedLocationsRepository = SqliteProtectedLocationsRepository(database);
      settingsService = DefaultSettingsService(
        SqliteSettingsRepository(database),
      );
      tempDir = await Directory.systemTemp.createTemp('storium_scan_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
      database.close();
    });

    test('scans in background, categorizes files, aggregates folders, and caches', () async {
      final pictures = Directory('${tempDir.path}/Pictures')..createSync();
      final downloads = Directory('${tempDir.path}/Downloads')..createSync();
      final cacheDir = Directory('${tempDir.path}/.cache')..createSync();

      File('${pictures.path}/photo.png').writeAsBytesSync(List<int>.filled(400, 1));
      File('${pictures.path}/clip.mp4').writeAsBytesSync(List<int>.filled(600, 2));
      File('${downloads.path}/song.mp3').writeAsBytesSync(List<int>.filled(200, 3));
      File('${downloads.path}/doc.pdf').writeAsBytesSync(List<int>.filled(300, 4));
      File('${downloads.path}/bundle.zip').writeAsBytesSync(List<int>.filled(500, 5));
      File('${downloads.path}/unknown.custom').writeAsBytesSync(List<int>.filled(50, 6));
      File('${cacheDir.path}/blob.dat').writeAsBytesSync(List<int>.filled(250, 7));

      const volumeStats = DiskVolumeStats(
        totalBytes: 1000000,
        usedBytes: 400000,
        freeBytes: 600000,
        mountPath: '/home',
      );

      final scanner = IsolateStorageScanner(
        scanCacheRepository: scanCacheRepository,
        settingsService: settingsService,
        diskSpaceProvider: const _FakeDiskSpaceProvider(volumeStats),
        defaultRootPath: tempDir.path,
      );

      expect(await scanner.loadCachedSnapshot(), isNull);

      final session = scanner.startScan();
      final progressEvents = <ScanProgress>[];
      final sub = session.progress.listen(progressEvents.add);

      final snapshot = await session.result;
      await sub.cancel();

      expect(snapshot.isFromCache, isFalse);
      expect(snapshot.totalFiles, 7);
      expect(snapshot.totalScannedBytes, 2300);
      expect(snapshot.volumeStats.totalBytes, 1000000);
      expect(snapshot.volumeStats.usedBytes, 400000);
      expect(snapshot.volumeStats.freeBytes, 600000);
      expect(progressEvents.last.isComplete, isTrue);

      final byCategory = {
        for (final item in snapshot.categories) item.category: item,
      };
      expect(byCategory[StorageCategory.images]?.bytes, 400);
      expect(byCategory[StorageCategory.videos]?.bytes, 600);
      expect(byCategory[StorageCategory.audio]?.bytes, 200);
      expect(byCategory[StorageCategory.documents]?.bytes, 300);
      expect(byCategory[StorageCategory.archives]?.bytes, 500);
      expect(byCategory[StorageCategory.appsAndCaches]?.bytes, 250);
      expect(byCategory[StorageCategory.other]?.bytes, 50);

      expect(snapshot.biggestFolders.length, 3);
      expect(snapshot.biggestFolders[0].name, 'Downloads');
      expect(snapshot.biggestFolders[0].bytes, 1050);
      expect(snapshot.biggestFolders[1].name, 'Pictures');
      expect(snapshot.biggestFolders[1].bytes, 1000);
      expect(snapshot.biggestFolders[2].name, '.cache');
      expect(snapshot.biggestFolders[2].bytes, 250);

      final cachedEntries = await scanCacheRepository.getAll();
      expect(cachedEntries.length, 7);

      final cachedSnapshot = await scanner.loadCachedSnapshot();
      expect(cachedSnapshot, isNotNull);
      expect(cachedSnapshot!.isFromCache, isTrue);
      expect(cachedSnapshot.totalFiles, 7);
      expect(cachedSnapshot.totalScannedBytes, 2300);
      expect(cachedSnapshot.volumeStats.freeBytes, 600000);
      expect(cachedSnapshot.biggestFolders.first.name, 'Downloads');
    });

    test('supports cooperative cancellation without overwriting cache', () async {
      for (var d = 0; d < 20; d++) {
        final dir = Directory('${tempDir.path}/dir_$d')..createSync();
        for (var f = 0; f < 30; f++) {
          File('${dir.path}/file_$f.txt').writeAsBytesSync(const <int>[1, 2, 3]);
        }
      }

      const volumeStats = DiskVolumeStats(
        totalBytes: 500000,
        usedBytes: 100000,
        freeBytes: 400000,
        mountPath: '/home',
      );

      final scanner = IsolateStorageScanner(
        scanCacheRepository: scanCacheRepository,
        settingsService: settingsService,
        diskSpaceProvider: const _FakeDiskSpaceProvider(volumeStats),
        defaultRootPath: tempDir.path,
      );

      final session = scanner.startScan();
      await session.cancel();

      await expectLater(session.result, throwsA(isA<ScanCancelledException>()));
      expect(await scanner.loadCachedSnapshot(), isNull);
    });

    test('performs mtime-based incremental scan and supports full rescan', () async {
      final docs = Directory('${tempDir.path}/Documents')..createSync();
      final f1 = File('${docs.path}/a.pdf')..writeAsBytesSync(List<int>.filled(100, 1));
      final f2 = File('${docs.path}/b.pdf')..writeAsBytesSync(List<int>.filled(200, 2));
      final f3 = File('${docs.path}/c.txt')..writeAsBytesSync(List<int>.filled(300, 3));

      const volumeStats = DiskVolumeStats(
        totalBytes: 1000000,
        usedBytes: 400000,
        freeBytes: 600000,
        mountPath: '/home',
      );

      final firstScanner = IsolateStorageScanner(
        scanCacheRepository: scanCacheRepository,
        settingsService: settingsService,
        scanSnapshotsRepository: scanSnapshotsRepository,
        protectedLocationsRepository: protectedLocationsRepository,
        diskSpaceProvider: const _FakeDiskSpaceProvider(volumeStats),
        defaultRootPath: tempDir.path,
      );

      final first = await firstScanner.startScan().result;
      await firstScanner.dispose();
      expect(first.totalFiles, 3);
      expect(first.totalScannedBytes, 600);
      expect(first.isIncremental, isFalse);

      // Modify f1, delete f3, add f4.
      f1.writeAsBytesSync(List<int>.filled(150, 9));
      f1.setLastModifiedSync(DateTime.now().toUtc().add(const Duration(seconds: 5)));
      f3.deleteSync();
      File('${docs.path}/d.png').writeAsBytesSync(List<int>.filled(400, 4));
      expect(f2.existsSync(), isTrue);

      // New scanner instance (simulating app restart without active watcher).
      final secondScanner = IsolateStorageScanner(
        scanCacheRepository: scanCacheRepository,
        settingsService: settingsService,
        scanSnapshotsRepository: scanSnapshotsRepository,
        protectedLocationsRepository: protectedLocationsRepository,
        diskSpaceProvider: const _FakeDiskSpaceProvider(volumeStats),
        defaultRootPath: tempDir.path,
      );

      final incremental = await secondScanner.startScan().result;
      expect(incremental.isIncremental, isTrue);
      expect(incremental.totalFiles, 3);
      expect(incremental.totalScannedBytes, 750);
      expect(incremental.changedFilesCount, 3); // 1 modified + 1 added + 1 deleted

      // Full rescan option resets incremental flag and rebuilds cache cleanly.
      final full = await secondScanner.startScan(forceFullRescan: true).result;
      await secondScanner.dispose();
      expect(full.isIncremental, isFalse);
      expect(full.totalFiles, 3);
      expect(full.totalScannedBytes, 750);
    });

    test('uses folder watcher for zero-change and dirty-dir incremental scans', () async {
      final pics = Directory('${tempDir.path}/Pictures')..createSync();
      File('${pics.path}/one.png').writeAsBytesSync(List<int>.filled(250, 1));

      const volumeStats = DiskVolumeStats(
        totalBytes: 1000000,
        usedBytes: 400000,
        freeBytes: 600000,
        mountPath: '/home',
      );

      final watcher = LocalFolderWatcher();
      final scanner = IsolateStorageScanner(
        scanCacheRepository: scanCacheRepository,
        settingsService: settingsService,
        folderWatcher: watcher,
        diskSpaceProvider: const _FakeDiskSpaceProvider(volumeStats),
        defaultRootPath: tempDir.path,
      );

      final first = await scanner.startScan().result;
      expect(first.totalFiles, 1);

      // Allow recursive inotify watches to attach.
      await Future<void>.delayed(const Duration(milliseconds: 250));

      // Zero-change fast path.
      final noChange = await scanner.startScan().result;
      expect(noChange.isIncremental, isTrue);
      expect(noChange.changedFilesCount, 0);
      expect(noChange.totalFiles, 1);

      // Create a new file and let inotify deliver the event.
      expect(watcher.isWatching, isTrue);
      File('${pics.path}/two.png').writeAsBytesSync(List<int>.filled(350, 2));
      await Future<void>.delayed(const Duration(milliseconds: 100));

      final dirtyScan = await scanner.startScan().result;
      await scanner.dispose();
      expect(dirtyScan.isIncremental, isTrue);
      expect(dirtyScan.totalFiles, 2);
      expect(dirtyScan.totalScannedBytes, 600);
      expect(dirtyScan.changedFilesCount, greaterThanOrEqualTo(1));
    });

    test('supports pause and resume mid-scan', () async {
      for (var d = 0; d < 10; d++) {
        final dir = Directory('${tempDir.path}/dir_$d')..createSync();
        for (var f = 0; f < 30; f++) {
          File('${dir.path}/file_$f.txt').writeAsBytesSync(const <int>[1, 2, 3]);
        }
      }

      const volumeStats = DiskVolumeStats(
        totalBytes: 500000,
        usedBytes: 100000,
        freeBytes: 400000,
        mountPath: '/home',
      );

      final scanner = IsolateStorageScanner(
        scanCacheRepository: scanCacheRepository,
        settingsService: settingsService,
        diskSpaceProvider: const _FakeDiskSpaceProvider(volumeStats),
        defaultRootPath: tempDir.path,
      );

      final session = scanner.startScan();
      final pausedSeen = <bool>[];
      final sub = session.progress.listen((p) {
        if (p.isPaused) {
          pausedSeen.add(true);
        }
      });

      await session.pause();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      await session.resume();

      final snapshot = await session.result;
      await sub.cancel();
      await scanner.dispose();

      expect(snapshot.totalFiles, 300);
      expect(snapshot.totalScannedBytes, 900);
      expect(pausedSeen, isNotEmpty);
    });

    test('resumes from persisted checkpoint after mid-scan interruption', () async {
      final dirA = Directory('${tempDir.path}/A')..createSync();
      final dirB = Directory('${tempDir.path}/B')..createSync();
      File('${dirA.path}/a.txt').writeAsBytesSync(List<int>.filled(100, 1));
      File('${dirB.path}/b.txt').writeAsBytesSync(List<int>.filled(200, 2));

      // Simulate dirA already flushed to scan_cache and dirB pending in checkpoint.
      final now = DateTime.now().toUtc();
      await scanCacheRepository.upsert(
        ScanCacheEntry(
          path: '${dirA.path}/a.txt',
          sizeBytes: 100,
          modifiedAt: File('${dirA.path}/a.txt').lastModifiedSync().toUtc(),
          category: StorageCategory.documents.storageKey,
          scannedAt: now,
        ),
      );
      await settingsService.setString(
        'dashboard_scan_checkpoint',
        ScanCheckpoint(
          rootPath: tempDir.path,
          pendingDirs: <String>[dirB.path],
          scannedFiles: 1,
          scannedBytes: 100,
          changedFilesCount: 1,
          isFullRescan: false,
          startedAtUtc: now,
        ).toJsonString(),
      );

      const volumeStats = DiskVolumeStats(
        totalBytes: 500000,
        usedBytes: 100000,
        freeBytes: 400000,
        mountPath: '/home',
      );

      final scanner = IsolateStorageScanner(
        scanCacheRepository: scanCacheRepository,
        settingsService: settingsService,
        diskSpaceProvider: const _FakeDiskSpaceProvider(volumeStats),
        defaultRootPath: tempDir.path,
      );

      expect(await scanner.hasInterruptedScan(), isTrue);

      final snapshot = await scanner.startScan().result;
      await scanner.dispose();

      expect(await scanner.hasInterruptedScan(), isFalse);
      expect(snapshot.totalFiles, 2);
      expect(snapshot.totalScannedBytes, 300);
    });

    test('saves lightweight category and folder snapshots and skips protected locations', () async {
      final pictures = Directory('${tempDir.path}/Pictures')..createSync();
      final secret = Directory('${tempDir.path}/SecretVault')..createSync();
      File('${pictures.path}/pic.png').writeAsBytesSync(List<int>.filled(500, 1));
      File('${secret.path}/private.key').writeAsBytesSync(List<int>.filled(999, 2));

      await protectedLocationsRepository.upsert(
        ProtectedLocationEntry(
          path: secret.path,
          label: 'Secret Vault',
          createdAt: DateTime.now().toUtc(),
        ),
      );

      const volumeStats = DiskVolumeStats(
        totalBytes: 1000000,
        usedBytes: 400000,
        freeBytes: 600000,
        mountPath: '/home',
      );

      final scanner = IsolateStorageScanner(
        scanCacheRepository: scanCacheRepository,
        settingsService: settingsService,
        scanSnapshotsRepository: scanSnapshotsRepository,
        protectedLocationsRepository: protectedLocationsRepository,
        diskSpaceProvider: const _FakeDiskSpaceProvider(volumeStats),
        defaultRootPath: tempDir.path,
      );

      final snapshot = await scanner.startScan().result;
      await scanner.dispose();

      // SecretVault must be skipped.
      expect(snapshot.totalFiles, 1);
      expect(snapshot.totalScannedBytes, 500);
      expect(await scanCacheRepository.getByPath('${secret.path}/private.key'), isNull);

      // Lightweight daily snapshots must be persisted for root and Pictures only.
      final utc = snapshot.scannedAt.toUtc();
      final dateStr =
          '${utc.year.toString().padLeft(4, '0')}-'
          '${utc.month.toString().padLeft(2, '0')}-'
          '${utc.day.toString().padLeft(2, '0')}';
      final saved = await scanSnapshotsRepository.getByDate(dateStr);
      expect(saved.length, 2);
      final rootSnap = saved.firstWhere((s) => s.folderPath == tempDir.path);
      expect(rootSnap.totalBytes, 500);
      expect(rootSnap.fileCount, 1);
      final breakdown = jsonDecode(rootSnap.categoryBreakdownJson!) as Map<String, dynamic>;
      expect((breakdown['images'] as Map<String, dynamic>)['bytes'], 500);
      expect(saved.any((s) => s.folderPath == secret.path), isFalse);
    });
  });
}
