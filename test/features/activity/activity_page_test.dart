import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/auth/admin_session_models.dart';
import 'package:storage_keeper/core/auth/admin_session_service.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/models/action_log_entry.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/services/notification_service.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/activity/domain/activity_models.dart';
import 'package:storage_keeper/features/activity/domain/activity_service.dart';
import 'package:storage_keeper/features/activity/ui/activity_controller.dart';
import 'package:storage_keeper/features/activity/ui/activity_page.dart';
import 'package:storage_keeper/features/storage/ui/recovery_controller.dart';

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

  @override
  Future<BatchUndoResult> batchUndo(List<ActivityItem> items) async {
    for (final item in items) {
      undoneIds.add(item.id);
    }
    return BatchUndoResult(
      succeededCount: items.length,
      failedCount: 0,
      message: 'Undid ${items.length} action(s) successfully.',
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

  testWidgets('supports search, grouped history, batch undo, admin lock, notifications, and Recovery tab', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final now = DateTime.utc(2026, 12, 29, 12);
    final fakeService = _FakeActivityService(<ActivityItem>[
      ActivityItem(
        id: 10,
        actionType: 'move_to_folder',
        category: ActivityCategory.mediaAndSorting,
        title: 'Filed photo',
        subtitle: 'vacation.jpg → Photos',
        targetPath: '/Downloads/vacation.jpg',
        destinationPath: '/Pictures/Photos/vacation.jpg',
        bytesAffected: 2048,
        status: ActionLogStatus.applied,
        createdAt: now.subtract(const Duration(hours: 1)),
        undoneAt: null,
        canUndo: true,
        undoData: '{}',
        affectedFiles: const <String>['/Downloads/vacation.jpg'],
        outcomeSummary: 'Moved safely; undo available.',
      ),
      ActivityItem(
        id: 11,
        actionType: 'trash',
        category: ActivityCategory.cleanupAndTrash,
        title: 'Moved to Safe Trash',
        subtitle: 'old.log',
        targetPath: '/tmp/old.log',
        destinationPath: '/xdg/holding/old.log',
        bytesAffected: 1024,
        status: ActionLogStatus.applied,
        createdAt: now.subtract(const Duration(days: 1)),
        undoneAt: null,
        canUndo: true,
        undoData: '{}',
        affectedFiles: const <String>['/tmp/old.log'],
        outcomeSummary: 'Held in Recovery (1.0 KB still on disk).',
      ),
    ]);

    final db = AppDatabase.openInMemory();
    addTearDown(db.close);
    final settings = DefaultSettingsService(SqliteSettingsRepository(db));
    final notificationService = LocalDesktopNotificationService(
      settingsService: settings,
    );
    notificationService.recordActionableNotification(
      type: NotificationType.updatesReady,
      title: 'Updates ready',
      body: '3 updates available',
    );
    notificationService.recordActionableNotification(
      type: NotificationType.updatesReady,
      title: 'Updates ready',
      body: '5 updates available',
    );

    final adminService = _FakeAdminSessionService();
    addTearDown(adminService.dispose);

    final safeTrash = DefaultSafeTrashService(
      trashIndexRepository: SqliteTrashIndexRepository(db),
      actionLogRepository: SqliteActionLogRepository(db),
      settingsService: settings,
    );
    final recoveryController = RecoveryController(safeTrashService: safeTrash);
    addTearDown(recoveryController.dispose);

    final controller = ActivityController(
      service: fakeService,
      adminSessionService: adminService,
      notificationFeed: notificationService,
      recoveryController: recoveryController,
      clock: () => now,
    );
    addTearDown(controller.dispose);

    NotificationActionTarget? triggeredTarget;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ActivityPage(
            controller: controller,
            onNotificationAction: (target) => triggeredTarget = target,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Admin session active + Lock now
    expect(find.textContaining('Admin session active'), findsOneWidget);
    await tester.tap(find.text('Lock now'));
    await tester.pumpAndSettle();
    expect(adminService.lockedCalled, isTrue);
    expect(find.text('Admin locked'), findsOneWidget);

    // Consolidated actionable notification
    expect(find.text('×2'), findsOneWidget);
    await tester.tap(find.text('Open Maintain'));
    await tester.pumpAndSettle();
    expect(triggeredTarget, NotificationActionTarget.openMaintain);

    // Grouped history headers & outcomes
    expect(find.text('Today (1)'), findsOneWidget);
    expect(find.text('Yesterday (1)'), findsOneWidget);
    expect(find.text('Moved safely; undo available.'), findsOneWidget);

    // Batch undo
    await tester.tap(find.text('Select undoable'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo selected (2)'));
    await tester.pumpAndSettle();
    expect(fakeService.undoneIds, <int>[10, 11]);

    // Search filter
    await tester.enterText(find.byType(TextField), 'vacation');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.text('Filed photo'), findsOneWidget);
    expect(find.text('Moved to Safe Trash'), findsNothing);

    // Switch to Recovery tab inside Activity
    await tester.tap(find.text('Recovery'));
    await tester.pumpAndSettle();
    expect(find.text('Nothing purges Recovery automatically'), findsOneWidget);
  });
}

class _FakeAdminSessionService implements AdminSessionService {
  final StreamController<AdminSessionStatus> _controller =
      StreamController<AdminSessionStatus>.broadcast();
  AdminSessionStatus _status = AdminSessionStatus(
    state: AdminSessionState.active,
    expiresAt: DateTime.now().toUtc().add(const Duration(minutes: 10)),
  );
  bool lockedCalled = false;

  @override
  AdminSessionStatus get currentStatus => _status;

  @override
  Stream<AdminSessionStatus> get statusStream => _controller.stream;

  @override
  Future<void> lockNow() async {
    lockedCalled = true;
    _status = const AdminSessionStatus(state: AdminSessionState.locked);
    _controller.add(_status);
  }

  @override
  Future<AdminSessionPreferences> loadPreferences() async =>
      const AdminSessionPreferences();

  @override
  Future<void> savePreferences(AdminSessionPreferences preferences) async {}

  @override
  Future<AdminSessionStatus> unlockForPlan(
    MaintenancePlan plan, {
    bool isBackgroundAutomation = false,
  }) async => _status;

  @override
  Future<PrivilegedExecutionResult> executePlanStep({
    required MaintenancePlan plan,
    required PrivilegedOperationRequest request,
    void Function(String line)? onLogLine,
    bool unlockIfNeeded = true,
    bool isBackgroundAutomation = false,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<void> dispose() async {
    await _controller.close();
  }
}
