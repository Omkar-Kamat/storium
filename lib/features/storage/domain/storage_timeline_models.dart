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

  /// Only one snapshot date exists, so no comparison can be made yet.
  singleSnapshot,

  /// At least two snapshot dates exist and can be compared.
  ready,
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
}

/// Aggregated report answering "Where did my free space go?" for a period.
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

  /// Selected comparison period.
  final TimelinePeriod period;

  /// Whether enough history exists to compare.
  final TimelineHistoryStatus historyStatus;

  /// Scanned root folder path, if known.
  final String? rootPath;

  /// Baseline snapshot date (`YYYY-MM-DD`), or `null` if unavailable.
  final String? baselineDate;

  /// Latest snapshot date (`YYYY-MM-DD`), or `null` if unavailable.
  final String? currentDate;

  /// Total bytes at [baselineDate].
  final int baselineBytes;

  /// Total bytes at [currentDate].
  final int currentBytes;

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
}
