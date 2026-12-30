import 'package:sqlite3/sqlite3.dart';

import '../app_database.dart';
import '../app_database_schema.dart';
import '../models/storage_snapshot_record.dart';

/// Contract for persisting and querying compact V3 historical snapshots
/// (`storage_snapshots` and `storage_snapshot_files`).
abstract interface class StorageSnapshotsRepository {
  /// Inserts or updates [snapshot] and replaces its associated [files] inside
  /// a single transaction.
  Future<StorageSnapshotRecord> upsertSnapshot(
    StorageSnapshotRecord snapshot, {
    List<StorageSnapshotFileRecord> files = const <StorageSnapshotFileRecord>[],
  });

  /// Lists persisted snapshots ordered newest first, optionally filtered by
  /// [volumeKey].
  Future<List<StorageSnapshotRecord>> listSnapshots({
    String? volumeKey,
    int limit = 200,
  });

  /// Loads a single snapshot by [id], or `null` if not found.
  Future<StorageSnapshotRecord?> getSnapshotById(int id);

  /// Loads a single snapshot by [snapshotKey], or `null` if not found.
  Future<StorageSnapshotRecord?> getSnapshotByKey(String snapshotKey);

  /// Lists all file-level records captured for [snapshotId], ordered largest
  /// first.
  Future<List<StorageSnapshotFileRecord>> getFilesForSnapshot(int snapshotId);

  /// Lists distinct volumes that have at least one saved snapshot.
  Future<List<StorageSnapshotVolumeInfo>> listDistinctVolumes();

  /// Compacts detailed snapshots captured before [cutoffUtc] by deleting their
  /// `storage_snapshot_files` rows and marking `detail_level = 'aggregate'`.
  ///
  /// Returns the number of snapshots compacted.
  Future<int> compactSnapshotsOlderThan(DateTime cutoffUtc);

  /// Deletes snapshots captured before [cutoffUtc] (cascading their file
  /// rows).
  ///
  /// Returns the number of snapshots deleted.
  Future<int> pruneSnapshotsOlderThan(DateTime cutoffUtc);
}

/// SQLite-backed implementation of [StorageSnapshotsRepository].
class SqliteStorageSnapshotsRepository implements StorageSnapshotsRepository {
  /// Creates a repository backed by [database].
  const SqliteStorageSnapshotsRepository(this._database);

  final AppDatabase _database;

  @override
  Future<StorageSnapshotRecord> upsertSnapshot(
    StorageSnapshotRecord snapshot, {
    List<StorageSnapshotFileRecord> files = const <StorageSnapshotFileRecord>[],
  }) async {
    final db = _database.raw;
    db.execute('BEGIN TRANSACTION');
    try {
      final upsertStmt = db.prepare(
        'INSERT INTO ${AppDatabaseSchema.storageSnapshotsTable} '
        '(snapshot_key, volume_key, volume_label, root_path, snapshot_date, '
        'captured_at, total_bytes, allocated_bytes, file_count, dir_count, '
        'skipped_count, is_stale, detail_level, category_breakdown_json, '
        'folder_breakdown_json) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
        'ON CONFLICT(snapshot_key) DO UPDATE SET '
        'volume_key = excluded.volume_key, '
        'volume_label = excluded.volume_label, '
        'root_path = excluded.root_path, '
        'snapshot_date = excluded.snapshot_date, '
        'captured_at = excluded.captured_at, '
        'total_bytes = excluded.total_bytes, '
        'allocated_bytes = excluded.allocated_bytes, '
        'file_count = excluded.file_count, '
        'dir_count = excluded.dir_count, '
        'skipped_count = excluded.skipped_count, '
        'is_stale = excluded.is_stale, '
        'detail_level = excluded.detail_level, '
        'category_breakdown_json = excluded.category_breakdown_json, '
        'folder_breakdown_json = excluded.folder_breakdown_json',
      );
      try {
        upsertStmt.execute(<Object?>[
          snapshot.snapshotKey,
          snapshot.volumeKey,
          snapshot.volumeLabel,
          snapshot.rootPath,
          snapshot.snapshotDate,
          snapshot.capturedAt.toUtc().millisecondsSinceEpoch,
          snapshot.totalBytes,
          snapshot.allocatedBytes,
          snapshot.fileCount,
          snapshot.dirCount,
          snapshot.skippedCount,
          snapshot.isStale ? 1 : 0,
          snapshot.detailLevel.dbValue,
          snapshot.encodeCategoryBreakdownJson(),
          snapshot.encodeFolderBreakdownJson(),
        ]);
      } finally {
        upsertStmt.close();
      }

      final idRows = db.select(
        'SELECT id FROM ${AppDatabaseSchema.storageSnapshotsTable} '
        'WHERE snapshot_key = ?',
        <Object?>[snapshot.snapshotKey],
      );
      final snapshotId = idRows.first['id'] as int;

      db.execute(
        'DELETE FROM ${AppDatabaseSchema.storageSnapshotFilesTable} '
        'WHERE snapshot_id = ?',
        <Object?>[snapshotId],
      );

      if (snapshot.detailLevel == SnapshotDetailLevel.detailed &&
          files.isNotEmpty) {
        final insertFileStmt = db.prepare(
          'INSERT OR REPLACE INTO ${AppDatabaseSchema.storageSnapshotFilesTable} '
          '(snapshot_id, path, name, parent_path, category, size_bytes, modified_at) '
          'VALUES (?, ?, ?, ?, ?, ?, ?)',
        );
        try {
          for (final file in files) {
            insertFileStmt.execute(<Object?>[
              snapshotId,
              file.path,
              file.name,
              file.parentPath,
              file.category,
              file.sizeBytes,
              file.modifiedAt.toUtc().millisecondsSinceEpoch,
            ]);
          }
        } finally {
          insertFileStmt.close();
        }
      }

      db.execute('COMMIT');
      return snapshot.copyWith(id: snapshotId);
    } catch (_) {
      try {
        db.execute('ROLLBACK');
      } catch (_) {}
      rethrow;
    }
  }

  @override
  Future<List<StorageSnapshotRecord>> listSnapshots({
    String? volumeKey,
    int limit = 200,
  }) async {
    final rows = volumeKey == null
        ? _database.raw.select(
            'SELECT * FROM ${AppDatabaseSchema.storageSnapshotsTable} '
            'ORDER BY captured_at DESC, id DESC '
            'LIMIT ?',
            <Object?>[limit],
          )
        : _database.raw.select(
            'SELECT * FROM ${AppDatabaseSchema.storageSnapshotsTable} '
            'WHERE volume_key = ? '
            'ORDER BY captured_at DESC, id DESC '
            'LIMIT ?',
            <Object?>[volumeKey, limit],
          );
    return rows.map(_mapSnapshotRow).toList(growable: false);
  }

  @override
  Future<StorageSnapshotRecord?> getSnapshotById(int id) async {
    final rows = _database.raw.select(
      'SELECT * FROM ${AppDatabaseSchema.storageSnapshotsTable} WHERE id = ?',
      <Object?>[id],
    );
    if (rows.isEmpty) {
      return null;
    }
    return _mapSnapshotRow(rows.first);
  }

  @override
  Future<StorageSnapshotRecord?> getSnapshotByKey(String snapshotKey) async {
    final rows = _database.raw.select(
      'SELECT * FROM ${AppDatabaseSchema.storageSnapshotsTable} '
      'WHERE snapshot_key = ?',
      <Object?>[snapshotKey],
    );
    if (rows.isEmpty) {
      return null;
    }
    return _mapSnapshotRow(rows.first);
  }

  @override
  Future<List<StorageSnapshotFileRecord>> getFilesForSnapshot(
    int snapshotId,
  ) async {
    final rows = _database.raw.select(
      'SELECT * FROM ${AppDatabaseSchema.storageSnapshotFilesTable} '
      'WHERE snapshot_id = ? '
      'ORDER BY size_bytes DESC, path ASC',
      <Object?>[snapshotId],
    );
    return rows.map(_mapFileRow).toList(growable: false);
  }

  @override
  Future<List<StorageSnapshotVolumeInfo>> listDistinctVolumes() async {
    final rows = _database.raw.select(
      'SELECT volume_key, MAX(volume_label) AS volume_label, '
      'MAX(root_path) AS root_path, COUNT(*) AS snap_count '
      'FROM ${AppDatabaseSchema.storageSnapshotsTable} '
      'GROUP BY volume_key '
      'ORDER BY MAX(captured_at) DESC',
    );
    return rows
        .map(
          (row) => StorageSnapshotVolumeInfo(
            volumeKey: row['volume_key'] as String,
            volumeLabel: (row['volume_label'] as String?) ?? '',
            rootPath: (row['root_path'] as String?) ?? '',
            snapshotCount: (row['snap_count'] as int?) ?? 0,
          ),
        )
        .toList(growable: false);
  }

  @override
  Future<int> compactSnapshotsOlderThan(DateTime cutoffUtc) async {
    final cutoffMs = cutoffUtc.toUtc().millisecondsSinceEpoch;
    final db = _database.raw;
    db.execute('BEGIN TRANSACTION');
    try {
      final candidateRows = db.select(
        'SELECT id FROM ${AppDatabaseSchema.storageSnapshotsTable} '
        'WHERE detail_level = ? AND captured_at < ?',
        <Object?>[SnapshotDetailLevel.detailed.dbValue, cutoffMs],
      );
      if (candidateRows.isEmpty) {
        db.execute('COMMIT');
        return 0;
      }

      db.execute(
        'DELETE FROM ${AppDatabaseSchema.storageSnapshotFilesTable} '
        'WHERE snapshot_id IN ('
        'SELECT id FROM ${AppDatabaseSchema.storageSnapshotsTable} '
        'WHERE detail_level = ? AND captured_at < ?'
        ')',
        <Object?>[SnapshotDetailLevel.detailed.dbValue, cutoffMs],
      );
      db.execute(
        'UPDATE ${AppDatabaseSchema.storageSnapshotsTable} '
        'SET detail_level = ? '
        'WHERE detail_level = ? AND captured_at < ?',
        <Object?>[
          SnapshotDetailLevel.aggregate.dbValue,
          SnapshotDetailLevel.detailed.dbValue,
          cutoffMs,
        ],
      );
      db.execute('COMMIT');
      return candidateRows.length;
    } catch (_) {
      try {
        db.execute('ROLLBACK');
      } catch (_) {}
      rethrow;
    }
  }

  @override
  Future<int> pruneSnapshotsOlderThan(DateTime cutoffUtc) async {
    final cutoffMs = cutoffUtc.toUtc().millisecondsSinceEpoch;
    final db = _database.raw;
    final countRows = db.select(
      'SELECT COUNT(*) AS cnt FROM ${AppDatabaseSchema.storageSnapshotsTable} '
      'WHERE captured_at < ?',
      <Object?>[cutoffMs],
    );
    final count = (countRows.first['cnt'] as int?) ?? 0;
    if (count == 0) {
      return 0;
    }
    db.execute(
      'DELETE FROM ${AppDatabaseSchema.storageSnapshotsTable} '
      'WHERE captured_at < ?',
      <Object?>[cutoffMs],
    );
    return count;
  }

  StorageSnapshotRecord _mapSnapshotRow(Row row) {
    return StorageSnapshotRecord(
      id: row['id'] as int,
      snapshotKey: row['snapshot_key'] as String,
      volumeKey: row['volume_key'] as String,
      volumeLabel: (row['volume_label'] as String?) ?? '',
      rootPath: row['root_path'] as String,
      snapshotDate: row['snapshot_date'] as String,
      capturedAt: DateTime.fromMillisecondsSinceEpoch(
        row['captured_at'] as int,
        isUtc: true,
      ),
      totalBytes: row['total_bytes'] as int,
      allocatedBytes: row['allocated_bytes'] as int,
      fileCount: row['file_count'] as int,
      dirCount: row['dir_count'] as int,
      skippedCount: row['skipped_count'] as int,
      isStale: (row['is_stale'] as int) == 1,
      detailLevel: SnapshotDetailLevel.fromDbValue(
        row['detail_level'] as String,
      ),
      categoryBreakdown: StorageSnapshotRecord.decodeCategoryBreakdownJson(
        row['category_breakdown_json'] as String?,
      ),
      folderSummaries: StorageSnapshotRecord.decodeFolderBreakdownJson(
        row['folder_breakdown_json'] as String?,
      ),
    );
  }

  StorageSnapshotFileRecord _mapFileRow(Row row) {
    return StorageSnapshotFileRecord(
      id: row['id'] as int,
      snapshotId: row['snapshot_id'] as int,
      path: row['path'] as String,
      name: row['name'] as String,
      parentPath: row['parent_path'] as String,
      category: row['category'] as String,
      sizeBytes: row['size_bytes'] as int,
      modifiedAt: DateTime.fromMillisecondsSinceEpoch(
        row['modified_at'] as int,
        isUtc: true,
      ),
    );
  }
}
