import 'package:sqlite3/sqlite3.dart';

import '../app_database.dart';
import '../app_database_schema.dart';
import '../models/trash_index_entry.dart';

/// Contract for indexing staged/trashed files and tracking their expiry.
abstract interface class TrashIndexRepository {
  /// Inserts a new [entry] and returns it with its assigned database ID.
  Future<TrashIndexEntry> insert(TrashIndexEntry entry);

  /// Fetches a trash entry by [id], or `null` if not found.
  Future<TrashIndexEntry?> getById(int id);

  /// Fetches a trash entry by [holdingPath], or `null` if not found.
  Future<TrashIndexEntry?> getByHoldingPath(String holdingPath);

  /// Returns all entries that have not been restored yet, newest-first.
  Future<List<TrashIndexEntry>> getActive();

  /// Returns all active entries whose `expires_at` is at or before [asOf].
  Future<List<TrashIndexEntry>> getExpired(DateTime asOf);

  /// Marks the entry with [id] as restored at [restoredAt] (defaults to UTC now).
  Future<void> markRestored(int id, {DateTime? restoredAt});

  /// Updates the [holdingPath] for an existing entry [id] (e.g., during V1 migration).
  Future<void> updateHoldingPath(int id, String newHoldingPath);

  /// Returns the sum of `size_bytes` for all active (unrestored) entries.
  Future<int> getTotalActiveBytes();

  /// Deletes the index row with [id] after an explicit user-confirmed purge.
  Future<void> deleteById(int id);
}

/// SQLite-backed implementation of [TrashIndexRepository].
class SqliteTrashIndexRepository implements TrashIndexRepository {
  /// Creates a repository backed by [database].
  const SqliteTrashIndexRepository(this._database);

  final AppDatabase _database;

  @override
  Future<TrashIndexEntry> insert(TrashIndexEntry entry) async {
    final db = _database.raw;
    final statement = db.prepare(
      'INSERT INTO ${AppDatabaseSchema.trashIndexTable} '
      '(original_path, holding_path, size_bytes, deleted_at, expires_at, '
      'restored_at, action_log_id) '
      'VALUES (?, ?, ?, ?, ?, ?, ?)',
    );
    try {
      statement.execute(<Object?>[
        entry.originalPath,
        entry.holdingPath,
        entry.sizeBytes,
        entry.deletedAt.toUtc().millisecondsSinceEpoch,
        entry.expiresAt.toUtc().millisecondsSinceEpoch,
        entry.restoredAt?.toUtc().millisecondsSinceEpoch,
        entry.actionLogId,
      ]);
      return entry.copyWith(id: db.lastInsertRowId);
    } finally {
      statement.close();
    }
  }

  @override
  Future<TrashIndexEntry?> getById(int id) async {
    final rows = _database.raw.select(
      'SELECT id, original_path, holding_path, size_bytes, deleted_at, '
      'expires_at, restored_at, action_log_id '
      'FROM ${AppDatabaseSchema.trashIndexTable} WHERE id = ?',
      <Object?>[id],
    );
    if (rows.isEmpty) {
      return null;
    }
    return _mapRow(rows.first);
  }

  @override
  Future<TrashIndexEntry?> getByHoldingPath(String holdingPath) async {
    final rows = _database.raw.select(
      'SELECT id, original_path, holding_path, size_bytes, deleted_at, '
      'expires_at, restored_at, action_log_id '
      'FROM ${AppDatabaseSchema.trashIndexTable} WHERE holding_path = ?',
      <Object?>[holdingPath],
    );
    if (rows.isEmpty) {
      return null;
    }
    return _mapRow(rows.first);
  }

  @override
  Future<List<TrashIndexEntry>> getActive() async {
    final rows = _database.raw.select(
      'SELECT id, original_path, holding_path, size_bytes, deleted_at, '
      'expires_at, restored_at, action_log_id '
      'FROM ${AppDatabaseSchema.trashIndexTable} '
      'WHERE restored_at IS NULL '
      'ORDER BY deleted_at DESC, id DESC',
    );
    return rows.map(_mapRow).toList(growable: false);
  }

  @override
  Future<List<TrashIndexEntry>> getExpired(DateTime asOf) async {
    final rows = _database.raw.select(
      'SELECT id, original_path, holding_path, size_bytes, deleted_at, '
      'expires_at, restored_at, action_log_id '
      'FROM ${AppDatabaseSchema.trashIndexTable} '
      'WHERE restored_at IS NULL AND expires_at <= ? '
      'ORDER BY expires_at ASC, id ASC',
      <Object?>[asOf.toUtc().millisecondsSinceEpoch],
    );
    return rows.map(_mapRow).toList(growable: false);
  }

  @override
  Future<void> markRestored(int id, {DateTime? restoredAt}) async {
    final timestamp = (restoredAt ?? DateTime.now().toUtc())
        .toUtc()
        .millisecondsSinceEpoch;
    final statement = _database.raw.prepare(
      'UPDATE ${AppDatabaseSchema.trashIndexTable} '
      'SET restored_at = ? WHERE id = ?',
    );
    try {
      statement.execute(<Object?>[timestamp, id]);
    } finally {
      statement.close();
    }
  }

  @override
  Future<void> updateHoldingPath(int id, String newHoldingPath) async {
    final statement = _database.raw.prepare(
      'UPDATE ${AppDatabaseSchema.trashIndexTable} '
      'SET holding_path = ? WHERE id = ?',
    );
    try {
      statement.execute(<Object?>[newHoldingPath, id]);
    } finally {
      statement.close();
    }
  }

  @override
  Future<int> getTotalActiveBytes() async {
    final rows = _database.raw.select(
      'SELECT COALESCE(SUM(size_bytes), 0) AS total '
      'FROM ${AppDatabaseSchema.trashIndexTable} '
      'WHERE restored_at IS NULL',
    );
    if (rows.isEmpty) {
      return 0;
    }
    return (rows.first['total'] as int?) ?? 0;
  }

  @override
  Future<void> deleteById(int id) async {
    final statement = _database.raw.prepare(
      'DELETE FROM ${AppDatabaseSchema.trashIndexTable} WHERE id = ?',
    );
    try {
      statement.execute(<Object?>[id]);
    } finally {
      statement.close();
    }
  }

  TrashIndexEntry _mapRow(Row row) {
    final restoredAtMs = row['restored_at'] as int?;
    return TrashIndexEntry(
      id: row['id'] as int,
      originalPath: row['original_path'] as String,
      holdingPath: row['holding_path'] as String,
      sizeBytes: row['size_bytes'] as int,
      deletedAt: DateTime.fromMillisecondsSinceEpoch(
        row['deleted_at'] as int,
        isUtc: true,
      ),
      expiresAt: DateTime.fromMillisecondsSinceEpoch(
        row['expires_at'] as int,
        isUtc: true,
      ),
      restoredAt: restoredAtMs != null
          ? DateTime.fromMillisecondsSinceEpoch(restoredAtMs, isUtc: true)
          : null,
      actionLogId: row['action_log_id'] as int?,
    );
  }
}
