import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/database/models/storage_snapshot_record.dart';
import 'package:storage_keeper/core/database/models/trash_index_entry.dart';
import 'package:storage_keeper/core/services/safe_trash_models.dart';
import 'package:storage_keeper/core/theme/app_theme.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_category.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_scan_models.dart';
import 'package:storage_keeper/features/storage/domain/snapshot_retention_policy.dart';
import 'package:storage_keeper/features/storage/domain/storage_explorer_models.dart';
import 'package:storage_keeper/features/storage/domain/storage_explorer_service.dart';
import 'package:storage_keeper/features/storage/domain/storage_timeline_models.dart';
import 'package:storage_keeper/features/storage/domain/storage_timeline_service.dart';
import 'package:storage_keeper/features/storage/ui/storage_explorer_controller.dart';
import 'package:storage_keeper/features/storage/ui/storage_explorer_page.dart';
import 'package:storage_keeper/features/storage/ui/storage_timeline_controller.dart';
import 'package:storage_keeper/features/storage/ui/storage_timeline_view.dart';

class _FakeStorageTimelineService implements StorageTimelineService {
  _FakeStorageTimelineService({
    required this.reportsByPeriod,
  });

  Map<TimelinePeriod, StorageTimelineReport> reportsByPeriod;
  SnapshotRetentionPolicy policy = const SnapshotRetentionPolicy();

  @override
  Future<StorageTimelineReport> loadReport(
    TimelinePeriod period, {
    String? volumeKey,
    String? baselineSnapshotKey,
    String? currentSnapshotKey,
  }) async {
    return reportsByPeriod[period] ?? StorageTimelineReport.empty(period);
  }

  @override
  Future<SnapshotRetentionPolicy> getRetentionPolicy() async => policy;

  @override
  Future<void> updateRetentionPolicy(SnapshotRetentionPolicy next) async {
    policy = next;
  }

  @override
  Future<SnapshotRetentionResult> applyRetentionNow() async {
    return const SnapshotRetentionResult(compactedCount: 0, prunedCount: 0);
  }
}

class _FakeStorageExplorerService implements StorageExplorerService {
  String? lastNavigatedFolder;

  @override
  Future<List<ExplorerEntry>> collectFilesForReview(
    ExplorerEntry entry, {
    int limit = 200,
  }) async =>
      entry.isFolder ? const <ExplorerEntry>[] : <ExplorerEntry>[entry];

  @override
  Future<String> resolveRootPath() async => '/home/user';

  @override
  Future<ExplorerViewSnapshot> browse({
    String? rootPath,
    String? folderPath,
    StorageCategory? categoryFilter,
    ExplorerSizeFilter sizeFilter = ExplorerSizeFilter.any,
    ExplorerAgeFilter ageFilter = ExplorerAgeFilter.any,
    String? locationFilter,
    String searchQuery = '',
    ExplorerSortField sortField = ExplorerSortField.size,
    ExplorerSortDirection sortDirection = ExplorerSortDirection.descending,
    bool forceReloadIndex = false,
  }) async {
    lastNavigatedFolder = folderPath ?? '/home/user';
    final current = lastNavigatedFolder!;
    return ExplorerViewSnapshot(
      rootPath: '/home/user',
      currentPath: current,
      breadcrumbs: <ExplorerBreadcrumb>[
        const ExplorerBreadcrumb(label: 'Home', path: '/home/user'),
        if (current != '/home/user')
          ExplorerBreadcrumb(label: current.split('/').last, path: current),
      ],
      entries: const <ExplorerEntry>[],
      categories: const <CategoryUsage>[],
      totalScannedBytes: 0,
      totalFileCount: 0,
      volumeStats: const DiskVolumeStats(
        totalBytes: 1000,
        usedBytes: 500,
        freeBytes: 500,
        mountPath: '/home/user',
      ),
    );
  }

  @override
  Future<void> addToProtectedLocations(String path, {String? label}) async {}

  @override
  Future<ExplorerPreviewData> loadPreview(ExplorerEntry entry) async {
    return ExplorerPreviewData(
      path: entry.path,
      kind: ExplorerPreviewKind.none,
    );
  }

  @override
  Future<TrashIndexEntry> moveToRecovery(String path) {
    throw UnimplementedError();
  }

  @override
  Future<void> removeFromProtectedLocations(String path) async {}

  @override
  Future<bool> showInFolder(String path) async => true;

  @override
  Future<TrashRestoreResult> undoMoveToRecovery(TrashIndexEntry entry) {
    throw UnimplementedError();
  }
}

void main() {
  testWidgets(
    'starts recording automatically when no snapshots exist yet',
    (tester) async {
      var recordingTriggered = false;
      late _FakeStorageTimelineService service;
      service = _FakeStorageTimelineService(
        reportsByPeriod: {
          TimelinePeriod.days7: StorageTimelineReport.empty(
            TimelinePeriod.days7,
          ),
        },
      );

      final controller = StorageTimelineController(
        service: service,
        onStartRecording: () async {
          recordingTriggered = true;
          service.reportsByPeriod = {
            TimelinePeriod.days7: const StorageTimelineReport(
              period: TimelinePeriod.days7,
              historyStatus: TimelineHistoryStatus.singleSnapshot,
              rootPath: '/home/user',
              baselineDate: null,
              currentDate: '2026-12-22',
              baselineBytes: 1024,
              currentBytes: 1024,
              netDeltaBytes: 0,
              dailyPoints: <TimelineDailyPoint>[
                TimelineDailyPoint(
                  date: '2026-12-22',
                  totalBytes: 1024,
                  fileCount: 10,
                ),
              ],
              categoryChanges: <TimelineCategoryChange>[],
              folderChanges: <TimelineFolderChange>[],
              isPartialWindow: true,
              recordedDaysCount: 1,
            ),
          };
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: StorageTimelineView(
              controller: controller,
              onOpenFolder: (_) async {},
            ),
          ),
        ),
      );

      await controller.load();
      await tester.pumpAndSettle();

      expect(recordingTriggered, isTrue);
      expect(find.text('Recording started'), findsOneWidget);
    },
  );

  testWidgets(
    'shows 7/30/90-day breakdowns and links folder contributors to Explorer',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final service = _FakeStorageTimelineService(
        reportsByPeriod: {
          TimelinePeriod.days7: const StorageTimelineReport(
            period: TimelinePeriod.days7,
            historyStatus: TimelineHistoryStatus.ready,
            rootPath: '/home/user',
            baselineDate: '2026-12-15',
            currentDate: '2026-12-22',
            baselineBytes: 1000 * 1000,
            currentBytes: 3 * 1000 * 1000,
            netDeltaBytes: 2 * 1000 * 1000,
            dailyPoints: <TimelineDailyPoint>[
              TimelineDailyPoint(
                date: '2026-12-15',
                totalBytes: 1000 * 1000,
                fileCount: 5,
              ),
              TimelineDailyPoint(
                date: '2026-12-22',
                totalBytes: 3 * 1000 * 1000,
                fileCount: 12,
              ),
            ],
            categoryChanges: <TimelineCategoryChange>[
              TimelineCategoryChange(
                category: StorageCategory.videos,
                baselineBytes: 0,
                currentBytes: 2 * 1000 * 1000,
                deltaBytes: 2 * 1000 * 1000,
              ),
            ],
            folderChanges: <TimelineFolderChange>[
              TimelineFolderChange(
                folderPath: '/home/user/Projects',
                folderName: 'Projects',
                groupLabel: 'Development projects',
                baselineBytes: 1000 * 1000,
                currentBytes: 3 * 1000 * 1000,
                deltaBytes: 2 * 1000 * 1000,
                dominantCategory: StorageCategory.videos,
              ),
            ],
            isPartialWindow: false,
            recordedDaysCount: 8,
          ),
          TimelinePeriod.days30: const StorageTimelineReport(
            period: TimelinePeriod.days30,
            historyStatus: TimelineHistoryStatus.ready,
            rootPath: '/home/user',
            baselineDate: '2026-11-22',
            currentDate: '2026-12-22',
            baselineBytes: 4 * 1000 * 1000,
            currentBytes: 3 * 1000 * 1000,
            netDeltaBytes: -1000 * 1000,
            dailyPoints: <TimelineDailyPoint>[],
            categoryChanges: <TimelineCategoryChange>[],
            folderChanges: <TimelineFolderChange>[],
            isPartialWindow: false,
            recordedDaysCount: 31,
          ),
        },
      );

      final explorerService = _FakeStorageExplorerService();
      final explorerController = StorageExplorerController(
        service: explorerService,
      );
      final timelineController = StorageTimelineController(service: service);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: StorageExplorerPage(
              controller: explorerController,
              timelineController: timelineController,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to Timeline ("Where space went")
      await tester.tap(find.text('Where space went'));
      await tester.pumpAndSettle();

      expect(find.text('Where did my free space go?'), findsOneWidget);
      expect(find.text('Used space grew by 2.0 MB'), findsOneWidget);
      expect(find.text('Projects'), findsOneWidget);
      expect(find.text('Development projects'), findsOneWidget);

      // Switch to 30 days
      await tester.tap(find.text('30 days'));
      await tester.pumpAndSettle();
      expect(find.text('Used space shrank by 1.0 MB'), findsOneWidget);

      // Switch back to 7 days and click folder contributor to open in Explorer
      await tester.tap(find.text('7 days'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Projects'));
      await tester.pumpAndSettle();

      expect(explorerService.lastNavigatedFolder, '/home/user/Projects');
    },
  );

  testWidgets(
    'shows aggregate-only notice, stale/inaccessible banners, and snapshot pair picker',
    (tester) async {
      final snapA = TimelineSnapshotOption(
        snapshotKey: 'vol::2026-12-01',
        volumeKey: 'vol',
        volumeLabel: 'Home NVMe',
        rootPath: '/home/user',
        date: '2026-12-01',
        capturedAt: DateTime.utc(2026, 12, 2),
        totalBytes: 1000,
        allocatedBytes: 1000,
        fileCount: 5,
        detailLevel: SnapshotDetailLevel.aggregate,
      );
      final snapB = TimelineSnapshotOption(
        snapshotKey: 'vol::2026-12-28',
        volumeKey: 'vol',
        volumeLabel: 'Home NVMe',
        rootPath: '/home/user',
        date: '2026-12-28',
        capturedAt: DateTime.utc(2026, 12, 28),
        totalBytes: 3000,
        allocatedBytes: 3000,
        fileCount: 6,
        detailLevel: SnapshotDetailLevel.detailed,
        skippedCount: 2,
        isStale: true,
      );

      final service = _FakeStorageTimelineService(
        reportsByPeriod: {
          TimelinePeriod.days7: StorageTimelineReport(
            period: TimelinePeriod.days7,
            historyStatus: TimelineHistoryStatus.ready,
            rootPath: '/home/user',
            baselineDate: '2026-12-01',
            currentDate: '2026-12-28',
            baselineBytes: 1000,
            currentBytes: 3000,
            netDeltaBytes: 2000,
            dailyPoints: const <TimelineDailyPoint>[],
            categoryChanges: const <TimelineCategoryChange>[],
            folderChanges: const <TimelineFolderChange>[],
            isPartialWindow: false,
            recordedDaysCount: 2,
            availableSnapshots: <TimelineSnapshotOption>[snapB, snapA],
            baselineSnapshot: snapA,
            currentSnapshot: snapB,
            fileDetailStatus: SnapshotFileDetailStatus.aggregateOnly,
            fileDetailNotice:
                'One or both selected snapshots are aggregate-only summaries.',
            dataHealth: const TimelineDataHealth(
              hasStaleData: true,
              hasInaccessibleData: true,
              skippedCount: 2,
              staleReason: 'Compared snapshot is incomplete.',
              inaccessibleReason:
                  '2 unreadable locations were excluded from this comparison.',
            ),
          ),
        },
      );

      final controller = StorageTimelineController(service: service);
      await controller.load(autoRecordIfEmpty: false);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: StorageTimelineView(
              controller: controller,
              onOpenFolder: (_) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('File-level changes (aggregate-only snapshots)'),
        findsOneWidget,
      );
      expect(
        find.text('Compared snapshot is incomplete.'),
        findsOneWidget,
      );
      expect(
        find.text('2 unreadable locations were excluded from this comparison.'),
        findsOneWidget,
      );
    },
  );
}
