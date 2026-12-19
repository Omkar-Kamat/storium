import 'dart:async';

import 'package:flutter/foundation.dart';

import '../domain/storage_scan_models.dart';
import '../domain/storage_scanner.dart';

/// View-model coordinating cached snapshot hydration and background storage scans.
class DashboardController extends ChangeNotifier {
  /// Creates a [DashboardController] backed by an optional [StorageScanner].
  DashboardController({this.scanner});

  /// Optional scanner used to load cached results and run background scans.
  final StorageScanner? scanner;

  StorageScanSnapshot? _snapshot;
  ScanProgress? _progress;
  String? _errorMessage;
  bool _isScanning = false;
  bool _isCancelling = false;
  bool _initialized = false;
  bool _disposed = false;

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

  /// Whether cancellation has been requested for the active scan.
  bool get isCancelling => _isCancelling;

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
  Future<void> startScan({String? rootPath}) async {
    if (_disposed || scanner == null || _isScanning) {
      return;
    }

    _isScanning = true;
    _isCancelling = false;
    _progress = null;
    _errorMessage = null;
    notifyListeners();

    final session = scanner!.startScan(rootPath: rootPath);
    _activeSession = session;

    await _progressSubscription?.cancel();
    _progressSubscription = session.progress.listen((update) {
      if (_disposed) {
        return;
      }
      _progress = update;
      notifyListeners();
    });

    try {
      final freshSnapshot = await session.result;
      if (_disposed) {
        return;
      }
      _snapshot = freshSnapshot;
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
        _isCancelling = false;
        _progress = null;
        notifyListeners();
      }
      unawaited(subscription?.cancel());
    }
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
    unawaited(_activeSession?.cancel());
    super.dispose();
  }
}
