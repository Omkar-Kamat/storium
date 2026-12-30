import 'dart:async';

import 'package:flutter/foundation.dart';

import '../domain/external_drive_models.dart';
import '../domain/external_drive_service.dart';

/// State controller for connected external drives, persistent drive profiles,
/// offline catalogues, safe eject, forget drive, and disconnect-safe guards
/// (`DRV-01`–`DRV-10`).
class ExternalDrivesController extends ChangeNotifier {
  /// Creates an [ExternalDrivesController].
  ExternalDrivesController({
    required this._service,
  });

  final ExternalDriveService _service;

  StreamSubscription<List<ExternalDrive>>? _subscription;
  List<ExternalDrive> _drives = const <ExternalDrive>[];
  List<DriveProfile> _profiles = const <DriveProfile>[];
  ExternalDrive? _activeDrive;
  String? _disconnectedWarning;
  String? _statusMessage;
  bool _isLoading = false;
  bool _isMutating = false;
  bool _hasLoaded = false;

  /// Currently connected external drives.
  List<ExternalDrive> get drives => _drives;

  /// All known drive profiles (online and offline).
  List<DriveProfile> get profiles => _profiles;

  /// Known drive profiles that are currently disconnected (`DRV-04`, `DRV-05`).
  List<DriveProfile> get offlineProfiles =>
      _profiles.where((p) => !p.isOnline).toList(growable: false);

  /// Drive currently selected for analysis or organising, if any.
  ExternalDrive? get activeDrive => _activeDrive;

  /// Non-null when the [activeDrive] disconnected or mismatched mid-operation.
  String? get disconnectedWarning => _disconnectedWarning;

  /// Latest status feedback from eject, reconcile, or forget actions.
  String? get statusMessage => _statusMessage;

  /// Whether drives are currently refreshing.
  bool get isLoading => _isLoading;

  /// Whether an eject, reconcile, or forget action is in progress.
  bool get isMutating => _isMutating;

  /// Whether initial load has completed.
  bool get hasLoaded => _hasLoaded;

  /// Loads connected drives and profiles, and starts watching for events.
  Future<void> initialize() async {
    if (_hasLoaded || _isLoading) {
      return;
    }
    await refresh();
    _subscription ??= _service.watchDrives().listen(_onDrivesUpdated);
  }

  /// Refreshes connected drives and known profiles on demand.
  Future<void> refresh() async {
    _isLoading = true;
    notifyListeners();
    try {
      final list = await _service.listConnectedDrives();
      _applyDriveList(list);
      _profiles = List<DriveProfile>.unmodifiable(
        await _service.listDriveProfiles(),
      );
      _hasLoaded = true;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Returns the profile for [drive], if available.
  DriveProfile? profileForDrive(ExternalDrive drive) {
    final key = drive.volumeKey;
    if (key != null) {
      for (final p in _profiles) {
        if (p.volumeKey == key) {
          return p;
        }
      }
    }
    for (final p in _profiles) {
      if (p.lastMountPath == drive.mountPath) {
        return p;
      }
    }
    return null;
  }

  /// Marks [drive] as the active drive being analysed or organised.
  void setActiveDrive(ExternalDrive drive) {
    _activeDrive = drive;
    _disconnectedWarning = drive.hasIdentityMismatch
        ? (drive.mismatchReason ??
            '${drive.label} identity mismatch — changes are blocked.')
        : null;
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

  /// Clears the latest [statusMessage].
  void clearStatusMessage() {
    if (_statusMessage == null) {
      return;
    }
    _statusMessage = null;
    notifyListeners();
  }

  /// Verifies that the active external drive (if any) is still mounted and
  /// matches its expected identity (`DRV-06`).
  Future<bool> verifyActiveDriveConnected({bool requireWritable = false}) async {
    final active = _activeDrive;
    if (active == null) {
      return true;
    }
    final check = await _service.verifyDriveForPath(
      active.mountPath,
      expectedVolumeKey: active.volumeKey,
      requireWritable: requireWritable,
    );
    if (!check.isAvailable) {
      final detail = check.reason ??
          'Reconnect the drive or return to your Home folder.';
      _disconnectedWarning =
          '${active.label} — operation paused safely. $detail';
      notifyListeners();
      return false;
    }
    return true;
  }

  /// Updates per-drive scan preferences and exclusions (`DRV-02`).
  Future<DriveProfile?> updateScanPreferences(
    String volumeKey,
    DriveScanPreferences preferences,
  ) async {
    _isMutating = true;
    _statusMessage = null;
    notifyListeners();
    try {
      final updated = await _service.updateScanPreferences(
        volumeKey,
        preferences,
      );
      _profiles = List<DriveProfile>.unmodifiable(
        await _service.listDriveProfiles(),
      );
      _statusMessage = 'Drive scan settings saved.';
      return updated;
    } finally {
      _isMutating = false;
      notifyListeners();
    }
  }

  /// Reconciles changes for [volumeKey] (`DRV-08`).
  Future<DriveReconcileResult> reconcileDrive(String volumeKey) async {
    _isMutating = true;
    _statusMessage = null;
    notifyListeners();
    try {
      final result = await _service.reconcileDrive(volumeKey);
      _profiles = List<DriveProfile>.unmodifiable(
        await _service.listDriveProfiles(),
      );
      _statusMessage = result.message;
      return result;
    } finally {
      _isMutating = false;
      notifyListeners();
    }
  }

  /// Safely unmounts and ejects [drive] (`DRV-09`).
  Future<DriveEjectResult> safeEjectDrive(ExternalDrive drive) async {
    final key = drive.volumeKey ?? drive.mountPath;
    _isMutating = true;
    _statusMessage = null;
    notifyListeners();
    try {
      final result = await _service.safeEjectDrive(key);
      _statusMessage = result.message;
      if (result.succeeded) {
        if (_activeDrive?.mountPath == drive.mountPath ||
            (_activeDrive?.volumeKey != null &&
                _activeDrive?.volumeKey == drive.volumeKey)) {
          _activeDrive = null;
          _disconnectedWarning = null;
        }
        final list = await _service.listConnectedDrives();
        _applyDriveList(list);
        _profiles = List<DriveProfile>.unmodifiable(
          await _service.listDriveProfiles(),
        );
      }
      return result;
    } finally {
      _isMutating = false;
      notifyListeners();
    }
  }

  /// Forgets a drive profile and removes its offline catalogue (`DRV-10`).
  Future<DriveForgetResult> forgetDrive(String volumeKey) async {
    _isMutating = true;
    _statusMessage = null;
    notifyListeners();
    try {
      final result = await _service.forgetDrive(volumeKey);
      _statusMessage = result.message;
      if (result.succeeded) {
        if (_activeDrive?.volumeKey == volumeKey) {
          _activeDrive = null;
          _disconnectedWarning = null;
        }
        _profiles = List<DriveProfile>.unmodifiable(
          await _service.listDriveProfiles(),
        );
      }
      return result;
    } finally {
      _isMutating = false;
      notifyListeners();
    }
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
    unawaited(_refreshProfilesQuietly());
    notifyListeners();
  }

  Future<void> _refreshProfilesQuietly() async {
    try {
      _profiles = List<DriveProfile>.unmodifiable(
        await _service.listDriveProfiles(),
      );
      notifyListeners();
    } catch (_) {
      // Non-fatal profile refresh failure.
    }
  }

  void _applyDriveList(List<ExternalDrive> updated) {
    _drives = List<ExternalDrive>.unmodifiable(updated);
    final active = _activeDrive;
    if (active != null) {
      ExternalDrive? match;
      for (final d in updated) {
        if (active.volumeKey != null && d.volumeKey == active.volumeKey) {
          match = d;
          break;
        }
        if (d.mountPath == active.mountPath) {
          match = d;
          break;
        }
      }
      if (match == null) {
        _disconnectedWarning =
            '${active.label} disconnected — operation paused safely. '
            'Reconnect the drive or return to your Home folder.';
      } else if (match.hasIdentityMismatch) {
        _disconnectedWarning = match.mismatchReason ??
            '${active.label} identity mismatch — changes are blocked.';
      } else {
        _activeDrive = match;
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
