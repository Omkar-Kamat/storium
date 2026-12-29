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
    this.operationId,
    this.affectedFiles = const <String>[],
    this.errorMessage,
    this.outcomeSummary = '',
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

  /// Optional shared operation identifier for batch grouping.
  final String? operationId;

  /// Paths affected by this action.
  final List<String> affectedFiles;

  /// Plain-language error message if the action failed or partially failed.
  final String? errorMessage;

  /// Plain-language summary of the actual outcome (e.g. freed vs held in Recovery).
  final String outcomeSummary;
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

/// Top-level sections inside the Activity destination (`OPS-01`, `OPS-05`).
enum ActivityTab {
  /// Global Operation Centre (live/queued tasks, consolidated notifications,
  /// weekly summary, and searchable/grouped history).
  operationsAndHistory('Operations & History'),

  /// Recovery centre (restore, batch undo, grouped history, Empty Recovery).
  recovery('Recovery');

  const ActivityTab(this.label);

  /// Display label for the tab.
  final String label;
}

/// High-level operation category in the Global Operation Centre (`OPS-01`).
enum ActivityOperationCategory {
  /// Storage index and folder scans.
  scan('Scan'),

  /// Safe Trash staging, Recovery restore, and permanent clearing.
  cleanup('Cleanup'),

  /// File sorting, Folder Targets, and bulk moves.
  organisation('Organisation'),

  /// System/app updates, post-update cleanup, and developer maintenance.
  maintenance('Maintenance');

  const ActivityOperationCategory(this.label);

  /// Display label for the category badge.
  final String label;
}

/// Lifecycle state of an operation in the Global Operation Centre (`OPS-02`).
enum ActivityOperationState {
  /// Waiting in queue (e.g. behind a conflicting or higher-priority operation).
  queued('Queued'),

  /// Actively running.
  running('Running'),

  /// Paused cooperatively at a safe boundary.
  paused('Paused'),

  /// Cancellation requested; finishing current safe step.
  cancelling('Cancelling'),

  /// Finished successfully.
  completed('Completed'),

  /// Finished with errors.
  failed('Failed'),

  /// Cancelled safely before completion.
  cancelled('Cancelled');

  const ActivityOperationState(this.label);

  /// Display label for the state badge.
  final String label;

  /// Whether this state is active or queued (not yet terminal).
  bool get isActiveOrQueued =>
      this == queued ||
      this == running ||
      this == paused ||
      this == cancelling;
}

/// Unified representation of an active, queued, or recent operation across
/// scans, cleanup, organisation, and maintenance (`OPS-01`, `OPS-02`, `OPS-07`).
class ActivityOperationItem {
  /// Creates an [ActivityOperationItem].
  const ActivityOperationItem({
    required this.id,
    required this.category,
    required this.title,
    required this.subtitle,
    required this.state,
    this.progress,
    this.completedSteps = 0,
    this.totalSteps = 0,
    this.supportsPause = false,
    this.supportsCancel = false,
    this.affectedPaths = const <String>[],
    this.errorMessage,
    this.outcomeSummary,
    this.timestampUtc,
  });

  /// Stable identifier (e.g. `scan:active`, `updates:install`, or `op:...`).
  final String id;

  /// Operation category (`scan`, `cleanup`, `organisation`, `maintenance`).
  final ActivityOperationCategory category;

  /// Short plain-language title.
  final String title;

  /// Secondary progress or queue details.
  final String subtitle;

  /// Current lifecycle state.
  final ActivityOperationState state;

  /// Normalized progress in `[0.0, 1.0]`, or `null` when indeterminate.
  final double? progress;

  /// Completed steps so far, when applicable.
  final int completedSteps;

  /// Total steps, when applicable.
  final int totalSteps;

  /// Whether Pause/Resume is supported for this operation.
  final bool supportsPause;

  /// Whether Cancel is supported for this operation.
  final bool supportsCancel;

  /// Affected file or folder paths.
  final List<String> affectedPaths;

  /// Plain-language error message, if any.
  final String? errorMessage;

  /// Actual outcome summary, if completed/cancelled/failed.
  final String? outcomeSummary;

  /// Optional timestamp of the latest update.
  final DateTime? timestampUtc;
}

/// Result of undoing multiple [ActivityItem]s in batch (`OPS-06`).
class BatchUndoResult {
  /// Creates a [BatchUndoResult].
  const BatchUndoResult({
    required this.succeededCount,
    required this.failedCount,
    required this.message,
    this.failures = const <String>[],
  });

  /// Number of items successfully undone.
  final int succeededCount;

  /// Number of items that failed to undo.
  final int failedCount;

  /// Plain-language summary message.
  final String message;

  /// Individual failure messages, if any.
  final List<String> failures;
}

/// A named date/batch group of [ActivityItem]s in grouped history (`OPS-04`).
class ActivityHistoryGroup {
  /// Creates an [ActivityHistoryGroup].
  const ActivityHistoryGroup({
    required this.label,
    required this.items,
  });

  /// Group heading (e.g. `Today`, `Yesterday`, `This week`, `Earlier`).
  final String label;

  /// Items belonging to this group in chronological order (newest first).
  final List<ActivityItem> items;
}
