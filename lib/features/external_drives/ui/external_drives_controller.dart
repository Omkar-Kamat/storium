import 'dart:async';

import 'package:flutter/foundation.dart';

import '../domain/external_drive_models.dart';
import '../domain/external_drive_service.dart';

/// State controller for connected external drives and disconnect-safe guards.
class ExternalDrivesController extends ChangeNotifier {
  /// Creates an [ExternalDrivesController].
  ExternalDrivesController({
    required this._service,
  });

  final ExternalDriveService _service;

  StreamSubscription<List<ExternalDrive>>? _subscription;
  List<ExternalDrive> _drives = const <ExternalDrive>[];
  ExternalDrive? _activeDrive;
  String? _disconnectedWarning;
  bool _isLoading = false;
  bool _hasLoaded = false;

  /// Currently connected external drives.
  List<ExternalDrive> get drives => _drives;

  /// Drive currently selected for analysis or organising, if any.
  ExternalDrive? get activeDrive => _activeDrive;

  /// Non-null when the [activeDrive] disconnected mid-operation.
  String? get disconnectedWarning => _disconnectedWarning;

  /// Whether drives are currently refreshing.
  bool get isLoading => _isLoading;

  /// Whether initial load has completed.
  bool get hasLoaded => _hasLoaded;

  /// Loads connected drives and begins watching for connect/disconnect events.
  Future<void> initialize() async {
    if (_hasLoaded || _isLoading) {
      return;
    }
    await refresh();
    _subscription ??= _service.watchDrives().listen(_onDrivesUpdated);
  }

  /// Refreshes the connected drive list on demand.
  Future<void> refresh() async {
    _isLoading = true;
    notifyListeners();
    try {
      final list = await _service.listConnectedDrives();
      _applyDriveList(list);
      _hasLoaded = true;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Marks [drive] as the active drive being analysed or organised.
  void setActiveDrive(ExternalDrive drive) {
    _activeDrive = drive;
    _disconnectedWarning = null;
    notifyListeners();
  }

  /// Clears the active drive and any disconnect warning.
  void clearActiveDrive() {
    if (_activeDrive == null && _disconnectedWarning == null) {
      return;
    }
    _activeDrive = null;
    _disconnectedWarning = null;
    notifyListeners();
  }

  /// Verifies that the active external drive (if any) is still mounted.
  ///
  /// Returns `true` if no external drive is active or if it is still connected.
  /// Returns `false` and sets [disconnectedWarning] if it disconnected.
  Future<bool> verifyActiveDriveConnected() async {
    final active = _activeDrive;
    if (active == null) {
      return true;
    }
    final check = await _service.checkMountAvailable(active.mountPath);
    if (!check.isAvailable) {
      _disconnectedWarning =
          '${active.label} disconnected — operation paused safely. '
          'Reconnect the drive or return to your Home folder.';
      notifyListeners();
      return false;
    }
    return true;
  }

  /// Marks a mid-operation disconnect for [driveLabel] when an I/O error occurs.
  void reportMidOperationDisconnect([String? driveLabel]) {
    final label = driveLabel ?? _activeDrive?.label ?? 'External drive';
    _disconnectedWarning =
        '$label disconnected — operation paused safely. '
        'Reconnect the drive or return to your Home folder.';
    notifyListeners();
  }

  void _onDrivesUpdated(List<ExternalDrive> updated) {
    _applyDriveList(updated);
    notifyListeners();
  }

  void _applyDriveList(List<ExternalDrive> updated) {
    _drives = List<ExternalDrive>.unmodifiable(updated);
    final active = _activeDrive;
    if (active != null) {
      final stillPresent = updated.any((d) => d.mountPath == active.mountPath);
      if (!stillPresent) {
        _disconnectedWarning =
            '${active.label} disconnected — operation paused safely. '
            'Reconnect the drive or return to your Home folder.';
      } else {
        // Clear warning if the user reconnected the same drive.
        _disconnectedWarning = null;
      }
    }
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    _subscription = null;
    super.dispose();
  }
}
