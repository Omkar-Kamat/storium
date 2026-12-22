import 'package:sqlite3/sqlite3.dart';

import '../app_database.dart';
import '../app_database_schema.dart';
import '../models/protected_location_entry.dart';

/// Contract for persisting and querying protected locations.
abstract interface class ProtectedLocationsRepository {
  /// Inserts or updates a protected [location].
  Future<void> upsert(ProtectedLocationEntry location);

  /// Returns `true` if [path] is explicitly protected.
  Future<bool> isProtected(String path);

  /// Returns all protected locations ordered by label/path ascending.
  Future<List<ProtectedLocationEntry>> getAll();

  /// Removes a protected location by [path].
  Future<void> remove(String path);
}

/// SQLite-backed implementation of [ProtectedLocationsRepository].
class SqliteProtectedLocationsRepository
    implements ProtectedLocationsRepository {
  /// Creates a repository backed by [database].
  const SqliteProtectedLocationsRepository(this._database);

  final AppDatabase _database;

  @override
  Future<void> upsert(ProtectedLocationEntry location) async {
    final statement = _database.raw.prepare(
      'INSERT INTO ${AppDatabaseSchema.protectedLocationsTable} '
      '(path, label, reason, is_system_default, created_at) '
      'VALUES (?, ?, ?, ?, ?) '
      'ON CONFLICT(path) DO UPDATE SET '
      'label = excluded.label, '
      'reason = excluded.reason, '
      'is_system_default = excluded.is_system_default',
    );
    try {
      statement.execute(<Object?>[
        location.path,
        location.label,
        location.reason,
        location.isSystemDefault ? 1 : 0,
        location.createdAt.toUtc().millisecondsSinceEpoch,
      ]);
    } finally {
      statement.close();
    }
  }

  @override
  Future<bool> isProtected(String path) async {
    final rows = _database.raw.select(
      'SELECT 1 FROM ${AppDatabaseSchema.protectedLocationsTable} '
      'WHERE path = ? LIMIT 1',
      <Object?>[path],
    );
    return rows.isNotEmpty;
  }

  @override
  Future<List<ProtectedLocationEntry>> getAll() async {
    final rows = _database.raw.select(
      'SELECT path, label, reason, is_system_default, created_at '
      'FROM ${AppDatabaseSchema.protectedLocationsTable} '
      'ORDER BY is_system_default DESC, label ASC, path ASC',
    );
    return rows.map(_mapRow).toList(growable: false);
  }

  @override
  Future<void> remove(String path) async {
    final statement = _database.raw.prepare(
      'DELETE FROM ${AppDatabaseSchema.protectedLocationsTable} WHERE path = ?',
    );
    try {
      statement.execute(<Object?>[path]);
    } finally {
      statement.close();
    }
  }

  ProtectedLocationEntry _mapRow(Row row) {
    return ProtectedLocationEntry(
      path: row['path'] as String,
      label: row['label'] as String,
      reason: row['reason'] as String?,
      isSystemDefault: (row['is_system_default'] as int) == 1,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        row['created_at'] as int,
        isUtc: true,
      ),
    );
  }
}
