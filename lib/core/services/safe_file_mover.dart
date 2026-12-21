import 'dart:convert';
import 'dart:io';

import '../database/models/action_log_entry.dart';
import '../database/repositories/action_log_repository.dart';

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
  const SafeMoveException(this.message);

  /// Human-readable error message.
  final String message;

  @override
  String toString() => message;
}

/// Pure-Dart utility for safely moving files between folders with atomic
/// rename, cross-device (`EXDEV`) copy+verify fallback, deterministic name-clash
/// handling, and `action_log` undo support.
class SafeFileMover {
  /// Creates a [SafeFileMover].
  SafeFileMover({
    required this.actionLogRepository,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// Repository recording file moves for undo.
  final ActionLogRepository actionLogRepository;
  final DateTime Function() _clock;

  /// Moves [sourcePath] into [destinationDir], creating [destinationDir] if
  /// needed and logging the move in `action_log` under [actionType].
  Future<SafeMoveRecord> moveFile({
    required String sourcePath,
    required String destinationDir,
    String actionType = 'move_file',
    Map<String, Object?> extraUndoData = const <String, Object?>{},
  }) async {
    final sourceFile = File(sourcePath);
    if (!await sourceFile.exists()) {
      throw SafeMoveException('Source file no longer exists: $sourcePath');
    }

    final stat = await sourceFile.stat();
    if (stat.type != FileSystemEntityType.file) {
      throw SafeMoveException('Only regular files can be moved: $sourcePath');
    }

    final dir = Directory(destinationDir);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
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

    await _executeMove(sourcePath, destinationPath, stat.size);

    final logEntry = await actionLogRepository.insert(
      ActionLogEntry(
        actionType: actionType,
        targetPath: sourcePath,
        destinationPath: destinationPath,
        undoData: jsonEncode(<String, Object?>{
          'originalPath': sourcePath,
          'destinationPath': destinationPath,
          'sizeBytes': stat.size,
          ...extraUndoData,
        }),
        createdAt: _clock().toUtc(),
      ),
    );

    return SafeMoveRecord(
      originalPath: sourcePath,
      destinationPath: destinationPath,
      sizeBytes: stat.size,
      actionLogId: logEntry.id ?? 0,
    );
  }

  /// Undoes a previously completed [record], restoring the file to its
  /// original path (avoiding overwriting if a new file appeared there).
  Future<String> undoMove(SafeMoveRecord record) async {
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
        throw SafeMoveException('Could not move file: ${error.message}');
      }
      // EXDEV (cross-device link): copy to staging, verify byte size, then unlink.
    }

    final destDir = _dirname(destinationPath);
    final stagingPath = await _nextStagingPath(destDir, _basename(destinationPath));
    try {
      await _copyVerified(sourcePath, stagingPath, expectedBytes);
      if (await FileSystemEntity.type(destinationPath, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw const SafeMoveException(
          'Destination path appeared concurrently during cross-drive move.',
        );
      }
      await File(stagingPath).rename(destinationPath);
      await File(sourcePath).delete();
    } catch (error) {
      final staging = File(stagingPath);
      if (await staging.exists()) {
        await staging.delete();
      }
      if (error is SafeMoveException) {
        rethrow;
      }
      throw SafeMoveException('Cross-drive move failed: $error');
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
