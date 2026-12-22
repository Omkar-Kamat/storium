import 'dart:typed_data';

import '../../../core/database/models/favourite_folder_entry.dart';
import '../../../core/services/learned_filing_preferences_models.dart';
import 'file_inbox_models.dart';
import 'inbox_swipe_review_models.dart';

/// Pure-Dart service contract for desktop Swipe Review 2.0 reading from the
/// File Inbox.
abstract interface class InboxSwipeReviewService {
  /// Settings key persisting the resumable review session JSON.
  static const String sessionStateKey = 'v2_inbox_swipe_session';

  /// Returns all favourite filing folders ordered by `sort_order`.
  Future<List<FavouriteFolderEntry>> getFavouriteFolders();

  /// Adds an existing directory [path] to favourite folders.
  Future<FavouriteFolderEntry> addFavouriteFolder({
    required String path,
    String? label,
  });

  /// Creates a new directory named [folderName] inside [parentPath] and adds
  /// it to favourite folders.
  Future<FavouriteFolderEntry> createAndAddFavouriteFolder({
    required String parentPath,
    required String folderName,
  });

  /// Removes a favourite folder by [path] (does not delete the folder on disk).
  Future<void> removeFavouriteFolder(String path);

  /// Opens a native folder picker dialog and returns the selected path, or `null`.
  Future<String?> pickFolder({String? initialPath});

  /// Safely files [items] into [target], logging each move and updating
  /// `inbox_items`.
  Future<InboxFileMoveResult> fileItemsToFolder(
    List<FileInboxItem> items, {
    required FavouriteFolderEntry target,
  });

  /// Undoes previously filed [records], restoring files to their original
  /// locations and marking them pending in `inbox_items`.
  Future<void> undoFiledMoves(List<InboxFiledRecord> records);

  /// Marks [items] as kept in place and returns undo tokens.
  Future<List<FileInboxUndoToken>> keepItemsInPlace(List<FileInboxItem> items);

  /// Undoes previously kept [tokens].
  Future<void> undoKeepTokens(List<FileInboxUndoToken> tokens);

  /// Moves confirmed Review Tray [items] to Recovery (`SafeTrashService`) and
  /// returns undo tokens.
  Future<List<FileInboxUndoToken>> moveTrayToRecovery(
    List<FileInboxItem> items,
  );

  /// Undoes Recovery moves represented by [tokens].
  Future<void> undoRecoveryTokens(List<FileInboxUndoToken> tokens);

  /// Loads thumbnail/card preview bytes for [item].
  Future<Uint8List?> loadPreviewBytes(FileInboxItem item);

  /// Loads full-size preview data (full-res image or text snippet) for [item].
  Future<InboxFullPreviewData> loadFullPreview(FileInboxItem item);

  /// Loads the persisted resumable session state, if any.
  Future<InboxSwipeSessionState?> loadSessionState();

  /// Persists [state] so the user can resume where they stopped.
  Future<void> saveSessionState(InboxSwipeSessionState state);

  /// Clears any saved resumable session state.
  Future<void> clearSessionState();

  /// Opens the parent folder containing [filePath] in the desktop file manager.
  Future<void> openInFolder(String filePath);

  /// Suggests a destination for [item] from learned filing preferences, if any.
  Future<FilingDestinationSuggestion?> suggestDestination(FileInboxItem item);

  /// Remembers [offer] in local learned preferences.
  Future<void> acceptPreferenceOffer(FilingPreferenceOffer offer);

  /// Dismisses [offer] so it is not offered again.
  Future<void> dismissPreferenceOffer(FilingPreferenceOffer offer);
}
