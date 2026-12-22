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

  /// Returns the recursive size in bytes of the directory at [path].
  Future<int> directorySize(String path);

  /// Ensures [path] exists as a directory, creating parents recursively.
  Future<void> ensureDirectory(String path);

  /// Renames or moves [sourcePath] to [destinationPath].
  Future<void> rename(String sourcePath, String destinationPath);

  /// Copies the file at [sourcePath] to [destinationPath].
  Future<void> copyFile(String sourcePath, String destinationPath);

  /// Recursively copies the directory at [sourcePath] to [destinationPath].
  Future<void> copyDirectory(String sourcePath, String destinationPath);

  /// Verifies that [firstPath] and [secondPath] have identical byte contents.
  Future<bool> verifyIdentical(String firstPath, String secondPath);

  /// Verifies that directories [firstPath] and [secondPath] contain identical
  /// regular files and sizes.
  Future<bool> verifyDirectoryIdentical(String firstPath, String secondPath);

  /// Deletes the file at [path].
  Future<void> deleteFile(String path);

  /// Recursively deletes the directory at [path].
  Future<void> deleteDirectory(String path);

  /// Writes UTF-8 [contents] to [path], creating or overwriting the file.
  Future<void> writeString(String path, String contents);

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
  Future<int> directorySize(String path) async {
    var total = 0;
    final dir = Directory(path);
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        try {
          total += await entity.length();
        } on FileSystemException {
          // Ignore transient files disappearing during traversal.
        }
      }
    }
    return total;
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
    final type = await entityType(sourcePath);
    if (type == FileSystemEntityType.directory) {
      await Directory(sourcePath).rename(destinationPath);
      return;
    }
    await File(sourcePath).rename(destinationPath);
  }

  @override
  Future<void> copyFile(String sourcePath, String destinationPath) async {
    await File(sourcePath).copy(destinationPath);
  }

  @override
  Future<void> copyDirectory(String sourcePath, String destinationPath) async {
    await ensureDirectory(destinationPath);
    final source = Directory(sourcePath);
    await for (final entity in source.list(followLinks: false)) {
      final name = _baseName(entity.path);
      final target = _joinPaths(destinationPath, name);
      if (entity is Directory) {
        await copyDirectory(entity.path, target);
      } else if (entity is File) {
        await entity.copy(target);
      }
    }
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
  Future<bool> verifyDirectoryIdentical(
    String firstPath,
    String secondPath,
  ) async {
    final firstDir = Directory(firstPath);
    final secondDir = Directory(secondPath);
    if (!await firstDir.exists() || !await secondDir.exists()) {
      return false;
    }

    final firstFiles = await _collectRelativeFileSizes(firstPath);
    final secondFiles = await _collectRelativeFileSizes(secondPath);
    if (firstFiles.length != secondFiles.length) {
      return false;
    }
    for (final entry in firstFiles.entries) {
      if (secondFiles[entry.key] != entry.value) {
        return false;
      }
    }
    return true;
  }

  @override
  Future<void> deleteFile(String path) async {
    await File(path).delete();
  }

  @override
  Future<void> deleteDirectory(String path) async {
    await Directory(path).delete(recursive: true);
  }

  @override
  Future<void> writeString(String path, String contents) async {
    await File(path).writeAsString(contents, flush: true);
  }

  static Future<Map<String, int>> _collectRelativeFileSizes(String root) async {
    final result = <String, int>{};
    final normalizedRoot = root.endsWith('/') && root.length > 1
        ? root.substring(0, root.length - 1)
        : root;
    final prefixLen = normalizedRoot.length + 1;
    await for (final entity in Directory(normalizedRoot)
        .list(recursive: true, followLinks: false)) {
      if (entity is File) {
        final rel = entity.path.length > prefixLen
            ? entity.path.substring(prefixLen)
            : entity.path;
        result[rel] = await entity.length();
      }
    }
    return result;
  }

  static String _baseName(String path) {
    final idx = path.lastIndexOf('/');
    return idx < 0 ? path : path.substring(idx + 1);
  }

  static String _joinPaths(String left, String right) {
    if (left.endsWith('/')) {
      return '$left$right';
    }
    return '$left/$right';
  }

  @override
  Future<int?> availableSpaceBytes(String directoryPath) async {
    try {
      final result =
          await Process.run('df', <String>['-Pk', '--', directoryPath]);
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
