import 'cleanup_models.dart';
import 'file_finder_models.dart';

/// Contract for scanning large/forgotten files, loading local previews,
/// opening containing folders, and moving selected files to Safe Trash.
abstract interface class FileFinderService {
  /// Scans files under [rootPath] (or the configured scan root / home folder).
  Future<FileFinderScanResult> scanFiles({String? rootPath});

  /// Loads a local preview for [item] without blocking the UI isolate.
  Future<FilePreviewData> loadPreview(ScannedFileItem item);

  /// Opens the containing folder for [filePath] in the desktop file manager.
  Future<bool> showInFolder(String filePath);

  /// Moves [items] to Safe Trash so every removal is recoverable and logged.
  Future<CleanupExecutionResult> moveToSafeTrash(List<ScannedFileItem> items);

  /// Restores items moved in [result] back from Safe Trash.
  Future<CleanupUndoResult> undoSafeTrash(CleanupExecutionResult result);
}
