import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:storage_keeper/core/database/database.dart';

void main() {
  group('V2 database migration', () {
    late Directory tempDir;
    late String dbPath;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('storium_v2_mig_test_');
      dbPath = '${tempDir.path}/storage_keeper.db';
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('migrates a V1 (schema v1) sample database with zero data loss and '
        'creates a pre-migration backup', () async {
      // Create and populate a realistic V1 (schema version 1) database.
      final rawV1 = sqlite3.open(dbPath);
      try {
        rawV1.execute('PRAGMA foreign_keys = ON');
        for (final stmt in AppDatabaseSchema.createV1Statements) {
          rawV1.execute(stmt);
        }
        rawV1.execute(
          'INSERT INTO action_log (id, action_type, target_path, '
          'destination_path, undo_data, status, created_at, undone_at) '
          "VALUES (1, 'trash', '/home/user/Downloads/old.iso', "
          "'/home/user/.local/share/storage_keeper/trash/1_old.iso', "
          "'{\"op\":\"restore\"}', 'applied', 1766100000000, NULL)",
        );
        rawV1.execute(
          'INSERT INTO trash_index (id, original_path, holding_path, '
          'size_bytes, deleted_at, expires_at, restored_at, action_log_id) '
          "VALUES (1, '/home/user/Downloads/old.iso', "
          "'/home/user/.local/share/storage_keeper/trash/1_old.iso', "
          '1048576, 1766100000000, 1768692000000, NULL, 1)',
        );
        rawV1.execute(
          'INSERT INTO rules (id, name, rule_type, pattern, action, '
          'destination, is_enabled, priority, created_at, updated_at) '
          "VALUES (1, 'Receipts to Finance', 'keyword', 'receipt', 'move', "
          "'/home/user/Documents/Finance', 1, 10, 1766100000000, 1766100005000)",
        );
        rawV1.execute(
          'INSERT INTO settings (key, value, value_type, updated_at) '
          "VALUES ('trash_retention_days', '30', 'int', 1766100000000)",
        );
        rawV1.execute(
          'INSERT INTO scan_cache (path, size_bytes, modified_at, category, '
          'sha256, scanned_at) '
          "VALUES ('/home/user/Pictures/cat.png', 204800, 1766000000000, "
          "'photos', 'abc123', 1766100000000)",
        );
        rawV1.execute('PRAGMA user_version = 1');
      } finally {
        rawV1.close();
      }

      // Open with AppDatabase to trigger V1 -> V3 migration.
      final migrated = AppDatabase.openAtPath(dbPath);
      addTearDown(migrated.close);

      expect(migrated.schemaVersion, AppDatabaseSchema.currentVersion);
      expect(migrated.schemaVersion, greaterThanOrEqualTo(3));

      // Verify pre-migration backup exists.
      const backupManager = DatabaseBackupManager();
      final backupPath = backupManager.findLatestBackup(dbPath);
      expect(backupPath, isNotNull);
      expect(File(backupPath!).existsSync(), isTrue);
      expect(backupPath, contains('.v1.'));

      // Verify every V1 record survived intact.
      final actionLog = await SqliteActionLogRepository(migrated).getById(1);
      expect(actionLog, isNotNull);
      expect(actionLog!.actionType, 'trash');
      expect(actionLog.targetPath, '/home/user/Downloads/old.iso');
      expect(actionLog.status, ActionLogStatus.applied);

      final trashItems = await SqliteTrashIndexRepository(
        migrated,
      ).getActive();
      expect(trashItems, hasLength(1));
      expect(trashItems.first.originalPath, '/home/user/Downloads/old.iso');
      expect(trashItems.first.sizeBytes, 1048576);
      expect(trashItems.first.actionLogId, 1);

      final rules = await SqliteRulesRepository(migrated).getAll();
      expect(rules, hasLength(1));
      expect(rules.first.name, 'Receipts to Finance');
      expect(rules.first.destination, '/home/user/Documents/Finance');

      final setting = await SqliteSettingsRepository(
        migrated,
      ).getByKey('trash_retention_days');
      expect(setting, isNotNull);
      expect(setting!.value, '30');

      final scanCache = await SqliteScanCacheRepository(
        migrated,
      ).getByPath('/home/user/Pictures/cat.png');
      expect(scanCache, isNotNull);
      expect(scanCache!.sizeBytes, 204800);
      expect(scanCache.sha256, 'abc123');

      // Verify all V2 tables were created.
      final tableRows = migrated.raw.select(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      );
      final tableNames = tableRows.map((row) => row['name'] as String).toSet();
      expect(
        tableNames,
        containsAll(<String>[
          AppDatabaseSchema.mediaIndexTable,
          AppDatabaseSchema.recommendationsTable,
          AppDatabaseSchema.ignoredItemsTable,
          AppDatabaseSchema.scanSnapshotsTable,
          AppDatabaseSchema.inboxItemsTable,
          AppDatabaseSchema.reviewedMarkersTable,
          AppDatabaseSchema.filingPreferencesTable,
          AppDatabaseSchema.protectedLocationsTable,
          AppDatabaseSchema.favouriteFoldersTable,
          AppDatabaseSchema.autoCareSettingsTable,
        ]),
      );
    });

    test('migrates a V1.0.0 (schema v2) sample database preserving media_index '
        'and all v1 tables', () async {
      final rawV2 = sqlite3.open(dbPath);
      try {
        rawV2.execute('PRAGMA foreign_keys = ON');
        for (final stmt in AppDatabaseSchema.createV1Statements) {
          rawV2.execute(stmt);
        }
        for (final stmt in AppDatabaseSchema.createV2Statements) {
          rawV2.execute(stmt);
        }
        rawV2.execute(
          'INSERT INTO settings (key, value, value_type, updated_at) '
          "VALUES ('v2_flag_new_home', 'false', 'bool', 1766100000000)",
        );
        rawV2.execute(
          'INSERT INTO media_index (path, name, folder, media_type, '
          'size_bytes, modified_at, date_taken, duration_ms, width, height, '
          'thumbnail_path, preview_clip_path, indexed_at) '
          "VALUES ('/home/user/Pictures/sunset.jpg', 'sunset.jpg', "
          "'/home/user/Pictures', 'photo', 512000, 1766000000000, "
          "1765900000000, NULL, 1920, 1080, '/tmp/thumb.png', NULL, "
          '1766100000000)',
        );
        rawV2.execute('PRAGMA user_version = 2');
      } finally {
        rawV2.close();
      }

      final migrated = AppDatabase.openAtPath(dbPath);
      addTearDown(migrated.close);

      expect(migrated.schemaVersion, AppDatabaseSchema.currentVersion);
      expect(migrated.schemaVersion, greaterThanOrEqualTo(3));
      final media = await SqliteMediaIndexRepository(
        migrated,
      ).getAll(mediaType: 'photo');
      expect(media, hasLength(1));
      expect(media.first.path, '/home/user/Pictures/sunset.jpg');
      expect(media.first.width, 1920);
      expect(media.first.height, 1080);

      final setting = await SqliteSettingsRepository(
        migrated,
      ).getByKey('v2_flag_new_home');
      expect(setting?.value, 'false');
    });

    test('rolls back on migration failure, exposes backup, and restores cleanly',
        () {
      // Seed a V1 database.
      final rawV1 = sqlite3.open(dbPath);
      try {
        for (final stmt in AppDatabaseSchema.createV1Statements) {
          rawV1.execute(stmt);
        }
        rawV1.execute(
          'INSERT INTO settings (key, value, value_type, updated_at) '
          "VALUES ('keep_me', 'yes', 'string', 1766100000000)",
        );
        rawV1.execute('PRAGMA user_version = 1');
      } finally {
        rawV1.close();
      }

      DatabaseMigrationException? caught;
      try {
        AppDatabase.openAtPath(
          dbPath,
          onBeforeFinalizeMigration: (_, _, _) {
            throw StateError('Simulated disk error mid-migration');
          },
        );
        fail('Expected DatabaseMigrationException');
      } on DatabaseMigrationException catch (e) {
        caught = e;
      }

      expect(caught.fromVersion, 1);
      expect(caught.toVersion, AppDatabaseSchema.currentVersion);
      expect(caught.backupPath, isNotNull);
      expect(File(caught.backupPath!).existsSync(), isTrue);

      // Restore from backup and verify original V1 state & record are intact.
      const backupManager = DatabaseBackupManager();
      backupManager.restoreFromBackup(
        dbPath: dbPath,
        backupPath: caught.backupPath!,
      );

      final restoredRaw = sqlite3.open(dbPath);
      try {
        final version =
            restoredRaw.select('PRAGMA user_version').first.values.first! as int;
        expect(version, 1);
        final rows = restoredRaw.select(
          "SELECT value FROM settings WHERE key = 'keep_me'",
        );
        expect(rows, hasLength(1));
        expect(rows.first['value'], 'yes');
      } finally {
        restoredRaw.close();
      }
    });
  });

  group('V2 repositories CRUD', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase.openInMemory();
    });

    tearDown(() => db.close());

    test('RecommendationsRepository inserts, queries, snoozes, and deletes',
        () async {
      final repo = SqliteRecommendationsRepository(db);
      final now = DateTime.utc(2026, 12, 22, 10);
      final rec = await repo.insert(
        RecommendationEntry(
          type: 'junk_cleanup',
          title: 'Clean app caches',
          description: 'Recover 450 MB from temporary caches',
          sizeBytes: 450 * 1024 * 1024,
          priority: 90,
          createdAt: now,
          updatedAt: now,
        ),
      );
      expect(rec.id, isNotNull);

      final active = await repo.getByStatus('active');
      expect(active, hasLength(1));
      expect(active.first.title, 'Clean app caches');

      final snoozeUntil = now.add(const Duration(days: 7));
      await repo.updateStatus(
        rec.id!,
        status: 'snoozed',
        snoozedUntil: snoozeUntil,
      );
      expect(await repo.getByStatus('active'), isEmpty);
      final snoozed = await repo.getByStatus('snoozed');
      expect(snoozed, hasLength(1));
      expect(snoozed.first.snoozedUntil, snoozeUntil);

      await repo.deleteById(rec.id!);
      expect(await repo.getAll(), isEmpty);
    });

    test('IgnoredItemsRepository upserts, checks, lists, and removes', () async {
      final repo = SqliteIgnoredItemsRepository(db);
      final now = DateTime.utc(2026, 12, 22, 10);

      await repo.upsert(
        IgnoredItemEntry(
          path: '/home/user/Downloads/keep.iso',
          itemType: 'file',
          reason: 'Installer needed later',
          ignoredAt: now,
        ),
      );

      expect(
        await repo.isIgnored(
          '/home/user/Downloads/keep.iso',
          itemType: 'file',
        ),
        isTrue,
      );
      expect(await repo.getAll(), hasLength(1));

      await repo.remove('/home/user/Downloads/keep.iso', itemType: 'file');
      expect(
        await repo.isIgnored('/home/user/Downloads/keep.iso'),
        isFalse,
      );
    });

    test('ScanSnapshotsRepository stores lightweight daily folder totals',
        () async {
      final repo = SqliteScanSnapshotsRepository(db);
      final now = DateTime.utc(2026, 12, 22, 10);

      await repo.upsert(
        ScanSnapshotEntry(
          folderPath: '/home/user/Downloads',
          snapshotDate: '2026-12-22',
          totalBytes: 1024000,
          fileCount: 42,
          categoryBreakdownJson: '{"archives":512000}',
          createdAt: now,
        ),
      );
      // Upsert same folder + date updates totals instead of duplicating.
      await repo.upsert(
        ScanSnapshotEntry(
          folderPath: '/home/user/Downloads',
          snapshotDate: '2026-12-22',
          totalBytes: 2048000,
          fileCount: 45,
          createdAt: now,
        ),
      );

      final forFolder = await repo.getForFolder('/home/user/Downloads');
      expect(forFolder, hasLength(1));
      expect(forFolder.first.totalBytes, 2048000);
      expect(forFolder.first.fileCount, 45);

      final byDate = await repo.getByDate('2026-12-22');
      expect(byDate, hasLength(1));
    });

    test('InboxItemsRepository and ReviewedMarkersRepository track triage',
        () async {
      final inboxRepo = SqliteInboxItemsRepository(db);
      final markersRepo = SqliteReviewedMarkersRepository(db);
      final now = DateTime.utc(2026, 12, 22, 10);

      await inboxRepo.upsert(
        InboxItemEntry(
          path: '/home/user/Downloads/invoice.pdf',
          source: 'downloads',
          name: 'invoice.pdf',
          mediaType: 'document',
          sizeBytes: 12000,
          modifiedAt: now,
          detectedAt: now,
          suggestedDestination: '/home/user/Documents/Finance',
        ),
      );

      expect(await inboxRepo.getItems(reviewStatus: 'pending'), hasLength(1));
      await inboxRepo.markReviewed(
        '/home/user/Downloads/invoice.pdf',
        reviewStatus: 'filed',
        reviewAction: 'move_to_finance',
        reviewedAt: now,
      );
      expect(await inboxRepo.getItems(reviewStatus: 'pending'), isEmpty);
      expect(await inboxRepo.getItems(reviewStatus: 'filed'), hasLength(1));

      await markersRepo.upsert(
        ReviewedMarkerEntry(
          path: '/home/user/Downloads/invoice.pdf',
          markerType: 'inbox',
          decision: 'filed',
          reviewedAt: now,
        ),
      );
      final marker = await markersRepo.getByPath(
        '/home/user/Downloads/invoice.pdf',
      );
      expect(marker, isNotNull);
      expect(marker!.decision, 'filed');
    });

    test('FilingPreferencesRepository reinforces learned destinations',
        () async {
      final repo = SqliteFilingPreferencesRepository(db);
      final now = DateTime.utc(2026, 12, 22, 10);

      await repo.recordUsage(
        FilingPreferenceEntry(
          pattern: 'receipt',
          destinationPath: '/home/user/Documents/Finance',
          lastUsedAt: now,
          createdAt: now,
        ),
      );
      final reinforced = await repo.recordUsage(
        FilingPreferenceEntry(
          pattern: 'receipt',
          destinationPath: '/home/user/Documents/Finance',
          lastUsedAt: now.add(const Duration(minutes: 5)),
          createdAt: now,
        ),
      );

      expect(reinforced.usageCount, 2);
      final matches = await repo.findBestMatches('receipt');
      expect(matches, hasLength(1));
      expect(matches.first.destinationPath, '/home/user/Documents/Finance');
    });

    test('ProtectedLocations, FavouriteFolders, and AutoCareSettings CRUD',
        () async {
      final protectedRepo = SqliteProtectedLocationsRepository(db);
      final favRepo = SqliteFavouriteFoldersRepository(db);
      final autoCareRepo = SqliteAutoCareSettingsRepository(db);
      final now = DateTime.utc(2026, 12, 22, 10);

      await protectedRepo.upsert(
        ProtectedLocationEntry(
          path: '/home/user/.ssh',
          label: 'SSH Keys',
          isSystemDefault: true,
          createdAt: now,
        ),
      );
      expect(await protectedRepo.isProtected('/home/user/.ssh'), isTrue);
      expect(await protectedRepo.getAll(), hasLength(1));

      await favRepo.upsert(
        FavouriteFolderEntry(
          path: '/home/user/Pictures/Family',
          label: 'Family',
          sortOrder: 1,
          dateSubfolderMode: 'year_month',
          createdAt: now,
        ),
      );
      final favs = await favRepo.getAll();
      expect(favs, hasLength(1));
      expect(favs.first.dateSubfolderMode, 'year_month');

      await autoCareRepo.upsert(
        AutoCareSettingEntry(
          key: 'safe_junk_cleanup',
          isEnabled: true,
          updatedAt: now,
        ),
      );
      final autoSetting = await autoCareRepo.getByKey('safe_junk_cleanup');
      expect(autoSetting, isNotNull);
      expect(autoSetting!.isEnabled, isTrue);
      expect(autoSetting.schedule, 'weekly');
    });
  });
}
