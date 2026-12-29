import '../../../core/database/models/storage_snapshot_record.dart';
import '../../dashboard/domain/storage_category.dart';

/// Time window used to compare saved storage snapshots.
enum TimelinePeriod {
  /// Last 7 calendar days.
  days7(days: 7, label: '7 days'),

  /// Last 30 calendar days.
  days30(days: 30, label: '30 days'),

  /// Last 90 calendar days.
  days90(days: 90, label: '90 days');

  const TimelinePeriod({required this.days, required this.label});

  /// Number of days in this comparison window.
  final int days;

  /// Human-readable period label.
  final String label;
}

/// Availability of historical snapshots for timeline comparison.
enum TimelineHistoryStatus {
  /// No snapshots have been recorded yet.
  none,

  /// Only one snapshot exists, so no comparison can be made yet.
  singleSnapshot,

  /// At least two snapshots exist and can be compared.
  ready,
}

/// Availability of file-level comparison details for the selected pair
/// (SNP-03).
enum SnapshotFileDetailStatus {
  /// Both compared snapshots retain file-level detail.
  detailed,

  /// One or both snapshots are aggregate-only (for example compacted or
  /// legacy V2 snapshots); file-level diffs must not be promised.
  aggregateOnly,

  /// No comparison pair is active yet.
  unavailable,
}

/// Kind of file-level change detected between two detailed snapshots.
enum TimelineFileChangeKind {
  /// File is present in the newer snapshot and absent in the baseline.
  added,

  /// File was present in the baseline snapshot and absent in the newer one.
  removed,

  /// File grew significantly between the baseline and newer snapshots.
  grown,
}

/// Kind of contributor surfaced in "Largest contributors" (SNP-04).
enum TimelineContributorKind {
  /// A top-level or notable folder.
  folder,

  /// An individual file (when detailed history is available).
  file,

  /// A file category.
  category,
}

/// Selectable volume with saved snapshot history (SNP-02).
class TimelineVolumeOption {
  /// Creates a [TimelineVolumeOption].
  const TimelineVolumeOption({
    required this.volumeKey,
    required this.label,
    required this.rootPath,
    required this.snapshotCount,
  });

  /// Persistent volume identity key.
  final String volumeKey;

  /// Human-readable volume label.
  final String label;

  /// Root path scanned on this volume.
  final String rootPath;

  /// Number of saved snapshots on this volume.
  final int snapshotCount;
}

/// Selectable historical snapshot point (SNP-01, SNP-02).
class TimelineSnapshotOption {
  /// Creates a [TimelineSnapshotOption].
  const TimelineSnapshotOption({
    required this.snapshotKey,
    required this.volumeKey,
    required this.volumeLabel,
    required this.rootPath,
    required this.date,
    required this.capturedAt,
    required this.totalBytes,
    required this.allocatedBytes,
    required this.fileCount,
    required this.detailLevel,
    this.skippedCount = 0,
    this.isStale = false,
    this.isLegacyAggregate = false,
  });

  /// Unique snapshot identifier.
  final String snapshotKey;

  /// Volume identity key.
  final String volumeKey;

  /// Human-readable volume label.
  final String volumeLabel;

  /// Scanned root path.
  final String rootPath;

  /// Calendar date (`YYYY-MM-DD`).
  final String date;

  /// UTC capture timestamp.
  final DateTime capturedAt;

  /// Total logical bytes at snapshot time.
  final int totalBytes;

  /// Total allocated bytes at snapshot time.
  final int allocatedBytes;

  /// Total file count at snapshot time.
  final int fileCount;

  /// Count of inaccessible/skipped paths during the snapshot scan.
  final int skippedCount;

  /// Whether the underlying scan was incomplete or marked stale.
  final bool isStale;

  /// Whether file-level detail is stored or aggregate-only.
  final SnapshotDetailLevel detailLevel;

  /// Whether this entry came from a legacy V2 `scan_snapshots` aggregate row.
  final bool isLegacyAggregate;

  /// Concise label for snapshot dropdown selectors.
  String get selectorLabel {
    final detailTag = detailLevel == SnapshotDetailLevel.detailed
        ? 'Detailed'
        : 'Aggregate';
    return '$date ($detailTag)';
  }
}

/// Total scanned bytes on a single recorded snapshot date.
class TimelineDailyPoint {
  /// Creates a [TimelineDailyPoint].
  const TimelineDailyPoint({
    required this.date,
    required this.totalBytes,
    required this.fileCount,
  });

  /// Calendar date (`YYYY-MM-DD`).
  final String date;

  /// Total scanned bytes across the root folder on [date].
  final int totalBytes;

  /// Total file count on [date].
  final int fileCount;
}

/// Storage change for a single [StorageCategory] over the selected window.
class TimelineCategoryChange {
  /// Creates a [TimelineCategoryChange].
  const TimelineCategoryChange({
    required this.category,
    required this.baselineBytes,
    required this.currentBytes,
    required this.deltaBytes,
  });

  /// Category being summarized.
  final StorageCategory category;

  /// Bytes recorded at the baseline snapshot.
  final int baselineBytes;

  /// Bytes recorded at the latest snapshot.
  final int currentBytes;

  /// Net change (`currentBytes - baselineBytes`). Positive means growth.
  final int deltaBytes;
}

/// Storage change for a single top-level folder over the selected window.
class TimelineFolderChange {
  /// Creates a [TimelineFolderChange].
  const TimelineFolderChange({
    required this.folderPath,
    required this.folderName,
    required this.groupLabel,
    required this.baselineBytes,
    required this.currentBytes,
    required this.deltaBytes,
    required this.dominantCategory,
    this.existsCurrently = true,
  });

  /// Absolute path of the folder (used to open it in Explorer).
  final String folderPath;

  /// Display name of the folder.
  final String folderName;

  /// Friendly group label (for example `Development projects`, `Videos`,
  /// `Downloads`, or `Other files`).
  final String groupLabel;

  /// Bytes recorded at the baseline snapshot.
  final int baselineBytes;

  /// Bytes recorded at the latest snapshot.
  final int currentBytes;

  /// Net change (`currentBytes - baselineBytes`). Positive means growth.
  final int deltaBytes;

  /// Category that changed the most (or holds the most space) in this folder.
  final StorageCategory dominantCategory;

  /// Whether [folderPath] still exists on disk / in the current index (SNP-05).
  final bool existsCurrently;
}

/// File-level change identified between two detailed snapshots (SNP-03, SNP-05).
class TimelineFileChange {
  /// Creates a [TimelineFileChange].
  const TimelineFileChange({
    required this.path,
    required this.name,
    required this.parentPath,
    required this.category,
    required this.baselineBytes,
    required this.currentBytes,
    required this.deltaBytes,
    required this.existsCurrently,
    required this.changeKind,
  });

  /// Absolute file path.
  final String path;

  /// File name.
  final String name;

  /// Parent directory path.
  final String parentPath;

  /// File category.
  final StorageCategory category;

  /// Size in bytes at the baseline snapshot (`0` if added).
  final int baselineBytes;

  /// Size in bytes at the newer snapshot (`0` if removed).
  final int currentBytes;

  /// Signed byte delta (`currentBytes - baselineBytes`).
  final int deltaBytes;

  /// Whether [path] still exists in the current environment (SNP-05).
  final bool existsCurrently;

  /// Whether this file was added, removed, or strongly grown.
  final TimelineFileChangeKind changeKind;
}

/// Largest contributor to storage growth or reduction (SNP-04).
class TimelineContributor {
  /// Creates a [TimelineContributor].
  const TimelineContributor({
    required this.title,
    required this.path,
    required this.parentPath,
    required this.kind,
    required this.deltaBytes,
    required this.baselineBytes,
    required this.currentBytes,
    required this.shareOfNetDelta,
    required this.existsCurrently,
  });

  /// Human-readable contributor name.
  final String title;

  /// Folder or file path (empty for category-only contributors).
  final String path;

  /// Parent directory path when [kind] is [TimelineContributorKind.file].
  final String? parentPath;

  /// Contributor granularity.
  final TimelineContributorKind kind;

  /// Signed byte delta (`currentBytes - baselineBytes`).
  final int deltaBytes;

  /// Baseline bytes.
  final int baselineBytes;

  /// Newer snapshot bytes.
  final int currentBytes;

  /// Magnitude share relative to net change (`0.0` to `1.0`, or `0` if net is 0).
  final double shareOfNetDelta;

  /// Whether [path] still exists for direct navigation (SNP-05).
  final bool existsCurrently;
}

/// Honest data health indicators for missing, stale, or inaccessible snapshot
/// data (SNP-06).
class TimelineDataHealth {
  /// Creates a [TimelineDataHealth].
  const TimelineDataHealth({
    this.hasStaleData = false,
    this.hasInaccessibleData = false,
    this.skippedCount = 0,
    this.staleReason,
    this.inaccessibleReason,
  });

  /// Whether either compared snapshot is incomplete or older than the
  /// freshness threshold.
  final bool hasStaleData;

  /// Whether either compared snapshot skipped unreadable/inaccessible paths.
  final bool hasInaccessibleData;

  /// Maximum count of skipped/inaccessible locations in the compared pair.
  final int skippedCount;

  /// Plain-language explanation when [hasStaleData] is `true`.
  final String? staleReason;

  /// Plain-language explanation when [hasInaccessibleData] is `true`.
  final String? inaccessibleReason;

  /// Whether any warning banner should be shown.
  bool get hasWarnings => hasStaleData || hasInaccessibleData;
}

/// Aggregated report answering "Where did my free space go?" (SNP-01..06).
class StorageTimelineReport {
  /// Creates a [StorageTimelineReport].
  const StorageTimelineReport({
    required this.period,
    required this.historyStatus,
    required this.rootPath,
    required this.baselineDate,
    required this.currentDate,
    required this.baselineBytes,
    required this.currentBytes,
    required this.netDeltaBytes,
    required this.dailyPoints,
    required this.categoryChanges,
    required this.folderChanges,
    required this.isPartialWindow,
    required this.recordedDaysCount,
    this.availableVolumes = const <TimelineVolumeOption>[],
    this.selectedVolumeKey,
    this.availableSnapshots = const <TimelineSnapshotOption>[],
    this.baselineSnapshot,
    this.currentSnapshot,
    this.baselineAllocatedBytes = 0,
    this.currentAllocatedBytes = 0,
    this.fileDetailStatus = SnapshotFileDetailStatus.unavailable,
    this.fileDetailNotice,
    this.addedFiles = const <TimelineFileChange>[],
    this.removedFiles = const <TimelineFileChange>[],
    this.grownFiles = const <TimelineFileChange>[],
    this.largestContributors = const <TimelineContributor>[],
    this.dataHealth = const TimelineDataHealth(),
  });

  /// Empty report when no snapshots are available yet.
  factory StorageTimelineReport.empty(TimelinePeriod period) {
    return StorageTimelineReport(
      period: period,
      historyStatus: TimelineHistoryStatus.none,
      rootPath: null,
      baselineDate: null,
      currentDate: null,
      baselineBytes: 0,
      currentBytes: 0,
      netDeltaBytes: 0,
      dailyPoints: const <TimelineDailyPoint>[],
      categoryChanges: const <TimelineCategoryChange>[],
      folderChanges: const <TimelineFolderChange>[],
      isPartialWindow: false,
      recordedDaysCount: 0,
    );
  }

  /// Selected comparison period preset.
  final TimelinePeriod period;

  /// Whether enough history exists to compare.
  final TimelineHistoryStatus historyStatus;

  /// Scanned root folder path, if known.
  final String? rootPath;

  /// Baseline snapshot date (`YYYY-MM-DD`), or `null` if unavailable.
  final String? baselineDate;

  /// Latest/target snapshot date (`YYYY-MM-DD`), or `null` if unavailable.
  final String? currentDate;

  /// Total logical bytes at [baselineDate].
  final int baselineBytes;

  /// Total logical bytes at [currentDate].
  final int currentBytes;

  /// Total allocated bytes at [baselineDate].
  final int baselineAllocatedBytes;

  /// Total allocated bytes at [currentDate].
  final int currentAllocatedBytes;

  /// Net change (`currentBytes - baselineBytes`). Positive means storage grew.
  final int netDeltaBytes;

  /// Daily totals within the selected window, ordered oldest first.
  final List<TimelineDailyPoint> dailyPoints;

  /// Per-category changes sorted by magnitude descending.
  final List<TimelineCategoryChange> categoryChanges;

  /// Per-folder changes sorted by magnitude descending.
  final List<TimelineFolderChange> folderChanges;

  /// Whether available history covers fewer days than [period.days].
  final bool isPartialWindow;

  /// Total number of distinct snapshot days recorded so far.
  final int recordedDaysCount;

  /// Volumes that have saved snapshot history.
  final List<TimelineVolumeOption> availableVolumes;

  /// Currently selected volume key.
  final String? selectedVolumeKey;

  /// All available snapshots for [selectedVolumeKey], newest first.
  final List<TimelineSnapshotOption> availableSnapshots;

  /// Selected baseline snapshot metadata, if any.
  final TimelineSnapshotOption? baselineSnapshot;

  /// Selected target snapshot metadata, if any.
  final TimelineSnapshotOption? currentSnapshot;

  /// Whether file-level details are available for this comparison pair.
  final SnapshotFileDetailStatus fileDetailStatus;

  /// Honest notice when [fileDetailStatus] is [SnapshotFileDetailStatus.aggregateOnly].
  final String? fileDetailNotice;

  /// Files added between [baselineSnapshot] and [currentSnapshot].
  final List<TimelineFileChange> addedFiles;

  /// Files removed between [baselineSnapshot] and [currentSnapshot].
  final List<TimelineFileChange> removedFiles;

  /// Files that grew significantly between [baselineSnapshot] and [currentSnapshot].
  final List<TimelineFileChange> grownFiles;

  /// Top contributors to storage growth and reduction (SNP-04).
  final List<TimelineContributor> largestContributors;

  /// Stale and inaccessible data indicators (SNP-06).
  final TimelineDataHealth dataHealth;
}
