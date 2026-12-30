import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/operation_journal_repository.dart';
import 'package:storage_keeper/core/database/repositories/protected_locations_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/operations/operation_file_system.dart';
import 'package:storage_keeper/core/operations/operation_pipeline.dart';
import 'package:storage_keeper/core/operations/operation_scheduler.dart';
import 'package:storage_keeper/core/safety/safety_policy.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/bulk_rename/data/local_bulk_rename_service.dart';
import 'package:storage_keeper/features/bulk_rename/ui/bulk_rename_dialog.dart';

void main() {
  late Directory tempDir;
  late Directory workDir;
  late AppDatabase db;
  late DefaultOperationScheduler scheduler;
  late LocalBulkRenameService service;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('bulk_rename_ui_test_');
    workDir = Directory('${tempDir.path}/work')..createSync();
    db = AppDatabase.openInMemory();
    final settingsService = DefaultSettingsService(
      SqliteSettingsRepository(db),
    );
    final safetyPolicy = DefaultSafetyPolicy(
      settingsService: settingsService,
      protectedLocationsRepository: SqliteProtectedLocationsRepository(db),
    );
    final pipeline = DefaultOperationPipeline(
      safetyPolicy: safetyPolicy,
      fileSystem: LocalOperationFileSystem(),
      journalRepository: SqliteOperationJournalRepository(db),
      actionLogRepository: SqliteActionLogRepository(db),
      trashIndexRepository: SqliteTrashIndexRepository(db),
      holdingDirectoryPath: '${tempDir.path}/holding',
    );
    scheduler = DefaultOperationScheduler(pipeline: pipeline);
    service = LocalBulkRenameService(
      operationPipeline: pipeline,
      operationScheduler: scheduler,
      safetyPolicy: safetyPolicy,
    );
  });

  tearDown(() async {
    await scheduler.dispose();
    db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  Future<void> pumpUntilFound(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
      if (finder.evaluate().isNotEmpty) {
        return;
      }
    }
  }

  testWidgets('BulkRenameDialog live preview, validation, apply, and undo', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final f1 = File('${workDir.path}/alpha.txt')..writeAsStringSync('a');
    final f2 = File('${workDir.path}/beta.txt')..writeAsStringSync('b');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BulkRenameDialog(
            service: service,
            paths: <String>[f1.path, f2.path],
          ),
        ),
      ),
    );
    await pumpUntilFound(tester, find.text('alpha.txt'));

    expect(find.text('Bulk Rename'), findsOneWidget);
    expect(find.text('alpha.txt'), findsWidgets);
    expect(find.text('beta.txt'), findsWidgets);

    // Enter invalid prefix containing '/' -> blocks apply.
    final prefixField = find.widgetWithText(TextField, 'Prefix');
    await tester.enterText(prefixField, 'bad/');
    await pumpUntilFound(tester, find.text('2 conflict(s)'));
    expect(find.text('2 conflict(s)'), findsOneWidget);

    // Enter valid prefix -> updates live preview and enables apply.
    await tester.enterText(prefixField, 'v2_');
    await pumpUntilFound(tester, find.text('v2_alpha.txt'));
    expect(find.text('v2_alpha.txt'), findsOneWidget);
    expect(find.text('v2_beta.txt'), findsOneWidget);
    expect(find.text('Rename 2 files'), findsOneWidget);

    // Apply rename batch.
    await tester.tap(find.text('Rename 2 files'));
    await pumpUntilFound(tester, find.text('Renamed 2 file(s).'));

    expect(find.text('Renamed 2 file(s).'), findsOneWidget);
    expect(File('${workDir.path}/v2_alpha.txt').existsSync(), isTrue);
    expect(File('${workDir.path}/v2_beta.txt').existsSync(), isTrue);

    // Undo rename batch.
    await tester.tap(find.text('Undo batch'));
    await pumpUntilFound(
      tester,
      find.text('Rename batch undone. Original filenames restored.'),
    );

    expect(
      find.text('Rename batch undone. Original filenames restored.'),
      findsOneWidget,
    );
    expect(File('${workDir.path}/alpha.txt').existsSync(), isTrue);
    expect(File('${workDir.path}/beta.txt').existsSync(), isTrue);
  });
}
