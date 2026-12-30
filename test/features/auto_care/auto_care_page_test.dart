import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/database/models/action_log_entry.dart';
import 'package:storage_keeper/features/activity/domain/activity_models.dart';
import 'package:storage_keeper/features/activity/domain/activity_service.dart';
import 'package:storage_keeper/features/activity/ui/activity_controller.dart';
import 'package:storage_keeper/features/activity/ui/activity_page.dart';
import 'package:storage_keeper/features/auto_care/domain/auto_care_models.dart';
import 'package:storage_keeper/features/auto_care/domain/auto_care_service.dart';
import 'package:storage_keeper/features/auto_care/ui/auto_care_controller.dart';
import 'package:storage_keeper/features/auto_care/ui/auto_care_page.dart';

class _FakeAutoCareService implements AutoCareService {
  AutoCareConfig _config = const AutoCareConfig();
  int runCount = 0;

  @override
  Future<AutoCareConfig> loadConfig() async => _config;

  @override
  Future<List<AutoCareHistoryItem>> loadHistory({int limit = 5}) async =>
      const [];

  @override
  Future<AutoCareRunResult> runAutoCare({bool ignoreIdle = true}) async {
    runCount++;
    return AutoCareRunResult(
      ranAt: DateTime.utc(2026, 12, 22),
      summary: 'Everything looks good — nothing needed attention.',
    );
  }

  @override
  Future<AutoCareConfig> setMasterEnabled({required bool enabled}) async {
    _config = _config.copyWith(isEnabled: enabled);
    return _config;
  }

  @override
  Future<AutoCareConfig> setSwitchEnabled(
    AutoCareSwitchKind kind, {
    required bool enabled,
  }) async {
    final next = Map<AutoCareSwitchKind, bool>.from(_config.switches);
    next[kind] = enabled;
    _config = _config.copyWith(switches: next);
    return _config;
  }

  @override
  Future<AutoCareConfig> updatePreferences(
    AutoCarePreferences preferences,
  ) async {
    _config = _config.copyWith(preferences: preferences);
    return _config;
  }

  @override
  Future<AutoCareConfig> pauseAutoCare(Duration duration) async {
    _config = _config.copyWith(
      preferences: _config.preferences.copyWith(
        pausedUntil: DateTime.now().toUtc().add(duration),
      ),
    );
    return _config;
  }

  @override
  Future<AutoCareConfig> resumeAutoCare() async {
    _config = _config.copyWith(
      preferences: _config.preferences.copyWith(clearPausedUntil: true),
    );
    return _config;
  }

  @override
  Future<AutoCareConfig> approvePendingChange(String id) async {
    _config = _config.copyWith(
      pendingApprovals: _config.pendingApprovals
          .where((p) => p.id != id)
          .toList(growable: false),
    );
    return _config;
  }

  @override
  Future<AutoCareConfig> dismissPendingChange(String id) async {
    _config = _config.copyWith(
      pendingApprovals: _config.pendingApprovals
          .where((p) => p.id != id)
          .toList(growable: false),
    );
    return _config;
  }
}

class _FakeActivityService implements ActivityService {
  @override
  Future<WeeklyReportSummary> getWeeklyReport({DateTime? asOf}) async =>
      WeeklyReportSummary(
        periodStart: DateTime.utc(2026, 12, 15),
        periodEnd: DateTime.utc(2026, 12, 22),
        spaceRecoveredBytes: 0,
        itemsSortedCount: 0,
        updatesInstalledCount: 0,
        totalActionsCount: 1,
      );

  @override
  Future<List<ActivityItem>> loadActivities({
    ActivityTypeFilter typeFilter = ActivityTypeFilter.all,
    ActivityDateFilter dateFilter = ActivityDateFilter.allTime,
    int limit = 250,
  }) async =>
      <ActivityItem>[
        ActivityItem(
          id: 1,
          actionType: 'auto_care_run',
          category: ActivityCategory.automation,
          title: 'Auto Care run',
          subtitle: '2 updates available · 5 files waiting in File Inbox',
          targetPath: 'auto_care',
          destinationPath: null,
          bytesAffected: 0,
          status: ActionLogStatus.applied,
          createdAt: DateTime.utc(2026, 12, 22, 10, 30),
          undoneAt: null,
          canUndo: false,
          undoData: '{}',
        ),
      ];

  @override
  Future<ActivityUndoResult> undoActivity(ActivityItem item) =>
      throw UnimplementedError();

  @override
  Future<BatchUndoResult> batchUndo(List<ActivityItem> items) =>
      throw UnimplementedError();
}

void main() {
  testWidgets(
    'AutoCarePage displays five plain switches without a schedule builder',
    (tester) async {
      final service = _FakeAutoCareService();
      final controller = AutoCareController(service: service);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AutoCarePage(controller: controller),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Auto Care'), findsOneWidget);
      expect(find.text('Enable Auto Care'), findsOneWidget);
      for (final kind in AutoCareSwitchKind.values) {
        expect(find.text(kind.title), findsOneWidget);
        expect(find.text(kind.description), findsOneWidget);
      }

      // No schedule builder dropdowns.
      expect(find.text('Daily'), findsNothing);
      expect(find.text('Weekly'), findsNothing);
      expect(find.text('Monthly'), findsNothing);

      // Enable Auto Care and run now.
      await tester.tap(find.text('Enable Auto Care'));
      await tester.pumpAndSettle();

      expect(controller.config.isEnabled, isTrue);

      await tester.tap(find.text('Run now'));
      await tester.pumpAndSettle();

      expect(service.runCount, 1);
      expect(
        find.text('Everything looks good — nothing needed attention.'),
        findsOneWidget,
      );
    },
  );

  testWidgets('ActivityPage shows short Auto Care history card',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final controller = ActivityController(service: _FakeActivityService());

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ActivityPage(controller: controller),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Auto Care history'), findsOneWidget);
    expect(
      find.text('2 updates available · 5 files waiting in File Inbox'),
      findsWidgets,
    );
  });
}
