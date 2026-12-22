import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/models/favourite_folder_entry.dart';
import 'package:storage_keeper/core/database/models/protected_location_entry.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/favourite_folders_repository.dart';
import 'package:storage_keeper/core/database/repositories/inbox_items_repository.dart';
import 'package:storage_keeper/core/database/repositories/media_index_repository.dart';
import 'package:storage_keeper/core/database/repositories/protected_locations_repository.dart';
import 'package:storage_keeper/core/database/repositories/reviewed_markers_repository.dart';
import 'package:storage_keeper/core/database/repositories/rules_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/services/protected_location_checker.dart';
import 'package:storage_keeper/core/services/safe_file_mover.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/automation/data/local_sorting_rule_service.dart';
import 'package:storage_keeper/features/automation/domain/sorting_rule_models.dart';
import 'package:storage_keeper/features/cleanup/data/local_cleanup_service.dart';
import 'package:storage_keeper/features/cleanup/data/local_duplicate_service.dart';
import 'package:storage_keeper/features/cleanup/data/local_file_finder_service.dart';
import 'package:storage_keeper/features/cleanup/domain/cleanup_models.dart';
import 'package:storage_keeper/features/cleanup/domain/file_finder_models.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_category.dart';
import 'package:storage_keeper/features/file_inbox/data/local_file_inbox_service.dart';
import 'package:storage_keeper/features/file_inbox/data/local_inbox_swipe_review_service.dart';
import 'package:storage_keeper/features/file_inbox/domain/file_inbox_models.dart';
import 'package:storage_keeper/features/media_review/data/local_folder_target_service.dart';
import 'package:storage_keeper/features/media_review/domain/folder_target_models.dart';
import 'package:storage_keeper/features/media_review/domain/media_models.dart';

void main() {
  group('ProtectedLocationChecker', () {
    test('protects system folders, hidden configuration, source code, and user places', () async {
      final db = AppDatabase.openInMemory();
      addTearDown(db.close);

      final protectedRepo = SqliteProtectedLocationsRepository(db);
      final settingsService = DefaultSettingsService(
        SqliteSettingsRepository(db),
      );
      await protectedRepo.upsert(
        ProtectedLocationEntry(
          path: '/home/tester/ImportantWork',
          label: 'ImportantWork',
          createdAt: DateTime.utc(2026, 12, 22),
        ),
      );

      final checker = await ProtectedLocationChecker.load(
        protectedRepo,
        settingsService: settingsService,
        homeDirectoryPath: '/home/tester',
      );

      // System folders
      expect(checker.isProtected('/etc/passwd', operation: ProtectedOperation.scan), isTrue);
      expect(checker.isProtected('/usr/bin/env'), isTrue);

      // Hidden configuration
      expect(checker.isProtected('/home/tester/.ssh/id_ed25519'), isTrue);
      expect(checker.isProtected('/home/tester/.config/app.json', operation: ProtectedOperation.filing), isTrue);
      expect(checker.isProtected('/home/tester/Downloads/.env', operation: ProtectedOperation.automation), isTrue);

      // Source code & git
      expect(checker.isProtected('/home/tester/repo/.git/config', operation: ProtectedOperation.filing), isTrue);
      expect(checker.isProtected('/home/tester/repo/lib/main.dart'), isTrue);
      expect(checker.isProtected('/home/tester/repo/pubspec.yaml', operation: ProtectedOperation.automation), isTrue);
      // Scan still counts source files in non-protected folders for storage overview.
      expect(checker.isProtected('/home/tester/repo/lib/main.dart', operation: ProtectedOperation.scan), isFalse);

      // User-protected folder applies to every operation
      for (final op in ProtectedOperation.values) {
        expect(
          checker.isProtected('/home/tester/ImportantWork/tax.pdf', operation: op),
          isTrue,
        );
      }

      // Default summaries provide plain-language groups
      final summaries = ProtectedLocationChecker.defaultGroupSummaries(
        homeDirectoryPath: '/home/tester',
      );
      expect(summaries.map((g) => g.title), containsAll(<String>[
        'System folders',
        'Hidden configuration',
        'Source code',
      ]));

      expect(
        () => checker.ensureAllowed('/home/tester/ImportantWork/tax.pdf'),
        throwsA(isA<ProtectedLocationException>()),
      );
    });
  });

  group('Shared protection check across cleanup, filing, and automation', () {
    late Directory tempRoot;
    late AppDatabase db;
    late SafeTrashService safeTrashService;
    late SqliteProtectedLocationsRepository protectedRepo;
    late SettingsService settingsService;
    late SqliteActionLogRepository actionLogRepo;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('storium_places_guard_');
      db = AppDatabase.openInMemory();
      actionLogRepo = SqliteActionLogRepository(db);
      final trashIndexRepo = SqliteTrashIndexRepository(db);
      settingsService = DefaultSettingsService(SqliteSettingsRepository(db));
      protectedRepo = SqliteProtectedLocationsRepository(db);
      safeTrashService = DefaultSafeTrashService(
        holdingDirectoryPath: '${tempRoot.path}/holding',
        trashIndexRepository: trashIndexRepo,
        actionLogRepository: actionLogRepo,
        settingsService: settingsService,
      );
    });

    tearDown(() async {
      db.close();
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('cleanup, duplicate, and file finder services refuse protected files', () async {
      final protectedDir = Directory('${tempRoot.path}/vault')..createSync();
      final protectedFile = File('${protectedDir.path}/keep.log')
        ..writeAsStringSync('important');
      await protectedRepo.upsert(
        ProtectedLocationEntry(
          path: protectedDir.path,
          label: 'Vault',
          createdAt: DateTime.utc(2026, 12, 22),
        ),
      );

      final cleanupService = LocalCleanupService(
        safeTrashService: safeTrashService,
        protectedLocationsRepository: protectedRepo,
        settingsService: settingsService,
        homeDirectoryPath: tempRoot.path,
      );
      final cleanupResult = await cleanupService.cleanSelected(
        dryRun: false,
        categories: <CleanupCategory>[
          CleanupCategory(
            id: CleanupCategoryId.userCaches,
            title: 'User caches',
            explanation: 'Test',
            requiresAdmin: false,
            items: <CleanupItem>[
              CleanupItem(
                path: protectedFile.path,
                name: 'keep.log',
                sizeBytes: 9,
              ),
            ],
            totalBytes: 9,
          ),
        ],
      );
      expect(cleanupResult.cleanedItemCount, 0);
      expect(cleanupResult.failures, hasLength(1));
      expect(await protectedFile.exists(), isTrue);

      final duplicateService = LocalDuplicateService(
        safeTrashService: safeTrashService,
        settingsService: settingsService,
        protectedLocationsRepository: protectedRepo,
      );
      final dupResult = await duplicateService.moveToSafeTrash(<String>[protectedFile.path]);
      expect(dupResult.cleanedItemCount, 0);
      expect(dupResult.failures, hasLength(1));
      expect(await protectedFile.exists(), isTrue);

      final fileFinderService = LocalFileFinderService(
        safeTrashService: safeTrashService,
        settingsService: settingsService,
        protectedLocationsRepository: protectedRepo,
      );
      final finderResult = await fileFinderService.moveToSafeTrash(<ScannedFileItem>[
        ScannedFileItem(
          path: protectedFile.path,
          name: 'keep.log',
          folder: protectedDir.path,
          extension: 'log',
          category: StorageCategory.other,
          sizeBytes: 9,
          modifiedAt: DateTime.utc(2026, 12, 22),
          accessedAt: DateTime.utc(2026, 12, 22),
          isInstaller: false,
          isArchive: false,
          isUsedInstallerOrArchive: false,
          previewKind: FilePreviewKind.text,
        ),
      ]);
      expect(finderResult.cleanedItemCount, 0);
      expect(finderResult.failures, hasLength(1));
      expect(await protectedFile.exists(), isTrue);
    });

    test('filing services refuse to move files from protected locations', () async {
      final protectedDir = Directory('${tempRoot.path}/vault')..createSync();
      final protectedFile = File('${protectedDir.path}/invoice.pdf')
        ..writeAsStringSync('pdf');
      final destDir = Directory('${tempRoot.path}/filed')..createSync();
      await protectedRepo.upsert(
        ProtectedLocationEntry(
          path: protectedDir.path,
          label: 'Vault',
          createdAt: DateTime.utc(2026, 12, 22),
        ),
      );

      final fileInboxService = LocalFileInboxService(
        safeTrashService: safeTrashService,
        settingsService: settingsService,
        inboxItemsRepository: SqliteInboxItemsRepository(db),
        reviewedMarkersRepository: SqliteReviewedMarkersRepository(db),
        protectedLocationsRepository: protectedRepo,
      );
      final swipeService = LocalInboxSwipeReviewService(
        fileInboxService: fileInboxService,
        favouriteFoldersRepository: SqliteFavouriteFoldersRepository(db),
        inboxItemsRepository: SqliteInboxItemsRepository(db),
        reviewedMarkersRepository: SqliteReviewedMarkersRepository(db),
        safeFileMover: SafeFileMover(actionLogRepository: actionLogRepo),
        settingsService: settingsService,
        protectedLocationsRepository: protectedRepo,
      );

      final moveResult = await swipeService.fileItemsToFolder(
        <FileInboxItem>[
          FileInboxItem(
            path: protectedFile.path,
            name: 'invoice.pdf',
            folder: protectedDir.path,
            sourceFolderLabel: 'Vault',
            kind: FileInboxKind.document,
            sizeBytes: 3,
            modifiedAt: DateTime.utc(2026, 12, 22),
            detectedAt: DateTime.utc(2026, 12, 22),
          ),
        ],
        target: FavouriteFolderEntry(
          path: destDir.path,
          label: 'Filed',
          createdAt: DateTime.utc(2026, 12, 22),
        ),
      );
      expect(moveResult.moved, isEmpty);
      expect(moveResult.failures, hasLength(1));
      expect(await protectedFile.exists(), isTrue);

      final folderTargetService = LocalFolderTargetService(
        settingsService: settingsService,
        actionLogRepository: actionLogRepo,
        mediaIndexRepository: SqliteMediaIndexRepository(db),
        protectedLocationsRepository: protectedRepo,
      );
      final targetResult = await folderTargetService.moveItems(
        <MediaItem>[
          MediaItem(
            path: protectedFile.path,
            name: 'invoice.pdf',
            folder: protectedDir.path,
            type: MediaType.photo,
            sizeBytes: 3,
            dateTaken: DateTime.utc(2026, 12, 22),
            modifiedAt: DateTime.utc(2026, 12, 22),
            indexedAt: DateTime.utc(2026, 12, 22),
          ),
        ],
        target: FolderTarget(
          id: 't1',
          name: 'Filed',
          path: destDir.path,
        ),
      );
      expect(targetResult.movedItems, isEmpty);
      expect(targetResult.failures, hasLength(1));
      expect(await protectedFile.exists(), isTrue);
    });

    test('automation sorting rules skip and refuse protected locations', () async {
      final protectedDir = Directory('${tempRoot.path}/vault')..createSync();
      final protectedFile = File('${protectedDir.path}/notes.txt')
        ..writeAsStringSync('keep');
      final destDir = Directory('${tempRoot.path}/sorted')..createSync();
      await protectedRepo.upsert(
        ProtectedLocationEntry(
          path: protectedDir.path,
          label: 'Vault',
          createdAt: DateTime.utc(2026, 12, 22),
        ),
      );

      final ruleService = LocalSortingRuleService(
        rulesRepository: SqliteRulesRepository(db),
        actionLogRepository: actionLogRepo,
        safeTrashService: safeTrashService,
        protectedLocationsRepository: protectedRepo,
        settingsService: settingsService,
      );

      final rule = SortingRule(
        id: 1,
        name: 'Move txt',
        conditionField: RuleConditionField.extensionIs,
        pattern: 'txt',
        actionType: RuleActionType.moveToFolder,
        destination: destDir.path,
        priority: 1,
        createdAt: DateTime.utc(2026, 12, 22),
        updatedAt: DateTime.utc(2026, 12, 22),
      );

      final preview = await ruleService.previewMatches(
        folderPath: protectedDir.path,
        rules: <SortingRule>[rule],
      );
      expect(preview, isEmpty);

      final applyResult = await ruleService.applyMatches(<RuleMatchCandidate>[
        RuleMatchCandidate(
          path: protectedFile.path,
          name: 'notes.txt',
          sizeBytes: 4,
          modifiedAt: DateTime.utc(2026, 12, 22),
          rule: rule,
          resolvedDestination: destDir.path,
        ),
      ]);
      expect(applyResult.movedRecords, isEmpty);
      expect(applyResult.failures, hasLength(1));
      expect(await protectedFile.exists(), isTrue);
    });
  });
}
