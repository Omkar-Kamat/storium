import 'storage_scan_models.dart';

/// Handle to an active background storage scan supporting progress and cancellation.
abstract interface class StorageScanSession {
  /// Broadcast stream of live [ScanProgress] updates from the background worker.
  Stream<ScanProgress> get progress;

  /// Completes with the final [StorageScanSnapshot] or throws [ScanCancelledException].
  Future<StorageScanSnapshot> get result;

  /// Requests cooperative cancellation of the running scan.
  Future<void> cancel();
}

/// Contract for loading cached scan snapshots and running background storage scans.
abstract interface class StorageScanner {
  /// Loads the most recent cached [StorageScanSnapshot] from local storage, if any.
  Future<StorageScanSnapshot?> loadCachedSnapshot();

  /// Starts a background scan of [rootPath] (defaults to the configured scan root).
  StorageScanSession startScan({String? rootPath});
}
