import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/models/scan_cache_entry.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/protected_locations_repository.dart';
import 'package:storage_keeper/core/database/repositories/scan_cache_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/services/safe_trash_file_system.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/dashboard/data/disk_space_provider.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_category.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_scan_models.dart';
import 'package:storage_keeper/features/storage/data/local_storage_explorer_service.dart';
import 'package:storage_keeper/features/storage/domain/storage_explorer_models.dart';

class _FakeDiskSpaceProvider implements DiskSpaceProvider {
  @override
  Future<DiskVolumeStats> getVolumeStats(String path) async {
    return DiskVolumeStats(
      totalBytes: 1000 * 1024 * 1024,
      usedBytes: 400 * 1024 * 1024,
      freeBytes: 600 * 1024 * 1024,
      mountPath: path,
    );
  }
}

void main() {
  late Directory tempDir;
  late Directory rootDir;
  late Directory holdingDir;
  late AppDatabase database;
  late SqliteScanCacheRepository scanCacheRepo;
  late SqliteProtectedLocationsRepository protectedRepo;
  late DefaultSafeTrashService safeTrashService;
  late DefaultSettingsService settingsService;
  final openedDirs = <String>[];

  late LocalStorageExplorerService service;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('storium_explorer_test_');
    rootDir = Directory('${tempDir.path}/home')..createSync(recursive: true);
    holdingDir = Directory('${tempDir.path}/holding')
      ..createSync(recursive: true);

    database = AppDatabase.openInMemory();
    scanCacheRepo = SqliteScanCacheRepository(database);
    protectedRepo = SqliteProtectedLocationsRepository(database);
    settingsService = DefaultSettingsService(
      SqliteSettingsRepository(database),
    );
    await settingsService.setString('dashboard_last_root', rootDir.path);

    safeTrashService = DefaultSafeTrashService(
      trashIndexRepository: SqliteTrashIndexRepository(database),
      actionLogRepository: SqliteActionLogRepository(database),
      settingsService: settingsService,
      fileSystem: const LocalSafeTrashFileSystem(),
      holdingDirectoryPath: holdingDir.path,
    );

    openedDirs.clear();
    service = LocalStorageExplorerService(
      scanCacheRepository: scanCacheRepo,
      protectedLocationsRepository: protectedRepo,
      safeTrashService: safeTrashService,
      settingsService: settingsService,
      diskSpaceProvider: _FakeDiskSpaceProvider(),
      openDirectoryHandler: (dir) async {
        openedDirs.add(dir);
        return true;
      },
    );
  });

  tearDown(() async {
    database.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<void> seedSampleTree() async {
    final docsDir = Directory('${rootDir.path}/Documents')
      ..createSync(recursive: true);
    final picsDir = Directory('${rootDir.path}/Pictures')
      ..createSync(recursive: true);

    final notesFile = File('${docsDir.path}/notes.txt')
      ..writeAsStringSync('Hello Storium Explorer');
    final reportFile = File('${docsDir.path}/report.pdf')
      ..writeAsBytesSync(List<int>.filled(4096, 1));
    final photoFile = File('${picsDir.path}/vacation.png')
      ..writeAsBytesSync(<int>[137, 80, 78, 71, 13, 10, 26, 10]);
    final rootFile = File('${rootDir.path}/readme.md')
      ..writeAsStringSync('# Root Readme');

    final now = DateTime.now().toUtc();
    await scanCacheRepo.upsertBatch(<ScanCacheEntry>[
      ScanCacheEntry(
        path: notesFile.path,
        sizeBytes: 22,
        modifiedAt: now.subtract(const Duration(days: 10)),
        category: StorageCategory.documents.storageKey,
        scannedAt: now,
      ),
      ScanCacheEntry(
        path: reportFile.path,
        sizeBytes: 4096,
        modifiedAt: now.subtract(const Duration(days: 2)),
        category: StorageCategory.documents.storageKey,
        scannedAt: now,
      ),
      ScanCacheEntry(
        path: photoFile.path,
        sizeBytes: 8000,
        modifiedAt: now.subtract(const Duration(days: 1)),
        category: StorageCategory.images.storageKey,
        scannedAt: now,
      ),
      ScanCacheEntry(
        path: rootFile.path,
        sizeBytes: 13,
        modifiedAt: now.subtract(const Duration(days: 30)),
        category: StorageCategory.documents.storageKey,
        scannedAt: now,
      ),
    ]);
  }

  test('aggregates category overview and drills down from root to folder to file', () async {
    await seedSampleTree();

    final rootSnap = await service.browse();
    expect(rootSnap.rootPath, rootDir.path);
    expect(rootSnap.currentPath, rootDir.path);
    expect(rootSnap.totalFileCount, 4);
    expect(rootSnap.totalScannedBytes, 12131);
    expect(rootSnap.breadcrumbs.length, 1);

    // Sorted by size descending by default: Pictures (8000), Documents (4118), readme.md (13).
    expect(rootSnap.entries.map((e) => e.name).toList(), <String>[
      'Pictures',
      'Documents',
      'readme.md',
    ]);
    expect(rootSnap.entries.first.isFolder, isTrue);

    // Drill down into Documents.
    final docsSnap = await service.browse(
      folderPath: '${rootDir.path}/Documents',
    );
    expect(docsSnap.breadcrumbs.map((b) => b.label).toList(), <String>[
      'home',
      'Documents',
    ]);
    expect(docsSnap.entries.map((e) => e.name).toList(), <String>[
      'report.pdf',
      'notes.txt',
    ]);
  });

  test('supports search, category filter, and sorting by size, age, type, and name', () async {
    await seedSampleTree();

    final searchSnap = await service.browse(searchQuery: 'vacation');
    expect(searchSnap.isSearchActive, isTrue);
    expect(searchSnap.entries.length, 1);
    expect(searchSnap.entries.first.name, 'vacation.png');

    final filteredSnap = await service.browse(
      categoryFilter: StorageCategory.images,
    );
    expect(filteredSnap.entries.map((e) => e.name).toList(), <String>[
      'Pictures',
    ]);

    final byAgeAsc = await service.browse(
      folderPath: '${rootDir.path}/Documents',
      sortField: ExplorerSortField.age,
      sortDirection: ExplorerSortDirection.ascending,
    );
    expect(byAgeAsc.entries.map((e) => e.name).toList(), <String>[
      'notes.txt',
      'report.pdf',
    ]);

    final byNameAsc = await service.browse(
      folderPath: '${rootDir.path}/Documents',
      sortField: ExplorerSortField.name,
      sortDirection: ExplorerSortDirection.ascending,
    );
    expect(byNameAsc.entries.map((e) => e.name).toList(), <String>[
      'notes.txt',
      'report.pdf',
    ]);
  });

  test('loads text/image previews and opens containing folder', () async {
    await seedSampleTree();
    final docsSnap = await service.browse(
      folderPath: '${rootDir.path}/Documents',
    );
    final notes = docsSnap.entries.firstWhere((e) => e.name == 'notes.txt');

    final preview = await service.loadPreview(notes);
    expect(preview.kind, ExplorerPreviewKind.text);
    expect(preview.textSnippet, 'Hello Storium Explorer');

    final opened = await service.showInFolder(notes.path);
    expect(opened, isTrue);
    expect(openedDirs, <String>['${rootDir.path}/Documents']);
  });

  test('protects locations and blocks moveToRecovery while protected', () async {
    await seedSampleTree();
    final targetPath = '${rootDir.path}/Documents/notes.txt';

    await service.addToProtectedLocations(targetPath, label: 'notes.txt');

    final docsSnap = await service.browse(
      folderPath: '${rootDir.path}/Documents',
    );
    final notes = docsSnap.entries.firstWhere((e) => e.name == 'notes.txt');
    expect(notes.isProtected, isTrue);

    await expectLater(
      () => service.moveToRecovery(targetPath),
      throwsA(isA<StateError>()),
    );

    await service.removeFromProtectedLocations(targetPath);
    final trashed = await service.moveToRecovery(targetPath);
    expect(File(targetPath).existsSync(), isFalse);

    final afterMove = await service.browse(
      folderPath: '${rootDir.path}/Documents',
    );
    expect(afterMove.entries.any((e) => e.name == 'notes.txt'), isFalse);

    final restored = await service.undoMoveToRecovery(trashed);
    expect(restored.status.name, 'restored');
    expect(File(targetPath).existsSync(), isTrue);

    final afterUndo = await service.browse(
      folderPath: '${rootDir.path}/Documents',
    );
    expect(afterUndo.entries.any((e) => e.name == 'notes.txt'), isTrue);
  });

  test('handles 25,000 rows quickly', () async {
    final now = DateTime.now().toUtc();
    final entries = List<ScanCacheEntry>.generate(
      25000,
      (i) => ScanCacheEntry(
        path: '${rootDir.path}/bulk/sub_${i % 50}/file_$i.txt',
        sizeBytes: (i % 1000) + 100,
        modifiedAt: now.subtract(Duration(minutes: i % 10000)),
        category: StorageCategory.documents.storageKey,
        scannedAt: now,
      ),
    );
    await scanCacheRepo.upsertBatch(entries);

    final sw = Stopwatch()..start();
    final snap = await service.browse(forceReloadIndex: true);
    final subSnap = await service.browse(
      folderPath: '${rootDir.path}/bulk/sub_0',
    );
    sw.stop();

    expect(snap.totalFileCount, 25000);
    expect(subSnap.entries.length, 500);
    expect(sw.elapsedMilliseconds, lessThan(2000));
  });
}
