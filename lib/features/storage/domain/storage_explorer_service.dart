import '../../../core/database/models/trash_index_entry.dart';
import '../../../core/services/safe_trash_models.dart';
import '../../dashboard/domain/storage_category.dart';
import 'storage_explorer_models.dart';

/// Contract for the unified Storage Explorer backing data, previews, and safe actions.
abstract interface class StorageExplorerService {
  /// Resolves the default scan root path (configured root or user home).
  Future<String> resolveRootPath();

  /// Loads or refreshes the indexed view at [folderPath] (defaults to root).
  Future<ExplorerViewSnapshot> browse({
    String? rootPath,
    String? folderPath,
    StorageCategory? categoryFilter,
    ExplorerSizeFilter sizeFilter = ExplorerSizeFilter.any,
    ExplorerAgeFilter ageFilter = ExplorerAgeFilter.any,
    String? locationFilter,
    String searchQuery = '',
    ExplorerSortField sortField = ExplorerSortField.size,
    ExplorerSortDirection sortDirection = ExplorerSortDirection.descending,
    bool forceReloadIndex = false,
  });

  /// Collects indexed file entries for [entry] (either the file itself or
  /// files inside the selected folder) to send into a review workflow (EXP-06).
  Future<List<ExplorerEntry>> collectFilesForReview(
    ExplorerEntry entry, {
    int limit = 200,
  });

  /// Loads a local preview for [entry] without blocking the UI isolate.
  Future<ExplorerPreviewData> loadPreview(ExplorerEntry entry);

  /// Opens the containing folder for [path] in the desktop file manager.
  Future<bool> showInFolder(String path);

  /// Adds [path] to the user's protected locations.
  Future<void> addToProtectedLocations(String path, {String? label});

  /// Removes [path] from user-added protected locations.
  Future<void> removeFromProtectedLocations(String path);

  /// Moves [path] (file or folder) to Recovery via Safe Trash.
  Future<TrashIndexEntry> moveToRecovery(String path);

  /// Restores [entry] from Recovery back to its original location.
  Future<TrashRestoreResult> undoMoveToRecovery(TrashIndexEntry entry);
}
