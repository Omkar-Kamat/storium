import 'package:flutter/foundation.dart';

import '../../../core/database/models/storage_snapshot_record.dart';
import '../domain/snapshot_retention_policy.dart';
import '../domain/storage_timeline_models.dart';
import '../domain/storage_timeline_service.dart';

/// State controller for the "Where did my free space go?" Storage Timeline
/// (SNP-01 to SNP-06).
class StorageTimelineController extends ChangeNotifier {
  /// Creates a [StorageTimelineController].
  StorageTimelineController({
    required StorageTimelineService service,
    Future<void> Function()? onStartRecording,
  }) : this._internal(
         service: service,
         onStartRecording: onStartRecording,
       );

  StorageTimelineController._internal({
    required this._service,
    this._onStartRecording,
  });

  final StorageTimelineService _service;
  final Future<void> Function()? _onStartRecording;

  TimelinePeriod _period = TimelinePeriod.days7;
  String? _selectedVolumeKey;
  String? _baselineSnapshotKey;
  String? _currentSnapshotKey;
  StorageTimelineReport? _report;
  SnapshotRetentionPolicy _retentionPolicy = const SnapshotRetentionPolicy();
  bool _isLoading = false;
  bool _isRecording = false;
  bool _isApplyingRetention = false;
  bool _hasAutoStartedRecording = false;
  String? _errorMessage;
  String? _statusMessage;

  /// Currently selected comparison window preset (7, 30, or 90 days).
  TimelinePeriod get period => _period;

  /// Explicitly selected volume key, or `null` for the default/most recent.
  String? get selectedVolumeKey =>
      _selectedVolumeKey ?? _report?.selectedVolumeKey;

  /// Explicitly selected baseline snapshot key, or `null` for preset mode.
  String? get baselineSnapshotKey =>
      _baselineSnapshotKey ?? _report?.baselineSnapshot?.snapshotKey;

  /// Explicitly selected target snapshot key, or `null` for preset mode.
  String? get currentSnapshotKey =>
      _currentSnapshotKey ?? _report?.currentSnapshot?.snapshotKey;

  /// Latest loaded timeline report, or `null` before first load.
  StorageTimelineReport? get report => _report;

  /// Active snapshot retention & aggregation policy (SNP-06).
  SnapshotRetentionPolicy get retentionPolicy => _retentionPolicy;

  /// Whether the report is currently loading.
  bool get isLoading => _isLoading;

  /// Whether a baseline/new snapshot scan is currently recording.
  bool get isRecording => _isRecording;

  /// Whether manual compaction/pruning is currently running.
  bool get isApplyingRetention => _isApplyingRetention;

  /// Non-fatal error message for display.
  String? get errorMessage => _errorMessage;

  /// Transient status message (e.g. after manual retention compaction).
  String? get statusMessage => _statusMessage;

  /// Loads the timeline report and retention policy.
  Future<void> load({bool autoRecordIfEmpty = true}) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final results = await Future.wait<Object?>([
        _service.loadReport(
          _period,
          volumeKey: _selectedVolumeKey,
          baselineSnapshotKey: _baselineSnapshotKey,
          currentSnapshotKey: _currentSnapshotKey,
        ),
        _service.getRetentionPolicy(),
      ]);
      final loaded = results[0]! as StorageTimelineReport;
      _retentionPolicy = results[1]! as SnapshotRetentionPolicy;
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

  /// Switches the comparison period preset (7, 30, or 90 days) and clears any
  /// custom snapshot pair selection.
  Future<void> setPeriod(TimelinePeriod nextPeriod) async {
    _period = nextPeriod;
    _baselineSnapshotKey = null;
    _currentSnapshotKey = null;
    await load(autoRecordIfEmpty: false);
  }

  /// Switches the active volume and resets custom snapshot pair selection
  /// (SNP-02).
  Future<void> selectVolume(String volumeKey) async {
    if (volumeKey == _selectedVolumeKey) {
      return;
    }
    _selectedVolumeKey = volumeKey;
    _baselineSnapshotKey = null;
    _currentSnapshotKey = null;
    await load(autoRecordIfEmpty: false);
  }

  /// Compares any two explicit snapshots on the active volume (SNP-02).
  Future<void> selectSnapshotPair({
    required String baselineKey,
    required String currentKey,
  }) async {
    if (baselineKey == currentKey) {
      return;
    }
    _baselineSnapshotKey = baselineKey;
    _currentSnapshotKey = currentKey;
    await load(autoRecordIfEmpty: false);
  }

  /// Updates the snapshot retention & aggregation policy (SNP-06).
  Future<void> updateRetentionPolicy(SnapshotRetentionPolicy policy) async {
    _retentionPolicy = policy;
    _statusMessage = null;
    notifyListeners();
    try {
      await _service.updateRetentionPolicy(policy);
    } catch (error) {
      _errorMessage = 'Could not save retention settings: $error';
      notifyListeners();
    }
  }

  /// Immediately compacts expired detailed snapshots and prunes expired
  /// aggregate snapshots (SNP-06).
  Future<SnapshotRetentionResult?> applyRetentionNow() async {
    if (_isApplyingRetention) {
      return null;
    }
    _isApplyingRetention = true;
    _errorMessage = null;
    _statusMessage = null;
    notifyListeners();

    try {
      final result = await _service.applyRetentionNow();
      _statusMessage =
          'Compacted ${result.compactedCount} snapshot(s) to aggregate-only '
          'and pruned ${result.prunedCount} expired snapshot(s).';
      _report = await _service.loadReport(
        _period,
        volumeKey: _selectedVolumeKey,
        baselineSnapshotKey: _baselineSnapshotKey,
        currentSnapshotKey: _currentSnapshotKey,
      );
      return result;
    } catch (error) {
      _errorMessage = 'Could not compact snapshot history: $error';
      return null;
    } finally {
      _isApplyingRetention = false;
      notifyListeners();
    }
  }

  /// Triggers a background storage scan to record a fresh snapshot.
  Future<void> startRecording() async {
    if (_isRecording || _onStartRecording == null) {
      return;
    }
    _isRecording = true;
    _errorMessage = null;
    _statusMessage = null;
    notifyListeners();

    try {
      await _onStartRecording();
      _report = await _service.loadReport(
        _period,
        volumeKey: _selectedVolumeKey,
        baselineSnapshotKey: _baselineSnapshotKey,
        currentSnapshotKey: _currentSnapshotKey,
      );
    } catch (error) {
      _errorMessage = 'Could not record storage snapshot: $error';
    } finally {
      _isRecording = false;
      notifyListeners();
    }
  }
}
