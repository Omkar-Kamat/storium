import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/automation/data/systemd_scheduler_service.dart';

import '../../fixtures/migration_install_fixture.dart';

void main() {
  group('Seeded V1, V2, fresh, and interrupted migration flows', () {
    test('fresh install initializes schema v8, verifies cleanly, and restarts '
        'twice idempotently', () async {
      final root = Directory.systemTemp.createTempSync('storium_fresh_test_');
      addTearDown(() {
        if (root.existsSync()) {
          root.deleteSync(recursive: true);
        }
      });

      final env = <String, String>{
        'HOME': '${root.path}/home',
        'XDG_DATA_HOME': '${root.path}/home/.local/share',
        'XDG_CACHE_HOME': '${root.path}/home/.cache',
        'XDG_CONFIG_HOME': '${root.path}/home/.config',
      };
      Directory(env['HOME']!).createSync(recursive: true);

      final resolver = AppDataPathResolver(environment: env);
      final service = InstallationMigrationService(pathResolver: resolver);

      final detected = service.detectInstallation();
      expect(detected.generation, LegacyInstallGeneration.fresh);
      expect(detected.databaseExists, isFalse);

      final firstRun = await service.openAndMigrate();
      expect(firstRun.database.schemaVersion, AppDatabaseSchema.currentVersion);
      expect(firstRun.migration.wasAlreadyVerified, isFalse);
      expect(firstRun.migration.verificationPassed, isTrue);
      expect(firstRun.migration.backupPath, isNull);
      firstRun.database.close();

      // Restart 1
      final secondRun = await service.openAndMigrate();
      expect(secondRun.migration.wasAlreadyVerified, isTrue);
      expect(secondRun.migration.verificationPassed, isTrue);
      secondRun.database.close();

      // Restart 2
      final thirdRun = await service.openAndMigrate();
      expect(thirdRun.migration.wasAlreadyVerified, isTrue);
      expect(thirdRun.migration.verificationPassed, isTrue);
      thirdRun.database.close();
    });

    test('seeded V1 fixture migrates DB, index metadata, derived cache, and '
        'legacy holding/ into XDG Trash, then restarts twice idempotently', () async {
      final fixture = MigrationInstallFixtureBuilder.createV1Fixture();
      addTearDown(fixture.dispose);

      expect(File(fixture.dbPath).existsSync(), isTrue);
      expect(
        File('${fixture.holdingDir}/1_old_report.pdf').existsSync(),
        isTrue,
      );
      expect(
        File('${fixture.mediaThumbsDir}/legacy_thumb.jpg').existsSync(),
        isTrue,
      );
      expect(
        File(
          '${fixture.systemdUserDir}/storage-keeper-safe-junk-cleanup.timer',
        ).existsSync(),
        isTrue,
      );
      expect(File(fixture.nautilusScriptPath).existsSync(), isTrue);
      expect(File(fixture.folderDesktopEntryPath).existsSync(), isTrue);
      expect(File(fixture.settingsBundlePath).existsSync(), isTrue);

      final resolver = AppDataPathResolver(environment: fixture.environment);
      final service = InstallationMigrationService(pathResolver: resolver);

      final detected = service.detectInstallation();
      expect(detected.generation, LegacyInstallGeneration.v1);
      expect(detected.schemaVersionBefore, 1);
      expect(detected.hasLegacyHoldingDir, isTrue);
      expect(detected.legacyHoldingFileCount, 1);
      expect(detected.hasLegacySystemdUnits, isTrue);
      expect(detected.hasDerivedMediaCache, isTrue);

      Future<({AppDatabase database, InstallMigrationResult migration})>
          runStartup() async {
        late AppDatabase db;
        final detection = service.detectInstallation();
        service.migrateLegacyDataDirectoryIfNeeded();
        db = AppDatabase.open(pathResolver: resolver);
        try {
          final trashRepo = SqliteTrashIndexRepository(db);
          final actionRepo = SqliteActionLogRepository(db);
          final settingsService = DefaultSettingsService(
            SqliteSettingsRepository(db),
          );
          final safeTrash = DefaultSafeTrashService(
            trashIndexRepository: trashRepo,
            actionLogRepository: actionRepo,
            settingsService: settingsService,
            pathResolver: resolver,
          );
          final scheduler = SystemdSchedulerService(
            systemdUserDirectory: fixture.systemdUserDir,
            executablePath: '/usr/bin/storium',
            commandRunner: (exe, args) async => const SystemdCommandResult(
              exitCode: 0,
              stdout: '',
              stderr: '',
            ),
          );
          final result = await service.completePostSchemaMigration(
            db,
            detection: detection,
            onMigrateHolding: () async {
              final res = await safeTrash.migrateV1HoldingItems();
              return res.migratedCount;
            },
            onMigrateAutomation: scheduler.cleanupLegacyUnits,
          );
          return (database: db, migration: result);
        } catch (_) {
          db.close();
          rethrow;
        }
      }

      // First upgrade run
      final run1 = await runStartup();
      expect(run1.database.schemaVersion, AppDatabaseSchema.currentVersion);
      expect(run1.migration.backupPath, contains('.v1.'));
      expect(run1.migration.migratedIndexEntries, 1);
      expect(run1.migration.migratedAnalysisEntries, 1);
      expect(run1.migration.clearedCacheFiles, 1);
      expect(run1.migration.migratedHoldingItems, 1);
      expect(run1.migration.verificationPassed, isTrue);

      // Legacy thumbnail cache, legacy DB, and legacy systemd timers were
      // cleaned up (no orphaned data or duplicate timers), while Recovery &
      // settings/rules survived at the new Storium path.
      expect(
        File('${fixture.xdgDataHome}/storium/storium.db').existsSync(),
        isTrue,
      );
      expect(File(fixture.dbPath).existsSync(), isFalse);
      expect(
        File('${fixture.mediaThumbsDir}/legacy_thumb.jpg').existsSync(),
        isFalse,
      );
      expect(
        File(
          '${fixture.systemdUserDir}/storage-keeper-safe-junk-cleanup.timer',
        ).existsSync(),
        isFalse,
      );

      final indexRows = run1.database.raw.select(
        'SELECT path, category, freshness_state FROM index_entries',
      );
      expect(indexRows, hasLength(1));
      expect(
        indexRows.first['path'],
        '${fixture.homeDir}/Pictures/vacation.jpg',
      );
      expect(indexRows.first['freshness_state'], 'stale');

      final ftsRows = run1.database.raw.select(
        "SELECT name FROM index_entries_fts WHERE index_entries_fts MATCH 'vacation'",
      );
      expect(ftsRows, hasLength(1));

      final safeTrash1 = DefaultSafeTrashService(
        trashIndexRepository: SqliteTrashIndexRepository(run1.database),
        actionLogRepository: SqliteActionLogRepository(run1.database),
        settingsService: DefaultSettingsService(
          SqliteSettingsRepository(run1.database),
        ),
        pathResolver: resolver,
      );
      final active = await safeTrash1.listActive();
      expect(active, hasLength(1));
      expect(active.first.holdingPath, startsWith(fixture.trashFilesDir));
      expect(File(active.first.holdingPath).existsSync(), isTrue);
      expect(
        active.first.originalPath,
        '${fixture.homeDir}/Documents/old_report.pdf',
      );

      final rules = await SqliteRulesRepository(run1.database).getAll();
      expect(rules, hasLength(1));
      expect(rules.first.name, 'Invoices to Finance');
      expect(await safeTrash1.getRetentionDays(), 45);
      final v1Jobs = await SqliteSettingsRepository(
        run1.database,
      ).getByKey('automation_jobs_v1');
      expect(v1Jobs, isNotNull);

      run1.database.close();

      // Restart 1: must be idempotent and already verified.
      final run2 = await runStartup();
      expect(run2.migration.wasAlreadyVerified, isTrue);
      expect(run2.migration.migratedIndexEntries, 0);
      expect(run2.migration.migratedHoldingItems, 0);
      run2.database.close();

      // Restart 2: must remain idempotent.
      final run3 = await runStartup();
      expect(run3.migration.wasAlreadyVerified, isTrue);
      expect(
        await SqliteTrashIndexRepository(run3.database).getActive(),
        hasLength(1),
      );
      run3.database.close();
    });

    test('seeded V2 fixture captures WAL-only state in backup, preserves '
        'all records and unfinished journal, and restarts twice idempotently',
        () async {
      final fixture = MigrationInstallFixtureBuilder.createV2Fixture();
      addTearDown(fixture.dispose);

      // Write an additional protected location in WAL mode while a second
      // connection holds a read snapshot so frames stay in storage_keeper.db-wal.
      final walWriter = sqlite3.open(fixture.dbPath);
      final walReader = sqlite3.open(fixture.dbPath);
      try {
        walReader.execute('BEGIN');
        walReader.select('SELECT COUNT(*) FROM settings');

        walWriter.execute(
          'INSERT INTO protected_locations '
          '(path, label, reason, is_system_default, created_at) '
          'VALUES (?, ?, ?, 0, ?)',
          <Object?>[
            '${fixture.homeDir}/TaxReturns',
            'Taxes',
            'WAL-only uncommitted checkpoint test',
            1766500001000,
          ],
        );
        expect(File('${fixture.dbPath}-wal').existsSync(), isTrue);
        expect(File('${fixture.dbPath}-wal').lengthSync(), greaterThan(0));
      } finally {
        walReader.execute('ROLLBACK');
        walReader.close();
        walWriter.close();
      }

      final resolver = AppDataPathResolver(environment: fixture.environment);
      final service = InstallationMigrationService(pathResolver: resolver);

      final detected = service.detectInstallation();
      expect(detected.generation, LegacyInstallGeneration.v2);
      expect(detected.schemaVersionBefore, 3);
      expect(detected.hasXdgTrash, isTrue);

      final scheduler = SystemdSchedulerService(
        systemdUserDirectory: fixture.systemdUserDir,
        executablePath: '/usr/bin/storium',
        commandRunner: (exe, args) async => const SystemdCommandResult(
          exitCode: 0,
          stdout: '',
          stderr: '',
        ),
      );
      final run1 = await service.openAndMigrate(
        onMigrateAutomation: scheduler.cleanupLegacyUnits,
      );
      expect(run1.database.schemaVersion, AppDatabaseSchema.currentVersion);
      expect(run1.migration.backupPath, isNotNull);
      expect(run1.migration.backupPath, contains('.v3.'));
      expect(run1.migration.clearedCacheFiles, 1);
      expect(run1.migration.verificationPassed, isTrue);
      expect(
        File('${fixture.xdgDataHome}/storium/storium.db').existsSync(),
        isTrue,
      );
      expect(File(fixture.dbPath).existsSync(), isFalse);
      expect(
        File('${fixture.systemdUserDir}/storage-keeper-auto-care.timer')
            .existsSync(),
        isFalse,
      );

      // Verify the pre-migration backup itself contains the WAL-only row.
      final backupDb = sqlite3.open(
        run1.migration.backupPath!,
        mode: OpenMode.readOnly,
      );
      try {
        final walRowInBackup = backupDb.select(
          'SELECT label FROM protected_locations WHERE path = ?',
          <Object?>['${fixture.homeDir}/TaxReturns'],
        );
        expect(walRowInBackup, hasLength(1));
        expect(walRowInBackup.first['label'], 'Taxes');
      } finally {
        backupDb.close();
      }

      final protected = await SqliteProtectedLocationsRepository(
        run1.database,
      ).getAll();
      expect(
        protected.any((e) => e.path == '${fixture.homeDir}/Work/Clients'),
        isTrue,
      );
      expect(
        protected.any((e) => e.path == '${fixture.homeDir}/TaxReturns'),
        isTrue,
      );

      final favourites = await SqliteFavouriteFoldersRepository(
        run1.database,
      ).getAll();
      expect(favourites, hasLength(1));
      expect(favourites.first.label, 'Receipts');

      final learned = await SqliteFilingPreferencesRepository(
        run1.database,
      ).getAll();
      expect(learned, hasLength(1));
      expect(learned.first.pattern, 'receipt');

      final autoCare = await SqliteAutoCareSettingsRepository(
        run1.database,
      ).getAll();
      expect(autoCare, hasLength(1));

      final snapshots = await SqliteScanSnapshotsRepository(
        run1.database,
      ).getForFolder(fixture.homeDir);
      expect(snapshots, hasLength(1));

      final journal = await SqliteSettingsRepository(
        run1.database,
      ).getByKey('v2_long_operations_journal');
      expect(journal, isNotNull);
      expect(journal!.value, contains('batch_move'));

      final safeTrash = DefaultSafeTrashService(
        trashIndexRepository: SqliteTrashIndexRepository(run1.database),
        actionLogRepository: SqliteActionLogRepository(run1.database),
        settingsService: DefaultSettingsService(
          SqliteSettingsRepository(run1.database),
        ),
        pathResolver: resolver,
      );
      final active = await safeTrash.listActive();
      expect(active, hasLength(1));
      expect(
        active.first.originalPath,
        '${fixture.homeDir}/Downloads/draft_notes.txt',
      );
      run1.database.close();

      // Restart 1
      final run2 = await service.openAndMigrate();
      expect(run2.migration.wasAlreadyVerified, isTrue);
      expect(run2.migration.verificationPassed, isTrue);
      run2.database.close();

      // Restart 2
      final run3 = await service.openAndMigrate();
      expect(run3.migration.wasAlreadyVerified, isTrue);
      expect(run3.migration.verificationPassed, isTrue);
      run3.database.close();
    });

    test('interrupted multi-step migration resumes safely on restart and '
        'schema failure restores from WAL-safe backup', () async {
      final fixture = MigrationInstallFixtureBuilder.createV1Fixture();
      addTearDown(fixture.dispose);

      final resolver = AppDataPathResolver(environment: fixture.environment);
      final service = InstallationMigrationService(pathResolver: resolver);

      // 1. Simulate schema-level failure: must roll back and restore backup.
      await expectLater(
        () => service.openAndMigrate(
          onBeforeFinalizeSchema: (db, from, to) {
            throw StateError('Simulated power loss during schema upgrade');
          },
        ),
        throwsA(isA<DatabaseMigrationException>()),
      );

      final newDbPath = resolver.resolveDatabasePath(
        ensureDirectoryExists: false,
      );
      final backupPath = const DatabaseBackupManager().findLatestBackup(
        newDbPath,
      );
      expect(backupPath, isNotNull);
      const DatabaseBackupManager().restoreFromBackup(
        dbPath: newDbPath,
        backupPath: backupPath!,
      );

      // 2. Simulate post-schema multi-step interruption before recoveryHolding.
      await expectLater(
        () => service.openAndMigrate(
          onBeforeStep: (step) async {
            if (step == 'recoveryHolding') {
              throw StateError('Simulated crash before holding migration');
            }
          },
        ),
        throwsA(isA<StateError>()),
      );

      // Next detection must see the interrupted migration state.
      final interruptedDetection = service.detectInstallation();
      expect(interruptedDetection.hasInterruptedMigration, isTrue);
      expect(interruptedDetection.interruptedState?.steps['indexMetadata'], isTrue);
      expect(interruptedDetection.interruptedState?.steps['derivedCaches'], isTrue);
      expect(
        interruptedDetection.interruptedState?.steps['recoveryHolding'],
        isFalse,
      );

      // 3. Resume safely on restart.
      late AppDatabase resumedDb;
      resumedDb = AppDatabase.open(pathResolver: resolver);
      final safeTrash = DefaultSafeTrashService(
        trashIndexRepository: SqliteTrashIndexRepository(resumedDb),
        actionLogRepository: SqliteActionLogRepository(resumedDb),
        settingsService: DefaultSettingsService(
          SqliteSettingsRepository(resumedDb),
        ),
        pathResolver: resolver,
      );
      final resumedResult = await service.completePostSchemaMigration(
        resumedDb,
        detection: interruptedDetection,
        onMigrateHolding: () async {
          final res = await safeTrash.migrateV1HoldingItems();
          return res.migratedCount;
        },
      );
      expect(resumedResult.resumedFromInterruption, isTrue);
      expect(resumedResult.wasAlreadyVerified, isFalse);
      expect(resumedResult.migratedHoldingItems, 1);
      expect(resumedResult.verificationPassed, isTrue);
      resumedDb.close();

      // 4. Subsequent restart is a verified no-op.
      final finalRun = await service.openAndMigrate();
      expect(finalRun.migration.wasAlreadyVerified, isTrue);
      expect(finalRun.migration.resumedFromInterruption, isFalse);
      finalRun.database.close();
    });
  });
}
