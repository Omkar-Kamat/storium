import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/models/scan_snapshot_entry.dart';
import 'package:storage_keeper/core/database/models/storage_snapshot_record.dart';
import 'package:storage_keeper/core/database/repositories/scan_snapshots_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/storage_snapshots_repository.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_category.dart';
import 'package:storage_keeper/features/storage/data/local_snapshot_retention_service.dart';
import 'package:storage_keeper/features/storage/data/local_storage_timeline_service.dart';
import 'package:storage_keeper/features/storage/domain/snapshot_retention_policy.dart';
import 'package:storage_keeper/features/storage/domain/storage_timeline_models.dart';

class _FakePathExistenceChecker implements SnapshotPathExistenceChecker {
  _FakePathExistenceChecker(this.existingPaths);

  final Set<String> existingPaths;

  @override
  Future<bool> exists(String path) async => existingPaths.contains(path);
}

void main() {
  late AppDatabase database;
  late SqliteScanSnapshotsRepository repository;
  late LocalStorageTimelineService service;

  setUp(() {
    database = AppDatabase.openInMemory();
    repository = SqliteScanSnapshotsRepository(database);
    service = LocalStorageTimelineService(snapshotsRepository: repository);
  });

  tearDown(() {
    database.close();
  });

  String encodeCategories(Map<StorageCategory, int> bytesByCategory) {
    final map = <String, Map<String, int>>{};
    for (final entry in bytesByCategory.entries) {
      map[entry.key.storageKey] = <String, int>{
        'bytes': entry.value,
        'fileCount': 1,
      };
    }
    return jsonEncode(map);
  }

  Future<void> seedDay({
    required String date,
    required int rootBytes,
    required Map<StorageCategory, int> rootCategories,
    required Map<String, ({int bytes, Map<StorageCategory, int> cats})> folders,
  }) async {
    final createdAt = DateTime.parse('${date}T12:00:00Z');
    await repository.upsert(
      ScanSnapshotEntry(
        folderPath: '/home/user',
        snapshotDate: date,
        totalBytes: rootBytes,
        fileCount: 100,
        categoryBreakdownJson: encodeCategories(rootCategories),
        createdAt: createdAt,
      ),
    );
    for (final entry in folders.entries) {
      await repository.upsert(
        ScanSnapshotEntry(
          folderPath: entry.key,
          snapshotDate: date,
          totalBytes: entry.value.bytes,
          fileCount: 10,
          categoryBreakdownJson: encodeCategories(entry.value.cats),
          createdAt: createdAt,
        ),
      );
    }
  }

  test('returns none when no snapshots are saved', () async {
    final report = await service.loadReport(TimelinePeriod.days7);
    expect(report.historyStatus, TimelineHistoryStatus.none);
    expect(report.recordedDaysCount, 0);
  });

  test('returns singleSnapshot when only one day is recorded', () async {
    await seedDay(
      date: '2026-12-22',
      rootBytes: 1000,
      rootCategories: {StorageCategory.videos: 1000},
      folders: {
        '/home/user/Videos': (
          bytes: 1000,
          cats: {StorageCategory.videos: 1000},
        ),
      },
    );

    final report = await service.loadReport(TimelinePeriod.days7);
    expect(report.historyStatus, TimelineHistoryStatus.singleSnapshot);
    expect(report.currentDate, '2026-12-22');
    expect(report.currentBytes, 1000);
    expect(report.recordedDaysCount, 1);
  });

  test(
    'computes growth and shrinkage across 7, 30, and 90 days by category and folder',
    () async {
      await seedDay(
        date: '2026-09-20',
        rootBytes: 1000,
        rootCategories: {
          StorageCategory.videos: 400,
          StorageCategory.appsAndCaches: 300,
          StorageCategory.documents: 200,
          StorageCategory.other: 100,
        },
        folders: {
          '/home/user/Videos': (
            bytes: 400,
            cats: {StorageCategory.videos: 400},
          ),
          '/home/user/Projects': (
            bytes: 300,
            cats: {StorageCategory.appsAndCaches: 300},
          ),
          '/home/user/Downloads': (
            bytes: 200,
            cats: {StorageCategory.documents: 200},
          ),
          '/home/user/Misc': (
            bytes: 100,
            cats: {StorageCategory.other: 100},
          ),
        },
      );

      await seedDay(
        date: '2026-11-20',
        rootBytes: 1300,
        rootCategories: {
          StorageCategory.videos: 600,
          StorageCategory.appsAndCaches: 400,
          StorageCategory.documents: 200,
          StorageCategory.other: 100,
        },
        folders: {
          '/home/user/Videos': (
            bytes: 600,
            cats: {StorageCategory.videos: 600},
          ),
          '/home/user/Projects': (
            bytes: 400,
            cats: {StorageCategory.appsAndCaches: 400},
          ),
          '/home/user/Downloads': (
            bytes: 200,
            cats: {StorageCategory.documents: 200},
          ),
          '/home/user/Misc': (
            bytes: 100,
            cats: {StorageCategory.other: 100},
          ),
        },
      );

      await seedDay(
        date: '2026-12-15',
        rootBytes: 1600,
        rootCategories: {
          StorageCategory.videos: 600,
          StorageCategory.appsAndCaches: 700,
          StorageCategory.documents: 250,
          StorageCategory.other: 50,
        },
        folders: {
          '/home/user/Videos': (
            bytes: 600,
            cats: {StorageCategory.videos: 600},
          ),
          '/home/user/Projects': (
            bytes: 700,
            cats: {StorageCategory.appsAndCaches: 700},
          ),
          '/home/user/Downloads': (
            bytes: 250,
            cats: {StorageCategory.documents: 250},
          ),
          '/home/user/Misc': (
            bytes: 50,
            cats: {StorageCategory.other: 50},
          ),
        },
      );

      await seedDay(
        date: '2026-12-22',
        rootBytes: 2100,
        rootCategories: {
          StorageCategory.videos: 1100,
          StorageCategory.appsAndCaches: 800,
          StorageCategory.documents: 150,
          StorageCategory.other: 50,
        },
        folders: {
          '/home/user/Videos': (
            bytes: 1100,
            cats: {StorageCategory.videos: 1100},
          ),
          '/home/user/Projects': (
            bytes: 800,
            cats: {StorageCategory.appsAndCaches: 800},
          ),
          '/home/user/Downloads': (
            bytes: 150,
            cats: {StorageCategory.documents: 150},
          ),
          '/home/user/Misc': (
            bytes: 50,
            cats: {StorageCategory.other: 50},
          ),
        },
      );

      // 7-day report: 2026-12-15 -> 2026-12-22 (+500 bytes)
      final r7 = await service.loadReport(TimelinePeriod.days7);
      expect(r7.historyStatus, TimelineHistoryStatus.ready);
      expect(r7.baselineDate, '2026-12-15');
      expect(r7.currentDate, '2026-12-22');
      expect(r7.netDeltaBytes, 500);
      expect(r7.isPartialWindow, isFalse);

      final videos7 = r7.folderChanges.firstWhere(
        (f) => f.folderPath == '/home/user/Videos',
      );
      expect(videos7.deltaBytes, 500);
      expect(videos7.groupLabel, 'Videos');

      final projects7 = r7.folderChanges.firstWhere(
        (f) => f.folderPath == '/home/user/Projects',
      );
      expect(projects7.deltaBytes, 100);
      expect(projects7.groupLabel, 'Development projects');

      final downloads7 = r7.folderChanges.firstWhere(
        (f) => f.folderPath == '/home/user/Downloads',
      );
      expect(downloads7.deltaBytes, -100);
      expect(downloads7.groupLabel, 'Downloads');

      final misc7 = r7.folderChanges.firstWhere(
        (f) => f.folderPath == '/home/user/Misc',
      );
      expect(misc7.groupLabel, 'Other files');

      // 30-day report: 2026-11-20 -> 2026-12-22 (+800 bytes)
      final r30 = await service.loadReport(TimelinePeriod.days30);
      expect(r30.baselineDate, '2026-11-20');
      expect(r30.netDeltaBytes, 800);

      // 90-day report: 2026-09-20 -> 2026-12-22 (+1100 bytes)
      final r90 = await service.loadReport(TimelinePeriod.days90);
      expect(r90.baselineDate, '2026-09-20');
      expect(r90.netDeltaBytes, 1100);
      expect(r90.fileDetailStatus, SnapshotFileDetailStatus.aggregateOnly);
      expect(r90.addedFiles, isEmpty);
      expect(r90.removedFiles, isEmpty);
      expect(r90.grownFiles, isEmpty);
    },
  );

  group('V3 compact snapshots (SNP-01 to SNP-06)', () {
    late SqliteStorageSnapshotsRepository v3Repo;
    late LocalSnapshotRetentionService retentionService;
    late Set<String> existingPaths;
    late LocalStorageTimelineService v3Service;

    setUp(() {
      v3Repo = SqliteStorageSnapshotsRepository(database);
      final settingsService = DefaultSettingsService(
        SqliteSettingsRepository(database),
      );
      retentionService = LocalSnapshotRetentionService(
        settingsService: settingsService,
        snapshotsRepository: v3Repo,
        clock: () => DateTime.utc(2026, 12, 29, 12),
      );
      existingPaths = <String>{
        '/home/user/Videos',
        '/home/user/Videos/new_clip.mp4',
        '/home/user/Videos/growing.log',
      };
      v3Service = LocalStorageTimelineService(
        snapshotsRepository: repository,
        storageSnapshotsRepository: v3Repo,
        retentionService: retentionService,
        pathExistenceChecker: _FakePathExistenceChecker(existingPaths),
        clock: () => DateTime.utc(2026, 12, 29, 12),
      );
    });

    test(
      'compares any two snapshots across volumes and surfaces added, removed, '
      'grown files and largest contributors with location existence (SNP-01..05)',
      () async {
        // Seed two snapshots on primary volume and one on external drive.
        await v3Repo.upsertSnapshot(
          StorageSnapshotRecord(
            snapshotKey: 'vol-home::2026-12-20',
            volumeKey: 'vol-home',
            volumeLabel: 'Home NVMe',
            rootPath: '/home/user',
            snapshotDate: '2026-12-20',
            capturedAt: DateTime.utc(2026, 12, 20, 10),
            totalBytes: 2000 * 1024,
            allocatedBytes: 2000 * 1024,
            fileCount: 2,
            dirCount: 1,
            detailLevel: SnapshotDetailLevel.detailed,
            categoryBreakdown: const <String, int>{'videos': 2000 * 1024},
            folderSummaries: const <StorageSnapshotFolderSummary>[
              StorageSnapshotFolderSummary(
                folderPath: '/home/user/Videos',
                totalBytes: 2000 * 1024,
                fileCount: 2,
                categoryBreakdown: <String, int>{'videos': 2000 * 1024},
              ),
              StorageSnapshotFolderSummary(
                folderPath: '/home/user/OldTemp',
                totalBytes: 500 * 1024,
                fileCount: 1,
                categoryBreakdown: <String, int>{'other': 500 * 1024},
              ),
            ],
          ),
          files: <StorageSnapshotFileRecord>[
            StorageSnapshotFileRecord(
              path: '/home/user/Videos/growing.log',
              name: 'growing.log',
              parentPath: '/home/user/Videos',
              category: 'videos',
              sizeBytes: 1000 * 1024,
              modifiedAt: DateTime.utc(2026, 12, 20),
            ),
            StorageSnapshotFileRecord(
              path: '/home/user/OldTemp/deleted.iso',
              name: 'deleted.iso',
              parentPath: '/home/user/OldTemp',
              category: 'other',
              sizeBytes: 1000 * 1024,
              modifiedAt: DateTime.utc(2026, 12, 19),
            ),
          ],
        );

        await v3Repo.upsertSnapshot(
          StorageSnapshotRecord(
            snapshotKey: 'vol-home::2026-12-28',
            volumeKey: 'vol-home',
            volumeLabel: 'Home NVMe',
            rootPath: '/home/user',
            snapshotDate: '2026-12-28',
            capturedAt: DateTime.utc(2026, 12, 28, 10),
            totalBytes: 5000 * 1024,
            allocatedBytes: 5000 * 1024,
            fileCount: 2,
            dirCount: 1,
            skippedCount: 3,
            detailLevel: SnapshotDetailLevel.detailed,
            categoryBreakdown: const <String, int>{'videos': 5000 * 1024},
            folderSummaries: const <StorageSnapshotFolderSummary>[
              StorageSnapshotFolderSummary(
                folderPath: '/home/user/Videos',
                totalBytes: 5000 * 1024,
                fileCount: 2,
                categoryBreakdown: <String, int>{'videos': 5000 * 1024},
              ),
            ],
          ),
          files: <StorageSnapshotFileRecord>[
            StorageSnapshotFileRecord(
              path: '/home/user/Videos/growing.log',
              name: 'growing.log',
              parentPath: '/home/user/Videos',
              category: 'videos',
              sizeBytes: 2500 * 1024,
              modifiedAt: DateTime.utc(2026, 12, 28),
            ),
            StorageSnapshotFileRecord(
              path: '/home/user/Videos/new_clip.mp4',
              name: 'new_clip.mp4',
              parentPath: '/home/user/Videos',
              category: 'videos',
              sizeBytes: 2500 * 1024,
              modifiedAt: DateTime.utc(2026, 12, 28),
            ),
          ],
        );

        await v3Repo.upsertSnapshot(
          StorageSnapshotRecord(
            snapshotKey: 'vol-usb::2026-12-28',
            volumeKey: 'vol-usb',
            volumeLabel: 'Backup Drive',
            rootPath: '/media/usb',
            snapshotDate: '2026-12-28',
            capturedAt: DateTime.utc(2026, 12, 28, 11),
            totalBytes: 9000,
            allocatedBytes: 9000,
            fileCount: 1,
            dirCount: 1,
            detailLevel: SnapshotDetailLevel.detailed,
          ),
        );

        final report = await v3Service.loadReport(
          TimelinePeriod.days7,
          volumeKey: 'vol-home',
          baselineSnapshotKey: 'vol-home::2026-12-20',
          currentSnapshotKey: 'vol-home::2026-12-28',
        );

        expect(report.availableVolumes.length, 2);
        expect(report.selectedVolumeKey, 'vol-home');
        expect(report.fileDetailStatus, SnapshotFileDetailStatus.detailed);
        expect(report.netDeltaBytes, 3000 * 1024);

        expect(report.addedFiles.map((f) => f.name), ['new_clip.mp4']);
        expect(report.addedFiles.first.existsCurrently, isTrue);

        expect(report.removedFiles.map((f) => f.name), ['deleted.iso']);
        expect(report.removedFiles.first.existsCurrently, isFalse);

        expect(report.grownFiles.map((f) => f.name), ['growing.log']);
        expect(report.grownFiles.first.deltaBytes, 1500 * 1024);

        expect(report.largestContributors, isNotEmpty);
        expect(report.largestContributors.first.title, 'Videos');
        expect(report.largestContributors.first.existsCurrently, isTrue);

        final oldTemp = report.folderChanges.firstWhere(
          (f) => f.folderPath == '/home/user/OldTemp',
        );
        expect(oldTemp.existsCurrently, isFalse);

        expect(report.dataHealth.hasInaccessibleData, isTrue);
        expect(report.dataHealth.skippedCount, 3);
      },
    );

    test(
      'compacts old detailed snapshots to aggregate-only and never promises '
      'file-level detail afterwards (SNP-03, SNP-06)',
      () async {
        await v3Repo.upsertSnapshot(
          StorageSnapshotRecord(
            snapshotKey: 'vol-home::2026-10-01',
            volumeKey: 'vol-home',
            volumeLabel: 'Home NVMe',
            rootPath: '/home/user',
            snapshotDate: '2026-10-01',
            capturedAt: DateTime.utc(2026, 10, 1, 10),
            totalBytes: 1000 * 1024,
            allocatedBytes: 1000 * 1024,
            fileCount: 1,
            dirCount: 1,
            detailLevel: SnapshotDetailLevel.detailed,
            categoryBreakdown: const <String, int>{'documents': 1000 * 1024},
          ),
          files: <StorageSnapshotFileRecord>[
            StorageSnapshotFileRecord(
              path: '/home/user/Docs/old.pdf',
              name: 'old.pdf',
              parentPath: '/home/user/Docs',
              category: 'documents',
              sizeBytes: 1000 * 1024,
              modifiedAt: DateTime.utc(2026, 10, 2),
            ),
          ],
        );

        await v3Repo.upsertSnapshot(
          StorageSnapshotRecord(
            snapshotKey: 'vol-home::2026-12-28',
            volumeKey: 'vol-home',
            volumeLabel: 'Home NVMe',
            rootPath: '/home/user',
            snapshotDate: '2026-12-28',
            capturedAt: DateTime.utc(2026, 12, 28, 10),
            totalBytes: 2000 * 1024,
            allocatedBytes: 2000 * 1024,
            fileCount: 1,
            dirCount: 1,
            isStale: true,
            detailLevel: SnapshotDetailLevel.detailed,
            categoryBreakdown: const <String, int>{'documents': 2000 * 1024},
          ),
        );

        await v3Service.updateRetentionPolicy(
          const SnapshotRetentionPolicy(),
        );

        final retentionResult = await v3Service.applyRetentionNow();
        expect(retentionResult.compactedCount, 1);
        expect(retentionResult.prunedCount, 0);

        final report = await v3Service.loadReport(
          TimelinePeriod.days90,
          volumeKey: 'vol-home',
          baselineSnapshotKey: 'vol-home::2026-10-01',
          currentSnapshotKey: 'vol-home::2026-12-28',
        );

        expect(report.fileDetailStatus, SnapshotFileDetailStatus.aggregateOnly);
        expect(report.fileDetailNotice, isNotNull);
        expect(report.addedFiles, isEmpty);
        expect(report.removedFiles, isEmpty);
        expect(report.grownFiles, isEmpty);
        expect(report.netDeltaBytes, 1000 * 1024);
        expect(report.dataHealth.hasStaleData, isTrue);
      },
    );
  });
}
