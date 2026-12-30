import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/models/favourite_folder_entry.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/favourite_folders_repository.dart';
import 'package:storage_keeper/core/database/repositories/filing_preferences_repository.dart';
import 'package:storage_keeper/core/database/repositories/inbox_items_repository.dart';
import 'package:storage_keeper/core/database/repositories/operation_journal_repository.dart';
import 'package:storage_keeper/core/database/repositories/protected_locations_repository.dart';
import 'package:storage_keeper/core/database/repositories/reviewed_markers_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/operations/operation_file_system.dart';
import 'package:storage_keeper/core/operations/operation_pipeline.dart';
import 'package:storage_keeper/core/operations/operation_scheduler.dart';
import 'package:storage_keeper/core/safety/safety_policy.dart';
import 'package:storage_keeper/core/services/learned_filing_preferences_models.dart';
import 'package:storage_keeper/core/services/learned_filing_preferences_service.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/file_inbox/data/local_file_inbox_service.dart';
import 'package:storage_keeper/features/file_inbox/data/local_inbox_batch_service.dart';
import 'package:storage_keeper/features/file_inbox/domain/file_inbox_models.dart';
import 'package:storage_keeper/features/file_inbox/domain/inbox_batch_plan_models.dart';
import 'package:storage_keeper/features/media_review/data/media_thumbnail_generator.dart';

void main() {
  late Directory tempDir;
  late Directory downloadsDir;
  late Directory desktopDir;
  late AppDatabase db;
  late LocalFileInboxService inboxService;
  late LocalInboxBatchService batchService;
  late LocalLearnedFilingPreferencesService learnedService;
  late SqliteFavouriteFoldersRepository favRepo;
  late DefaultOperationPipeline pipeline;
  late DefaultOperationScheduler scheduler;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('inbox_v3_test_');
    downloadsDir = Directory('${tempDir.path}/Downloads')..createSync();
    desktopDir = Directory('${tempDir.path}/Desktop')..createSync();

    db = AppDatabase.openInMemory();
    final settingsService = DefaultSettingsService(
      SqliteSettingsRepository(db),
    );
    final protectedRepo = SqliteProtectedLocationsRepository(db);
    final actionLogRepo = SqliteActionLogRepository(db);
    final trashRepo = SqliteTrashIndexRepository(db);
    final journalRepo = SqliteOperationJournalRepository(db);
    final inboxRepo = SqliteInboxItemsRepository(db);
    final markersRepo = SqliteReviewedMarkersRepository(db);
    favRepo = SqliteFavouriteFoldersRepository(db);
    final safetyPolicy = DefaultSafetyPolicy(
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

    final safeTrash = DefaultSafeTrashService(
      trashIndexRepository: trashRepo,
      actionLogRepository: actionLogRepo,
      settingsService: settingsService,
      holdingDirectoryPath: '${tempDir.path}/holding',
      operationPipeline: pipeline,
      operationScheduler: scheduler,
    );

    inboxService = LocalFileInboxService(
      inboxItemsRepository: inboxRepo,
      reviewedMarkersRepository: markersRepo,
      settingsService: settingsService,
      safeTrashService: safeTrash,
      protectedLocationsRepository: protectedRepo,
      thumbnailGenerator: MediaThumbnailGenerator(
        cacheRootPath: '${tempDir.path}/cache',
      ),
      defaultHomeDirectory: tempDir.path,
    );

    learnedService = LocalLearnedFilingPreferencesService(
      preferencesRepository: SqliteFilingPreferencesRepository(db),
      settingsService: settingsService,
    );

    batchService = LocalInboxBatchService(
      fileInboxService: inboxService,
      favouriteFoldersRepository: favRepo,
      inboxItemsRepository: inboxRepo,
      reviewedMarkersRepository: markersRepo,
      operationPipeline: pipeline,
      operationScheduler: scheduler,
      settingsService: settingsService,
      protectedLocationsRepository: protectedRepo,
      learnedFilingPreferencesService: learnedService,
      defaultHomeDirectory: tempDir.path,
    );

    await inboxService.setWatchedFolders(<String>[
      downloadsDir.path,
      desktopDir.path,
    ]);
  });

  tearDown(() {
    db.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test(
    'INB-01 & INB-08: consolidates multiple sources and groups sidecars with primary files',
    () async {
      File('${downloadsDir.path}/IMG_001.JPG').writeAsBytesSync(<int>[1, 2, 3]);
      File('${downloadsDir.path}/IMG_001.CR2').writeAsBytesSync(<int>[4, 5, 6]);
      File('${downloadsDir.path}/IMG_001.JPG.xmp').writeAsStringSync('<xmp/>');
      File('${desktopDir.path}/clip.mp4').writeAsBytesSync(<int>[7, 8]);
      File('${desktopDir.path}/clip.srt').writeAsStringSync('1\n00:00:00');

      final snapshot = await inboxService.scanInbox();
      expect(snapshot.items.length, 2);

      final byName = <String, FileInboxItem>{
        for (final item in snapshot.items) item.name: item,
      };
      expect(byName.keys, unorderedEquals(<String>['IMG_001.JPG', 'clip.mp4']));
      expect(
        byName['IMG_001.JPG']!.associatedItems.map((e) => e.name),
        unorderedEquals(<String>['IMG_001.CR2', 'IMG_001.JPG.xmp']),
      );
      expect(
        byName['clip.mp4']!.associatedItems.map((e) => e.name),
        <String>['clip.srt'],
      );
    },
  );

  test(
    'INB-03 & INB-05: learns from recent local decisions and reports folders to create',
    () async {
      final invoicesTarget = '${tempDir.path}/Documents/Invoices/2026';
      await learnedService.recordFilingDecisions(
        const <FilingItemMetadata>[
          FilingItemMetadata(
            filePath: '/tmp/a/invoice_1.pdf',
            fileName: 'invoice_1.pdf',
            fileType: 'document',
            sourceFolderLabel: 'Downloads',
          ),
          FilingItemMetadata(
            filePath: '/tmp/a/invoice_2.pdf',
            fileName: 'invoice_2.pdf',
            fileType: 'document',
            sourceFolderLabel: 'Downloads',
          ),
        ],
        destinationPath: invoicesTarget,
      );

      File('${downloadsDir.path}/invoice_3.pdf').writeAsStringSync('pdf');
      final snapshot = await inboxService.scanInbox();
      final plan = await batchService.buildBatchPlan(snapshot.items);

      expect(plan.items.length, 1);
      final step = plan.items.first;
      expect(step.destinationDir, invoicesTarget);
      expect(step.confidence, InboxSuggestionConfidence.learned);
      expect(step.foldersToCreate, isNotEmpty);
      expect(plan.foldersToCreate, contains(invoicesTarget));
    },
  );

  test(
    'INB-09: detects on-disk and intra-batch conflicts, aligns sidecar rename, and blocks fail mode',
    () async {
      final targetDir = Directory('${tempDir.path}/Target')..createSync();
      File('${targetDir.path}/photo.jpg').writeAsStringSync('existing');

      File('${downloadsDir.path}/photo.jpg').writeAsStringSync('new-dl');
      File('${downloadsDir.path}/photo.jpg.xmp').writeAsStringSync('xmp-dl');
      File('${desktopDir.path}/photo.jpg').writeAsStringSync('new-desk');

      final snapshot = await inboxService.scanInbox();
      final target = FavouriteFolderEntry(
        path: targetDir.path,
        label: 'Target',
        createdAt: DateTime.now().toUtc(),
      );

      final plan = await batchService.buildBatchPlan(
        snapshot.items,
        forcedTarget: target,
      );
      expect(plan.isReadyToExecute, isTrue);

      final allResolvedDests = <String>[];
      for (final item in plan.items) {
        allResolvedDests.addAll(item.resolvedDestinationPaths.values);
      }
      expect(allResolvedDests.toSet().length, allResolvedDests.length);
      expect(
        allResolvedDests,
        containsAll(<String>[
          '${targetDir.path}/photo (1).jpg',
          '${targetDir.path}/photo (1).jpg.xmp',
          '${targetDir.path}/photo (2).jpg',
        ]),
      );

      // Switching a conflicting item to `fail` blocks execution.
      final blocked = await batchService.refreshPlanConflicts(
        plan.copyWith(
          items: <InboxBatchPlanItem>[
            plan.items.first.copyWith(
              conflictResolution: InboxConflictResolution.fail,
            ),
            ...plan.items.skip(1),
          ],
        ),
      );
      expect(blocked.isReadyToExecute, isFalse);
      expect(blocked.unresolvedConflictCount, greaterThan(0));
    },
  );

  test(
    'INB-10 & INB-11: executes approved plan through OperationPipeline with sidecars & supports batch undo',
    () async {
      final destDir = '${tempDir.path}/Sorted/Photos';
      final target = FavouriteFolderEntry(
        path: destDir,
        label: 'Sorted Photos',
        createdAt: DateTime.now().toUtc(),
      );
      await favRepo.upsert(target);

      final keepFile = File('${downloadsDir.path}/keep_me.txt')
        ..writeAsStringSync('keep');
      final photoFile = File('${downloadsDir.path}/trip.jpg')
        ..writeAsStringSync('jpg');
      final sidecarFile = File('${downloadsDir.path}/trip.jpg.xmp')
        ..writeAsStringSync('xmp');

      final snapshot = await inboxService.scanInbox();
      final plan = await batchService.buildBatchPlan(
        snapshot.items,
        forcedTarget: target,
      );

      // Reject keep_me.txt so it is untouched.
      final editedItems = plan.items
          .map(
            (item) => item.primaryItem.name == 'keep_me.txt'
                ? item.copyWith(isRejected: true)
                : item,
          )
          .toList(growable: false);
      final approvedPlan = await batchService.refreshPlanConflicts(
        plan.copyWith(items: editedItems),
      );

      final result = await batchService.executeBatchPlan(approvedPlan);
      expect(result.movedCount, 2); // trip.jpg + trip.jpg.xmp
      expect(result.skippedCount, 1);
      expect(result.supportsBatchUndo, isTrue);
      expect(result.operationId, isNotNull);

      expect(keepFile.existsSync(), isTrue);
      expect(photoFile.existsSync(), isFalse);
      expect(sidecarFile.existsSync(), isFalse);
      expect(File('$destDir/trip.jpg').existsSync(), isTrue);
      expect(File('$destDir/trip.jpg.xmp').existsSync(), isTrue);

      // Batch undo restores both primary and sidecar back to Downloads.
      final undone = await batchService.undoBatchExecution(result.operationId!);
      expect(undone, isTrue);
      expect(photoFile.existsSync(), isTrue);
      expect(sidecarFile.existsSync(), isTrue);
      expect(File('$destDir/trip.jpg').existsSync(), isFalse);
      expect(File('$destDir/trip.jpg.xmp').existsSync(), isFalse);

      final afterUndo = await inboxService.loadInbox();
      expect(
        afterUndo.items.map((e) => e.name),
        unorderedEquals(<String>['keep_me.txt', 'trip.jpg']),
      );
    },
  );
}
