import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:storage_keeper/core/database/database.dart';

import '../../fixtures/index_reference_fixture.dart';

void main() {
  group('Unified Index Storage Layer (IDX-01 to IDX-07, IDX-09, IDX-10)', () {
    late AppDatabase db;
    late IndexVolumeRepository volumeRepo;
    late IndexScanSessionRepository sessionRepo;
    late UnifiedIndexRepository indexRepo;

    setUp(() {
      db = AppDatabase.openInMemory();
      volumeRepo = SqliteIndexVolumeRepository(db);
      sessionRepo = SqliteIndexScanSessionRepository(db);
      indexRepo = SqliteUnifiedIndexRepository(db);
    });

    tearDown(() {
      db.close();
    });

    test('creates all 5 V4 shared index tables and upgrades V3 DB cleanly', () {
      final rows = db.raw.select(
        "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name",
      );
      final tableNames = rows.map((row) => row['name'] as String).toSet();

      expect(
        tableNames,
        containsAll(<String>[
          AppDatabaseSchema.indexVolumesTable,
          AppDatabaseSchema.indexScanSessionsTable,
          AppDatabaseSchema.indexEntriesTable,
          AppDatabaseSchema.indexDirectoryAggregatesTable,
          AppDatabaseSchema.indexEntryAnalysisTable,
        ]),
      );

      // Verify V3 -> V4 upgrade preserves existing V3 tables and data.
      final tempDir = Directory.systemTemp.createTempSync('storium_v4_mig_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final dbPath = '${tempDir.path}/storage_keeper.db';

      final rawV3 = sqlite3.open(dbPath);
      try {
        rawV3.execute('PRAGMA foreign_keys = ON');
        for (final stmt in AppDatabaseSchema.createV1Statements) {
          rawV3.execute(stmt);
        }
        for (final stmt in AppDatabaseSchema.createV2Statements) {
          rawV3.execute(stmt);
        }
        for (final stmt in AppDatabaseSchema.createV3Statements) {
          rawV3.execute(stmt);
        }
        rawV3.execute(
          'INSERT INTO settings (key, value, value_type, updated_at) '
          "VALUES ('theme_mode', 'dark', 'string', 1766100000000)",
        );
        rawV3.execute('PRAGMA user_version = 3');
      } finally {
        rawV3.close();
      }

      final upgraded = AppDatabase.openAtPath(dbPath);
      addTearDown(upgraded.close);
      expect(upgraded.schemaVersion, AppDatabaseSchema.currentVersion);
      final setting = upgraded.raw.select(
        "SELECT value FROM settings WHERE key = 'theme_mode'",
      );
      expect(setting.first.columnAt(0), 'dark');
    });

    test('computes separate logical vs allocated sizes and hard-link-aware '
        'physical accounting against reference fixture (IDX-03, IDX-04)', () async {
      final seed = await IndexReferenceFixtureBuilder.seedReferenceTree(db);

      final volumeSummary = await indexRepo.computeVolumeAccounting(
        seed.primaryVolume.id!,
      );
      expect(volumeSummary.entryCount, seed.expected.primaryEntryCount);
      expect(
        volumeSummary.uniqueInodeCount,
        seed.expected.primaryUniqueInodeCount,
      );
      expect(
        volumeSummary.logicalSizeBytes,
        seed.expected.primaryLogicalBytes,
      );
      expect(
        volumeSummary.allocatedSizeBytes,
        seed.expected.primaryAllocatedBytes,
      );
      expect(volumeSummary.logicalMinusAllocatedBytes, greaterThan(0));

      final docsSummary = await indexRepo.computeSubtreeAccounting(
        seed.docsDir.id!,
      );
      expect(docsSummary.entryCount, seed.expected.docsSubtreeEntryCount);
      expect(
        docsSummary.uniqueInodeCount,
        seed.expected.docsSubtreeUniqueInodeCount,
      );
      expect(
        docsSummary.logicalSizeBytes,
        seed.expected.docsSubtreeLogicalBytes,
      );
      expect(
        docsSummary.allocatedSizeBytes,
        seed.expected.docsSubtreeAllocatedBytes,
      );

      // Verify hard-link lookup by (volumeId, deviceId, inode).
      final hardLinks = await indexRepo.getByInode(
        volumeId: seed.primaryVolume.id!,
        deviceId: 2049,
        inode: 1002,
      );
      expect(hardLinks, hasLength(2));
      expect(hardLinks.every((e) => e.isHardLinked && e.linkCount == 2), isTrue);
    });

    test('persists directory aggregates and entry analysis/fingerprints '
        '(IDX-05, IDX-06)', () async {
      final seed = await IndexReferenceFixtureBuilder.seedReferenceTree(db);
      final now = DateTime.now().millisecondsSinceEpoch;

      await indexRepo.upsertDirectoryAggregatesBatch(<IndexDirectoryAggregate>[
        IndexDirectoryAggregate(
          directoryId: seed.docsDir.id!,
          volumeId: seed.primaryVolume.id!,
          directFileCount: 3,
          directDirCount: 1,
          recursiveFileCount: seed.expected.docsSubtreeEntryCount,
          recursiveDirCount: 1,
          logicalSizeBytes: seed.expected.docsSubtreeLogicalBytes,
          allocatedSizeBytes: seed.expected.docsSubtreeAllocatedBytes,
          uniqueInodeCount: seed.expected.docsSubtreeUniqueInodeCount,
          categoryBreakdownJson: '{"documents":2048,"archives":10485760}',
          scanGeneration: seed.sessionPrimaryGen1.generation,
          computedAt: now,
        ),
        IndexDirectoryAggregate(
          directoryId: seed.photosDir.id!,
          volumeId: seed.primaryVolume.id!,
          directFileCount: 1,
          recursiveFileCount: 1,
          logicalSizeBytes: 250000,
          allocatedSizeBytes: 253952,
          uniqueInodeCount: 1,
          categoryBreakdownJson: '{"photos":250000}',
          scanGeneration: seed.sessionPrimaryGen1.generation,
          computedAt: now,
        ),
      ]);

      final childAggs = await indexRepo.listChildAggregates(seed.rootDir.id!);
      expect(childAggs, hasLength(2));
      expect(childAggs.first.directoryId, seed.docsDir.id);
      expect(childAggs.last.directoryId, seed.photosDir.id);

      final reportEntry = (await indexRepo.getByPath(
        '/home/tester/Documents/report.pdf',
      ))!;
      await indexRepo.upsertAnalysis(
        IndexEntryAnalysis(
          entryId: reportEntry.id!,
          partialHash: 'fnv1a:abcd',
          sha256: 'sha256:deadbeef',
          validatedMtime: reportEntry.modifiedAt,
          validatedSizeBytes: reportEntry.logicalSizeBytes,
          validatedInode: reportEntry.inode,
          analyzedAt: now,
        ),
      );

      final analysis = await indexRepo.getAnalysis(reportEntry.id!);
      expect(analysis?.sha256, 'sha256:deadbeef');
      final bySha = await indexRepo.findBySha256('sha256:deadbeef');
      expect(bySha, hasLength(1));
      expect(bySha.first.path, reportEntry.path);
    });

    test('supports keyset pagination without duplicates or gaps across pages '
        '(IDX-07)', () async {
      final volume = await volumeRepo.upsertVolume(
        const IndexVolume(
          volumeKey: 'uuid:keyset-test',
          deviceId: 42,
          mountPath: '/mnt/keyset',
          lastSeenAt: 1000,
          createdAt: 1000,
          updatedAt: 1000,
        ),
      );
      final root = await indexRepo.upsertEntry(
        IndexEntry(
          volumeId: volume.id!,
          path: '/mnt/keyset',
          name: 'keyset',
          entryKind: IndexEntryKind.directory,
          category: 'folder',
          modifiedAt: 1000,
          indexedAt: 1000,
        ),
      );

      // Insert 125 files with some identical sizes to exercise tie-breaking.
      final entries = List<IndexEntry>.generate(125, (i) {
        final padded = i.toString().padLeft(3, '0');
        return IndexEntry(
          volumeId: volume.id!,
          parentId: root.id,
          path: '/mnt/keyset/file_$padded.dat',
          name: 'file_$padded.dat',
          entryKind: IndexEntryKind.file,
          category: i.isEven ? 'documents' : 'other',
          logicalSizeBytes: ((i % 10) + 1) * 1000,
          allocatedSizeBytes: ((i % 10) + 1) * 4096,
          modifiedAt: 1000 + i,
          indexedAt: 1000,
        );
      });
      await indexRepo.upsertBatch(entries);

      // Walk all pages sorted by logicalSizeDesc (page size 23).
      final collectedIds = <int>[];
      IndexKeysetCursor? cursor;
      var pageCount = 0;
      do {
        final page = await indexRepo.listChildrenKeyset(
          parentId: root.id,
          sortBy: IndexSortField.logicalSizeDesc,
          after: cursor,
          limit: 23,
        );
        pageCount++;
        for (var i = 1; i < page.items.length; i++) {
          expect(
            page.items[i].logicalSizeBytes,
            lessThanOrEqualTo(page.items[i - 1].logicalSizeBytes),
          );
        }
        collectedIds.addAll(page.items.map((e) => e.id!));
        cursor = page.nextCursor;
      } while (cursor != null);

      expect(pageCount, 6);
      expect(collectedIds, hasLength(125));
      expect(collectedIds.toSet(), hasLength(125));

      // Filtered query with keyset pagination by nameAsc.
      final filtered = await indexRepo.queryEntriesKeyset(
        const IndexEntryQuery(
          category: 'documents',
          minLogicalSizeBytes: 5000,
          sortBy: IndexSortField.nameAsc,
        ),
        limit: 10,
      );
      expect(filtered.items, hasLength(10));
      expect(filtered.hasMore, isTrue);
      expect(filtered.items.every((e) => e.category == 'documents'), isTrue);
    });

    test('tracks scan generations, checkpoints, and incomplete scans without '
        'deleting unverified entries (IDX-09)', () async {
      final seed = await IndexReferenceFixtureBuilder.seedReferenceTree(db);

      final gen2 = await sessionRepo.startSession(
        volumeId: seed.primaryVolume.id!,
        rootPath: '/home/tester',
        kind: ScanKind.incremental,
        startedAt: 1766100010000,
      );
      expect(gen2.generation, 2);
      expect(gen2.status, ScanSessionStatus.running);

      await sessionRepo.updateCheckpoint(
        gen2.id!,
        checkpointCursor: '/home/tester/Documents',
        filesDiscovered: 2,
        dirsDiscovered: 2,
      );
      await sessionRepo.finishSession(
        gen2.id!,
        status: ScanSessionStatus.paused,
      );

      final incomplete = await sessionRepo.listIncompleteSessions();
      expect(incomplete, hasLength(1));
      expect(incomplete.first.checkpointCursor, '/home/tester/Documents');

      // Incomplete scan marks unseen entries as stale instead of deleting them.
      final markedStale = await indexRepo.markUnseenAsStale(
        volumeId: seed.primaryVolume.id!,
        currentGeneration: gen2.generation,
        rootPathPrefix: '/home/tester/Pictures',
      );
      expect(markedStale, 2); // Pictures dir + holiday.jpg

      final holiday = await indexRepo.getByPath(
        '/home/tester/Pictures/holiday.jpg',
      );
      expect(holiday, isNotNull);
      expect(holiday!.freshnessState, IndexFreshnessState.stale);
    });

    test('preserves offline volume entries and never treats disconnected '
        'volumes as deleted (IDX-10)', () async {
      final seed = await IndexReferenceFixtureBuilder.seedReferenceTree(db);

      // Disconnect the external BackupDrive.
      await volumeRepo.setOnlineState(
        seed.externalVolume.id!,
        isOnline: false,
        seenAt: 1766100020000,
      );

      final offlineVol = await volumeRepo.getById(seed.externalVolume.id!);
      expect(offlineVol?.isOnline, isFalse);
      expect(offlineVol?.deviceId, isNull);

      // Entries remain searchable and marked offline.
      final allVideos = await indexRepo.queryEntriesKeyset(
        const IndexEntryQuery(category: 'videos'),
      );
      expect(allVideos.items, hasLength(1));
      expect(allVideos.items.first.isVolumeOnline, isFalse);

      final onlineOnlyVideos = await indexRepo.queryEntriesKeyset(
        const IndexEntryQuery(category: 'videos', onlineOnly: true),
      );
      expect(onlineOnlyVideos.items, isEmpty);

      // Even if pruneDeletedInGeneration is called against an offline volume,
      // it refuses to delete disconnected entries.
      final prunedOffline = await indexRepo.pruneDeletedInGeneration(
        volumeId: seed.externalVolume.id!,
        completedGeneration: 99,
      );
      expect(prunedOffline, 0);

      final offlineSummary = await indexRepo.computeVolumeAccounting(
        seed.externalVolume.id!,
      );
      expect(offlineSummary.entryCount, seed.expected.offlineEntryCount);
      expect(
        offlineSummary.logicalSizeBytes,
        seed.expected.offlineLogicalBytes,
      );

      // Reconnecting restores online visibility.
      await volumeRepo.setOnlineState(
        seed.externalVolume.id!,
        isOnline: true,
        deviceId: 2099,
        seenAt: 1766100030000,
      );
      final reconnectedVideos = await indexRepo.queryEntriesKeyset(
        const IndexEntryQuery(category: 'videos', onlineOnly: true),
      );
      expect(reconnectedVideos.items, hasLength(1));
      expect(reconnectedVideos.items.first.isVolumeOnline, isTrue);
    });
  });
}
