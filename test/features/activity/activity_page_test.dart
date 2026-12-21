import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/database/models/action_log_entry.dart';
import 'package:storage_keeper/features/activity/domain/activity_models.dart';
import 'package:storage_keeper/features/activity/domain/activity_service.dart';
import 'package:storage_keeper/features/activity/ui/activity_controller.dart';
import 'package:storage_keeper/features/activity/ui/activity_page.dart';

class _FakeActivityService implements ActivityService {
  _FakeActivityService(this._items);

  final List<ActivityItem> _items;
  final List<int> undoneIds = <int>[];
  ActivityTypeFilter? lastTypeFilter;
  ActivityDateFilter? lastDateFilter;

  @override
  Future<WeeklyReportSummary> getWeeklyReport({DateTime? asOf}) async {
    return WeeklyReportSummary(
      periodStart: DateTime.utc(2026, 12, 14),
      periodEnd: DateTime.utc(2026, 12, 21),
      spaceRecoveredBytes: 5 * 1024 * 1024,
      itemsSortedCount: 14,
      updatesInstalledCount: 3,
      totalActionsCount: 18,
    );
  }

  @override
  Future<List<ActivityItem>> loadActivities({
    ActivityTypeFilter typeFilter = ActivityTypeFilter.all,
    ActivityDateFilter dateFilter = ActivityDateFilter.allTime,
    int limit = 250,
  }) async {
    lastTypeFilter = typeFilter;
    lastDateFilter = dateFilter;
    return _items
        .where((item) => typeFilter.matches(item.category))
        .toList(growable: false);
  }

  @override
  Future<ActivityUndoResult> undoActivity(ActivityItem item) async {
    undoneIds.add(item.id);
    return ActivityUndoResult(
      success: true,
      message: 'Restored ${item.targetPath}',
    );
  }
}

void main() {
  testWidgets('renders Weekly Report Card, filters, and Undo action', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final fakeService = _FakeActivityService(<ActivityItem>[
      ActivityItem(
        id: 1,
        actionType: 'trash',
        category: ActivityCategory.cleanupAndTrash,
        title: 'Moved to Safe Trash',
        subtitle: 'cache.tmp (5.0 MB)',
        targetPath: '/tmp/cache.tmp',
        destinationPath: '/tmp/holding/cache.tmp',
        bytesAffected: 5 * 1024 * 1024,
        status: ActionLogStatus.applied,
        createdAt: DateTime.utc(2026, 12, 21, 9),
        undoneAt: null,
        canUndo: true,
        undoData: '{}',
      ),
      ActivityItem(
        id: 2,
        actionType: 'install_updates',
        category: ActivityCategory.updates,
        title: 'Installed 3 update(s)',
        subtitle: 'apt',
        targetPath: 'apt',
        destinationPath: null,
        bytesAffected: 0,
        status: ActionLogStatus.applied,
        createdAt: DateTime.utc(2026, 12, 20, 14),
        undoneAt: null,
        canUndo: false,
        undoData: '{}',
      ),
    ]);

    final controller = ActivityController(service: fakeService);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ActivityPage(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Weekly Report Card'), findsOneWidget);
    expect(find.text('14'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('Moved to Safe Trash'), findsOneWidget);
    expect(find.text('Installed 3 update(s)'), findsOneWidget);

    await tester.tap(find.text('Undo').first);
    await tester.pumpAndSettle();

    expect(fakeService.undoneIds, <int>[1]);
    expect(find.text('Restored /tmp/cache.tmp'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilterChip, 'Updates'));
    await tester.pumpAndSettle();
    expect(fakeService.lastTypeFilter, ActivityTypeFilter.updates);
    expect(find.text('Moved to Safe Trash'), findsNothing);
    expect(find.text('Installed 3 update(s)'), findsOneWidget);
  });
}
