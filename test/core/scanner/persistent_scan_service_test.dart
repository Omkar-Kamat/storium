import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/models/unified_index_models.dart';
import 'package:storage_keeper/core/database/repositories/index_scan_session_repository.dart';
import 'package:storage_keeper/core/database/repositories/index_volume_repository.dart';
import 'package:storage_keeper/core/database/repositories/unified_index_repository.dart';
import 'package:storage_keeper/core/scanner/batched_index_writer.dart';
import 'package:storage_keeper/core/scanner/enumeration_models.dart';
import 'package:storage_keeper/core/scanner/persistent_scan_service.dart';

void main() {
  group('BatchedIndexWriter & PersistentScanService (SCN-12..16, SCN-22, IDX-09)', () {
    late Directory tempDir;
    late AppDatabase db;
    late SqliteIndexVolumeRepository volumeRepo;
    late SqliteIndexScanSessionRepository sessionRepo;
    late SqliteUnifiedIndexRepository indexRepo;
    late DefaultPersistentScanService scanService;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('storium_persist_test_');
      db = AppDatabase.openAtPath('${tempDir.path}/index.db');
      volumeRepo = SqliteIndexVolumeRepository(db);
      sessionRepo = SqliteIndexScanSessionRepository(db);
      indexRepo = SqliteUnifiedIndexRepository(db);
      scanService = DefaultPersistentScanService(
        database: db,
        volumeRepository: volumeRepo,
        sessionRepository: sessionRepo,
        indexRepository: indexRepo,
      );
    });

    tearDown(() {
      db.raw.close();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('applies measured WAL settings on disk database (SCN-14)', () {
      final mode = db.raw.select('PRAGMA journal_mode').first.columnAt(0);
      final syncMode = db.raw.select('PRAGMA synchronous').first.columnAt(0);
      final autoCp =
          db.raw.select('PRAGMA wal_autocheckpoint').first.columnAt(0);
      expect(mode, 'wal');
      expect(syncMode, 1); // NORMAL = 1
      expect(autoCp, 4000);
    });

    test('persists entries and incremental directory aggregates (SCN-12, SCN-13)', () async {
      final root = Directory('${tempDir.path}/scan_root')..createSync();
      final subA = Directory('${root.path}/photos')..createSync();
      final subB = Directory('${root.path}/docs')..createSync();
      File('${subA.path}/a.jpg').writeAsBytesSync(List<int>.filled(1000, 1));
      File('${subA.path}/b.png').writeAsBytesSync(List<int>.filled(2500, 2));
      File('${subB.path}/readme.pdf').writeAsBytesSync(List<int>.filled(500, 3));
      File('${root.path}/root.txt').writeAsBytesSync(List<int>.filled(250, 4));

      final handle = await scanService.startScan(
        PersistentScanRequest(
          rootPath: root.path,
          concurrencyOverride: 2,
          writerConfig: const BatchedIndexWriterConfig(batchSize: 2),
        ),
      );
      final res = await handle.result;

      expect(res.status, ScanSessionStatus.completed);
      expect(res.coverageStatus, EnumerationCoverageStatus.complete);
      expect(res.isStale, isFalse);
      expect(res.filesDiscovered, 4);

      final rootEntry = await indexRepo.getByPath(root.path);
      final photosEntry = await indexRepo.getByPath(subA.path);
      final docsEntry = await indexRepo.getByPath(subB.path);
      expect(rootEntry, isNotNull);
      expect(photosEntry, isNotNull);
      expect(docsEntry, isNotNull);

      final rootAgg = await indexRepo.getDirectoryAggregate(rootEntry!.id!);
      final photosAgg = await indexRepo.getDirectoryAggregate(photosEntry!.id!);
      final docsAgg = await indexRepo.getDirectoryAggregate(docsEntry!.id!);

      expect(rootAgg, isNotNull);
      expect(rootAgg!.directFileCount, 1);
      expect(rootAgg.directDirCount, 2);
      expect(rootAgg.recursiveFileCount, 4);
      expect(rootAgg.recursiveDirCount, 2);
      expect(rootAgg.logicalSizeBytes, 4250);

      expect(photosAgg!.directFileCount, 2);
      expect(photosAgg.recursiveFileCount, 2);
      expect(photosAgg.logicalSizeBytes, 3500);
      final photosCats =
          jsonDecode(photosAgg.categoryBreakdownJson) as Map<String, dynamic>;
      expect(photosCats['images'], 3500);

      expect(docsAgg!.directFileCount, 1);
      expect(docsAgg.logicalSizeBytes, 500);
    });

    test('triggers bounded writer queue backpressure at high/low water (SCN-16)', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final vol = await volumeRepo.upsertVolume(
        IndexVolume(
          volumeKey: 'bp-vol',
          mountPath: '/bp',
          lastSeenAt: now,
          createdAt: now,
          updatedAt: now,
        ),
      );
      final session = await sessionRepo.startSession(
        volumeId: vol.id!,
        rootPath: '/bp',
      );

      var highCount = 0;
      var lowCount = 0;
      final writer = BatchedIndexWriter(
        database: db,
        session: session,
        config: const BatchedIndexWriterConfig(
          batchSize: 10,
          maxQueuedEntries: 5,
          lowWaterEntries: 2,
        ),
        onHighWater: () => highCount++,
        onLowWater: () => lowCount++,
      );

      final entries = List<EnumeratedEntry>.generate(
        8,
        (i) => EnumeratedEntry(
          path: '/bp/f_$i.txt',
          parentPath: '/bp',
          name: 'f_$i.txt',
          kind: EnumeratedEntryKind.file,
          logicalSizeBytes: 100,
          allocatedSizeBytes: 100,
          modifiedAtMs: now,
          categoryKey: 'documents',
        ),
      );

      writer.enqueue(entries);
      expect(highCount, 1);
      expect(lowCount, 0);
      expect(writer.queuedCount, 8);

      writer.flush();
      expect(lowCount, 1);
      expect(writer.queuedCount, 0);
      expect(writer.totalWrittenEntries, 8);
      writer.close();
    });

    test('resumes idempotently from durable checkpoint without double-counting (SCN-15)', () async {
      final root = Directory('${tempDir.path}/resume_root')..createSync();
      final dir1 = Directory('${root.path}/d1')..createSync();
      final dir2 = Directory('${root.path}/d2')..createSync();
      File('${dir1.path}/f1.txt').writeAsBytesSync(List<int>.filled(400, 1));
      File('${dir2.path}/f2.txt').writeAsBytesSync(List<int>.filled(600, 2));

      final now = DateTime.now().millisecondsSinceEpoch;
      final vol = await volumeRepo.upsertVolume(
        IndexVolume(
          volumeKey: 'path:${root.path}',
          mountPath: root.path,
          lastSeenAt: now,
          createdAt: now,
          updatedAt: now,
        ),
      );
      final session = await sessionRepo.startSession(
        volumeId: vol.id!,
        rootPath: root.path,
      );

      // Simulate a partial run that committed dir1 + f1.txt and checkpointed dir2.
      final writer = BatchedIndexWriter(database: db, session: session);
      writer.enqueue(<EnumeratedEntry>[
        EnumeratedEntry(
          path: root.path,
          parentPath: tempDir.path,
          name: 'resume_root',
          kind: EnumeratedEntryKind.directory,
          modifiedAtMs: now,
          categoryKey: 'folder',
        ),
        EnumeratedEntry(
          path: dir1.path,
          parentPath: root.path,
          name: 'd1',
          kind: EnumeratedEntryKind.directory,
          modifiedAtMs: now,
          categoryKey: 'folder',
        ),
        EnumeratedEntry(
          path: '${dir1.path}/f1.txt',
          parentPath: dir1.path,
          name: 'f1.txt',
          kind: EnumeratedEntryKind.file,
          logicalSizeBytes: 400,
          allocatedSizeBytes: 400,
          modifiedAtMs: now,
          categoryKey: 'documents',
        ),
      ]);
      // Include dir1 again in pendingDirs to also prove idempotency on overlap!
      writer.flush(
        checkpoint: ScanCheckpointCursor(
          rootPath: root.path,
          pendingDirs: <String>[dir1.path, dir2.path],
          lastCommittedPath: dir1.path,
        ),
      );
      writer.close();
      await sessionRepo.finishSession(
        session.id!,
        status: ScanSessionStatus.paused,
      );

      final incomplete = await scanService.listIncompleteSessions();
      expect(incomplete.map((s) => s.id), contains(session.id));

      final resumed = await scanService.resumeScan(
        session.id!,
        options: const PersistentScanOptions(concurrencyOverride: 1),
      );
      final res = await resumed.result;
      expect(res.status, ScanSessionStatus.completed);

      final rootEntry = await indexRepo.getByPath(root.path);
      final rootAgg = await indexRepo.getDirectoryAggregate(rootEntry!.id!);
      // Must be 1000 bytes (400 + 600), NOT 1400!
      expect(rootAgg!.logicalSizeBytes, 1000);
      expect(rootAgg.recursiveFileCount, 2);
    });

    test('supports pause/resume and cancel without corrupting index (SCN-22)', () async {
      final root = Directory('${tempDir.path}/ctrl_root')..createSync();
      for (var d = 0; d < 40; d++) {
        final sub = Directory('${root.path}/sub_$d')..createSync();
        for (var f = 0; f < 50; f++) {
          File('${sub.path}/file_$f.txt').writeAsStringSync('hello $d $f');
        }
      }

      // 1. Pause and resume in-flight.
      final handle1 = await scanService.startScan(
        PersistentScanRequest(
          rootPath: root.path,
          concurrencyOverride: 1,
          writerConfig: const BatchedIndexWriterConfig(batchSize: 50),
        ),
      );
      await handle1.pause();
      final pausedSession = await sessionRepo.getById(handle1.sessionId);
      expect(pausedSession?.status, ScanSessionStatus.paused);
      await handle1.resume();
      final res1 = await handle1.result;
      expect(res1.status, ScanSessionStatus.completed);
      expect(res1.filesDiscovered, 2000);

      // 2. Start a second scan and cancel it; entries remain intact and unseen
      // entries are marked stale (never deleted).
      final handle2 = await scanService.startScan(
        PersistentScanRequest(
          rootPath: root.path,
          concurrencyOverride: 1,
        ),
      );
      await handle2.cancel();
      final res2 = await handle2.result;
      expect(res2.status, ScanSessionStatus.cancelled);
      expect(res2.isStale, isTrue);

      final summary = await indexRepo.computeVolumeAccounting(res2.volumeId);
      expect(summary.entryCount, 2000);
    });

    test('never deletes entries on permission failure and marks stale (IDX-09)', () async {
      final root = Directory('${tempDir.path}/perm_root')..createSync();
      final locked = Directory('${root.path}/locked')..createSync();
      final ok = Directory('${root.path}/ok')..createSync();
      final secretFile = File('${locked.path}/secret.txt')
        ..writeAsStringSync('top secret');
      File('${ok.path}/public.txt').writeAsStringSync('public');

      // First complete scan sees both files.
      final h1 = await scanService.startScan(
        PersistentScanRequest(rootPath: root.path, concurrencyOverride: 1),
      );
      final r1 = await h1.result;
      expect(r1.filesDiscovered, 2);
      expect(r1.isStale, isFalse);

      // Lock directory to trigger permission failure on second scan.
      Process.runSync('chmod', <String>['000', locked.path]);
      try {
        final h2 = await scanService.startScan(
          PersistentScanRequest(rootPath: root.path, concurrencyOverride: 1),
        );
        final r2 = await h2.result;
        expect(r2.coverageStatus, EnumerationCoverageStatus.partial);
        expect(r2.isStale, isTrue);
        expect(r2.prunedEntries, 0);

        // secret.txt must still exist in the index, visibly marked stale!
        final preserved = await indexRepo.getByPath(secretFile.path);
        expect(preserved, isNotNull);
        expect(preserved!.freshnessState, IndexFreshnessState.stale);

        final session2 = await sessionRepo.getById(r2.sessionId);
        expect(session2?.isStale, isTrue);
      } finally {
        Process.runSync('chmod', <String>['755', locked.path]);
      }
    });

    test('preserves offline drive entries when drive is disconnected (IDX-09, IDX-10)', () async {
      final driveRoot = Directory('${tempDir.path}/ext_drive')..createSync();
      final photo = File('${driveRoot.path}/trip.jpg')
        ..writeAsBytesSync(List<int>.filled(2048, 7));

      final h1 = await scanService.startScan(
        PersistentScanRequest(
          rootPath: driveRoot.path,
          volumeKey: 'uuid:ext-drive-1',
          isRemovable: true,
          concurrencyOverride: 1,
        ),
      );
      final r1 = await h1.result;
      expect(r1.filesDiscovered, 1);

      // Disconnect drive (remove directory before second scan).
      driveRoot.deleteSync(recursive: true);

      final h2 = await scanService.startScan(
        PersistentScanRequest(
          rootPath: driveRoot.path,
          volumeKey: 'uuid:ext-drive-1',
          isRemovable: true,
          concurrencyOverride: 1,
        ),
      );
      final r2 = await h2.result;
      expect(r2.isVolumeOffline, isTrue);
      expect(r2.isStale, isTrue);
      expect(r2.prunedEntries, 0);

      final vol = await volumeRepo.getById(r2.volumeId);
      expect(vol?.isOnline, isFalse);

      final preserved = await indexRepo.getByPath(photo.path);
      expect(preserved, isNotNull);
      expect(preserved!.isVolumeOnline, isFalse);
    });

    test('prunes deleted files and updates directory aggregates after complete scan', () async {
      final root = Directory('${tempDir.path}/prune_root')..createSync();
      final f1 = File('${root.path}/keep.txt')
        ..writeAsBytesSync(List<int>.filled(100, 1));
      final f2 = File('${root.path}/remove.txt')
        ..writeAsBytesSync(List<int>.filled(400, 2));

      final h1 = await scanService.startScan(
        PersistentScanRequest(rootPath: root.path, concurrencyOverride: 1),
      );
      await h1.result;

      f2.deleteSync();

      final h2 = await scanService.startScan(
        PersistentScanRequest(rootPath: root.path, concurrencyOverride: 1),
      );
      final r2 = await h2.result;
      expect(r2.status, ScanSessionStatus.completed);
      expect(r2.prunedEntries, 1);

      expect(await indexRepo.getByPath(f1.path), isNotNull);
      expect(await indexRepo.getByPath(f2.path), isNull);

      final rootEntry = await indexRepo.getByPath(root.path);
      final rootAgg = await indexRepo.getDirectoryAggregate(rootEntry!.id!);
      expect(rootAgg!.directFileCount, 1);
      expect(rootAgg.logicalSizeBytes, 100);
    });
  });
}
