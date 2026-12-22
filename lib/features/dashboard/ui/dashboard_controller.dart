import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/services/notification_service.dart';
import '../../../core/utils/byte_formatter.dart';
import '../../automation/domain/automation_models.dart';
import '../../automation/domain/automation_service.dart';
import '../domain/storage_scan_models.dart';
import '../domain/storage_scanner.dart';

/// View-model coordinating cached snapshot hydration and background storage scans.
class DashboardController extends ChangeNotifier {
  /// Creates a [DashboardController] backed by an optional [StorageScanner].
  DashboardController({
    this.scanner,
    this.automationService,
    this.notificationService,
    this.lowDiskThresholdBytes = defaultLowDiskThresholdBytes,
    this.lowDiskFreeFraction = defaultLowDiskFreeFraction,
  });

  /// Default low disk space threshold in bytes (10 GiB).
  static const int defaultLowDiskThresholdBytes = 10 * 1024 * 1024 * 1024;

  /// Default low disk space threshold as a fraction of total capacity (10%).
  static const double defaultLowDiskFreeFraction = 0.10;

  /// Optional scanner used to load cached results and run background scans.
  final StorageScanner? scanner;

  /// Optional automation service used for one-click low-disk safe cleanup.
  final AutomationService? automationService;

  /// Optional desktop notification service for low disk space alerts.
  final DesktopNotificationService? notificationService;

  /// Free-byte threshold below which the low disk space alert is shown.
  final int lowDiskThresholdBytes;

  /// Free-fraction threshold below which the low disk space alert is shown.
  final double lowDiskFreeFraction;

  StorageScanSnapshot? _snapshot;
  ScanProgress? _progress;
  String? _errorMessage;
  bool _isScanning = false;
  bool _isPaused = false;
  bool _isCancelling = false;
  bool _initialized = false;
  bool _disposed = false;
  bool _lowDiskAlertDismissed = false;
  bool _isCleaningLowDisk = false;
  AutomationTaskRunResult? _lowDiskCleanResult;

  StorageScanSession? _activeSession;
  StreamSubscription<ScanProgress>? _progressSubscription;

  /// Latest storage scan snapshot (either cached or freshly scanned).
  StorageScanSnapshot? get snapshot => _snapshot;

  /// Latest live progress update while a scan is active.
  ScanProgress? get progress => _progress;

  /// Non-null when the most recent scan failed with an unexpected error.
  String? get errorMessage => _errorMessage;

  /// Whether a background scan is currently running.
  bool get isScanning => _isScanning;

  /// Whether the active background scan is paused.
  bool get isPaused => _isPaused;

  /// Whether cancellation has been requested for the active scan.
  bool get isCancelling => _isCancelling;

  /// Whether one-click low-disk safe cleanup is currently running.
  bool get isCleaningLowDisk => _isCleaningLowDisk;

  /// Result of the most recent one-click low-disk safe cleanup, if any.
  AutomationTaskRunResult? get lowDiskCleanResult => _lowDiskCleanResult;

  /// Whether the current volume is below the low disk space threshold.
  bool get isLowDiskSpace {
    if (_lowDiskAlertDismissed) {
      return false;
    }
    final volume = _snapshot?.volumeStats;
    if (volume == null || volume.totalBytes <= 0) {
      return false;
    }
    final freeFraction = volume.freeBytes / volume.totalBytes;
    return volume.freeBytes < lowDiskThresholdBytes ||
        freeFraction < lowDiskFreeFraction;
  }

  /// Dismisses the low disk space alert for the current session.
  void dismissLowDiskAlert() {
    if (_lowDiskAlertDismissed) {
      return;
    }
    _lowDiskAlertDismissed = true;
    notifyListeners();
  }

  /// Runs one-click safe junk cleanup and refreshes the storage scan.
  Future<void> runOneClickLowDiskCleanup() async {
    final auto = automationService;
    if (auto == null || _isCleaningLowDisk || _disposed) {
      return;
    }
    _isCleaningLowDisk = true;
    _errorMessage = null;
    notifyListeners();
    try {
      _lowDiskCleanResult = await auto.runOneClickLowDiskCleanup();
    } catch (error) {
      _errorMessage = 'One-click cleanup failed: $error';
    } finally {
      if (!_disposed) {
        _isCleaningLowDisk = false;
        notifyListeners();
      }
    }
    await startScan();
  }

  /// Loads cached results immediately and triggers a background refresh scan.
  Future<void> initialize() async {
    if (_initialized || _disposed || scanner == null) {
      return;
    }
    _initialized = true;

    try {
      final cached = await scanner!.loadCachedSnapshot();
      if (_disposed) {
        return;
      }
      if (cached != null) {
        _snapshot = cached;
        notifyListeners();
      }
    } catch (error) {
      if (!_disposed) {
        _errorMessage = error.toString();
        notifyListeners();
      }
    }

    await startScan();
  }

  /// Starts a background storage scan if one is not already running.
  Future<void> startScan({
    String? rootPath,
    bool forceFullRescan = false,
  }) async {
    if (_disposed || scanner == null || _isScanning) {
      return;
    }

    _isScanning = true;
    _isPaused = false;
    _isCancelling = false;
    _progress = null;
    _errorMessage = null;
    notifyListeners();

    final session = scanner!.startScan(
      rootPath: rootPath,
      forceFullRescan: forceFullRescan,
    );
    _activeSession = session;

    await _progressSubscription?.cancel();
    _progressSubscription = session.progress.listen((update) {
      if (_disposed) {
        return;
      }
      _progress = update;
      _isPaused = update.isPaused;
      notifyListeners();
    });

    try {
      final freshSnapshot = await session.result;
      if (_disposed) {
        return;
      }
      _snapshot = freshSnapshot;
      if (isLowDiskSpace && notificationService != null) {
        unawaited(
          notificationService!.notifyLowSpace(
            freeSpaceLabel: ByteFormatter.format(
              freshSnapshot.volumeStats.freeBytes,
            ),
          ),
        );
      }
    } on ScanCancelledException {
      // Preserve the existing snapshot when the user cancels a scan.
    } catch (error) {
      if (!_disposed) {
        _errorMessage = error.toString();
      }
    } finally {
      final subscription = _progressSubscription;
      _progressSubscription = null;
      _activeSession = null;
      if (!_disposed) {
        _isScanning = false;
        _isPaused = false;
        _isCancelling = false;
        _progress = null;
        notifyListeners();
      }
      unawaited(subscription?.cancel());
    }
  }

  /// Pauses the currently running background scan.
  Future<void> pauseScan() async {
    final session = _activeSession;
    if (session == null || _isPaused || _isCancelling || _disposed) {
      return;
    }
    _isPaused = true;
    notifyListeners();
    await session.pause();
  }

  /// Resumes a paused background scan.
  Future<void> resumeScan() async {
    final session = _activeSession;
    if (session == null || !_isPaused || _isCancelling || _disposed) {
      return;
    }
    _isPaused = false;
    notifyListeners();
    await session.resume();
  }

  /// Requests cancellation of the currently running background scan.
  Future<void> cancelScan() async {
    final session = _activeSession;
    if (session == null || _isCancelling || _disposed) {
      return;
    }
    _isCancelling = true;
    notifyListeners();
    await session.cancel();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_progressSubscription?.cancel());
    if (!_isPaused) {
      unawaited(_activeSession?.cancel());
    }
    super.dispose();
  }
}
