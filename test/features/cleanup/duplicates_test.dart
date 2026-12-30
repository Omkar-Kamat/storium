import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/models/favourite_folder_entry.dart';
import 'package:storage_keeper/core/database/models/unified_index_models.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/favourite_folders_repository.dart';
import 'package:storage_keeper/core/database/repositories/index_scan_session_repository.dart';
import 'package:storage_keeper/core/database/repositories/index_volume_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/database/repositories/unified_index_repository.dart';
import 'package:storage_keeper/core/scanner/incremental_scan_service.dart';
import 'package:storage_keeper/core/scanner/index_scan_coordinator.dart';
import 'package:storage_keeper/core/scanner/lazy_analysis_service.dart';
import 'package:storage_keeper/core/scanner/persistent_scan_service.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/cleanup/data/local_duplicate_service.dart';
import 'package:storage_keeper/features/cleanup/data/perceptual_hash.dart';
import 'package:storage_keeper/features/cleanup/data/perceptual_media_analysis_delegate.dart';
import 'package:storage_keeper/features/cleanup/domain/duplicate_models.dart';

void main() {
  late Directory tempDir;
  late AppDatabase database;
  late DefaultSafeTrashService safeTrashService;
  late LocalDuplicateService service;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('storium_duplicates_test_');
    database = AppDatabase.openInMemory();
    final settingsService = DefaultSettingsService(
      SqliteSettingsRepository(database),
    );
    safeTrashService = DefaultSafeTrashService(
      trashIndexRepository: SqliteTrashIndexRepository(database),
      actionLogRepository: SqliteActionLogRepository(database),
      settingsService: settingsService,
      holdingDirectoryPath: '${tempDir.path}/holding',
    );
    service = LocalDuplicateService(
      safeTrashService: safeTrashService,
      settingsService: settingsService,
    );
  });

  tearDown(() {
    database.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test(
    'Stage 1 confirms exact duplicates and rejects partial-fingerprint collisions',
    () async {
      final picturesDir = Directory('${tempDir.path}/Pictures/2023')
        ..createSync(recursive: true);
      final downloadsDir = Directory('${tempDir.path}/Downloads')
        ..createSync();

      // 40 KB files: identical head/mid/tail 8KB slices, different byte at 12KB.
      final bytesA = Uint8List(40 * 1024);
      final bytesB = Uint8List.fromList(bytesA);
      bytesB[12000] = 0x7F;
      final bytesACopy = Uint8List.fromList(bytesA);

      final fileA = File('${picturesDir.path}/doc.bin')
        ..writeAsBytesSync(bytesA);
      final fileACopy = File('${downloadsDir.path}/doc_copy.bin')
        ..writeAsBytesSync(bytesACopy);
      final fileB = File('${downloadsDir.path}/doc_different.bin')
        ..writeAsBytesSync(bytesB);

      fileA.setLastModifiedSync(DateTime(2023, 5));
      fileACopy.setLastModifiedSync(DateTime(2024, 5));
      fileB.setLastModifiedSync(DateTime(2024, 5, 2));

      final result = await service.scanDuplicates(rootPath: tempDir.path);

      expect(result.exactGroups, hasLength(1));
      final group = result.exactGroups.first;
      expect(group.kind, DuplicateKind.exact);
      expect(group.similarityPercent, 100);
      expect(
        group.items.map((e) => e.path).toSet(),
        <String>{fileA.path, fileACopy.path},
      );
      expect(group.suggestedKeepPath, fileA.path);
    },
  );

  test(
    'Stage 2 detects resized similar photos, separates unrelated ones, and '
    'suggests highest quality copy to keep',
    () async {
      final picturesDir = Directory('${tempDir.path}/Pictures/2024')
        ..createSync(recursive: true);
      final downloadsDir = Directory('${tempDir.path}/Downloads')
        ..createSync();

      final originalRgb = _buildDiagonalGradientRgb(64, 64);
      final resizedRgb = _downsampleRgb(originalRgb, 64, 64, 32, 32);
      final unrelatedRgb = _buildCheckerboardRgb(64, 64);

      final originalPng = File('${picturesDir.path}/photo.png')
        ..writeAsBytesSync(_encodePngRgb(64, 64, originalRgb));
      final resizedPng = File('${downloadsDir.path}/photo_resized.png')
        ..writeAsBytesSync(_encodePngRgb(32, 32, resizedRgb));
      final unrelatedPng = File('${picturesDir.path}/unrelated.png')
        ..writeAsBytesSync(_encodePngRgb(64, 64, unrelatedRgb));

      expect(PerceptualHasher.tryHashPngBytes(originalPng.readAsBytesSync()),
          isNotNull);
      expect(unrelatedPng.existsSync(), isTrue);

      final result = await service.scanDuplicates(
        rootPath: tempDir.path,
        similarityPercent: 88,
      );

      expect(result.exactGroups, isEmpty);
      expect(result.similarPhotoGroups, hasLength(1));

      final group = result.similarPhotoGroups.first;
      expect(group.kind, DuplicateKind.similarPhoto);
      expect(
        group.items.map((e) => e.path).toSet(),
        <String>{originalPng.path, resizedPng.path},
      );
      expect(group.suggestedKeepPath, originalPng.path);
      expect(group.items.first.keepReason, contains('Higher resolution'));
      expect(
        group.recommendationReasons.any((r) => r.contains('Higher resolution')),
        isTrue,
      );
    },
  );

  test(
    'Similar photos flag edited versions and never penalize them',
    () async {
      final picturesDir = Directory('${tempDir.path}/Pictures/2024')
        ..createSync(recursive: true);
      final rgb = _buildDiagonalGradientRgb(64, 64);

      final origFile = File('${picturesDir.path}/sunset.png')
        ..writeAsBytesSync(_encodePngRgb(64, 64, rgb));
      final editedFile = File('${picturesDir.path}/sunset_edited.png')
        ..writeAsBytesSync(_encodePngRgb(64, 64, rgb));

      // Make editedFile slightly different (e.g. a few pixels brighter) so it
      // is a similar photo rather than an exact duplicate.
      final editedRgb = Uint8List.fromList(rgb);
      for (var i = 0; i < 60; i++) {
        editedRgb[i] = (editedRgb[i] + 5).clamp(0, 255);
      }
      editedFile.writeAsBytesSync(_encodePngRgb(64, 64, editedRgb));

      origFile.setLastModifiedSync(DateTime(2024, 6));
      editedFile.setLastModifiedSync(DateTime(2024, 6, 2));

      final scan = await service.scanDuplicates(rootPath: tempDir.path);

      expect(scan.exactGroups, isEmpty);
      expect(scan.similarPhotoGroups, hasLength(1));

      final group = scan.similarPhotoGroups.first;
      expect(group.hasEditedCopy, isTrue);
      expect(group.keepExplanation, contains('Edited photo included'));
      expect(group.keepExplanation, contains('not treated as worse'));
    },
  );

  test(
    'DUP-04 & DUP-10: detects 90/180/270 rotated and brightness/contrast/tinted '
    'photos while rejecting false positives and keeping exact separate',
    () async {
      final picturesDir = Directory('${tempDir.path}/Pictures/2025')
        ..createSync(recursive: true);
      final downloadsDir = Directory('${tempDir.path}/Downloads')
        ..createSync();

      // Asymmetric landscape-like scene (top sky gradient + bottom horizon + diagonal hill)
      // so rotations 90/180/270 are genuinely distinct from 0° in raw pixel space.
      final baseRgb = _buildAsymmetricSceneRgb(64, 64);
      final rot90Rgb = _rotateRgb90Cw(baseRgb, 64, 64);
      final rot180Rgb = _rotateRgb90Cw(rot90Rgb, 64, 64);
      final rot270Rgb = _rotateRgb90Cw(rot180Rgb, 64, 64);
      final brightenedRgb = _adjustBrightnessContrastRgb(
        baseRgb,
        brightnessOffset: 35,
        contrastFactor: 1.25,
      );
      final warmTintedRgb = _applyWarmTintRgb(baseRgb);

      // False-positive candidates: genuinely different scenes.
      final checkerboardRgb = _buildCheckerboardRgb(64, 64);
      final invertedRgb = _invertRgb(baseRgb);
      final stripesRgb = _buildVerticalStripesRgb(64, 64);

      final origFile = File('${picturesDir.path}/mountain.png')
        ..writeAsBytesSync(_encodePngRgb(64, 64, baseRgb));
      final exactCopy = File('${downloadsDir.path}/mountain_exact.png')
        ..writeAsBytesSync(_encodePngRgb(64, 64, baseRgb));
      final rot90File = File('${downloadsDir.path}/mountain_r90.png')
        ..writeAsBytesSync(_encodePngRgb(64, 64, rot90Rgb));
      final rot180File = File('${downloadsDir.path}/mountain_r180.png')
        ..writeAsBytesSync(_encodePngRgb(64, 64, rot180Rgb));
      final rot270File = File('${downloadsDir.path}/mountain_r270.png')
        ..writeAsBytesSync(_encodePngRgb(64, 64, rot270Rgb));
      final brightFile = File('${downloadsDir.path}/mountain_bright.png')
        ..writeAsBytesSync(_encodePngRgb(64, 64, brightenedRgb));
      final warmFile = File('${downloadsDir.path}/mountain_warm.png')
        ..writeAsBytesSync(_encodePngRgb(64, 64, warmTintedRgb));

      final fpChecker = File('${picturesDir.path}/fp_checker.png')
        ..writeAsBytesSync(_encodePngRgb(64, 64, checkerboardRgb));
      final fpInverted = File('${picturesDir.path}/fp_inverted.png')
        ..writeAsBytesSync(_encodePngRgb(64, 64, invertedRgb));
      final fpStripes = File('${picturesDir.path}/fp_stripes.png')
        ..writeAsBytesSync(_encodePngRgb(64, 64, stripesRgb));

      final result = await service.scanDuplicates(
        rootPath: tempDir.path,
        similarityPercent: 88,
      );

      // Exact duplicates separated from visual similarity (DUP-10).
      expect(result.exactGroups, hasLength(1));
      expect(
        result.exactGroups.first.items.map((e) => e.path).toSet(),
        <String>{origFile.path, exactCopy.path},
      );

      // All rotated + visually modified copies group with origFile, and none
      // of the false positives are grouped.
      expect(result.similarPhotoGroups, hasLength(1));
      final simPaths = result.similarPhotoGroups.first.items
          .map((e) => e.path)
          .toSet();
      expect(
        simPaths,
        <String>{
          origFile.path,
          rot90File.path,
          rot180File.path,
          rot270File.path,
          brightFile.path,
          warmFile.path,
        },
      );
      expect(simPaths, isNot(contains(fpChecker.path)));
      expect(simPaths, isNot(contains(fpInverted.path)));
      expect(simPaths, isNot(contains(fpStripes.path)));

      // No automatic removal of similar photos (DUP-11).
      expect(await safeTrashService.listActive(), isEmpty);
      expect(rot90File.existsSync(), isTrue);
      expect(brightFile.existsSync(), isTrue);
    },
  );

  test(
    'DUP-03: moveToSafeTrash revalidates identity/content right before removal '
    'and refuses modified files or orphaned last copies',
    () async {
      final picturesDir = Directory('${tempDir.path}/Pictures')..createSync();
      final downloadsDir = Directory('${tempDir.path}/Downloads')..createSync();

      final bytes = Uint8List.fromList(List<int>.generate(4096, (i) => i % 251));
      final keptFile = File('${picturesDir.path}/report.bin')
        ..writeAsBytesSync(bytes);
      final copyFile = File('${downloadsDir.path}/report_copy.bin')
        ..writeAsBytesSync(bytes);

      final scan = await service.scanDuplicates(rootPath: tempDir.path);
      expect(scan.exactGroups, hasLength(1));

      // Mutate copyFile after scan; moveToSafeTrash must reject it!
      copyFile.writeAsBytesSync(
        Uint8List.fromList(List<int>.generate(4096, (i) => (i + 7) % 251)),
      );
      final mutatedResult = await service.moveToSafeTrash(<String>[copyFile.path]);
      expect(mutatedResult.cleanedItemCount, 0);
      expect(mutatedResult.failures, hasLength(1));
      expect(mutatedResult.failures.first.reason, contains('changed on disk'));
      expect(copyFile.existsSync(), isTrue);

      // Restore copyFile, rescan, then delete keptFile externally;
      // moveToSafeTrash must refuse deleting the last remaining copy!
      copyFile.writeAsBytesSync(bytes);
      final rescan = await service.scanDuplicates(rootPath: tempDir.path);
      expect(rescan.exactGroups, hasLength(1));

      keptFile.deleteSync();
      final orphanResult = await service.moveToSafeTrash(<String>[copyFile.path]);
      expect(orphanResult.cleanedItemCount, 0);
      expect(orphanResult.failures, hasLength(1));
      expect(orphanResult.failures.first.reason, contains('Kept copy'));
      expect(copyFile.existsSync(), isTrue);
    },
  );

  test(
    'DUP-05: reuses valid cached exact & perceptual fingerprints after identity '
    'revalidation and invalidates on file change',
    () async {
      final picturesDir = Directory('${tempDir.path}/Pictures')..createSync();
      final downloadsDir = Directory('${tempDir.path}/Downloads')..createSync();

      final baseRgb = _buildAsymmetricSceneRgb(64, 64);
      final resizedRgb = _downsampleRgb(baseRgb, 64, 64, 32, 32);

      final origFile = File('${picturesDir.path}/vacation.png')
        ..writeAsBytesSync(_encodePngRgb(64, 64, baseRgb));
      final exactFile = File('${downloadsDir.path}/vacation_dup.png')
        ..writeAsBytesSync(_encodePngRgb(64, 64, baseRgb));
      final resizedFile = File('${downloadsDir.path}/vacation_small.png')
        ..writeAsBytesSync(_encodePngRgb(32, 32, resizedRgb));

      final indexRepo = SqliteUnifiedIndexRepository(database);
      final volumeRepo = SqliteIndexVolumeRepository(database);
      final sessionRepo = SqliteIndexScanSessionRepository(database);
      final settingsService = DefaultSettingsService(
        SqliteSettingsRepository(database),
      );
      final coordinator = DefaultIndexScanCoordinator(
        database: database,
        volumeRepository: volumeRepo,
        sessionRepository: sessionRepo,
        indexRepository: indexRepo,
        persistentScanService: DefaultPersistentScanService(
          database: database,
          volumeRepository: volumeRepo,
          sessionRepository: sessionRepo,
          indexRepository: indexRepo,
        ),
        incrementalScanService: DefaultIncrementalScanService(
          database: database,
          volumeRepository: volumeRepo,
          sessionRepository: sessionRepo,
          indexRepository: indexRepo,
        ),
        settingsService: settingsService,
      );

      final countingDelegate = _CountingMediaDelegate(
        const PerceptualMediaAnalysisDelegate(),
      );
      final lazyAnalysis = DefaultLazyAnalysisService(
        database: database,
        indexRepository: indexRepo,
        coordinator: coordinator,
        mediaDelegate: countingDelegate,
      );
      final indexedService = LocalDuplicateService(
        safeTrashService: safeTrashService,
        settingsService: settingsService,
        unifiedIndexRepository: indexRepo,
        indexScanCoordinator: coordinator,
        lazyAnalysisService: lazyAnalysis,
      );

      // Cold scan: computes and caches fingerprints.
      final cold = await indexedService.scanDuplicates(
        rootPath: tempDir.path,
        similarityPercent: 88,
      );
      expect(cold.exactGroups, hasLength(1));
      expect(cold.similarPhotoGroups, hasLength(1));
      // origFile + resizedFile (exactFile is excluded from Stage 2).
      expect(countingDelegate.analyzeCalls, 2);

      // Warm scan: all fingerprints reused after identity revalidation (0 decodes!).
      countingDelegate.analyzeCalls = 0;
      final warm = await indexedService.scanDuplicates(
        rootPath: tempDir.path,
        similarityPercent: 88,
      );
      expect(warm.exactGroups, hasLength(1));
      expect(warm.similarPhotoGroups, hasLength(1));
      expect(countingDelegate.analyzeCalls, 0);

      // Modify resizedFile on disk -> identity invalidates only that entry.
      final modifiedRgb = _buildCheckerboardRgb(32, 32);
      resizedFile.writeAsBytesSync(_encodePngRgb(32, 32, modifiedRgb));
      resizedFile.setLastModifiedSync(
        DateTime.now().add(const Duration(seconds: 5)),
      );
      // Also ensure origFile/exactFile remain intact.
      expect(origFile.existsSync(), isTrue);
      expect(exactFile.existsSync(), isTrue);

      countingDelegate.analyzeCalls = 0;
      final afterEdit = await indexedService.scanDuplicates(
        rootPath: tempDir.path,
        similarityPercent: 88,
      );
      expect(afterEdit.exactGroups, hasLength(1));
      expect(afterEdit.similarPhotoGroups, isEmpty);
      expect(countingDelegate.analyzeCalls, 1);
    },
  );

  test(
    'Benchmark: measures speed & accuracy on known-duplicate and false-positive '
    'fixtures plus 1,000-photo clustering',
    () async {
      final picturesDir = Directory('${tempDir.path}/Pictures')..createSync();
      final downloadsDir = Directory('${tempDir.path}/Downloads')..createSync();

      // 10 exact duplicate pairs (20 files) + 10 partial-hash collision pairs (20 files)
      for (var i = 0; i < 10; i++) {
        final payload = Uint8List.fromList(
          List<int>.generate(32 * 1024, (j) => (i * 31 + j) % 256),
        );
        File('${picturesDir.path}/exact_$i.bin').writeAsBytesSync(payload);
        File('${downloadsDir.path}/exact_${i}_copy.bin')
            .writeAsBytesSync(payload);

        final collision = Uint8List.fromList(payload);
        collision[12000] ^= 0x55;
        File('${downloadsDir.path}/collision_$i.bin')
            .writeAsBytesSync(collision);
      }

      // 4 distinct photo groups (orig + resized + rot90 + brightened = 16 photos)
      // + 8 distinct unrelated false-positive photos.
      for (var g = 0; g < 4; g++) {
        final base = _buildSeededSceneRgb(64, 64, seed: g + 1);
        final resized = _downsampleRgb(base, 64, 64, 32, 32);
        final rot90 = _rotateRgb90Cw(base, 64, 64);
        final bright = _adjustBrightnessContrastRgb(
          base,
          brightnessOffset: 28,
          contrastFactor: 1.2,
        );
        File('${picturesDir.path}/scene_${g}_orig.png')
            .writeAsBytesSync(_encodePngRgb(64, 64, base));
        File('${downloadsDir.path}/scene_${g}_resized.png')
            .writeAsBytesSync(_encodePngRgb(32, 32, resized));
        File('${downloadsDir.path}/scene_${g}_rot90.png')
            .writeAsBytesSync(_encodePngRgb(64, 64, rot90));
        File('${downloadsDir.path}/scene_${g}_bright.png')
            .writeAsBytesSync(_encodePngRgb(64, 64, bright));
      }
      for (var u = 0; u < 8; u++) {
        final unrelated = _buildSeededSceneRgb(64, 64, seed: 5 + u);
        File('${picturesDir.path}/unrelated_$u.png')
            .writeAsBytesSync(_encodePngRgb(64, 64, unrelated));
      }

      final indexRepo = SqliteUnifiedIndexRepository(database);
      final volumeRepo = SqliteIndexVolumeRepository(database);
      final sessionRepo = SqliteIndexScanSessionRepository(database);
      final settingsService = DefaultSettingsService(
        SqliteSettingsRepository(database),
      );
      final coordinator = DefaultIndexScanCoordinator(
        database: database,
        volumeRepository: volumeRepo,
        sessionRepository: sessionRepo,
        indexRepository: indexRepo,
        persistentScanService: DefaultPersistentScanService(
          database: database,
          volumeRepository: volumeRepo,
          sessionRepository: sessionRepo,
          indexRepository: indexRepo,
        ),
        incrementalScanService: DefaultIncrementalScanService(
          database: database,
          volumeRepository: volumeRepo,
          sessionRepository: sessionRepo,
          indexRepository: indexRepo,
        ),
        settingsService: settingsService,
      );
      final lazyAnalysis = DefaultLazyAnalysisService(
        database: database,
        indexRepository: indexRepo,
        coordinator: coordinator,
        mediaDelegate: const PerceptualMediaAnalysisDelegate(),
      );
      final indexedService = LocalDuplicateService(
        safeTrashService: safeTrashService,
        settingsService: settingsService,
        unifiedIndexRepository: indexRepo,
        indexScanCoordinator: coordinator,
        lazyAnalysisService: lazyAnalysis,
      );

      final coldResult = await indexedService.scanDuplicates(
        rootPath: tempDir.path,
        similarityPercent: 88,
      );
      final warmResult = await indexedService.scanDuplicates(
        rootPath: tempDir.path,
        similarityPercent: 88,
      );

      // Accuracy assertions: 100% precision & recall on known fixtures.
      expect(coldResult.exactGroups, hasLength(10));
      expect(coldResult.similarPhotoGroups, hasLength(4));
      for (final group in coldResult.similarPhotoGroups) {
        expect(group.items, hasLength(4));
      }
      expect(warmResult.exactGroups, hasLength(10));
      expect(warmResult.similarPhotoGroups, hasLength(4));

      // Benchmark 1,000-photo regrouping speed.
      final syntheticFps = List<PhotoFingerprint>.generate(
        1000,
        (i) => PhotoFingerprint(
          path: '/tmp/synthetic_$i.png',
          name: 'synthetic_$i.png',
          folderPath: '/tmp',
          sizeBytes: 1024 + i,
          modifiedAt: DateTime.utc(2025),
          width: 640,
          height: 480,
          dHash: (i * 0x9E3779B97F4A7C15) ^ 0x123456789ABCDEF0,
          dHashVertical: (i * 0xBF58476D1CE4E5B9) ^ 0x0FEDCBA987654321,
          colorSignature: Uint8List.fromList(
            List<int>.generate(48, (k) => (i * 13 + k * 7) & 0xFF),
          ),
          rotatedDHashes: <int>[i + 1, i + 2, i + 3],
          rotatedDHashVerticals: <int>[i + 4, i + 5, i + 6],
        ),
      );
      final swCluster = Stopwatch()..start();
      final syntheticGroups = indexedService.regroupSimilarPhotos(
        photoFingerprints: syntheticFps,
        excludedExactPaths: const <String>{},
        similarityPercent: 92,
      );
      swCluster.stop();

      // ignore: avoid_print
      print(
        'Duplicate benchmark -> cold: ${coldResult.scanDuration.inMilliseconds}ms, '
        'warm: ${warmResult.scanDuration.inMilliseconds}ms, '
        '1000-photo cluster: ${swCluster.elapsedMilliseconds}ms '
        '(groups=${syntheticGroups.length})',
      );
      expect(swCluster.elapsedMilliseconds, lessThan(2000));
    },
  );

  test(
    'DUP-06 & DUP-07: recommends preferred folder & quality with plain reasons and never penalizes edited photos',
    () async {
      final favRepo = SqliteFavouriteFoldersRepository(database);
      final preferredDir = Directory('${tempDir.path}/Albums/Family')
        ..createSync(recursive: true);
      final downloadsDir = Directory('${tempDir.path}/Downloads')
        ..createSync(recursive: true);

      await favRepo.upsert(
        FavouriteFolderEntry(
          path: preferredDir.path,
          label: 'Family Albums',
          createdAt: DateTime.utc(2026),
        ),
      );

      final dupWithFav = LocalDuplicateService(
        safeTrashService: safeTrashService,
        favouriteFoldersRepository: favRepo,
      );

      final rgb = _buildAsymmetricSceneRgb(64, 64);
      final editedInFav = File('${preferredDir.path}/holiday_edited.png')
        ..writeAsBytesSync(_encodePngRgb(64, 64, rgb));
      final copyInDownloads = File('${downloadsDir.path}/holiday_copy.png')
        ..writeAsBytesSync(_encodePngRgb(64, 64, rgb));
      editedInFav.setLastModifiedSync(DateTime(2025, 8, 2));
      copyInDownloads.setLastModifiedSync(DateTime(2025, 8));

      final scan = await dupWithFav.scanDuplicates(rootPath: tempDir.path);
      expect(scan.exactGroups, hasLength(1));
      final group = scan.exactGroups.first;
      expect(group.suggestedKeepPath, editedInFav.path);
      expect(group.items.first.isPreferredLocation, isTrue);
      expect(group.items.first.isEditedHint, isTrue);
      expect(
        group.recommendationReasons.any((r) => r.contains('preferred folder')),
        isTrue,
      );
      expect(group.keepExplanation, contains('not treated as worse'));
    },
  );

  test(
    'DUP-09: protects intentional backups and excludes them from removal',
    () async {
      final backupDir = Directory('${tempDir.path}/Backups/2025')
        ..createSync(recursive: true);
      final downloadsDir = Directory('${tempDir.path}/Downloads')
        ..createSync(recursive: true);
      final payload = List<int>.filled(4096, 42);
      final backupFile = File('${backupDir.path}/archive_photo.bin')
        ..writeAsBytesSync(payload);
      final extraFile = File('${downloadsDir.path}/archive_photo_copy.bin')
        ..writeAsBytesSync(payload);

      final scan = await service.scanDuplicates(rootPath: tempDir.path);
      expect(scan.exactGroups, hasLength(1));
      final group = scan.exactGroups.first;
      expect(group.hasProtectedCopy, isTrue);
      expect(group.suggestedKeepPath, backupFile.path);

      final backupItem = group.items.firstWhere(
        (item) => item.path == backupFile.path,
      );
      final extraItem = group.items.firstWhere(
        (item) => item.path == extraFile.path,
      );
      expect(backupItem.isProtectedCopy, isTrue);
      expect(backupItem.canSelectForRemoval, isFalse);
      expect(extraItem.isProtectedCopy, isFalse);
      expect(extraItem.canSelectForRemoval, isTrue);
      expect(group.defaultReclaimableBytes, extraItem.sizeBytes);
    },
  );
}

class _CountingMediaDelegate implements LazyMediaAnalysisDelegate {
  _CountingMediaDelegate(this._inner);

  final LazyMediaAnalysisDelegate _inner;
  int analyzeCalls = 0;

  @override
  Future<LazyMediaMetadata?> analyzeMedia(
    IndexEntry entry, {
    required bool needPerceptualHash,
    required bool needMediaMetadata,
  }) {
    analyzeCalls++;
    return _inner.analyzeMedia(
      entry,
      needPerceptualHash: needPerceptualHash,
      needMediaMetadata: needMediaMetadata,
    );
  }

  @override
  Future<Uint8List?> generateThumbnail(IndexEntry entry) =>
      _inner.generateThumbnail(entry);
}

Uint8List _buildAsymmetricSceneRgb(int w, int h) {
  final out = Uint8List(w * h * 3);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final idx = (y * w + x) * 3;
      if (y < h ~/ 3) {
        // Sky gradient
        out[idx] = (40 + (x * 120) ~/ w).clamp(0, 255);
        out[idx + 1] = (120 + (y * 80) ~/ h).clamp(0, 255);
        out[idx + 2] = 220;
      } else if (x > y) {
        // Sunlit slope
        out[idx] = 210;
        out[idx + 1] = (160 - (y * 60) ~/ h).clamp(0, 255);
        out[idx + 2] = 60;
      } else {
        // Shaded valley
        out[idx] = 35;
        out[idx + 1] = (90 + (x * 80) ~/ w).clamp(0, 255);
        out[idx + 2] = 55;
      }
    }
  }
  return out;
}

Uint8List _buildSeededSceneRgb(int w, int h, {required int seed}) {
  final out = Uint8List(w * h * 3);
  if (seed >= 5) {
    // Distinct deterministic pseudo-random block mosaics for false-positive
    // testing so no two unrelated fixtures are rotations of each other.
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final bx = x ~/ 8;
        final by = y ~/ 8;
        var hVal = (bx * 374761393 + by * 668265263 + seed * 2147483647) &
            0x7FFFFFFF;
        hVal = ((hVal ^ (hVal >> 13)) * 1274126177) & 0x7FFFFFFF;
        final idx = (y * w + x) * 3;
        out[idx] = hVal & 0xFF;
        out[idx + 1] = (hVal >> 8) & 0xFF;
        out[idx + 2] = (hVal >> 16) & 0xFF;
      }
    }
    return out;
  }
  final mode = seed % 5;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final idx = (y * w + x) * 3;
      final r = switch (mode) {
        0 => (x * 4) & 0xFF,
        1 => (y * 4) & 0xFF,
        2 => ((x + y) * 2) & 0xFF,
        3 => ((x ^ y) * 4) & 0xFF,
        _ => (((x - 32) * (x - 32) + (y - 32) * (y - 32)) ~/ 8) & 0xFF,
      };
      final g = switch (mode) {
        0 => (y * 3 + seed * 11) & 0xFF,
        1 => ((w - x) * 3 + seed * 17) & 0xFF,
        2 => ((x * y) ~/ 16 + seed * 13) & 0xFF,
        3 => (((x ~/ 6) + (y ~/ 6)).isEven ? 200 : 40),
        _ => (240 - ((x * 2) & 0xFF)),
      };
      final b = (40 + ((seed * 53 + x * 2 + y * 3) % 190)).clamp(0, 255);
      out[idx] = r;
      out[idx + 1] = g;
      out[idx + 2] = b;
    }
  }
  return out;
}

Uint8List _rotateRgb90Cw(Uint8List src, int w, int h) {
  final out = Uint8List(w * h * 3);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final dstX = h - 1 - y;
      final dstY = x;
      final sIdx = (y * w + x) * 3;
      final dIdx = (dstY * h + dstX) * 3;
      out[dIdx] = src[sIdx];
      out[dIdx + 1] = src[sIdx + 1];
      out[dIdx + 2] = src[sIdx + 2];
    }
  }
  return out;
}

Uint8List _adjustBrightnessContrastRgb(
  Uint8List src, {
  required int brightnessOffset,
  required double contrastFactor,
}) {
  final out = Uint8List(src.length);
  for (var i = 0; i < src.length; i++) {
    final v = ((src[i] - 128) * contrastFactor + 128 + brightnessOffset).round();
    out[i] = v.clamp(0, 255);
  }
  return out;
}

Uint8List _applyWarmTintRgb(Uint8List src) {
  final out = Uint8List(src.length);
  for (var i = 0; i < src.length; i += 3) {
    out[i] = (src[i] + 22).clamp(0, 255);
    out[i + 1] = (src[i + 1] + 8).clamp(0, 255);
    out[i + 2] = (src[i + 2] - 18).clamp(0, 255);
  }
  return out;
}

Uint8List _invertRgb(Uint8List src) {
  final out = Uint8List(src.length);
  for (var i = 0; i < src.length; i++) {
    out[i] = 255 - src[i];
  }
  return out;
}

Uint8List _buildVerticalStripesRgb(int w, int h) {
  final out = Uint8List(w * h * 3);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final idx = (y * w + x) * 3;
      final stripe = (x ~/ 6).isEven;
      out[idx] = stripe ? 230 : 25;
      out[idx + 1] = stripe ? 40 : 210;
      out[idx + 2] = stripe ? 40 : 220;
    }
  }
  return out;
}

Uint8List _buildDiagonalGradientRgb(int w, int h) {
  final out = Uint8List(w * h * 3);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final idx = (y * w + x) * 3;
      out[idx] = ((x * 255) ~/ w).clamp(0, 255);
      out[idx + 1] = ((y * 255) ~/ h).clamp(0, 255);
      out[idx + 2] = (((x + y) * 127) ~/ (w + h)).clamp(0, 255);
    }
  }
  return out;
}

Uint8List _buildCheckerboardRgb(int w, int h) {
  final out = Uint8List(w * h * 3);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final idx = (y * w + x) * 3;
      final on = ((x ~/ 8) + (y ~/ 8)).isEven;
      final v = on ? 240 : 15;
      out[idx] = v;
      out[idx + 1] = 255 - v;
      out[idx + 2] = v;
    }
  }
  return out;
}

Uint8List _downsampleRgb(Uint8List src, int sw, int sh, int dw, int dh) {
  final out = Uint8List(dw * dh * 3);
  for (var y = 0; y < dh; y++) {
    final sy = (y * sh) ~/ dh;
    for (var x = 0; x < dw; x++) {
      final sx = (x * sw) ~/ dw;
      final sIdx = (sy * sw + sx) * 3;
      final dIdx = (y * dw + x) * 3;
      out[dIdx] = src[sIdx];
      out[dIdx + 1] = src[sIdx + 1];
      out[dIdx + 2] = src[sIdx + 2];
    }
  }
  return out;
}

Uint8List _encodePngRgb(int width, int height, Uint8List rgb) {
  final raw = BytesBuilder(copy: false);
  for (var y = 0; y < height; y++) {
    raw.addByte(0); // Filter None.
    final start = y * width * 3;
    raw.add(Uint8List.sublistView(rgb, start, start + width * 3));
  }
  final compressed = zlib.encode(raw.takeBytes());

  final out = BytesBuilder(copy: false)
    ..add(const <int>[137, 80, 78, 71, 13, 10, 26, 10]);

  void addChunk(String type, List<int> data) {
    final lenBytes = ByteData(4)..setUint32(0, data.length);
    final typeBytes = type.codeUnits;
    final crcInput = Uint8List(4 + data.length)
      ..setAll(0, typeBytes)
      ..setAll(4, data);
    final crcBytes = ByteData(4)..setUint32(0, _crc32(crcInput));
    out
      ..add(lenBytes.buffer.asUint8List())
      ..add(typeBytes)
      ..add(data)
      ..add(crcBytes.buffer.asUint8List());
  }

  final ihdr = ByteData(13)
    ..setUint32(0, width)
    ..setUint32(4, height)
    ..setUint8(8, 8)
    ..setUint8(9, 2) // RGB
    ..setUint8(10, 0)
    ..setUint8(11, 0)
    ..setUint8(12, 0);
  addChunk('IHDR', ihdr.buffer.asUint8List());
  addChunk('IDAT', compressed);
  addChunk('IEND', const <int>[]);
  return out.takeBytes();
}

int _crc32(Uint8List bytes) {
  var crc = 0xFFFFFFFF;
  for (final b in bytes) {
    crc ^= b;
    for (var i = 0; i < 8; i++) {
      final mask = -(crc & 1);
      crc = (crc >>> 1) ^ (0xEDB88320 & mask);
    }
  }
  return crc ^ 0xFFFFFFFF;
}
