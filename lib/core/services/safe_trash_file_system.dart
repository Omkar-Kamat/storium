import 'dart:io';

/// Filesystem abstraction used by [SafeTrashService] so all file operations
/// and failure modes (cross-device moves, permission errors, low disk space)
/// can be unit-tested in isolation.
abstract interface class SafeTrashFileSystem {
  /// Returns `true` if any entity (file, directory, or link) exists at [path].
  Future<bool> exists(String path);

  /// Returns the [FileSystemEntityType] at [path].
  Future<FileSystemEntityType> entityType(
    String path, {
    bool followLinks = false,
  });

  /// Returns the size in bytes of the file at [path].
  Future<int> fileSize(String path);

  /// Ensures [path] exists as a directory, creating parents recursively.
  Future<void> ensureDirectory(String path);

  /// Renames or moves [sourcePath] to [destinationPath].
  Future<void> rename(String sourcePath, String destinationPath);

  /// Copies the file at [sourcePath] to [destinationPath].
  Future<void> copyFile(String sourcePath, String destinationPath);

  /// Verifies that [firstPath] and [secondPath] have identical byte contents.
  Future<bool> verifyIdentical(String firstPath, String secondPath);

  /// Deletes the file at [path].
  Future<void> deleteFile(String path);

  /// Returns available free bytes on the filesystem containing [directoryPath],
  /// or `null` if free space cannot be determined.
  Future<int?> availableSpaceBytes(String directoryPath);
}

/// Default `dart:io`-backed implementation of [SafeTrashFileSystem] for Linux.
class LocalSafeTrashFileSystem implements SafeTrashFileSystem {
  /// Creates a [LocalSafeTrashFileSystem].
  const LocalSafeTrashFileSystem();

  @override
  Future<bool> exists(String path) async {
    final type = await FileSystemEntity.type(path, followLinks: false);
    return type != FileSystemEntityType.notFound;
  }

  @override
  Future<FileSystemEntityType> entityType(
    String path, {
    bool followLinks = false,
  }) {
    return FileSystemEntity.type(path, followLinks: followLinks);
  }

  @override
  Future<int> fileSize(String path) {
    return File(path).length();
  }

  @override
  Future<void> ensureDirectory(String path) async {
    final dir = Directory(path);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
  }

  @override
  Future<void> rename(String sourcePath, String destinationPath) async {
    await File(sourcePath).rename(destinationPath);
  }

  @override
  Future<void> copyFile(String sourcePath, String destinationPath) async {
    await File(sourcePath).copy(destinationPath);
  }

  @override
  Future<bool> verifyIdentical(String firstPath, String secondPath) async {
    final first = File(firstPath);
    final second = File(secondPath);
    if (!await first.exists() || !await second.exists()) {
      return false;
    }

    final firstLength = await first.length();
    final secondLength = await second.length();
    if (firstLength != secondLength) {
      return false;
    }
    if (firstLength == 0) {
      return true;
    }

    final firstRaf = await first.open();
    final secondRaf = await second.open();
    try {
      const chunkSize = 64 * 1024;
      while (true) {
        final chunkA = await firstRaf.read(chunkSize);
        final chunkB = await secondRaf.read(chunkSize);
        if (chunkA.length != chunkB.length) {
          return false;
        }
        if (chunkA.isEmpty) {
          return true;
        }
        for (var i = 0; i < chunkA.length; i++) {
          if (chunkA[i] != chunkB[i]) {
            return false;
          }
        }
      }
    } finally {
      await firstRaf.close();
      await secondRaf.close();
    }
  }

  @override
  Future<void> deleteFile(String path) async {
    await File(path).delete();
  }

  @override
  Future<int?> availableSpaceBytes(String directoryPath) async {
    try {
      final result = await Process.run('df', <String>['-Pk', directoryPath]);
      if (result.exitCode != 0) {
        return null;
      }
      final lines = (result.stdout as String)
          .trim()
          .split('\n')
          .where((line) => line.trim().isNotEmpty)
          .toList(growable: false);
      if (lines.length < 2) {
        return null;
      }
      final parts = lines.last.trim().split(RegExp(r'\s+'));
      if (parts.length < 4) {
        return null;
      }
      final availableKiB = int.tryParse(parts[3]);
      if (availableKiB == null) {
        return null;
      }
      return availableKiB * 1024;
    } on ProcessException {
      return null;
    }
  }
}
