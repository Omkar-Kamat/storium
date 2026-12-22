/// Lightweight daily folder total stored in `scan_snapshots` (never file copies).
class ScanSnapshotEntry {
  /// Creates a [ScanSnapshotEntry].
  const ScanSnapshotEntry({
    required this.folderPath,
    required this.snapshotDate,
    required this.totalBytes,
    required this.fileCount,
    required this.createdAt,
    this.id,
    this.categoryBreakdownJson,
  });

  /// Database primary key, or `null` before insertion.
  final int? id;

  /// Folder path summarized by this snapshot.
  final String folderPath;

  /// Calendar date (`YYYY-MM-DD`) of this snapshot.
  final String snapshotDate;

  /// Total bytes observed in [folderPath] on [snapshotDate].
  final int totalBytes;

  /// Total file count observed in [folderPath] on [snapshotDate].
  final int fileCount;

  /// Optional lightweight JSON map of category totals in bytes.
  final String? categoryBreakdownJson;

  /// UTC timestamp when the snapshot was recorded.
  final DateTime createdAt;

  /// Returns a copy of this entry with the given fields replaced.
  ScanSnapshotEntry copyWith({
    int? id,
    String? folderPath,
    String? snapshotDate,
    int? totalBytes,
    int? fileCount,
    String? categoryBreakdownJson,
    DateTime? createdAt,
  }) {
    return ScanSnapshotEntry(
      id: id ?? this.id,
      folderPath: folderPath ?? this.folderPath,
      snapshotDate: snapshotDate ?? this.snapshotDate,
      totalBytes: totalBytes ?? this.totalBytes,
      fileCount: fileCount ?? this.fileCount,
      categoryBreakdownJson:
          categoryBreakdownJson ?? this.categoryBreakdownJson,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
