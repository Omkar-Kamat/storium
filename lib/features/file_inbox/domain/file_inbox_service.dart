import 'dart:typed_data';

import 'file_inbox_models.dart';

/// Pure-Dart service contract for the unified V2 File Inbox.
abstract interface class FileInboxService {
  /// Returns the user-configured folders watched by the File Inbox.
  Future<List<String>> getWatchedFolders();

  /// Replaces the watched folders list with [folders].
  Future<List<String>> setWatchedFolders(List<String> folders);

  /// Loads cached pending items without rescanning disk.
  Future<FileInboxSnapshot> loadInbox();

  /// Scans all watched folders in a background isolate, reconciles with
  /// reviewed markers, generates thumbnails, and returns the updated snapshot.
  Future<FileInboxSnapshot> scanInbox();

  /// Marks [item] as kept in place (reviewed) so it will not reappear unless
  /// the file changes on disk or the user requests another review.
  Future<FileInboxUndoToken> keepInPlace(FileInboxItem item);

  /// Moves [item] to Recovery (Safe Trash) and removes it from the pending
  /// inbox.
  Future<FileInboxUndoToken> moveToRecovery(FileInboxItem item);

  /// Undoes a prior keep or Recovery move represented by [token].
  Future<void> undoAction(FileInboxUndoToken token);

  /// Resets all previously kept files back to pending so the user can review
  /// them again. Returns the number of files restored to the inbox.
  Future<int> requestAnotherReview();

  /// Loads preview thumbnail bytes for [item], generating and caching one
  /// when supported (photo, video, or audio cover art), or `null` if none.
  Future<Uint8List?> loadPreviewBytes(FileInboxItem item);

  /// Opens the parent folder containing [filePath] in the desktop file manager.
  Future<void> openInFolder(String filePath);

  /// Opens a native folder picker dialog and returns the selected path, or
  /// `null` if cancelled.
  Future<String?> pickFolder({String? initialPath});
}
