import 'downloads_inbox_models.dart';

/// Pure-Dart service contract for triaging new arrivals in the Downloads folder.
abstract interface class DownloadsInboxService {
  /// Settings key storing a custom Downloads folder path.
  static const String downloadsPathKey = 'downloads_inbox_path';

  /// Returns the configured Downloads folder path (defaults to `~/Downloads`).
  Future<String> getDownloadsFolderPath();

  /// Persists a custom Downloads folder [path].
  Future<void> setDownloadsFolderPath(String path);

  /// Loads files in the Downloads folder sorted newest-first, annotated with
  /// any matching [SortingRule] suggestions.
  Future<List<DownloadsInboxItem>> loadInboxItems({String? folderPath});

  /// Safely files [item] into [destinationDir] and returns an undo record.
  Future<DownloadsInboxUndoRecord> fileItem(
    DownloadsInboxItem item, {
    required String destinationDir,
  });

  /// Moves [item] to Safe Trash and returns an undo record.
  Future<DownloadsInboxUndoRecord> deleteItem(DownloadsInboxItem item);

  /// Undoes a previous [record] (`file`, `delete`, or `keep`).
  Future<void> undoAction(DownloadsInboxUndoRecord record);

  /// Opens a native folder picker dialog and returns the selected path, or `null`.
  Future<String?> pickFolder({String? initialPath});
}
