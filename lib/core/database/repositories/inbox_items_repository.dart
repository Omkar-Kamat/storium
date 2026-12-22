import 'package:sqlite3/sqlite3.dart';

import '../app_database.dart';
import '../app_database_schema.dart';
import '../models/inbox_item_entry.dart';

/// Contract for persisting and querying V2 File Inbox items.
abstract interface class InboxItemsRepository {
  /// Inserts or updates an inbox [item] keyed by [InboxItemEntry.path].
  Future<InboxItemEntry> upsert(InboxItemEntry item);

  /// Returns the inbox item at [path], or `null` if not found.
  Future<InboxItemEntry?> getByPath(String path);

  /// Returns inbox items filtered by [reviewStatus] (or all if `null`).
  Future<List<InboxItemEntry>> getItems({String? reviewStatus});

  /// Marks the inbox item at [path] as reviewed with [reviewStatus] and
  /// [reviewAction].
  Future<void> markReviewed(
    String path, {
    required String reviewStatus,
    required String reviewAction,
    DateTime? reviewedAt,
  });

  /// Resets the inbox item at [path] back to `'pending'`.
  Future<void> markPending(String path);

  /// Resets all `'kept'` inbox items back to `'pending'`. Returns the count
  /// of rows updated.
  Future<int> resetKeptToPending();

  /// Deletes the inbox item at [path].
  Future<void> deleteByPath(String path);
}

/// SQLite-backed implementation of [InboxItemsRepository].
class SqliteInboxItemsRepository implements InboxItemsRepository {
  /// Creates a repository backed by [database].
  const SqliteInboxItemsRepository(this._database);

  final AppDatabase _database;

  @override
  Future<InboxItemEntry> upsert(InboxItemEntry item) async {
    final db = _database.raw;
    final statement = db.prepare(
      'INSERT INTO ${AppDatabaseSchema.inboxItemsTable} '
      '(path, source, name, media_type, size_bytes, modified_at, detected_at, '
      'review_status, reviewed_at, review_action, suggested_destination) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(path) DO UPDATE SET '
      'source = excluded.source, '
      'name = excluded.name, '
      'media_type = excluded.media_type, '
      'size_bytes = excluded.size_bytes, '
      'modified_at = excluded.modified_at, '
      'suggested_destination = excluded.suggested_destination',
    );
    try {
      statement.execute(<Object?>[
        item.path,
        item.source,
        item.name,
        item.mediaType,
        item.sizeBytes,
        item.modifiedAt.toUtc().millisecondsSinceEpoch,
        item.detectedAt.toUtc().millisecondsSinceEpoch,
        item.reviewStatus,
        item.reviewedAt?.toUtc().millisecondsSinceEpoch,
        item.reviewAction,
        item.suggestedDestination,
      ]);
      final rows = db.select(
        'SELECT id FROM ${AppDatabaseSchema.inboxItemsTable} WHERE path = ?',
        <Object?>[item.path],
      );
      return item.copyWith(id: rows.first['id'] as int);
    } finally {
      statement.close();
    }
  }

  @override
  Future<InboxItemEntry?> getByPath(String path) async {
    final rows = _database.raw.select(
      'SELECT id, path, source, name, media_type, size_bytes, '
      'modified_at, detected_at, review_status, reviewed_at, '
      'review_action, suggested_destination '
      'FROM ${AppDatabaseSchema.inboxItemsTable} WHERE path = ?',
      <Object?>[path],
    );
    if (rows.isEmpty) {
      return null;
    }
    return _mapRow(rows.first);
  }

  @override
  Future<List<InboxItemEntry>> getItems({String? reviewStatus}) async {
    final rows = reviewStatus == null
        ? _database.raw.select(
            'SELECT id, path, source, name, media_type, size_bytes, '
            'modified_at, detected_at, review_status, reviewed_at, '
            'review_action, suggested_destination '
            'FROM ${AppDatabaseSchema.inboxItemsTable} '
            'ORDER BY detected_at DESC, id DESC',
          )
        : _database.raw.select(
            'SELECT id, path, source, name, media_type, size_bytes, '
            'modified_at, detected_at, review_status, reviewed_at, '
            'review_action, suggested_destination '
            'FROM ${AppDatabaseSchema.inboxItemsTable} '
            'WHERE review_status = ? '
            'ORDER BY detected_at DESC, id DESC',
            <Object?>[reviewStatus],
          );
    return rows.map(_mapRow).toList(growable: false);
  }

  @override
  Future<void> markReviewed(
    String path, {
    required String reviewStatus,
    required String reviewAction,
    DateTime? reviewedAt,
  }) async {
    final timestamp = (reviewedAt ?? DateTime.now().toUtc())
        .toUtc()
        .millisecondsSinceEpoch;
    final statement = _database.raw.prepare(
      'UPDATE ${AppDatabaseSchema.inboxItemsTable} '
      'SET review_status = ?, review_action = ?, reviewed_at = ? '
      'WHERE path = ?',
    );
    try {
      statement.execute(<Object?>[reviewStatus, reviewAction, timestamp, path]);
    } finally {
      statement.close();
    }
  }

  @override
  Future<void> markPending(String path) async {
    final statement = _database.raw.prepare(
      'UPDATE ${AppDatabaseSchema.inboxItemsTable} '
      "SET review_status = 'pending', review_action = NULL, reviewed_at = NULL "
      'WHERE path = ?',
    );
    try {
      statement.execute(<Object?>[path]);
    } finally {
      statement.close();
    }
  }

  @override
  Future<int> resetKeptToPending() async {
    final statement = _database.raw.prepare(
      'UPDATE ${AppDatabaseSchema.inboxItemsTable} '
      "SET review_status = 'pending', review_action = NULL, reviewed_at = NULL "
      "WHERE review_status = 'kept'",
    );
    try {
      statement.execute();
      return _database.raw.updatedRows;
    } finally {
      statement.close();
    }
  }

  @override
  Future<void> deleteByPath(String path) async {
    final statement = _database.raw.prepare(
      'DELETE FROM ${AppDatabaseSchema.inboxItemsTable} WHERE path = ?',
    );
    try {
      statement.execute(<Object?>[path]);
    } finally {
      statement.close();
    }
  }

  InboxItemEntry _mapRow(Row row) {
    final reviewedRaw = row['reviewed_at'] as int?;
    return InboxItemEntry(
      id: row['id'] as int,
      path: row['path'] as String,
      source: row['source'] as String,
      name: row['name'] as String,
      mediaType: row['media_type'] as String,
      sizeBytes: row['size_bytes'] as int,
      modifiedAt: DateTime.fromMillisecondsSinceEpoch(
        row['modified_at'] as int,
        isUtc: true,
      ),
      detectedAt: DateTime.fromMillisecondsSinceEpoch(
        row['detected_at'] as int,
        isUtc: true,
      ),
      reviewStatus: row['review_status'] as String,
      reviewedAt: reviewedRaw == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(reviewedRaw, isUtc: true),
      reviewAction: row['review_action'] as String?,
      suggestedDestination: row['suggested_destination'] as String?,
    );
  }
}
