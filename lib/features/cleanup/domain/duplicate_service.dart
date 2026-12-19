import 'dart:typed_data';

import 'cleanup_models.dart';
import 'duplicate_models.dart';

/// Contract for two-stage duplicate detection (exact + perceptual photo
/// similarity), thumbnail loading, and Safe Trash removal.
abstract interface class DuplicateService {
  /// Scans [rootPath] (or the configured scan root / home folder) in two
  /// stages: exact duplicates followed by perceptually similar photos at
  /// [similarityPercent].
  Future<DuplicateScanResult> scanDuplicates({
    String? rootPath,
    int similarityPercent = 92,
  });

  /// Re-clusters [photoFingerprints] at a new [similarityPercent] without
  /// re-reading files from disk.
  List<DuplicateGroup> regroupSimilarPhotos({
    required List<PhotoFingerprint> photoFingerprints,
    required Set<String> excludedExactPaths,
    required int similarityPercent,
  });

  /// Loads image bytes for [filePath] for side-by-side preview.
  Future<Uint8List?> loadThumbnail(String filePath);

  /// Opens the containing folder for [filePath] in the desktop file manager.
  Future<bool> showInFolder(String filePath);

  /// Moves [paths] to Safe Trash so every removal is recoverable and logged.
  Future<CleanupExecutionResult> moveToSafeTrash(List<String> paths);

  /// Restores items moved in [result] back from Safe Trash.
  Future<CleanupUndoResult> undoSafeTrash(CleanupExecutionResult result);
}
