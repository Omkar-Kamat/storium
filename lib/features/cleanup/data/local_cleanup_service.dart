import 'dart:io';
import 'dart:isolate';

import '../../../core/database/models/trash_index_entry.dart';
import '../../../core/database/repositories/protected_locations_repository.dart';
import '../../../core/safety/safety_models.dart';
import '../../../core/safety/safety_policy.dart';
import '../../../core/services/protected_location_checker.dart';
import '../../../core/services/safe_trash_models.dart';
import '../../../core/services/safe_trash_service.dart';
import '../../../core/services/settings_service.dart';
import '../domain/cleanup_models.dart';
import '../domain/cleanup_service.dart';

/// Pure-Dart local implementation of [CleanupService] that scans Linux cleanup
/// locations in a background isolate and routes all removals through
/// [SafeTrashService].
class LocalCleanupService implements CleanupService {
  /// Creates a [LocalCleanupService].
  LocalCleanupService({
    required this.safeTrashService,
    this.protectedLocationsRepository,
    this.settingsService,
    String? homeDirectoryPath,
    this.oldLogsPath = '/var/log',
    this.packageDownloadsPath = '/var/cache/apt/archives',
    this.crashReportsPath = '/var/crash',
    DateTime Function()? clock,
    SafetyPolicy? safetyPolicy,
  })  : _explicitHomePath = homeDirectoryPath,
        _clock = clock ?? _defaultUtcClock,
        _safetyPolicy = safetyPolicy ??
            DefaultSafetyPolicy(
              settingsService: settingsService,
              protectedLocationsRepository: protectedLocationsRepository,
              homeDirectoryPath: homeDirectoryPath,
            );

  /// Notice displayed for categories that require administrator privileges.
  static const String adminPhaseNotice = 'Handled in the Updates phase';

  static const List<String> _browserCacheSubdirs = <String>[
    'google-chrome',
    'chromium',
    'mozilla/firefox',
    'BraveSoftware',
    'microsoft-edge',
    'opera',
    'vivaldi',
  ];

  /// Service used to move home-directory files to recoverable holding and undo.
  final SafeTrashService safeTrashService;

  /// Optional repository of user-protected locations.
  final ProtectedLocationsRepository? protectedLocationsRepository;

  /// Optional settings service used to read legacy `never_touch_folders`.
  final SettingsService? settingsService;

  /// Directory scanned for old system log archives.
  final String oldLogsPath;

  /// Directory scanned for leftover system package downloads.
  final String packageDownloadsPath;

  /// Directory scanned for system crash reports.
  final String crashReportsPath;

  final String? _explicitHomePath;
  final DateTime Function() _clock;
  final SafetyPolicy _safetyPolicy;

  static DateTime _defaultUtcClock() => DateTime.now().toUtc();

  String _resolveHomePath() {
    final explicit = _explicitHomePath;
    if (explicit != null && explicit.trim().isNotEmpty) {
      return _normalizeDirPath(explicit.trim());
    }
    final envHome = Platform.environment['HOME'];
    if (envHome != null && envHome.trim().isNotEmpty) {
      return _normalizeDirPath(envHome.trim());
    }
    return '/';
  }

  @override
  Future<CleanupScanResult> scanCategories() async {
    final homePath = _resolveHomePath();
    final config = _ScanConfig(
      homePath: homePath,
      oldLogsPath: _normalizeDirPath(oldLogsPath),
      packageDownloadsPath: _normalizeDirPath(packageDownloadsPath),
      crashReportsPath: _normalizeDirPath(crashReportsPath),
      browserCacheSubdirs: _browserCacheSubdirs,
    );

    final categories = await Isolate.run(() => _scanInIsolate(config));
    final checker = await ProtectedLocationChecker.load(
      protectedLocationsRepository,
      settingsService: settingsService,
      homeDirectoryPath: homePath,
    );
    final filteredCategories = categories.map((category) {
      if (category.requiresAdmin) {
        return category;
      }
      final allowedItems = checker.filterAllowed(
        category.items,
        (item) => item.path,
      );
      final totalBytes = allowedItems.fold<int>(
        0,
        (sum, item) => sum + item.sizeBytes,
      );
      return CleanupCategory(
        id: category.id,
        title: category.title,
        explanation: category.explanation,
        requiresAdmin: category.requiresAdmin,
        adminNotice: category.adminNotice,
        accessRestricted: category.accessRestricted,
        items: allowedItems,
        totalBytes: totalBytes,
      );
    }).toList(growable: false);
    return CleanupScanResult(
      categories: filteredCategories,
      scannedAt: _clock().toUtc(),
    );
  }

  @override
  Future<CleanupExecutionResult> cleanSelected({
    required List<CleanupCategory> categories,
    required bool dryRun,
  }) async {
    final safeCategories = categories.where((c) => !c.requiresAdmin).toList();
    final seenPaths = <String>{};
    final itemsToClean = <CleanupItem>[];

    for (final category in safeCategories) {
      for (final item in category.items) {
        if (seenPaths.add(item.path)) {
          itemsToClean.add(item);
        }
      }
    }

    if (dryRun) {
      final totalBytes = itemsToClean.fold<int>(
        0,
        (sum, item) => sum + item.sizeBytes,
      );
      return CleanupExecutionResult(
        isDryRun: true,
        recoveredBytes: totalBytes,
        cleanedItemCount: itemsToClean.length,
        movedEntries: const <TrashIndexEntry>[],
        failures: const <CleanupFailure>[],
        completedAt: _clock().toUtc(),
      );
    }

    await _safetyPolicy.ensureWritable(
      entryPoint: SafetyEntryPoint.ui,
      operation: SafetyOperationKind.cleanup,
    );

    final movedEntries = <TrashIndexEntry>[];
    final failures = <CleanupFailure>[];
    var recoveredBytes = 0;
    final checker = await ProtectedLocationChecker.load(
      protectedLocationsRepository,
      settingsService: settingsService,
      homeDirectoryPath: _resolveHomePath(),
    );

    for (final item in itemsToClean) {
      final protectedMatch = checker.check(
        item.path,
      );
      if (protectedMatch != null) {
        failures.add(
          CleanupFailure(path: item.path, reason: protectedMatch.reason),
        );
        continue;
      }
      try {
        final entry = await safeTrashService.moveToHolding(item.path);
        movedEntries.add(entry);
        recoveredBytes += entry.sizeBytes;
      } on SafeTrashException catch (error) {
        failures.add(
          CleanupFailure(path: item.path, reason: error.message),
        );
      } catch (error) {
        failures.add(
          CleanupFailure(path: item.path, reason: error.toString()),
        );
      }
    }

    return CleanupExecutionResult(
      isDryRun: false,
      recoveredBytes: recoveredBytes,
      cleanedItemCount: movedEntries.length,
      movedEntries: movedEntries,
      failures: failures,
      completedAt: _clock().toUtc(),
    );
  }

  @override
  Future<CleanupUndoResult> undoCleanup(CleanupExecutionResult result) async {
    if (result.isDryRun || result.undone || result.movedEntries.isEmpty) {
      return const CleanupUndoResult(
        restoredCount: 0,
        restoredBytes: 0,
        failures: <CleanupFailure>[],
      );
    }

    await _safetyPolicy.ensureWritable(
      entryPoint: SafetyEntryPoint.ui,
      operation: SafetyOperationKind.restore,
    );

    var restoredCount = 0;
    var restoredBytes = 0;
    final failures = <CleanupFailure>[];

    for (final entry in result.movedEntries.reversed) {
      try {
        final restoreResult = await safeTrashService.restore(entry);
        if (restoreResult.status == RestoreStatus.restored) {
          restoredCount++;
          restoredBytes += entry.sizeBytes;
        } else {
          failures.add(
            CleanupFailure(
              path: entry.originalPath,
              reason: 'Original location is already occupied.',
            ),
          );
        }
      } on SafeTrashException catch (error) {
        failures.add(
          CleanupFailure(path: entry.originalPath, reason: error.message),
        );
      } catch (error) {
        failures.add(
          CleanupFailure(path: entry.originalPath, reason: error.toString()),
        );
      }
    }

    return CleanupUndoResult(
      restoredCount: restoredCount,
      restoredBytes: restoredBytes,
      failures: failures,
    );
  }
}

class _ScanConfig {
  const _ScanConfig({
    required this.homePath,
    required this.oldLogsPath,
    required this.packageDownloadsPath,
    required this.crashReportsPath,
    required this.browserCacheSubdirs,
  });

  final String homePath;
  final String oldLogsPath;
  final String packageDownloadsPath;
  final String crashReportsPath;
  final List<String> browserCacheSubdirs;
}

class _DirectoryScanOutput {
  const _DirectoryScanOutput({
    required this.items,
    required this.totalBytes,
    required this.accessRestricted,
  });

  final List<CleanupItem> items;
  final int totalBytes;
  final bool accessRestricted;
}

List<CleanupCategory> _scanInIsolate(_ScanConfig config) {
  final cacheRoot = _joinPaths(config.homePath, '.cache');
  final thumbnailsRoot = _joinPaths(cacheRoot, 'thumbnails');
  final desktopTrashRoot = _joinPaths(config.homePath, '.local/share/Trash/files');
  final browserRoots = config.browserCacheSubdirs
      .map((sub) => _joinPaths(cacheRoot, sub))
      .toList();

  final excludedFromUserCache = <String>[
    thumbnailsRoot,
    ...browserRoots,
  ];

  final userCacheScan = _scanDirectory(
    cacheRoot,
    excludedPrefixes: excludedFromUserCache,
    displayBase: cacheRoot,
  );
  final thumbnailsScan = _scanDirectory(
    thumbnailsRoot,
    displayBase: thumbnailsRoot,
  );
  final desktopTrashScan = _scanDirectory(
    desktopTrashRoot,
    displayBase: desktopTrashRoot,
  );
  final browserScan = _scanMultipleDirectories(
    browserRoots,
    displayBase: cacheRoot,
  );

  final oldLogsScan = _scanDirectory(
    config.oldLogsPath,
    displayBase: config.oldLogsPath,
    fileFilter: _isOldLogFile,
  );
  final packageDownloadsScan = _scanDirectory(
    config.packageDownloadsPath,
    displayBase: config.packageDownloadsPath,
    fileFilter: _isPackageArchiveFile,
  );
  final crashReportsScan = _scanDirectory(
    config.crashReportsPath,
    displayBase: config.crashReportsPath,
  );

  return <CleanupCategory>[
    CleanupCategory(
      id: CleanupCategoryId.userCaches,
      title: 'User caches',
      explanation:
          'Temporary files apps keep in ~/.cache to speed up loading. Apps recreate these automatically when needed.',
      requiresAdmin: false,
      items: userCacheScan.items,
      totalBytes: userCacheScan.totalBytes,
      accessRestricted: userCacheScan.accessRestricted,
    ),
    CleanupCategory(
      id: CleanupCategoryId.thumbnailsCache,
      title: 'Thumbnails cache',
      explanation:
          'Cached preview images generated by your file manager. Safe to clear; previews regenerate as you browse.',
      requiresAdmin: false,
      items: thumbnailsScan.items,
      totalBytes: thumbnailsScan.totalBytes,
      accessRestricted: thumbnailsScan.accessRestricted,
    ),
    CleanupCategory(
      id: CleanupCategoryId.desktopTrash,
      title: 'Desktop trash',
      explanation:
          'Files currently waiting in your desktop Trash folder. Moving them to Storium Safe Trash keeps them recoverable.',
      requiresAdmin: false,
      items: desktopTrashScan.items,
      totalBytes: desktopTrashScan.totalBytes,
      accessRestricted: desktopTrashScan.accessRestricted,
    ),
    CleanupCategory(
      id: CleanupCategoryId.browserCaches,
      title: 'Browser caches',
      explanation:
          'Cached web images and scripts from browsers like Firefox, Chrome, Chromium, or Brave. Does not remove bookmarks or passwords.',
      requiresAdmin: false,
      items: browserScan.items,
      totalBytes: browserScan.totalBytes,
      accessRestricted: browserScan.accessRestricted,
    ),
    CleanupCategory(
      id: CleanupCategoryId.oldLogs,
      title: 'Old logs',
      explanation:
          'Rotated system log archives in /var/log. Clearing system logs requires administrator rights.',
      requiresAdmin: true,
      adminNotice: LocalCleanupService.adminPhaseNotice,
      items: oldLogsScan.items,
      totalBytes: oldLogsScan.totalBytes,
      accessRestricted: oldLogsScan.accessRestricted,
    ),
    CleanupCategory(
      id: CleanupCategoryId.packageDownloads,
      title: 'Leftover package downloads',
      explanation:
          'Downloaded .deb installer packages cached by APT after updates. Clearing system package caches requires administrator rights.',
      requiresAdmin: true,
      adminNotice: LocalCleanupService.adminPhaseNotice,
      items: packageDownloadsScan.items,
      totalBytes: packageDownloadsScan.totalBytes,
      accessRestricted: packageDownloadsScan.accessRestricted,
    ),
    CleanupCategory(
      id: CleanupCategoryId.crashReports,
      title: 'Old crash reports',
      explanation:
          'System crash dumps stored in /var/crash. Removing system crash reports requires administrator rights.',
      requiresAdmin: true,
      adminNotice: LocalCleanupService.adminPhaseNotice,
      items: crashReportsScan.items,
      totalBytes: crashReportsScan.totalBytes,
      accessRestricted: crashReportsScan.accessRestricted,
    ),
  ];
}

_DirectoryScanOutput _scanMultipleDirectories(
  List<String> directories, {
  required String displayBase,
}) {
  final items = <CleanupItem>[];
  var totalBytes = 0;
  var accessRestricted = false;

  for (final dir in directories) {
    final result = _scanDirectory(dir, displayBase: displayBase);
    items.addAll(result.items);
    totalBytes += result.totalBytes;
    accessRestricted = accessRestricted || result.accessRestricted;
  }

  items.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
  return _DirectoryScanOutput(
    items: items,
    totalBytes: totalBytes,
    accessRestricted: accessRestricted,
  );
}

_DirectoryScanOutput _scanDirectory(
  String rootPath, {
  required String displayBase,
  List<String> excludedPrefixes = const <String>[],
  bool Function(String path)? fileFilter,
}) {
  final rootDir = Directory(rootPath);
  if (!rootDir.existsSync()) {
    return const _DirectoryScanOutput(
      items: <CleanupItem>[],
      totalBytes: 0,
      accessRestricted: false,
    );
  }

  final items = <CleanupItem>[];
  var totalBytes = 0;
  var accessRestricted = false;
  final stack = <Directory>[rootDir];

  while (stack.isNotEmpty) {
    final current = stack.removeLast();
    if (_matchesAnyPrefix(current.path, excludedPrefixes)) {
      continue;
    }

    List<FileSystemEntity> entries;
    try {
      entries = current.listSync(followLinks: false);
    } on FileSystemException {
      accessRestricted = true;
      continue;
    }

    for (final entity in entries) {
      if (_matchesAnyPrefix(entity.path, excludedPrefixes)) {
        continue;
      }

      if (entity is Directory) {
        stack.add(entity);
      } else if (entity is File) {
        if (fileFilter != null && !fileFilter(entity.path)) {
          continue;
        }
        try {
          final stat = entity.statSync();
          if (stat.type != FileSystemEntityType.file) {
            continue;
          }
          totalBytes += stat.size;
          items.add(
            CleanupItem(
              path: entity.path,
              name: _relativeDisplayName(entity.path, displayBase),
              sizeBytes: stat.size,
              modifiedAt: stat.modified.toUtc(),
            ),
          );
        } on FileSystemException {
          accessRestricted = true;
        }
      }
    }
  }

  items.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
  return _DirectoryScanOutput(
    items: items,
    totalBytes: totalBytes,
    accessRestricted: accessRestricted,
  );
}

bool _isOldLogFile(String path) {
  final lower = path.toLowerCase();
  if (lower.endsWith('.gz') ||
      lower.endsWith('.old') ||
      lower.endsWith('.xz') ||
      lower.endsWith('.bz2')) {
    return true;
  }
  return RegExp(r'\.\d+$').hasMatch(lower);
}

bool _isPackageArchiveFile(String path) {
  final lower = path.toLowerCase();
  return lower.endsWith('.deb') || lower.contains('/partial/');
}

bool _matchesAnyPrefix(String path, List<String> prefixes) {
  final normalized = _normalizeDirPath(path);
  for (final prefix in prefixes) {
    final normalizedPrefix = _normalizeDirPath(prefix);
    if (normalized == normalizedPrefix ||
        normalized.startsWith('$normalizedPrefix/')) {
      return true;
    }
  }
  return false;
}

String _relativeDisplayName(String path, String base) {
  final normalizedBase = _normalizeDirPath(base);
  if (path.startsWith('$normalizedBase/')) {
    return path.substring(normalizedBase.length + 1);
  }
  return path;
}

String _normalizeDirPath(String path) {
  if (path.length > 1 && path.endsWith('/')) {
    return path.substring(0, path.length - 1);
  }
  return path;
}

String _joinPaths(String a, String b) {
  final normalizedA = _normalizeDirPath(a);
  final cleanedB = b.startsWith('/') ? b.substring(1) : b;
  if (normalizedA == '/') {
    return '/$cleanedB';
  }
  return '$normalizedA/$cleanedB';
}
