import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/database.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';

import '../../fixtures/migration_install_fixture.dart';

void main() {
  group('Seeded V1 and V2 installation fixtures', () {
    test('seeded V1 fixture migrates DB and legacy holding/ into XDG Trash '
        'idempotently', () async {
      final fixture = MigrationInstallFixtureBuilder.createV1Fixture();
      addTearDown(fixture.dispose);

      expect(File(fixture.dbPath).existsSync(), isTrue);
      expect(
        File('${fixture.holdingDir}/1_old_report.pdf').existsSync(),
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

      final db = AppDatabase.openAtPath(fixture.dbPath);
      addTearDown(db.close);

      expect(db.schemaVersion, AppDatabaseSchema.currentVersion);
      final backupPath = const DatabaseBackupManager().findLatestBackup(
        fixture.dbPath,
      );
      expect(backupPath, isNotNull);
      expect(backupPath, contains('.v1.'));

      final trashRepo = SqliteTrashIndexRepository(db);
      final actionRepo = SqliteActionLogRepository(db);
      final settingsService = DefaultSettingsService(
        SqliteSettingsRepository(db),
      );
      final safeTrash = DefaultSafeTrashService(
        trashIndexRepository: trashRepo,
        actionLogRepository: actionRepo,
        settingsService: settingsService,
        pathResolver: AppDataPathResolver(environment: fixture.environment),
      );

      final active = await safeTrash.listActive();
      expect(active, hasLength(1));
      expect(active.first.holdingPath, startsWith(fixture.trashFilesDir));
      expect(File(active.first.holdingPath).existsSync(), isTrue);

      // Re-running listActive() must be idempotent.
      final activeAgain = await safeTrash.listActive();
      expect(activeAgain, hasLength(1));
      expect(activeAgain.first.holdingPath, active.first.holdingPath);

      // Verify V1 rules and settings survived.
      final rules = await SqliteRulesRepository(db).getAll();
      expect(rules, hasLength(1));
      expect(rules.first.name, 'Invoices to Finance');
      expect(await safeTrash.getRetentionDays(), 45);
    });

    test('seeded V2 fixture preserves WAL DB records, XDG Trash, protected '
        'locations, favourites, and operation journal', () async {
      final fixture = MigrationInstallFixtureBuilder.createV2Fixture();
      addTearDown(fixture.dispose);

      expect(File(fixture.dbPath).existsSync(), isTrue);
      expect(
        File('${fixture.trashFilesDir}/draft_notes.txt').existsSync(),
        isTrue,
      );
      expect(
        File('${fixture.trashInfoDir}/draft_notes.txt.trashinfo').existsSync(),
        isTrue,
      );
      expect(
        File(
          '${fixture.systemdUserDir}/storage-keeper-auto-care.timer',
        ).existsSync(),
        isTrue,
      );

      final db = AppDatabase.openAtPath(fixture.dbPath);
      addTearDown(db.close);

      expect(db.schemaVersion, AppDatabaseSchema.currentVersion);

      final protected = await SqliteProtectedLocationsRepository(db).getAll();
      expect(
        protected.any((e) => e.path == '${fixture.homeDir}/Work/Clients'),
        isTrue,
      );

      final favourites = await SqliteFavouriteFoldersRepository(db).getAll();
      expect(favourites, hasLength(1));
      expect(favourites.first.label, 'Receipts');

      final journal = await SqliteSettingsRepository(
        db,
      ).getByKey('v2_long_operations_journal');
      expect(journal, isNotNull);
      expect(journal!.value, contains('batch_move'));

      final safeTrash = DefaultSafeTrashService(
        trashIndexRepository: SqliteTrashIndexRepository(db),
        actionLogRepository: SqliteActionLogRepository(db),
        settingsService: DefaultSettingsService(SqliteSettingsRepository(db)),
        pathResolver: AppDataPathResolver(environment: fixture.environment),
      );
      final active = await safeTrash.listActive();
      expect(active, hasLength(1));
      expect(
        active.first.originalPath,
        '${fixture.homeDir}/Downloads/draft_notes.txt',
      );
    });
  });
}
