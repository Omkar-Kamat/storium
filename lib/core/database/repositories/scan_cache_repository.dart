import 'package:sqlite3/sqlite3.dart';

import '../app_database.dart';
import '../app_database_schema.dart';
import '../models/scan_cache_entry.dart';

/// Contract for caching local file scan metadata and optional checksums.
abstract interface class ScanCacheRepository {
  /// Inserts or updates a single [entry].
  Future<void> upsert(ScanCacheEntry entry);

  /// Inserts or updates multiple [entries] in a single transaction.
  Future<void> upsertBatch(List<ScanCacheEntry> entries);

  /// Fetches the cached metadata for [path], or `null` if not cached.
  Future<ScanCacheEntry?> getByPath(String path);

  /// Returns all cached entries matching [category], ordered by path.
  Future<List<ScanCacheEntry>> getByCategory(String category);

  /// Returns all cached entries sharing the given [sha256] digest.
  Future<List<ScanCacheEntry>> getBySha256(String sha256);

  /// Returns all cached entries ordered by size descending, then path ascending.
  Future<List<ScanCacheEntry>> getAll();

  /// Removes the cached entry for [path].
  Future<void> deleteByPath(String path);

  /// Clears all entries from the scan cache.
  Future<void> clearAll();
}

/// SQLite-backed implementation of [ScanCacheRepository].
class SqliteScanCacheRepository implements ScanCacheRepository {
  /// Creates a repository backed by [database].
  const SqliteScanCacheRepository(this._database);

  final AppDatabase _database;

  static const String _upsertSql =
      'INSERT INTO ${AppDatabaseSchema.scanCacheTable} '
      '(path, size_bytes, modified_at, category, sha256, scanned_at) '
      'VALUES (?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(path) DO UPDATE SET '
      'size_bytes = excluded.size_bytes, '
      'modified_at = excluded.modified_at, '
      'category = excluded.category, '
      'sha256 = excluded.sha256, '
      'scanned_at = excluded.scanned_at';

  @override
  Future<void> upsert(ScanCacheEntry entry) async {
    final statement = _database.raw.prepare(_upsertSql);
    try {
      statement.execute(_entryArgs(entry));
    } finally {
      statement.close();
    }
  }

  @override
  Future<void> upsertBatch(List<ScanCacheEntry> entries) async {
    if (entries.isEmpty) {
      return;
    }
    final db = _database.raw;
    final statement = db.prepare(_upsertSql);
    db.execute('BEGIN TRANSACTION');
    try {
      for (final entry in entries) {
        statement.execute(_entryArgs(entry));
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    } finally {
      statement.close();
    }
  }

  @override
  Future<ScanCacheEntry?> getByPath(String path) async {
    final rows = _database.raw.select(
      'SELECT path, size_bytes, modified_at, category, sha256, scanned_at '
      'FROM ${AppDatabaseSchema.scanCacheTable} WHERE path = ?',
      <Object?>[path],
    );
    if (rows.isEmpty) {
      return null;
    }
    return _mapRow(rows.first);
  }

  @override
  Future<List<ScanCacheEntry>> getByCategory(String category) async {
    final rows = _database.raw.select(
      'SELECT path, size_bytes, modified_at, category, sha256, scanned_at '
      'FROM ${AppDatabaseSchema.scanCacheTable} '
      'WHERE category = ? ORDER BY path ASC',
      <Object?>[category],
    );
    return rows.map(_mapRow).toList(growable: false);
  }

  @override
  Future<List<ScanCacheEntry>> getBySha256(String sha256) async {
    final rows = _database.raw.select(
      'SELECT path, size_bytes, modified_at, category, sha256, scanned_at '
      'FROM ${AppDatabaseSchema.scanCacheTable} '
      'WHERE sha256 = ? ORDER BY path ASC',
      <Object?>[sha256],
    );
    return rows.map(_mapRow).toList(growable: false);
  }

  @override
  Future<List<ScanCacheEntry>> getAll() async {
    final rows = _database.raw.select(
      'SELECT path, size_bytes, modified_at, category, sha256, scanned_at '
      'FROM ${AppDatabaseSchema.scanCacheTable} '
      'ORDER BY size_bytes DESC, path ASC',
    );
    return rows.map(_mapRow).toList(growable: false);
  }

  @override
  Future<void> deleteByPath(String path) async {
    final statement = _database.raw.prepare(
      'DELETE FROM ${AppDatabaseSchema.scanCacheTable} WHERE path = ?',
    );
    try {
      statement.execute(<Object?>[path]);
    } finally {
      statement.close();
    }
  }

  @override
  Future<void> clearAll() async {
    _database.raw.execute('DELETE FROM ${AppDatabaseSchema.scanCacheTable}');
  }

  List<Object?> _entryArgs(ScanCacheEntry entry) {
    return <Object?>[
      entry.path,
      entry.sizeBytes,
      entry.modifiedAt.toUtc().millisecondsSinceEpoch,
      entry.category,
      entry.sha256,
      entry.scannedAt.toUtc().millisecondsSinceEpoch,
    ];
  }

  ScanCacheEntry _mapRow(Row row) {
    return ScanCacheEntry(
      path: row['path'] as String,
      sizeBytes: row['size_bytes'] as int,
      modifiedAt: DateTime.fromMillisecondsSinceEpoch(
        row['modified_at'] as int,
        isUtc: true,
      ),
      category: row['category'] as String,
      sha256: row['sha256'] as String?,
      scannedAt: DateTime.fromMillisecondsSinceEpoch(
        row['scanned_at'] as int,
        isUtc: true,
      ),
    );
  }
}
