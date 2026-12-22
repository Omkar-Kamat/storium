import 'package:sqlite3/sqlite3.dart';

import '../app_database.dart';
import '../app_database_schema.dart';
import '../models/recommendation_entry.dart';

/// Contract for persisting and querying V2 recommendations.
abstract interface class RecommendationsRepository {
  /// Inserts a [recommendation] and returns it with its assigned ID.
  Future<RecommendationEntry> insert(RecommendationEntry recommendation);

  /// Returns active (and optionally snoozed/other) recommendations ordered by
  /// priority descending.
  Future<List<RecommendationEntry>> getByStatus(String status);

  /// Returns all recommendations ordered by priority descending.
  Future<List<RecommendationEntry>> getAll();

  /// Updates the status (and optional [snoozedUntil]) of recommendation [id].
  Future<void> updateStatus(
    int id, {
    required String status,
    DateTime? snoozedUntil,
    DateTime? updatedAt,
  });

  /// Deletes the recommendation with [id].
  Future<void> deleteById(int id);
}

/// SQLite-backed implementation of [RecommendationsRepository].
class SqliteRecommendationsRepository implements RecommendationsRepository {
  /// Creates a repository backed by [database].
  const SqliteRecommendationsRepository(this._database);

  final AppDatabase _database;

  @override
  Future<RecommendationEntry> insert(RecommendationEntry recommendation) async {
    final db = _database.raw;
    final statement = db.prepare(
      'INSERT INTO ${AppDatabaseSchema.recommendationsTable} '
      '(type, title, description, target_path, size_bytes, priority, status, '
      'snoozed_until, created_at, updated_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
    );
    try {
      statement.execute(<Object?>[
        recommendation.type,
        recommendation.title,
        recommendation.description,
        recommendation.targetPath,
        recommendation.sizeBytes,
        recommendation.priority,
        recommendation.status,
        recommendation.snoozedUntil?.toUtc().millisecondsSinceEpoch,
        recommendation.createdAt.toUtc().millisecondsSinceEpoch,
        recommendation.updatedAt.toUtc().millisecondsSinceEpoch,
      ]);
      return recommendation.copyWith(id: db.lastInsertRowId);
    } finally {
      statement.close();
    }
  }

  @override
  Future<List<RecommendationEntry>> getByStatus(String status) async {
    final rows = _database.raw.select(
      'SELECT id, type, title, description, target_path, size_bytes, '
      'priority, status, snoozed_until, created_at, updated_at '
      'FROM ${AppDatabaseSchema.recommendationsTable} '
      'WHERE status = ? '
      'ORDER BY priority DESC, id ASC',
      <Object?>[status],
    );
    return rows.map(_mapRow).toList(growable: false);
  }

  @override
  Future<List<RecommendationEntry>> getAll() async {
    final rows = _database.raw.select(
      'SELECT id, type, title, description, target_path, size_bytes, '
      'priority, status, snoozed_until, created_at, updated_at '
      'FROM ${AppDatabaseSchema.recommendationsTable} '
      'ORDER BY priority DESC, id ASC',
    );
    return rows.map(_mapRow).toList(growable: false);
  }

  @override
  Future<void> updateStatus(
    int id, {
    required String status,
    DateTime? snoozedUntil,
    DateTime? updatedAt,
  }) async {
    final nowMs = (updatedAt ?? DateTime.now().toUtc())
        .toUtc()
        .millisecondsSinceEpoch;
    final statement = _database.raw.prepare(
      'UPDATE ${AppDatabaseSchema.recommendationsTable} '
      'SET status = ?, snoozed_until = ?, updated_at = ? '
      'WHERE id = ?',
    );
    try {
      statement.execute(<Object?>[
        status,
        snoozedUntil?.toUtc().millisecondsSinceEpoch,
        nowMs,
        id,
      ]);
    } finally {
      statement.close();
    }
  }

  @override
  Future<void> deleteById(int id) async {
    final statement = _database.raw.prepare(
      'DELETE FROM ${AppDatabaseSchema.recommendationsTable} WHERE id = ?',
    );
    try {
      statement.execute(<Object?>[id]);
    } finally {
      statement.close();
    }
  }

  RecommendationEntry _mapRow(Row row) {
    final snoozedRaw = row['snoozed_until'] as int?;
    return RecommendationEntry(
      id: row['id'] as int,
      type: row['type'] as String,
      title: row['title'] as String,
      description: row['description'] as String,
      targetPath: row['target_path'] as String?,
      sizeBytes: row['size_bytes'] as int,
      priority: row['priority'] as int,
      status: row['status'] as String,
      snoozedUntil: snoozedRaw == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(snoozedRaw, isUtc: true),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        row['created_at'] as int,
        isUtc: true,
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        row['updated_at'] as int,
        isUtc: true,
      ),
    );
  }
}
