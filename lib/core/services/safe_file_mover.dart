import 'dart:convert';
import 'dart:io';

import '../database/models/action_log_entry.dart';
import '../database/repositories/action_log_repository.dart';
import '../database/repositories/protected_locations_repository.dart';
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

/// Pure-Dart utility for safely moving files between folders with atomic
/// rename, cross-device (`EXDEV`) copy+verify fallback, deterministic name-clash
/// handling, crash-safe `pending` -> `applied` `action_log` recording, and
/// undo support.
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
  }) : _clock = clock ?? DateTime.now,
       _freeSpaceChecker = freeSpaceChecker ?? _defaultFreeSpaceChecker,
       _safetyPolicy = safetyPolicy ??
           DefaultSafetyPolicy(
             settingsService: settingsService,
             protectedLocationsRepository: protectedLocationsRepository,
           ),
       _metadataPreserver = metadataPreserver ?? PosixMetadataPreserver();

  /// Repository recording file moves for undo.
  final ActionLogRepository actionLogRepository;
  final DateTime Function() _clock;
  final FreeSpaceChecker _freeSpaceChecker;
  final SafetyPolicy _safetyPolicy;
  final PosixMetadataPreserver _metadataPreserver;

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

    await _safetyPolicy.validateOperation(
      SafetyCheckRequest(
        entryPoint: entryPoint,
        operation: SafetyOperationKind.filing,
        sourcePath: sourcePath,
        destinationPath: destinationPath,
        destinationRoot: destinationDir,
        expectedIdentity: expectedIdentity,
        approval: approval,
      ),
    );

    // Record intent before mutating the filesystem so power loss is detectable.
    final pendingLog = await actionLogRepository.insert(
      ActionLogEntry(
        actionType: actionType,
        targetPath: sourcePath,
        destinationPath: destinationPath,
        status: ActionLogStatus.pending,
        undoData: jsonEncode(<String, Object?>{
          'originalPath': sourcePath,
          'destinationPath': destinationPath,
          'sizeBytes': stat.size,
          ...extraUndoData,
        }),
        createdAt: _clock().toUtc(),
      ),
    );
    final logId = pendingLog.id ?? 0;

    try {
      await _executeMove(sourcePath, destinationPath, stat.size);
    } catch (_) {
      if (logId > 0) {
        await actionLogRepository.updateStatus(logId, ActionLogStatus.failed);
      }
      rethrow;
    }

    if (logId > 0) {
      await actionLogRepository.updateStatus(logId, ActionLogStatus.applied);
    }

    return SafeMoveRecord(
      originalPath: sourcePath,
      destinationPath: destinationPath,
      sizeBytes: stat.size,
      actionLogId: logId,
    );
  }

  /// Undoes a previously completed [record], restoring the file to its
  /// original path (avoiding overwriting if a new file appeared there).
  Future<String> undoMove(
    SafeMoveRecord record, {
    SafetyEntryPoint entryPoint = SafetyEntryPoint.ui,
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

    await _executeMove(record.destinationPath, restorePath, record.sizeBytes);

    if (record.actionLogId > 0) {
      await actionLogRepository.markUndone(
        record.actionLogId,
        undoneAt: _clock().toUtc(),
      );
    }
    return restorePath;
  }

  Future<void> _executeMove(
    String sourcePath,
    String destinationPath,
    int expectedBytes,
  ) async {
    try {
      await File(sourcePath).rename(destinationPath);
      return;
    } on FileSystemException catch (error) {
      if (error.osError?.errorCode != 18) {
        throw _classifyFsError(error, 'Could not move file');
      }
      // EXDEV (cross-device link): copy to staging, verify byte size, then unlink.
    }

    final destDir = _dirname(destinationPath);
    final freeBytes = await _freeSpaceChecker(destDir);
    if (freeBytes != null && freeBytes < expectedBytes) {
      throw const SafeMoveException(
        'Not enough free space on the destination drive to move this file.',
        reason: SafeMoveFailureReason.diskFull,
      );
    }

    final preservedMetadata = await _metadataPreserver.capture(sourcePath);
    final stagingPath = await _nextStagingPath(destDir, _basename(destinationPath));
    try {
      await _copyVerified(sourcePath, stagingPath, expectedBytes);
      await _metadataPreserver.apply(stagingPath, preservedMetadata);
      if (await FileSystemEntity.type(destinationPath, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw const SafeMoveException(
          'Destination path appeared concurrently during cross-drive move.',
        );
      }
      await File(stagingPath).rename(destinationPath);
      try {
        await File(sourcePath).delete();
      } on FileSystemException catch (error) {
        await _deleteIfExists(destinationPath);
        throw _classifyFsError(
          error,
          'Could not remove source after copy; rolled back destination',
        );
      }
    } on SafeMoveException {
      rethrow;
    } on FileSystemException catch (error) {
      await _deleteIfExists(stagingPath);
      throw _classifyFsError(error, 'Cross-drive move failed');
    } catch (error) {
      await _deleteIfExists(stagingPath);
      throw SafeMoveException('Cross-drive move failed: $error');
    }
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

  static Future<void> _deleteIfExists(String path) async {
    final file = File(path);
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } on FileSystemException {
      // Best-effort staging cleanup.
    }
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

  static Future<int?> _defaultFreeSpaceChecker(String directoryPath) async {
    try {
      final result =
          await Process.run('df', <String>['-B1', '-P', '--', directoryPath]);
      if (result.exitCode != 0) {
        return null;
      }
      final lines = (result.stdout as String)
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList(growable: false);
      if (lines.length < 2) {
        return null;
      }
      final parts = lines[1].split(RegExp(r'\s+'));
      if (parts.length < 4) {
        return null;
      }
      return int.tryParse(parts[3]);
    } catch (_) {
      return null;
    }
  }

  Future<void> _copyVerified(
    String sourcePath,
    String stagingPath,
    int expectedBytes,
  ) async {
    final copied = await File(sourcePath).copy(stagingPath);
    final actualBytes = await copied.length();
    if (actualBytes != expectedBytes) {
      throw SafeMoveException(
        'File verification failed after copy ($actualBytes != $expectedBytes bytes).',
      );
    }
    if (actualBytes == 0) {
      return;
    }
    final firstRaf = await File(sourcePath).open();
    final secondRaf = await copied.open();
    try {
      const chunkSize = 64 * 1024;
      while (true) {
        final chunkA = await firstRaf.read(chunkSize);
        final chunkB = await secondRaf.read(chunkSize);
        if (chunkA.length != chunkB.length) {
          throw const SafeMoveException(
            'File verification failed after copy: byte length mismatch.',
          );
        }
        if (chunkA.isEmpty) {
          return;
        }
        for (var i = 0; i < chunkA.length; i++) {
          if (chunkA[i] != chunkB[i]) {
            throw const SafeMoveException(
              'File verification failed after copy: content mismatch.',
            );
          }
        }
      }
    } finally {
      await firstRaf.close();
      await secondRaf.close();
    }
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

  Future<String> _nextStagingPath(String directory, String fileName) async {
    var index = 1;
    while (true) {
      final candidate = _joinPaths(directory, '.$fileName.staging.$index');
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
