import 'dart:io';

import '../safety/posix_metadata_preserver.dart';
import '../scanner/lazy_analysis_service.dart';
import '../scanner/posix_lstat.dart';
import 'operation_models.dart';

/// Write-boundary checkpoints where fault-injection tests can simulate
/// crashes, `ENOSPC`, `EACCES`, or volume disconnects.
enum OperationWriteBoundary {
  /// Before creating or writing a `.staging.*` file.
  beforeStagingWrite,

  /// Mid-way through writing a cross-drive `.staging.*` copy.
  midStagingWrite,

  /// After staging file is flushed, before SHA-256 / size verification.
  afterStagingWriteBeforeVerify,

  /// After cross-drive copy is verified, before removing the source (`SAF-06`).
  afterVerifyBeforeSourceRemove,

  /// After atomic rename to final destination.
  afterDestinationCommit,

  /// Before deleting an item during permanent purge.
  beforePurgeDelete,
}

/// Optional callback invoked at [OperationWriteBoundary] checkpoints.
typedef OperationWriteFaultHook =
    Future<void> Function(OperationWriteBoundary boundary, String path);

/// Result of a cross-device or same-device file/directory transfer.
class OperationTransferResult {
  /// Creates an [OperationTransferResult].
  const OperationTransferResult({
    required this.bytesTransferred,
    required this.usedCrossDeviceCopy,
    this.verifiedSha256,
  });

  /// Logical bytes transferred.
  final int bytesTransferred;

  /// `true` if a cross-filesystem staged copy + verification was performed.
  final bool usedCrossDeviceCopy;

  /// Verified SHA-256 digest when [usedCrossDeviceCopy] is `true` for a file.
  final String? verifiedSha256;
}

/// Checks whether the storage volume hosting a path is still mounted and
/// matches its expected device identity (`SAF-10`).
abstract interface class VolumePresenceChecker {
  /// Returns `true` if the volume for [path] is still online and (when
  /// [expectedDeviceId] is provided) still resolves to that `st_dev`.
  Future<bool> isVolumeAvailable(String path, {int? expectedDeviceId});
}

/// Linux implementation of [VolumePresenceChecker] using `PosixLstat` on the
/// nearest existing ancestor directory.
class LinuxVolumePresenceChecker implements VolumePresenceChecker {
  /// Creates a [LinuxVolumePresenceChecker].
  const LinuxVolumePresenceChecker();

  @override
  Future<bool> isVolumeAvailable(String path, {int? expectedDeviceId}) async {
    if (expectedDeviceId == null) {
      return true;
    }
    final lstat = PosixLstat();
    try {
      var current = path;
      while (current.isNotEmpty) {
        final stat = lstat.lstat(current);
        if (stat != null) {
          return stat.deviceId == expectedDeviceId;
        }
        final parent = File(current).parent.path;
        if (parent == current) {
          break;
        }
        current = parent;
      }
      return false;
    } finally {
      lstat.dispose();
    }
  }
}

/// Pure-Dart filesystem abstraction for [OperationPipeline] supporting atomic
/// rename, verified cross-drive copy (`SAF-06`), metadata preservation (`SAF-05`),
/// staging cleanup (`OPS-08`), and deterministic fault injection.
abstract interface class OperationFileSystem {
  /// Returns the [FileSystemEntityType] at [path] without following symlinks.
  Future<FileSystemEntityType> entityType(String path);

  /// Returns `true` if the volume hosting [path] is still connected (`SAF-10`).
  Future<bool> isVolumeAvailable(String path, {int? expectedDeviceId});

  /// Returns `true` if [sourcePath] and [destinationParentDir] reside on
  /// different filesystem devices (`st_dev`).
  Future<bool> isCrossDevice(String sourcePath, String destinationParentDir);

  /// Returns available free bytes on the filesystem containing [directoryPath],
  /// or `null` if unavailable.
  Future<int?> availableFreeBytes(String directoryPath);

  /// Ensures [directoryPath] exists.
  Future<void> ensureDirectory(String directoryPath);

  /// Moves [sourcePath] to [destinationPath], never overwriting an existing
  /// destination.
  ///
  /// On the same filesystem, performs an atomic rename. Across filesystems (or
  /// on `EXDEV`), copies to [stagingPath], verifies size + SHA-256, preserves
  /// permissions/timestamps, atomically renames [stagingPath] to
  /// [destinationPath], and removes [sourcePath] only after verification.
  Future<OperationTransferResult> moveEntity({
    required String sourcePath,
    required String destinationPath,
    required String stagingPath,
    bool forceCrossDevice = false,
    Future<void> Function(String stagingPath)? onStagingStarted,
    Future<void> Function(String sha256)? onCopyVerified,
  });

  /// Permanently deletes [path] (regular file, symlink, or directory).
  Future<void> deleteEntity(String path);

  /// Removes an orphaned `.staging.*` file or directory if present.
  Future<bool> cleanupStagingPath(String stagingPath);
}

/// Exception thrown by [OperationFileSystem] with a classified
/// [OperationFailureCode].
class OperationIoException implements Exception {
  /// Creates an [OperationIoException].
  const OperationIoException({
    required this.code,
    required this.message,
    this.path,
  });

  /// Structured failure code.
  final OperationFailureCode code;

  /// Plain-language error message.
  final String message;

  /// Path involved, if any.
  final String? path;

  @override
  String toString() => message;
}

/// Local Linux implementation of [OperationFileSystem].
class LocalOperationFileSystem implements OperationFileSystem {
  /// Creates a [LocalOperationFileSystem].
  LocalOperationFileSystem({
    PosixMetadataPreserver? metadataPreserver,
    VolumePresenceChecker? volumePresenceChecker,
    this.writeFaultHook,
    this.freeSpaceOverride,
  }) : _metadataPreserver = metadataPreserver ?? PosixMetadataPreserver(),
       _volumePresenceChecker =
           volumePresenceChecker ?? const LinuxVolumePresenceChecker();

  final PosixMetadataPreserver _metadataPreserver;
  final VolumePresenceChecker _volumePresenceChecker;

  /// Optional fault-injection hook invoked at write boundaries.
  final OperationWriteFaultHook? writeFaultHook;

  /// Optional override for available free bytes in tests.
  final Future<int?> Function(String directoryPath)? freeSpaceOverride;

  @override
  Future<FileSystemEntityType> entityType(String path) {
    return FileSystemEntity.type(path, followLinks: false);
  }

  @override
  Future<bool> isVolumeAvailable(String path, {int? expectedDeviceId}) {
    return _volumePresenceChecker.isVolumeAvailable(
      path,
      expectedDeviceId: expectedDeviceId,
    );
  }

  @override
  Future<bool> isCrossDevice(
    String sourcePath,
    String destinationParentDir,
  ) async {
    final lstat = PosixLstat();
    try {
      final srcStat = lstat.lstat(sourcePath);
      final dstStat = lstat.lstat(destinationParentDir);
      if (srcStat == null || dstStat == null) {
        return false;
      }
      return srcStat.deviceId != dstStat.deviceId;
    } finally {
      lstat.dispose();
    }
  }

  @override
  Future<int?> availableFreeBytes(String directoryPath) async {
    final override = freeSpaceOverride;
    if (override != null) {
      return override(directoryPath);
    }
    try {
      final result = await Process.run('df', <String>[
        '-B1',
        '--output=avail',
        directoryPath,
      ]);
      if (result.exitCode != 0) {
        return null;
      }
      final lines = (result.stdout as String)
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty)
          .toList(growable: false);
      if (lines.length < 2) {
        return null;
      }
      return int.tryParse(lines.last);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> ensureDirectory(String directoryPath) async {
    try {
      final dir = Directory(directoryPath);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
    } on FileSystemException catch (error) {
      throw _mapFsException(error, directoryPath);
    }
  }

  @override
  Future<OperationTransferResult> moveEntity({
    required String sourcePath,
    required String destinationPath,
    required String stagingPath,
    bool forceCrossDevice = false,
    Future<void> Function(String stagingPath)? onStagingStarted,
    Future<void> Function(String sha256)? onCopyVerified,
  }) async {
    final srcType = await entityType(sourcePath);
    if (srcType == FileSystemEntityType.notFound) {
      throw OperationIoException(
        code: OperationFailureCode.sourceMissing,
        message: 'Source no longer exists: $sourcePath',
        path: sourcePath,
      );
    }

    // Never overwrite a conflicting destination file silently.
    final dstType = await entityType(destinationPath);
    if (dstType != FileSystemEntityType.notFound) {
      throw OperationIoException(
        code: OperationFailureCode.destinationConflict,
        message: 'Destination already exists: $destinationPath',
        path: destinationPath,
      );
    }

    final destParent = File(destinationPath).parent.path;
    await ensureDirectory(destParent);

    final sizeBytes = srcType == FileSystemEntityType.directory
        ? await _measureDirectoryBytes(Directory(sourcePath))
        : (await File(sourcePath).stat()).size;

    final crossDevice =
        forceCrossDevice || await isCrossDevice(sourcePath, destParent);

    if (!crossDevice) {
      try {
        if (srcType == FileSystemEntityType.directory) {
          await Directory(sourcePath).rename(destinationPath);
        } else {
          await File(sourcePath).rename(destinationPath);
        }
        await writeFaultHook?.call(
          OperationWriteBoundary.afterDestinationCommit,
          destinationPath,
        );
        return OperationTransferResult(
          bytesTransferred: sizeBytes,
          usedCrossDeviceCopy: false,
        );
      } on FileSystemException catch (error) {
        if (error.osError?.errorCode != 18) {
          throw _mapFsException(error, sourcePath);
        }
        // Fall through to EXDEV cross-device copy.
      }
    }

    // Cross-device copy + verification + metadata preservation (SAF-05, SAF-06).
    return _crossDeviceMove(
      sourcePath: sourcePath,
      destinationPath: destinationPath,
      stagingPath: stagingPath,
      srcType: srcType,
      sizeBytes: sizeBytes,
      onStagingStarted: onStagingStarted,
      onCopyVerified: onCopyVerified,
    );
  }

  Future<OperationTransferResult> _crossDeviceMove({
    required String sourcePath,
    required String destinationPath,
    required String stagingPath,
    required FileSystemEntityType srcType,
    required int sizeBytes,
    Future<void> Function(String stagingPath)? onStagingStarted,
    Future<void> Function(String sha256)? onCopyVerified,
  }) async {
    final destParent = File(destinationPath).parent.path;
    final freeBytes = await availableFreeBytes(destParent);
    if (freeBytes != null && freeBytes < sizeBytes) {
      throw OperationIoException(
        code: OperationFailureCode.diskFull,
        message: 'Not enough free space on destination volume.',
        path: destParent,
      );
    }

    await writeFaultHook?.call(
      OperationWriteBoundary.beforeStagingWrite,
      stagingPath,
    );
    await onStagingStarted?.call(stagingPath);

    if (srcType == FileSystemEntityType.directory) {
      return _crossDeviceMoveDirectory(
        sourcePath: sourcePath,
        destinationPath: destinationPath,
        stagingPath: stagingPath,
        sizeBytes: sizeBytes,
        onCopyVerified: onCopyVerified,
      );
    }

    final metadata = await _metadataPreserver.capture(sourcePath);
    final sourceSha256 = DefaultLazyAnalysisService.computeSha256Sync(
      sourcePath,
    );

    try {
      await _copyFileChunked(sourcePath, stagingPath);
      await writeFaultHook?.call(
        OperationWriteBoundary.afterStagingWriteBeforeVerify,
        stagingPath,
      );

      final stagedStat = await File(stagingPath).stat();
      if (stagedStat.size != sizeBytes) {
        throw OperationIoException(
          code: OperationFailureCode.verificationFailed,
          message:
              'Cross-drive copy size mismatch for $sourcePath '
              '(expected $sizeBytes, got ${stagedStat.size}).',
          path: stagingPath,
        );
      }

      final stagedSha256 = DefaultLazyAnalysisService.computeSha256Sync(
        stagingPath,
      );
      if (stagedSha256 != sourceSha256) {
        throw OperationIoException(
          code: OperationFailureCode.verificationFailed,
          message: 'Cross-drive copy checksum mismatch for $sourcePath.',
          path: stagingPath,
        );
      }

      if (metadata != null) {
        await _metadataPreserver.apply(stagingPath, metadata);
      }

      await onCopyVerified?.call(stagedSha256);
      await writeFaultHook?.call(
        OperationWriteBoundary.afterVerifyBeforeSourceRemove,
        stagingPath,
      );

      // Re-check destination non-conflict right before atomic rename.
      if (await entityType(destinationPath) != FileSystemEntityType.notFound) {
        throw OperationIoException(
          code: OperationFailureCode.destinationConflict,
          message: 'Destination already exists: $destinationPath',
          path: destinationPath,
        );
      }

      await File(stagingPath).rename(destinationPath);
      await writeFaultHook?.call(
        OperationWriteBoundary.afterDestinationCommit,
        destinationPath,
      );

      // Only remove source after verified destination exists.
      await File(sourcePath).delete();

      return OperationTransferResult(
        bytesTransferred: sizeBytes,
        usedCrossDeviceCopy: true,
        verifiedSha256: stagedSha256,
      );
    } on OperationIoException {
      await cleanupStagingPath(stagingPath);
      rethrow;
    } on FileSystemException catch (error) {
      await cleanupStagingPath(stagingPath);
      throw _mapFsException(error, stagingPath);
    }
  }

  Future<OperationTransferResult> _crossDeviceMoveDirectory({
    required String sourcePath,
    required String destinationPath,
    required String stagingPath,
    required int sizeBytes,
    Future<void> Function(String sha256)? onCopyVerified,
  }) async {
    final dirMeta = await _metadataPreserver.capture(sourcePath);
    try {
      await _copyDirectoryRecursive(
        Directory(sourcePath),
        Directory(stagingPath),
      );
      await writeFaultHook?.call(
        OperationWriteBoundary.afterStagingWriteBeforeVerify,
        stagingPath,
      );

      final verified = await _verifyDirectoryContents(
        Directory(sourcePath),
        Directory(stagingPath),
      );
      if (!verified) {
        throw OperationIoException(
          code: OperationFailureCode.verificationFailed,
          message: 'Cross-drive directory copy verification failed.',
          path: stagingPath,
        );
      }

      if (dirMeta != null) {
        await _metadataPreserver.apply(stagingPath, dirMeta);
      }
      await onCopyVerified?.call('dir-verified');
      await writeFaultHook?.call(
        OperationWriteBoundary.afterVerifyBeforeSourceRemove,
        stagingPath,
      );

      if (await entityType(destinationPath) != FileSystemEntityType.notFound) {
        throw OperationIoException(
          code: OperationFailureCode.destinationConflict,
          message: 'Destination already exists: $destinationPath',
          path: destinationPath,
        );
      }

      await Directory(stagingPath).rename(destinationPath);
      await writeFaultHook?.call(
        OperationWriteBoundary.afterDestinationCommit,
        destinationPath,
      );
      await Directory(sourcePath).delete(recursive: true);

      return OperationTransferResult(
        bytesTransferred: sizeBytes,
        usedCrossDeviceCopy: true,
        verifiedSha256: 'dir-verified',
      );
    } on OperationIoException {
      await cleanupStagingPath(stagingPath);
      rethrow;
    } on FileSystemException catch (error) {
      await cleanupStagingPath(stagingPath);
      throw _mapFsException(error, stagingPath);
    }
  }

  Future<void> _copyFileChunked(String sourcePath, String stagingPath) async {
    final input = await File(sourcePath).open();
    final output = await File(stagingPath).open(mode: FileMode.writeOnly);
    try {
      const chunkSize = 256 * 1024;
      var firstChunk = true;
      while (true) {
        final bytes = await input.read(chunkSize);
        if (bytes.isEmpty) {
          break;
        }
        await output.writeFrom(bytes);
        if (firstChunk) {
          firstChunk = false;
          await writeFaultHook?.call(
            OperationWriteBoundary.midStagingWrite,
            stagingPath,
          );
        }
      }
      await output.flush();
    } finally {
      await output.close();
      await input.close();
    }
  }

  Future<void> _copyDirectoryRecursive(
    Directory source,
    Directory target,
  ) async {
    await target.create(recursive: true);
    await for (final entity in source.list(followLinks: false)) {
      final name = _baseName(entity.path);
      final targetChild = _join(target.path, name);
      if (entity is Directory) {
        final meta = await _metadataPreserver.capture(entity.path);
        await _copyDirectoryRecursive(entity, Directory(targetChild));
        if (meta != null) {
          await _metadataPreserver.apply(targetChild, meta);
        }
      } else if (entity is File) {
        final meta = await _metadataPreserver.capture(entity.path);
        await _copyFileChunked(entity.path, targetChild);
        if (meta != null) {
          await _metadataPreserver.apply(targetChild, meta);
        }
      } else if (entity is Link) {
        final linkTarget = await entity.target();
        await Link(targetChild).create(linkTarget);
      }
    }
  }

  Future<bool> _verifyDirectoryContents(
    Directory source,
    Directory target,
  ) async {
    await for (final entity in source.list(followLinks: false)) {
      final name = _baseName(entity.path);
      final targetChild = _join(target.path, name);
      if (entity is Directory) {
        if (!await Directory(targetChild).exists()) {
          return false;
        }
        if (!await _verifyDirectoryContents(entity, Directory(targetChild))) {
          return false;
        }
      } else if (entity is File) {
        final targetFile = File(targetChild);
        if (!await targetFile.exists()) {
          return false;
        }
        final srcSize = (await entity.stat()).size;
        final dstSize = (await targetFile.stat()).size;
        if (srcSize != dstSize) {
          return false;
        }
        final srcHash = DefaultLazyAnalysisService.computeSha256Sync(
          entity.path,
        );
        final dstHash = DefaultLazyAnalysisService.computeSha256Sync(
          targetChild,
        );
        if (srcHash != dstHash) {
          return false;
        }
      }
    }
    return true;
  }

  Future<int> _measureDirectoryBytes(Directory dir) async {
    var total = 0;
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        total += (await entity.stat()).size;
      }
    }
    return total;
  }

  @override
  Future<void> deleteEntity(String path) async {
    await writeFaultHook?.call(OperationWriteBoundary.beforePurgeDelete, path);
    try {
      final type = await entityType(path);
      if (type == FileSystemEntityType.notFound) {
        return;
      }
      if (type == FileSystemEntityType.directory) {
        await Directory(path).delete(recursive: true);
      } else if (type == FileSystemEntityType.link) {
        await Link(path).delete();
      } else {
        await File(path).delete();
      }
    } on FileSystemException catch (error) {
      throw _mapFsException(error, path);
    }
  }

  @override
  Future<bool> cleanupStagingPath(String stagingPath) async {
    try {
      final type = await entityType(stagingPath);
      if (type == FileSystemEntityType.notFound) {
        return false;
      }
      if (type == FileSystemEntityType.directory) {
        await Directory(stagingPath).delete(recursive: true);
      } else {
        await File(stagingPath).delete();
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  OperationIoException _mapFsException(FileSystemException error, String path) {
    final code = error.osError?.errorCode;
    if (code == 28) {
      return OperationIoException(
        code: OperationFailureCode.diskFull,
        message: 'Disk full while writing to $path.',
        path: path,
      );
    }
    if (code == 13 || code == 1) {
      return OperationIoException(
        code: OperationFailureCode.permissionDenied,
        message: 'Permission denied for $path.',
        path: path,
      );
    }
    if (code == 19 || code == 5 || code == 6 || code == 107) {
      return OperationIoException(
        code: OperationFailureCode.volumeDisconnected,
        message: 'Storage volume disconnected while accessing $path.',
        path: path,
      );
    }
    if (code == 2) {
      return OperationIoException(
        code: OperationFailureCode.sourceMissing,
        message: 'Path not found: $path',
        path: path,
      );
    }
    return OperationIoException(
      code: OperationFailureCode.other,
      message: error.message,
      path: path,
    );
  }

  String _baseName(String path) {
    final normalized = path.endsWith('/') && path.length > 1
        ? path.substring(0, path.length - 1)
        : path;
    final idx = normalized.lastIndexOf('/');
    return idx < 0 ? normalized : normalized.substring(idx + 1);
  }

  String _join(String parent, String child) {
    return parent.endsWith('/') ? '$parent$child' : '$parent/$child';
  }
}
