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

  /// Permanent clearing was attempted without explicit user confirmation.
  confirmationRequired,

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

/// Strategy used when restoring items whose original destination name is taken.
enum RestoreConflictStrategy {
  /// Invoke `onDestinationTaken` if provided, or return `destinationTaken`.
  promptOrCancel,

  /// Automatically pick a safe non-colliding sibling name (e.g. `file (restored).txt`).
  autoRename,

  /// Skip occupied items without overwriting.
  skip,
}

/// Three honest, separate disk-space metrics for Storium's Recovery accounting.
class RecoverySpaceSummary {
  /// Creates a [RecoverySpaceSummary].
  const RecoverySpaceSummary({
    required this.potentialSavingsBytes,
    required this.heldInRecoveryBytes,
    required this.actuallyRecoveredBytes,
    this.activeItemCount = 0,
  });

  /// Space that *could* be recovered by acting on current suggestions.
  final int potentialSavingsBytes;

  /// Space currently held in Recovery (still occupying disk space until cleared).
  final int heldInRecoveryBytes;

  /// Space *actually* freed on disk by permanent clearing or direct deletion.
  final int actuallyRecoveredBytes;

  /// Number of active items currently held in Recovery.
  final int activeItemCount;
}

/// Details of an item that failed to restore during a batch restore.
class TrashBatchRestoreFailure {
  /// Creates a [TrashBatchRestoreFailure].
  const TrashBatchRestoreFailure({
    required this.entry,
    required this.error,
  });

  /// The entry that failed to restore.
  final TrashIndexEntry entry;

  /// The underlying error or message.
  final String error;
}

/// Summary of a batch restore operation.
class TrashBatchRestoreResult {
  /// Creates a [TrashBatchRestoreResult].
  const TrashBatchRestoreResult({
    required this.restored,
    required this.skipped,
    required this.failures,
    required this.restoredBytes,
  });

  /// Successfully restored results (including safe renames).
  final List<TrashRestoreResult> restored;

  /// Entries skipped because their original destination was taken.
  final List<TrashIndexEntry> skipped;

  /// Entries that encountered an error during restore.
  final List<TrashBatchRestoreFailure> failures;

  /// Total bytes restored across [restored].
  final int restoredBytes;

  /// Count of restored items.
  int get restoredCount => restored.length;
}

/// Summary of migrating V1 holding-area items into standard Recovery.
class RecoveryMigrationResult {
  /// Creates a [RecoveryMigrationResult].
  const RecoveryMigrationResult({
    required this.migratedCount,
    required this.skippedCount,
    required this.failedCount,
    required this.migratedBytes,
  });

  /// Number of V1 holding items moved to the standard Linux Trash.
  final int migratedCount;

  /// Number of V1 items skipped (e.g. already migrated or missing on disk).
  final int skippedCount;

  /// Number of V1 items that failed to migrate and remain safely in V1 holding.
  final int failedCount;

  /// Total bytes migrated.
  final int migratedBytes;
}

/// Searchable history item representing a Recovery-related action.
class RecoveryHistoryItem {
  /// Creates a [RecoveryHistoryItem].
  const RecoveryHistoryItem({
    required this.id,
    required this.actionType,
    required this.displayAction,
    required this.originalPath,
    required this.sizeBytes,
    required this.timestamp,
    required this.status,
    this.destinationPath,
    this.isRestorable = false,
    this.trashEntry,
  });

  /// Action log ID.
  final int id;

  /// Raw `action_log` action type (`trash`, `restore`, `purge`, `migrate_recovery`).
  final String actionType;

  /// Plain-language action label.
  final String displayAction;

  /// Original file or folder path.
  final String originalPath;

  /// Holding/trash path or restored path, if applicable.
  final String? destinationPath;

  /// Size in bytes.
  final int sizeBytes;

  /// UTC timestamp of the event.
  final DateTime timestamp;

  /// Status string (`applied`, `undone`, `failed`, `pending`).
  final String status;

  /// Whether this item is currently active in Recovery and can be restored.
  final bool isRestorable;

  /// Active [TrashIndexEntry] if [isRestorable] is true.
  final TrashIndexEntry? trashEntry;
}
