import 'storage_scan_models.dart';

/// Handle to an active background storage scan supporting progress, pause/resume, and cancellation.
abstract interface class StorageScanSession {
  /// Broadcast stream of live [ScanProgress] updates from the background worker.
  Stream<ScanProgress> get progress;

  /// Completes with the final [StorageScanSnapshot] or throws [ScanCancelledException].
  Future<StorageScanSnapshot> get result;

  /// Whether the scan is currently paused.
  bool get isPaused;

  /// Requests cooperative pause of the running scan.
  Future<void> pause();

  /// Resumes a paused scan.
  Future<void> resume();

  /// Requests cooperative cancellation of the running scan.
  Future<void> cancel();
}

/// Contract for loading cached scan snapshots and running background storage scans.
abstract interface class StorageScanner {
  /// Loads the most recent cached [StorageScanSnapshot] from local storage, if any.
  Future<StorageScanSnapshot?> loadCachedSnapshot();

  /// Returns `true` if a previous scan was interrupted mid-flight and can be resumed.
  Future<bool> hasInterruptedScan({String? rootPath});

  /// Clears any saved mid-scan checkpoint so the next scan starts fresh.
  Future<void> clearInterruptedScan();

  /// Starts a background scan of [rootPath] (defaults to the configured scan root).
  ///
  /// When [forceFullRescan] is `false` (the default), the scanner performs an
  /// incremental scan using file modification timestamps and folder watching,
  /// or resumes an interrupted scan if a checkpoint exists.
  StorageScanSession startScan({
    String? rootPath,
    bool forceFullRescan = false,
  });
}
