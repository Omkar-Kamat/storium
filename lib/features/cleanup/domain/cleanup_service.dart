import 'cleanup_models.dart';

/// Contract for scanning and safely cleaning junk categories.
abstract interface class CleanupService {
  /// Scans all supported cleanup categories and returns their sizes and items.
  Future<CleanupScanResult> scanCategories();

  /// Cleans the given [categories] using Safe Trash, or simulates when [dryRun]
  /// is `true`.
  ///
  /// Categories marked `requiresAdmin` must never be modified here.
  Future<CleanupExecutionResult> cleanSelected({
    required List<CleanupCategory> categories,
    required bool dryRun,
  });

  /// Restores all items moved in [result] back from Safe Trash.
  Future<CleanupUndoResult> undoCleanup(CleanupExecutionResult result);
}
