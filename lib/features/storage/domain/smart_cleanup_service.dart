import 'smart_cleanup_models.dart';

/// Pure-Dart service contract for the unified V2 Smart Cleanup view.
abstract interface class SmartCleanupService {
  /// Scans for regenerable caches/build output, items needing review
  /// (duplicates, old downloads, large files), and protected items.
  Future<SmartCleanupScanResult> scan({
    String? rootPath,
    bool includeDuplicates = true,
    int largeFileThresholdBytes = 100 * 1024 * 1024,
    int oldFileThresholdDays = 90,
  });

  /// Moves approved [items] to Recovery (`SafeTrashService`).
  ///
  /// Protected items are always skipped and never moved.
  Future<SmartCleanupMoveResult> moveToRecovery(
    List<SmartCleanupItem> items,
  );

  /// Restores items from the most recent move using [trashEntryIds].
  Future<int> undoMove(List<int> trashEntryIds);

  /// Opens the folder containing [path] in the desktop file manager.
  Future<void> openContainingFolder(String path);
}
