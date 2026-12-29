import '../../../core/database/models/favourite_folder_entry.dart';
import '../../../core/services/learned_filing_preferences_models.dart';
import 'file_inbox_models.dart';
import 'inbox_batch_plan_models.dart';

/// Pure-Dart service contract for Smart Inbox Folder Targets, local filing
/// suggestions, reviewable batch organisation plans, and transactional
/// execution (`INB-03` to `INB-11`).
abstract interface class InboxBatchService {
  /// Returns configured Folder Targets ordered by `sort_order`.
  Future<List<FavouriteFolderEntry>> getFolderTargets();

  /// Adds an existing directory [path] as a Folder Target.
  Future<FavouriteFolderEntry> addFolderTarget({
    required String path,
    String? label,
  });

  /// Creates a new directory named [folderName] inside [parentPath] and adds
  /// it as a Folder Target.
  Future<FavouriteFolderEntry> createFolderTarget({
    required String parentPath,
    required String folderName,
  });

  /// Removes a Folder Target by [path] (does not delete the folder on disk).
  Future<void> removeFolderTarget(String path);

  /// Generates a reviewable [InboxBatchPlan] for [items], suggesting
  /// destinations, required folder creations, sidecar groupings, and conflict
  /// resolutions (`INB-03` to `INB-10`).
  ///
  /// When [forcedTarget] is provided, all items target [forcedTarget] (respecting
  /// its `dateSubfolderMode` if configured).
  Future<InboxBatchPlan> buildBatchPlan(
    List<FileInboxItem> items, {
    FavouriteFolderEntry? forcedTarget,
  });

  /// Re-evaluates missing folders and destination/name conflicts for [plan]
  /// after the user edits destinations or conflict resolutions (`INB-05`,
  /// `INB-09`, `INB-10`).
  Future<InboxBatchPlan> refreshPlanConflicts(InboxBatchPlan plan);

  /// Executes an approved [plan] through the shared transactional operation
  /// pipeline (`INB-11`).
  Future<InboxBatchExecutionResult> executeBatchPlan(
    InboxBatchPlan plan, {
    bool acknowledgeSyncFolders = false,
  });

  /// Undoes a previously executed batch operation by [operationId] (`INB-11`).
  Future<bool> undoBatchExecution(String operationId);

  /// Remembers [offer] in local learned filing preferences.
  Future<void> acceptPreferenceOffer(FilingPreferenceOffer offer);

  /// Dismisses [offer] so it is not offered again.
  Future<void> dismissPreferenceOffer(FilingPreferenceOffer offer);

  /// Opens a native folder picker dialog and returns the selected path, or
  /// `null` if cancelled.
  Future<String?> pickFolder({String? initialPath});
}
