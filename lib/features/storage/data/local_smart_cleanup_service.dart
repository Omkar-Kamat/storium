import 'dart:io';
import 'dart:isolate';

import '../../../core/database/models/unified_index_models.dart';
import '../../../core/database/repositories/protected_locations_repository.dart';
import '../../../core/database/repositories/scan_cache_repository.dart';
import '../../../core/database/repositories/unified_index_repository.dart';
import '../../../core/scanner/index_scan_coordinator.dart';
import '../../../core/services/protected_location_checker.dart';
import '../../../core/services/safe_trash_models.dart';
import '../../../core/services/safe_trash_service.dart';
import '../../../core/services/settings_service.dart';
import '../../cleanup/domain/cleanup_service.dart';
import '../../cleanup/domain/duplicate_models.dart';
import '../../cleanup/domain/duplicate_service.dart';
import '../../dashboard/data/protected_location_filter.dart';
import '../../developer/data/artifact_catalog.dart';
import '../../developer/domain/developer_models.dart';
import '../domain/smart_cleanup_models.dart';
import '../domain/smart_cleanup_service.dart';

/// Pure-Dart implementation of [SmartCleanupService] unifying verified caches,
/// build output, duplicates, old downloads, large files, and protected items.
class LocalSmartCleanupService implements SmartCleanupService {
  /// Creates a [LocalSmartCleanupService].
  LocalSmartCleanupService({
    required this.safeTrashService,
    this.cleanupService,
    this.duplicateService,
    this.scanCacheRepository,
    this.unifiedIndexRepository,
    this.indexScanCoordinator,
    this.protectedLocationsRepository,
    this.settingsService,
    this.openFolderHandler,
  });

  /// Recoverable holding/trash service.
  final SafeTrashService safeTrashService;

  /// Optional category-based cache cleanup service.
  final CleanupService? cleanupService;

  /// Optional duplicate & similar photo detection service.
  final DuplicateService? duplicateService;

  /// Optional legacy cached file metadata repository.
  final ScanCacheRepository? scanCacheRepository;

  /// Shared V3 unified index repository.
  final UnifiedIndexRepository? unifiedIndexRepository;

  /// Optional V3 scan coordinator used to populate the shared index if empty.
  final IndexScanCoordinator? indexScanCoordinator;

  /// Optional protected locations repository.
  final ProtectedLocationsRepository? protectedLocationsRepository;

  /// Optional settings service.
  final SettingsService? settingsService;

  /// Optional override for opening a folder in tests.
  final Future<void> Function(String path)? openFolderHandler;

  static const Set<String> _buildOutputDirNames = <String>{
    '.dart_tool',
    'node_modules',
    'dist',
    '.next',
    '.nuxt',
    '.output',
    '.turbo',
    '.parcel-cache',
    '.svelte-kit',
    '.angular',
    'coverage',
    'target',
    '.gradle',
    'build',
    '.venv',
    'venv',
    '__pycache__',
    '.pytest_cache',
    '.mypy_cache',
    '.ruff_cache',
  };

  static const Set<String> _sourceCodeExtensions = <String>{
    'dart',
    'py',
    'rs',
    'go',
    'ts',
    'tsx',
    'js',
    'jsx',
    'c',
    'cpp',
    'cc',
    'h',
    'hpp',
    'java',
    'kt',
    'swift',
    'rb',
    'php',
    'sh',
    'sql',
  };

  @override
  Future<SmartCleanupScanResult> scan({
    String? rootPath,
    bool includeDuplicates = true,
    int largeFileThresholdBytes = 100 * 1024 * 1024,
    int oldFileThresholdDays = 90,
  }) async {
    final resolvedRoot = await _resolveRootPath(rootPath);
    final holdingPath = ProtectedLocationFilter.normalizePath(
      await safeTrashService.holdingDirectoryPath,
    );
    final protectedFilter = await ProtectedLocationFilter.load(
      protectedLocationsRepository,
    );
    final userProtectedEntries =
        await protectedLocationsRepository?.getAll() ?? const [];

    final items = <SmartCleanupItem>[];
    final seenPaths = <String>{};
    final nowUtc = DateTime.now().toUtc();

    // 1. Protected: user-protected folders + system locations.
    for (final entry in userProtectedEntries) {
      final normalized = ProtectedLocationFilter.normalizePath(entry.path);
      if (seenPaths.add(normalized)) {
        final stat = FileStat.statSync(normalized);
        items.add(
          SmartCleanupItem(
            path: normalized,
            name: _basename(normalized),
            sizeBytes: stat.type == FileSystemEntityType.file ? stat.size : 0,
            group: SmartCleanupGroup.protected,
            filters: const <SmartCleanupFilter>{SmartCleanupFilter.protected},
            reason: entry.label.isNotEmpty
                ? 'Protected folder · ${entry.label}'
                : 'Protected folder',
            detailNote: 'Excluded by default from all cleanup actions.',
            isFolder: stat.type == FileSystemEntityType.directory,
          ),
        );
      }
    }

    // 2. Regenerable: verified user-level caches from CleanupService.
    if (cleanupService != null) {
      final cleanupScan = await cleanupService!.scanCategories();
      for (final category in cleanupScan.categories) {
        if (category.requiresAdmin) {
          continue;
        }
        for (final item in category.items) {
          final normalized = ProtectedLocationFilter.normalizePath(item.path);
          if (protectedFilter.isProtected(normalized) ||
              _isInside(normalized, holdingPath)) {
            continue;
          }
          if (seenPaths.add(normalized)) {
            items.add(
              SmartCleanupItem(
                path: normalized,
                name: item.name,
                sizeBytes: item.sizeBytes,
                group: SmartCleanupGroup.regenerable,
                filters: const <SmartCleanupFilter>{
                  SmartCleanupFilter.cachesAndBuildOutput,
                },
                reason: category.title,
                detailNote: category.explanation,
                modifiedAt: item.modifiedAt,
                rebuildNote: 'Rebuilt automatically by apps when needed.',
              ),
            );
          }
        }
      }
    }

    // 3. Needs review: duplicates & similar photos (Best Copy).
    final duplicateGroups = <DuplicateGroup>[];
    if (includeDuplicates && duplicateService != null) {
      final dupResult = await duplicateService!.scanDuplicates(
        rootPath: resolvedRoot,
      );
      _appendDuplicateItems(
        groups: dupResult.exactGroups,
        isSimilarPhoto: false,
        protectedFilter: protectedFilter,
        holdingPath: holdingPath,
        seenPaths: seenPaths,
        items: items,
        outGroups: duplicateGroups,
      );
      _appendDuplicateItems(
        groups: dupResult.similarPhotoGroups,
        isSimilarPhoto: true,
        protectedFilter: protectedFilter,
        holdingPath: holdingPath,
        seenPaths: seenPaths,
        items: items,
        outGroups: duplicateGroups,
      );
    }

    // 4. Query shared unified index (or legacy fallback) for build output dirs,
    //    large files, old downloads/files, and protected source code.
    if (unifiedIndexRepository != null) {
      await _appendFromUnifiedIndex(
        rootPath: resolvedRoot,
        protectedFilter: protectedFilter,
        holdingPath: holdingPath,
        largeFileThresholdBytes: largeFileThresholdBytes,
        oldFileThresholdDays: oldFileThresholdDays,
        nowUtc: nowUtc,
        seenPaths: seenPaths,
        items: items,
      );
    } else {
      final scanned = await Isolate.run(
        () => _scanRootInIsolate(
          rootPath: resolvedRoot,
          holdingPath: holdingPath,
          protectedPaths: protectedFilter.paths,
          largeFileThresholdBytes: largeFileThresholdBytes,
          oldFileThresholdDays: oldFileThresholdDays,
          nowUtc: nowUtc,
        ),
      );

      for (final item in scanned) {
        if (seenPaths.add(item.path)) {
          items.add(item);
        }
      }

      if (scanCacheRepository != null && items.isEmpty) {
        await _appendFromScanCache(
          protectedFilter: protectedFilter,
          holdingPath: holdingPath,
          largeFileThresholdBytes: largeFileThresholdBytes,
          oldFileThresholdDays: oldFileThresholdDays,
          nowUtc: nowUtc,
          seenPaths: seenPaths,
          items: items,
        );
      }
    }

    return SmartCleanupScanResult(
      items: items,
      scannedAt: nowUtc,
      rootPath: resolvedRoot,
      duplicateGroups: duplicateGroups,
    );
  }

  @override
  Future<SmartCleanupMoveResult> moveToRecovery(
    List<SmartCleanupItem> items,
  ) async {
    final movedPaths = <String>[];
    final trashEntryIds = <int>[];
    final failedPaths = <String>[];
    var movedBytes = 0;

    final checker = await ProtectedLocationChecker.load(
      protectedLocationsRepository,
      settingsService: settingsService,
    );

    for (final item in items) {
      if (!item.isSelectable) {
        continue;
      }
      if (checker.isProtected(item.path)) {
        failedPaths.add(item.path);
        continue;
      }
      try {
        final entry = await safeTrashService.moveToHolding(item.path);
        movedPaths.add(item.path);
        if (entry.id != null) {
          trashEntryIds.add(entry.id!);
        }
        movedBytes += entry.sizeBytes > 0 ? entry.sizeBytes : item.sizeBytes;
        if (scanCacheRepository != null) {
          if (item.isFolder) {
            await scanCacheRepository!.deleteByPrefix(item.path);
          } else {
            await scanCacheRepository!.deleteByPath(item.path);
          }
        }
      } catch (_) {
        failedPaths.add(item.path);
      }
    }

    return SmartCleanupMoveResult(
      movedCount: movedPaths.length,
      movedBytes: movedBytes,
      movedPaths: movedPaths,
      trashEntryIds: trashEntryIds,
      failedPaths: failedPaths,
    );
  }

  @override
  Future<int> undoMove(List<int> trashEntryIds) async {
    if (trashEntryIds.isEmpty) {
      return 0;
    }
    final active = await safeTrashService.listActive();
    final byId = {for (final entry in active) entry.id: entry};
    var restored = 0;
    for (final id in trashEntryIds) {
      final entry = byId[id];
      if (entry == null) {
        continue;
      }
      final result = await safeTrashService.restore(entry);
      if (result.status == RestoreStatus.restored) {
        restored++;
      }
    }
    return restored;
  }

  @override
  Future<void> openContainingFolder(String path) async {
    final parent = File(path).parent.path;
    if (openFolderHandler != null) {
      await openFolderHandler!(parent);
      return;
    }
    await Process.run('xdg-open', <String>['--', parent]);
  }

  Future<String> _resolveRootPath(String? overridePath) async {
    if (overridePath != null && overridePath.trim().isNotEmpty) {
      return ProtectedLocationFilter.normalizePath(overridePath.trim());
    }
    final configured = await settingsService?.getString('dashboard_last_root');
    if (configured != null && configured.trim().isNotEmpty) {
      return ProtectedLocationFilter.normalizePath(configured.trim());
    }
    return ProtectedLocationFilter.normalizePath(
      Platform.environment['HOME'] ?? Directory.current.path,
    );
  }

  void _appendDuplicateItems({
    required List<DuplicateGroup> groups,
    required bool isSimilarPhoto,
    required ProtectedLocationFilter protectedFilter,
    required String holdingPath,
    required Set<String> seenPaths,
    required List<SmartCleanupItem> items,
    required List<DuplicateGroup> outGroups,
  }) {
    for (final group in groups) {
      final suggestedKeepPath = ProtectedLocationFilter.normalizePath(
        group.suggestedKeepPath,
      );
      final filteredGroupItems = <DuplicateItem>[];
      for (final file in group.items) {
        final normalized = ProtectedLocationFilter.normalizePath(file.path);
        if (protectedFilter.isProtected(normalized) ||
            _isInside(normalized, holdingPath)) {
          continue;
        }
        filteredGroupItems.add(
          DuplicateItem(
            path: normalized,
            name: file.name,
            folderPath: file.folderPath,
            sizeBytes: file.sizeBytes,
            modifiedAt: file.modifiedAt,
            isImage: file.isImage,
            width: file.width,
            height: file.height,
            similarityToAnchor: file.similarityToAnchor,
            keepReason: file.keepReason,
            isEditedHint: file.isEditedHint,
          ),
        );
        if (!seenPaths.add(normalized)) {
          continue;
        }
        final isKeep = normalized == suggestedKeepPath;
        final label = isSimilarPhoto ? 'Similar photo' : 'Exact duplicate';
        items.add(
          SmartCleanupItem(
            path: normalized,
            name: file.name,
            sizeBytes: file.sizeBytes,
            group: SmartCleanupGroup.needsReview,
            filters: const <SmartCleanupFilter>{SmartCleanupFilter.duplicates},
            reason: isKeep
                ? '$label (suggested keep)'
                : (isSimilarPhoto
                      ? '$label (needs your approval)'
                      : '$label (extra copy)'),
            detailNote: isSimilarPhoto
                ? 'Part of a similar photo set. Review side by side before moving.'
                : 'Identical file content found in another location.',
            modifiedAt: file.modifiedAt,
            duplicateGroupId: group.id,
            isSuggestedKeep: isKeep,
          ),
        );
      }
      if (filteredGroupItems.length >= 2) {
        final keep = filteredGroupItems.any((i) => i.path == suggestedKeepPath)
            ? suggestedKeepPath
            : filteredGroupItems.first.path;
        outGroups.add(
          DuplicateGroup(
            id: group.id,
            kind: group.kind,
            items: filteredGroupItems,
            suggestedKeepPath: keep,
            similarityPercent: group.similarityPercent,
            keepExplanation: group.keepExplanation,
          ),
        );
      }
    }
  }

  Future<void> _appendFromUnifiedIndex({
    required String rootPath,
    required ProtectedLocationFilter protectedFilter,
    required String holdingPath,
    required int largeFileThresholdBytes,
    required int oldFileThresholdDays,
    required DateTime nowUtc,
    required Set<String> seenPaths,
    required List<SmartCleanupItem> items,
  }) async {
    final repo = unifiedIndexRepository!;
    var rootEntry = await repo.getByPath(rootPath);
    if (rootEntry == null && indexScanCoordinator != null) {
      await indexScanCoordinator!
          .openRoot(
            IndexScanCoordinatorRequest(
              rootPath: rootPath,
              protectedPaths: protectedFilter.paths,
            ),
          )
          .drain<void>();
      rootEntry = await repo.getByPath(rootPath);
    }
    if (rootEntry == null) {
      return;
    }

    // 1. Build-output directories from shared index + directory aggregates.
    final buildOutputDirs = <String>[];
    IndexKeysetCursor? dirCursor;
    while (true) {
      final page = await repo.queryEntriesKeyset(
        IndexEntryQuery(
          volumeId: rootEntry.volumeId,
          entryKind: IndexEntryKind.directory,
          sortBy: IndexSortField.nameAsc,
        ),
        after: dirCursor,
        limit: 1000,
      );
      if (page.items.isEmpty) {
        break;
      }
      for (final dir in page.items) {
        final dirPath = ProtectedLocationFilter.normalizePath(dir.path);
        if (!_isInside(dirPath, rootPath) && dirPath != rootPath) {
          continue;
        }
        if (_isInside(dirPath, holdingPath) ||
            protectedFilter.isProtected(dirPath)) {
          continue;
        }
        if (buildOutputDirs.any((p) => _isInside(dirPath, p))) {
          continue;
        }
        if (_buildOutputDirNames.contains(dir.name)) {
          buildOutputDirs.add(dirPath);
          final agg = dir.id == null
              ? null
              : await repo.getDirectoryAggregate(dir.id!);
          final dirSize = agg?.logicalSizeBytes ?? dir.logicalSizeBytes;
          final spec = ArtifactCatalog.describeProjectDir(
            ProjectType.other,
            dir.name,
          );
          if (seenPaths.add(dirPath)) {
            items.add(
              SmartCleanupItem(
                path: dirPath,
                name: dir.name,
                sizeBytes: dirSize,
                group: SmartCleanupGroup.regenerable,
                filters: const <SmartCleanupFilter>{
                  SmartCleanupFilter.cachesAndBuildOutput,
                },
                reason: 'Verified build output (${dir.name})',
                detailNote: 'Rebuild anytime: ${spec.rebuildCommand}',
                isFolder: true,
                rebuildNote: spec.rebuildCommand,
              ),
            );
          }
        }
      }
      if (!page.hasMore || page.nextCursor == null) {
        break;
      }
      dirCursor = page.nextCursor;
    }

    // 2. Large files and old files from shared index.
    final oldCutoffMs = nowUtc
        .subtract(Duration(days: oldFileThresholdDays))
        .millisecondsSinceEpoch;
    final candidateQueries = <IndexEntryQuery>[
      IndexEntryQuery(
        volumeId: rootEntry.volumeId,
        entryKind: IndexEntryKind.file,
        minLogicalSizeBytes: largeFileThresholdBytes,
      ),
      IndexEntryQuery(
        volumeId: rootEntry.volumeId,
        entryKind: IndexEntryKind.file,
        maxModifiedAt: oldCutoffMs,
        sortBy: IndexSortField.modifiedAtDesc,
      ),
    ];

    for (final query in candidateQueries) {
      IndexKeysetCursor? fileCursor;
      while (true) {
        final page = await repo.queryEntriesKeyset(
          query,
          after: fileCursor,
          limit: 1000,
        );
        if (page.items.isEmpty) {
          break;
        }
        for (final entry in page.items) {
          final normalized = ProtectedLocationFilter.normalizePath(entry.path);
          if (!_isInside(normalized, rootPath) ||
              protectedFilter.isProtected(normalized) ||
              _isInside(normalized, holdingPath) ||
              buildOutputDirs.any((p) => _isInside(normalized, p)) ||
              seenPaths.contains(normalized)) {
            continue;
          }
          final item = _classifyFile(
            path: normalized,
            sizeBytes: entry.logicalSizeBytes,
            modifiedAt: DateTime.fromMillisecondsSinceEpoch(
              entry.modifiedAt,
              isUtc: true,
            ),
            accessedAt: entry.accessedAt == null
                ? null
                : DateTime.fromMillisecondsSinceEpoch(
                    entry.accessedAt!,
                    isUtc: true,
                  ),
            largeFileThresholdBytes: largeFileThresholdBytes,
            oldFileThresholdDays: oldFileThresholdDays,
            nowUtc: nowUtc,
          );
          if (item != null && seenPaths.add(normalized)) {
            items.add(item);
          }
        }
        if (!page.hasMore || page.nextCursor == null) {
          break;
        }
        fileCursor = page.nextCursor;
      }
    }
  }

  Future<void> _appendFromScanCache({
    required ProtectedLocationFilter protectedFilter,
    required String holdingPath,
    required int largeFileThresholdBytes,
    required int oldFileThresholdDays,
    required DateTime nowUtc,
    required Set<String> seenPaths,
    required List<SmartCleanupItem> items,
  }) async {
    const pageSize = 5000;
    String? afterPath;
    while (true) {
      final page = await scanCacheRepository!.getPageAfter(
        limit: pageSize,
        afterPath: afterPath,
      );
      if (page.isEmpty) {
        break;
      }
      for (final row in page) {
        final normalized = ProtectedLocationFilter.normalizePath(row.path);
        if (protectedFilter.isProtected(normalized) ||
            _isInside(normalized, holdingPath) ||
            seenPaths.contains(normalized)) {
          continue;
        }
        final modifiedAt = row.modifiedAt.toUtc();
        final item = _classifyFile(
          path: normalized,
          sizeBytes: row.sizeBytes,
          modifiedAt: modifiedAt,
          accessedAt: null,
          largeFileThresholdBytes: largeFileThresholdBytes,
          oldFileThresholdDays: oldFileThresholdDays,
          nowUtc: nowUtc,
        );
        if (item != null && seenPaths.add(normalized)) {
          items.add(item);
        }
      }
      if (page.length < pageSize) {
        break;
      }
      afterPath = page.last.path;
    }
  }

  static List<SmartCleanupItem> _scanRootInIsolate({
    required String rootPath,
    required String holdingPath,
    required List<String> protectedPaths,
    required int largeFileThresholdBytes,
    required int oldFileThresholdDays,
    required DateTime nowUtc,
  }) {
    final rootDir = Directory(rootPath);
    if (!rootDir.existsSync()) {
      return const <SmartCleanupItem>[];
    }

    final protectedFilter = ProtectedLocationFilter(protectedPaths);
    final results = <SmartCleanupItem>[];
    final queue = <Directory>[rootDir];

    while (queue.isNotEmpty) {
      final dir = queue.removeLast();
      final dirPath = ProtectedLocationFilter.normalizePath(dir.path);

      if (_isInside(dirPath, holdingPath)) {
        continue;
      }

      if (protectedFilter.isProtected(dirPath)) {
        results.add(
          SmartCleanupItem(
            path: dirPath,
            name: _basename(dirPath),
            sizeBytes: 0,
            group: SmartCleanupGroup.protected,
            filters: const <SmartCleanupFilter>{SmartCleanupFilter.protected},
            reason: 'System or protected folder',
            detailNote: 'Excluded by default from all cleanup actions.',
            isFolder: true,
          ),
        );
        continue;
      }

      final dirName = _basename(dirPath);
      if (_buildOutputDirNames.contains(dirName)) {
        final dirSize = _computeDirSize(dir);
        final spec = ArtifactCatalog.describeProjectDir(
          ProjectType.other,
          dirName,
        );
        results.add(
          SmartCleanupItem(
            path: dirPath,
            name: dirName,
            sizeBytes: dirSize,
            group: SmartCleanupGroup.regenerable,
            filters: const <SmartCleanupFilter>{
              SmartCleanupFilter.cachesAndBuildOutput,
            },
            reason: 'Verified build output ($dirName)',
            detailNote: 'Rebuild anytime: ${spec.rebuildCommand}',
            isFolder: true,
            rebuildNote: spec.rebuildCommand,
          ),
        );
        continue;
      }

      if (dirName == '.git') {
        results.add(
          SmartCleanupItem(
            path: dirPath,
            name: dirName,
            sizeBytes: 0,
            group: SmartCleanupGroup.protected,
            filters: const <SmartCleanupFilter>{SmartCleanupFilter.protected},
            reason: 'Git repository metadata',
            detailNote: 'Source control history is protected by default.',
            isFolder: true,
          ),
        );
        continue;
      }

      List<FileSystemEntity> children;
      try {
        children = dir.listSync(followLinks: false);
      } catch (_) {
        continue;
      }

      for (final entity in children) {
        if (entity is Directory) {
          queue.add(entity);
        } else if (entity is File) {
          final path = ProtectedLocationFilter.normalizePath(entity.path);
          if (_isInside(path, holdingPath)) {
            continue;
          }
          if (protectedFilter.isProtected(path)) {
            continue;
          }
          FileStat stat;
          try {
            stat = entity.statSync();
          } catch (_) {
            continue;
          }
          if (stat.type != FileSystemEntityType.file) {
            continue;
          }
          final item = _classifyFile(
            path: path,
            sizeBytes: stat.size,
            modifiedAt: stat.modified.toUtc(),
            accessedAt: stat.accessed.toUtc(),
            largeFileThresholdBytes: largeFileThresholdBytes,
            oldFileThresholdDays: oldFileThresholdDays,
            nowUtc: nowUtc,
          );
          if (item != null) {
            results.add(item);
          }
        }
      }
    }

    return results;
  }

  static SmartCleanupItem? _classifyFile({
    required String path,
    required int sizeBytes,
    required DateTime modifiedAt,
    required DateTime? accessedAt,
    required int largeFileThresholdBytes,
    required int oldFileThresholdDays,
    required DateTime nowUtc,
  }) {
    final name = _basename(path);
    final ext = _extension(name);

    // Protect source code files by default.
    if (_sourceCodeExtensions.contains(ext)) {
      return SmartCleanupItem(
        path: path,
        name: name,
        sizeBytes: sizeBytes,
        group: SmartCleanupGroup.protected,
        filters: const <SmartCleanupFilter>{SmartCleanupFilter.protected},
        reason: 'Source code file (.$ext)',
        detailNote: 'Source code is protected and excluded by default.',
        modifiedAt: modifiedAt,
      );
    }

    // Determine whether last-opened time (atime) is reliably distinct from
    // modified time (mtime). On Linux relatime/noatime mounts, atime == mtime
    // cannot confirm whether a file was opened recently or not.
    final hasReliableAccess = accessedAt != null &&
        accessedAt.difference(modifiedAt).abs() >= const Duration(minutes: 2);
    final lastOpenedStatus = hasReliableAccess
        ? LastOpenedStatus.known
        : LastOpenedStatus.uncertain;
    final reliableLastOpened = hasReliableAccess ? accessedAt : null;

    final isLarge = sizeBytes >= largeFileThresholdBytes;
    final isInDownloads = path.toLowerCase().contains('/downloads/');

    final ageReference = reliableLastOpened ?? modifiedAt;
    final ageDays = nowUtc.difference(ageReference).inDays;
    final isOldByThreshold = ageDays >= oldFileThresholdDays;

    // Never treat a file as unused if it was reliably opened recently.
    final recentlyOpened = reliableLastOpened != null &&
        nowUtc.difference(reliableLastOpened).inDays < 30;

    final isOldCandidate = !recentlyOpened &&
        isOldByThreshold &&
        (isInDownloads || isLarge || hasReliableAccess);

    if (!isLarge && !isOldCandidate) {
      return null;
    }

    final filters = <SmartCleanupFilter>{
      if (isLarge) SmartCleanupFilter.largeFiles,
      if (isOldCandidate) SmartCleanupFilter.oldFiles,
    };

    final reasonParts = <String>[];
    if (isOldCandidate && isInDownloads) {
      reasonParts.add('Old download');
    } else if (isOldCandidate) {
      reasonParts.add('Older file');
    }
    if (isLarge) {
      reasonParts.add('Large file');
    }

    final detailNote = lastOpenedStatus == LastOpenedStatus.uncertain &&
            isOldCandidate
        ? 'Last opened time is uncertain on this drive — not confirmed unused.'
        : recentlyOpened
            ? 'Recently opened — kept out of old-file suggestions.'
            : null;

    return SmartCleanupItem(
      path: path,
      name: name,
      sizeBytes: sizeBytes,
      group: SmartCleanupGroup.needsReview,
      filters: filters,
      reason: reasonParts.join(' · '),
      detailNote: detailNote,
      modifiedAt: modifiedAt,
      lastOpenedAt: reliableLastOpened,
      lastOpenedStatus: lastOpenedStatus,
    );
  }

  static int _computeDirSize(Directory dir) {
    var total = 0;
    final stack = <Directory>[dir];
    while (stack.isNotEmpty) {
      final current = stack.removeLast();
      List<FileSystemEntity> entries;
      try {
        entries = current.listSync(followLinks: false);
      } catch (_) {
        continue;
      }
      for (final entry in entries) {
        if (entry is Directory) {
          stack.add(entry);
        } else if (entry is File) {
          try {
            total += entry.lengthSync();
          } catch (_) {
            // Skip unreadable entries.
          }
        }
      }
    }
    return total;
  }

  static bool _isInside(String path, String parent) {
    if (parent.isEmpty) {
      return false;
    }
    return path == parent || path.startsWith('$parent/');
  }

  static String _basename(String path) {
    final idx = path.lastIndexOf('/');
    if (idx < 0 || idx == path.length - 1) {
      return path;
    }
    return path.substring(idx + 1);
  }

  static String _extension(String name) {
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) {
      return '';
    }
    return name.substring(dot + 1).toLowerCase();
  }
}
