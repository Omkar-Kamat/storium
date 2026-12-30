import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import '../../../features/external_drives/domain/external_drive_models.dart';
import '../app_database.dart';
import '../app_database_schema.dart';

/// Repository interface for persistent external-drive profiles, scan
/// preferences, and exclusions (`DRV-01`, `DRV-02`, `DRV-10`).
abstract interface class DriveProfileRepository {
  /// Inserts or updates a [profile] keyed by [DriveProfile.volumeKey].
  Future<DriveProfile> upsertProfile(DriveProfile profile);

  /// Fetches a profile by [volumeKey], or `null` if not found.
  Future<DriveProfile?> getByVolumeKey(String volumeKey);

  /// Fetches a profile by [volumeId], or `null` if not found.
  Future<DriveProfile?> getByVolumeId(int volumeId);

  /// Fetches profiles matching [fsUuid] (used for collision/mismatch checks).
  Future<List<DriveProfile>> findByFsUuid(String fsUuid);

  /// Lists all known drive profiles, enriched with online state and catalogue
  /// entry counts when available.
  Future<List<DriveProfile>> listAll();

  /// Updates only the [preferences] for [volumeKey].
  Future<DriveProfile?> updateScanPreferences(
    String volumeKey,
    DriveScanPreferences preferences,
  );

  /// Updates `last_reconciled_at` and `last_mount_path` for [volumeKey].
  Future<void> markReconciled(
    String volumeKey, {
    required int reconciledAt,
    String? mountPath,
  });

  /// Deletes the profile for [volumeKey].
  Future<void> deleteByVolumeKey(String volumeKey);
}

/// SQLite-backed implementation of [DriveProfileRepository].
class SqliteDriveProfileRepository implements DriveProfileRepository {
  /// Creates a repository backed by [database].
  const SqliteDriveProfileRepository(this._database);

  final AppDatabase _database;

  static const String _selectSql = '''
SELECT
  p.volume_key,
  p.volume_id,
  p.fs_uuid,
  p.part_uuid,
  p.hardware_serial,
  p.wwn,
  p.model,
  p.vendor,
  p.display_name,
  p.filesystem_type,
  p.total_bytes,
  p.auto_scan_on_connect,
  p.include_hidden,
  p.max_depth,
  p.excluded_paths_json,
  p.resource_profile,
  p.last_mount_path,
  p.last_reconciled_at,
  p.created_at,
  p.updated_at,
  COALESCE(v.is_online, 0) AS is_online,
  v.last_seen_at,
  v.last_scanned_at,
  COALESCE((SELECT COUNT(*) FROM ${AppDatabaseSchema.indexEntriesTable} e WHERE e.volume_id = p.volume_id), 0) AS entry_count,
  COALESCE((SELECT SUM(e.logical_size_bytes) FROM ${AppDatabaseSchema.indexEntriesTable} e WHERE e.volume_id = p.volume_id AND e.entry_kind = 'file'), 0) AS total_indexed_bytes
FROM ${AppDatabaseSchema.driveProfilesTable} p
LEFT JOIN ${AppDatabaseSchema.indexVolumesTable} v ON p.volume_id = v.id
''';

  @override
  Future<DriveProfile> upsertProfile(DriveProfile profile) async {
    final db = _database.raw;
    final stmt = db.prepare('''
INSERT INTO ${AppDatabaseSchema.driveProfilesTable} (
  volume_key, volume_id, fs_uuid, part_uuid, hardware_serial, wwn, model,
  vendor, display_name, filesystem_type, total_bytes, auto_scan_on_connect,
  include_hidden, max_depth, excluded_paths_json, resource_profile,
  last_mount_path, last_reconciled_at, created_at, updated_at
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(volume_key) DO UPDATE SET
  volume_id = COALESCE(excluded.volume_id, ${AppDatabaseSchema.driveProfilesTable}.volume_id),
  fs_uuid = COALESCE(excluded.fs_uuid, ${AppDatabaseSchema.driveProfilesTable}.fs_uuid),
  part_uuid = COALESCE(excluded.part_uuid, ${AppDatabaseSchema.driveProfilesTable}.part_uuid),
  hardware_serial = COALESCE(excluded.hardware_serial, ${AppDatabaseSchema.driveProfilesTable}.hardware_serial),
  wwn = COALESCE(excluded.wwn, ${AppDatabaseSchema.driveProfilesTable}.wwn),
  model = COALESCE(excluded.model, ${AppDatabaseSchema.driveProfilesTable}.model),
  vendor = COALESCE(excluded.vendor, ${AppDatabaseSchema.driveProfilesTable}.vendor),
  display_name = CASE
    WHEN excluded.display_name != '' THEN excluded.display_name
    ELSE ${AppDatabaseSchema.driveProfilesTable}.display_name
  END,
  filesystem_type = CASE
    WHEN excluded.filesystem_type != '' THEN excluded.filesystem_type
    ELSE ${AppDatabaseSchema.driveProfilesTable}.filesystem_type
  END,
  total_bytes = CASE
    WHEN excluded.total_bytes > 0 THEN excluded.total_bytes
    ELSE ${AppDatabaseSchema.driveProfilesTable}.total_bytes
  END,
  last_mount_path = COALESCE(excluded.last_mount_path, ${AppDatabaseSchema.driveProfilesTable}.last_mount_path),
  last_reconciled_at = COALESCE(excluded.last_reconciled_at, ${AppDatabaseSchema.driveProfilesTable}.last_reconciled_at),
  updated_at = excluded.updated_at
''');
    try {
      stmt.execute(<Object?>[
        profile.volumeKey,
        profile.volumeId,
        profile.fsUuid,
        profile.partUuid,
        profile.hardwareSerial,
        profile.wwn,
        profile.model,
        profile.vendor,
        profile.displayName,
        profile.filesystemType,
        profile.totalBytes,
        profile.scanPreferences.autoScanOnConnect ? 1 : 0,
        profile.scanPreferences.includeHidden ? 1 : 0,
        profile.scanPreferences.maxDepth,
        jsonEncode(profile.scanPreferences.excludedPaths),
        profile.scanPreferences.resourceProfile,
        profile.lastMountPath,
        profile.lastReconciledAt,
        profile.createdAt,
        profile.updatedAt,
      ]);
    } finally {
      stmt.close();
    }
    return (await getByVolumeKey(profile.volumeKey))!;
  }

  @override
  Future<DriveProfile?> getByVolumeKey(String volumeKey) async {
    final rows = _database.raw.select(
      '$_selectSql WHERE p.volume_key = ?',
      <Object?>[volumeKey],
    );
    if (rows.isEmpty) {
      return null;
    }
    return _mapRow(rows.first);
  }

  @override
  Future<DriveProfile?> getByVolumeId(int volumeId) async {
    final rows = _database.raw.select(
      '$_selectSql WHERE p.volume_id = ?',
      <Object?>[volumeId],
    );
    if (rows.isEmpty) {
      return null;
    }
    return _mapRow(rows.first);
  }

  @override
  Future<List<DriveProfile>> findByFsUuid(String fsUuid) async {
    final rows = _database.raw.select(
      '$_selectSql WHERE p.fs_uuid = ? ORDER BY p.updated_at DESC',
      <Object?>[fsUuid],
    );
    return rows.map(_mapRow).toList(growable: false);
  }

  @override
  Future<List<DriveProfile>> listAll() async {
    final rows = _database.raw.select(
      '$_selectSql ORDER BY is_online DESC, p.display_name COLLATE NOCASE ASC',
    );
    return rows.map(_mapRow).toList(growable: false);
  }

  @override
  Future<DriveProfile?> updateScanPreferences(
    String volumeKey,
    DriveScanPreferences preferences,
  ) async {
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    _database.raw.execute(
      'UPDATE ${AppDatabaseSchema.driveProfilesTable} '
      'SET auto_scan_on_connect = ?, include_hidden = ?, max_depth = ?, '
      'excluded_paths_json = ?, resource_profile = ?, updated_at = ? '
      'WHERE volume_key = ?',
      <Object?>[
        preferences.autoScanOnConnect ? 1 : 0,
        preferences.includeHidden ? 1 : 0,
        preferences.maxDepth,
        jsonEncode(preferences.excludedPaths),
        preferences.resourceProfile,
        nowMs,
        volumeKey,
      ],
    );
    return getByVolumeKey(volumeKey);
  }

  @override
  Future<void> markReconciled(
    String volumeKey, {
    required int reconciledAt,
    String? mountPath,
  }) async {
    _database.raw.execute(
      'UPDATE ${AppDatabaseSchema.driveProfilesTable} '
      'SET last_reconciled_at = ?, '
      'last_mount_path = COALESCE(?, last_mount_path), '
      'updated_at = ? '
      'WHERE volume_key = ?',
      <Object?>[reconciledAt, mountPath, reconciledAt, volumeKey],
    );
  }

  @override
  Future<void> deleteByVolumeKey(String volumeKey) async {
    _database.raw.execute(
      'DELETE FROM ${AppDatabaseSchema.driveProfilesTable} WHERE volume_key = ?',
      <Object?>[volumeKey],
    );
  }

  DriveProfile _mapRow(Row row) {
    final excludedRaw = row.columnAt(14) as String? ?? '[]';
    var excludedPaths = const <String>[];
    try {
      final decoded = jsonDecode(excludedRaw);
      if (decoded is List) {
        excludedPaths = decoded
            .whereType<String>()
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList(growable: false);
      }
    } catch (_) {
      excludedPaths = const <String>[];
    }

    return DriveProfile(
      volumeKey: row.columnAt(0)! as String,
      volumeId: row.columnAt(1) as int?,
      fsUuid: row.columnAt(2) as String?,
      partUuid: row.columnAt(3) as String?,
      hardwareSerial: row.columnAt(4) as String?,
      wwn: row.columnAt(5) as String?,
      model: row.columnAt(6) as String?,
      vendor: row.columnAt(7) as String?,
      displayName: row.columnAt(8) as String? ?? '',
      filesystemType: row.columnAt(9) as String? ?? '',
      totalBytes: row.columnAt(10) as int? ?? 0,
      scanPreferences: DriveScanPreferences(
        autoScanOnConnect: (row.columnAt(11) as int? ?? 1) != 0,
        includeHidden: (row.columnAt(12) as int? ?? 0) != 0,
        maxDepth: row.columnAt(13) as int?,
        excludedPaths: excludedPaths,
        resourceProfile: row.columnAt(15) as String? ?? 'balanced',
      ),
      lastMountPath: row.columnAt(16) as String?,
      lastReconciledAt: row.columnAt(17) as int?,
      createdAt: row.columnAt(18)! as int,
      updatedAt: row.columnAt(19)! as int,
      isOnline: (row.columnAt(20) as int? ?? 0) != 0,
      lastSeenAt: row.columnAt(21) as int?,
      lastScannedAt: row.columnAt(22) as int?,
      indexedEntryCount: row.columnAt(23) as int? ?? 0,
      indexedBytes: row.columnAt(24) as int? ?? 0,
    );
  }
}
