import 'package:sqlite3/sqlite3.dart';

import '../app_database.dart';
import '../app_database_schema.dart';
import '../models/unified_index_models.dart';

/// Repository interface for persistent volume profiles and online/offline
/// state (IDX-02, IDX-10).
abstract interface class IndexVolumeRepository {
  /// Inserts or updates a [volume] keyed by [IndexVolume.volumeKey] and
  /// returns the persisted record with its assigned `id`.
  Future<IndexVolume> upsertVolume(IndexVolume volume);

  /// Fetches a volume by its surrogate [id], or `null` if not found.
  Future<IndexVolume?> getById(int id);

  /// Fetches a volume by its stable [volumeKey], or `null` if not found.
  Future<IndexVolume?> getByKey(String volumeKey);

  /// Fetches the most recently seen volume for [mountPath], or `null`.
  Future<IndexVolume?> getByMountPath(String mountPath);

  /// Lists all tracked volumes, optionally filtered by [onlineOnly].
  Future<List<IndexVolume>> listAll({bool? onlineOnly});

  /// Marks [volumeId] online or offline without deleting its indexed entries
  /// (IDX-10).
  Future<void> setOnlineState(
    int volumeId, {
    required bool isOnline,
    int? deviceId,
    String? mountPath,
    int? seenAt,
  });

  /// Explicitly deletes a volume record (and cascades to its entries).
  ///
  /// Must only be invoked on explicit user request, never automatically on
  /// drive disconnection.
  Future<void> deleteVolume(int volumeId);
}

/// SQLite-backed implementation of [IndexVolumeRepository].
class SqliteIndexVolumeRepository implements IndexVolumeRepository {
  /// Creates a repository backed by [database].
  const SqliteIndexVolumeRepository(this._database);

  final AppDatabase _database;

  static const String _selectColumns =
      'id, volume_key, device_id, mount_path, label, filesystem_type, '
      'is_removable, is_online, total_bytes, available_bytes, '
      'supports_hard_links, supports_allocated_size, last_seen_at, '
      'last_scanned_at, created_at, updated_at';

  @override
  Future<IndexVolume> upsertVolume(IndexVolume volume) async {
    final db = _database.raw;
    final statement = db.prepare(
      'INSERT INTO ${AppDatabaseSchema.indexVolumesTable} '
      '(volume_key, device_id, mount_path, label, filesystem_type, '
      'is_removable, is_online, total_bytes, available_bytes, '
      'supports_hard_links, supports_allocated_size, last_seen_at, '
      'last_scanned_at, created_at, updated_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(volume_key) DO UPDATE SET '
      'device_id = excluded.device_id, '
      'mount_path = excluded.mount_path, '
      'label = excluded.label, '
      'filesystem_type = excluded.filesystem_type, '
      'is_removable = excluded.is_removable, '
      'is_online = excluded.is_online, '
      'total_bytes = excluded.total_bytes, '
      'available_bytes = excluded.available_bytes, '
      'supports_hard_links = excluded.supports_hard_links, '
      'supports_allocated_size = excluded.supports_allocated_size, '
      'last_seen_at = excluded.last_seen_at, '
      'last_scanned_at = COALESCE(excluded.last_scanned_at, '
      '${AppDatabaseSchema.indexVolumesTable}.last_scanned_at), '
      'updated_at = excluded.updated_at',
    );
    try {
      statement.execute(<Object?>[
        volume.volumeKey,
        volume.deviceId,
        volume.mountPath,
        volume.label,
        volume.filesystemType,
        volume.isRemovable ? 1 : 0,
        volume.isOnline ? 1 : 0,
        volume.totalBytes,
        volume.availableBytes,
        volume.supportsHardLinks ? 1 : 0,
        volume.supportsAllocatedSize ? 1 : 0,
        volume.lastSeenAt,
        volume.lastScannedAt,
        volume.createdAt,
        volume.updatedAt,
      ]);
    } finally {
      statement.close();
    }
    return (await getByKey(volume.volumeKey))!;
  }

  @override
  Future<IndexVolume?> getById(int id) async {
    final rows = _database.raw.select(
      'SELECT $_selectColumns FROM ${AppDatabaseSchema.indexVolumesTable} '
      'WHERE id = ?',
      <Object?>[id],
    );
    if (rows.isEmpty) {
      return null;
    }
    return _mapRow(rows.first);
  }

  @override
  Future<IndexVolume?> getByKey(String volumeKey) async {
    final rows = _database.raw.select(
      'SELECT $_selectColumns FROM ${AppDatabaseSchema.indexVolumesTable} '
      'WHERE volume_key = ?',
      <Object?>[volumeKey],
    );
    if (rows.isEmpty) {
      return null;
    }
    return _mapRow(rows.first);
  }

  @override
  Future<IndexVolume?> getByMountPath(String mountPath) async {
    final rows = _database.raw.select(
      'SELECT $_selectColumns FROM ${AppDatabaseSchema.indexVolumesTable} '
      'WHERE mount_path = ? ORDER BY is_online DESC, last_seen_at DESC LIMIT 1',
      <Object?>[mountPath],
    );
    if (rows.isEmpty) {
      return null;
    }
    return _mapRow(rows.first);
  }

  @override
  Future<List<IndexVolume>> listAll({bool? onlineOnly}) async {
    final where = onlineOnly == null
        ? ''
        : 'WHERE is_online = ${onlineOnly ? 1 : 0} ';
    final rows = _database.raw.select(
      'SELECT $_selectColumns FROM ${AppDatabaseSchema.indexVolumesTable} '
      '${where}ORDER BY is_online DESC, mount_path ASC',
    );
    return rows.map(_mapRow).toList(growable: false);
  }

  @override
  Future<void> setOnlineState(
    int volumeId, {
    required bool isOnline,
    int? deviceId,
    String? mountPath,
    int? seenAt,
  }) async {
    final now = seenAt ?? DateTime.now().millisecondsSinceEpoch;
    if (isOnline) {
      _database.raw.execute(
        'UPDATE ${AppDatabaseSchema.indexVolumesTable} '
        'SET is_online = 1, '
        'device_id = COALESCE(?, device_id), '
        'mount_path = COALESCE(?, mount_path), '
        'last_seen_at = ?, '
        'updated_at = ? '
        'WHERE id = ?',
        <Object?>[deviceId, mountPath, now, now, volumeId],
      );
    } else {
      _database.raw.execute(
        'UPDATE ${AppDatabaseSchema.indexVolumesTable} '
        'SET is_online = 0, device_id = NULL, updated_at = ? '
        'WHERE id = ?',
        <Object?>[now, volumeId],
      );
    }
  }

  @override
  Future<void> deleteVolume(int volumeId) async {
    _database.raw.execute(
      'DELETE FROM ${AppDatabaseSchema.indexVolumesTable} WHERE id = ?',
      <Object?>[volumeId],
    );
  }

  IndexVolume _mapRow(Row row) {
    return IndexVolume(
      id: row.columnAt(0)! as int,
      volumeKey: row.columnAt(1)! as String,
      deviceId: row.columnAt(2) as int?,
      mountPath: row.columnAt(3)! as String,
      label: row.columnAt(4)! as String,
      filesystemType: row.columnAt(5)! as String,
      isRemovable: (row.columnAt(6)! as int) != 0,
      isOnline: (row.columnAt(7)! as int) != 0,
      totalBytes: row.columnAt(8) as int?,
      availableBytes: row.columnAt(9) as int?,
      supportsHardLinks: (row.columnAt(10)! as int) != 0,
      supportsAllocatedSize: (row.columnAt(11)! as int) != 0,
      lastSeenAt: row.columnAt(12)! as int,
      lastScannedAt: row.columnAt(13) as int?,
      createdAt: row.columnAt(14)! as int,
      updatedAt: row.columnAt(15)! as int,
    );
  }
}
