import 'package:sqlite3/sqlite3.dart';

import '../app_database.dart';
import '../app_database_schema.dart';
import '../models/reviewed_marker_entry.dart';

/// Contract for persisting and querying reviewed file markers.
abstract interface class ReviewedMarkersRepository {
  /// Inserts or updates a reviewed marker for [marker.path].
  Future<void> upsert(ReviewedMarkerEntry marker);

  /// Fetches the reviewed marker for [path], or `null` if not reviewed.
  Future<ReviewedMarkerEntry?> getByPath(String path);

  /// Returns all reviewed markers ordered most recently reviewed first.
  Future<List<ReviewedMarkerEntry>> getAll();

  /// Removes the reviewed marker for [path].
  Future<void> remove(String path);
}

/// SQLite-backed implementation of [ReviewedMarkersRepository].
class SqliteReviewedMarkersRepository implements ReviewedMarkersRepository {
  /// Creates a repository backed by [database].
  const SqliteReviewedMarkersRepository(this._database);

  final AppDatabase _database;

  @override
  Future<void> upsert(ReviewedMarkerEntry marker) async {
    final statement = _database.raw.prepare(
      'INSERT INTO ${AppDatabaseSchema.reviewedMarkersTable} '
      '(path, marker_type, decision, reviewed_at) '
      'VALUES (?, ?, ?, ?) '
      'ON CONFLICT(path) DO UPDATE SET '
      'marker_type = excluded.marker_type, '
      'decision = excluded.decision, '
      'reviewed_at = excluded.reviewed_at',
    );
    try {
      statement.execute(<Object?>[
        marker.path,
        marker.markerType,
        marker.decision,
        marker.reviewedAt.toUtc().millisecondsSinceEpoch,
      ]);
    } finally {
      statement.close();
    }
  }

  @override
  Future<ReviewedMarkerEntry?> getByPath(String path) async {
    final rows = _database.raw.select(
      'SELECT path, marker_type, decision, reviewed_at '
      'FROM ${AppDatabaseSchema.reviewedMarkersTable} WHERE path = ?',
      <Object?>[path],
    );
    if (rows.isEmpty) {
      return null;
    }
    return _mapRow(rows.first);
  }

  @override
  Future<List<ReviewedMarkerEntry>> getAll() async {
    final rows = _database.raw.select(
      'SELECT path, marker_type, decision, reviewed_at '
      'FROM ${AppDatabaseSchema.reviewedMarkersTable} '
      'ORDER BY reviewed_at DESC',
    );
    return rows.map(_mapRow).toList(growable: false);
  }

  @override
  Future<void> remove(String path) async {
    final statement = _database.raw.prepare(
      'DELETE FROM ${AppDatabaseSchema.reviewedMarkersTable} WHERE path = ?',
    );
    try {
      statement.execute(<Object?>[path]);
    } finally {
      statement.close();
    }
  }

  ReviewedMarkerEntry _mapRow(Row row) {
    return ReviewedMarkerEntry(
      path: row['path'] as String,
      markerType: row['marker_type'] as String,
      decision: row['decision'] as String,
      reviewedAt: DateTime.fromMillisecondsSinceEpoch(
        row['reviewed_at'] as int,
        isUtc: true,
      ),
    );
  }
}
