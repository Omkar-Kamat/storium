import '../../../core/database/models/action_log_entry.dart';

/// High-level category for an action recorded in `action_log`.
enum ActivityCategory {
  /// Safe Trash staging, restores, and expired purges.
  cleanupAndTrash('Cleanup & Trash'),

  /// Media, audio, document, downloads, and rule-based filing moves.
  mediaAndSorting('Sorting & Moves'),

  /// System and application updates plus post-update cleanup.
  updates('Updates'),

  /// Scheduled and headless automation runs.
  automation('Automation');

  const ActivityCategory(this.label);

  /// Display label for the category.
  final String label;
}

/// Filter options for activity type on the Activity screen.
enum ActivityTypeFilter {
  /// Show all activity types.
  all('All'),

  /// Show only cleanup and Safe Trash actions.
  cleanupAndTrash('Cleanup & Trash'),

  /// Show only file sorting and folder moves.
  mediaAndSorting('Sorting & Moves'),

  /// Show only system/app updates.
  updates('Updates'),

  /// Show only scheduled automation runs.
  automation('Automation');

  const ActivityTypeFilter(this.label);

  /// Display label for the filter chip.
  final String label;

  /// Returns whether [category] matches this filter.
  bool matches(ActivityCategory category) {
    return switch (this) {
      ActivityTypeFilter.all => true,
      ActivityTypeFilter.cleanupAndTrash =>
        category == ActivityCategory.cleanupAndTrash,
      ActivityTypeFilter.mediaAndSorting =>
        category == ActivityCategory.mediaAndSorting,
      ActivityTypeFilter.updates => category == ActivityCategory.updates,
      ActivityTypeFilter.automation => category == ActivityCategory.automation,
    };
  }
}

/// Date range filter options for the Activity screen.
enum ActivityDateFilter {
  /// All recorded history.
  allTime('All time'),

  /// Actions from today (local calendar day).
  today('Today'),

  /// Actions within the last 7 days.
  last7Days('Last 7 days'),

  /// Actions within the last 30 days.
  last30Days('Last 30 days');

  const ActivityDateFilter(this.label);

  /// Display label for the dropdown.
  final String label;
}

/// Human-readable representation of an [ActionLogEntry] for the Activity screen.
class ActivityItem {
  /// Creates an [ActivityItem].
  const ActivityItem({
    required this.id,
    required this.actionType,
    required this.category,
    required this.title,
    required this.subtitle,
    required this.targetPath,
    required this.destinationPath,
    required this.bytesAffected,
    required this.status,
    required this.createdAt,
    required this.undoneAt,
    required this.canUndo,
    required this.undoData,
  });

  /// Database ID of the underlying `action_log` row.
  final int id;

  /// Raw `action_type` stored in the database.
  final String actionType;

  /// Categorized bucket for filtering.
  final ActivityCategory category;

  /// Short human-readable title describing the action.
  final String title;

  /// Secondary details (paths, counts, or summary).
  final String subtitle;

  /// Primary path or task identifier affected.
  final String targetPath;

  /// Optional destination or holding path.
  final String? destinationPath;

  /// Bytes freed or moved, when known.
  final int bytesAffected;

  /// Current status (`applied`, `undone`, `failed`, etc.).
  final ActionLogStatus status;

  /// UTC timestamp when the action occurred.
  final DateTime createdAt;

  /// UTC timestamp when the action was undone, if applicable.
  final DateTime? undoneAt;

  /// Whether this action can currently be undone safely.
  final bool canUndo;

  /// Raw JSON `undo_data` from `action_log`.
  final String undoData;
}

/// Developer-focused 7-day summary of space recovered, repositories needing
/// attention, and available toolchain/dependency updates.
class DeveloperWeeklyReport {
  /// Creates a [DeveloperWeeklyReport].
  const DeveloperWeeklyReport({
    this.spaceRecoveredBytes = 0,
    this.reposNeedingAttentionCount = 0,
    this.updatesAvailableCount = 0,
    this.unpushedReposCount = 0,
    this.advisoryProjectsCount = 0,
    this.toolchainUpdatesCount = 0,
    this.outdatedDepsCount = 0,
  });

  /// Empty report used as a default when developer data is not yet available.
  static const DeveloperWeeklyReport empty = DeveloperWeeklyReport();

  /// Total bytes recovered from developer caches, build outputs, and Docker over 7 days.
  final int spaceRecoveredBytes;

  /// Number of repositories needing attention (dirty, unpushed, or advisories).
  final int reposNeedingAttentionCount;

  /// Total developer toolchain and dependency updates available.
  final int updatesAvailableCount;

  /// Repositories with unpushed commits.
  final int unpushedReposCount;

  /// Projects with security advisories.
  final int advisoryProjectsCount;

  /// Pending developer toolchain updates (Flutter, Node, Rust, global CLIs).
  final int toolchainUpdatesCount;

  /// Outdated project dependencies across inspected repositories.
  final int outdatedDepsCount;
}

/// Summary of the past 7 days of Storage Keeper activity.
class WeeklyReportSummary {
  /// Creates a [WeeklyReportSummary].
  const WeeklyReportSummary({
    required this.periodStart,
    required this.periodEnd,
    required this.spaceRecoveredBytes,
    required this.itemsSortedCount,
    required this.updatesInstalledCount,
    required this.totalActionsCount,
    this.potentialSavingsBytes = 0,
    this.heldInRecoveryBytes = 0,
    this.developerReport = DeveloperWeeklyReport.empty,
  });

  /// Start of the 7-day reporting window (UTC).
  final DateTime periodStart;

  /// End of the 7-day reporting window (UTC).
  final DateTime periodEnd;

  /// Total bytes actually freed on disk via permanent clearing, Docker clean,
  /// or post-update cleanup in the 7-day window.
  final int spaceRecoveredBytes;

  /// Space that could be recovered from pending suggestions, if known.
  final int potentialSavingsBytes;

  /// Space currently held in Recovery (still occupying disk space).
  final int heldInRecoveryBytes;

  /// Total files sorted/moved into organized folders.
  final int itemsSortedCount;

  /// Total updates installed across APT, Snap, and Flatpak.
  final int updatesInstalledCount;

  /// Total applied actions recorded in the 7-day window.
  final int totalActionsCount;

  /// Developer-specific 7-day report (space recovered, repos needing attention, updates available).
  final DeveloperWeeklyReport developerReport;
}

/// Result of attempting to undo an [ActivityItem].
class ActivityUndoResult {
  /// Creates an [ActivityUndoResult].
  const ActivityUndoResult({
    required this.success,
    required this.message,
  });

  /// Whether the undo operation succeeded.
  final bool success;

  /// Human-readable status or error message.
  final String message;
}
