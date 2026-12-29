import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import '../../../core/database/models/protected_location_entry.dart';
import '../../../core/database/models/scan_cache_entry.dart';
import '../../../core/database/models/trash_index_entry.dart';
import '../../../core/database/models/unified_index_models.dart';
import '../../../core/database/repositories/index_scan_session_repository.dart';
import '../../../core/database/repositories/protected_locations_repository.dart';
import '../../../core/database/repositories/scan_cache_repository.dart';
import '../../../core/database/repositories/unified_index_repository.dart';
import '../../../core/preview/data/local_quick_look_service.dart';
import '../../../core/preview/domain/quick_look_models.dart';
import '../../../core/preview/domain/quick_look_service.dart';
import '../../../core/services/protected_location_checker.dart';
import '../../../core/services/safe_trash_models.dart';
import '../../../core/services/safe_trash_service.dart';
import '../../../core/services/settings_service.dart';
import '../../dashboard/data/disk_space_provider.dart';
import '../../dashboard/data/protected_location_filter.dart';
import '../../dashboard/domain/storage_category.dart';
import '../../dashboard/domain/storage_scan_models.dart';
import '../domain/storage_explorer_models.dart';
import '../domain/storage_explorer_service.dart';

/// Pure-Dart implementation of [StorageExplorerService] backed by the shared
/// [UnifiedIndexRepository] (with optional legacy [ScanCacheRepository]
/// fallback), [ProtectedLocationsRepository], and [SafeTrashService].
class LocalStorageExplorerService implements StorageExplorerService {
  /// Creates a [LocalStorageExplorerService].
  LocalStorageExplorerService({
    required this._protectedLocationsRepository,
    required this._safeTrashService,
    this._scanCacheRepository,
    this._unifiedIndexRepository,
    this._indexScanSessionRepository,
    this._settingsService,
    this._diskSpaceProvider = const LinuxDiskSpaceProvider(),
    QuickLookService? quickLookService,
    Future<bool> Function(String directoryPath)? openDirectoryHandler,
  })  : _quickLookService = quickLookService ?? LocalQuickLookService(),
        _openDirectoryHandler = openDirectoryHandler ?? _defaultOpenDirectory;

  static const int _pageSize = 5000;
  final QuickLookService _quickLookService;

  static const Set<String> _imageExtensions = <String>{
    'png',
    'jpg',
    'jpeg',
    'webp',
    'gif',
    'bmp',
  };

  static const Set<String> _textExtensions = <String>{
    'txt',
    'md',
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

  final ScanCacheRepository? _scanCacheRepository;
  final UnifiedIndexRepository? _unifiedIndexRepository;
  final IndexScanSessionRepository? _indexScanSessionRepository;
  final ProtectedLocationsRepository _protectedLocationsRepository;
  final SafeTrashService _safeTrashService;
  final SettingsService? _settingsService;
  final DiskSpaceProvider _diskSpaceProvider;
  final Future<bool> Function(String directoryPath) _openDirectoryHandler;

  final Set<String> _sessionRemovedPaths = <String>{};
  String? _indexedRootPath;
  _ExplorerIndex? _cachedIndex;
  ProtectedLocationChecker _protectedChecker =
      ProtectedLocationChecker(const <String>[]);

  @override
  Future<String> resolveRootPath() async {
    final configured = await _settingsService?.getString('dashboard_last_root');
    if (configured != null && configured.trim().isNotEmpty) {
      return ProtectedLocationFilter.normalizePath(configured.trim());
    }
    final home = Platform.environment['HOME'] ?? Directory.current.path;
    return ProtectedLocationFilter.normalizePath(home);
  }

  @override
  Future<ExplorerViewSnapshot> browse({
    String? rootPath,
    String? folderPath,
    StorageCategory? categoryFilter,
    ExplorerSizeFilter sizeFilter = ExplorerSizeFilter.any,
    ExplorerAgeFilter ageFilter = ExplorerAgeFilter.any,
    String? locationFilter,
    String searchQuery = '',
    ExplorerSortField sortField = ExplorerSortField.size,
    ExplorerSortDirection sortDirection = ExplorerSortDirection.descending,
    bool forceReloadIndex = false,
  }) async {
    final resolvedRoot = ProtectedLocationFilter.normalizePath(
      (rootPath != null && rootPath.trim().isNotEmpty)
          ? rootPath.trim()
          : await resolveRootPath(),
    );
    await _refreshProtectedSet();

    var currentPath = ProtectedLocationFilter.normalizePath(
      (folderPath != null && folderPath.trim().isNotEmpty)
          ? folderPath.trim()
          : resolvedRoot,
    );
    if (!_isWithinOrEqual(currentPath, resolvedRoot)) {
      currentPath = resolvedRoot;
    }

    final normalizedLocation =
        (locationFilter != null && locationFilter.trim().isNotEmpty)
            ? ProtectedLocationFilter.normalizePath(locationFilter.trim())
            : null;

    if (_unifiedIndexRepository != null) {
      return _browseFromUnifiedIndex(
        resolvedRoot: resolvedRoot,
        currentPath: currentPath,
        categoryFilter: categoryFilter,
        sizeFilter: sizeFilter,
        ageFilter: ageFilter,
        locationFilter: normalizedLocation,
        searchQuery: searchQuery,
        sortField: sortField,
        sortDirection: sortDirection,
      );
    }

    if (forceReloadIndex ||
        _cachedIndex == null ||
        _indexedRootPath != resolvedRoot) {
      await _rebuildIndex(resolvedRoot);
    }

    final index = _cachedIndex!;

    final volumeStats = await _diskSpaceProvider.getVolumeStats(resolvedRoot);
    final breadcrumbs = _buildBreadcrumbs(resolvedRoot, currentPath);

    final trimmedQuery = searchQuery.trim().toLowerCase();
    final isSearchActive = trimmedQuery.isNotEmpty ||
        sizeFilter != ExplorerSizeFilter.any ||
        ageFilter != ExplorerAgeFilter.any ||
        normalizedLocation != null;

    final List<ExplorerEntry> entries;
    final List<CategoryUsage> categories;
    final int totalBytes;
    final int totalFiles;

    if (isSearchActive) {
      final scope = normalizedLocation != null &&
              _isWithinOrEqual(normalizedLocation, currentPath)
          ? normalizedLocation
          : currentPath;
      entries = _buildSearchEntries(
        index: index,
        scopePath: scope,
        query: trimmedQuery,
        categoryFilter: categoryFilter,
      ).where((e) {
        if (!sizeFilter.matches(e.sizeBytes)) return false;
        if (!ageFilter.matches(e.modifiedAt)) return false;
        return true;
      }).toList();
      categories = _computeCategoriesForEntries(
        index.filesUnder(currentPath),
      );
      final scopeStats = index.folderStats[currentPath];
      totalBytes = scopeStats?.totalBytes ?? 0;
      totalFiles = scopeStats?.fileCount ?? 0;
    } else {
      entries = _buildDirectoryEntries(
        index: index,
        folderPath: currentPath,
        categoryFilter: categoryFilter,
      );
      final scopeStats = index.folderStats[currentPath];
      categories = _toCategoryUsageList(scopeStats?.categoryBytes, scopeStats?.categoryCounts);
      totalBytes = scopeStats?.totalBytes ?? 0;
      totalFiles = scopeStats?.fileCount ?? 0;
    }

    _sortEntries(entries, sortField, sortDirection);
    final rootBytes = index.folderStats[resolvedRoot]?.totalBytes ?? totalBytes;
    final unaccounted = volumeStats.usedBytes > rootBytes
        ? volumeStats.usedBytes - rootBytes
        : 0;

    return ExplorerViewSnapshot(
      rootPath: resolvedRoot,
      currentPath: currentPath,
      breadcrumbs: breadcrumbs,
      volumeStats: volumeStats,
      categories: categories,
      entries: entries,
      totalScannedBytes: totalBytes,
      totalFileCount: totalFiles,
      isSearchActive: isSearchActive,
      spaceBreakdown: StorageSpaceBreakdown(
        volumeTotalBytes: volumeStats.totalBytes,
        volumeUsedBytes: volumeStats.usedBytes,
        volumeFreeBytes: volumeStats.freeBytes,
        indexedBytes: totalBytes,
        volumeIndexedBytes: rootBytes,
        unaccountedBytes: unaccounted,
      ),
    );
  }

  @override
  Future<ExplorerPreviewData> loadPreview(ExplorerEntry entry) async {
    if (entry.isFolder || entry.previewKind == ExplorerPreviewKind.none) {
      return ExplorerPreviewData(
        path: entry.path,
        kind: ExplorerPreviewKind.none,
      );
    }

    final payload = await _quickLookService.loadPreview(
      QuickLookItem(
        path: entry.path,
        displayName: entry.name,
        sizeBytes: entry.sizeBytes,
        modifiedAt: entry.modifiedAt,
        extension: entry.extension,
        categoryLabel: entry.category.label,
        parentPath: entry.parentPath,
        isFolder: entry.isFolder,
        isProtected: entry.isProtected,
      ),
    );

    if (payload.errorMessage != null &&
        payload.imageBytes == null &&
        payload.textContent == null) {
      return ExplorerPreviewData(
        path: entry.path,
        kind: ExplorerPreviewKind.none,
        errorMessage: payload.errorMessage,
      );
    }

    if (payload.kind == QuickLookMediaKind.image &&
        (payload.imageBytes != null || payload.thumbnailBytes != null)) {
      return ExplorerPreviewData(
        path: entry.path,
        kind: ExplorerPreviewKind.image,
        imageBytes: payload.imageBytes ?? payload.thumbnailBytes,
      );
    }

    if ((payload.kind == QuickLookMediaKind.text ||
            payload.kind == QuickLookMediaKind.pdf) &&
        payload.textContent != null) {
      return ExplorerPreviewData(
        path: entry.path,
        kind: ExplorerPreviewKind.text,
        textSnippet: payload.textContent,
      );
    }

    return ExplorerPreviewData(
      path: entry.path,
      kind: ExplorerPreviewKind.none,
      errorMessage: payload.errorMessage,
    );
  }

  @override
  Future<bool> showInFolder(String path) async {
    final normalized = ProtectedLocationFilter.normalizePath(path);
    final dirPath = await Directory(normalized).exists()
        ? normalized
        : File(normalized).parent.path;
    if (!await Directory(dirPath).exists()) {
      return false;
    }
    return _openDirectoryHandler(dirPath);
  }

  @override
  Future<void> addToProtectedLocations(String path, {String? label}) async {
    final normalized = ProtectedLocationFilter.normalizePath(path);
    final resolvedLabel = (label != null && label.trim().isNotEmpty)
        ? label.trim()
        : _baseName(normalized);
    await _protectedLocationsRepository.upsert(
      ProtectedLocationEntry(
        path: normalized,
        label: resolvedLabel,
        reason: 'Protected from Storage Explorer',
        createdAt: DateTime.now().toUtc(),
      ),
    );
    await _refreshProtectedSet();
  }

  @override
  Future<void> removeFromProtectedLocations(String path) async {
    final normalized = ProtectedLocationFilter.normalizePath(path);
    await _protectedLocationsRepository.remove(normalized);
    await _refreshProtectedSet();
  }

  @override
  Future<TrashIndexEntry> moveToRecovery(String path) async {
    final normalized = ProtectedLocationFilter.normalizePath(path);
    await _refreshProtectedSet();
    if (_isProtectedPath(normalized)) {
      throw StateError(
        'This location is protected and cannot be moved to Recovery.',
      );
    }

    final entry = await _safeTrashService.moveToHolding(normalized);
    _sessionRemovedPaths.add(normalized);
    await _scanCacheRepository?.deleteByPrefix(normalized);

    final index = _cachedIndex;
    if (index != null && _indexedRootPath != null) {
      final remaining = index.allEntries
          .where(
            (item) =>
                item.path != normalized &&
                !item.path.startsWith('$normalized/'),
          )
          .toList(growable: false);
      _cachedIndex = _ExplorerIndex.build(
        rootPath: _indexedRootPath!,
        entries: remaining,
      );
    }
    return entry;
  }

  @override
  Future<TrashRestoreResult> undoMoveToRecovery(TrashIndexEntry entry) async {
    final result = await _safeTrashService.restore(entry);
    final rawRestoredPath = result.restoredPath;
    if (result.status == RestoreStatus.restored && rawRestoredPath != null) {
      final restoredPath = ProtectedLocationFilter.normalizePath(
        rawRestoredPath,
      );
      _sessionRemovedPaths.remove(restoredPath);
      final file = File(restoredPath);
      if (await file.exists()) {
        final stat = await file.stat();
        final cacheEntry = ScanCacheEntry(
          path: restoredPath,
          sizeBytes: stat.size,
          modifiedAt: stat.modified.toUtc(),
          category: _categorizePath(restoredPath).storageKey,
          scannedAt: DateTime.now().toUtc(),
        );
        await _scanCacheRepository?.upsert(cacheEntry);
        if (_cachedIndex != null && _indexedRootPath != null) {
          final updated = <ScanCacheEntry>[
            ..._cachedIndex!.allEntries,
            cacheEntry,
          ];
          _cachedIndex = _ExplorerIndex.build(
            rootPath: _indexedRootPath!,
            entries: updated,
          );
        }
      } else {
        _cachedIndex = null;
      }
    }
    return result;
  }

  Future<void> _rebuildIndex(String rootPath) async {
    final repo = _scanCacheRepository;
    if (repo == null) {
      _indexedRootPath = rootPath;
      _cachedIndex = _ExplorerIndex.build(
        rootPath: rootPath,
        entries: const <ScanCacheEntry>[],
      );
      return;
    }
    final allRows = <ScanCacheEntry>[];
    String? afterPath;
    while (true) {
      final page = await repo.getPageAfter(
        limit: _pageSize,
        afterPath: afterPath,
      );
      if (page.isEmpty) {
        break;
      }
      for (final row in page) {
        final normalized = ProtectedLocationFilter.normalizePath(row.path);
        if (_isWithinOrEqual(normalized, rootPath)) {
          allRows.add(
            normalized == row.path
                ? row
                : ScanCacheEntry(
                    path: normalized,
                    sizeBytes: row.sizeBytes,
                    modifiedAt: row.modifiedAt,
                    category: row.category,
                    sha256: row.sha256,
                    scannedAt: row.scannedAt,
                  ),
          );
        }
      }
      if (page.length < _pageSize) {
        break;
      }
      afterPath = page.last.path;
    }

    _indexedRootPath = rootPath;
    _cachedIndex = _ExplorerIndex.build(
      rootPath: rootPath,
      entries: allRows,
    );
  }

  Future<void> _refreshProtectedSet() async {
    _protectedChecker = await ProtectedLocationChecker.load(
      _protectedLocationsRepository,
      settingsService: _settingsService,
    );
  }

  Future<ExplorerViewSnapshot> _browseFromUnifiedIndex({
    required String resolvedRoot,
    required String currentPath,
    required StorageCategory? categoryFilter,
    required ExplorerSizeFilter sizeFilter,
    required ExplorerAgeFilter ageFilter,
    required String? locationFilter,
    required String searchQuery,
    required ExplorerSortField sortField,
    required ExplorerSortDirection sortDirection,
  }) async {
    final repo = _unifiedIndexRepository!;
    final volumeStats = await _diskSpaceProvider.getVolumeStats(resolvedRoot);
    final breadcrumbs = _buildBreadcrumbs(resolvedRoot, currentPath);
    final trimmedQuery = searchQuery.trim().toLowerCase();
    final hasSizeOrAgeFilter =
        sizeFilter != ExplorerSizeFilter.any ||
        ageFilter != ExplorerAgeFilter.any;
    final isSearchActive = trimmedQuery.isNotEmpty ||
        hasSizeOrAgeFilter ||
        locationFilter != null;

    final currentEntry = await repo.getByPath(currentPath);
    if (currentEntry == null || currentEntry.id == null) {
      return ExplorerViewSnapshot(
        rootPath: resolvedRoot,
        currentPath: currentPath,
        breadcrumbs: breadcrumbs,
        volumeStats: volumeStats,
        categories: _toCategoryUsageList(null, null),
        entries: const <ExplorerEntry>[],
        totalScannedBytes: 0,
        totalFileCount: 0,
        isSearchActive: isSearchActive,
        spaceBreakdown: StorageSpaceBreakdown(
          volumeTotalBytes: volumeStats.totalBytes,
          volumeUsedBytes: volumeStats.usedBytes,
          volumeFreeBytes: volumeStats.freeBytes,
          unaccountedBytes: volumeStats.usedBytes,
        ),
      );
    }

    final scopeAggregate = await repo.getDirectoryAggregate(currentEntry.id!);
    final totalBytes = scopeAggregate?.logicalSizeBytes ?? 0;
    final totalFiles = scopeAggregate?.recursiveFileCount ?? 0;
    final categories = _categoriesFromAggregate(scopeAggregate);
    final entries = <ExplorerEntry>[];

    if (isSearchActive) {
      final now = DateTime.now().toUtc();
      final effectiveLocation = locationFilter != null &&
              _isWithinOrEqual(locationFilter, currentPath)
          ? locationFilter
          : currentPath;
      final page = await repo.queryEntriesKeyset(
        IndexEntryQuery(
          volumeId: currentEntry.volumeId,
          pathPrefix: effectiveLocation,
          nameContains: trimmedQuery.isEmpty ? null : trimmedQuery,
          category: categoryFilter?.storageKey,
          entryKind: hasSizeOrAgeFilter ? IndexEntryKind.file : null,
          minLogicalSizeBytes: sizeFilter.minBytes,
          maxLogicalSizeBytes: sizeFilter.maxBytes,
          minModifiedAt: ageFilter.minModifiedAtMs(now),
          maxModifiedAt: ageFilter.maxModifiedAtMs(now),
          sortBy: _mapIndexSort(sortField),
        ),
        limit: 500,
      );
      for (final item in page.items) {
        if (item.path == currentPath ||
            !_isWithinOrEqual(item.path, currentPath) ||
            _isRemovedInSession(item.path)) {
          continue;
        }
        if (item.entryKind == IndexEntryKind.directory) {
          final agg = item.id == null
              ? null
              : await repo.getDirectoryAggregate(item.id!);
          final breakdown = _decodeBreakdownJson(agg?.categoryBreakdownJson);
          final folderBytes = categoryFilter == null
              ? (agg?.logicalSizeBytes ?? item.logicalSizeBytes)
              : (breakdown[categoryFilter.storageKey] ?? 0);
          final folderFiles = agg?.recursiveFileCount ?? 0;
          if (categoryFilter != null && folderBytes == 0) {
            continue;
          }
          entries.add(
            ExplorerEntry(
              path: item.path,
              name: item.name,
              parentPath: _parentPath(item.path),
              kind: ExplorerEntryKind.folder,
              sizeBytes: folderBytes,
              modifiedAt: DateTime.fromMillisecondsSinceEpoch(
                item.modifiedAt,
                isUtc: true,
              ),
              category: categoryFilter ?? _dominantCategory(breakdown),
              fileCount: folderFiles,
              isProtected: _isProtectedPath(item.path),
              isSystemProtected: _isSystemProtectedPath(item.path),
            ),
          );
        } else {
          final category = StorageCategory.fromStorageKey(item.category);
          if (categoryFilter != null && category != categoryFilter) {
            continue;
          }
          entries.add(_fileEntryFromIndex(item, category));
        }
      }
    } else {
      final childAggregates = await repo.listChildAggregates(
        currentEntry.id!,
        limit: 2000,
      );
      final aggByDirId = <int, IndexDirectoryAggregate>{
        for (final agg in childAggregates) agg.directoryId: agg,
      };

      final allChildren = <IndexEntry>[];
      IndexKeysetCursor? cursor;
      final indexSort = _mapIndexSort(sortField);
      while (allChildren.length < 10000) {
        final page = await repo.listChildrenKeyset(
          parentId: currentEntry.id!,
          sortBy: indexSort,
          after: cursor,
          limit: 1000,
        );
        if (page.items.isEmpty) {
          break;
        }
        allChildren.addAll(page.items);
        if (!page.hasMore || page.nextCursor == null) {
          break;
        }
        cursor = page.nextCursor;
      }

      for (final child in allChildren) {
        if (_isRemovedInSession(child.path)) {
          continue;
        }
        if (child.entryKind == IndexEntryKind.directory) {
          final agg = child.id == null ? null : aggByDirId[child.id!];
          final breakdown = _decodeBreakdownJson(agg?.categoryBreakdownJson);
          final folderBytes = categoryFilter == null
              ? (agg?.logicalSizeBytes ?? child.logicalSizeBytes)
              : (breakdown[categoryFilter.storageKey] ?? 0);
          final folderFiles = agg?.recursiveFileCount ?? 0;
          if (categoryFilter != null && folderBytes == 0) {
            continue;
          }
          entries.add(
            ExplorerEntry(
              path: child.path,
              name: child.name,
              parentPath: currentPath,
              kind: ExplorerEntryKind.folder,
              sizeBytes: folderBytes,
              modifiedAt: DateTime.fromMillisecondsSinceEpoch(
                child.modifiedAt,
                isUtc: true,
              ),
              category: categoryFilter ?? _dominantCategory(breakdown),
              fileCount: folderFiles,
              isProtected: _isProtectedPath(child.path),
              isSystemProtected: _isSystemProtectedPath(child.path),
            ),
          );
        } else {
          final category = StorageCategory.fromStorageKey(child.category);
          if (categoryFilter != null && category != categoryFilter) {
            continue;
          }
          entries.add(_fileEntryFromIndex(child, category));
        }
      }
    }

    final rootAggregate = currentPath == resolvedRoot
        ? scopeAggregate
        : await (() async {
            final rootEntry = await repo.getByPath(resolvedRoot);
            if (rootEntry?.id == null) return null;
            return repo.getDirectoryAggregate(rootEntry!.id!);
          })();
    final volumeIndexedBytes = rootAggregate == null
        ? totalBytes
        : (rootAggregate.allocatedSizeBytes > 0
              ? rootAggregate.allocatedSizeBytes
              : rootAggregate.logicalSizeBytes);
    final latestSession = await _indexScanSessionRepository?.getLatestForVolume(
      currentEntry.volumeId,
      rootPath: resolvedRoot,
    );
    final inaccessibleCount = latestSession?.skippedCount ?? 0;
    final unaccountedBytes = math.max(
      0,
      volumeStats.usedBytes - volumeIndexedBytes,
    );

    _sortEntries(entries, sortField, sortDirection);
    return ExplorerViewSnapshot(
      rootPath: resolvedRoot,
      currentPath: currentPath,
      breadcrumbs: breadcrumbs,
      volumeStats: volumeStats,
      categories: categories,
      entries: entries,
      totalScannedBytes: totalBytes,
      totalFileCount: totalFiles,
      isSearchActive: isSearchActive,
      spaceBreakdown: StorageSpaceBreakdown(
        volumeTotalBytes: volumeStats.totalBytes,
        volumeUsedBytes: volumeStats.usedBytes,
        volumeFreeBytes: volumeStats.freeBytes,
        indexedBytes: totalBytes,
        volumeIndexedBytes: volumeIndexedBytes,
        inaccessibleCount: inaccessibleCount,
        unaccountedBytes: unaccountedBytes,
      ),
    );
  }

  @override
  Future<List<ExplorerEntry>> collectFilesForReview(
    ExplorerEntry entry, {
    int limit = 200,
  }) async {
    if (!entry.isFolder) {
      return <ExplorerEntry>[entry];
    }
    final repo = _unifiedIndexRepository;
    if (repo != null) {
      final dirEntry = await repo.getByPath(entry.path);
      final page = await repo.queryEntriesKeyset(
        IndexEntryQuery(
          volumeId: dirEntry?.volumeId,
          pathPrefix: entry.path,
          entryKind: IndexEntryKind.file,
        ),
        limit: limit,
      );
      return page.items
          .where((item) => !_isRemovedInSession(item.path))
          .map(
            (item) => _fileEntryFromIndex(
              item,
              StorageCategory.fromStorageKey(item.category),
            ),
          )
          .toList(growable: false);
    }

    final index = _cachedIndex;
    if (index == null) {
      return const <ExplorerEntry>[];
    }
    return index
        .filesUnder(entry.path)
        .take(limit)
        .map(
          (f) {
            final ext = _extensionOf(f.path);
            return ExplorerEntry(
              path: f.path,
              name: _baseName(f.path),
              parentPath: _parentPath(f.path),
              kind: ExplorerEntryKind.file,
              sizeBytes: f.sizeBytes,
              modifiedAt: f.modifiedAt.toUtc(),
              category: StorageCategory.fromStorageKey(f.category),
              extension: ext,
              isProtected: _isProtectedPath(f.path),
              isSystemProtected: _isSystemProtectedPath(f.path),
              previewKind: _previewKindForExtension(ext),
            );
          },
        )
        .toList(growable: false);
  }

  bool _isRemovedInSession(String path) {
    if (_sessionRemovedPaths.isEmpty) {
      return false;
    }
    for (final removed in _sessionRemovedPaths) {
      if (path == removed || path.startsWith('$removed/')) {
        return true;
      }
    }
    return false;
  }

  IndexSortField _mapIndexSort(ExplorerSortField sortField) {
    return switch (sortField) {
      ExplorerSortField.name => IndexSortField.nameAsc,
      ExplorerSortField.size => IndexSortField.logicalSizeDesc,
      ExplorerSortField.age => IndexSortField.modifiedAtDesc,
      ExplorerSortField.type => IndexSortField.nameAsc,
    };
  }

  static Map<String, int> _decodeBreakdownJson(String? rawJson) {
    if (rawJson == null || rawJson.isEmpty) {
      return const <String, int>{};
    }
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) {
        return const <String, int>{};
      }
      final result = <String, int>{};
      for (final entry in decoded.entries) {
        final value = entry.value;
        if (value is num) {
          result[entry.key] = value.toInt();
        }
      }
      return result;
    } catch (_) {
      return const <String, int>{};
    }
  }

  List<CategoryUsage> _categoriesFromAggregate(
    IndexDirectoryAggregate? aggregate,
  ) {
    final breakdown = _decodeBreakdownJson(aggregate?.categoryBreakdownJson);
    return StorageCategory.values
        .map(
          (cat) => CategoryUsage(
            category: cat,
            bytes: breakdown[cat.storageKey] ?? 0,
            fileCount: 0,
          ),
        )
        .toList(growable: false);
  }

  StorageCategory _dominantCategory(Map<String, int> breakdown) {
    if (breakdown.isEmpty) {
      return StorageCategory.other;
    }
    var best = StorageCategory.other;
    var bestBytes = -1;
    for (final entry in breakdown.entries) {
      if (entry.value > bestBytes) {
        bestBytes = entry.value;
        best = StorageCategory.fromStorageKey(entry.key);
      }
    }
    return best;
  }

  ExplorerEntry _fileEntryFromIndex(
    IndexEntry file,
    StorageCategory category,
  ) {
    final ext = _extensionOf(file.name);
    return ExplorerEntry(
      path: file.path,
      name: file.name,
      parentPath: _parentPath(file.path),
      kind: ExplorerEntryKind.file,
      sizeBytes: file.logicalSizeBytes,
      modifiedAt: DateTime.fromMillisecondsSinceEpoch(
        file.modifiedAt,
        isUtc: true,
      ),
      category: category,
      extension: ext,
      isProtected: _isProtectedPath(file.path),
      isSystemProtected: _isSystemProtectedPath(file.path),
      previewKind: _previewKindForExtension(ext),
    );
  }

  bool _isProtectedPath(String path) {
    return _protectedChecker.isProtected(
      path,
      operation: ProtectedOperation.filing,
    );
  }

  bool _isSystemProtectedPath(String path) {
    final match = _protectedChecker.check(
      path,
      operation: ProtectedOperation.filing,
    );
    return match != null &&
        match.category != ProtectedLocationCategory.userProtected;
  }

  List<ExplorerEntry> _buildDirectoryEntries({
    required _ExplorerIndex index,
    required String folderPath,
    required StorageCategory? categoryFilter,
  }) {
    final results = <ExplorerEntry>[];

    final childFolders = index.childFolders[folderPath];
    if (childFolders != null) {
      for (final childPath in childFolders) {
        final stats = index.folderStats[childPath];
        if (stats == null) {
          continue;
        }
        final folderBytes = categoryFilter == null
            ? stats.totalBytes
            : (stats.categoryBytes[categoryFilter] ?? 0);
        final folderFiles = categoryFilter == null
            ? stats.fileCount
            : (stats.categoryCounts[categoryFilter] ?? 0);
        if (categoryFilter != null && folderFiles == 0) {
          continue;
        }
        results.add(
          ExplorerEntry(
            path: childPath,
            name: _baseName(childPath),
            parentPath: folderPath,
            kind: ExplorerEntryKind.folder,
            sizeBytes: folderBytes,
            modifiedAt: stats.latestModifiedAt,
            category: categoryFilter ?? stats.dominantCategory,
            fileCount: folderFiles,
            isProtected: _isProtectedPath(childPath),
            isSystemProtected: _isSystemProtectedPath(childPath),
          ),
        );
      }
    }

    final directFiles = index.filesByFolder[folderPath];
    if (directFiles != null) {
      for (final file in directFiles) {
        final category = StorageCategory.fromStorageKey(file.category);
        if (categoryFilter != null && category != categoryFilter) {
          continue;
        }
        results.add(_fileEntryFromCache(file, folderPath, category));
      }
    }

    return results;
  }

  List<ExplorerEntry> _buildSearchEntries({
    required _ExplorerIndex index,
    required String scopePath,
    required String query,
    required StorageCategory? categoryFilter,
  }) {
    final results = <ExplorerEntry>[];

    for (final entry in index.folderStats.entries) {
      final path = entry.key;
      if (path == scopePath || !_isWithinOrEqual(path, scopePath)) {
        continue;
      }
      final name = _baseName(path);
      if (!name.toLowerCase().contains(query)) {
        continue;
      }
      final stats = entry.value;
      final folderBytes = categoryFilter == null
          ? stats.totalBytes
          : (stats.categoryBytes[categoryFilter] ?? 0);
      final folderFiles = categoryFilter == null
          ? stats.fileCount
          : (stats.categoryCounts[categoryFilter] ?? 0);
      if (categoryFilter != null && folderFiles == 0) {
        continue;
      }
      results.add(
        ExplorerEntry(
          path: path,
          name: name,
          parentPath: _parentPath(path),
          kind: ExplorerEntryKind.folder,
          sizeBytes: folderBytes,
          modifiedAt: stats.latestModifiedAt,
          category: categoryFilter ?? stats.dominantCategory,
          fileCount: folderFiles,
          isProtected: _isProtectedPath(path),
          isSystemProtected: _isSystemProtectedPath(path),
        ),
      );
    }

    for (final file in index.allEntries) {
      if (!_isWithinOrEqual(file.path, scopePath)) {
        continue;
      }
      final category = StorageCategory.fromStorageKey(file.category);
      if (categoryFilter != null && category != categoryFilter) {
        continue;
      }
      final name = _baseName(file.path);
      if (!name.toLowerCase().contains(query) &&
          !file.path.toLowerCase().contains(query)) {
        continue;
      }
      results.add(_fileEntryFromCache(file, _parentPath(file.path), category));
    }

    return results;
  }

  ExplorerEntry _fileEntryFromCache(
    ScanCacheEntry file,
    String parentPath,
    StorageCategory category,
  ) {
    final name = _baseName(file.path);
    final ext = _extensionOf(name);
    return ExplorerEntry(
      path: file.path,
      name: name,
      parentPath: parentPath,
      kind: ExplorerEntryKind.file,
      sizeBytes: file.sizeBytes,
      modifiedAt: file.modifiedAt,
      category: category,
      extension: ext,
      isProtected: _isProtectedPath(file.path),
      isSystemProtected: _isSystemProtectedPath(file.path),
      previewKind: _previewKindForExtension(ext),
    );
  }

  List<CategoryUsage> _computeCategoriesForEntries(List<ScanCacheEntry> files) {
    final bytesByCategory = <StorageCategory, int>{};
    final countByCategory = <StorageCategory, int>{};
    for (final file in files) {
      final category = StorageCategory.fromStorageKey(file.category);
      bytesByCategory[category] = (bytesByCategory[category] ?? 0) + file.sizeBytes;
      countByCategory[category] = (countByCategory[category] ?? 0) + 1;
    }
    return _toCategoryUsageList(bytesByCategory, countByCategory);
  }

  List<CategoryUsage> _toCategoryUsageList(
    Map<StorageCategory, int>? bytesByCategory,
    Map<StorageCategory, int>? countByCategory,
  ) {
    return StorageCategory.values
        .map(
          (cat) => CategoryUsage(
            category: cat,
            bytes: bytesByCategory?[cat] ?? 0,
            fileCount: countByCategory?[cat] ?? 0,
          ),
        )
        .toList(growable: false);
  }

  void _sortEntries(
    List<ExplorerEntry> entries,
    ExplorerSortField sortField,
    ExplorerSortDirection sortDirection,
  ) {
    final factor = sortDirection == ExplorerSortDirection.ascending ? 1 : -1;
    entries.sort((a, b) {
      final primary = switch (sortField) {
        ExplorerSortField.size => a.sizeBytes.compareTo(b.sizeBytes),
        ExplorerSortField.age => a.modifiedAt.compareTo(b.modifiedAt),
        ExplorerSortField.type => _typeCompare(a, b),
        ExplorerSortField.name => a.name.toLowerCase().compareTo(
          b.name.toLowerCase(),
        ),
      };
      if (primary != 0) {
        return primary * factor;
      }
      if (a.kind != b.kind) {
        return a.isFolder ? -1 : 1;
      }
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
  }

  int _typeCompare(ExplorerEntry a, ExplorerEntry b) {
    if (a.isFolder != b.isFolder) {
      return a.isFolder ? -1 : 1;
    }
    final catCompare = a.category.label.compareTo(b.category.label);
    if (catCompare != 0) {
      return catCompare;
    }
    return a.extension.compareTo(b.extension);
  }

  List<ExplorerBreadcrumb> _buildBreadcrumbs(
    String rootPath,
    String currentPath,
  ) {
    final rootLabel = _baseName(rootPath).isEmpty ? rootPath : _baseName(rootPath);
    final crumbs = <ExplorerBreadcrumb>[
      ExplorerBreadcrumb(label: rootLabel, path: rootPath),
    ];
    if (currentPath == rootPath) {
      return crumbs;
    }

    final prefix = rootPath == '/' ? '/' : '$rootPath/';
    if (!currentPath.startsWith(prefix)) {
      return crumbs;
    }
    final relative = currentPath.substring(prefix.length);
    if (relative.isEmpty) {
      return crumbs;
    }

    var accumulated = rootPath == '/' ? '' : rootPath;
    for (final part in relative.split('/')) {
      if (part.isEmpty) {
        continue;
      }
      accumulated = '$accumulated/$part';
      crumbs.add(ExplorerBreadcrumb(label: part, path: accumulated));
    }
    return crumbs;
  }

  static bool _isWithinOrEqual(String path, String root) {
    if (root == '/') {
      return path.startsWith('/');
    }
    return path == root || path.startsWith('$root/');
  }

  static String _parentPath(String path) {
    final index = path.lastIndexOf('/');
    if (index <= 0) {
      return '/';
    }
    return path.substring(0, index);
  }

  static String _baseName(String path) {
    if (path == '/') {
      return '/';
    }
    final index = path.lastIndexOf('/');
    return index < 0 ? path : path.substring(index + 1);
  }

  static String _extensionOf(String name) {
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) {
      return '';
    }
    return name.substring(dot + 1).toLowerCase();
  }

  static ExplorerPreviewKind _previewKindForExtension(String ext) {
    if (_imageExtensions.contains(ext)) {
      return ExplorerPreviewKind.image;
    }
    if (_textExtensions.contains(ext)) {
      return ExplorerPreviewKind.text;
    }
    return ExplorerPreviewKind.none;
  }

  static StorageCategory _categorizePath(String path) {
    final ext = _extensionOf(_baseName(path));
    if (_imageExtensions.contains(ext) || ext == 'svg' || ext == 'heic') {
      return StorageCategory.images;
    }
    if (const <String>{'mp4', 'mkv', 'mov', 'avi', 'webm'}.contains(ext)) {
      return StorageCategory.videos;
    }
    if (const <String>{'mp3', 'flac', 'wav', 'ogg', 'm4a', 'aac'}.contains(ext)) {
      return StorageCategory.audio;
    }
    if (const <String>{'pdf', 'doc', 'docx', 'txt', 'md', 'csv', 'xlsx'}.contains(ext)) {
      return StorageCategory.documents;
    }
    if (const <String>{'zip', 'tar', 'gz', '7z', 'rar', 'iso'}.contains(ext)) {
      return StorageCategory.archives;
    }
    if (const <String>{'deb', 'AppImage', 'snap', 'flatpak'}.contains(ext)) {
      return StorageCategory.appsAndCaches;
    }
    return StorageCategory.other;
  }

  static Future<bool> _defaultOpenDirectory(String directoryPath) async {
    try {
      final result = await Process.run(
        'xdg-open',
        <String>['--', directoryPath],
      );
      return result.exitCode == 0;
    } on ProcessException {
      return false;
    }
  }
}

class _FolderAggregate {
  int totalBytes = 0;
  int fileCount = 0;
  DateTime latestModifiedAt = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  final Map<StorageCategory, int> categoryBytes = <StorageCategory, int>{};
  final Map<StorageCategory, int> categoryCounts = <StorageCategory, int>{};

  StorageCategory get dominantCategory {
    var best = StorageCategory.other;
    var bestBytes = -1;
    for (final entry in categoryBytes.entries) {
      if (entry.value > bestBytes) {
        best = entry.key;
        bestBytes = entry.value;
      }
    }
    return best;
  }
}

class _ExplorerIndex {
  _ExplorerIndex({
    required this.rootPath,
    required this.allEntries,
    required this.filesByFolder,
    required this.childFolders,
    required this.folderStats,
  });

  final String rootPath;
  final List<ScanCacheEntry> allEntries;
  final Map<String, List<ScanCacheEntry>> filesByFolder;
  final Map<String, Set<String>> childFolders;
  final Map<String, _FolderAggregate> folderStats;

  List<ScanCacheEntry> filesUnder(String scopePath) {
    if (scopePath == rootPath) {
      return allEntries;
    }
    final prefix = scopePath == '/' ? '/' : '$scopePath/';
    return allEntries
        .where((e) => e.path.startsWith(prefix))
        .toList(growable: false);
  }

  static _ExplorerIndex build({
    required String rootPath,
    required List<ScanCacheEntry> entries,
  }) {
    final filesByFolder = <String, List<ScanCacheEntry>>{};
    final childFolders = <String, Set<String>>{};
    final folderStats = <String, _FolderAggregate>{
      rootPath: _FolderAggregate(),
    };

    for (final entry in entries) {
      final path = entry.path;
      final parent = LocalStorageExplorerService._parentPath(path);
      final category = StorageCategory.fromStorageKey(entry.category);

      filesByFolder.putIfAbsent(parent, () => <ScanCacheEntry>[]).add(entry);

      // Walk ancestors from immediate parent up to rootPath.
      var cursor = parent;
      while (true) {
        final stats = folderStats.putIfAbsent(cursor, _FolderAggregate.new);
        stats.totalBytes += entry.sizeBytes;
        stats.fileCount += 1;
        if (entry.modifiedAt.isAfter(stats.latestModifiedAt)) {
          stats.latestModifiedAt = entry.modifiedAt;
        }
        stats.categoryBytes[category] =
            (stats.categoryBytes[category] ?? 0) + entry.sizeBytes;
        stats.categoryCounts[category] =
            (stats.categoryCounts[category] ?? 0) + 1;

        if (cursor == rootPath || cursor == '/') {
          break;
        }
        final upper = LocalStorageExplorerService._parentPath(cursor);
        if (!LocalStorageExplorerService._isWithinOrEqual(upper, rootPath)) {
          break;
        }
        childFolders.putIfAbsent(upper, () => <String>{}).add(cursor);
        if (upper == cursor) {
          break;
        }
        cursor = upper;
      }
    }

    return _ExplorerIndex(
      rootPath: rootPath,
      allEntries: entries,
      filesByFolder: filesByFolder,
      childFolders: childFolders,
      folderStats: folderStats,
    );
  }
}
