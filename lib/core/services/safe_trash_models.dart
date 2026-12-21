import '../database/models/action_log_entry.dart';
import '../database/models/trash_index_entry.dart';

/// Callback invoked when [restore] finds an existing entity at [occupiedPath].
///
/// Return a new destination path to restore to, or `null` to cancel restoration.
typedef RestoreDestinationPrompt = Future<String?> Function(
  TrashIndexEntry item,
  String occupiedPath,
);

/// Categorized error codes for [SafeTrashException].
enum SafeTrashErrorCode {
  /// The source file to move does not exist.
  fileNotFound,

  /// The target path is a directory or unsupported entity type.
  unsupportedEntity,

  /// The holding copy of a trashed item is missing on disk.
  holdingFileMissing,

  /// The restore destination already exists and no alternate path was given.
  destinationTaken,

  /// The operating system denied permission for the file operation.
  permissionDenied,

  /// Insufficient disk space is available for a safe move/copy.
  insufficientDiskSpace,

  /// Post-copy byte verification failed; the source file was kept intact.
  verificationFailed,

  /// The trash item has already been restored.
  alreadyRestored,

  /// An invalid argument (such as empty path or non-positive retention) was passed.
  invalidArgument,

  /// An unexpected filesystem I/O error occurred.
  ioError,
}

/// Exception thrown by [SafeTrashService] when a file operation cannot be
/// completed safely.
class SafeTrashException implements Exception {
  /// Creates a [SafeTrashException].
  const SafeTrashException(
    this.code,
    this.message, {
    this.path,
    this.cause,
  });

  /// Machine-readable error category.
  final SafeTrashErrorCode code;

  /// Human-readable description of the failure.
  final String message;

  /// Optional filesystem path associated with the failure.
  final String? path;

  /// Underlying error object, if any.
  final Object? cause;

  @override
  String toString() {
    final pathSuffix = path != null ? ' (path: $path)' : '';
    return 'SafeTrashException(${code.name}): $message$pathSuffix';
  }
}

/// Outcome status of a [SafeTrashService.restore] call.
enum RestoreStatus {
  /// The file was restored to [TrashRestoreResult.restoredPath].
  restored,

  /// Restoration was paused/cancelled because [TrashRestoreResult.occupiedPath]
  /// already exists and no alternate destination was chosen.
  destinationTaken,
}

/// Result of calling [SafeTrashService.restore].
class TrashRestoreResult {
  /// Creates a [TrashRestoreResult] for a successful restoration.
  const TrashRestoreResult.restored({
    required this.entry,
    required String this.restoredPath,
  })  : status = RestoreStatus.restored,
        occupiedPath = null;

  /// Creates a [TrashRestoreResult] when the destination is occupied.
  const TrashRestoreResult.destinationTaken({
    required this.entry,
    required String this.occupiedPath,
  })  : status = RestoreStatus.destinationTaken,
        restoredPath = null;

  /// Outcome status.
  final RestoreStatus status;

  /// The [TrashIndexEntry] being restored (updated with `restoredAt` on success).
  final TrashIndexEntry entry;

  /// Final path where the file was restored, if [status] is [RestoreStatus.restored].
  final String? restoredPath;

  /// Existing path that blocked restoration, if [status] is
  /// [RestoreStatus.destinationTaken].
  final String? occupiedPath;
}

/// Outcome status of a [SafeTrashService.undoLast] call.
enum TrashUndoStatus {
  /// The most recent action was reversed.
  undone,

  /// No applied actions are available to undo.
  nothingToUndo,

  /// Undoing a trash action could not complete because the original path is
  /// occupied and no alternate path was provided.
  destinationTaken,

  /// The most recent action (such as a permanent purge) cannot be undone.
  notUndoable,
}

/// Result of calling [SafeTrashService.undoLast].
class TrashUndoResult {
  /// Creates a result indicating an action was successfully undone.
  const TrashUndoResult.undone({
    required ActionLogEntry this.actionLogEntry,
    this.restoredPath,
    this.message,
  })  : status = TrashUndoStatus.undone,
        occupiedPath = null;

  /// Creates a result when there is no applied action to undo.
  const TrashUndoResult.nothingToUndo()
      : status = TrashUndoStatus.nothingToUndo,
        actionLogEntry = null,
        restoredPath = null,
        occupiedPath = null,
        message = 'No actions available to undo.';

  /// Creates a result when undoing a trash action hits an occupied destination.
  const TrashUndoResult.destinationTaken({
    required ActionLogEntry this.actionLogEntry,
    required String this.occupiedPath,
  })  : status = TrashUndoStatus.destinationTaken,
        restoredPath = null,
        message = 'Destination path is already occupied.';

  /// Creates a result when the most recent action cannot be undone.
  const TrashUndoResult.notUndoable({
    required ActionLogEntry this.actionLogEntry,
    required String this.message,
  })  : status = TrashUndoStatus.notUndoable,
        restoredPath = null,
        occupiedPath = null;

  /// Outcome status.
  final TrashUndoStatus status;

  /// The [ActionLogEntry] inspected by undo, or `null` if none existed.
  final ActionLogEntry? actionLogEntry;

  /// Path where the file was placed after undo, if applicable.
  final String? restoredPath;

  /// Occupied path that prevented undo, if [status] is
  /// [TrashUndoStatus.destinationTaken].
  final String? occupiedPath;

  /// Optional human-readable status message.
  final String? message;
}

/// Details of an expired item that failed to purge.
class TrashPurgeFailure {
  /// Creates a [TrashPurgeFailure].
  const TrashPurgeFailure({
    required this.entry,
    required this.error,
  });

  /// The expired entry that could not be purged.
  final TrashIndexEntry entry;

  /// The error encountered while purging [entry].
  final SafeTrashException error;
}

/// Summary of a [SafeTrashService.purgeExpired] run.
class TrashPurgeResult {
  /// Creates a [TrashPurgeResult].
  const TrashPurgeResult({
    required this.purgedEntries,
    required this.failures,
    required this.freedBytes,
  });

  /// Entries permanently removed from holding and `trash_index`.
  final List<TrashIndexEntry> purgedEntries;

  /// Entries that could not be removed and remain safely in `trash_index`.
  final List<TrashPurgeFailure> failures;

  /// Total bytes freed across [purgedEntries].
  final int freedBytes;

  /// Number of items permanently purged.
  int get purgedCount => purgedEntries.length;
}
