import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/auth/admin_session_models.dart';
import '../../../core/auth/admin_session_service.dart';
import '../../../core/operations/operation_models.dart';
import '../../../core/operations/operation_scheduler.dart';
import '../../../core/services/notification_service.dart';
import '../../../core/utils/byte_formatter.dart';
import '../../dashboard/ui/dashboard_controller.dart';
import '../../storage/ui/recovery_controller.dart';
import '../../updates/domain/update_models.dart';
import '../../updates/ui/updates_controller.dart';
import '../domain/activity_models.dart';
import '../domain/activity_service.dart';

/// Controller for the Activity Global Operation Centre, searchable & grouped
/// history, batch undo, Recovery integration, consolidated notifications, and
/// administrator session controls (`OPS-01`..`OPS-07`, `OPS-09`).
class ActivityController extends ChangeNotifier {
  /// Creates an [ActivityController].
  ActivityController({
    required this._service,
    this._operationScheduler,
    this._dashboardController,
    this._updatesController,
    this._adminSessionService,
    this._notificationFeed,
    this._recoveryController,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    _bindListeners();
  }

  final ActivityService _service;
  final OperationScheduler? _operationScheduler;
  final DashboardController? _dashboardController;
  final UpdatesController? _updatesController;
  final AdminSessionService? _adminSessionService;
  final ConsolidatedNotificationFeed? _notificationFeed;
  final RecoveryController? _recoveryController;
  final DateTime Function() _clock;

  final Map<String, OperationProgress> _latestSchedulerProgress =
      <String, OperationProgress>{};
  StreamSubscription<OperationProgress>? _schedulerProgressSub;
  StreamSubscription<OperationLogEvent>? _schedulerLogSub;
  StreamSubscription<AdminSessionStatus>? _adminStatusSub;
  StreamSubscription<List<ConsolidatedNotification>>? _notificationsSub;

  List<ActivityItem> _allLoadedItems = const <ActivityItem>[];
  List<ActivityItem> _autoCareHistory = const <ActivityItem>[];
  WeeklyReportSummary? _weeklyReport;
  ActivityTab _activeTab = ActivityTab.operationsAndHistory;
  ActivityTypeFilter _typeFilter = ActivityTypeFilter.all;
  ActivityDateFilter _dateFilter = ActivityDateFilter.allTime;
  String _searchQuery = '';
  final Set<int> _selectedHistoryIds = <int>{};
  bool _isLoading = false;
  bool _isBatchUndoing = false;
  int? _undoingId;
  String? _statusMessage;
  String? _errorMessage;
  bool _hasLoaded = false;
  bool _disposed = false;

  AdminSessionStatus _adminSessionStatus = const AdminSessionStatus(
    state: AdminSessionState.locked,
  );
  List<ConsolidatedNotification> _notifications =
      const <ConsolidatedNotification>[];

  void _bindListeners() {
    if (_operationScheduler != null) {
      _schedulerProgressSub = _operationScheduler.progressStream.listen((
        progress,
      ) {
        if (_disposed) {
          return;
        }
        if (progress.state.isTerminal) {
          _latestSchedulerProgress.remove(progress.operationId);
          if (_hasLoaded) {
            unawaited(refresh());
          }
        } else {
          _latestSchedulerProgress[progress.operationId] = progress;
        }
        notifyListeners();
      });
      _schedulerLogSub = _operationScheduler.logStream.listen((_) {
        if (!_disposed) {
          notifyListeners();
        }
      });
    }

    _dashboardController?.addListener(_onExternalControllerChanged);
    _updatesController?.addListener(_onExternalControllerChanged);
    _recoveryController?.addListener(_onExternalControllerChanged);

    if (_adminSessionService != null) {
      _adminSessionStatus = _adminSessionService.currentStatus;
      _adminStatusSub = _adminSessionService.statusStream.listen((status) {
        if (!_disposed) {
          _adminSessionStatus = status;
          notifyListeners();
        }
      });
    }

    if (_notificationFeed != null) {
      _notifications = _notificationFeed.activeNotifications;
      _notificationsSub = _notificationFeed.notificationsStream.listen((items) {
        if (!_disposed) {
          _notifications = items;
          notifyListeners();
        }
      });
    }
  }

  void _onExternalControllerChanged() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// Active top-level tab inside Activity (`Operations & History` or `Recovery`).
  ActivityTab get activeTab => _activeTab;

  /// Optional Recovery controller integrated into Activity (`OPS-05`).
  RecoveryController? get recoveryController => _recoveryController;

  /// Whether an admin session service is connected.
  bool get hasAdminSessionService => _adminSessionService != null;

  /// Current administrator session status.
  AdminSessionStatus get adminSessionStatus => _adminSessionStatus;

  /// Consolidated, actionable notifications (`OPS-09`).
  List<ConsolidatedNotification> get consolidatedNotifications =>
      _notifications;

  /// Active search query filtering operation history (`OPS-04`).
  String get searchQuery => _searchQuery;

  /// Filtered list of activity items matching filters and [searchQuery].
  List<ActivityItem> get items {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) {
      return _allLoadedItems;
    }
    return _allLoadedItems.where((item) {
      if (item.title.toLowerCase().contains(q) ||
          item.subtitle.toLowerCase().contains(q) ||
          item.targetPath.toLowerCase().contains(q) ||
          (item.destinationPath?.toLowerCase().contains(q) ?? false) ||
          item.outcomeSummary.toLowerCase().contains(q) ||
          (item.errorMessage?.toLowerCase().contains(q) ?? false)) {
        return true;
      }
      return item.affectedFiles.any((p) => p.toLowerCase().contains(q));
    }).toList(growable: false);
  }

  /// Activity items grouped by local calendar date (`OPS-04`).
  List<ActivityHistoryGroup> get groupedItems {
    final filtered = items;
    if (filtered.isEmpty) {
      return const <ActivityHistoryGroup>[];
    }

    final nowLocal = _clock().toLocal();
    final todayStart = DateTime(nowLocal.year, nowLocal.month, nowLocal.day);
    final yesterdayStart = todayStart.subtract(const Duration(days: 1));
    final weekStart = todayStart.subtract(const Duration(days: 7));

    final buckets = <String, List<ActivityItem>>{
      'Today': <ActivityItem>[],
      'Yesterday': <ActivityItem>[],
      'This week': <ActivityItem>[],
      'Earlier': <ActivityItem>[],
    };

    for (final item in filtered) {
      final local = item.createdAt.toLocal();
      final day = DateTime(local.year, local.month, local.day);
      if (!day.isBefore(todayStart)) {
        buckets['Today']!.add(item);
      } else if (!day.isBefore(yesterdayStart)) {
        buckets['Yesterday']!.add(item);
      } else if (!day.isBefore(weekStart)) {
        buckets['This week']!.add(item);
      } else {
        buckets['Earlier']!.add(item);
      }
    }

    return buckets.entries
        .where((e) => e.value.isNotEmpty)
        .map((e) => ActivityHistoryGroup(label: e.key, items: e.value))
        .toList(growable: false);
  }

  /// Selected undoable history item IDs for batch undo (`OPS-06`).
  Set<int> get selectedHistoryIds => Set<int>.unmodifiable(_selectedHistoryIds);

  /// Currently selected undoable [ActivityItem]s.
  List<ActivityItem> get selectedUndoableItems {
    return items
        .where(
          (item) => item.canUndo && _selectedHistoryIds.contains(item.id),
        )
        .toList(growable: false);
  }

  /// Number of currently visible undoable items.
  int get undoableCount => items.where((item) => item.canUndo).length;

  /// Active and queued operations across scans, cleanup, organisation, and
  /// maintenance (`OPS-01`, `OPS-02`).
  List<ActivityOperationItem> get liveOperations {
    final ops = <ActivityOperationItem>[];

    final dash = _dashboardController;
    if (dash != null && dash.isScanning) {
      final progress = dash.progress;
      final state = dash.isCancelling
          ? ActivityOperationState.cancelling
          : dash.isPaused
              ? ActivityOperationState.paused
              : ActivityOperationState.running;
      final subtitle = progress == null
          ? 'Scanning storage...'
          : '${progress.scannedFiles} files • ${ByteFormatter.format(progress.scannedBytes)}'
              '${progress.currentPath.isNotEmpty ? ' • ${progress.currentPath}' : ''}';
      ops.add(
        ActivityOperationItem(
          id: 'scan:storage',
          category: ActivityOperationCategory.scan,
          title: 'Storage index scan',
          subtitle: subtitle,
          state: state,
          completedSteps: progress?.scannedFiles ?? 0,
          supportsPause: true,
          supportsCancel: true,
          affectedPaths: progress != null && progress.currentPath.isNotEmpty
              ? <String>[progress.currentPath]
              : const <String>[],
        ),
      );
    }

    final scheduler = _operationScheduler;
    if (scheduler != null) {
      for (final snap in scheduler.activeAndQueued) {
        final live = _latestSchedulerProgress[snap.operationId];
        final state = _mapLifecycleState(snap.state);
        final totalSteps = live?.totalSteps ?? snap.totalSteps;
        final completedSteps = live?.completedSteps ?? snap.completedSteps;
        final fraction = totalSteps > 0
            ? (completedSteps / totalSteps).clamp(0.0, 1.0)
            : null;
        final bytesLabel = snap.totalBytes > 0
            ? ' (${ByteFormatter.format(live?.bytesProcessed ?? snap.bytesProcessed)} / ${ByteFormatter.format(snap.totalBytes)})'
            : '';
        final message = live?.message ?? snap.message;
        ops.add(
          ActivityOperationItem(
            id: 'op:${snap.operationId}',
            category: _mapOperationCategory(snap.kind),
            title: snap.kind.label,
            subtitle: message ??
                '$completedSteps of $totalSteps steps$bytesLabel',
            state: state,
            progress: state == ActivityOperationState.queued ? null : fraction,
            completedSteps: completedSteps,
            totalSteps: totalSteps,
            supportsPause: snap.supportsPause,
            supportsCancel: true,
            affectedPaths: snap.affectedPaths.toList(growable: false),
            errorMessage: live?.errorMessage,
          ),
        );
      }
    }

    final updates = _updatesController;
    if (updates != null) {
      if (updates.isChecking) {
        ops.add(
          const ActivityOperationItem(
            id: 'updates:check',
            category: ActivityOperationCategory.maintenance,
            title: 'Checking for system & app updates',
            subtitle: 'Inspecting APT, Snap, and Flatpak sources',
            state: ActivityOperationState.running,
          ),
        );
      }
      if (updates.isInstalling) {
        final progress = updates.installProgress;
        final fraction = progress != null && progress.totalSteps > 0
            ? (progress.completedSteps / progress.totalSteps).clamp(0.0, 1.0)
            : null;
        ops.add(
          ActivityOperationItem(
            id: 'updates:install',
            category: ActivityOperationCategory.maintenance,
            title: progress?.stepLabel ?? 'Installing updates',
            subtitle: progress != null
                ? '${progress.completedSteps} of ${progress.totalSteps} steps'
                : 'Applying selected maintenance updates',
            state: ActivityOperationState.running,
            progress: fraction,
            completedSteps: progress?.completedSteps ?? 0,
            totalSteps: progress?.totalSteps ?? 0,
          ),
        );
      }
      if (updates.isRunningCleanup) {
        ops.add(
          const ActivityOperationItem(
            id: 'updates:cleanup',
            category: ActivityOperationCategory.maintenance,
            title: 'Post-update system cleanup',
            subtitle: 'Removing obsolete packages and caches',
            state: ActivityOperationState.running,
          ),
        );
      }
    }

    return ops;
  }

  /// Recent terminal operation outcomes and errors from [OperationScheduler],
  /// [DashboardController], and [UpdatesController] (`OPS-07`).
  List<ActivityOperationItem> get recentOperationOutcomes {
    final outcomes = <ActivityOperationItem>[];

    final scheduler = _operationScheduler;
    if (scheduler != null) {
      final seenOpIds = <String>{};
      for (final log in scheduler.recentLogs.reversed) {
        if (!log.state.isTerminal) {
          continue;
        }
        if (!seenOpIds.add(log.operationId)) {
          continue;
        }
        outcomes.add(
          ActivityOperationItem(
            id: 'outcome:${log.operationId}',
            category: _mapOperationCategory(log.kind),
            title: log.kind.label,
            subtitle: log.message,
            state: _mapLifecycleState(log.state),
            affectedPaths: log.path != null ? <String>[log.path!] : const <String>[],
            errorMessage: log.severity == OperationLogSeverity.error
                ? log.message
                : null,
            outcomeSummary: log.message,
            timestampUtc: log.timestampUtc,
          ),
        );
        if (outcomes.length >= 6) {
          break;
        }
      }
    }

    final dashError = _dashboardController?.errorMessage;
    if (dashError != null && dashError.isNotEmpty) {
      outcomes.add(
        ActivityOperationItem(
          id: 'outcome:scan_error',
          category: ActivityOperationCategory.scan,
          title: 'Storage scan error',
          subtitle: dashError,
          state: ActivityOperationState.failed,
          errorMessage: dashError,
          outcomeSummary: dashError,
        ),
      );
    }

    final installResult = _updatesController?.lastInstallResult;
    if (installResult != null) {
      final summary = installResult.errorMessage ??
          '${installResult.succeededIds.length} updated, ${installResult.failedIds.length} failed.';
      outcomes.add(
        ActivityOperationItem(
          id: 'outcome:updates_install',
          category: ActivityOperationCategory.maintenance,
          title: 'Update installation',
          subtitle: summary,
          state: installResult.outcome == UpdateHistoryOutcome.failed
              ? ActivityOperationState.failed
              : installResult.outcome == UpdateHistoryOutcome.cancelled
                  ? ActivityOperationState.cancelled
                  : ActivityOperationState.completed,
          errorMessage: installResult.errorMessage,
          outcomeSummary: summary,
        ),
      );
    }

    return outcomes;
  }

  /// Short recent Auto Care history (up to 3 most recent runs).
  List<ActivityItem> get autoCareHistory => _autoCareHistory;

  /// 7-day weekly report summary, or `null` before first load.
  WeeklyReportSummary? get weeklyReport => _weeklyReport;

  /// Active type filter.
  ActivityTypeFilter get typeFilter => _typeFilter;

  /// Active date range filter.
  ActivityDateFilter get dateFilter => _dateFilter;

  /// Whether activities are currently loading.
  bool get isLoading => _isLoading;

  /// Whether a batch undo is currently running.
  bool get isBatchUndoing => _isBatchUndoing;

  /// ID of the activity currently being undone, if any.
  int? get undoingId => _undoingId;

  /// Latest status message (e.g. after undo).
  String? get statusMessage => _statusMessage;

  /// Latest error message, if any.
  String? get errorMessage => _errorMessage;

  /// Whether initial load has completed at least once.
  bool get hasLoaded => _hasLoaded;

  /// Switches the active Activity tab (`Operations & History` vs `Recovery`).
  void setActiveTab(ActivityTab tab) {
    if (_activeTab == tab) {
      return;
    }
    _activeTab = tab;
    if (tab == ActivityTab.recovery && _recoveryController != null) {
      unawaited(_recoveryController.load());
    }
    notifyListeners();
  }

  /// Loads activities and weekly report if not yet loaded.
  Future<void> initialize() async {
    if (_hasLoaded || _isLoading) {
      return;
    }
    await refresh();
  }

  /// Reloads the weekly report, filtered activity list, and Recovery stats.
  Future<void> refresh() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final results = await Future.wait<Object>(<Future<Object>>[
        _service.loadActivities(
          typeFilter: _typeFilter,
          dateFilter: _dateFilter,
        ),
        _service.getWeeklyReport(),
      ]);
      _allLoadedItems = results[0] as List<ActivityItem>;
      _weeklyReport = results[1] as WeeklyReportSummary;
      _pruneHistorySelection();
      if (_typeFilter == ActivityTypeFilter.all &&
          _dateFilter == ActivityDateFilter.allTime) {
        _autoCareHistory = _allLoadedItems
            .where((item) => item.actionType == 'auto_care_run')
            .take(3)
            .toList(growable: false);
      } else {
        final autoItems = _allLoadedItems
            .where((item) => item.actionType == 'auto_care_run')
            .take(3)
            .toList(growable: false);
        if (autoItems.isNotEmpty) {
          _autoCareHistory = autoItems;
        }
      }
      if (_recoveryController != null) {
        unawaited(_recoveryController.load());
      }
      _hasLoaded = true;
    } catch (error) {
      _errorMessage = 'Could not load activity: $error';
    } finally {
      _isLoading = false;
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  /// Updates the search query filtering operation history (`OPS-04`).
  void setSearchQuery(String query) {
    if (_searchQuery == query) {
      return;
    }
    _searchQuery = query;
    _pruneHistorySelection();
    notifyListeners();
  }

  /// Updates the type filter and reloads matching items.
  Future<void> setTypeFilter(ActivityTypeFilter filter) async {
    if (_typeFilter == filter) {
      return;
    }
    _typeFilter = filter;
    _statusMessage = null;
    await refresh();
  }

  /// Updates the date filter and reloads matching items.
  Future<void> setDateFilter(ActivityDateFilter filter) async {
    if (_dateFilter == filter) {
      return;
    }
    _dateFilter = filter;
    _statusMessage = null;
    await refresh();
  }

  /// Toggles selection of an undoable history item for batch undo.
  void toggleHistorySelection(int id) {
    if (_selectedHistoryIds.contains(id)) {
      _selectedHistoryIds.remove(id);
    } else {
      _selectedHistoryIds.add(id);
    }
    notifyListeners();
  }

  /// Selects all currently visible undoable history items.
  void selectAllUndoable() {
    for (final item in items) {
      if (item.canUndo) {
        _selectedHistoryIds.add(item.id);
      }
    }
    notifyListeners();
  }

  /// Clears selected history items.
  void clearHistorySelection() {
    if (_selectedHistoryIds.isEmpty) {
      return;
    }
    _selectedHistoryIds.clear();
    notifyListeners();
  }

  /// Attempts to undo [item] and refreshes the list and weekly report.
  Future<void> undo(ActivityItem item) async {
    if (_undoingId != null || _isBatchUndoing || !item.canUndo) {
      return;
    }
    _undoingId = item.id;
    _statusMessage = null;
    _errorMessage = null;
    notifyListeners();

    try {
      final result = await _service.undoActivity(item);
      if (result.success) {
        _statusMessage = result.message;
        _selectedHistoryIds.remove(item.id);
      } else {
        _errorMessage = result.message;
      }
      await refresh();
    } finally {
      _undoingId = null;
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  /// Undoes all currently selected undoable history items in batch (`OPS-06`).
  Future<BatchUndoResult?> batchUndoSelected() async {
    final selected = selectedUndoableItems;
    if (selected.isEmpty || _isBatchUndoing || _undoingId != null) {
      return null;
    }
    _isBatchUndoing = true;
    _statusMessage = null;
    _errorMessage = null;
    notifyListeners();

    try {
      final result = await _service.batchUndo(selected);
      if (result.succeededCount > 0) {
        _statusMessage = result.message;
      }
      if (result.failedCount > 0) {
        _errorMessage = result.failures.isNotEmpty
            ? result.failures.first
            : result.message;
      }
      _selectedHistoryIds.clear();
      await refresh();
      return result;
    } catch (error) {
      _errorMessage = 'Batch undo failed: $error';
      return null;
    } finally {
      _isBatchUndoing = false;
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  /// Pauses a live operation if supported (`OPS-02`).
  Future<void> pauseOperation(ActivityOperationItem op) async {
    if (!op.supportsPause) {
      return;
    }
    if (op.id == 'scan:storage') {
      await _dashboardController?.pauseScan();
      return;
    }
    if (op.id.startsWith('op:')) {
      await _operationScheduler?.pauseOperation(op.id.substring(3));
    }
  }

  /// Resumes a paused operation if supported (`OPS-02`).
  Future<void> resumeOperation(ActivityOperationItem op) async {
    if (!op.supportsPause) {
      return;
    }
    if (op.id == 'scan:storage') {
      await _dashboardController?.resumeScan();
      return;
    }
    if (op.id.startsWith('op:')) {
      await _operationScheduler?.resumeOperation(op.id.substring(3));
    }
  }

  /// Cancels an active or queued operation safely (`OPS-02`).
  Future<void> cancelOperation(ActivityOperationItem op) async {
    if (!op.supportsCancel) {
      return;
    }
    if (op.id == 'scan:storage') {
      await _dashboardController?.cancelScan();
      return;
    }
    if (op.id.startsWith('op:')) {
      await _operationScheduler?.cancelOperation(op.id.substring(3));
    }
  }

  /// Immediately locks any active administrator session.
  Future<void> lockAdminSessionNow() async {
    await _adminSessionService?.lockNow();
  }

  /// Dismisses a consolidated notification by [id].
  void dismissNotification(String id) {
    _notificationFeed?.dismissNotification(id);
  }

  /// Clears all consolidated notifications.
  void clearNotifications() {
    _notificationFeed?.clearNotifications();
  }

  /// Clears transient status/error banners.
  void clearMessages() {
    _statusMessage = null;
    _errorMessage = null;
    notifyListeners();
  }

  void _pruneHistorySelection() {
    final validUndoableIds = items
        .where((item) => item.canUndo)
        .map((item) => item.id)
        .toSet();
    _selectedHistoryIds.removeWhere((id) => !validUndoableIds.contains(id));
  }

  static ActivityOperationCategory _mapOperationCategory(
    PipelineOperationKind kind,
  ) {
    return switch (kind) {
      PipelineOperationKind.trash ||
      PipelineOperationKind.restore ||
      PipelineOperationKind.purge => ActivityOperationCategory.cleanup,
      PipelineOperationKind.move ||
      PipelineOperationKind.rename => ActivityOperationCategory.organisation,
      PipelineOperationKind.packageMaintenance =>
        ActivityOperationCategory.maintenance,
    };
  }

  static ActivityOperationState _mapLifecycleState(
    OperationLifecycleState state,
  ) {
    return switch (state) {
      OperationLifecycleState.queued => ActivityOperationState.queued,
      OperationLifecycleState.validating ||
      OperationLifecycleState.running => ActivityOperationState.running,
      OperationLifecycleState.paused => ActivityOperationState.paused,
      OperationLifecycleState.completed ||
      OperationLifecycleState.partiallyCompleted =>
        ActivityOperationState.completed,
      OperationLifecycleState.failed => ActivityOperationState.failed,
      OperationLifecycleState.cancelled => ActivityOperationState.cancelled,
    };
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_schedulerProgressSub?.cancel());
    unawaited(_schedulerLogSub?.cancel());
    unawaited(_adminStatusSub?.cancel());
    unawaited(_notificationsSub?.cancel());
    _dashboardController?.removeListener(_onExternalControllerChanged);
    _updatesController?.removeListener(_onExternalControllerChanged);
    _recoveryController?.removeListener(_onExternalControllerChanged);
    super.dispose();
  }
}
