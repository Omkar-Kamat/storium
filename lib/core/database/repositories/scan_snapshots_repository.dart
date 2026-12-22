import 'package:sqlite3/sqlite3.dart';

import '../app_database.dart';
import '../app_database_schema.dart';
import '../models/scan_snapshot_entry.dart';

/// Contract for persisting lightweight daily folder scan snapshots.
abstract interface class ScanSnapshotsRepository {
  /// Inserts or updates a daily folder [snapshot].
  Future<ScanSnapshotEntry> upsert(ScanSnapshotEntry snapshot);

  /// Returns snapshots for [folderPath] ordered newest first.
  Future<List<ScanSnapshotEntry>> getForFolder(
    String folderPath, {
    int limit = 30,
  });

  /// Returns all snapshots recorded on [snapshotDate] (`YYYY-MM-DD`).
  Future<List<ScanSnapshotEntry>> getByDate(String snapshotDate);

  /// Returns distinct recorded snapshot dates (`YYYY-MM-DD`), newest first.
  Future<List<String>> getDistinctDates({int limit = 120});

  /// Returns all snapshots between [startDate] and [endDate] inclusive
  /// (`YYYY-MM-DD`), ordered by date ascending then size descending.
  Future<List<ScanSnapshotEntry>> getInDateRange(
    String startDate,
    String endDate,
  );
}

/// SQLite-backed implementation of [ScanSnapshotsRepository].
class SqliteScanSnapshotsRepository implements ScanSnapshotsRepository {
  /// Creates a repository backed by [database].
  const SqliteScanSnapshotsRepository(this._database);

  final AppDatabase _database;

  @override
  Future<ScanSnapshotEntry> upsert(ScanSnapshotEntry snapshot) async {
    final db = _database.raw;
    final statement = db.prepare(
      'INSERT INTO ${AppDatabaseSchema.scanSnapshotsTable} '
      '(folder_path, snapshot_date, total_bytes, file_count, '
      'category_breakdown_json, created_at) '
      'VALUES (?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(folder_path, snapshot_date) DO UPDATE SET '
      'total_bytes = excluded.total_bytes, '
      'file_count = excluded.file_count, '
      'category_breakdown_json = excluded.category_breakdown_json, '
      'created_at = excluded.created_at',
    );
    try {
      statement.execute(<Object?>[
        snapshot.folderPath,
        snapshot.snapshotDate,
        snapshot.totalBytes,
        snapshot.fileCount,
        snapshot.categoryBreakdownJson,
        snapshot.createdAt.toUtc().millisecondsSinceEpoch,
      ]);
      final rows = db.select(
        'SELECT id FROM ${AppDatabaseSchema.scanSnapshotsTable} '
        'WHERE folder_path = ? AND snapshot_date = ?',
        <Object?>[snapshot.folderPath, snapshot.snapshotDate],
      );
      return snapshot.copyWith(id: rows.first['id'] as int);
    } finally {
      statement.close();
    }
  }

  @override
  Future<List<ScanSnapshotEntry>> getForFolder(
    String folderPath, {
    int limit = 30,
  }) async {
    final rows = _database.raw.select(
      'SELECT id, folder_path, snapshot_date, total_bytes, file_count, '
      'category_breakdown_json, created_at '
      'FROM ${AppDatabaseSchema.scanSnapshotsTable} '
      'WHERE folder_path = ? '
      'ORDER BY snapshot_date DESC '
      'LIMIT ?',
      <Object?>[folderPath, limit],
    );
    return rows.map(_mapRow).toList(growable: false);
  }

  @override
  Future<List<ScanSnapshotEntry>> getByDate(String snapshotDate) async {
    final rows = _database.raw.select(
      'SELECT id, folder_path, snapshot_date, total_bytes, file_count, '
      'category_breakdown_json, created_at '
      'FROM ${AppDatabaseSchema.scanSnapshotsTable} '
      'WHERE snapshot_date = ? '
      'ORDER BY total_bytes DESC',
      <Object?>[snapshotDate],
    );
    return rows.map(_mapRow).toList(growable: false);
  }

  @override
  Future<List<String>> getDistinctDates({int limit = 120}) async {
    final rows = _database.raw.select(
      'SELECT DISTINCT snapshot_date '
      'FROM ${AppDatabaseSchema.scanSnapshotsTable} '
      'ORDER BY snapshot_date DESC '
      'LIMIT ?',
      <Object?>[limit],
    );
    return rows
        .map((row) => row['snapshot_date'] as String)
        .toList(growable: false);
  }

  @override
  Future<List<ScanSnapshotEntry>> getInDateRange(
    String startDate,
    String endDate,
  ) async {
    final rows = _database.raw.select(
      'SELECT id, folder_path, snapshot_date, total_bytes, file_count, '
      'category_breakdown_json, created_at '
      'FROM ${AppDatabaseSchema.scanSnapshotsTable} '
      'WHERE snapshot_date >= ? AND snapshot_date <= ? '
      'ORDER BY snapshot_date ASC, total_bytes DESC',
      <Object?>[startDate, endDate],
    );
    return rows.map(_mapRow).toList(growable: false);
  }

  ScanSnapshotEntry _mapRow(Row row) {
    return ScanSnapshotEntry(
      id: row['id'] as int,
      folderPath: row['folder_path'] as String,
      snapshotDate: row['snapshot_date'] as String,
      totalBytes: row['total_bytes'] as int,
      fileCount: row['file_count'] as int,
      categoryBreakdownJson: row['category_breakdown_json'] as String?,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        row['created_at'] as int,
        isUtc: true,
      ),
    );
  }
}
