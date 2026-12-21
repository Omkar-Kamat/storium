import 'package:sqlite3/sqlite3.dart';

import '../app_database.dart';
import '../app_database_schema.dart';
import '../models/action_log_entry.dart';

/// Contract for persisting and querying file operation history.
abstract interface class ActionLogRepository {
  /// Inserts a new [entry] and returns it with its assigned database ID.
  Future<ActionLogEntry> insert(ActionLogEntry entry);

  /// Fetches an action log entry by [id], or `null` if not found.
  Future<ActionLogEntry?> getById(int id);

  /// Returns recent entries ordered newest-first, optionally filtered by [status].
  Future<List<ActionLogEntry>> getRecent({
    int limit = 50,
    ActionLogStatus? status,
  });

  /// Returns all entries recorded for [targetPath], ordered newest-first.
  Future<List<ActionLogEntry>> getByTargetPath(String targetPath);

  /// Marks the entry with [id] as undone at [undoneAt] (defaults to UTC now).
  Future<void> markUndone(int id, {DateTime? undoneAt});

  /// Updates the [status] (and optional [undoneAt]) of entry [id].
  Future<void> updateStatus(
    int id,
    ActionLogStatus status, {
    DateTime? undoneAt,
  });
}

/// SQLite-backed implementation of [ActionLogRepository].
class SqliteActionLogRepository implements ActionLogRepository {
  /// Creates a repository backed by [database].
  const SqliteActionLogRepository(this._database);

  final AppDatabase _database;

  @override
  Future<ActionLogEntry> insert(ActionLogEntry entry) async {
    final db = _database.raw;
    final statement = db.prepare(
      'INSERT INTO ${AppDatabaseSchema.actionLogTable} '
      '(action_type, target_path, destination_path, undo_data, status, '
      'created_at, undone_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?)',
    );
    try {
      statement.execute(<Object?>[
        entry.actionType,
        entry.targetPath,
        entry.destinationPath,
        entry.undoData,
        entry.status.storageValue,
        entry.createdAt.toUtc().millisecondsSinceEpoch,
        entry.undoneAt?.toUtc().millisecondsSinceEpoch,
      ]);
      return entry.copyWith(id: db.lastInsertRowId);
    } finally {
      statement.close();
    }
  }

  @override
  Future<ActionLogEntry?> getById(int id) async {
    final rows = _database.raw.select(
      'SELECT id, action_type, target_path, destination_path, undo_data, '
      'status, created_at, undone_at '
      'FROM ${AppDatabaseSchema.actionLogTable} WHERE id = ?',
      <Object?>[id],
    );
    if (rows.isEmpty) {
      return null;
    }
    return _mapRow(rows.first);
  }

  @override
  Future<List<ActionLogEntry>> getRecent({
    int limit = 50,
    ActionLogStatus? status,
  }) async {
    final ResultSet rows;
    if (status != null) {
      rows = _database.raw.select(
        'SELECT id, action_type, target_path, destination_path, undo_data, '
        'status, created_at, undone_at '
        'FROM ${AppDatabaseSchema.actionLogTable} '
        'WHERE status = ? '
        'ORDER BY created_at DESC, id DESC LIMIT ?',
        <Object?>[status.storageValue, limit],
      );
    } else {
      rows = _database.raw.select(
        'SELECT id, action_type, target_path, destination_path, undo_data, '
        'status, created_at, undone_at '
        'FROM ${AppDatabaseSchema.actionLogTable} '
        'ORDER BY created_at DESC, id DESC LIMIT ?',
        <Object?>[limit],
      );
    }
    return rows.map(_mapRow).toList(growable: false);
  }

  @override
  Future<List<ActionLogEntry>> getByTargetPath(String targetPath) async {
    final rows = _database.raw.select(
      'SELECT id, action_type, target_path, destination_path, undo_data, '
      'status, created_at, undone_at '
      'FROM ${AppDatabaseSchema.actionLogTable} '
      'WHERE target_path = ? '
      'ORDER BY created_at DESC, id DESC',
      <Object?>[targetPath],
    );
    return rows.map(_mapRow).toList(growable: false);
  }

  @override
  Future<void> markUndone(int id, {DateTime? undoneAt}) {
    return updateStatus(
      id,
      ActionLogStatus.undone,
      undoneAt: undoneAt ?? DateTime.now().toUtc(),
    );
  }

  @override
  Future<void> updateStatus(
    int id,
    ActionLogStatus status, {
    DateTime? undoneAt,
  }) async {
    final statement = _database.raw.prepare(
      'UPDATE ${AppDatabaseSchema.actionLogTable} '
      'SET status = ?, undone_at = ? WHERE id = ?',
    );
    try {
      statement.execute(<Object?>[
        status.storageValue,
        undoneAt?.toUtc().millisecondsSinceEpoch,
        id,
      ]);
    } finally {
      statement.close();
    }
  }

  ActionLogEntry _mapRow(Row row) {
    final undoneAtMs = row['undone_at'] as int?;
    return ActionLogEntry(
      id: row['id'] as int,
      actionType: row['action_type'] as String,
      targetPath: row['target_path'] as String,
      destinationPath: row['destination_path'] as String?,
      undoData: row['undo_data'] as String,
      status: ActionLogStatus.fromStorage(row['status'] as String),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        row['created_at'] as int,
        isUtc: true,
      ),
      undoneAt: undoneAtMs != null
          ? DateTime.fromMillisecondsSinceEpoch(undoneAtMs, isUtc: true)
          : null,
    );
  }
}
