import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../../../core/database/models/trash_index_entry.dart';
import '../../../core/database/repositories/protected_locations_repository.dart';
import '../../../core/services/protected_location_checker.dart';
import '../../../core/services/safe_trash_service.dart';
import '../../../core/services/settings_service.dart';
import '../../dashboard/domain/file_categorizer.dart';
import '../domain/cleanup_models.dart';
import '../domain/file_finder_models.dart';
import '../domain/file_finder_service.dart';

/// Pure-Dart implementation of [FileFinderService] that scans files in a
/// background isolate, loads local previews, opens folders, and moves
/// selected files to [SafeTrashService].
class LocalFileFinderService implements FileFinderService {
  /// Creates a [LocalFileFinderService].
  LocalFileFinderService({
    required this.safeTrashService,
    this.settingsService,
    this.protectedLocationsRepository,
  });

  /// Safe Trash service used to move and restore files recoverably.
  final SafeTrashService safeTrashService;

  /// Optional settings service used to read the configured scan root path.
  final SettingsService? settingsService;

  /// Optional repository of user-protected locations.
  final ProtectedLocationsRepository? protectedLocationsRepository;

  static const int _maxImagePreviewBytes = 5 * 1024 * 1024;
  static const int _maxTextPreviewBytes = 8 * 1024;

  static const Set<String> _installerExtensions = <String>{
    'deb',
    'rpm',
    'appimage',
    'snap',
    'flatpak',
    'apk',
    'exe',
    'msi',
    'run',
    'bin',
  };

  static const Set<String> _archiveExtensions = <String>{
    'zip',
    'tar',
    'gz',
    'tgz',
    'bz2',
    'xz',
    '7z',
    'rar',
    'zst',
    'lz4',
    'iso',
    'img',
  };

  static const Set<String> _imagePreviewExtensions = <String>{
    'png',
    'jpg',
    'jpeg',
    'gif',
    'webp',
    'bmp',
  };

  static const Set<String> _textPreviewExtensions = <String>{
    'txt',
    'md',
    'markdown',
    'log',
    'json',
    'yaml',
    'yml',
    'csv',
    'tsv',
    'xml',
    'ini',
    'conf',
    'sh',
    'py',
    'dart',
    'js',
    'ts',
    'html',
    'css',
    'sql',
    'toml',
  };

  @override
  Future<FileFinderScanResult> scanFiles({String? rootPath}) async {
    final resolvedRoot = await _resolveRootPath(rootPath);
    final holdingPath = await safeTrashService.holdingDirectoryPath;
    final checker = await ProtectedLocationChecker.load(
      protectedLocationsRepository,
      settingsService: settingsService,
    );
    final userProtectedPaths = checker.userProtectedPaths;
    final now = DateTime.now().toUtc();

    return Isolate.run(
      () => _scanDirectoryInIsolate(
        rootPath: resolvedRoot,
        holdingPath: holdingPath,
        userProtectedPaths: userProtectedPaths,
        nowUtc: now,
      ),
    );
  }

  Future<String> _resolveRootPath(String? overridePath) async {
    if (overridePath != null && overridePath.trim().isNotEmpty) {
      return overridePath.trim();
    }
    final configured = await settingsService?.getString('dashboard_last_root');
    if (configured != null && configured.trim().isNotEmpty) {
      return configured.trim();
    }
    return Platform.environment['HOME'] ?? Directory.current.path;
  }

  @override
  Future<FilePreviewData> loadPreview(ScannedFileItem item) async {
    if (item.previewKind == FilePreviewKind.none) {
      return FilePreviewData(
        path: item.path,
        kind: FilePreviewKind.none,
      );
    }

    final file = File(item.path);
    if (!await file.exists()) {
      return FilePreviewData(
        path: item.path,
        kind: FilePreviewKind.none,
        errorMessage: 'File no longer exists on disk.',
      );
    }

    try {
      if (item.previewKind == FilePreviewKind.image) {
        final length = await file.length();
        if (length > _maxImagePreviewBytes) {
          return FilePreviewData(
            path: item.path,
            kind: FilePreviewKind.none,
            errorMessage: 'Image is larger than 5 MB; inline preview skipped.',
          );
        }
        final bytes = await file.readAsBytes();
        return FilePreviewData(
          path: item.path,
          kind: FilePreviewKind.image,
          imageBytes: bytes,
        );
      }

      final raf = await file.open();
      try {
        final bytes = await raf.read(_maxTextPreviewBytes);
        final snippet = utf8.decode(bytes, allowMalformed: true);
        return FilePreviewData(
          path: item.path,
          kind: FilePreviewKind.text,
          textSnippet: snippet,
        );
      } finally {
        await raf.close();
      }
    } on FileSystemException catch (error) {
      return FilePreviewData(
        path: item.path,
        kind: FilePreviewKind.none,
        errorMessage: error.message,
      );
    }
  }

  @override
  Future<bool> showInFolder(String filePath) async {
    final parentPath = File(filePath).parent.path;
    if (!await Directory(parentPath).exists()) {
      return false;
    }
    try {
      await Process.start(
        'xdg-open',
        <String>['--', parentPath],
        mode: ProcessStartMode.detached,
      );
      return true;
    } on ProcessException {
      return false;
    }
  }

  @override
  Future<CleanupExecutionResult> moveToSafeTrash(
    List<ScannedFileItem> items,
  ) async {
    final movedEntries = <TrashIndexEntry>[];
    final failures = <CleanupFailure>[];
    var recoveredBytes = 0;
    final checker = await ProtectedLocationChecker.load(
      protectedLocationsRepository,
      settingsService: settingsService,
    );

    for (final item in items) {
      final protectedMatch = checker.check(
        item.path,
      );
      if (protectedMatch != null) {
        failures.add(
          CleanupFailure(
            path: item.path,
            reason: protectedMatch.reason,
          ),
        );
        continue;
      }
      try {
        final entry = await safeTrashService.moveToHolding(item.path);
        movedEntries.add(entry);
        recoveredBytes += entry.sizeBytes;
      } catch (error) {
        failures.add(
          CleanupFailure(
            path: item.path,
            reason: error.toString(),
          ),
        );
      }
    }

    return CleanupExecutionResult(
      isDryRun: false,
      recoveredBytes: recoveredBytes,
      cleanedItemCount: movedEntries.length,
      movedEntries: movedEntries,
      failures: failures,
      completedAt: DateTime.now().toUtc(),
    );
  }

  @override
  Future<CleanupUndoResult> undoSafeTrash(CleanupExecutionResult result) async {
    if (result.isDryRun || result.movedEntries.isEmpty) {
      return const CleanupUndoResult(
        restoredCount: 0,
        restoredBytes: 0,
        failures: <CleanupFailure>[],
      );
    }

    var restoredCount = 0;
    var restoredBytes = 0;
    final failures = <CleanupFailure>[];

    for (final entry in result.movedEntries) {
      try {
        final restoreResult = await safeTrashService.restore(entry);
        restoredCount++;
        restoredBytes += restoreResult.entry.sizeBytes;
      } catch (error) {
        failures.add(
          CleanupFailure(
            path: entry.originalPath,
            reason: error.toString(),
          ),
        );
      }
    }

    return CleanupUndoResult(
      restoredCount: restoredCount,
      restoredBytes: restoredBytes,
      failures: failures,
    );
  }

  static FileFinderScanResult _scanDirectoryInIsolate({
    required String rootPath,
    required String holdingPath,
    required List<String> userProtectedPaths,
    required DateTime nowUtc,
  }) {
    final checker = ProtectedLocationChecker(userProtectedPaths);
    final rootDir = Directory(rootPath);
    if (!rootDir.existsSync()) {
      return FileFinderScanResult(
        files: const <ScannedFileItem>[],
        scannedAt: nowUtc,
        scannedDirectoryCount: 0,
        rootPath: rootPath,
      );
    }

    final normalizedHolding = _normalizePath(holdingPath);
    final items = <ScannedFileItem>[];
    final stack = <Directory>[rootDir];
    var directoryCount = 0;

    while (stack.isNotEmpty) {
      final currentDir = stack.removeLast();
      final currentPath = _normalizePath(currentDir.path);
      if (_shouldSkipDirectory(currentPath, normalizedHolding) ||
          checker.isProtected(
            currentPath,
            operation: ProtectedOperation.scan,
          )) {
        continue;
      }

      directoryCount++;
      List<FileSystemEntity> entities;
      try {
        entities = currentDir.listSync(followLinks: false);
      } on FileSystemException {
        continue;
      }

      final siblingNames = <String>{};
      final fileEntities = <File>[];

      for (final entity in entities) {
        final entityName = _basename(entity.path);
        if (entity is Directory) {
          siblingNames.add(entityName.toLowerCase());
          stack.add(entity);
        } else if (entity is File) {
          siblingNames.add(entityName.toLowerCase());
          fileEntities.add(entity);
        }
      }

      for (final file in fileEntities) {
        FileStat stat;
        try {
          stat = file.statSync();
        } on FileSystemException {
          continue;
        }
        if (stat.type != FileSystemEntityType.file) {
          continue;
        }

        final path = file.path;
        if (checker.isProtected(path)) {
          continue;
        }
        final name = _basename(path);
        final folder = file.parent.path;
        final extension = _extractExtension(name);
        final modifiedAt = stat.modified.toUtc();
        final accessedAt = stat.accessed.toUtc();
        final isInstaller = _installerExtensions.contains(extension);
        final isArchive = _archiveExtensions.contains(extension);
        final isUsed = _detectUsedInstallerOrArchive(
          path: path,
          name: name,
          extension: extension,
          isInstaller: isInstaller,
          isArchive: isArchive,
          modifiedAt: modifiedAt,
          accessedAt: accessedAt,
          siblingNames: siblingNames,
          nowUtc: nowUtc,
        );

        items.add(
          ScannedFileItem(
            path: path,
            name: name,
            folder: folder,
            sizeBytes: stat.size,
            modifiedAt: modifiedAt,
            accessedAt: accessedAt,
            category: FileCategorizer.categorize(path),
            extension: extension,
            isInstaller: isInstaller,
            isArchive: isArchive,
            isUsedInstallerOrArchive: isUsed,
            previewKind: _resolvePreviewKind(extension),
          ),
        );
      }
    }

    return FileFinderScanResult(
      files: items,
      scannedAt: nowUtc,
      scannedDirectoryCount: directoryCount,
      rootPath: rootPath,
    );
  }

  static bool _detectUsedInstallerOrArchive({
    required String path,
    required String name,
    required String extension,
    required bool isInstaller,
    required bool isArchive,
    required DateTime modifiedAt,
    required DateTime accessedAt,
    required Set<String> siblingNames,
    required DateTime nowUtc,
  }) {
    if (!isInstaller && !isArchive) {
      return false;
    }

    final age = nowUtc.difference(modifiedAt);
    final stem = _archiveStem(name, extension).toLowerCase();

    // 1. Archive has an extracted sibling directory/file with the same stem.
    if (isArchive && stem.isNotEmpty) {
      for (final sibling in siblingNames) {
        if (sibling == name.toLowerCase()) {
          continue;
        }
        if (sibling == stem || sibling.startsWith('$stem-')) {
          return true;
        }
      }
    }

    // 2. Installer or archive was accessed after modification and is > 7 days old.
    if (accessedAt.difference(modifiedAt).inSeconds >= 60 &&
        age >= const Duration(days: 7)) {
      return true;
    }

    // 3. Installer or archive sitting in Downloads for > 14 days.
    final normalized = path.replaceAll('\\', '/').toLowerCase();
    if (normalized.contains('/downloads/') &&
        age >= const Duration(days: 14)) {
      return true;
    }

    return false;
  }

  static String _archiveStem(String name, String extension) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.tar.gz')) {
      return name.substring(0, name.length - 7);
    }
    if (lower.endsWith('.tar.xz')) {
      return name.substring(0, name.length - 7);
    }
    if (lower.endsWith('.tar.bz2')) {
      return name.substring(0, name.length - 8);
    }
    if (extension.isNotEmpty && lower.endsWith('.$extension')) {
      return name.substring(0, name.length - extension.length - 1);
    }
    return name;
  }

  static FilePreviewKind _resolvePreviewKind(String extension) {
    if (_imagePreviewExtensions.contains(extension)) {
      return FilePreviewKind.image;
    }
    if (_textPreviewExtensions.contains(extension)) {
      return FilePreviewKind.text;
    }
    return FilePreviewKind.none;
  }

  static bool _shouldSkipDirectory(String path, String holdingPath) {
    if (path == holdingPath || path.startsWith('$holdingPath/')) {
      return true;
    }
    const excludedPrefixes = <String>[
      '/proc',
      '/sys',
      '/dev',
      '/run',
      '/snap',
    ];
    for (final prefix in excludedPrefixes) {
      if (path == prefix || path.startsWith('$prefix/')) {
        return true;
      }
    }
    final name = _basename(path);
    return name == '.git' || name == 'node_modules';
  }

  static String _normalizePath(String path) {
    if (path.length > 1 && path.endsWith('/')) {
      return path.substring(0, path.length - 1);
    }
    return path;
  }

  static String _basename(String path) {
    final normalized = path.replaceAll('\\', '/');
    final idx = normalized.lastIndexOf('/');
    if (idx < 0 || idx == normalized.length - 1) {
      return normalized;
    }
    return normalized.substring(idx + 1);
  }

  static String _extractExtension(String fileName) {
    final dotIndex = fileName.lastIndexOf('.');
    if (dotIndex <= 0 || dotIndex == fileName.length - 1) {
      return '';
    }
    return fileName.substring(dotIndex + 1).toLowerCase();
  }
}
