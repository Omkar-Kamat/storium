import 'dart:io';

import '../database/models/action_log_entry.dart';
import '../database/models/trash_index_entry.dart';
import '../database/repositories/action_log_repository.dart';
import '../database/repositories/operation_journal_repository.dart';
import '../database/repositories/protected_locations_repository.dart';
import '../database/repositories/trash_index_repository.dart';
import '../operations/operation_file_system.dart';
import '../operations/operation_models.dart';
import '../operations/operation_pipeline.dart';
import '../operations/operation_scheduler.dart';
import '../safety/posix_metadata_preserver.dart';
import '../safety/safety_models.dart';
import '../safety/safety_policy.dart';
import 'settings_service.dart';

/// Reason a [SafeFileMover] operation could not be completed.
enum SafeMoveFailureReason {
  /// Source file disappeared before or during the move.
  sourceMissing,

  /// Source file size or modification time changed while waiting to be moved.
  fileChanged,

  /// Destination volume ran out of free disk space (`ENOSPC`).
  diskFull,

  /// Operating system denied permission or filesystem is read-only.
  permissionDenied,

  /// Destination directory or mount is unavailable.
  destinationUnavailable,

  /// Any other unexpected error.
  other,
}

/// Optional callback returning available free bytes at [directoryPath], or
/// `null` if unknown.
typedef FreeSpaceChecker = Future<int?> Function(String directoryPath);

/// Outcome of a single safe file move operation.
class SafeMoveRecord {
  /// Creates a [SafeMoveRecord].
  const SafeMoveRecord({
    required this.originalPath,
    required this.destinationPath,
    required this.sizeBytes,
    required this.actionLogId,
  });

  /// Original file path before moving.
  final String originalPath;

  /// Final file path after moving.
  final String destinationPath;

  /// File size in bytes at the time of move.
  final int sizeBytes;

  /// Primary key of the recorded `action_log` entry.
  final int actionLogId;
}

/// Exception thrown when a safe file move cannot be completed.
class SafeMoveException implements Exception {
  /// Creates a [SafeMoveException].
  const SafeMoveException(
    this.message, {
    this.reason = SafeMoveFailureReason.other,
  });

  /// Human-readable error message.
  final String message;

  /// Structured failure reason for pause/retry/rollback decisions.
  final SafeMoveFailureReason reason;

  @override
  String toString() => message;
}

/// Pure-Dart utility for safely moving files between folders, routed through
/// [OperationPipeline] and [OperationScheduler] (`CON-03`, `SAF-09`, `OPS-02`).
class SafeFileMover {
  /// Creates a [SafeFileMover].
  SafeFileMover({
    required this.actionLogRepository,
    DateTime Function()? clock,
    FreeSpaceChecker? freeSpaceChecker,
    SafetyPolicy? safetyPolicy,
    SettingsService? settingsService,
    ProtectedLocationsRepository? protectedLocationsRepository,
    PosixMetadataPreserver? metadataPreserver,
    OperationJournalRepository? journalRepository,
    TrashIndexRepository? trashIndexRepository,
    OperationPipeline? operationPipeline,
    OperationScheduler? operationScheduler,
  }) : _clock = clock ?? DateTime.now,
       _freeSpaceChecker = freeSpaceChecker,
       _metadataPreserver = metadataPreserver,
       _journalRepository =
           journalRepository ?? InMemoryOperationJournalRepository(),
       _safetyPolicy = safetyPolicy ??
           DefaultSafetyPolicy(
             settingsService: settingsService,
             protectedLocationsRepository: protectedLocationsRepository,
           ) {
    final pipeline = operationPipeline ??
        DefaultOperationPipeline(
          safetyPolicy: _safetyPolicy,
          fileSystem: LocalOperationFileSystem(
            metadataPreserver: metadataPreserver,
            freeSpaceOverride: freeSpaceChecker,
          ),
          journalRepository: _journalRepository,
          actionLogRepository: actionLogRepository,
          trashIndexRepository:
              trashIndexRepository ?? _NoopTrashIndexRepository(),
          holdingDirectoryPath: Directory.systemTemp.path,
          clock: _clock,
        );
    _operationPipeline = pipeline;
    _operationScheduler =
        operationScheduler ??
        DefaultOperationScheduler(pipeline: pipeline, clock: _clock);
  }

  /// Repository recording file moves for undo.
  final ActionLogRepository actionLogRepository;
  final DateTime Function() _clock;
  final FreeSpaceChecker? _freeSpaceChecker;
  final PosixMetadataPreserver? _metadataPreserver;
  final OperationJournalRepository _journalRepository;
  final SafetyPolicy _safetyPolicy;
  late final OperationPipeline _operationPipeline;
  late final OperationScheduler _operationScheduler;

  /// Moves [sourcePath] into [destinationDir], creating [destinationDir] if
  /// needed and logging the move in `action_log` under [actionType].
  ///
  /// When [expectedSizeBytes] or [expectedModifiedMs] are provided, verifies
  /// the source file has not changed since it was queued.
  Future<SafeMoveRecord> moveFile({
    required String sourcePath,
    required String destinationDir,
    String actionType = 'move_file',
    Map<String, Object?> extraUndoData = const <String, Object?>{},
    int? expectedSizeBytes,
    int? expectedModifiedMs,
    FileIdentitySnapshot? expectedIdentity,
    SafetyEntryPoint entryPoint = SafetyEntryPoint.ui,
    SafetyApproval approval = SafetyApproval.confirmed,
    OperationPriority priority = OperationPriority.userImmediate,
  }) async {
    await _safetyPolicy.ensureWritable(
      entryPoint: entryPoint,
      operation: SafetyOperationKind.filing,
      targetPath: sourcePath,
    );

    final sourceFile = File(sourcePath);
    if (!await sourceFile.exists()) {
      throw SafeMoveException(
        'Source file no longer exists: $sourcePath',
        reason: SafeMoveFailureReason.sourceMissing,
      );
    }

    final stat = await sourceFile.stat();
    if (stat.type != FileSystemEntityType.file) {
      throw SafeMoveException('Only regular files can be moved: $sourcePath');
    }

    if (expectedSizeBytes != null && stat.size != expectedSizeBytes) {
      throw SafeMoveException(
        'File changed before moving (size changed): ${_basename(sourcePath)}',
        reason: SafeMoveFailureReason.fileChanged,
      );
    }
    if (expectedModifiedMs != null &&
        stat.modified.toUtc().millisecondsSinceEpoch != expectedModifiedMs) {
      throw SafeMoveException(
        'File changed before moving (modified): ${_basename(sourcePath)}',
        reason: SafeMoveFailureReason.fileChanged,
      );
    }

    try {
      await _safetyPolicy.validateOperation(
        SafetyCheckRequest(
          entryPoint: entryPoint,
          operation: SafetyOperationKind.filing,
          sourcePath: sourcePath,
          destinationPath: destinationDir,
          destinationRoot: destinationDir,
          approval: approval,
          expectedIdentity: expectedIdentity,
        ),
      );
    } on SafetyPolicyException catch (error) {
      final code = switch (error.code) {
        SafetyViolationCode.identityMismatch =>
          OperationFailureCode.identityMismatch,
        SafetyViolationCode.sourceMissing => OperationFailureCode.sourceMissing,
        _ => OperationFailureCode.safetyBlocked,
      };
      throw _mapFailureToSafeMoveException(code, error.message);
    }

    final dir = Directory(destinationDir);
    try {
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
    } on FileSystemException catch (error) {
      throw _classifyFsError(error, 'Could not prepare destination folder');
    }

    final fileName = _basename(sourcePath);
    var destinationPath = _joinPaths(destinationDir, fileName);
    if (destinationPath == sourcePath) {
      throw SafeMoveException('File is already in $destinationDir.');
    }

    if (await FileSystemEntity.type(destinationPath, followLinks: false) !=
        FileSystemEntityType.notFound) {
      destinationPath = await _nextAvailablePath(destinationDir, fileName);
    }

    final plan = await _operationPipeline.preparePlan(
      OperationRequest(
        kind: PipelineOperationKind.move,
        entryPoint: entryPoint,
        items: <OperationRequestItem>[
          OperationRequestItem(
            sourcePath: sourcePath,
            destinationPath: destinationPath,
            allowedDestinationRoot: destinationDir,
            actionType: actionType,
            extraUndoData: extraUndoData,
          ),
        ],
      ),
    );
    final checks = await _operationPipeline.runChecks(plan);
    if (!checks.passed) {
      final issue = checks.blockingIssues.first;
      throw _mapFailureToSafeMoveException(issue.code, issue.message);
    }

    final handle = _operationScheduler.submitPlan(
      plan,
      approval: OperationApproval(
        userApproved: approval.explicitUserApproval,
        acknowledgeSyncFolders: approval.syncFolderAcknowledged,
      ),
      priority: priority,
    );
    final result = await handle.result;
    final stepOutcome = result.stepOutcomes.isEmpty
        ? null
        : result.stepOutcomes.first;
    if (stepOutcome == null ||
        stepOutcome.status != OperationStepStatus.committed) {
      throw _mapFailureToSafeMoveException(
        stepOutcome?.failureCode ?? OperationFailureCode.other,
        stepOutcome?.errorMessage ??
            result.errorMessage ??
            'Could not move file.',
      );
    }

    return SafeMoveRecord(
      originalPath: sourcePath,
      destinationPath: stepOutcome.destinationPath ?? destinationPath,
      sizeBytes: stepOutcome.bytesProcessed,
      actionLogId: stepOutcome.actionLogId ?? 0,
    );
  }

  /// Undoes a previously completed [record], restoring the file to its
  /// original path (avoiding overwriting if a new file appeared there).
  Future<String> undoMove(
    SafeMoveRecord record, {
    SafetyEntryPoint entryPoint = SafetyEntryPoint.ui,
    OperationPriority priority = OperationPriority.userImmediate,
  }) async {
    await _safetyPolicy.ensureWritable(
      entryPoint: entryPoint,
      operation: SafetyOperationKind.restore,
      targetPath: record.originalPath,
    );
    final currentFile = File(record.destinationPath);
    if (!await currentFile.exists()) {
      throw SafeMoveException(
        'Cannot undo move: file missing at ${record.destinationPath}',
      );
    }

    final originalDir = _dirname(record.originalPath);
    try {
      await _safetyPolicy.validateOperation(
        SafetyCheckRequest(
          entryPoint: entryPoint,
          operation: SafetyOperationKind.restore,
          sourcePath: record.destinationPath,
          destinationPath: originalDir,
          destinationRoot: originalDir,
          approval: SafetyApproval.confirmed,
        ),
      );
    } on SafetyPolicyException catch (error) {
      throw _mapFailureToSafeMoveException(
        OperationFailureCode.safetyBlocked,
        error.message,
      );
    }
    final dir = Directory(originalDir);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    var restorePath = record.originalPath;
    if (await FileSystemEntity.type(restorePath, followLinks: false) !=
        FileSystemEntityType.notFound) {
      restorePath = await _nextAvailablePath(
        originalDir,
        _basename(record.originalPath),
      );
    }

    final undoPipeline = DefaultOperationPipeline(
      safetyPolicy: _safetyPolicy,
      fileSystem: LocalOperationFileSystem(
        metadataPreserver: _metadataPreserver,
        freeSpaceOverride: _freeSpaceChecker,
      ),
      journalRepository: _journalRepository,
      actionLogRepository: _NoopUndoActionLogRepository(),
      trashIndexRepository: _NoopTrashIndexRepository(),
      holdingDirectoryPath: Directory.systemTemp.path,
      clock: _clock,
    );
    final undoScheduler = DefaultOperationScheduler(
      pipeline: undoPipeline,
      clock: _clock,
    );
    final plan = await undoPipeline.preparePlan(
      OperationRequest(
        kind: PipelineOperationKind.move,
        entryPoint: entryPoint,
        items: <OperationRequestItem>[
          OperationRequestItem(
            sourcePath: record.destinationPath,
            destinationPath: restorePath,
            allowedDestinationRoot: originalDir,
          ),
        ],
      ),
    );
    final checks = await undoPipeline.runChecks(plan);
    if (!checks.passed) {
      final issue = checks.blockingIssues.first;
      throw _mapFailureToSafeMoveException(issue.code, issue.message);
    }

    final handle = undoScheduler.submitPlan(
      plan,
      approval: const OperationApproval(userApproved: true),
      priority: priority,
    );
    final result = await handle.result;
    await undoScheduler.dispose();
    final stepOutcome = result.stepOutcomes.isEmpty
        ? null
        : result.stepOutcomes.first;
    if (stepOutcome == null ||
        stepOutcome.status != OperationStepStatus.committed) {
      throw _mapFailureToSafeMoveException(
        stepOutcome?.failureCode ?? OperationFailureCode.other,
        stepOutcome?.errorMessage ??
            result.errorMessage ??
            'Could not undo move.',
      );
    }

    if (record.actionLogId > 0) {
      await actionLogRepository.markUndone(
        record.actionLogId,
        undoneAt: _clock().toUtc(),
      );
    }
    return stepOutcome.destinationPath ?? restorePath;
  }

  /// Removes any orphaned `.staging.<n>` files in [directoryPath] left behind
  /// by an interrupted cross-drive move. Returns the number of files removed.
  Future<int> cleanupOrphanedStagingFiles(String directoryPath) async {
    final dir = Directory(directoryPath);
    if (!await dir.exists()) {
      return 0;
    }
    var removed = 0;
    final stagingPattern = RegExp(r'^\..+\.staging\.\d+$');
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is File) {
        final name = _basename(entity.path);
        if (stagingPattern.hasMatch(name)) {
          try {
            await entity.delete();
            removed++;
          } on FileSystemException {
            // Best-effort cleanup.
          }
        }
      }
    }
    return removed;
  }

  static SafeMoveException _mapFailureToSafeMoveException(
    OperationFailureCode code,
    String message,
  ) {
    final reason = switch (code) {
      OperationFailureCode.sourceMissing => SafeMoveFailureReason.sourceMissing,
      OperationFailureCode.identityMismatch => SafeMoveFailureReason.fileChanged,
      OperationFailureCode.diskFull => SafeMoveFailureReason.diskFull,
      OperationFailureCode.permissionDenied =>
        SafeMoveFailureReason.permissionDenied,
      OperationFailureCode.volumeDisconnected =>
        SafeMoveFailureReason.destinationUnavailable,
      _ => SafeMoveFailureReason.other,
    };
    return SafeMoveException(message, reason: reason);
  }

  static SafeMoveException _classifyFsError(
    FileSystemException error,
    String prefix,
  ) {
    final code = error.osError?.errorCode;
    final msg = (error.osError?.message ?? error.message).toLowerCase();
    if (code == 28 || msg.contains('no space left')) {
      return const SafeMoveException(
        'Destination disk is full. Free up space and resume, or roll back.',
        reason: SafeMoveFailureReason.diskFull,
      );
    }
    if (code == 13 ||
        code == 1 ||
        code == 30 ||
        msg.contains('permission denied') ||
        msg.contains('operation not permitted') ||
        msg.contains('read-only')) {
      return SafeMoveException(
        'Permission denied or read-only folder: ${error.path ?? error.message}',
        reason: SafeMoveFailureReason.permissionDenied,
      );
    }
    if (code == 2 || msg.contains('no such file')) {
      return SafeMoveException(
        'File or folder disappeared during operation: ${error.path ?? error.message}',
        reason: SafeMoveFailureReason.sourceMissing,
      );
    }
    return SafeMoveException('$prefix: ${error.message}');
  }

  Future<String> _nextAvailablePath(String directory, String fileName) async {
    final dot = fileName.lastIndexOf('.');
    final hasExt = dot > 0 && dot < fileName.length - 1;
    final stem = hasExt ? fileName.substring(0, dot) : fileName;
    final ext = hasExt ? fileName.substring(dot) : '';

    var index = 1;
    while (true) {
      final candidate = _joinPaths(directory, '$stem ($index)$ext');
      final type = await FileSystemEntity.type(candidate, followLinks: false);
      if (type == FileSystemEntityType.notFound) {
        return candidate;
      }
      index++;
    }
  }

  static String _joinPaths(String dir, String name) {
    if (dir.endsWith(Platform.pathSeparator)) {
      return '$dir$name';
    }
    return '$dir${Platform.pathSeparator}$name';
  }

  static String _basename(String path) {
    final idx = path.lastIndexOf(Platform.pathSeparator);
    return idx < 0 ? path : path.substring(idx + 1);
  }

  static String _dirname(String path) {
    final idx = path.lastIndexOf(Platform.pathSeparator);
    return idx <= 0 ? Platform.pathSeparator : path.substring(0, idx);
  }
}

class _NoopTrashIndexRepository implements TrashIndexRepository {
  @override
  Future<void> deleteById(int id) async {}

  @override
  Future<List<TrashIndexEntry>> getActive() async => const <TrashIndexEntry>[];

  @override
  Future<TrashIndexEntry?> getByHoldingPath(String holdingPath) async => null;

  @override
  Future<TrashIndexEntry?> getById(int id) async => null;

  @override
  Future<List<TrashIndexEntry>> getExpired(DateTime asOf) async =>
      const <TrashIndexEntry>[];

  @override
  Future<int> getTotalActiveBytes() async => 0;

  @override
  Future<TrashIndexEntry> insert(TrashIndexEntry entry) async => entry;

  @override
  Future<void> markRestored(int id, {DateTime? restoredAt}) async {}

  @override
  Future<void> updateHoldingPath(int id, String newHoldingPath) async {}
}

class _NoopUndoActionLogRepository implements ActionLogRepository {
  int _id = 1;

  @override
  Future<ActionLogEntry?> getById(int id) async => null;

  @override
  Future<List<ActionLogEntry>> getByTargetPath(String targetPath) async =>
      const <ActionLogEntry>[];

  @override
  Future<List<ActionLogEntry>> getRecent({
    int limit = 50,
    ActionLogStatus? status,
  }) async =>
      const <ActionLogEntry>[];

  @override
  Future<ActionLogEntry> insert(ActionLogEntry entry) async =>
      entry.copyWith(id: _id++);

  @override
  Future<void> markUndone(int id, {DateTime? undoneAt}) async {}

  @override
  Future<void> updateStatus(
    int id,
    ActionLogStatus status, {
    DateTime? undoneAt,
  }) async {}
}
