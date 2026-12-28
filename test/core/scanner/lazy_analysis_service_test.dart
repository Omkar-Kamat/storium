import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/models/unified_index_models.dart';
import 'package:storage_keeper/core/database/repositories/unified_index_repository.dart';
import 'package:storage_keeper/core/scanner/lazy_analysis_service.dart';
import 'package:storage_keeper/core/scanner/persistent_scan_service.dart';
import 'package:storage_keeper/core/scanner/posix_lstat.dart';

void main() {
  group('LazyAnalysisService (SCN-17, SCN-18)', () {
    late Directory tempDir;
    late AppDatabase db;
    late SqliteUnifiedIndexRepository indexRepo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('storium_lazy_test_');
      db = AppDatabase.openInMemory();
      indexRepo = SqliteUnifiedIndexRepository(db);
    });

    tearDown(() async {
      db.close();
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'SCN-17: basic scan leaves hashing/analysis lazy until requested',
      () async {
        final sampleFile = File('${tempDir.path}/abc.txt')
          ..writeAsStringSync('abc');

        final scanService = DefaultPersistentScanService(database: db);
        final handle = await scanService.startScan(
          PersistentScanRequest(
            rootPath: tempDir.path,
            concurrencyOverride: 1,
          ),
        );
        await handle.result;

        final entry = await indexRepo.getByPath(sampleFile.path);
        expect(entry, isNotNull);
        expect(await indexRepo.getAnalysis(entry!.id!), isNull);
      },
    );

    test(
      'SCN-18: computes SHA-256 & partialHash, reuses after revalidation, and invalidates on change',
      () async {
        final sampleFile = File('${tempDir.path}/abc.txt')
          ..writeAsStringSync('abc');

        final scanService = DefaultPersistentScanService(database: db);
        final handle = await scanService.startScan(
          PersistentScanRequest(
            rootPath: tempDir.path,
            concurrencyOverride: 1,
          ),
        );
        await handle.result;

        final entry = (await indexRepo.getByPath(sampleFile.path))!;
        final lazy = DefaultLazyAnalysisService(
          database: db,
          indexRepository: indexRepo,
        );

        final first = await lazy.analyzeEntry(
          entry,
          kinds: const <LazyAnalysisKind>{
            LazyAnalysisKind.partialHash,
            LazyAnalysisKind.sha256,
          },
        );
        expect(first.fromCache, isFalse);
        expect(first.revalidated, isTrue);
        expect(first.analysis.partialHash, isNotNull);
        expect(
          first.analysis.sha256,
          'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
        );

        // Second request with unchanged file reuses cached analysis.
        final second = await lazy.analyzeEntry(
          entry,
          kinds: const <LazyAnalysisKind>{
            LazyAnalysisKind.partialHash,
            LazyAnalysisKind.sha256,
          },
        );
        expect(second.fromCache, isTrue);
        expect(second.revalidated, isTrue);
        expect(second.analysis.sha256, first.analysis.sha256);

        // Modify file content & mtime; cached fingerprint must invalidate.
        sampleFile.writeAsStringSync('abcd');
        sampleFile.setLastModifiedSync(
          DateTime.fromMillisecondsSinceEpoch(
            first.analysis.validatedMtime + 5000,
          ),
        );

        final third = await lazy.analyzeEntry(
          entry,
          kinds: const <LazyAnalysisKind>{LazyAnalysisKind.sha256},
        );
        expect(third.fromCache, isFalse);
        expect(third.analysis.sha256, isNot(first.analysis.sha256));
      },
    );

    test(
      'SCN-18: rejects cached analysis when inode mismatches (inode reuse guard)',
      () async {
        final sampleFile = File('${tempDir.path}/inode_test.txt')
          ..writeAsStringSync('hello');
        final lstat = PosixLstat();
        addTearDown(lstat.dispose);
        final stat = lstat.lstat(sampleFile.path)!;

        final lazy = DefaultLazyAnalysisService(
          database: db,
          indexRepository: indexRepo,
        );
        final entry = IndexEntry(
          id: 1,
          volumeId: 1,
          path: sampleFile.path,
          name: 'inode_test.txt',
          entryKind: IndexEntryKind.file,
          category: 'Documents',
          deviceId: stat.deviceId,
          inode: stat.inode,
          logicalSizeBytes: stat.logicalSizeBytes,
          allocatedSizeBytes: stat.allocatedSizeBytes,
          modifiedAt: stat.modifiedAtMs,
          changedAt: stat.changedAtMs,
          scanGeneration: 1,
          indexedAt: DateTime.now().millisecondsSinceEpoch,
        );

        final validCached = IndexEntryAnalysis(
          entryId: 1,
          validatedMtime: stat.modifiedAtMs,
          validatedSizeBytes: stat.logicalSizeBytes,
          validatedInode: stat.inode,
          analyzedAt: 1000,
          sha256: 'abc',
        );
        expect(lazy.isCachedAnalysisValid(entry, validCached, stat), isTrue);

        final reusedInode = IndexEntryAnalysis(
          entryId: 1,
          validatedMtime: stat.modifiedAtMs,
          validatedSizeBytes: stat.logicalSizeBytes,
          validatedInode: (stat.inode ?? 0) + 999999,
          analyzedAt: 1000,
          sha256: 'abc',
        );
        expect(lazy.isCachedAnalysisValid(entry, reusedInode, stat), isFalse);
      },
    );

    test(
      'SCN-17: media metadata and thumbnails invoke delegate only on demand',
      () async {
        final mediaFile = File('${tempDir.path}/photo.png')
          ..writeAsBytesSync(<int>[1, 2, 3, 4]);
        final scanService = DefaultPersistentScanService(database: db);
        final handle = await scanService.startScan(
          PersistentScanRequest(
            rootPath: tempDir.path,
            concurrencyOverride: 1,
          ),
        );
        await handle.result;

        final entry = (await indexRepo.getByPath(mediaFile.path))!;
        final delegate = _FakeMediaDelegate();
        final lazy = DefaultLazyAnalysisService(
          database: db,
          indexRepository: indexRepo,
          mediaDelegate: delegate,
        );

        expect(delegate.mediaCalls, 0);
        expect(delegate.thumbCalls, 0);

        final res = await lazy.analyzeEntry(
          entry,
          kinds: const <LazyAnalysisKind>{
            LazyAnalysisKind.perceptualHash,
            LazyAnalysisKind.mediaMetadata,
            LazyAnalysisKind.thumbnail,
          },
        );
        expect(delegate.mediaCalls, 1);
        expect(delegate.thumbCalls, 1);
        expect(res.analysis.perceptualHash, 'dhash_123');
        expect(res.analysis.mediaWidth, 1920);
        expect(res.analysis.mediaHeight, 1080);
        expect(res.thumbnailBytes, isNotNull);

        // Subsequent metadata-only request reuses cached media analysis.
        final cachedRes = await lazy.analyzeEntry(
          entry,
          kinds: const <LazyAnalysisKind>{
            LazyAnalysisKind.perceptualHash,
            LazyAnalysisKind.mediaMetadata,
          },
        );
        expect(cachedRes.fromCache, isTrue);
        expect(delegate.mediaCalls, 1);
      },
    );
  });
}

class _FakeMediaDelegate implements LazyMediaAnalysisDelegate {
  int mediaCalls = 0;
  int thumbCalls = 0;

  @override
  Future<LazyMediaMetadata?> analyzeMedia(
    IndexEntry entry, {
    required bool needPerceptualHash,
    required bool needMediaMetadata,
  }) async {
    mediaCalls++;
    return const LazyMediaMetadata(
      perceptualHash: 'dhash_123',
      width: 1920,
      height: 1080,
    );
  }

  @override
  Future<Uint8List?> generateThumbnail(IndexEntry entry) async {
    thumbCalls++;
    return Uint8List.fromList(<int>[9, 8, 7]);
  }
}
