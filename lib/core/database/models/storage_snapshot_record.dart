import 'dart:convert';

/// Granularity level of a persisted storage snapshot (SNP-01, SNP-03).
enum SnapshotDetailLevel {
  /// Snapshot includes bounded notable file-level records in addition to
  /// volume, folder, and category aggregates.
  detailed('detailed'),

  /// Snapshot retains volume, folder, and category aggregates only;
  /// file-level details are not available.
  aggregate('aggregate');

  const SnapshotDetailLevel(this.dbValue);

  /// Persisted SQLite string representation.
  final String dbValue;

  /// Parses [value] into a [SnapshotDetailLevel], defaulting to [aggregate].
  static SnapshotDetailLevel fromDbValue(String value) {
    for (final level in values) {
      if (level.dbValue == value) {
        return level;
      }
    }
    return SnapshotDetailLevel.aggregate;
  }
}

/// Compact per-folder summary embedded inside a [StorageSnapshotRecord].
class StorageSnapshotFolderSummary {
  /// Creates a [StorageSnapshotFolderSummary].
  const StorageSnapshotFolderSummary({
    required this.folderPath,
    required this.totalBytes,
    required this.fileCount,
    this.allocatedBytes = 0,
    this.categoryBreakdown = const <String, int>{},
  });

  /// Deserializes a folder summary from JSON.
  factory StorageSnapshotFolderSummary.fromJson(Map<String, dynamic> json) {
    final rawBreakdown = json['categoryBreakdown'];
    final breakdown = <String, int>{};
    if (rawBreakdown is Map<String, dynamic>) {
      for (final entry in rawBreakdown.entries) {
        final val = entry.value;
        if (val is num) {
          breakdown[entry.key] = val.toInt();
        }
      }
    }
    return StorageSnapshotFolderSummary(
      folderPath: json['folderPath'] as String? ?? '',
      totalBytes: (json['totalBytes'] as num?)?.toInt() ?? 0,
      allocatedBytes: (json['allocatedBytes'] as num?)?.toInt() ?? 0,
      fileCount: (json['fileCount'] as num?)?.toInt() ?? 0,
      categoryBreakdown: breakdown,
    );
  }

  /// Absolute path of the folder.
  final String folderPath;

  /// Logical bytes in this folder at snapshot time.
  final int totalBytes;

  /// Allocated bytes in this folder at snapshot time.
  final int allocatedBytes;

  /// Recursive file count in this folder at snapshot time.
  final int fileCount;

  /// Category storage-key to byte totals within this folder.
  final Map<String, int> categoryBreakdown;

  /// Serializes this folder summary to JSON.
  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'folderPath': folderPath,
      'totalBytes': totalBytes,
      'allocatedBytes': allocatedBytes,
      'fileCount': fileCount,
      'categoryBreakdown': categoryBreakdown,
    };
  }
}

/// Compact historical storage snapshot stored in `storage_snapshots`.
class StorageSnapshotRecord {
  /// Creates a [StorageSnapshotRecord].
  const StorageSnapshotRecord({
    required this.snapshotKey,
    required this.volumeKey,
    required this.volumeLabel,
    required this.rootPath,
    required this.snapshotDate,
    required this.capturedAt,
    required this.totalBytes,
    required this.allocatedBytes,
    required this.fileCount,
    required this.dirCount,
    required this.detailLevel,
    this.id,
    this.skippedCount = 0,
    this.isStale = false,
    this.categoryBreakdown = const <String, int>{},
    this.folderSummaries = const <StorageSnapshotFolderSummary>[],
  });

  /// Database primary key, or `null` before insertion.
  final int? id;

  /// Unique snapshot identifier (for example `<volumeKey>::<YYYY-MM-DD>` or
  /// `<volumeKey>::<timestampMs>`).
  final String snapshotKey;

  /// Persistent volume identity key.
  final String volumeKey;

  /// Human-readable volume label (or mount/root fallback).
  final String volumeLabel;

  /// Scanned root folder path.
  final String rootPath;

  /// Calendar date (`YYYY-MM-DD`) in UTC.
  final String snapshotDate;

  /// UTC timestamp when the snapshot was captured.
  final DateTime capturedAt;

  /// Total logical bytes observed.
  final int totalBytes;

  /// Total allocated bytes observed.
  final int allocatedBytes;

  /// Total file count observed.
  final int fileCount;

  /// Total directory count observed.
  final int dirCount;

  /// Number of unreadable/inaccessible locations skipped during the scan.
  final int skippedCount;

  /// Whether the underlying scan was incomplete or marked stale.
  final bool isStale;

  /// Whether file-level detail is retained or compacted to aggregate-only.
  final SnapshotDetailLevel detailLevel;

  /// Category storage-key to byte totals across [rootPath].
  final Map<String, int> categoryBreakdown;

  /// Compact top-folder summaries retained even after compaction.
  final List<StorageSnapshotFolderSummary> folderSummaries;

  /// Encodes [categoryBreakdown] to JSON for persistence.
  String encodeCategoryBreakdownJson() => jsonEncode(categoryBreakdown);

  /// Encodes [folderSummaries] to JSON for persistence.
  String encodeFolderBreakdownJson() =>
      jsonEncode(folderSummaries.map((e) => e.toJson()).toList());

  /// Decodes a category breakdown map from JSON.
  static Map<String, int> decodeCategoryBreakdownJson(String? raw) {
    if (raw == null || raw.isEmpty) {
      return const <String, int>{};
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return const <String, int>{};
      }
      final result = <String, int>{};
      for (final entry in decoded.entries) {
        final value = entry.value;
        if (value is num) {
          result[entry.key] = value.toInt();
        }
      }
      return result;
    } catch (_) {
      return const <String, int>{};
    }
  }

  /// Decodes a list of [StorageSnapshotFolderSummary] from JSON.
  static List<StorageSnapshotFolderSummary> decodeFolderBreakdownJson(
    String? raw,
  ) {
    if (raw == null || raw.isEmpty) {
      return const <StorageSnapshotFolderSummary>[];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List<dynamic>) {
        return const <StorageSnapshotFolderSummary>[];
      }
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(StorageSnapshotFolderSummary.fromJson)
          .where((e) => e.folderPath.isNotEmpty)
          .toList(growable: false);
    } catch (_) {
      return const <StorageSnapshotFolderSummary>[];
    }
  }

  /// Returns a copy of this record with the given fields replaced.
  StorageSnapshotRecord copyWith({
    int? id,
    String? snapshotKey,
    String? volumeKey,
    String? volumeLabel,
    String? rootPath,
    String? snapshotDate,
    DateTime? capturedAt,
    int? totalBytes,
    int? allocatedBytes,
    int? fileCount,
    int? dirCount,
    int? skippedCount,
    bool? isStale,
    SnapshotDetailLevel? detailLevel,
    Map<String, int>? categoryBreakdown,
    List<StorageSnapshotFolderSummary>? folderSummaries,
  }) {
    return StorageSnapshotRecord(
      id: id ?? this.id,
      snapshotKey: snapshotKey ?? this.snapshotKey,
      volumeKey: volumeKey ?? this.volumeKey,
      volumeLabel: volumeLabel ?? this.volumeLabel,
      rootPath: rootPath ?? this.rootPath,
      snapshotDate: snapshotDate ?? this.snapshotDate,
      capturedAt: capturedAt ?? this.capturedAt,
      totalBytes: totalBytes ?? this.totalBytes,
      allocatedBytes: allocatedBytes ?? this.allocatedBytes,
      fileCount: fileCount ?? this.fileCount,
      dirCount: dirCount ?? this.dirCount,
      skippedCount: skippedCount ?? this.skippedCount,
      isStale: isStale ?? this.isStale,
      detailLevel: detailLevel ?? this.detailLevel,
      categoryBreakdown: categoryBreakdown ?? this.categoryBreakdown,
      folderSummaries: folderSummaries ?? this.folderSummaries,
    );
  }
}

/// Compact notable-file record stored in `storage_snapshot_files` for
/// detailed snapshots.
class StorageSnapshotFileRecord {
  /// Creates a [StorageSnapshotFileRecord].
  const StorageSnapshotFileRecord({
    required this.path,
    required this.name,
    required this.parentPath,
    required this.category,
    required this.sizeBytes,
    required this.modifiedAt,
    this.id,
    this.snapshotId,
  });

  /// Database primary key, or `null` before insertion.
  final int? id;

  /// Foreign key to `storage_snapshots.id`, or `null` before insertion.
  final int? snapshotId;

  /// Absolute file path at snapshot time.
  final String path;

  /// File name.
  final String name;

  /// Parent directory path.
  final String parentPath;

  /// Storage category key (e.g. `videos`, `documents`).
  final String category;

  /// Logical file size in bytes at snapshot time.
  final int sizeBytes;

  /// File modification timestamp (UTC).
  final DateTime modifiedAt;
}

/// Distinct volume metadata derived from persisted snapshots.
class StorageSnapshotVolumeInfo {
  /// Creates a [StorageSnapshotVolumeInfo].
  const StorageSnapshotVolumeInfo({
    required this.volumeKey,
    required this.volumeLabel,
    required this.rootPath,
    required this.snapshotCount,
  });

  /// Persistent volume identity key.
  final String volumeKey;

  /// Human-readable label.
  final String volumeLabel;

  /// Scanned root path on this volume.
  final String rootPath;

  /// Number of snapshots recorded for this volume.
  final int snapshotCount;
}

/// Result of running retention compaction and expiration pruning.
class SnapshotRetentionResult {
  /// Creates a [SnapshotRetentionResult].
  const SnapshotRetentionResult({
    required this.compactedCount,
    required this.prunedCount,
  });

  /// Number of detailed snapshots compacted into aggregate-only summaries.
  final int compactedCount;

  /// Number of expired snapshots permanently removed from history.
  final int prunedCount;
}
