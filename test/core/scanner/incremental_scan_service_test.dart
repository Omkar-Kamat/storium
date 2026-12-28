import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/models/unified_index_models.dart';
import 'package:storage_keeper/core/database/repositories/index_volume_repository.dart';
import 'package:storage_keeper/core/database/repositories/unified_index_repository.dart';
import 'package:storage_keeper/core/scanner/filesystem_watcher.dart';
import 'package:storage_keeper/core/scanner/incremental_scan_service.dart';
import 'package:storage_keeper/core/scanner/persistent_scan_service.dart';
import 'package:storage_keeper/core/scanner/posix_lstat.dart';

class _FakeWatcher implements FilesystemWatcher {
  _FakeWatcher({
    required this.watchedRootPath,
    WatcherEventBatch? nextBatch,
  }) : _nextBatch = nextBatch ?? WatcherEventBatch.empty;

  @override
  final String? watchedRootPath;

  @override
  bool isWatching = true;

  WatcherEventBatch _nextBatch;

  final StreamController<void> _changes = StreamController<void>.broadcast();

  void setNextBatch(WatcherEventBatch batch) {
    _nextBatch = batch;
  }

  @override
  bool get needsReconciliation => _nextBatch.needsReconciliation;

  @override
  String? get reconciliationReason => _nextBatch.reconciliationReason;

  @override
  int get watchedDirectoryCount => isWatching ? 1 : 0;

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<WatcherStartResult> startWatching(
    String rootPath, {
    List<String> protectedPaths = const <String>[],
    String? homeDirectoryPath,
    bool crossMountBoundaries = false,
  }) async {
    isWatching = true;
    return const WatcherStartResult(
      attachedDirectories: 1,
      budgetExceeded: false,
      rootMissing: false,
    );
  }

  @override
  WatcherEventBatch drainEvents() {
    final batch = _nextBatch;
    _nextBatch = WatcherEventBatch.empty;
    return batch;
  }

  @override
  void markNeedsReconciliation(String reason) {
    _nextBatch = WatcherEventBatch(
      dirtyDirectories: _nextBatch.dirtyDirectories,
      dirtyPaths: _nextBatch.dirtyPaths,
      moveHints: _nextBatch.moveHints,
      needsReconciliation: true,
      reconciliationReason: reason,
    );
  }

  @override
  Future<void> stop() async {
    isWatching = false;
    await _changes.close();
  }
}

Future<void> _waitForEvents([
  Duration delay = const Duration(milliseconds: 120),
]) {
  return Future<void>.delayed(delay);
}

void main() {
  late Directory tempDir;
  late AppDatabase db;
  late DefaultPersistentScanService persistentScan;
  late DefaultIncrementalScanService incrementalScan;
  late SqliteUnifiedIndexRepository indexRepo;
  late SqliteIndexVolumeRepository volumeRepo;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('storium_incr_test_');
    db = AppDatabase.openInMemory();
    persistentScan = DefaultPersistentScanService(database: db);
    incrementalScan = DefaultIncrementalScanService(database: db);
    indexRepo = SqliteUnifiedIndexRepository(db);
    volumeRepo = SqliteIndexVolumeRepository(db);
  });

  tearDown(() async {
    db.close();
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<PersistentScanResult> initialScan(String rootPath) async {
    final handle = await persistentScan.startScan(
      PersistentScanRequest(rootPath: rootPath, concurrencyOverride: 2),
    );
    return handle.result;
  }

  test('no-change fast path returns immediately with 0 work', () async {
    final root = '${tempDir.path}/root';
    await Directory('$root/sub').create(recursive: true);
    await File('$root/a.txt').writeAsString('hello');
    await File('$root/sub/b.txt').writeAsString('world');

    final scanRes = await initialScan(root);
    expect(scanRes.status, ScanSessionStatus.completed);

    final watcher = InotifyFilesystemWatcher();
    final startRes = await watcher.startWatching(root);
    expect(startRes.attachedDirectories, 2);
    expect(startRes.budgetExceeded, isFalse);

    try {
      final res = await incrementalScan.refresh(
        IncrementalRefreshRequest(rootPath: root, watcher: watcher),
      );
      expect(res.mode, IncrementalRefreshMode.noChangesFastPath);
      expect(res.createdCount, 0);
      expect(res.changedCount, 0);
      expect(res.movedCount, 0);
      expect(res.deletedCount, 0);
      expect(res.isStale, isFalse);
    } finally {
      await watcher.stop();
    }
  });

  test(
    'targeted watcher detects created files, nested dirs, changes, and deletes',
    () async {
      final root = '${tempDir.path}/root';
      await Directory('$root/docs').create(recursive: true);
      await File('$root/docs/keep.txt').writeAsString('12345'); // 5 bytes
      await File('$root/docs/modify.txt').writeAsString('old'); // 3 bytes
      await File('$root/docs/remove.txt').writeAsString('gone'); // 4 bytes

      await initialScan(root);

      final watcher = InotifyFilesystemWatcher();
      await watcher.startWatching(root);

      try {
        // Create new file + new nested directory with a file.
        await File('$root/docs/created.txt').writeAsString('newfile'); // 7 bytes
        await Directory('$root/docs/nested').create(recursive: true);
        await File(
          '$root/docs/nested/deep.txt',
        ).writeAsString('deep1234'); // 8 bytes

        // Modify existing file.
        await File(
          '$root/docs/modify.txt',
        ).writeAsString('updated_content'); // 15 bytes

        // Delete existing file.
        await File('$root/docs/remove.txt').delete();

        await _waitForEvents();

        final res = await incrementalScan.refresh(
          IncrementalRefreshRequest(rootPath: root, watcher: watcher),
        );
        expect(res.mode, IncrementalRefreshMode.targetedWatcher);
        expect(res.createdCount, greaterThanOrEqualTo(3)); // nested + 2 files
        expect(res.changedCount, 1);
        expect(res.deletedCount, 1);
        expect(res.isStale, isFalse);

        // Verify index contents.
        expect(await indexRepo.getByPath('$root/docs/remove.txt'), isNull);
        final createdEntry = await indexRepo.getByPath(
          '$root/docs/created.txt',
        );
        expect(createdEntry, isNotNull);
        expect(createdEntry!.logicalSizeBytes, 7);

        final deepEntry = await indexRepo.getByPath(
          '$root/docs/nested/deep.txt',
        );
        expect(deepEntry, isNotNull);
        expect(deepEntry!.logicalSizeBytes, 8);

        final modifiedEntry = await indexRepo.getByPath(
          '$root/docs/modify.txt',
        );
        expect(modifiedEntry, isNotNull);
        expect(modifiedEntry!.logicalSizeBytes, 15);

        // Verify root directory aggregate: 5 + 7 + 8 + 15 = 35 bytes, 4 files.
        final rootEntry = await indexRepo.getByPath(root);
        expect(rootEntry, isNotNull);
        final rootAgg = await indexRepo.getDirectoryAggregate(rootEntry!.id!);
        expect(rootAgg, isNotNull);
        expect(rootAgg!.recursiveFileCount, 4);
        expect(rootAgg.logicalSizeBytes, 35);
      } finally {
        await watcher.stop();
      }
    },
  );

  test(
    'detects validated file move/rename via (dev, inode) and preserves analysis',
    () async {
      final root = '${tempDir.path}/root';
      await Directory('$root/inbox').create(recursive: true);
      await Directory('$root/archive').create(recursive: true);
      final srcFile = File('$root/inbox/photo.jpg');
      await srcFile.writeAsString('jpeg_payload_bytes'); // 18 bytes

      await initialScan(root);

      final origEntry = await indexRepo.getByPath('$root/inbox/photo.jpg');
      expect(origEntry, isNotNull);
      await indexRepo.upsertAnalysis(
        IndexEntryAnalysis(
          entryId: origEntry!.id!,
          sha256: 'deadbeef1234',
          validatedMtime: origEntry.modifiedAt,
          validatedSizeBytes: origEntry.logicalSizeBytes,
          validatedInode: origEntry.inode,
          analyzedAt: DateTime.now().toUtc().millisecondsSinceEpoch,
        ),
      );

      final watcher = InotifyFilesystemWatcher();
      await watcher.startWatching(root);

      try {
        await srcFile.rename('$root/archive/renamed.jpg');
        await _waitForEvents();

        final res = await incrementalScan.refresh(
          IncrementalRefreshRequest(rootPath: root, watcher: watcher),
        );
        expect(res.mode, IncrementalRefreshMode.targetedWatcher);
        expect(res.movedCount, 1);
        expect(res.deletedCount, 0);
        expect(res.createdCount, 0);

        expect(await indexRepo.getByPath('$root/inbox/photo.jpg'), isNull);
        final movedEntry = await indexRepo.getByPath(
          '$root/archive/renamed.jpg',
        );
        expect(movedEntry, isNotNull);
        expect(movedEntry!.id, origEntry.id);

        // Analysis preserved!
        final analysis = await indexRepo.getAnalysis(movedEntry.id!);
        expect(analysis, isNotNull);
        expect(analysis!.sha256, 'deadbeef1234');

        // Aggregates updated on inbox (0) and archive (1 file, 18 bytes).
        final inboxDir = await indexRepo.getByPath('$root/inbox');
        final archiveDir = await indexRepo.getByPath('$root/archive');
        final inboxAgg = await indexRepo.getDirectoryAggregate(inboxDir!.id!);
        final archiveAgg = await indexRepo.getDirectoryAggregate(
          archiveDir!.id!,
        );
        expect(inboxAgg!.recursiveFileCount, 0);
        expect(inboxAgg.logicalSizeBytes, 0);
        expect(archiveAgg!.recursiveFileCount, 1);
        expect(archiveAgg.logicalSizeBytes, 18);
      } finally {
        await watcher.stop();
      }
    },
  );

  test(
    'detects validated directory move/rename and updates descendant paths',
    () async {
      final root = '${tempDir.path}/root';
      await Directory('$root/a/project').create(recursive: true);
      await Directory('$root/b').create(recursive: true);
      await File('$root/a/project/notes.txt').writeAsString('notes123');

      await initialScan(root);

      final origFile = await indexRepo.getByPath('$root/a/project/notes.txt');
      expect(origFile, isNotNull);
      await indexRepo.upsertAnalysis(
        IndexEntryAnalysis(
          entryId: origFile!.id!,
          sha256: 'dirmovehash',
          validatedMtime: origFile.modifiedAt,
          validatedSizeBytes: origFile.logicalSizeBytes,
          validatedInode: origFile.inode,
          analyzedAt: DateTime.now().toUtc().millisecondsSinceEpoch,
        ),
      );

      final watcher = InotifyFilesystemWatcher();
      await watcher.startWatching(root);

      try {
        await Directory('$root/a/project').rename('$root/b/project_renamed');
        await _waitForEvents();

        final res = await incrementalScan.refresh(
          IncrementalRefreshRequest(rootPath: root, watcher: watcher),
        );
        expect(res.mode, IncrementalRefreshMode.targetedWatcher);
        expect(res.movedCount, greaterThanOrEqualTo(1));

        expect(await indexRepo.getByPath('$root/a/project'), isNull);
        expect(await indexRepo.getByPath('$root/a/project/notes.txt'), isNull);

        final movedFile = await indexRepo.getByPath(
          '$root/b/project_renamed/notes.txt',
        );
        expect(movedFile, isNotNull);
        expect(movedFile!.id, origFile.id);
        final analysis = await indexRepo.getAnalysis(movedFile.id!);
        expect(analysis?.sha256, 'dirmovehash');
      } finally {
        await watcher.stop();
      }
    },
  );

  test(
    'guards against inode reuse and invalidates stale analysis',
    () async {
      final root = '${tempDir.path}/root';
      await Directory(root).create(recursive: true);
      final fileA = File('$root/old_file.txt');
      await fileA.writeAsString('aaaaaaaaaa'); // 10 bytes

      await initialScan(root);
      final entryA = await indexRepo.getByPath('$root/old_file.txt');
      expect(entryA, isNotNull);
      await indexRepo.upsertAnalysis(
        IndexEntryAnalysis(
          entryId: entryA!.id!,
          sha256: 'stale_hash_for_a',
          validatedMtime: entryA.modifiedAt,
          validatedSizeBytes: entryA.logicalSizeBytes,
          validatedInode: entryA.inode,
          analyzedAt: DateTime.now().toUtc().millisecondsSinceEpoch,
        ),
      );

      // Create file B with different size, then simulate inode reuse by
      // pointing entryA's (device_id, inode) in SQLite to file B's real inode
      // while deleting file A on disk.
      await fileA.delete();
      final fileB = File('$root/new_file.txt');
      await fileB.writeAsString('brand_new_content_longer'); // 24 bytes

      final lstat = PosixLstat();
      final statB = lstat.lstat(fileB.path)!;
      lstat.dispose();

      db.raw.execute(
        'UPDATE index_entries SET device_id = ?, inode = ? WHERE id = ?',
        <Object?>[statB.deviceId, statB.inode, entryA.id],
      );

      // Run full reconciliation (same guard applies in targeted mode).
      final res = await incrementalScan.refresh(
        IncrementalRefreshRequest(rootPath: root, forceReconciliation: true),
      );
      expect(res.mode, IncrementalRefreshMode.fullReconciliation);
      expect(res.movedCount, 0);
      expect(res.inodeReuseCount, greaterThanOrEqualTo(1));
      expect(res.invalidatedAnalysisCount, greaterThanOrEqualTo(1));
      expect(res.deletedCount, 1);
      expect(res.createdCount, 1);

      expect(await indexRepo.getByPath('$root/old_file.txt'), isNull);
      expect(await indexRepo.getAnalysis(entryA.id!), isNull);
      final entryB = await indexRepo.getByPath('$root/new_file.txt');
      expect(entryB, isNotNull);
      expect(entryB!.logicalSizeBytes, 24);
      expect(await indexRepo.getAnalysis(entryB.id!), isNull);
    },
  );

  test(
    'does not assume directory mtime proves file contents are unchanged',
    () async {
      final root = '${tempDir.path}/root';
      final sub = Directory('$root/stable_dir');
      await sub.create(recursive: true);
      final target = File('${sub.path}/data.bin');
      await target.writeAsString('12345'); // 5 bytes

      await initialScan(root);
      final origEntry = await indexRepo.getByPath(target.path);
      await indexRepo.upsertAnalysis(
        IndexEntryAnalysis(
          entryId: origEntry!.id!,
          sha256: 'old_data_hash',
          validatedMtime: origEntry.modifiedAt,
          validatedSizeBytes: origEntry.logicalSizeBytes,
          validatedInode: origEntry.inode,
          analyzedAt: DateTime.now().toUtc().millisecondsSinceEpoch,
        ),
      );

      // Modify file contents (note: on POSIX, modifying a file does NOT change
      // parent directory's mtime anyway, and we verify reconciliation catches
      // it!).
      await target.writeAsString('123456789012345'); // 15 bytes

      // Reconcile offline changes (no watcher).
      final res = await incrementalScan.refresh(
        IncrementalRefreshRequest(rootPath: root),
      );
      expect(res.mode, IncrementalRefreshMode.fullReconciliation);
      expect(res.changedCount, 1);
      expect(res.invalidatedAnalysisCount, 1);

      final updated = await indexRepo.getByPath(target.path);
      expect(updated!.logicalSizeBytes, 15);
      expect(await indexRepo.getAnalysis(updated.id!), isNull);
    },
  );

  test(
    'reconciles missed events on watcher overflow, watcher loss, and offline changes',
    () async {
      final root = '${tempDir.path}/root';
      await Directory('$root/d1').create(recursive: true);
      await File('$root/d1/f1.txt').writeAsString('one');
      await initialScan(root);

      // 1. Overflow / watcher loss via _FakeWatcher.
      await File('$root/d1/f2.txt').writeAsString('two_bytes');
      final fakeWatcher = _FakeWatcher(
        watchedRootPath: root,
        nextBatch: const WatcherEventBatch(
          dirtyDirectories: <String>{},
          dirtyPaths: <String>{},
          moveHints: <WatcherMoveHint>[],
          needsReconciliation: true,
          reconciliationReason: 'dirty_queue_overflow',
        ),
      );

      final overflowRes = await incrementalScan.refresh(
        IncrementalRefreshRequest(rootPath: root, watcher: fakeWatcher),
      );
      expect(overflowRes.mode, IncrementalRefreshMode.fullReconciliation);
      expect(overflowRes.reconciliationReason, 'dirty_queue_overflow');
      expect(overflowRes.createdCount, 1);
      expect(await indexRepo.getByPath('$root/d1/f2.txt'), isNotNull);

      // 2. Real InotifyFilesystemWatcher budget exceeded -> reconciliation.
      await Directory('$root/d2').create(recursive: true);
      await File('$root/d2/f3.txt').writeAsString('three');
      final tightWatcher = InotifyFilesystemWatcher(maxWatchedDirectories: 1);
      final startRes = await tightWatcher.startWatching(root);
      expect(startRes.budgetExceeded, isTrue);
      expect(tightWatcher.needsReconciliation, isTrue);

      try {
        final budgetRes = await incrementalScan.refresh(
          IncrementalRefreshRequest(rootPath: root, watcher: tightWatcher),
        );
        expect(budgetRes.mode, IncrementalRefreshMode.fullReconciliation);
        expect(budgetRes.reconciliationReason, 'watch_budget_exceeded');
        expect(await indexRepo.getByPath('$root/d2/f3.txt'), isNotNull);

        // Subsequent refresh with the same budget-exhausted watcher must also
        // reconcile rather than assuming 0-dirty coverage.
        await File('$root/d2/f4.txt').writeAsString('four');
        final secondBudgetRes = await incrementalScan.refresh(
          IncrementalRefreshRequest(rootPath: root, watcher: tightWatcher),
        );
        expect(secondBudgetRes.mode, IncrementalRefreshMode.fullReconciliation);
        expect(await indexRepo.getByPath('$root/d2/f4.txt'), isNotNull);
      } finally {
        await tightWatcher.stop();
      }
    },
  );

  test('reconciles changes that occur during a scan', () async {
    final root = '${tempDir.path}/root';
    await Directory(root).create(recursive: true);
    for (var i = 0; i < 50; i++) {
      await File('$root/file_$i.txt').writeAsString('content_$i');
    }

    // Start watcher before scan so in-scan changes are captured.
    final watcher = InotifyFilesystemWatcher();
    await watcher.startWatching(root);

    try {
      final scanHandle = await persistentScan.startScan(
        PersistentScanRequest(rootPath: root, concurrencyOverride: 1),
      );

      // Mutate a file concurrently while the scan runs.
      await File('$root/during_scan.txt').writeAsString('created_during_scan');
      await scanHandle.result;
      await _waitForEvents();

      final res = await incrementalScan.refresh(
        IncrementalRefreshRequest(rootPath: root, watcher: watcher),
      );
      expect(
        res.mode,
        anyOf(
          IncrementalRefreshMode.targetedWatcher,
          IncrementalRefreshMode.fullReconciliation,
        ),
      );
      final entry = await indexRepo.getByPath('$root/during_scan.txt');
      expect(entry, isNotNull);
      expect(entry!.logicalSizeBytes, 19);
    } finally {
      await watcher.stop();
    }
  });

  test('preserves entries when target root/volume is offline', () async {
    final root = '${tempDir.path}/removable_drive';
    await Directory(root).create(recursive: true);
    await File('$root/video.mp4').writeAsString('video_bytes');

    final scanRes = await initialScan(root);
    expect(scanRes.filesDiscovered, 1);

    // Simulate drive disconnection.
    await Directory(root).delete(recursive: true);

    final res = await incrementalScan.refresh(
      IncrementalRefreshRequest(rootPath: root),
    );
    expect(res.mode, IncrementalRefreshMode.offlineVolume);
    expect(res.isVolumeOffline, isTrue);
    expect(res.deletedCount, 0);

    final vol = await volumeRepo.getByKey('path:$root');
    expect(vol!.isOnline, isFalse);
    expect(await indexRepo.getByPath('$root/video.mp4'), isNotNull);
  });

  test('targeted refresh stays proportional to changed files', () async {
    final root = '${tempDir.path}/large_root';
    for (var d = 0; d < 20; d++) {
      final dir = Directory('$root/dir_$d');
      await dir.create(recursive: true);
      for (var f = 0; f < 50; f++) {
        await File('${dir.path}/f_$f.txt').writeAsString('x');
      }
    }

    await initialScan(root);

    final watcher = InotifyFilesystemWatcher();
    await watcher.startWatching(root);

    try {
      await File('$root/dir_7/f_12.txt').writeAsString('modified_single_file');
      await _waitForEvents();

      final res = await incrementalScan.refresh(
        IncrementalRefreshRequest(rootPath: root, watcher: watcher),
      );
      expect(res.mode, IncrementalRefreshMode.targetedWatcher);
      expect(res.changedCount, 1);
      // Only dir_7's 50 children were checked, not all 1,000 files.
      expect(res.unchangedCount, 49);
    } finally {
      await watcher.stop();
    }
  });
}
