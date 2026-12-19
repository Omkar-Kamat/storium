import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/dashboard/data/disk_space_provider.dart';
import 'package:storage_keeper/features/dashboard/data/isolate_storage_scanner.dart';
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
    late DefaultSettingsService settingsService;
    late Directory tempDir;

    setUp(() async {
      database = AppDatabase.openInMemory();
      scanCacheRepository = SqliteScanCacheRepository(database);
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
  });
}
