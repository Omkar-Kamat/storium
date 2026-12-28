/// Metadata depth collected during directory enumeration (SCN-05, SCN-06).
enum EnumerationMetadataStage {
  /// Stage 1: path, name, parent path, and entry kind only (no per-file stat).
  discoveryOnly,

  /// Stage 2: adds POSIX lstat metadata (sizes, timestamps, device/inode,
  /// link count, permissions) and semantic category.
  basicMetadata,
}

/// Detected physical storage media class for adaptive concurrency (SCN-04).
enum StorageMediaClass {
  /// Non-volatile memory express solid-state drive.
  nvme,

  /// Internal SATA/SAS/non-rotational solid-state drive.
  ssd,

  /// Rotational hard disk drive (sequential access preferred).
  hdd,

  /// Removable or USB-attached external drive.
  externalDrive,

  /// Virtual or pseudo filesystem (e.g. proc, sysfs, tmpfs).
  virtual,

  /// Storage class could not be determined.
  unknown,
}

/// Resource/concurrency profile for enumeration (SCN-24).
enum ScanPerformanceProfile {
  /// Conservative I/O concurrency for battery or background work.
  lowPower,

  /// Default adaptive concurrency tuned to the detected storage media.
  balanced,

  /// Higher foreground concurrency bounded by drive class and CPU cores.
  maxSpeed,
}

/// Kind of filesystem entry observed during enumeration.
enum EnumeratedEntryKind {
  /// Regular file.
  file,

  /// Directory.
  directory,

  /// Symbolic link (never followed as a directory).
  symlink,

  /// Special filesystem node (FIFO, socket, block/char device).
  other,
}

/// Reason a path was intentionally skipped during enumeration (SCN-19, SCN-20).
enum SkippedLocationReason {
  /// Excluded by [ProtectedLocationFilter] (e.g. `.git`, `~/.ssh`, `/proc`).
  protectedLocation,

  /// Kernel or virtual/pseudo filesystem mount (e.g. `proc`, `sysfs`, `devpts`).
  virtualFilesystem,

  /// Crossed onto a different filesystem device (`st_dev`) when mount crossing
  /// is disabled.
  mountBoundary,

  /// Symbolic link not followed to prevent loops and double counting.
  symlink,

  /// Directory identity `(st_dev, st_ino)` was already visited (e.g. bind mount).
  duplicateDirectory,

  /// Directory or entry could not be read due to permissions or OS error.
  unreadable,
}

/// Overall coverage status of an enumeration run (SCN-23).
enum EnumerationCoverageStatus {
  /// All reachable non-excluded locations were enumerated without errors.
  complete,

  /// Enumeration finished, but some directories or entries had errors.
  partial,

  /// Enumeration was cancelled before completion.
  cancelled,
}

/// Configuration for a directory enumeration run.
class EnumerationRequest {
  /// Creates an [EnumerationRequest].
  const EnumerationRequest({
    required this.rootPath,
    this.metadataStage = EnumerationMetadataStage.basicMetadata,
    this.protectedPaths = const <String>[],
    this.homeDirectoryPath,
    this.performanceProfile = ScanPerformanceProfile.balanced,
    this.concurrencyOverride,
    this.crossMountBoundaries = false,
    this.includeSymlinks = false,
    this.includeDirectories = false,
    this.batchSize = 1000,
    this.maxInFlightBatches = 16,
    this.maxRecordedSkips = 256,
    this.maxRecordedErrors = 256,
    this.resumeDirectories,
    this.emitCheckpointFrontier = false,
  });

  /// Root directory to enumerate.
  final String rootPath;

  /// Metadata detail level to collect per entry.
  final EnumerationMetadataStage metadataStage;

  /// User-configured protected paths to exclude.
  final List<String> protectedPaths;

  /// Optional home directory override for protected-location matching.
  final String? homeDirectoryPath;

  /// Resource profile controlling worker concurrency.
  final ScanPerformanceProfile performanceProfile;

  /// Optional explicit worker count override (for testing/benchmarking).
  final int? concurrencyOverride;

  /// Whether to descend across filesystem mount boundaries (`st_dev` changes).
  final bool crossMountBoundaries;

  /// Whether to emit symlink entries in [EnumerationBatch.entries].
  final bool includeSymlinks;

  /// Whether to emit directory entries in [EnumerationBatch.entries].
  final bool includeDirectories;

  /// Maximum entries per streamed [EnumerationBatch].
  final int batchSize;

  /// Maximum unacknowledged batches in flight (backpressure bound).
  final int maxInFlightBatches;

  /// Maximum individual [SkippedLocation] samples retained in the result.
  final int maxRecordedSkips;

  /// Maximum individual [EnumerationError] samples retained in the result.
  final int maxRecordedErrors;

  /// Optional directory frontier to resume from instead of starting at
  /// [rootPath] (SCN-15).
  final List<String>? resumeDirectories;

  /// Whether [EnumerationProgress.pendingDirPaths] should include the current
  /// unvisited directory frontier for durable checkpointing (SCN-15).
  final bool emitCheckpointFrontier;
}

/// Lightweight record for a single enumerated filesystem entry.
class EnumeratedEntry {
  /// Creates an [EnumeratedEntry].
  const EnumeratedEntry({
    required this.path,
    required this.parentPath,
    required this.name,
    required this.kind,
    this.logicalSizeBytes = 0,
    this.allocatedSizeBytes = 0,
    this.modifiedAtMs = 0,
    this.changedAtMs,
    this.deviceId,
    this.inode,
    this.linkCount = 1,
    this.permissions,
    this.categoryKey = 'other',
    this.isHidden = false,
  });

  /// Normalized absolute path.
  final String path;

  /// Normalized parent directory path.
  final String parentPath;

  /// Basename of the entry.
  final String name;

  /// Entry kind.
  final EnumeratedEntryKind kind;

  /// Apparent/logical file size in bytes (`st_size`).
  final int logicalSizeBytes;

  /// Physical allocated disk size in bytes (`st_blocks * 512`).
  final int allocatedSizeBytes;

  /// Modification time (`mtime`) in UTC epoch milliseconds.
  final int modifiedAtMs;

  /// Inode status change time (`ctime`) in UTC epoch milliseconds, if
  /// collected.
  final int? changedAtMs;

  /// POSIX `st_dev` device identifier, if collected.
  final int? deviceId;

  /// POSIX `st_ino` inode identifier, if collected.
  final int? inode;

  /// POSIX `st_nlink` link count.
  final int linkCount;

  /// POSIX `st_mode` permission bits, if collected.
  final int? permissions;

  /// Semantic storage category key (e.g. `photos`, `documents`, `other`).
  final String categoryKey;

  /// Whether the entry name begins with `.`.
  final bool isHidden;
}

/// A batch of entries streamed from background enumeration workers.
class EnumerationBatch {
  /// Creates an [EnumerationBatch].
  const EnumerationBatch({
    required this.entries,
    required this.filesDiscovered,
    required this.dirsDiscovered,
    required this.logicalBytes,
    required this.allocatedBytes,
  });

  /// Entries in this batch.
  final List<EnumeratedEntry> entries;

  /// Cumulative regular files discovered so far.
  final int filesDiscovered;

  /// Cumulative directories enumerated so far.
  final int dirsDiscovered;

  /// Cumulative logical bytes discovered so far.
  final int logicalBytes;

  /// Cumulative allocated bytes discovered so far.
  final int allocatedBytes;
}

/// Live progress snapshot emitted during enumeration.
class EnumerationProgress {
  /// Creates an [EnumerationProgress].
  const EnumerationProgress({
    required this.filesDiscovered,
    required this.dirsDiscovered,
    required this.symlinksDiscovered,
    required this.logicalBytes,
    required this.allocatedBytes,
    required this.skippedCount,
    required this.errorCount,
    required this.activeWorkers,
    required this.pendingDirs,
    required this.currentPath,
    this.pendingDirPaths = const <String>[],
  });

  /// Cumulative regular files discovered.
  final int filesDiscovered;

  /// Cumulative directories enumerated.
  final int dirsDiscovered;

  /// Cumulative symlinks encountered.
  final int symlinksDiscovered;

  /// Cumulative logical bytes (`st_size`).
  final int logicalBytes;

  /// Cumulative allocated bytes (`st_blocks * 512`).
  final int allocatedBytes;

  /// Cumulative skipped locations.
  final int skippedCount;

  /// Cumulative filesystem errors.
  final int errorCount;

  /// Number of worker isolates currently active.
  final int activeWorkers;

  /// Number of directories waiting in the coordinator queue.
  final int pendingDirs;

  /// Most recent directory path being enumerated.
  final String currentPath;

  /// Optional snapshot of unvisited/in-flight directories when
  /// [EnumerationRequest.emitCheckpointFrontier] is enabled.
  final List<String> pendingDirPaths;
}

/// Record of an intentionally skipped location (SCN-19, SCN-20, SCN-23).
class SkippedLocation {
  /// Creates a [SkippedLocation].
  const SkippedLocation({
    required this.path,
    required this.reason,
    this.detail,
  });

  /// Path that was skipped.
  final String path;

  /// Categorized reason for skipping.
  final SkippedLocationReason reason;

  /// Optional human-readable or OS detail (e.g. filesystem type).
  final String? detail;
}

/// Record of a non-fatal filesystem error encountered during enumeration.
class EnumerationError {
  /// Creates an [EnumerationError].
  const EnumerationError({
    required this.path,
    required this.message,
    this.osErrorCode,
  });

  /// Path where the error occurred.
  final String path;

  /// Error description.
  final String message;

  /// Optional OS `errno` value.
  final int? osErrorCode;
}

/// Final summary of a completed or cancelled enumeration run (SCN-23).
class EnumerationResult {
  /// Creates an [EnumerationResult].
  const EnumerationResult({
    required this.rootPath,
    required this.mediaClass,
    required this.workerCount,
    required this.coverageStatus,
    required this.filesDiscovered,
    required this.dirsDiscovered,
    required this.symlinksDiscovered,
    required this.logicalBytes,
    required this.allocatedBytes,
    required this.uniquePhysicalBytes,
    required this.hardLinkedFiles,
    required this.skippedCount,
    required this.skippedByReason,
    required this.skippedSamples,
    required this.errorCount,
    required this.errorSamples,
    required this.elapsedMs,
  });

  /// Root directory that was enumerated.
  final String rootPath;

  /// Detected storage media class of [rootPath].
  final StorageMediaClass mediaClass;

  /// Worker concurrency used for this run.
  final int workerCount;

  /// Coverage status (`complete`, `partial`, or `cancelled`).
  final EnumerationCoverageStatus coverageStatus;

  /// Total regular files discovered.
  final int filesDiscovered;

  /// Total directories enumerated (including [rootPath]).
  final int dirsDiscovered;

  /// Total symlinks encountered (not followed).
  final int symlinksDiscovered;

  /// Total logical bytes across all regular files (`st_size`).
  final int logicalBytes;

  /// Total allocated bytes across all regular files (`st_blocks * 512`).
  final int allocatedBytes;

  /// Physical bytes deduplicating multi-link inodes `(st_dev, st_ino)`.
  final int uniquePhysicalBytes;

  /// Count of regular files with `st_nlink > 1`.
  final int hardLinkedFiles;

  /// Total skipped locations.
  final int skippedCount;

  /// Exact skip counts grouped by [SkippedLocationReason].
  final Map<SkippedLocationReason, int> skippedByReason;

  /// Bounded sample of skipped locations.
  final List<SkippedLocation> skippedSamples;

  /// Total filesystem errors encountered.
  final int errorCount;

  /// Bounded sample of filesystem errors.
  final List<EnumerationError> errorSamples;

  /// Wall-clock duration of the enumeration in milliseconds.
  final int elapsedMs;
}
