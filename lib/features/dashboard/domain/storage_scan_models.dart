import 'storage_category.dart';

/// Total, used, and free space metrics for the scanned disk volume.
class DiskVolumeStats {
  /// Creates a [DiskVolumeStats] record.
  const DiskVolumeStats({
    required this.totalBytes,
    required this.usedBytes,
    required this.freeBytes,
    required this.mountPath,
  });

  /// Total capacity of the volume in bytes.
  final int totalBytes;

  /// Used bytes on the volume.
  final int usedBytes;

  /// Available/free bytes on the volume.
  final int freeBytes;

  /// Root or mount path represented by this volume.
  final String mountPath;

  /// Fraction of [totalBytes] currently used, clamped between `0.0` and `1.0`.
  double get usedFraction {
    if (totalBytes <= 0) {
      return 0;
    }
    return (usedBytes / totalBytes).clamp(0.0, 1.0);
  }
}

/// Aggregated byte usage and file count for a single [StorageCategory].
class CategoryUsage {
  /// Creates a [CategoryUsage] record.
  const CategoryUsage({
    required this.category,
    required this.bytes,
    required this.fileCount,
  });

  /// Storage category represented by this entry.
  final StorageCategory category;

  /// Total size in bytes of all files in [category].
  final int bytes;

  /// Number of files in [category].
  final int fileCount;
}

/// Aggregated byte usage and file count for a scanned directory.
class FolderUsage {
  /// Creates a [FolderUsage] record.
  const FolderUsage({
    required this.path,
    required this.name,
    required this.bytes,
    required this.fileCount,
  });

  /// Absolute directory path.
  final String path;

  /// Display name of the directory.
  final String name;

  /// Total size in bytes of files under this directory.
  final int bytes;

  /// Total number of files under this directory.
  final int fileCount;
}

/// Live progress update emitted while a background storage scan is running.
class ScanProgress {
  /// Creates a [ScanProgress] update.
  const ScanProgress({
    required this.scannedFiles,
    required this.scannedBytes,
    required this.currentPath,
    this.isComplete = false,
    this.isCancelled = false,
    this.isPaused = false,
    this.isIncremental = false,
  });

  /// Number of files visited so far.
  final int scannedFiles;

  /// Total bytes accumulated so far.
  final int scannedBytes;

  /// Path of the directory or file currently being inspected.
  final String currentPath;

  /// Whether the scan has finished normally.
  final bool isComplete;

  /// Whether the scan stopped because cancellation was requested.
  final bool isCancelled;

  /// Whether the scan is currently paused.
  final bool isPaused;

  /// Whether this scan is running incrementally using cached metadata/watches.
  final bool isIncremental;
}

/// Complete snapshot of storage usage for the Dashboard screen.
class StorageScanSnapshot {
  /// Creates a [StorageScanSnapshot].
  const StorageScanSnapshot({
    required this.volumeStats,
    required this.categories,
    required this.biggestFolders,
    required this.totalScannedBytes,
    required this.totalFiles,
    required this.scannedAt,
    required this.isFromCache,
    required this.rootPath,
    this.isIncremental = false,
    this.changedFilesCount = 0,
  });

  /// Disk capacity and free/used space on the scanned volume.
  final DiskVolumeStats volumeStats;

  /// Breakdown across all seven [StorageCategory] values.
  final List<CategoryUsage> categories;

  /// Largest directories found under [rootPath], sorted descending by size.
  final List<FolderUsage> biggestFolders;

  /// Sum of bytes across all scanned files.
  final int totalScannedBytes;

  /// Total number of scanned files.
  final int totalFiles;

  /// UTC timestamp when this scan completed.
  final DateTime scannedAt;

  /// Whether this snapshot was hydrated from the local SQLite cache.
  final bool isFromCache;

  /// Root directory that was scanned.
  final String rootPath;

  /// Whether this snapshot was produced by an incremental scan.
  final bool isIncremental;

  /// Number of new, modified, or removed files processed during this scan.
  final int changedFilesCount;
}

/// Thrown when a background storage scan is cancelled before completion.
class ScanCancelledException implements Exception {
  /// Creates a [ScanCancelledException].
  const ScanCancelledException([this.message = 'Storage scan cancelled.']);

  /// Human-readable reason.
  final String message;

  @override
  String toString() => 'ScanCancelledException: $message';
}
