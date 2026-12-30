import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_theme.dart';
import 'package:storage_keeper/features/cleanup/domain/duplicate_models.dart';
import 'package:storage_keeper/features/storage/domain/smart_cleanup_models.dart';
import 'package:storage_keeper/features/storage/domain/smart_cleanup_service.dart';
import 'package:storage_keeper/features/storage/ui/smart_cleanup_controller.dart';
import 'package:storage_keeper/features/storage/ui/smart_cleanup_view.dart';

class _FakeSmartCleanupService implements SmartCleanupService {
  _FakeSmartCleanupService(
    this.items, {
    this.duplicateGroups = const <DuplicateGroup>[],
  });

  final List<SmartCleanupItem> items;
  final List<DuplicateGroup> duplicateGroups;
  final List<String> movedPaths = <String>[];
  bool undone = false;

  @override
  Future<SmartCleanupScanResult> scan({
    String? rootPath,
    bool includeDuplicates = true,
    int largeFileThresholdBytes = 100 * 1024 * 1024,
    int oldFileThresholdDays = 90,
  }) async {
    return SmartCleanupScanResult(
      items: items.where((i) => !movedPaths.contains(i.path)).toList(),
      scannedAt: DateTime.now().toUtc(),
      rootPath: '/home/user',
      duplicateGroups: duplicateGroups,
    );
  }

  @override
  SmartCleanupPlan buildCleanupPlan(List<SmartCleanupItem> planItems) {
    final entries = planItems
        .where((i) => i.isSelectable)
        .map(
          (i) => SmartCleanupPlanEntry(
            item: i,
            potentialSavingsBytes: i.sizeBytes,
            consequence: i.consequence ?? 'Moves item to Recovery.',
            regenerationRequirement:
                i.regenerationRequirement ?? 'Restore from Recovery if needed.',
            isPackageArtifact: false,
          ),
        )
        .toList(growable: false);
    final total = entries.fold<int>(0, (s, e) => s + e.potentialSavingsBytes);
    return SmartCleanupPlan(
      planId: 'fake_plan',
      createdAt: DateTime.now().toUtc(),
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
    final moveResult = await moveToRecovery(
      plan.entries.map((e) => e.item).toList(growable: false),
    );
    return SmartCleanupExecutionResult(
      planId: plan.planId,
      movedCount: moveResult.movedCount,
      packageCleanupsCompleted: 0,
      potentialSavingsBytes: plan.potentialSavingsBytes,
      heldInRecoveryBytes: moveResult.movedBytes,
      actuallyReclaimedBytes: 0,
      reconciliationNote:
          'Moved ${moveResult.movedCount} items to Recovery (still on disk).',
      movedPaths: moveResult.movedPaths,
      trashEntryIds: moveResult.trashEntryIds,
    );
  }

  @override
  Future<SmartCleanupMoveResult> moveToRecovery(
    List<SmartCleanupItem> toMove,
  ) async {
    final paths = toMove.where((i) => i.isSelectable).map((i) => i.path).toList();
    movedPaths.addAll(paths);
    final bytes = toMove.fold<int>(0, (sum, i) => sum + i.sizeBytes);
    return SmartCleanupMoveResult(
      movedCount: paths.length,
      movedBytes: bytes,
      movedPaths: paths,
      trashEntryIds: const [1],
    );
  }

  @override
  Future<int> undoMove(List<int> trashEntryIds) async {
    undone = true;
    movedPaths.clear();
    return 1;
  }

  @override
  Future<void> openContainingFolder(String path) async {}
}

void main() {
  testWidgets(
      'SmartCleanupView shows 3 groups, excludes Protected by default, and filters items',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final service = _FakeSmartCleanupService([
      const SmartCleanupItem(
        path: '/home/user/.cache/app',
        name: 'app_cache.bin',
        sizeBytes: 50 * 1024 * 1024,
        group: SmartCleanupGroup.regenerable,
        filters: {SmartCleanupFilter.cachesAndBuildOutput},
        reason: 'App caches',
      ),
      SmartCleanupItem(
        path: '/home/user/Downloads/old_archive.zip',
        name: 'old_archive.zip',
        sizeBytes: 150 * 1024 * 1024,
        group: SmartCleanupGroup.needsReview,
        filters: const {
          SmartCleanupFilter.largeFiles,
          SmartCleanupFilter.oldFiles,
        },
        reason: 'Old download · Large file',
        modifiedAt: DateTime.now().toUtc().subtract(const Duration(days: 120)),
      ),
      const SmartCleanupItem(
        path: '/home/user/photo_copy.jpg',
        name: 'photo_copy.jpg',
        sizeBytes: 5 * 1024 * 1024,
        group: SmartCleanupGroup.needsReview,
        filters: {SmartCleanupFilter.duplicates},
        reason: 'Exact duplicate (extra copy)',
      ),
      const SmartCleanupItem(
        path: '/home/user/src/main.dart',
        name: 'main.dart',
        sizeBytes: 4096,
        group: SmartCleanupGroup.protected,
        filters: {SmartCleanupFilter.protected},
        reason: 'Source code file (.dart)',
      ),
    ]);

    final controller = SmartCleanupController(service: service);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: SmartCleanupView(controller: controller),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Group cards are visible.
    expect(find.text('Regenerable'), findsWidgets);
    expect(find.text('Needs review'), findsWidgets);
    expect(find.text('Protected'), findsWidgets);

    // Actionable items are visible, Protected is excluded by default.
    expect(find.text('app_cache.bin'), findsOneWidget);
    expect(find.text('old_archive.zip'), findsOneWidget);
    expect(find.text('Unsure when last opened'), findsOneWidget);
    expect(find.text('main.dart'), findsNothing);

    // Filter to Duplicates.
    await tester.tap(find.widgetWithText(FilterChip, 'Duplicates'));
    await tester.pumpAndSettle();
    expect(find.text('photo_copy.jpg'), findsOneWidget);
    expect(find.text('old_archive.zip'), findsNothing);

    // Filter to Protected to inspect excluded items.
    await tester.tap(find.widgetWithText(FilterChip, 'Protected'));
    await tester.pumpAndSettle();
    expect(find.text('main.dart'), findsOneWidget);
    expect(find.text('photo_copy.jpg'), findsNothing);

    // Switch back to All and test Preview & Clean for Regenerable.
    await tester.tap(find.widgetWithText(FilterChip, 'All'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Preview & Clean'));
    await tester.pumpAndSettle();
    expect(find.text('Review deduplicated cleanup plan'), findsOneWidget);
    await tester.tap(find.text('Approve & Move to Recovery'));
    await tester.pumpAndSettle();

    expect(service.movedPaths, ['/home/user/.cache/app']);
    expect(find.textContaining('Moved 1 items to Recovery'), findsWidgets);
    expect(find.textContaining('Actually reclaimed on disk:'), findsOneWidget);
  });

  testWidgets(
      'SmartCleanupView renders Best Copy side-by-side cards with manual approval',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final now = DateTime(2025, 6, 15);
    final items = [
      SmartCleanupItem(
        path: '/home/user/Pictures/lake.jpg',
        name: 'lake.jpg',
        sizeBytes: 6 * 1024 * 1024,
        group: SmartCleanupGroup.needsReview,
        filters: const {SmartCleanupFilter.duplicates},
        reason: 'Similar photo (suggested keep)',
        modifiedAt: now,
        duplicateGroupId: 'similar_1',
        isSuggestedKeep: true,
      ),
      SmartCleanupItem(
        path: '/home/user/Downloads/lake_small.jpg',
        name: 'lake_small.jpg',
        sizeBytes: 1 * 1024 * 1024,
        group: SmartCleanupGroup.needsReview,
        filters: const {SmartCleanupFilter.duplicates},
        reason: 'Similar photo (needs your approval)',
        modifiedAt: now,
        duplicateGroupId: 'similar_1',
      ),
    ];

    final groups = [
      DuplicateGroup(
        id: 'similar_1',
        kind: DuplicateKind.similarPhoto,
        suggestedKeepPath: '/home/user/Pictures/lake.jpg',
        similarityPercent: 93,
        keepExplanation: 'Highest quality (4000x3000) • Stored in a better folder',
        items: [
          DuplicateItem(
            path: '/home/user/Pictures/lake.jpg',
            name: 'lake.jpg',
            folderPath: '/home/user/Pictures',
            sizeBytes: 6 * 1024 * 1024,
            modifiedAt: now,
            isImage: true,
            width: 4000,
            height: 3000,
            keepReason: 'Highest quality (4000x3000) • Stored in a better folder',
          ),
          DuplicateItem(
            path: '/home/user/Downloads/lake_small.jpg',
            name: 'lake_small.jpg',
            folderPath: '/home/user/Downloads',
            sizeBytes: 1 * 1024 * 1024,
            modifiedAt: now,
            isImage: true,
            width: 1024,
            height: 768,
            similarityToAnchor: 93,
          ),
        ],
      ),
    ];

    final service = _FakeSmartCleanupService(items, duplicateGroups: groups);
    final controller = SmartCleanupController(service: service);
    controller.setGroupAndFilter(
      group: SmartCleanupGroup.needsReview,
      filter: SmartCleanupFilter.duplicates,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: SmartCleanupView(controller: controller),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('lake.jpg'), findsOneWidget);
    expect(find.text('lake_small.jpg'), findsOneWidget);
    expect(find.text('4000x3000'), findsOneWidget);
    expect(find.text('1024x768'), findsOneWidget);
    expect(find.text('/home/user/Pictures'), findsOneWidget);
    expect(find.text('/home/user/Downloads'), findsOneWidget);
    expect(find.textContaining('Needs your approval'), findsOneWidget);

    // Clicking "Select extra exact copies" must NOT select similar photos.
    await tester.tap(find.text('Select extra exact copies'));
    await tester.pumpAndSettle();
    expect(controller.selectedPaths, isEmpty);

    // Manually check the box to move lake_small.jpg to Recovery.
    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(controller.selectedPaths, ['/home/user/Downloads/lake_small.jpg']);
  });

  testWidgets(
      'DUP-08 & DUP-09: BestCopyCompareDialog supports synchronised zoom and protects preferred/backup copies',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final now = DateTime(2025, 6, 15);
    final items = [
      SmartCleanupItem(
        path: '/home/user/Backups/lake_backup.jpg',
        name: 'lake_backup.jpg',
        sizeBytes: 6 * 1024 * 1024,
        group: SmartCleanupGroup.protected,
        filters: const {
          SmartCleanupFilter.duplicates,
          SmartCleanupFilter.protected,
        },
        reason: 'Exact duplicate (protected backup)',
        modifiedAt: now,
        duplicateGroupId: 'exact_1',
        isSuggestedKeep: true,
      ),
      SmartCleanupItem(
        path: '/home/user/Pictures/lake_edited.jpg',
        name: 'lake_edited.jpg',
        sizeBytes: 6 * 1024 * 1024,
        group: SmartCleanupGroup.needsReview,
        filters: const {SmartCleanupFilter.duplicates},
        reason: 'Exact duplicate (extra copy)',
        modifiedAt: now,
        duplicateGroupId: 'exact_1',
      ),
    ];

    final groups = [
      DuplicateGroup(
        id: 'exact_1',
        kind: DuplicateKind.exact,
        suggestedKeepPath: '/home/user/Backups/lake_backup.jpg',
        similarityPercent: 100,
        recommendationReasons: const [
          'Protected copy (Intentional backup location)',
          'Edited photo included — edits are not treated as worse, so compare both side by side',
        ],
        items: [
          DuplicateItem(
            path: '/home/user/Backups/lake_backup.jpg',
            name: 'lake_backup.jpg',
            folderPath: '/home/user/Backups',
            sizeBytes: 6 * 1024 * 1024,
            modifiedAt: now,
            isImage: true,
            width: 4000,
            height: 3000,
            isProtectedCopy: true,
            protectionReason: 'Intentional backup location',
            qualityLabel: 'High-detail image',
          ),
          DuplicateItem(
            path: '/home/user/Pictures/lake_edited.jpg',
            name: 'lake_edited.jpg',
            folderPath: '/home/user/Pictures',
            sizeBytes: 6 * 1024 * 1024,
            modifiedAt: now,
            isImage: true,
            width: 4000,
            height: 3000,
            isEditedHint: true,
            isPreferredLocation: true,
            qualityLabel: 'High-detail image',
          ),
        ],
      ),
    ];

    final protectedPaths = <String>[];
    final service = _FakeSmartCleanupService(items, duplicateGroups: groups);
    final controller = SmartCleanupController(
      service: service,
      protectLocation: (path, {label}) async {
        protectedPaths.add(path);
      },
    );
    controller.setGroupAndFilter(
      group: SmartCleanupGroup.needsReview,
      filter: SmartCleanupFilter.duplicates,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: SmartCleanupView(controller: controller),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Protected backup'), findsOneWidget);
    expect(find.text('Compare side by side'), findsOneWidget);

    // Open side-by-side comparison dialog.
    await tester.tap(find.text('Compare side by side'));
    await tester.pumpAndSettle();

    expect(
      find.text('Side-by-side comparison · Exact duplicates'),
      findsOneWidget,
    );
    expect(find.text('Sync zoom'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);

    // Zoom to 200% and back to Fit (100%).
    await tester.tap(find.text('200%'));
    await tester.pumpAndSettle();
    expect(find.text('200%'), findsAtLeastNWidgets(1));

    await tester.tap(find.text('Fit (100%)'));
    await tester.pumpAndSettle();
    expect(find.text('100%'), findsOneWidget);

    // Protect the edited copy as a preferred copy inside the comparison dialog.
    await tester.tap(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.byIcon(Icons.shield_outlined),
      ).first,
    );
    await tester.pumpAndSettle();
    expect(protectedPaths, ['/home/user/Pictures/lake_edited.jpg']);
    expect(controller.selectedPaths, isEmpty);

    await tester.tap(find.text('Done comparing'));
    await tester.pumpAndSettle();
  });
}
