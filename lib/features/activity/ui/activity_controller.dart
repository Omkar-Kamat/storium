import 'package:flutter/foundation.dart';

import '../domain/activity_models.dart';
import '../domain/activity_service.dart';

/// Controller for the Activity & Weekly Report screen.
class ActivityController extends ChangeNotifier {
  /// Creates an [ActivityController].
  ActivityController({required this._service});

  final ActivityService _service;

  List<ActivityItem> _items = const <ActivityItem>[];
  List<ActivityItem> _autoCareHistory = const <ActivityItem>[];
  WeeklyReportSummary? _weeklyReport;
  ActivityTypeFilter _typeFilter = ActivityTypeFilter.all;
  ActivityDateFilter _dateFilter = ActivityDateFilter.allTime;
  bool _isLoading = false;
  int? _undoingId;
  String? _statusMessage;
  String? _errorMessage;
  bool _hasLoaded = false;

  /// Filtered list of activity items.
  List<ActivityItem> get items => _items;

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

  /// ID of the activity currently being undone, if any.
  int? get undoingId => _undoingId;

  /// Latest status message (e.g. after undo).
  String? get statusMessage => _statusMessage;

  /// Latest error message, if any.
  String? get errorMessage => _errorMessage;

  /// Whether initial load has completed at least once.
  bool get hasLoaded => _hasLoaded;

  /// Loads activities and weekly report if not yet loaded.
  Future<void> initialize() async {
    if (_hasLoaded || _isLoading) {
      return;
    }
    await refresh();
  }

  /// Reloads both the weekly report and filtered activity list.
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
      _items = results[0] as List<ActivityItem>;
      _weeklyReport = results[1] as WeeklyReportSummary;
      if (_typeFilter == ActivityTypeFilter.all &&
          _dateFilter == ActivityDateFilter.allTime) {
        _autoCareHistory = _items
            .where((item) => item.actionType == 'auto_care_run')
            .take(3)
            .toList(growable: false);
      } else {
        final autoItems = _items
            .where((item) => item.actionType == 'auto_care_run')
            .take(3)
            .toList(growable: false);
        if (autoItems.isNotEmpty) {
          _autoCareHistory = autoItems;
        }
      }
      _hasLoaded = true;
    } catch (error) {
      _errorMessage = 'Could not load activity: $error';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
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

  /// Attempts to undo [item] and refreshes the list and weekly report.
  Future<void> undo(ActivityItem item) async {
    if (_undoingId != null || !item.canUndo) {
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
      } else {
        _errorMessage = result.message;
      }
      await refresh();
    } finally {
      _undoingId = null;
      notifyListeners();
    }
  }

  /// Clears transient status/error banners.
  void clearMessages() {
    _statusMessage = null;
    _errorMessage = null;
    notifyListeners();
  }
}
