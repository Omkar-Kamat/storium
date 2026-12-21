import 'folder_target_models.dart';
import 'media_models.dart';

/// User decision for a card in the swipe review stack.
enum SwipeDecision {
  /// Swipe left: stage item in the Review Tray for Safe Trash deletion.
  delete,

  /// Swipe right: keep item and advance.
  keep,

  /// Swipe down: skip for now and mark for later review.
  later,

  /// Drag onto a folder target: file item into the chosen folder.
  filed,
}

/// Single-step undo record capturing the most recent swipe or file decision.
class SwipeUndoRecord {
  /// Creates a [SwipeUndoRecord].
  const SwipeUndoRecord({
    required this.item,
    required this.index,
    required this.decision,
    this.movedRecord,
    this.targetName,
  });

  /// Media item that was swiped or filed.
  final MediaItem item;

  /// Deck index where [item] was located before the decision.
  final int index;

  /// Decision that was applied to [item].
  final SwipeDecision decision;

  /// Move metadata when [decision] is [SwipeDecision.filed].
  final MovedItemRecord? movedRecord;

  /// Destination folder display name when [decision] is [SwipeDecision.filed].
  final String? targetName;
}

/// Result of moving Review Tray items into Safe Trash.
class SwipeTrashResult {
  /// Creates a [SwipeTrashResult].
  const SwipeTrashResult({
    required this.trashedPaths,
    required this.failedPaths,
    required this.bytesMovedToTrash,
    this.errorMessage,
  });

  /// File paths successfully moved to Safe Trash.
  final List<String> trashedPaths;

  /// File paths that failed to move to Safe Trash.
  final List<String> failedPaths;

  /// Total bytes moved to Safe Trash.
  final int bytesMovedToTrash;

  /// Optional error summary when one or more items failed.
  final String? errorMessage;

  /// Number of items moved to Safe Trash.
  int get trashedCount => trashedPaths.length;

  /// Number of items that failed to move.
  int get failedCount => failedPaths.length;
}
