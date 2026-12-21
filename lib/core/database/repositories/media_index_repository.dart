import 'package:sqlite3/sqlite3.dart';

import '../app_database.dart';
import '../app_database_schema.dart';
import '../models/media_index_entry.dart';

/// Contract for persisting and querying indexed media library entries.
abstract interface class MediaIndexRepository {
  /// Inserts or updates a single [entry].
  Future<void> upsert(MediaIndexEntry entry);

  /// Inserts or updates multiple [entries] in a single transaction.
  Future<void> upsertBatch(List<MediaIndexEntry> entries);

  /// Fetches the indexed entry for [path], or `null` if not indexed.
  Future<MediaIndexEntry?> getByPath(String path);

  /// Returns all indexed entries ordered by `date_taken DESC, path ASC`.
  Future<List<MediaIndexEntry>> getAll({String? mediaType});

  /// Updates the cached [thumbnailPath] for [path].
  Future<void> updateThumbnailPath(String path, String? thumbnailPath);

  /// Updates the cached [previewClipPath] for [path].
  Future<void> updatePreviewClipPath(String path, String? previewClipPath);

  /// Removes entries whose paths are not in [retainedPaths].
  Future<void> deleteWherePathNotIn(Set<String> retainedPaths);

  /// Removes entries matching [paths].
  Future<void> deleteByPaths(List<String> paths);

  /// Clears all entries from the media index.
  Future<void> clearAll();
}

/// SQLite-backed implementation of [MediaIndexRepository].
class SqliteMediaIndexRepository implements MediaIndexRepository {
  /// Creates a repository backed by [database].
  const SqliteMediaIndexRepository(this._database);

  final AppDatabase _database;

  static const String _upsertSql =
      'INSERT INTO ${AppDatabaseSchema.mediaIndexTable} '
      '(path, name, folder, media_type, size_bytes, modified_at, date_taken, '
      'duration_ms, width, height, thumbnail_path, preview_clip_path, indexed_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(path) DO UPDATE SET '
      'name = excluded.name, '
      'folder = excluded.folder, '
      'media_type = excluded.media_type, '
      'size_bytes = excluded.size_bytes, '
      'modified_at = excluded.modified_at, '
      'date_taken = excluded.date_taken, '
      'duration_ms = excluded.duration_ms, '
      'width = excluded.width, '
      'height = excluded.height, '
      'thumbnail_path = COALESCE(excluded.thumbnail_path, ${AppDatabaseSchema.mediaIndexTable}.thumbnail_path), '
      'preview_clip_path = COALESCE(excluded.preview_clip_path, ${AppDatabaseSchema.mediaIndexTable}.preview_clip_path), '
      'indexed_at = excluded.indexed_at';

  @override
  Future<void> upsert(MediaIndexEntry entry) async {
    final statement = _database.raw.prepare(_upsertSql);
    try {
      statement.execute(_entryArgs(entry));
    } finally {
      statement.close();
    }
  }

  @override
  Future<void> upsertBatch(List<MediaIndexEntry> entries) async {
    if (entries.isEmpty) {
      return;
    }

    _database.raw.execute('BEGIN TRANSACTION');
    final statement = _database.raw.prepare(_upsertSql);
    try {
      for (final entry in entries) {
        statement.execute(_entryArgs(entry));
      }
      _database.raw.execute('COMMIT');
    } catch (_) {
      _database.raw.execute('ROLLBACK');
      rethrow;
    } finally {
      statement.close();
    }
  }

  @override
  Future<MediaIndexEntry?> getByPath(String path) async {
    final rows = _database.raw.select(
      'SELECT * FROM ${AppDatabaseSchema.mediaIndexTable} WHERE path = ?',
      <Object?>[path],
    );
    if (rows.isEmpty) {
      return null;
    }
    return _fromRow(rows.first);
  }

  @override
  Future<List<MediaIndexEntry>> getAll({String? mediaType}) async {
    final rows = mediaType == null
        ? _database.raw.select(
            'SELECT * FROM ${AppDatabaseSchema.mediaIndexTable} '
            'ORDER BY date_taken DESC, path ASC',
          )
        : _database.raw.select(
            'SELECT * FROM ${AppDatabaseSchema.mediaIndexTable} '
            'WHERE media_type = ? ORDER BY date_taken DESC, path ASC',
            <Object?>[mediaType],
          );
    return rows.map(_fromRow).toList(growable: false);
  }

  @override
  Future<void> updateThumbnailPath(String path, String? thumbnailPath) async {
    _database.raw.execute(
      'UPDATE ${AppDatabaseSchema.mediaIndexTable} '
      'SET thumbnail_path = ? WHERE path = ?',
      <Object?>[thumbnailPath, path],
    );
  }

  @override
  Future<void> updatePreviewClipPath(
    String path,
    String? previewClipPath,
  ) async {
    _database.raw.execute(
      'UPDATE ${AppDatabaseSchema.mediaIndexTable} '
      'SET preview_clip_path = ? WHERE path = ?',
      <Object?>[previewClipPath, path],
    );
  }

  @override
  Future<void> deleteWherePathNotIn(Set<String> retainedPaths) async {
    final existing = _database.raw.select(
      'SELECT path FROM ${AppDatabaseSchema.mediaIndexTable}',
    );
    final toDelete = <String>[];
    for (final row in existing) {
      final path = row['path']! as String;
      if (!retainedPaths.contains(path)) {
        toDelete.add(path);
      }
    }
    await deleteByPaths(toDelete);
  }

  @override
  Future<void> deleteByPaths(List<String> paths) async {
    if (paths.isEmpty) {
      return;
    }

    _database.raw.execute('BEGIN TRANSACTION');
    final statement = _database.raw.prepare(
      'DELETE FROM ${AppDatabaseSchema.mediaIndexTable} WHERE path = ?',
    );
    try {
      for (final path in paths) {
        statement.execute(<Object?>[path]);
      }
      _database.raw.execute('COMMIT');
    } catch (_) {
      _database.raw.execute('ROLLBACK');
      rethrow;
    } finally {
      statement.close();
    }
  }

  @override
  Future<void> clearAll() async {
    _database.raw.execute('DELETE FROM ${AppDatabaseSchema.mediaIndexTable}');
  }

  List<Object?> _entryArgs(MediaIndexEntry entry) {
    return <Object?>[
      entry.path,
      entry.name,
      entry.folder,
      entry.mediaType,
      entry.sizeBytes,
      entry.modifiedAt.toUtc().millisecondsSinceEpoch,
      entry.dateTaken.toUtc().millisecondsSinceEpoch,
      entry.durationMs,
      entry.width,
      entry.height,
      entry.thumbnailPath,
      entry.previewClipPath,
      entry.indexedAt.toUtc().millisecondsSinceEpoch,
    ];
  }

  MediaIndexEntry _fromRow(Row row) {
    return MediaIndexEntry(
      path: row['path']! as String,
      name: row['name']! as String,
      folder: row['folder']! as String,
      mediaType: row['media_type']! as String,
      sizeBytes: row['size_bytes']! as int,
      modifiedAt: DateTime.fromMillisecondsSinceEpoch(
        row['modified_at']! as int,
        isUtc: true,
      ),
      dateTaken: DateTime.fromMillisecondsSinceEpoch(
        row['date_taken']! as int,
        isUtc: true,
      ),
      durationMs: row['duration_ms'] as int?,
      width: row['width'] as int?,
      height: row['height'] as int?,
      thumbnailPath: row['thumbnail_path'] as String?,
      previewClipPath: row['preview_clip_path'] as String?,
      indexedAt: DateTime.fromMillisecondsSinceEpoch(
        row['indexed_at']! as int,
        isUtc: true,
      ),
    );
  }
}
