import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/models/protected_location_entry.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/protected_locations_repository.dart';
import 'package:storage_keeper/core/database/repositories/scan_cache_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/services/safe_trash_file_system.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/cleanup/domain/cleanup_models.dart';
import 'package:storage_keeper/features/cleanup/domain/cleanup_service.dart';
import 'package:storage_keeper/features/cleanup/domain/duplicate_models.dart';
import 'package:storage_keeper/features/cleanup/domain/duplicate_service.dart';
import 'package:storage_keeper/features/storage/data/local_smart_cleanup_service.dart';
import 'package:storage_keeper/features/storage/domain/smart_cleanup_models.dart';

class _FakeCleanupService implements CleanupService {
  _FakeCleanupService(this.categories);

  final List<CleanupCategory> categories;

  @override
  Future<CleanupScanResult> scanCategories() async {
    return CleanupScanResult(
      categories: categories,
      scannedAt: DateTime.now().toUtc(),
    );
  }

  @override
  Future<CleanupExecutionResult> cleanSelected({
    required List<CleanupCategory> categories,
    required bool dryRun,
  }) async {
    throw UnimplementedError();
  }

  @override
  Future<CleanupUndoResult> undoCleanup(CleanupExecutionResult result) async {
    throw UnimplementedError();
  }
}

class _FakeDuplicateService implements DuplicateService {
  _FakeDuplicateService(this.result);

  final DuplicateScanResult result;

  @override
  Future<DuplicateScanResult> scanDuplicates({
    String? rootPath,
    int similarityPercent = 92,
  }) async {
    return result;
  }

  @override
  List<DuplicateGroup> regroupSimilarPhotos({
    required List<PhotoFingerprint> photoFingerprints,
    required Set<String> excludedExactPaths,
    required int similarityPercent,
  }) =>
      const <DuplicateGroup>[];

  @override
  Future<Uint8List?> loadThumbnail(String filePath) async => null;

  @override
  Future<bool> showInFolder(String filePath) async => true;

  @override
  Future<CleanupExecutionResult> moveToSafeTrash(List<String> paths) async {
    throw UnimplementedError();
  }

  @override
  Future<CleanupUndoResult> undoSafeTrash(CleanupExecutionResult result) async {
    throw UnimplementedError();
  }
}

void main() {
  late Directory tempDir;
  late Directory rootDir;
  late Directory holdingDir;
  late AppDatabase database;
  late SqliteProtectedLocationsRepository protectedRepo;
  late DefaultSafeTrashService safeTrashService;
  late DefaultSettingsService settingsService;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('storium_smart_cleanup_');
    rootDir = Directory('${tempDir.path}/home')..createSync(recursive: true);
    holdingDir = Directory('${tempDir.path}/holding')
      ..createSync(recursive: true);

    database = AppDatabase.openInMemory();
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
  });

  tearDown(() async {
    database.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('classifies Regenerable, Needs review, and Protected groups accurately',
      () async {
    // Regenerable: verified cache item + build output folder.
    final cacheFile = File('${rootDir.path}/cache.tmp')
      ..writeAsBytesSync(List<int>.filled(4096, 1));
    final nodeModules = Directory('${rootDir.path}/app/node_modules')
      ..createSync(recursive: true);
    File('${nodeModules.path}/pkg.js')
        .writeAsBytesSync(List<int>.filled(2048, 2));

    // Needs review: large file, old download, and duplicate pair.
    final largeFile = File('${rootDir.path}/movie.iso')
      ..writeAsBytesSync(List<int>.filled(2048, 3));
    final oldDownload = File('${rootDir.path}/Downloads/installer.deb')
      ..createSync(recursive: true)
      ..writeAsBytesSync(List<int>.filled(512, 4));
    // Set modified & accessed to 150 days ago (relatime-like equal timestamps).
    final oldDate = DateTime.now().toUtc().subtract(const Duration(days: 150));
    Process.runSync(
      'touch',
      <String>['-d', oldDate.toIso8601String(), oldDownload.path],
    );

    // Old modified file that was recently opened -> must NOT be treated as old/unused.
    final recentlyOpenedOldFile = File('${rootDir.path}/Downloads/manual.pdf')
      ..createSync(recursive: true)
      ..writeAsBytesSync(List<int>.filled(512, 5));
    Process.runSync(
      'touch',
      <String>['-m', '-d', oldDate.toIso8601String(), recentlyOpenedOldFile.path],
    );
    Process.runSync(
      'touch',
      <String>['-a', '-d', DateTime.now().toUtc().toIso8601String(), recentlyOpenedOldFile.path],
    );

    final dupKeep = File('${rootDir.path}/photo_a.jpg')
      ..writeAsBytesSync(List<int>.filled(1024, 6));
    final dupExtra = File('${rootDir.path}/photo_b.jpg')
      ..writeAsBytesSync(List<int>.filled(1024, 6));

    // Protected: source code + user-protected folder.
    final sourceFile = File('${rootDir.path}/app/main.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync('void main() {}');
    final protectedDir = Directory('${rootDir.path}/Important')
      ..createSync(recursive: true);
    File('${protectedDir.path}/secret.txt').writeAsStringSync('keep');
    await protectedRepo.upsert(
      ProtectedLocationEntry(
        path: protectedDir.path,
        label: 'Important',
        reason: 'User protected',
        createdAt: DateTime.now().toUtc(),
      ),
    );

    final cleanupService = _FakeCleanupService([
      CleanupCategory(
        id: CleanupCategoryId.userCaches,
        title: 'App caches',
        explanation: 'Temporary app caches.',
        requiresAdmin: false,
        items: [
          CleanupItem(
            path: cacheFile.path,
            name: 'cache.tmp',
            sizeBytes: 4096,
          ),
        ],
        totalBytes: 4096,
      ),
    ]);

    final duplicateService = _FakeDuplicateService(
      DuplicateScanResult(
        rootPath: rootDir.path,
        scannedFilesCount: 2,
        scannedPhotosCount: 2,
        exactGroups: [
          DuplicateGroup(
            id: 'dup-1',
            kind: DuplicateKind.exact,
            suggestedKeepPath: dupKeep.path,
            similarityPercent: 100,
            items: [
              DuplicateItem(
                path: dupKeep.path,
                name: 'photo_a.jpg',
                folderPath: rootDir.path,
                sizeBytes: 1024,
                modifiedAt: DateTime.now().toUtc(),
                isImage: true,
              ),
              DuplicateItem(
                path: dupExtra.path,
                name: 'photo_b.jpg',
                folderPath: rootDir.path,
                sizeBytes: 1024,
                modifiedAt: DateTime.now().toUtc(),
                isImage: true,
              ),
            ],
          ),
        ],
        similarPhotoGroups: const <DuplicateGroup>[],
        photoFingerprints: const <PhotoFingerprint>[],
        excludedExactPaths: const <String>{},
        similarityPercent: 92,
        scanDuration: const Duration(milliseconds: 10),
        scannedAt: DateTime.now().toUtc(),
      ),
    );

    final service = LocalSmartCleanupService(
      safeTrashService: safeTrashService,
      cleanupService: cleanupService,
      duplicateService: duplicateService,
      scanCacheRepository: SqliteScanCacheRepository(database),
      protectedLocationsRepository: protectedRepo,
      settingsService: settingsService,
    );

    final result = await service.scan(
      rootPath: rootDir.path,
      largeFileThresholdBytes: 1500,
    );

    final regen = result.itemsForGroup(SmartCleanupGroup.regenerable);
    expect(regen.map((e) => e.path), containsAll([cacheFile.path, nodeModules.path]));

    final review = result.itemsForGroup(SmartCleanupGroup.needsReview);
    expect(
      review.map((e) => e.path),
      containsAll([largeFile.path, oldDownload.path, dupKeep.path, dupExtra.path]),
    );
    // Recently opened file with old mtime must NOT be flagged as unused/old.
    expect(review.map((e) => e.path), isNot(contains(recentlyOpenedOldFile.path)));

    // Old download with equal atime/mtime must explicitly say we are unsure.
    final oldItem = review.firstWhere((e) => e.path == oldDownload.path);
    expect(oldItem.lastOpenedStatus, LastOpenedStatus.uncertain);
    expect(oldItem.detailNote, contains('uncertain'));

    final protected = result.itemsForGroup(SmartCleanupGroup.protected);
    expect(
      protected.map((e) => e.path),
      containsAll([sourceFile.path, protectedDir.path]),
    );
    expect(protected.every((e) => !e.isSelectable), isTrue);

    // Move to Recovery skips protected items and supports undo.
    final moveResult = await service.moveToRecovery([
      ...protected,
      regen.firstWhere((e) => e.path == cacheFile.path),
    ]);
    expect(moveResult.movedCount, 1);
    expect(moveResult.movedPaths, [cacheFile.path]);
    expect(cacheFile.existsSync(), isFalse);
    expect(sourceFile.existsSync(), isTrue);

    final restored = await service.undoMove(moveResult.trashEntryIds);
    expect(restored, 1);
    expect(cacheFile.existsSync(), isTrue);
  });
}
