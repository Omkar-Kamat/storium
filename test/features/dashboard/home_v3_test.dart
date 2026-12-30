import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/models/storage_snapshot_record.dart';
import 'package:storage_keeper/core/database/repositories/ignored_items_repository.dart';
import 'package:storage_keeper/core/database/repositories/recommendations_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/core/theme/app_theme.dart';
import 'package:storage_keeper/features/cleanup/domain/duplicate_models.dart';
import 'package:storage_keeper/features/dashboard/data/default_attention_feed_engine.dart';
import 'package:storage_keeper/features/dashboard/data/disk_space_provider.dart';
import 'package:storage_keeper/features/dashboard/data/local_quick_care_service.dart';
import 'package:storage_keeper/features/dashboard/data/recommendation_deduplicator.dart';
import 'package:storage_keeper/features/dashboard/data/recommendation_ranker.dart';
import 'package:storage_keeper/features/dashboard/domain/recommendation_models.dart';
import 'package:storage_keeper/features/dashboard/domain/recommendation_provider.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_scan_models.dart';
import 'package:storage_keeper/features/dashboard/ui/home_controller.dart';
import 'package:storage_keeper/features/dashboard/ui/home_page.dart';
import 'package:storage_keeper/features/external_drives/domain/external_drive_models.dart';
import 'package:storage_keeper/features/external_drives/domain/external_drive_service.dart';
import 'package:storage_keeper/features/storage/domain/smart_cleanup_models.dart';
import 'package:storage_keeper/features/storage/domain/smart_cleanup_service.dart';
import 'package:storage_keeper/features/storage/domain/snapshot_retention_policy.dart';
import 'package:storage_keeper/features/storage/domain/storage_timeline_models.dart';
import 'package:storage_keeper/features/storage/domain/storage_timeline_service.dart';

class _FakeProvider implements RecommendationProvider {
  _FakeProvider(this.source, this._candidates);

  @override
  final RecommendationSource source;
  final List<RecommendationCandidate> _candidates;

  @override
  Future<List<RecommendationCandidate>> getRecommendations() async =>
      _candidates;
}

class _FakeDiskSpaceProvider implements DiskSpaceProvider {
  _FakeDiskSpaceProvider(this.stats);

  final DiskVolumeStats stats;

  @override
  Future<DiskVolumeStats> getVolumeStats(String path) async => stats;
}

class _FakeExternalDriveService implements ExternalDriveService {
  _FakeExternalDriveService(this.drives);

  List<ExternalDrive> drives;
  final _controller = StreamController<List<ExternalDrive>>.broadcast();

  void emitDrives(List<ExternalDrive> next) {
    drives = next;
    _controller.add(next);
  }

  @override
  Future<List<ExternalDrive>> listConnectedDrives() async => drives;

  @override
  Stream<List<ExternalDrive>> watchDrives() => _controller.stream;

  @override
  Future<DriveAvailabilityCheck> checkMountAvailable(String mountPath) async =>
      const DriveAvailabilityCheck.available();

  @override
  Future<DriveAvailabilityCheck> verifyDriveForPath(
    String path, {
    String? expectedVolumeKey,
    int? expectedDeviceId,
    bool requireWritable = false,
  }) async =>
      const DriveAvailabilityCheck.available();

  @override
  Future<List<DriveProfile>> listDriveProfiles() async =>
      const <DriveProfile>[];

  @override
  Future<DriveProfile?> getDriveProfile(String volumeKey) async => null;

  @override
  Future<DriveProfile?> updateScanPreferences(
    String volumeKey,
    DriveScanPreferences preferences,
  ) async =>
      null;

  @override
  Future<DriveReconcileResult> reconcileDrive(String volumeKey) async =>
      const DriveReconcileResult(succeeded: true, message: 'OK');

  @override
  Future<DriveEjectResult> safeEjectDrive(String volumeKey) async =>
      const DriveEjectResult(succeeded: true, message: 'Ejected');

  @override
  Future<DriveForgetResult> forgetDrive(String volumeKey) async =>
      const DriveForgetResult(succeeded: true, message: 'Forgotten');

  @override
  Future<void> dispose() async {
    await _controller.close();
  }
}

class _FakeTimelineService implements StorageTimelineService {
  _FakeTimelineService(this.report);

  final StorageTimelineReport report;

  @override
  Future<StorageTimelineReport> loadReport(
    TimelinePeriod period, {
    String? volumeKey,
    String? baselineSnapshotKey,
    String? currentSnapshotKey,
  }) async =>
      report;

  @override
  Future<SnapshotRetentionPolicy> getRetentionPolicy() async =>
      const SnapshotRetentionPolicy();

  @override
  Future<void> updateRetentionPolicy(SnapshotRetentionPolicy policy) async {}

  @override
  Future<SnapshotRetentionResult> applyRetentionNow() async =>
      const SnapshotRetentionResult(compactedCount: 0, prunedCount: 0);
}

class _FakeSmartCleanupService implements SmartCleanupService {
  _FakeSmartCleanupService(this.scanResult);

  final SmartCleanupScanResult scanResult;
  bool scanCalled = false;
  bool buildPlanCalled = false;
  bool executePlanCalled = false;
  bool? lastUserApproved;

  @override
  Future<SmartCleanupScanResult> scan({
    String? rootPath,
    bool includeDuplicates = true,
    int largeFileThresholdBytes = 100 * 1024 * 1024,
    int oldFileThresholdDays = 90,
  }) async {
    scanCalled = true;
    return scanResult;
  }

  @override
  SmartCleanupPlan buildCleanupPlan(List<SmartCleanupItem> items) {
    buildPlanCalled = true;
    final entries = items
        .map(
          (item) => SmartCleanupPlanEntry(
            item: item,
            potentialSavingsBytes: item.sizeBytes,
            consequence: 'Moves to Recovery',
            regenerationRequirement: 'Rebuilds automatically',
            isPackageArtifact: false,
          ),
        )
        .toList(growable: false);
    final total = entries.fold<int>(
      0,
      (sum, entry) => sum + entry.potentialSavingsBytes,
    );
    return SmartCleanupPlan(
      planId: 'plan_1',
      createdAt: DateTime.utc(2026, 12, 29),
      entries: entries,
      potentialSavingsBytes: total,
      recoverableBytes: total,
      immediateReclaimCandidateBytes: 0,
      requiresAdminAuth: false,
      hasIrreversibleItems: false,
    );
  }

  @override
  Future<SmartCleanupExecutionResult> executeCleanupPlan(
    SmartCleanupPlan plan, {
    required bool userApproved,
  }) async {
    executePlanCalled = true;
    lastUserApproved = userApproved;
    if (!userApproved) {
      throw ArgumentError('Must be approved');
    }
    return SmartCleanupExecutionResult(
      planId: plan.planId,
      movedCount: plan.entries.length,
      packageCleanupsCompleted: 0,
      potentialSavingsBytes: plan.potentialSavingsBytes,
      heldInRecoveryBytes: plan.recoverableBytes,
      actuallyReclaimedBytes: 0,
      reconciliationNote:
          'Moved ${plan.entries.length} items to Recovery (still on disk until Recovery is emptied).',
    );
  }

  @override
  Future<SmartCleanupMoveResult> moveToRecovery(
    List<SmartCleanupItem> items,
  ) async =>
      throw UnimplementedError();

  @override
  Future<int> undoMove(List<int> trashEntryIds) async => 0;

  @override
  Future<void> openContainingFolder(String path) async {}
}

void main() {
  test('HOM-02: RecommendationRanker ranks by urgency, confidence, and benefit',
      () {
    const ranker = RecommendationRanker();
    const lowConfidence = RecommendationCandidate(
      key: 'low_conf',
      source: RecommendationSource.cleanup,
      title: 'Old files',
      explanation: 'Needs review',
      urgency: RecommendationUrgency.medium,
      confidence: RecommendationConfidence.low,
      sizeBytes: 200 * 1024 * 1024,
      action: RecommendationAction(
        id: 'a1',
        label: 'Review',
        destination: 'storage',
      ),
    );
    const verifiedSameUrgency = RecommendationCandidate(
      key: 'verified',
      source: RecommendationSource.cleanup,
      title: 'Verified cache',
      explanation: 'Safe to rebuild',
      urgency: RecommendationUrgency.medium,
      confidence: RecommendationConfidence.verified,
      sizeBytes: 200 * 1024 * 1024,
      action: RecommendationAction(
        id: 'a2',
        label: 'Review',
        destination: 'storage',
      ),
    );

    final ranked = ranker.rank(<RecommendationCandidate>[
      lowConfidence,
      verifiedSameUrgency,
    ]);
    expect(ranked.first.key, 'verified');
    expect(ranker.score(verifiedSameUrgency), greaterThan(ranker.score(lowConfidence)));
  });

  test(
      'HOM-05: RecommendationDeduplicator collapses overlapping paths and '
      'excludes non-reclaimable update sizes', () async {
    final db = AppDatabase.openInMemory();
    addTearDown(db.close);

    final engine = DefaultAttentionFeedEngine(
      providers: <RecommendationProvider>[
        _FakeProvider(
          RecommendationSource.downloads,
          const <RecommendationCandidate>[
            RecommendationCandidate(
              key: 'downloads:inbox',
              source: RecommendationSource.downloads,
              title: 'Sort 10 files in Downloads',
              explanation: 'File or clear downloads',
              urgency: RecommendationUrgency.high,
              sizeBytes: 900 * 1024 * 1024,
              itemCount: 10,
              targetPath: '/home/user/Downloads',
              coveredPaths: <String>[
                '/home/user/Downloads/archive.iso',
                '/home/user/Downloads/notes.pdf',
              ],
              action: RecommendationAction(
                id: 'dl',
                label: 'Review',
                destination: 'organise',
              ),
            ),
          ],
        ),
        _FakeProvider(
          RecommendationSource.cleanup,
          const <RecommendationCandidate>[
            RecommendationCandidate(
              key: 'smart_cleanup:large_and_old',
              source: RecommendationSource.cleanup,
              title: 'Review 1 large file',
              explanation: 'Large file in Downloads',
              urgency: RecommendationUrgency.low,
              confidence: RecommendationConfidence.low,
              sizeBytes: 700 * 1024 * 1024,
              itemCount: 1,
              coveredPaths: <String>[
                '/home/user/Downloads/archive.iso',
              ],
              action: RecommendationAction(
                id: 'cln',
                label: 'Review',
                destination: 'storage',
              ),
            ),
          ],
        ),
        _FakeProvider(
          RecommendationSource.updates,
          const <RecommendationCandidate>[
            RecommendationCandidate(
              key: 'updates:available',
              source: RecommendationSource.updates,
              title: '3 updates ready',
              explanation: 'Pending updates',
              urgency: RecommendationUrgency.medium,
              confidence: RecommendationConfidence.verified,
              sizeBytes: 400 * 1024 * 1024,
              itemCount: 3,
              isReclaimableSavings: false,
              action: RecommendationAction(
                id: 'upd',
                label: 'Review',
                destination: 'maintain',
              ),
            ),
          ],
        ),
      ],
      recommendationsRepository: SqliteRecommendationsRepository(db),
      ignoredItemsRepository: SqliteIgnoredItemsRepository(db),
    );

    final feed = await engine.refresh();
    // Overlapping smart_cleanup:large_and_old is suppressed by downloads:inbox.
    expect(feed.map((e) => e.key), <String>['downloads:inbox', 'updates:available']);

    const deduplicator = RecommendationDeduplicator();
    // Update download size (400 MB) is NOT counted as reclaimable savings.
    expect(
      deduplicator.computeHonestSavingsBytes(feed),
      900 * 1024 * 1024,
    );
  });

  test(
      'HOM-04: LocalQuickCareService reuses SmartCleanupService, excludes '
      'similar photos, and requires explicit user confirmation', () async {
    const regenItem = SmartCleanupItem(
      path: '/home/user/.cache/thumbnails',
      name: 'thumbnails',
      sizeBytes: 120 * 1024 * 1024,
      group: SmartCleanupGroup.regenerable,
      filters: <SmartCleanupFilter>{SmartCleanupFilter.cachesAndBuildOutput},
      reason: 'Thumbnail cache',
    );
    const exactDupItem = SmartCleanupItem(
      path: '/home/user/Pictures/photo_copy.jpg',
      name: 'photo_copy.jpg',
      sizeBytes: 5 * 1024 * 1024,
      group: SmartCleanupGroup.needsReview,
      filters: <SmartCleanupFilter>{SmartCleanupFilter.duplicates},
      reason: 'Exact duplicate',
    );

    final smartCleanup = _FakeSmartCleanupService(
      SmartCleanupScanResult(
        rootPath: '/home/user',
        scannedAt: DateTime.utc(2026, 12, 29),
        items: const <SmartCleanupItem>[regenItem, exactDupItem],
        duplicateGroups: <DuplicateGroup>[
          DuplicateGroup(
            id: 'exact_1',
            kind: DuplicateKind.exact,
            suggestedKeepPath: '/home/user/Pictures/photo.jpg',
            similarityPercent: 100,
            items: <DuplicateItem>[
              DuplicateItem(
                path: '/home/user/Pictures/photo.jpg',
                name: 'photo.jpg',
                folderPath: '/home/user/Pictures',
                sizeBytes: 5 * 1024 * 1024,
                modifiedAt: DateTime.utc(2026),
                isImage: true,
              ),
              DuplicateItem(
                path: '/home/user/Pictures/photo_copy.jpg',
                name: 'photo_copy.jpg',
                folderPath: '/home/user/Pictures',
                sizeBytes: 5 * 1024 * 1024,
                modifiedAt: DateTime.utc(2026, 1, 2),
                isImage: true,
              ),
            ],
          ),
          DuplicateGroup(
            id: 'sim_1',
            kind: DuplicateKind.similarPhoto,
            suggestedKeepPath: '/home/user/Pictures/sim1.jpg',
            similarityPercent: 93,
            items: <DuplicateItem>[
              DuplicateItem(
                path: '/home/user/Pictures/sim1.jpg',
                name: 'sim1.jpg',
                folderPath: '/home/user/Pictures',
                sizeBytes: 4 * 1024 * 1024,
                modifiedAt: DateTime.utc(2026),
                isImage: true,
              ),
              DuplicateItem(
                path: '/home/user/Pictures/sim2.jpg',
                name: 'sim2.jpg',
                folderPath: '/home/user/Pictures',
                sizeBytes: 3 * 1024 * 1024,
                modifiedAt: DateTime.utc(2026, 1, 2),
                isImage: true,
              ),
            ],
          ),
        ],
      ),
    );

    final quickCare = LocalQuickCareService(smartCleanupService: smartCleanup);
    final recommendations = <RecommendationItem>[
              RecommendationItem(
        candidate: const RecommendationCandidate(
          key: 'smart_cleanup:regenerable',
          source: RecommendationSource.cleanup,
          title: 'Clean caches',
          explanation: 'Safe caches',
          urgency: RecommendationUrgency.medium,
          sizeBytes: 120 * 1024 * 1024,
          action: RecommendationAction(
            id: 'c',
            label: 'Review',
            destination: 'storage',
          ),
        ),
        score: 250,
        status: RecommendationStatus.active,
        createdAt: DateTime.utc(2026, 12, 29),
        updatedAt: DateTime.utc(2026, 12, 29),
      ),
      RecommendationItem(
        candidate: const RecommendationCandidate(
          key: 'smart_cleanup:duplicates',
          source: RecommendationSource.duplicates,
          title: 'Review duplicates',
          explanation: 'Extra copies',
          urgency: RecommendationUrgency.medium,
          sizeBytes: 5 * 1024 * 1024,
          action: RecommendationAction(
            id: 'd',
            label: 'Review',
            destination: 'storage',
          ),
        ),
        score: 220,
        status: RecommendationStatus.active,
        createdAt: DateTime.utc(2026, 12, 29),
        updatedAt: DateTime.utc(2026, 12, 29),
      ),
    ];

    final plan = await quickCare.buildPlan(recommendations);
    expect(smartCleanup.scanCalled, isTrue);
    expect(smartCleanup.buildPlanCalled, isTrue);
    expect(plan.steps.length, 2);
    expect(plan.warnings.single, contains('similar photo'));
    expect(plan.estimatedRecoveryBytes, 120 * 1024 * 1024);

    // Unapproved execution must fail closed.
    await expectLater(
      quickCare.executePlan(plan, userApproved: false),
      throwsArgumentError,
    );

    // Opt in exact duplicates and approve execution.
    final updatedPlan = quickCare.toggleStep(
      plan,
      stepId: 'quick_care:exact_duplicates',
      isSelected: true,
    );
    expect(updatedPlan.estimatedRecoveryBytes, 125 * 1024 * 1024);

    final result = await quickCare.executePlan(updatedPlan, userApproved: true);
    expect(smartCleanup.executePlanCalled, isTrue);
    expect(smartCleanup.lastUserApproved, isTrue);
    expect(result.movedCount, 2);
    expect(result.heldInRecoveryBytes, 125 * 1024 * 1024);
    expect(result.actuallyReclaimedBytes, 0);
  });

  testWidgets(
      'HOM-01, HOM-03, HOM-04, HOM-06, HOM-08: HomePage renders drives, '
      'changes since last visit, Quick Care confirmation, and all-clear state',
      (tester) async {
    final db = AppDatabase.openInMemory();
    addTearDown(db.close);
    final settings = DefaultSettingsService(
      SqliteSettingsRepository(db),
    );
    // Record a previous visit with 2 GB less free space.
    await settings.setDateTime(
      'home_last_visit_at',
      DateTime.utc(2026, 12, 28),
    );
    await settings.setInt(
      'home_last_visit_free_bytes',
      48 * 1024 * 1024 * 1024,
    );
    await settings.setInt(
      'home_last_visit_used_bytes',
      52 * 1024 * 1024 * 1024,
    );

    final driveService = _FakeExternalDriveService(
      const <ExternalDrive>[
        ExternalDrive(
          devicePath: '/dev/sdb1',
          mountPath: '/media/user/BackupUSB',
          label: 'Backup USB',
          fileSystemType: 'exfat',
          totalBytes: 64 * 1024 * 1024 * 1024,
          freeBytes: 32 * 1024 * 1024 * 1024,
          isReadOnly: true,
          transport: 'usb',
        ),
      ],
    );
    addTearDown(driveService.dispose);

    final engine = DefaultAttentionFeedEngine(
      providers: <RecommendationProvider>[
        _FakeProvider(
          RecommendationSource.cleanup,
          const <RecommendationCandidate>[
            RecommendationCandidate(
              key: 'smart_cleanup:regenerable',
              source: RecommendationSource.cleanup,
              title: 'Clean 120 MB of regenerable caches',
              explanation: 'Verified caches safe to rebuild.',
              urgency: RecommendationUrgency.medium,
              confidence: RecommendationConfidence.verified,
              sizeBytes: 120 * 1024 * 1024,
              itemCount: 1,
              reasons: <String>['Verified safe-to-rebuild app caches'],
              action: RecommendationAction(
                id: 'open_cln',
                label: 'Review',
                destination: 'storage',
              ),
            ),
          ],
        ),
      ],
      recommendationsRepository: SqliteRecommendationsRepository(db),
      ignoredItemsRepository: SqliteIgnoredItemsRepository(db),
    );

    const regenItem = SmartCleanupItem(
      path: '/home/user/.cache/thumbnails',
      name: 'thumbnails',
      sizeBytes: 120 * 1024 * 1024,
      group: SmartCleanupGroup.regenerable,
      filters: <SmartCleanupFilter>{SmartCleanupFilter.cachesAndBuildOutput},
      reason: 'Thumbnail cache',
    );
    final smartCleanup = _FakeSmartCleanupService(
      SmartCleanupScanResult(
        rootPath: '/home/user',
        scannedAt: DateTime.utc(2026, 12, 29),
        items: const <SmartCleanupItem>[regenItem],
      ),
    );

    final timeline = _FakeTimelineService(
      const StorageTimelineReport(
        period: TimelinePeriod.days7,
        historyStatus: TimelineHistoryStatus.ready,
        rootPath: '/home/user',
        baselineDate: '2026-12-22',
        currentDate: '2026-12-29',
        baselineBytes: 40 * 1024 * 1024 * 1024,
        currentBytes: 41 * 1024 * 1024 * 1024,
        netDeltaBytes: 1024 * 1024 * 1024,
        dailyPoints: <TimelineDailyPoint>[],
        categoryChanges: <TimelineCategoryChange>[],
        folderChanges: <TimelineFolderChange>[],
        isPartialWindow: false,
        recordedDaysCount: 2,
        largestContributors: <TimelineContributor>[
          TimelineContributor(
            title: 'Videos',
            path: '/home/user/Videos',
            parentPath: '/home/user',
            kind: TimelineContributorKind.folder,
            deltaBytes: 500 * 1024 * 1024,
            baselineBytes: 1000 * 1024 * 1024,
            currentBytes: 1500 * 1024 * 1024,
            shareOfNetDelta: 0.5,
            existsCurrently: true,
          ),
        ],
      ),
    );

    final controller = HomeController(
      attentionFeedEngine: engine,
      diskSpaceProvider: _FakeDiskSpaceProvider(
        const DiskVolumeStats(
          totalBytes: 100 * 1024 * 1024 * 1024,
          usedBytes: 50 * 1024 * 1024 * 1024,
          freeBytes: 50 * 1024 * 1024 * 1024,
          mountPath: '/',
        ),
      ),
      externalDriveService: driveService,
      storageTimelineService: timeline,
      settingsService: settings,
      quickCareService: LocalQuickCareService(smartCleanupService: smartCleanup),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: HomePage(controller: controller),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // HOM-01: Connected drives overview.
    expect(find.text('Connected drives'), findsOneWidget);
    expect(find.text('System & Home'), findsOneWidget);
    expect(find.text('Backup USB'), findsOneWidget);
    expect(find.text('Read-only'), findsOneWidget);

    // HOM-06: Meaningful changes since last visit.
    expect(find.text('More space available since your last visit'), findsOneWidget);
    expect(find.textContaining('Videos grew by'), findsOneWidget);

    // HOM-03: Confidence badge and explanation.
    expect(find.textContaining('Verified'), findsWidgets);
    expect(find.textContaining('Verified safe-to-rebuild app caches'), findsOneWidget);

    // HOM-04: Quick Care reviewable plan & explicit confirmation.
    await tester.tap(find.text('Quick Care'));
    await tester.pumpAndSettle();
    expect(find.text('Review Quick Care plan'), findsOneWidget);
    expect(find.text('Honest space summary'), findsOneWidget);
    expect(find.text('Approve & Run Quick Care'), findsOneWidget);

    await tester.tap(find.text('Approve & Run Quick Care'));
    await tester.pumpAndSettle();
    expect(smartCleanup.executePlanCalled, isTrue);
    expect(find.text('Quick Care complete'), findsOneWidget);

    // HOM-07 & HOM-08: Dismissing the remaining item transitions to quiet all-clear.
    final moreOptions = find.byTooltip('More options').first;
    await tester.ensureVisible(moreOptions);
    await tester.pumpAndSettle();
    await tester.tap(moreOptions);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ignore this'));
    await tester.pumpAndSettle();
    expect(
      find.text('All clear — nothing needs your attention right now.'),
      findsOneWidget,
    );
    expect(find.text('Quick Care'), findsNothing);
  });
}
