import 'package:sqlite3/sqlite3.dart';

import '../app_database.dart';
import '../app_database_schema.dart';
import '../models/ignored_item_entry.dart';

/// Contract for persisting and querying ignored items.
abstract interface class IgnoredItemsRepository {
  /// Inserts or replaces an ignored [item] and returns it with its ID.
  Future<IgnoredItemEntry> upsert(IgnoredItemEntry item);

  /// Returns `true` if [path] (and optional [itemType]) is currently ignored.
  Future<bool> isIgnored(String path, {String? itemType});

  /// Returns all ignored items ordered by most recently ignored first.
  Future<List<IgnoredItemEntry>> getAll();

  /// Removes an ignored entry by [path] and [itemType].
  Future<void> remove(String path, {required String itemType});
}

/// SQLite-backed implementation of [IgnoredItemsRepository].
class SqliteIgnoredItemsRepository implements IgnoredItemsRepository {
  /// Creates a repository backed by [database].
  const SqliteIgnoredItemsRepository(this._database);

  final AppDatabase _database;

  @override
  Future<IgnoredItemEntry> upsert(IgnoredItemEntry item) async {
    final db = _database.raw;
    final statement = db.prepare(
      'INSERT INTO ${AppDatabaseSchema.ignoredItemsTable} '
      '(path, item_type, reason, ignored_at) '
      'VALUES (?, ?, ?, ?) '
      'ON CONFLICT(path, item_type) DO UPDATE SET '
      'reason = excluded.reason, '
      'ignored_at = excluded.ignored_at',
    );
    try {
      statement.execute(<Object?>[
        item.path,
        item.itemType,
        item.reason,
        item.ignoredAt.toUtc().millisecondsSinceEpoch,
      ]);
      final rows = db.select(
        'SELECT id FROM ${AppDatabaseSchema.ignoredItemsTable} '
        'WHERE path = ? AND item_type = ?',
        <Object?>[item.path, item.itemType],
      );
      return item.copyWith(id: rows.first['id'] as int);
    } finally {
      statement.close();
    }
  }

  @override
  Future<bool> isIgnored(String path, {String? itemType}) async {
    final rows = itemType == null
        ? _database.raw.select(
            'SELECT 1 FROM ${AppDatabaseSchema.ignoredItemsTable} '
            'WHERE path = ? LIMIT 1',
            <Object?>[path],
          )
        : _database.raw.select(
            'SELECT 1 FROM ${AppDatabaseSchema.ignoredItemsTable} '
            'WHERE path = ? AND item_type = ? LIMIT 1',
            <Object?>[path, itemType],
          );
    return rows.isNotEmpty;
  }

  @override
  Future<List<IgnoredItemEntry>> getAll() async {
    final rows = _database.raw.select(
      'SELECT id, path, item_type, reason, ignored_at '
      'FROM ${AppDatabaseSchema.ignoredItemsTable} '
      'ORDER BY ignored_at DESC, id DESC',
    );
    return rows.map(_mapRow).toList(growable: false);
  }

  @override
  Future<void> remove(String path, {required String itemType}) async {
    final statement = _database.raw.prepare(
      'DELETE FROM ${AppDatabaseSchema.ignoredItemsTable} '
      'WHERE path = ? AND item_type = ?',
    );
    try {
      statement.execute(<Object?>[path, itemType]);
    } finally {
      statement.close();
    }
  }

  IgnoredItemEntry _mapRow(Row row) {
    return IgnoredItemEntry(
      id: row['id'] as int,
      path: row['path'] as String,
      itemType: row['item_type'] as String,
      reason: row['reason'] as String?,
      ignoredAt: DateTime.fromMillisecondsSinceEpoch(
        row['ignored_at'] as int,
        isUtc: true,
      ),
    );
  }
}
