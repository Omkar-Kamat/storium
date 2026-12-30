import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import 'app_data_path_resolver.dart';
import 'app_database_schema.dart';
import 'database_backup_manager.dart';
import 'database_migration_exception.dart';

/// Optional hook invoked during schema migration before committing, used in tests.
typedef MigrationHook =
    void Function(Database db, int fromVersion, int toVersion);

/// Manages the local SQLite database connection and schema initialization.
class AppDatabase {
  AppDatabase._(this._database);

  /// Opens the persistent database in the user's standard app data directory.
  factory AppDatabase.open({
    AppDataPathResolver? pathResolver,
    DatabaseBackupManager backupManager = const DatabaseBackupManager(),
    MigrationHook? onBeforeFinalizeMigration,
  }) {
    final resolver = pathResolver ?? const AppDataPathResolver();
    final dbPath = resolver.resolveDatabasePath();
    return AppDatabase.openAtPath(
      dbPath,
      backupManager: backupManager,
      onBeforeFinalizeMigration: onBeforeFinalizeMigration,
    );
  }

  /// Opens a persistent SQLite database at [path] and initializes the schema.
  ///
  /// When upgrading an existing database from an older schema version, creates
  /// a pre-migration backup via [backupManager] before applying versioned
  /// migrations inside a transaction.
  factory AppDatabase.openAtPath(
    String path, {
    DatabaseBackupManager backupManager = const DatabaseBackupManager(),
    MigrationHook? onBeforeFinalizeMigration,
  }) {
    final db = sqlite3.open(path);
    try {
      db.execute('PRAGMA journal_mode = WAL');
      db.execute('PRAGMA synchronous = NORMAL');
      db.execute('PRAGMA wal_autocheckpoint = 4000');
      db.execute('PRAGMA cache_size = -16384');
      db.execute('PRAGMA temp_store = MEMORY');
      db.execute('PRAGMA busy_timeout = 5000');
      _configureAndMigrate(
        db,
        dbPath: path,
        backupManager: backupManager,
        onBeforeFinalizeMigration: onBeforeFinalizeMigration,
      );
      return AppDatabase._(db);
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  /// Opens an isolated in-memory SQLite database for unit testing.
  factory AppDatabase.openInMemory({
    MigrationHook? onBeforeFinalizeMigration,
  }) {
    final db = sqlite3.openInMemory();
    try {
      _configureAndMigrate(
        db,
        onBeforeFinalizeMigration: onBeforeFinalizeMigration,
      );
      return AppDatabase._(db);
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  final Database _database;

  /// Underlying SQLite database handle for repository implementations.
  Database get raw => _database;

  static void _configureAndMigrate(
    Database db, {
    String? dbPath,
    DatabaseBackupManager backupManager = const DatabaseBackupManager(),
    MigrationHook? onBeforeFinalizeMigration,
  }) {
    db.execute('PRAGMA foreign_keys = ON');
    final versionRows = db.select('PRAGMA user_version');
    final currentVersion = versionRows.first.values.first! as int;

    if (currentVersion >= AppDatabaseSchema.currentVersion) {
      return;
    }

    String? backupPath;
    if (dbPath != null && currentVersion > 0 && File(dbPath).existsSync()) {
      backupPath = backupManager.createPreMigrationBackup(
        dbPath,
        fromVersion: currentVersion,
        database: db,
      );
    }

    db.execute('BEGIN TRANSACTION');
    try {
      _applyVersionedMigrations(
        db,
        fromVersion: currentVersion,
        toVersion: AppDatabaseSchema.currentVersion,
      );
      onBeforeFinalizeMigration?.call(
        db,
        currentVersion,
        AppDatabaseSchema.currentVersion,
      );
      db.execute('PRAGMA user_version = ${AppDatabaseSchema.currentVersion}');
      db.execute('COMMIT');
    } catch (error) {
      try {
        db.execute('ROLLBACK');
      } catch (_) {
        // Ignore rollback failure if SQLite already rolled back the transaction.
      }
      throw DatabaseMigrationException(
        message:
            'Failed to upgrade the local database from version '
            '$currentVersion to ${AppDatabaseSchema.currentVersion}.',
        fromVersion: currentVersion,
        toVersion: AppDatabaseSchema.currentVersion,
        databasePath: dbPath,
        backupPath: backupPath,
        cause: error,
      );
    }
  }

  static void _applyVersionedMigrations(
    Database db, {
    required int fromVersion,
    required int toVersion,
  }) {
    if (fromVersion < 1 && toVersion >= 1) {
      for (final statement in AppDatabaseSchema.createV1Statements) {
        db.execute(statement);
      }
    }
    if (fromVersion < 2 && toVersion >= 2) {
      for (final statement in AppDatabaseSchema.createV2Statements) {
        db.execute(statement);
      }
    }
    if (fromVersion < 3 && toVersion >= 3) {
      for (final statement in AppDatabaseSchema.createV3Statements) {
        db.execute(statement);
      }
    }
    if (fromVersion < 4 && toVersion >= 4) {
      for (final statement in AppDatabaseSchema.createV4Statements) {
        db.execute(statement);
      }
    }
    if (fromVersion < 5 && toVersion >= 5) {
      for (final statement in AppDatabaseSchema.createV5Statements) {
        db.execute(statement);
      }
    }
    if (fromVersion < 6 && toVersion >= 6) {
      for (final statement in AppDatabaseSchema.createV6Statements) {
        db.execute(statement);
      }
    }
    if (fromVersion < 7 && toVersion >= 7) {
      for (final statement in AppDatabaseSchema.createV7Statements) {
        db.execute(statement);
      }
    }
    if (fromVersion < 8 && toVersion >= 8) {
      for (final statement in AppDatabaseSchema.createV8Statements) {
        db.execute(statement);
      }
    }
  }

  /// Returns the current `PRAGMA user_version` of this database.
  int get schemaVersion {
    final rows = _database.select('PRAGMA user_version');
    return rows.first.values.first! as int;
  }

  /// Closes the underlying SQLite connection.
  void close() {
    _database.close();
  }
}
