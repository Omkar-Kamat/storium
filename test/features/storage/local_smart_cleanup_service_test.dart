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
import 'package:storage_keeper/features/dashboard/data/disk_space_provider.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_scan_models.dart';
import 'package:storage_keeper/features/storage/data/active_runtime_detector.dart';
import 'package:storage_keeper/features/storage/data/app_aware_cleanup_catalog.dart';
import 'package:storage_keeper/features/storage/data/local_smart_cleanup_service.dart';
import 'package:storage_keeper/features/storage/domain/smart_cleanup_models.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';
import 'package:storage_keeper/features/updates/domain/update_service.dart';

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

  test(
    'CLN-01 to CLN-10: app-aware caches/state, installers/temp, abandoned data, active process protection, deduplicated plan & measured reclaim',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('smart_cleanup_v3_');
      addTearDown(() async {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });

      final rootDir = Directory('${tempDir.path}/home')..createSync();
      final holdingDir = Directory('${tempDir.path}/holding')..createSync();

      // CLN-01 & CLN-02: Disposable app caches vs important application state.
      final chromeCache = Directory('${rootDir.path}/.cache/google-chrome')
        ..createSync(recursive: true);
      File('${chromeCache.path}/data_0').writeAsBytesSync(List.filled(2048, 1));

      final flatpakCache =
          Directory('${rootDir.path}/.var/app/com.visualstudio.code/cache')
            ..createSync(recursive: true);
      File('${flatpakCache.path}/v8.bin').writeAsBytesSync(List.filled(1024, 2));

      final flatpakData =
          Directory('${rootDir.path}/.var/app/com.visualstudio.code/data')
            ..createSync(recursive: true);
      File('${flatpakData.path}/state.db').writeAsStringSync('important');

      final firefoxPlaces =
          File('${rootDir.path}/.mozilla/firefox/default/places.sqlite')
            ..createSync(recursive: true)
            ..writeAsStringSync('sqlite-bookmarks');

      // CLN-03: Old installer, incomplete download, temporary file.
      final oldInstaller = File('${rootDir.path}/Downloads/app-1.0.deb')
        ..createSync(recursive: true)
        ..writeAsBytesSync(List.filled(4096, 3));
      oldInstaller.setLastModifiedSync(
        DateTime.now().toUtc().subtract(const Duration(days: 30)),
      );
      final incompleteDl = File('${rootDir.path}/Downloads/video.mp4.crdownload')
        ..writeAsBytesSync(List.filled(1024, 4));
      final tempBackup = File('${rootDir.path}/notes.txt.tmp')
        ..writeAsBytesSync(List.filled(512, 5));

      // CLN-05: Potentially abandoned app data (~/.local/share/OldRemovedApp).
      final abandonedDir =
          Directory('${rootDir.path}/.local/share/OldRemovedApp')
            ..createSync(recursive: true);
      File('${abandonedDir.path}/prefs.json').writeAsStringSync('{"ok":true}');

      // CLN-06: Active development project build output protected while dart runs.
      final activeProj = Directory('${rootDir.path}/projects/active_app')
        ..createSync(recursive: true);
      final activeDartTool = Directory('${activeProj.path}/.dart_tool')
        ..createSync(recursive: true);
      File('${activeDartTool.path}/package_config.json')
          .writeAsStringSync('{}');

      // Non-active build output for deduplicated parent-child plan test (CLN-08).
      final idleProj = Directory('${rootDir.path}/projects/idle_app')
        ..createSync(recursive: true);
      final idleNodeModules = Directory('${idleProj.path}/node_modules')
        ..createSync(recursive: true);
      File('${idleNodeModules.path}/pkg.js')
          .writeAsBytesSync(List.filled(3072, 6));

      final database = AppDatabase.openInMemory();
      addTearDown(database.close);
      final settingsService = DefaultSettingsService(
        SqliteSettingsRepository(database),
      );
      final protectedRepo = SqliteProtectedLocationsRepository(database);
      final safeTrashService = DefaultSafeTrashService(
        trashIndexRepository: SqliteTrashIndexRepository(database),
        actionLogRepository: SqliteActionLogRepository(database),
        settingsService: settingsService,
        fileSystem: const LocalSafeTrashFileSystem(),
        holdingDirectoryPath: holdingDir.path,
      );

      final fakeRuntimeDetector = _FakeActiveRuntimeDetector(
        ActiveRuntimeSnapshot(
          runningAppTokens: const <String>{'dart'},
          activeProjectRoots: <String>{activeProj.path},
          processLabelsByToken: const <String, String>{'dart': 'Dart'},
        ),
      );
      const fakeInstalledApps = _FakeInstalledAppDetector(
        <String>{'google-chrome', 'code'},
      );
      final fakeUpdateService = _FakeUpdateService(
        options: const <PostUpdateCleanupOption>[
          PostUpdateCleanupOption(
            kind: PostUpdateCleanupKind.aptPackageCache,
            title: 'Clean APT package cache',
            description: 'Removes downloaded .deb packages from /var/cache/apt/archives.',
            estimatedBytes: 50000,
            requiresAdmin: true,
          ),
        ],
      );
      final fakeDiskProbe = _FakeDiskSpaceProvider(
        freeSequence: <int>[1000000, 1050000],
      );

      final service = LocalSmartCleanupService(
        safeTrashService: safeTrashService,
        updateService: fakeUpdateService,
        protectedLocationsRepository: protectedRepo,
        settingsService: settingsService,
        activeRuntimeDetector: fakeRuntimeDetector,
        installedAppDetector: fakeInstalledApps,
        diskSpaceProvider: fakeDiskProbe,
      );

      final scanResult = await service.scan(rootPath: rootDir.path);
      final regen = scanResult.itemsForGroup(SmartCleanupGroup.regenerable);
      final review = scanResult.itemsForGroup(SmartCleanupGroup.needsReview);
      final protected = scanResult.itemsForGroup(SmartCleanupGroup.protected);

      // CLN-01: Recognised disposable caches are Regenerable.
      expect(
        regen.map((e) => e.path),
        containsAll([chromeCache.path, flatpakCache.path, idleNodeModules.path]),
      );

      // CLN-02: Important application state is Protected, never Regenerable.
      expect(
        protected.map((e) => e.path),
        containsAll([flatpakData.path, firefoxPlaces.path]),
      );
      expect(
        regen.map((e) => e.path),
        isNot(contains(flatpakData.path)),
      );

      // CLN-06: Active project .dart_tool is Protected due to running dart process.
      final protectedActiveItem = protected.firstWhere(
        (e) => e.path == activeDartTool.path,
      );
      expect(protectedActiveItem.isProtectedByActiveProcess, isTrue);
      expect(protectedActiveItem.isSelectable, isFalse);

      // CLN-03, CLN-04, CLN-05: Installers/incomplete/temp, package artifacts, abandoned app data in Needs review.
      expect(
        review.map((e) => e.path),
        containsAll([
          oldInstaller.path,
          incompleteDl.path,
          tempBackup.path,
          abandonedDir.path,
          'pkg://${PostUpdateCleanupKind.aptPackageCache.name}',
        ]),
      );
      final pkgItem = review.firstWhere(
        (e) => e.path == 'pkg://${PostUpdateCleanupKind.aptPackageCache.name}',
      );
      expect(pkgItem.requiresAdmin, isTrue);
      expect(pkgItem.isIrreversible, isTrue);

      // CLN-07 & CLN-08: Build one deduplicated plan collapsing duplicate/child selections & excluding Protected.
      final childInsideNodeModules = SmartCleanupItem(
        path: '${idleNodeModules.path}/pkg.js',
        name: 'pkg.js',
        sizeBytes: 3072,
        group: SmartCleanupGroup.regenerable,
        filters: const {SmartCleanupFilter.cachesAndBuildOutput},
        reason: 'Child file',
      );
      final plan = service.buildCleanupPlan([
        regen.firstWhere((e) => e.path == idleNodeModules.path),
        childInsideNodeModules,
        regen.firstWhere((e) => e.path == chromeCache.path),
        protectedActiveItem,
        pkgItem,
      ]);

      // Child inside idleNodeModules was collapsed, protectedActiveItem was skipped.
      expect(plan.deduplicatedOverlapCount, 1);
      expect(plan.skippedProtectedPaths, [activeDartTool.path]);
      expect(plan.entries.length, 3);
      expect(plan.requiresAdminAuth, isTrue);
      expect(plan.hasIrreversibleItems, isTrue);
      expect(plan.recoverableBytes, 3072 + 2048);
      expect(plan.immediateReclaimCandidateBytes, 50000);
      expect(plan.potentialSavingsBytes, 3072 + 2048 + 50000);

      // CLN-08: Rejects unapproved execution.
      await expectLater(
        () => service.executeCleanupPlan(plan, userApproved: false),
        throwsArgumentError,
      );

      // CLN-09 & CLN-10: Approved execution measures reclaimed space separately from Recovery.
      final execResult = await service.executeCleanupPlan(
        plan,
        userApproved: true,
      );
      expect(execResult.movedCount, 2);
      expect(execResult.packageCleanupsCompleted, 1);
      expect(execResult.heldInRecoveryBytes, 3072 + 2048);
      expect(execResult.actuallyReclaimedBytes, 50000);
      expect(execResult.measuredFreeSpaceBeforeBytes, 1000000);
      expect(execResult.measuredFreeSpaceAfterBytes, 1050000);
      expect(fakeUpdateService.executedKinds, [
        PostUpdateCleanupKind.aptPackageCache,
      ]);
      expect(execResult.reconciliationNote, contains('Recovery'));
      expect(execResult.reconciliationNote, contains('Freed'));
    },
  );
}

class _FakeActiveRuntimeDetector implements ActiveRuntimeDetector {
  const _FakeActiveRuntimeDetector(this.snapshot);
  final ActiveRuntimeSnapshot snapshot;

  @override
  Future<ActiveRuntimeSnapshot> detect() async => snapshot;
}

class _FakeInstalledAppDetector implements InstalledAppDetector {
  const _FakeInstalledAppDetector(this.tokens);
  final Set<String> tokens;

  @override
  Future<Set<String>> detectInstalledAppTokens() async => tokens;
}

class _FakeUpdateService extends Fake implements UpdateService {
  _FakeUpdateService({required this.options});
  final List<PostUpdateCleanupOption> options;
  final List<PostUpdateCleanupKind> executedKinds = <PostUpdateCleanupKind>[];

  @override
  Future<List<PostUpdateCleanupOption>> scanPostUpdateCleanup() async => options;

  @override
  Future<PostUpdateCleanupResult> runPostUpdateCleanup(
    List<PostUpdateCleanupOption> selected, {
    void Function(UpdateInstallProgress progress)? onProgress,
    dynamic entryPoint,
  }) async {
    for (final opt in selected) {
      executedKinds.add(opt.kind);
    }
    return PostUpdateCleanupResult(
      outcome: UpdateHistoryOutcome.success,
      completedKinds: selected.map((o) => o.kind).toList(growable: false),
      failedKinds: const <PostUpdateCleanupKind>[],
      reclaimedBytesEstimate:
          selected.fold<int>(0, (s, o) => s + o.estimatedBytes),
      logs: const <String>['ok'],
      completedAt: DateTime.now().toUtc(),
    );
  }
}

class _FakeDiskSpaceProvider implements DiskSpaceProvider {
  _FakeDiskSpaceProvider({required this.freeSequence});
  final List<int> freeSequence;
  int _index = 0;

  @override
  Future<DiskVolumeStats> getVolumeStats(String path) async {
    final free = _index < freeSequence.length
        ? freeSequence[_index++]
        : freeSequence.last;
    return DiskVolumeStats(
      totalBytes: 2000000,
      usedBytes: 2000000 - free,
      freeBytes: free,
      mountPath: path,
    );
  }
}
