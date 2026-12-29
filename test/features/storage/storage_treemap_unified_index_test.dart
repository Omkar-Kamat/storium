import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/models/trash_index_entry.dart';
import 'package:storage_keeper/core/database/models/unified_index_models.dart';
import 'package:storage_keeper/core/database/repositories/index_scan_session_repository.dart';
import 'package:storage_keeper/core/database/repositories/index_volume_repository.dart';
import 'package:storage_keeper/core/database/repositories/protected_locations_repository.dart';
import 'package:storage_keeper/core/database/repositories/unified_index_repository.dart';
import 'package:storage_keeper/core/services/safe_trash_models.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/features/dashboard/data/disk_space_provider.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_category.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_scan_models.dart';
import 'package:storage_keeper/features/storage/data/local_storage_explorer_service.dart';
import 'package:storage_keeper/features/storage/domain/storage_explorer_models.dart';
import 'package:storage_keeper/features/storage/domain/treemap_layout.dart';

class _StubDiskSpaceProvider implements DiskSpaceProvider {
  const _StubDiskSpaceProvider(this.stats);
  final DiskVolumeStats stats;

  @override
  Future<DiskVolumeStats> getVolumeStats(String path) async => stats;
}

class _NoopSafeTrashService implements SafeTrashService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<TrashPurgeResult> purgeExpired({DateTime? asOf}) async =>
      const TrashPurgeResult(
        purgedEntries: <TrashIndexEntry>[],
        freedBytes: 0,
        failures: <TrashPurgeFailure>[],
      );
}

void main() {
  late AppDatabase db;
  late SqliteIndexVolumeRepository volumeRepo;
  late SqliteIndexScanSessionRepository sessionRepo;
  late SqliteUnifiedIndexRepository indexRepo;
  late SqliteProtectedLocationsRepository protectedRepo;
  late LocalStorageExplorerService service;

  setUp(() async {
    db = AppDatabase.openInMemory();
    volumeRepo = SqliteIndexVolumeRepository(db);
    sessionRepo = SqliteIndexScanSessionRepository(db);
    indexRepo = SqliteUnifiedIndexRepository(db);
    protectedRepo = SqliteProtectedLocationsRepository(db);
    service = LocalStorageExplorerService(
      protectedLocationsRepository: protectedRepo,
      safeTrashService: _NoopSafeTrashService(),
      unifiedIndexRepository: indexRepo,
      indexScanSessionRepository: sessionRepo,
      diskSpaceProvider: const _StubDiskSpaceProvider(
        DiskVolumeStats(
          totalBytes: 10000000000,
          usedBytes: 6000000000,
          freeBytes: 4000000000,
          mountPath: '/home/user',
        ),
      ),
    );
  });

  tearDown(() {
    db.close();
  });

  test('reads aggregates, filters size/age/type/location, separates space, and collects review files (EXP-01 to EXP-07)', () async {
    final now = DateTime.now().toUtc();
    final nowMs = now.millisecondsSinceEpoch;
    final oldMs = now.subtract(const Duration(days: 120)).millisecondsSinceEpoch;

    final volume = await volumeRepo.upsertVolume(
      IndexVolume(
        volumeKey: 'vol-1',
        mountPath: '/home/user',
        lastSeenAt: nowMs,
        createdAt: nowMs,
        updatedAt: nowMs,
      ),
    );
    final session = await sessionRepo.startSession(
      volumeId: volume.id!,
      rootPath: '/home/user',
    );
    await sessionRepo.updateCheckpoint(session.id!, skippedCount: 7);
    await sessionRepo.finishSession(session.id!);

    final root = await indexRepo.upsertEntry(
      IndexEntry(
        volumeId: volume.id!,
        path: '/home/user',
        name: 'user',
        entryKind: IndexEntryKind.directory,
        modifiedAt: nowMs,
        indexedAt: nowMs,
      ),
    );
    final videosDir = await indexRepo.upsertEntry(
      IndexEntry(
        volumeId: volume.id!,
        parentId: root.id,
        path: '/home/user/Videos',
        name: 'Videos',
        entryKind: IndexEntryKind.directory,
        modifiedAt: nowMs,
        indexedAt: nowMs,
      ),
    );
    final docsDir = await indexRepo.upsertEntry(
      IndexEntry(
        volumeId: volume.id!,
        parentId: root.id,
        path: '/home/user/Documents',
        name: 'Documents',
        entryKind: IndexEntryKind.directory,
        modifiedAt: oldMs,
        indexedAt: nowMs,
      ),
    );

    final bigVideo = await indexRepo.upsertEntry(
      IndexEntry(
        volumeId: volume.id!,
        parentId: videosDir.id,
        path: '/home/user/Videos/movie.mp4',
        name: 'movie.mp4',
        entryKind: IndexEntryKind.file,
        category: StorageCategory.videos.storageKey,
        logicalSizeBytes: 500 * 1024 * 1024,
        allocatedSizeBytes: 500 * 1024 * 1024,
        modifiedAt: nowMs,
        indexedAt: nowMs,
      ),
    );
    await indexRepo.upsertEntry(
      IndexEntry(
        volumeId: volume.id!,
        parentId: docsDir.id,
        path: '/home/user/Documents/archive.pdf',
        name: 'archive.pdf',
        entryKind: IndexEntryKind.file,
        category: StorageCategory.documents.storageKey,
        logicalSizeBytes: 2 * 1024 * 1024,
        allocatedSizeBytes: 2 * 1024 * 1024,
        modifiedAt: oldMs,
        indexedAt: nowMs,
      ),
    );

    await indexRepo.upsertDirectoryAggregatesBatch([
      IndexDirectoryAggregate(
        directoryId: root.id!,
        volumeId: volume.id!,
        computedAt: nowMs,
        directDirCount: 2,
        recursiveFileCount: 2,
        recursiveDirCount: 2,
        logicalSizeBytes: 502 * 1024 * 1024,
        allocatedSizeBytes: 502 * 1024 * 1024,
        categoryBreakdownJson: '{"videos":524288000,"documents":2097152}',
      ),
      IndexDirectoryAggregate(
        directoryId: videosDir.id!,
        volumeId: volume.id!,
        computedAt: nowMs,
        directFileCount: 1,
        recursiveFileCount: 1,
        logicalSizeBytes: 500 * 1024 * 1024,
        allocatedSizeBytes: 500 * 1024 * 1024,
        categoryBreakdownJson: '{"videos":524288000}',
      ),
      IndexDirectoryAggregate(
        directoryId: docsDir.id!,
        volumeId: volume.id!,
        computedAt: nowMs,
        directFileCount: 1,
        recursiveFileCount: 1,
        logicalSizeBytes: 2 * 1024 * 1024,
        allocatedSizeBytes: 2 * 1024 * 1024,
        categoryBreakdownJson: '{"documents":2097152}',
      ),
    ]);

    // Browse root & check EXP-01 + EXP-07.
    final rootSnap = await service.browse(rootPath: '/home/user');
    expect(rootSnap.entries.length, 2);
    expect(rootSnap.entries.first.name, 'Videos');
    expect(rootSnap.entries.first.sizeBytes, 500 * 1024 * 1024);
    expect(rootSnap.spaceBreakdown.volumeIndexedBytes, 502 * 1024 * 1024);
    expect(rootSnap.spaceBreakdown.inaccessibleCount, 7);
    expect(
      rootSnap.spaceBreakdown.unaccountedBytes,
      6000000000 - 502 * 1024 * 1024,
    );
    expect(rootSnap.spaceBreakdown.volumeFreeBytes, 4000000000);

    // EXP-05: Filter by size >= 100 MB.
    final largeSnap = await service.browse(
      rootPath: '/home/user',
      sizeFilter: ExplorerSizeFilter.over100Mb,
    );
    expect(largeSnap.entries.map((e) => e.path), [bigVideo.path]);

    // EXP-05: Filter by age 90+ days.
    final oldSnap = await service.browse(
      rootPath: '/home/user',
      ageFilter: ExplorerAgeFilter.olderThan90Days,
    );
    expect(oldSnap.entries.map((e) => e.name), ['archive.pdf']);

    // EXP-05: Filter by location.
    final locSnap = await service.browse(
      rootPath: '/home/user',
      locationFilter: '/home/user/Documents',
    );
    expect(locSnap.entries.any((e) => e.name == 'movie.mp4'), isFalse);
    expect(locSnap.entries.any((e) => e.name == 'archive.pdf'), isTrue);

    // EXP-06: Collect files for review from a folder.
    final videosFolderEntry = rootSnap.entries.first;
    final reviewFiles = await service.collectFilesForReview(videosFolderEntry);
    expect(reviewFiles.map((e) => e.path), [bigVideo.path]);
  });

  test('browses and lays out treemap smoothly with 1,000,000 indexed files', () async {
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final volume = await volumeRepo.upsertVolume(
      IndexVolume(
        volumeKey: 'vol-1m',
        mountPath: '/home/user',
        lastSeenAt: nowMs,
        createdAt: nowMs,
        updatedAt: nowMs,
      ),
    );
    final root = await indexRepo.upsertEntry(
      IndexEntry(
        volumeId: volume.id!,
        path: '/home/user',
        name: 'user',
        entryKind: IndexEntryKind.directory,
        modifiedAt: nowMs,
        indexedAt: nowMs,
      ),
    );

    final folderIds = <int>[];
    for (var d = 0; d < 20; d++) {
      final dir = await indexRepo.upsertEntry(
        IndexEntry(
          volumeId: volume.id!,
          parentId: root.id,
          path: '/home/user/folder_$d',
          name: 'folder_$d',
          entryKind: IndexEntryKind.directory,
          modifiedAt: nowMs,
          indexedAt: nowMs,
        ),
      );
      folderIds.add(dir.id!);
    }

    // Bulk-insert 1,000,000 file rows in a single SQLite transaction.
    final raw = db.raw;
    raw.execute('BEGIN IMMEDIATE');
    final stmt = raw.prepare(
      'INSERT INTO index_entries ('
      'volume_id, parent_id, path, name, entry_kind, category, '
      'logical_size_bytes, allocated_size_bytes, modified_at, indexed_at'
      ") VALUES (?, ?, ?, ?, 'file', 'documents', 1024, 1024, ?, ?)",
    );
    try {
      for (var i = 0; i < 1000000; i++) {
        final d = i % 20;
        final pid = folderIds[d];
        stmt.execute(<Object?>[
          volume.id!,
          pid,
          '/home/user/folder_$d/f_$i.txt',
          'f_$i.txt',
          nowMs,
          nowMs,
        ]);
      }
    } finally {
      stmt.close();
    }
    raw.execute('COMMIT');

    await indexRepo.upsertDirectoryAggregatesBatch([
      IndexDirectoryAggregate(
        directoryId: root.id!,
        volumeId: volume.id!,
        computedAt: nowMs,
        directDirCount: 20,
        recursiveFileCount: 1000000,
        recursiveDirCount: 20,
        logicalSizeBytes: 1000000 * 1024,
        allocatedSizeBytes: 1000000 * 1024,
        categoryBreakdownJson: '{"documents":1024000000}',
      ),
      for (var d = 0; d < 20; d++)
        IndexDirectoryAggregate(
          directoryId: folderIds[d],
          volumeId: volume.id!,
          computedAt: nowMs,
          directFileCount: 50000,
          recursiveFileCount: 50000,
          logicalSizeBytes: 50000 * 1024,
          allocatedSizeBytes: 50000 * 1024,
          categoryBreakdownJson: '{"documents":51200000}',
        ),
    ]);

    final sw = Stopwatch()..start();
    final snap = await service.browse(rootPath: '/home/user');
    final nodes = SquarifiedTreemapLayout.compute(
      entries: snap.entries,
      width: 1000,
      height: 300,
    );
    sw.stop();

    expect(snap.totalFileCount, 1000000);
    expect(snap.entries.length, 20);
    expect(nodes.length, 20);
    expect(sw.elapsedMilliseconds, lessThan(250));
  });
}
