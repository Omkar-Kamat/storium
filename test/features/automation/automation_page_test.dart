import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/features/automation/domain/automation_models.dart';
import 'package:storage_keeper/features/automation/domain/automation_service.dart';
import 'package:storage_keeper/features/automation/domain/sorting_rule_models.dart';
import 'package:storage_keeper/features/automation/domain/sorting_rule_service.dart';
import 'package:storage_keeper/features/automation/ui/automation_controller.dart';
import 'package:storage_keeper/features/automation/ui/automation_page.dart';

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
  }) async =>
      null;

  @override
  Future<String?> pickDestinationFolder({String? initialPath}) async => null;

  @override
  Future<List<RuleMatchCandidate>> previewMatches({
    required String folderPath,
    List<SortingRule>? rules,
  }) async =>
      const <RuleMatchCandidate>[];

  @override
  Future<SortingRule> saveRule(SortingRule rule) async => rule;

  @override
  Future<void> setRuleEnabled(int id, {required bool isEnabled}) async {}

  @override
  Future<void> undoApply(RuleApplyResult result) async {}
}

class _FakeAutomationService implements AutomationService {
  List<AutomationJobConfig> jobs = AutomationTaskKind.values
      .map(
        (task) => AutomationJobConfig(
          task: task,
          isEnabled: false,
          schedule: AutomationSchedule.daily,
        ),
      )
      .toList();
  List<String> neverTouch = <String>['/home/user/FamilyPhotos'];
  int dryRunCalls = 0;

  @override
  Future<AutomationConfig> loadConfig() async => AutomationConfig(
        jobs: List<AutomationJobConfig>.unmodifiable(jobs),
        neverTouchFolders: List<String>.unmodifiable(neverTouch),
      );

  @override
  Future<AutomationConfig> saveJobConfig(AutomationJobConfig jobConfig) async {
    jobs = jobs
        .map((j) => j.task == jobConfig.task ? jobConfig : j)
        .toList();
    return loadConfig();
  }

  @override
  Future<String?> pickNeverTouchFolder() async => '/home/user/Taxes';

  @override
  Future<AutomationConfig> addNeverTouchFolder(String folderPath) async {
    if (!neverTouch.contains(folderPath)) {
      neverTouch.add(folderPath);
    }
    return loadConfig();
  }

  @override
  Future<AutomationConfig> removeNeverTouchFolder(String folderPath) async {
    neverTouch.remove(folderPath);
    return loadConfig();
  }

  @override
  Future<AutomationDryRunPreview> previewDryRun() async {
    dryRunCalls++;
    return AutomationDryRunPreview(
      generatedAt: DateTime.utc(2026, 12, 21),
      totalEstimatedBytesReclaimed: 4096,
      totalPersonalItemsQueuedForReview: 0,
      taskResults: <AutomationTaskRunResult>[
        AutomationTaskRunResult(
          task: AutomationTaskKind.safeJunkCleanup,
          dryRun: true,
          success: true,
          summary: 'Dry run: would move 2 safe junk item(s) (4.0 KB).',
          ranAt: DateTime.utc(2026, 12, 21),
          itemsAffected: 2,
          bytesReclaimed: 4096,
        ),
      ],
    );
  }

  @override
  Future<AutomationTaskRunResult> runOneClickLowDiskCleanup() {
    throw UnimplementedError();
  }

  @override
  Future<AutomationTaskRunResult> runTask(
    AutomationTaskKind task, {
    bool dryRun = false,
  }) {
    throw UnimplementedError();
  }
}

void main() {
  testWidgets(
    'AutomationPage displays scheduled jobs, dry-run preview, and never-touch folders',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final autoService = _FakeAutomationService();
      final controller = AutomationController(
        service: _FakeSortingRuleService(),
        automationService: autoService,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AutomationPage(controller: controller),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Safe Junk Cleanup'), findsOneWidget);
      expect(find.text('Purge Expired Safe Trash'), findsOneWidget);
      expect(find.text('Automatic Update Checks'), findsOneWidget);
      expect(
        find.text('Automatic Update Installation (Optional)'),
        findsOneWidget,
      );
      expect(find.text('/home/user/FamilyPhotos'), findsOneWidget);

      // Toggle first job on.
      await tester.tap(find.byType(Switch).first);
      await tester.pumpAndSettle();
      expect(autoService.jobs.first.isEnabled, isTrue);

      // Run preview.
      await tester.ensureVisible(find.text('Preview only (no changes)'));
      await tester.tap(find.text('Preview only (no changes)'));
      await tester.pumpAndSettle();
      expect(autoService.dryRunCalls, 1);
      expect(find.textContaining('Estimated to move to Recovery:'), findsOneWidget);

      // Add a never-touch folder.
      await tester.ensureVisible(find.text('Add Never-Touch Folder'));
      await tester.tap(find.text('Add Never-Touch Folder'));
      await tester.pumpAndSettle();
      expect(find.text('/home/user/Taxes'), findsOneWidget);

      // Switch to Sorting Rules tab.
      await tester.ensureVisible(find.text('Sorting Rules'));
      await tester.tap(find.text('Sorting Rules'));
      await tester.pumpAndSettle();
      expect(find.text('No automation rules active'), findsOneWidget);
    },
  );
}
