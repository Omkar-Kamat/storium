import 'package:flutter/foundation.dart';

import '../domain/storage_timeline_models.dart';
import '../domain/storage_timeline_service.dart';

/// State controller for the "Where did my free space go?" Storage Timeline.
class StorageTimelineController extends ChangeNotifier {
  /// Creates a [StorageTimelineController].
  StorageTimelineController({
    required this._service,
    this._onStartRecording,
  });

  final StorageTimelineService _service;
  final Future<void> Function()? _onStartRecording;

  TimelinePeriod _period = TimelinePeriod.days7;
  StorageTimelineReport? _report;
  bool _isLoading = false;
  bool _isRecording = false;
  bool _hasAutoStartedRecording = false;
  String? _errorMessage;

  /// Currently selected comparison window (7, 30, or 90 days).
  TimelinePeriod get period => _period;

  /// Latest loaded timeline report, or `null` before first load.
  StorageTimelineReport? get report => _report;

  /// Whether the report is currently loading.
  bool get isLoading => _isLoading;

  /// Whether a baseline/new snapshot scan is currently recording.
  bool get isRecording => _isRecording;

  /// Non-fatal error message for display.
  String? get errorMessage => _errorMessage;

  /// Loads the timeline report for [period].
  ///
  /// When [autoRecordIfEmpty] is `true` and no snapshots exist yet, starts
  /// recording the first snapshot automatically if a recorder callback is
  /// available.
  Future<void> load({bool autoRecordIfEmpty = true}) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final loaded = await _service.loadReport(_period);
      _report = loaded;
      _isLoading = false;
      notifyListeners();

      if (autoRecordIfEmpty &&
          loaded.historyStatus == TimelineHistoryStatus.none &&
          _onStartRecording != null &&
          !_hasAutoStartedRecording &&
          !_isRecording) {
        _hasAutoStartedRecording = true;
        await startRecording();
      }
    } catch (error) {
      _errorMessage = 'Could not load storage history: $error';
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Switches the comparison period (7, 30, or 90 days) and reloads.
  Future<void> setPeriod(TimelinePeriod nextPeriod) async {
    if (nextPeriod == _period && _report != null) {
      return;
    }
    _period = nextPeriod;
    await load(autoRecordIfEmpty: false);
  }

  /// Triggers a background storage scan to record a fresh daily snapshot.
  Future<void> startRecording() async {
    if (_isRecording || _onStartRecording == null) {
      return;
    }
    _isRecording = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await _onStartRecording();
      _report = await _service.loadReport(_period);
    } catch (error) {
      _errorMessage = 'Could not record storage snapshot: $error';
    } finally {
      _isRecording = false;
      notifyListeners();
    }
  }
}
