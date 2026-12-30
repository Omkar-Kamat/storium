import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/operation_journal_repository.dart';
import 'package:storage_keeper/core/database/repositories/protected_locations_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/operations/operation_file_system.dart';
import 'package:storage_keeper/core/operations/operation_models.dart';
import 'package:storage_keeper/core/operations/operation_pipeline.dart';
import 'package:storage_keeper/core/operations/operation_scheduler.dart';
import 'package:storage_keeper/core/safety/safety_policy.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/bulk_rename/data/local_bulk_rename_service.dart';
import 'package:storage_keeper/features/bulk_rename/data/rename_rule_engine.dart';
import 'package:storage_keeper/features/bulk_rename/domain/bulk_rename_models.dart';

void main() {
  late Directory tempDir;
  late Directory workDir;
  late AppDatabase db;
  late DefaultSafetyPolicy safetyPolicy;
  late DefaultOperationPipeline pipeline;
  late DefaultOperationScheduler scheduler;
  late LocalBulkRenameService service;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('bulk_rename_test_');
    workDir = Directory('${tempDir.path}/work')..createSync();
    db = AppDatabase.openInMemory();
    final settingsService = DefaultSettingsService(
      SqliteSettingsRepository(db),
    );
    final protectedRepo = SqliteProtectedLocationsRepository(db);
    final actionLogRepo = SqliteActionLogRepository(db);
    final trashRepo = SqliteTrashIndexRepository(db);
    final journalRepo = SqliteOperationJournalRepository(db);
    safetyPolicy = DefaultSafetyPolicy(
      settingsService: settingsService,
      protectedLocationsRepository: protectedRepo,
    );
    pipeline = DefaultOperationPipeline(
      safetyPolicy: safetyPolicy,
      fileSystem: LocalOperationFileSystem(),
      journalRepository: journalRepo,
      actionLogRepository: actionLogRepo,
      trashIndexRepository: trashRepo,
      holdingDirectoryPath: '${tempDir.path}/holding',
    );
    scheduler = DefaultOperationScheduler(pipeline: pipeline);
    service = LocalBulkRenameService(
      operationPipeline: pipeline,
      operationScheduler: scheduler,
      safetyPolicy: safetyPolicy,
      clock: () => DateTime(2026, 12, 29, 12),
    );
  });

  tearDown(() async {
    await scheduler.dispose();
    db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('RenameRuleEngine (REN-02 to REN-06)', () {
    const engine = RenameRuleEngine();

    test('supports find/replace, regex, prefix, suffix, and case modes', () {
      final items = <BulkRenameItemInput>[
        BulkRenameItemInput(path: '${workDir.path}/my_old_photo.JPG'),
      ];

      final preview = engine.buildPreview(
        items: items,
        config: const BulkRenameRuleConfig(
          findText: r'old_(\w+)',
          replaceText: r'new_$1',
          useRegex: true,
        ),
      );
      expect(preview.regexError, isNull);
      final preview2 = engine.buildPreview(
        items: items,
        config: const BulkRenameRuleConfig(
          findText: 'old_',
          replaceText: 'clean_',
          prefix: '2026_',
          suffix: '_final',
          caseMode: RenameCaseMode.titleCase,
          applyToExtension: true,
        ),
      );
      expect(
        preview2.items.single.proposedName,
        '2026_My_Clean_Photo_Final.Jpg',
      );
    });

    test('supports sequential numbering and date-based naming', () {
      final items = <BulkRenameItemInput>[
        BulkRenameItemInput(
          path: '${workDir.path}/a.png',
          dateTaken: DateTime(2025, 4, 5),
        ),
        BulkRenameItemInput(
          path: '${workDir.path}/b.png',
          dateTaken: DateTime(2025, 4, 6),
        ),
      ];

      final preview = engine.buildPreview(
        items: items,
        config: const BulkRenameRuleConfig(
          datePosition: RenameDatePosition.replace,
          dateFormat: RenameDateFormat.compactDate,
          sequencePosition: RenameSequencePosition.suffix,
          sequenceStart: 10,
          sequenceStep: 5,
        ),
      );
      expect(preview.items[0].proposedName, '20250405_010.png');
      expect(preview.items[1].proposedName, '20250406_015.png');
    });

    test('supports metadata templates (REN-04)', () {
      final items = <BulkRenameItemInput>[
        BulkRenameItemInput(
          path: '${workDir.path}/vacation/clip.mp4',
          sizeBytes: 2 * 1024 * 1024,
          dateTaken: DateTime(2026, 7, 14),
          width: 1920,
          height: 1080,
          durationMs: 12400,
          category: 'video',
        ),
      ];

      final preview = engine.buildPreview(
        items: items,
        config: const BulkRenameRuleConfig(
          template: '{date}_{parent}_{resolution}_{duration}_{category}_{size}',
        ),
      );
      expect(
        preview.items.single.proposedName,
        '2026-07-14_vacation_1920x1080_12s_video_2.0MB.mp4',
      );
    });

    test('handles unusual filenames (spaces, unicode, dotfiles, multi-dot)', () {
      final items = <BulkRenameItemInput>[
        BulkRenameItemInput(path: '${workDir.path}/.gitignore'),
        BulkRenameItemInput(path: '${workDir.path}/.env.local'),
        BulkRenameItemInput(path: '${workDir.path}/café 🚀 #1 (copy).tar.gz'),
      ];

      final preview = engine.buildPreview(
        items: items,
        config: const BulkRenameRuleConfig(prefix: 'bak_'),
      );
      expect(preview.items[0].proposedName, 'bak_.gitignore');
      expect(preview.items[1].proposedName, 'bak_.env.local');
      expect(
        preview.items[2].proposedName,
        'bak_café 🚀 #1 (copy).tar.gz',
      );
      expect(preview.hasBlockingIssues, isFalse);
    });

    test('detects invalid names, intra-batch and disk collisions', () {
      final items = <BulkRenameItemInput>[
        BulkRenameItemInput(path: '${workDir.path}/a.txt'),
        BulkRenameItemInput(path: '${workDir.path}/b.txt'),
      ];

      // Invalid slash.
      final invalid = engine.buildPreview(
        items: items,
        config: const BulkRenameRuleConfig(prefix: 'bad/'),
      );
      expect(invalid.items[0].issue, RenameIssueKind.invalidName);
      expect(invalid.hasBlockingIssues, isTrue);

      // > 255 bytes.
      final tooLong = engine.buildPreview(
        items: items,
        config: BulkRenameRuleConfig(prefix: 'x' * 255),
      );
      expect(tooLong.items[0].issue, RenameIssueKind.invalidName);

      // Intra-batch collision.
      final intra = engine.buildPreview(
        items: items,
        config: const BulkRenameRuleConfig(
          datePosition: RenameDatePosition.replace,
        ),
      );
      expect(intra.items[0].issue, RenameIssueKind.intraBatchCollision);
      expect(intra.hasBlockingIssues, isTrue);

      // Disk collision with non-selected sibling.
      final disk = engine.buildPreview(
        items: <BulkRenameItemInput>[items[0]],
        config: const BulkRenameRuleConfig(findText: 'a', replaceText: 'c'),
        existingSiblingsByDir: <String, Set<String>>{
          workDir.path: <String>{'a.txt', 'c.txt'},
        },
      );
      expect(disk.items.single.issue, RenameIssueKind.diskCollision);
      expect(disk.hasBlockingIssues, isTrue);
    });

    test('distinguishes case-sensitive warning vs case-insensitive block', () {
      final items = <BulkRenameItemInput>[
        BulkRenameItemInput(path: '${workDir.path}/a.txt'),
        BulkRenameItemInput(path: '${workDir.path}/B.txt'),
      ];
      const config = BulkRenameRuleConfig(
        findText: 'b',
        replaceText: 'A',
      );

      final csPreview = engine.buildPreview(
        items: items,
        config: config,
      );
      expect(
        csPreview.items[1].issue,
        RenameIssueKind.caseSensitivityConflict,
      );
      expect(csPreview.items[1].isWarningOnly, isTrue);
      expect(csPreview.hasBlockingIssues, isFalse);

      final ciPreview = engine.buildPreview(
        items: items,
        config: config,
        caseInsensitiveDirs: <String>{workDir.path},
      );
      expect(
        ciPreview.items[1].issue,
        RenameIssueKind.caseSensitivityConflict,
      );
      expect(ciPreview.items[1].isWarningOnly, isFalse);
      expect(ciPreview.hasBlockingIssues, isTrue);
    });
  });

  group('LocalBulkRenameService + OperationPipeline (REN-07, REN-08)', () {
    test('executes and undoes cyclic renames (A <-> B) safely', () async {
      final fileA = File('${workDir.path}/a.txt')..writeAsStringSync('alpha');
      final fileB = File('${workDir.path}/b.txt')..writeAsStringSync('beta');

      final items = await service.loadItems(<String>[fileA.path, fileB.path]);
      // Swap a <-> b using regex-free find/replace? Use a temp token or
      // prefix/replace: 'a' -> 'b' and 'b' -> 'a' via case-insensitive? No,
      // let's test 2-cycle by renaming a->b, b->a via custom find/replace:
      // Actually with rule engine, we can test cycle: `a.txt` -> `b.txt`,
      // `b.txt` -> `a.txt`? Let's test `1.txt -> 2.txt, 2.txt -> 3.txt` (chain)
      // AND `a_swap.txt` -> `b_swap.txt`!
      // Wait: in rule engine, `find: 'a', replace: 'b'` turns both into b.
      // A real cycle in rule engine happens with case toggle or sequence!
      // E.g. files `002_item.txt`, `001_item.txt`:
      // Renaming with sequenceStart: 1 turns `002_item.txt` -> `001_item.txt`
      // and `001_item.txt` -> `002_item.txt` — an exact 2-cycle!
      final f2 = File('${workDir.path}/item_002.txt')
        ..writeAsStringSync('second');
      final f1 = File('${workDir.path}/item_001.txt')
        ..writeAsStringSync('first');
      fileA.deleteSync();
      fileB.deleteSync();

      final loaded = await service.loadItems(<String>[f2.path, f1.path]);
      const config = BulkRenameRuleConfig(
        findText: '_00[12]',
        useRegex: true,
        sequencePosition: RenameSequencePosition.suffix,
      );

      final preview = await service.preview(loaded, config);
      expect(preview.canApply, isTrue);
      expect(preview.cycleCount, 2);
      expect(preview.items[0].proposedName, 'item_001.txt');
      expect(preview.items[1].proposedName, 'item_002.txt');

      final result = await service.apply(
        items: loaded,
        config: config,
        approval: const OperationApproval(
          userApproved: true,
          summary: 'Swap item_002 and item_001',
        ),
      );

      expect(result.succeeded, isTrue);
      expect(result.renamedCount, 2);
      expect(result.supportsUndo, isTrue);
      expect(File('${workDir.path}/item_001.txt').readAsStringSync(), 'second');
      expect(File('${workDir.path}/item_002.txt').readAsStringSync(), 'first');

      // Undo the entire cyclic batch (REN-08).
      final undoResult = await service.undoBatch(result.operationId!);
      expect(undoResult.supported, isTrue);
      expect(undoResult.failedCount, 0);
      expect(File('${workDir.path}/item_002.txt').readAsStringSync(), 'second');
      expect(File('${workDir.path}/item_001.txt').readAsStringSync(), 'first');
      expect(items.length, 2);
    });

    test('handles unusual filenames on disk and undoes cleanly', () async {
      final f1 = File('${workDir.path}/my "quoted" & #1 file.txt')
        ..writeAsStringSync('one');
      final f2 = File('${workDir.path}/résumé 🚀 100%.pdf')
        ..writeAsStringSync('two');

      final loaded = await service.loadItems(<String>[f1.path, f2.path]);
      const config = BulkRenameRuleConfig(prefix: '[2026] ');

      final result = await service.apply(
        items: loaded,
        config: config,
        approval: const OperationApproval(
          userApproved: true,
          summary: 'Prefix unusual filenames',
        ),
      );
      expect(result.succeeded, isTrue);
      expect(
        File('${workDir.path}/[2026] my "quoted" & #1 file.txt').existsSync(),
        isTrue,
      );
      expect(
        File('${workDir.path}/[2026] résumé 🚀 100%.pdf').existsSync(),
        isTrue,
      );

      final undo = await service.undoBatch(result.operationId!);
      expect(undo.failedCount, 0);
      expect(f1.existsSync(), isTrue);
      expect(f2.existsSync(), isTrue);
    });

    test('handles case-only rename on simulated case-insensitive filesystem', () async {
      final ciService = LocalBulkRenameService(
        operationPipeline: pipeline,
        operationScheduler: scheduler,
        safetyPolicy: safetyPolicy,
        caseInsensitiveProbe: (_) async => true,
      );
      final file = File('${workDir.path}/photo.jpg')..writeAsStringSync('img');
      final loaded = await ciService.loadItems(<String>[file.path]);
      const config = BulkRenameRuleConfig(
        caseMode: RenameCaseMode.uppercase,
        applyToExtension: true,
      );

      final preview = await ciService.preview(loaded, config);
      expect(preview.canApply, isTrue);
      expect(preview.items.single.isCaseOnlyChange, isTrue);
      expect(preview.items.single.proposedName, 'PHOTO.JPG');

      final result = await ciService.apply(
        items: loaded,
        config: config,
        approval: const OperationApproval(
          userApproved: true,
          summary: 'Uppercase filename',
        ),
      );
      expect(result.succeeded, isTrue);
      expect(File('${workDir.path}/PHOTO.JPG').existsSync(), isTrue);

      final undo = await ciService.undoBatch(result.operationId!);
      expect(undo.failedCount, 0);
      expect(File('${workDir.path}/photo.jpg').existsSync(), isTrue);
    });
  });
}
