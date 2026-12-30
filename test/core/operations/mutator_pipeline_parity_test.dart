import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/operation_journal_repository.dart';
import 'package:storage_keeper/core/database/repositories/protected_locations_repository.dart';
import 'package:storage_keeper/core/database/repositories/rules_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/operations/operations.dart';
import 'package:storage_keeper/core/safety/safety.dart';
import 'package:storage_keeper/core/services/file_manager_integration_service.dart';
import 'package:storage_keeper/core/services/safe_file_mover.dart';
import 'package:storage_keeper/core/services/safe_trash_models.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/automation/data/local_sorting_rule_service.dart';
import 'package:storage_keeper/features/automation/domain/sorting_rule_models.dart';
import 'package:storage_keeper/features/developer/data/local_developer_cache_service.dart';
import 'package:storage_keeper/features/developer/domain/developer_cache_models.dart';

void main() {
  group('Mutator pipeline parity (CON-03, SAF-13, CON-08)', () {
    late Directory tempRoot;
    late Directory workDir;
    late Directory destDir;
    late Directory holdingDir;
    late AppDatabase db;
    late SqliteActionLogRepository actionLogRepo;
    late SqliteTrashIndexRepository trashRepo;
    late SqliteOperationJournalRepository journalRepo;
    late SqliteProtectedLocationsRepository protectedRepo;
    late DefaultSettingsService settingsService;
    late DefaultSafetyPolicy safetyPolicy;
    late DefaultOperationPipeline pipeline;
    late DefaultOperationScheduler scheduler;
    late DefaultSafeTrashService safeTrashService;
    late SafeFileMover safeFileMover;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('mutator_parity_');
      workDir = Directory('${tempRoot.path}/work')..createSync(recursive: true);
      destDir = Directory('${tempRoot.path}/dest')..createSync(recursive: true);
      holdingDir = Directory('${tempRoot.path}/holding')
        ..createSync(recursive: true);
      db = AppDatabase.openInMemory();
      actionLogRepo = SqliteActionLogRepository(db);
      trashRepo = SqliteTrashIndexRepository(db);
      journalRepo = SqliteOperationJournalRepository(db);
      protectedRepo = SqliteProtectedLocationsRepository(db);
      settingsService = DefaultSettingsService(SqliteSettingsRepository(db));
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
        holdingDirectoryPath: holdingDir.path,
      );
      scheduler = DefaultOperationScheduler(pipeline: pipeline);
      safeTrashService = DefaultSafeTrashService(
        trashIndexRepository: trashRepo,
        actionLogRepository: actionLogRepo,
        settingsService: settingsService,
        holdingDirectoryPath: holdingDir.path,
        safetyPolicy: safetyPolicy,
        journalRepository: journalRepo,
        operationPipeline: pipeline,
        operationScheduler: scheduler,
      );
      safeFileMover = SafeFileMover(
        actionLogRepository: actionLogRepo,
        safetyPolicy: safetyPolicy,
        settingsService: settingsService,
        journalRepository: journalRepo,
        trashIndexRepository: trashRepo,
        operationPipeline: pipeline,
        operationScheduler: scheduler,
      );
    });

    tearDown(() async {
      await scheduler.dispose();
      db.close();
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('SafeTrashService routes trash, restore, and purge through pipeline and maintains 3 space numbers', () async {
      final file = File('${workDir.path}/report.pdf')
        ..writeAsStringSync('1234567890');

      final trashed = await safeTrashService.moveToHolding(file.path);
      expect(file.existsSync(), isFalse);
      expect(File(trashed.holdingPath).existsSync(), isTrue);

      var stats = await safeTrashService.getRecoveryStats(
        potentialSavingsBytes: 50,
      );
      expect(stats.potentialSavingsBytes, 50);
      expect(stats.heldInRecoveryBytes, 10);
      expect(stats.actuallyRecoveredBytes, 0);

      final restored = await safeTrashService.restore(trashed);
      expect(restored.status, RestoreStatus.restored);
      expect(file.existsSync(), isTrue);

      final trashedAgain = await safeTrashService.moveToHolding(file.path);
      final purged = await safeTrashService.purgeSelected(
        [trashedAgain],
        userConfirmed: true,
      );
      expect(purged.purgedCount, 1);

      stats = await safeTrashService.getRecoveryStats(
        potentialSavingsBytes: 50,
      );
      expect(stats.potentialSavingsBytes, 50);
      expect(stats.heldInRecoveryBytes, 0);
      expect(stats.actuallyRecoveredBytes, 10);

      final journals = await journalRepo.listRecentJournals(limit: 20);
      expect(
        journals.map((j) => j.kind),
        containsAll(<PipelineOperationKind>[
          PipelineOperationKind.trash,
          PipelineOperationKind.restore,
          PipelineOperationKind.purge,
        ]),
      );
    });

    test('SafeFileMover routes move and undo through pipeline', () async {
      final file = File('${workDir.path}/photo.png')
        ..writeAsStringSync('imagebytes');

      final record = await safeFileMover.moveFile(
        sourcePath: file.path,
        destinationDir: destDir.path,
      );
      expect(file.existsSync(), isFalse);
      expect(File(record.destinationPath).existsSync(), isTrue);

      final undonePath = await safeFileMover.undoMove(record);
      expect(undonePath, file.path);
      expect(file.existsSync(), isTrue);

      final journals = await journalRepo.listRecentJournals(limit: 20);
      expect(
        journals.where((j) => j.kind == PipelineOperationKind.move),
        hasLength(2),
      );
    });

    test('FileManagerIntegrationService uninstall routes deletion through pipeline', () async {
      final dataHome = Directory('${tempRoot.path}/xdg_data')
        ..createSync(recursive: true);
      final integration = LocalFileManagerIntegrationService(
        dataHomeOverride: dataHome.path,
        executablePathOverride: '/usr/bin/storage_keeper',
        checkNautilusInstalled: () async => true,
        operationPipeline: pipeline,
        operationScheduler: scheduler,
        safetyPolicy: safetyPolicy,
      );

      final installed = await integration.install();
      expect(installed.isInstalled, isTrue);

      final uninstalled = await integration.uninstall();
      expect(uninstalled.isInstalled, isFalse);

      final journals = await journalRepo.listRecentJournals(limit: 10);
      expect(
        journals.any((j) => j.kind == PipelineOperationKind.purge),
        isTrue,
      );
    });

    test('Labs developer cache cleanup routes through pipeline', () async {
      final cacheDir = Directory('${workDir.path}/npm_cache')
        ..createSync(recursive: true);
      File('${cacheDir.path}/pkg.tgz').writeAsStringSync('tarball');

      final devCacheService = LocalDeveloperCacheService(
        safeTrashService: safeTrashService,
        settingsService: settingsService,
        safetyPolicy: safetyPolicy,
      );

      final cleanResult = await devCacheService.cleanGlobalCaches([
        GlobalCacheItem(
          id: 'npm',
          name: 'npm cache',
          categoryLabel: 'Package Manager Caches',
          path: cacheDir.path,
          kind: DeveloperArtifactKind.globalPackageCache,
          sizeBytes: 7,
          lastActivity: DateTime.utc(2026),
          rebuildCommand: 'npm install',
        ),
      ]);

      expect(cleanResult.cleanedCount, 1);
      expect(cacheDir.existsSync(), isFalse);

      final journals = await journalRepo.listRecentJournals(limit: 10);
      expect(
        journals.any(
          (j) =>
              j.kind == PipelineOperationKind.trash &&
              j.entryPoint == SafetyEntryPoint.labs,
        ),
        isTrue,
      );
    });

    test('Automation sorting rule move routes through pipeline', () async {
      final rulesRepo = SqliteRulesRepository(db);
      final sortingService = LocalSortingRuleService(
        rulesRepository: rulesRepo,
        actionLogRepository: actionLogRepo,
        safeTrashService: safeTrashService,
        protectedLocationsRepository: protectedRepo,
        settingsService: settingsService,
        fileMover: safeFileMover,
        safetyPolicy: safetyPolicy,
      );

      final invoice = File('${workDir.path}/receipt_2026.pdf')
        ..writeAsStringSync('pdf');
      final now = DateTime.utc(2026);
      final rule = await sortingService.saveRule(
        SortingRule(
          name: 'Receipts',
          conditionField: RuleConditionField.nameContains,
          pattern: 'receipt',
          actionType: RuleActionType.moveToFolder,
          destination: destDir.path,
          createdAt: now,
          updatedAt: now,
        ),
      );

      final matches = await sortingService.previewMatches(
        folderPath: workDir.path,
        rules: [rule],
      );
      final applyResult = await sortingService.applyMatches(matches);
      expect(applyResult.movedRecords, hasLength(1));
      expect(invoice.existsSync(), isFalse);
      expect(File('${destDir.path}/receipt_2026.pdf').existsSync(), isTrue);

      final journals = await journalRepo.listRecentJournals(limit: 10);
      expect(
        journals.any((j) => j.kind == PipelineOperationKind.move),
        isTrue,
      );
    });
  });
}
