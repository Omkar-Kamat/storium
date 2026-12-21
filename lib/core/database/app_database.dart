import 'package:sqlite3/sqlite3.dart';

import 'app_data_path_resolver.dart';
import 'app_database_schema.dart';

/// Manages the local SQLite database connection and schema initialization.
class AppDatabase {
  AppDatabase._(this._database);

  /// Opens the persistent database in the user's standard app data directory.
  factory AppDatabase.open({AppDataPathResolver? pathResolver}) {
    final resolver = pathResolver ?? const AppDataPathResolver();
    final dbPath = resolver.resolveDatabasePath();
    return AppDatabase.openAtPath(dbPath);
  }

  /// Opens a persistent SQLite database at [path] and initializes the schema.
  factory AppDatabase.openAtPath(String path) {
    final db = sqlite3.open(path);
    try {
      db.execute('PRAGMA journal_mode = WAL');
      _configureAndMigrate(db);
      return AppDatabase._(db);
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  /// Opens an isolated in-memory SQLite database for unit testing.
  factory AppDatabase.openInMemory() {
    final db = sqlite3.openInMemory();
    try {
      _configureAndMigrate(db);
      return AppDatabase._(db);
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  final Database _database;

  /// Underlying SQLite database handle for repository implementations.
  Database get raw => _database;

  static void _configureAndMigrate(Database db) {
    db.execute('PRAGMA foreign_keys = ON');
    final versionRows = db.select('PRAGMA user_version');
    final currentVersion = versionRows.first.values.first! as int;

    if (currentVersion < AppDatabaseSchema.currentVersion) {
      db.execute('BEGIN TRANSACTION');
      try {
        if (currentVersion == 0) {
          for (final statement in AppDatabaseSchema.createV1Statements) {
            db.execute(statement);
          }
        }
        if (currentVersion < 2) {
          for (final statement in AppDatabaseSchema.createV2Statements) {
            db.execute(statement);
          }
        }
        db.execute('PRAGMA user_version = ${AppDatabaseSchema.currentVersion}');
        db.execute('COMMIT');
      } catch (_) {
        db.execute('ROLLBACK');
        rethrow;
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
