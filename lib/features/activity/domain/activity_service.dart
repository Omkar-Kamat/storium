import 'activity_models.dart';

/// Contract for querying app activity, generating the weekly report, and
/// undoing past actions safely.
abstract interface class ActivityService {
  /// Loads recent activity items matching [typeFilter] and [dateFilter].
  Future<List<ActivityItem>> loadActivities({
    ActivityTypeFilter typeFilter = ActivityTypeFilter.all,
    ActivityDateFilter dateFilter = ActivityDateFilter.allTime,
    int limit = 250,
  });

  /// Computes the 7-day [WeeklyReportSummary] ending at [asOf] (defaults to now).
  Future<WeeklyReportSummary> getWeeklyReport({DateTime? asOf});

  /// Safely undoes [item] if possible and marks it undone in `action_log`.
  Future<ActivityUndoResult> undoActivity(ActivityItem item);

  /// Safely undoes multiple undoable [items] in batch (`OPS-06`).
  Future<BatchUndoResult> batchUndo(List<ActivityItem> items);
}
