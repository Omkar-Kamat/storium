import 'folder_target_models.dart';
import 'media_models.dart';

/// Pure-Dart service contract for managing destination folder targets and
/// safely moving/undoing media items.
abstract interface class FolderTargetService {
  /// Settings key persisting configured folder targets as JSON.
  static const String targetsSettingKey = 'media_folder_targets';

  /// Loads saved [FolderTarget]s ordered by pinned status and `sortOrder`.
  Future<List<FolderTarget>> loadTargets();

  /// Persists the updated [targets] list.
  Future<void> saveTargets(List<FolderTarget> targets);

  /// Opens a native folder picker dialog and returns the selected path, or `null`.
  Future<String?> pickFolder({String? initialPath});

  /// Moves [items] into [target] (creating optional date subfolders if
  /// configured), logging every move in `action_log` and updating `media_index`.
  ///
  /// Handles name clashes via [onNameClash] (defaults to keeping both with a
  /// numeric suffix if `onNameClash` is omitted), cross-device `EXDEV` moves via
  /// verified copy+delete, and read-only/low-space errors with clear messages.
  Future<FolderMoveResult> moveItems(
    List<MediaItem> items, {
    required FolderTarget target,
    NameClashPrompt? onNameClash,
  });

  /// Undoes a list of previously [MovedItemRecord]s, restoring files to their
  /// original paths, restoring `media_index`, and marking `action_log` undone.
  Future<FolderUndoResult> undoMoves(List<MovedItemRecord> records);
}
