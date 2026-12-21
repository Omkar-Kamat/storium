import 'media_models.dart';

/// Optional date-based subfolder layout inside a destination folder target.
enum DateSubfolderMode {
  /// Move files directly into the target folder.
  none('none', 'None', 'Direct'),

  /// Group files into a `YYYY` subfolder based on capture/modified date.
  year('year', 'Year (YYYY)', 'YYYY'),

  /// Group files into `YYYY/YYYY-MM` subfolders based on capture/modified date.
  yearMonth('year_month', 'Year / Month (YYYY/MM)', 'YYYY/MM');

  const DateSubfolderMode(this.storageValue, this.label, this.shortLabel);

  /// Persisted string key.
  final String storageValue;

  /// Human-readable option label.
  final String label;

  /// Compact badge label for folder target cards.
  final String shortLabel;

  /// Parses a [DateSubfolderMode] from [value], defaulting to [none].
  static DateSubfolderMode fromStorageValue(String? value) {
    return DateSubfolderMode.values.firstWhere(
      (mode) => mode.storageValue == value,
      orElse: () => DateSubfolderMode.none,
    );
  }
}

/// User-configured destination folder target for drag-and-drop filing.
class FolderTarget {
  /// Creates a [FolderTarget].
  const FolderTarget({
    required this.id,
    required this.name,
    required this.path,
    this.isPinned = false,
    this.sortOrder = 0,
    this.dateSubfolderMode = DateSubfolderMode.none,
  });

  /// Deserializes a [FolderTarget] from a JSON map.
  factory FolderTarget.fromJson(Map<String, Object?> json) {
    return FolderTarget(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? 'Folder',
      path: (json['path'] as String?) ?? '',
      isPinned: (json['isPinned'] as bool?) ?? false,
      sortOrder: (json['sortOrder'] as int?) ?? 0,
      dateSubfolderMode: DateSubfolderMode.fromStorageValue(
        json['dateSubfolderMode'] as String?,
      ),
    );
  }

  /// Unique identifier for this target.
  final String id;

  /// Display name shown on the drop target card.
  final String name;

  /// Absolute destination directory path.
  final String path;

  /// Whether this target is pinned to the top of the list.
  final bool isPinned;

  /// Relative ordering index managed by user reordering.
  final int sortOrder;

  /// Optional date subfolder organization applied when filing into this target.
  final DateSubfolderMode dateSubfolderMode;

  /// Returns a copy with updated fields.
  FolderTarget copyWith({
    String? id,
    String? name,
    String? path,
    bool? isPinned,
    int? sortOrder,
    DateSubfolderMode? dateSubfolderMode,
  }) {
    return FolderTarget(
      id: id ?? this.id,
      name: name ?? this.name,
      path: path ?? this.path,
      isPinned: isPinned ?? this.isPinned,
      sortOrder: sortOrder ?? this.sortOrder,
      dateSubfolderMode: dateSubfolderMode ?? this.dateSubfolderMode,
    );
  }

  /// Serializes this target to a JSON-compatible map.
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'name': name,
      'path': path,
      'isPinned': isPinned,
      'sortOrder': sortOrder,
      'dateSubfolderMode': dateSubfolderMode.storageValue,
    };
  }
}

/// User choice when a file with the same name already exists at destination.
enum NameClashAction {
  /// Keep both files by appending a numeric suffix such as `photo (1).jpg`.
  rename,

  /// Skip moving this file and leave it at its original path.
  skip,

  /// Keep both for this and all remaining clashes in the current batch.
  renameAll,

  /// Skip this and all remaining clashes in the current batch.
  skipAll,
}

/// Callback invoked when [destinationPath] already exists for [sourcePath].
typedef NameClashPrompt = Future<NameClashAction?> Function(
  String sourcePath,
  String destinationPath,
);

/// Categorized failure reason when moving a file to a folder target fails.
enum FolderMoveFailureReason {
  /// Destination directory is read-only or lacks write permission.
  readOnlyDestination,

  /// Cross-device copy/verify/cleanup failed.
  crossDeviceFailed,

  /// Destination drive does not have enough free space.
  insufficientSpace,

  /// Source file no longer exists on disk.
  sourceMissing,

  /// Name clash could not be resolved or was cancelled.
  nameClash,

  /// Unexpected filesystem error.
  failed,
}

/// Details for a single item that failed to move to a folder target.
class FolderMoveFailure {
  /// Creates a [FolderMoveFailure].
  const FolderMoveFailure({
    required this.item,
    required this.reason,
    required this.message,
  });

  /// Media item that failed to move.
  final MediaItem item;

  /// Categorized failure reason.
  final FolderMoveFailureReason reason;

  /// Clear, user-facing explanation of why the move failed.
  final String message;
}

/// Record of a single item successfully moved to a folder target.
class MovedItemRecord {
  /// Creates a [MovedItemRecord].
  const MovedItemRecord({
    required this.item,
    required this.originalPath,
    required this.destinationPath,
    required this.actionLogId,
  });

  /// Original [MediaItem] before the move.
  final MediaItem item;

  /// Original file path prior to moving.
  final String originalPath;

  /// Final file path inside the destination folder (or date subfolder).
  final String destinationPath;

  /// SQLite `action_log.id` for auditing and undo.
  final int actionLogId;
}

/// Outcome of moving one or more [MediaItem]s into a [FolderTarget].
class FolderMoveResult {
  /// Creates a [FolderMoveResult].
  const FolderMoveResult({
    required this.target,
    required this.movedItems,
    required this.skippedPaths,
    required this.failures,
  });

  /// Destination folder target.
  final FolderTarget target;

  /// Items successfully moved and logged.
  final List<MovedItemRecord> movedItems;

  /// Paths skipped by the user (e.g. due to a name clash).
  final List<String> skippedPaths;

  /// Items that failed to move with clear user-facing error messages.
  final List<FolderMoveFailure> failures;

  /// Whether at least one item was moved.
  bool get hasMoved => movedItems.isNotEmpty;

  /// Whether any failures occurred.
  bool get hasFailures => failures.isNotEmpty;

  /// Human-readable summary suitable for a status banner.
  String get summaryMessage {
    if (movedItems.isNotEmpty && failures.isEmpty && skippedPaths.isEmpty) {
      final count = movedItems.length;
      return count == 1
          ? 'Moved ${movedItems.first.item.name} to ${target.name}.'
          : 'Moved $count items to ${target.name}.';
    }
    if (movedItems.isEmpty && failures.isNotEmpty) {
      return failures.first.message;
    }
    final parts = <String>[];
    if (movedItems.isNotEmpty) {
      parts.add('Moved ${movedItems.length} to ${target.name}');
    }
    if (skippedPaths.isNotEmpty) {
      parts.add('skipped ${skippedPaths.length}');
    }
    if (failures.isNotEmpty) {
      parts.add('${failures.length} failed (${failures.first.message})');
    }
    return parts.join(' · ');
  }
}

/// Outcome of undoing a previous folder move batch.
class FolderUndoResult {
  /// Creates a [FolderUndoResult].
  const FolderUndoResult({
    required this.restoredItems,
    required this.failedMessages,
  });

  /// Items successfully restored to their original paths.
  final List<MovedItemRecord> restoredItems;

  /// Error messages for any items that could not be restored.
  final List<String> failedMessages;

  /// Whether all items in the batch were restored without errors.
  bool get isCompleteSuccess =>
      restoredItems.isNotEmpty && failedMessages.isEmpty;
}
