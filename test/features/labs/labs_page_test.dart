import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/app/shell/app_sidebar.dart';
import 'package:storage_keeper/app/shell/v2_destination.dart';
import 'package:storage_keeper/core/services/feature_flag_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/automation/domain/automation_models.dart';
import 'package:storage_keeper/features/automation/domain/automation_service.dart';
import 'package:storage_keeper/features/automation/domain/sorting_rule_models.dart';
import 'package:storage_keeper/features/automation/domain/sorting_rule_service.dart';
import 'package:storage_keeper/features/automation/ui/automation_controller.dart';
import 'package:storage_keeper/features/automation/ui/automation_page.dart';
import 'package:storage_keeper/features/labs/ui/labs_page.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';
import 'package:storage_keeper/features/updates/domain/update_service.dart';
import 'package:storage_keeper/features/updates/ui/updates_controller.dart';
import 'package:storage_keeper/features/updates/ui/updates_page.dart';

void main() {
  testWidgets('V2Sidebar hides Developer and Labs destinations by default', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: V2Sidebar(
            selectedDestination: V2Destination.home,
            onDestinationSelected: (_) {},
          ),
        ),
      ),
    );

    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Storage'), findsOneWidget);
    expect(find.text('Organise'), findsOneWidget);
    expect(find.text('Maintain'), findsOneWidget);
    expect(find.text('Developer'), findsNothing);
    expect(find.text('Labs'), findsNothing);
  });

  testWidgets('LabsPage shows Dev Toolchains tab with developer updates only', (
    tester,
  ) async {
    final updatesController = UpdatesController(service: _FakeUpdateService());
    addTearDown(updatesController.dispose);
    final flagService = DefaultFeatureFlagService(_MemorySettingsService());

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LabsPage(
            updatesController: updatesController,
            featureFlagService: flagService,
            initialTab: LabsTab.toolchains,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Developer Toolchain Updater'), findsOneWidget);
    expect(find.text('Flutter SDK'), findsOneWidget);
    expect(find.text('Firefox'), findsNothing);
  });

  testWidgets(
    'UpdatesPage hides Dev Toolchains by default even outside Maintain mode',
    (tester) async {
      final updatesController = UpdatesController(
        service: _FakeUpdateService(),
      );
      addTearDown(updatesController.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UpdatesPage(controller: updatesController),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Firefox'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Firefox'), findsOneWidget);
      expect(find.text('Flutter SDK'), findsNothing);
      expect(find.text('Dev Toolchains'), findsNothing);
    },
  );

  testWidgets(
    'AutomationPage hides Developer Tasks by default and shows them in Labs',
    (tester) async {
      final controller = AutomationController(
        service: _FakeSortingRuleService(),
        automationService: _FakeAutomationService(),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AutomationPage(controller: controller),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Background Tasks'), findsOneWidget);
      expect(find.text('Developer Tasks (Optional)'), findsNothing);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AutomationPage(
              controller: controller,
              showDeveloperTasks: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Developer Tasks (Optional)'), findsOneWidget);
    },
  );
}

class _MemorySettingsService implements SettingsService {
  final Map<String, Object> _store = <String, Object>{};

  @override
  Future<bool> containsKey(String key) async => _store.containsKey(key);

  @override
  Future<bool?> getBool(String key) async => _store[key] as bool?;

  @override
  Future<DateTime?> getDateTime(String key) async => _store[key] as DateTime?;

  @override
  Future<double?> getDouble(String key) async => _store[key] as double?;

  @override
  Future<int?> getInt(String key) async => _store[key] as int?;

  @override
  Future<String?> getString(String key) async => _store[key] as String?;

  @override
  Future<void> remove(String key) async => _store.remove(key);

  @override
  Future<void> setBool(String key, {required bool value}) async =>
      _store[key] = value;

  @override
  Future<void> setDateTime(String key, DateTime value) async =>
      _store[key] = value;

  @override
  Future<void> setDouble(String key, double value) async =>
      _store[key] = value;

  @override
  Future<void> setInt(String key, int value) async => _store[key] = value;

  @override
  Future<void> setString(String key, String value) async =>
      _store[key] = value;
}

class _FakeUpdateService implements UpdateService {
  final _snapshot = UpdateCheckSnapshot(
    updates: const [
      PendingUpdate(
        id: 'system:firefox',
        name: 'Firefox',
        packageName: 'firefox',
        source: UpdateSource.system,
        currentVersion: '132.0',
        newVersion: '133.0',
      ),
      PendingUpdate(
        id: 'developer:flutter',
        name: 'Flutter SDK',
        packageName: 'flutter',
        source: UpdateSource.developer,
        currentVersion: '3.49.0',
        newVersion: '3.50.3',
      ),
    ],
    sourceStatuses: const [
      SourceCheckStatus(
        source: UpdateSource.system,
        status: PackageManagerStatus.available,
        updateCount: 1,
      ),
      SourceCheckStatus(
        source: UpdateSource.developer,
        status: PackageManagerStatus.available,
        updateCount: 1,
      ),
    ],
    checkedAt: DateTime(2026, 12, 22),
  );

  @override
  Future<UpdateCheckSnapshot> checkForUpdates() async => _snapshot;

  @override
  Future<DateTime?> getLastCheckedAt() async => DateTime(2026, 12, 22);

  @override
  Future<List<UpdateHistoryEntry>> loadHistory() async =>
      const <UpdateHistoryEntry>[];

  @override
  Future<UpdateCheckSnapshot?> loadCachedSnapshot() async => _snapshot;

  @override
  Future<UpdateInstallResult> installUpdates(
    List<PendingUpdate> updates, {
    void Function(UpdateInstallProgress progress)? onProgress,
  }) async => UpdateInstallResult(
    outcome: UpdateHistoryOutcome.success,
    targetedUpdates: updates,
    succeededIds: const <String>[],
    failedIds: const <String>[],
    logs: const <String>[],
    completedAt: DateTime(2026, 12, 22),
  );

  @override
  Future<PostUpdateCleanupResult> runPostUpdateCleanup(
    List<PostUpdateCleanupOption> options, {
    void Function(UpdateInstallProgress progress)? onProgress,
  }) async => PostUpdateCleanupResult(
    outcome: UpdateHistoryOutcome.success,
    completedKinds: const <PostUpdateCleanupKind>[],
    failedKinds: const <PostUpdateCleanupKind>[],
    reclaimedBytesEstimate: 0,
    logs: const <String>[],
    completedAt: DateTime(2026, 12, 22),
  );

  @override
  Future<List<PostUpdateCleanupOption>> scanPostUpdateCleanup() async =>
      const <PostUpdateCleanupOption>[];

  @override
  Future<void> requestSystemRestart() async {}
}

class _FakeSortingRuleService implements SortingRuleService {
  @override
  Future<RuleApplyResult> applyMatches(List<RuleMatchCandidate> candidates) {
    throw UnimplementedError();
  }

  @override
  Future<void> deleteRule(int id) async {}

  @override
  Future<List<SortingRule>> loadRules({bool onlyEnabled = false}) async =>
      const <SortingRule>[];

  @override
  Future<SortingRule?> matchFile({
    required String fileName,
    required DateTime modifiedAt,
    List<SortingRule>? rules,
  }) async => null;

  @override
  Future<String?> pickDestinationFolder({String? initialPath}) async => null;

  @override
  Future<List<RuleMatchCandidate>> previewMatches({
    required String folderPath,
    List<SortingRule>? rules,
  }) async => const <RuleMatchCandidate>[];

  @override
  Future<SortingRule> saveRule(SortingRule rule) async => rule;

  @override
  Future<void> setRuleEnabled(int id, {required bool isEnabled}) async {}

  @override
  Future<void> undoApply(RuleApplyResult result) async {}
}

class _FakeAutomationService implements AutomationService {
  List<AutomationJobConfig> _jobs = AutomationTaskKind.values
      .map(
        (task) => AutomationJobConfig(
          task: task,
          isEnabled: false,
          schedule: task.defaultSchedule,
        ),
      )
      .toList(growable: false);

  @override
  Future<AutomationConfig> addNeverTouchFolder(String folderPath) =>
      loadConfig();

  @override
  Future<AutomationConfig> loadConfig() async => AutomationConfig(
    jobs: _jobs,
    neverTouchFolders: const <String>[],
  );

  @override
  Future<String?> pickNeverTouchFolder() async => null;

  @override
  Future<AutomationDryRunPreview> previewDryRun() async =>
      AutomationDryRunPreview(
        generatedAt: DateTime(2026, 12, 22),
        taskResults: const <AutomationTaskRunResult>[],
        totalEstimatedBytesReclaimed: 0,
        totalPersonalItemsQueuedForReview: 0,
      );

  @override
  Future<AutomationConfig> removeNeverTouchFolder(String folderPath) =>
      loadConfig();

  @override
  Future<AutomationTaskRunResult> runOneClickLowDiskCleanup() {
    throw UnimplementedError();
  }

  @override
  Future<AutomationTaskRunResult> runTask(
    AutomationTaskKind task, {
    bool dryRun = false,
  }) async => AutomationTaskRunResult(
    task: task,
    dryRun: dryRun,
    success: true,
    summary: 'OK',
    ranAt: DateTime(2026, 12, 22),
  );

  @override
  Future<AutomationConfig> saveJobConfig(AutomationJobConfig jobConfig) async {
    _jobs = _jobs
        .map((j) => j.task == jobConfig.task ? jobConfig : j)
        .toList(growable: false);
    return loadConfig();
  }
}
