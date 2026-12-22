import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_theme.dart';
import 'package:storage_keeper/features/storage/domain/smart_cleanup_models.dart';
import 'package:storage_keeper/features/storage/domain/smart_cleanup_service.dart';
import 'package:storage_keeper/features/storage/ui/smart_cleanup_controller.dart';
import 'package:storage_keeper/features/storage/ui/smart_cleanup_view.dart';

class _FakeSmartCleanupService implements SmartCleanupService {
  _FakeSmartCleanupService(this.items);

  final List<SmartCleanupItem> items;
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
    expect(find.text('Preview regenerable cleanup'), findsOneWidget);
    await tester.tap(find.text('Move all to Recovery'));
    await tester.pumpAndSettle();

    expect(service.movedPaths, ['/home/user/.cache/app']);
    expect(find.textContaining('Moved 1 item'), findsOneWidget);
  });
}
