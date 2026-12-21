import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/rules_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/automation/data/local_sorting_rule_service.dart';
import 'package:storage_keeper/features/automation/domain/sorting_rule_models.dart';
import 'package:storage_keeper/features/automation/ui/automation_controller.dart';
import 'package:storage_keeper/features/automation/ui/automation_page.dart';

void main() {
  late Directory tempDir;
  late AppDatabase db;
  late LocalSortingRuleService service;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('storium_rules_test_');
    db = AppDatabase.openInMemory();
    final actionLogRepo = SqliteActionLogRepository(db);
    final rulesRepo = SqliteRulesRepository(db);
    final settingsRepo = SqliteSettingsRepository(db);
    final trashRepo = SqliteTrashIndexRepository(db);
    final settingsService = DefaultSettingsService(settingsRepo);
    final safeTrash = DefaultSafeTrashService(
      trashIndexRepository: trashRepo,
      actionLogRepository: actionLogRepo,
      settingsService: settingsService,
      holdingDirectoryPath: '${tempDir.path}/holding',
    );
    service = LocalSortingRuleService(
      rulesRepository: rulesRepo,
      actionLogRepository: actionLogRepo,
      safeTrashService: safeTrash,
    );
  });

  tearDown(() {
    db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('saves, matches, applies, and undoes "Receipts go to Finance" rule', () async {
    final downloadsDir = Directory('${tempDir.path}/Downloads')..createSync();
    final financeDir = Directory('${tempDir.path}/Documents/Finance');
    final receiptFile = File('${downloadsDir.path}/tax_receipt_2025.pdf')
      ..writeAsStringSync('receipt pdf');
    final otherFile = File('${downloadsDir.path}/vacation.png')
      ..writeAsStringSync('png');

    final now = DateTime.now().toUtc();
    final savedRule = await service.saveRule(
      SortingRule(
        name: 'Receipts go to Finance',
        conditionField: RuleConditionField.nameContains,
        pattern: 'receipt, invoice',
        actionType: RuleActionType.moveToFolder,
        destination: financeDir.path,
        createdAt: now,
        updatedAt: now,
      ),
    );
    expect(savedRule.id, isNotNull);

    final matches = await service.previewMatches(folderPath: downloadsDir.path);
    expect(matches.length, 1);
    expect(matches.first.name, 'tax_receipt_2025.pdf');
    expect(matches.first.resolvedDestination, financeDir.path);

    final result = await service.applyMatches(matches);
    expect(result.totalProcessed, 1);
    expect(result.failures, isEmpty);
    expect(receiptFile.existsSync(), isFalse);
    expect(File('${financeDir.path}/tax_receipt_2025.pdf').existsSync(), isTrue);
    expect(otherFile.existsSync(), isTrue);

    await service.undoApply(result);
    expect(receiptFile.existsSync(), isTrue);
    expect(File('${financeDir.path}/tax_receipt_2025.pdf').existsSync(), isFalse);
  });

  testWidgets('AutomationPage creates a rule through the friendly form', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = AutomationController(service: service);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AutomationPage(controller: controller),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No automation rules active'), findsOneWidget);

    await tester.tap(find.text('Create First Rule'));
    await tester.pumpAndSettle();

    expect(find.text('New Sorting Rule'), findsOneWidget);
    await tester.tap(find.text('Receipts → Finance'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Create Rule'));
    await tester.pumpAndSettle();

    expect(find.text('Receipts go to Finance'), findsOneWidget);
    expect(controller.rules.length, 1);
  });
}
