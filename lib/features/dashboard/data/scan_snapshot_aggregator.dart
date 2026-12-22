import 'dart:convert';

import '../../../core/database/models/scan_cache_entry.dart';
import '../../../core/database/models/scan_snapshot_entry.dart';
import '../domain/storage_category.dart';
import '../domain/storage_scan_models.dart';

/// Streaming accumulator that computes a [StorageScanSnapshot] and lightweight
/// daily [ScanSnapshotEntry] records without holding all file entries in RAM.
class StreamingSnapshotAccumulator {
  /// Creates a [StreamingSnapshotAccumulator] rooted at [rootPath].
  StreamingSnapshotAccumulator({required this.rootPath})
      : _normalizedRoot = normalizeDirPath(rootPath);

  /// Root directory being aggregated.
  final String rootPath;
  final String _normalizedRoot;

  final Map<StorageCategory, int> _categoryBytes = <StorageCategory, int>{
    for (final category in StorageCategory.values) category: 0,
  };
  final Map<StorageCategory, int> _categoryCounts = <StorageCategory, int>{
    for (final category in StorageCategory.values) category: 0,
  };

  final Map<String, int> _folderBytes = <String, int>{};
  final Map<String, int> _folderCounts = <String, int>{};
  final Map<String, Map<StorageCategory, int>> _folderCategoryBytes =
      <String, Map<StorageCategory, int>>{};
  final Map<String, Map<StorageCategory, int>> _folderCategoryCounts =
      <String, Map<StorageCategory, int>>{};

  int _totalScannedBytes = 0;
  int _totalFiles = 0;

  /// Adds a single file's size and category into the streaming totals.
  void addFile({
    required String path,
    required int sizeBytes,
    required String categoryKey,
  }) {
    final category = StorageCategory.fromStorageKey(categoryKey);
    _categoryBytes[category] = (_categoryBytes[category] ?? 0) + sizeBytes;
    _categoryCounts[category] = (_categoryCounts[category] ?? 0) + 1;
    _totalScannedBytes += sizeBytes;
    _totalFiles++;

    final topFolder = topLevelFolder(path, _normalizedRoot);
    if (topFolder != null) {
      _folderBytes[topFolder] = (_folderBytes[topFolder] ?? 0) + sizeBytes;
      _folderCounts[topFolder] = (_folderCounts[topFolder] ?? 0) + 1;
      final catBytes = _folderCategoryBytes.putIfAbsent(
        topFolder,
        () => <StorageCategory, int>{},
      );
      catBytes[category] = (catBytes[category] ?? 0) + sizeBytes;
      final catCounts = _folderCategoryCounts.putIfAbsent(
        topFolder,
        () => <StorageCategory, int>{},
      );
      catCounts[category] = (catCounts[category] ?? 0) + 1;
    }
  }

  /// Adds a [ScanCacheEntry] into the streaming totals.
  void addEntry(ScanCacheEntry entry) {
    addFile(
      path: entry.path,
      sizeBytes: entry.sizeBytes,
      categoryKey: entry.category,
    );
  }

  /// Builds the [StorageScanSnapshot] from accumulated totals.
  StorageScanSnapshot build({
    required DiskVolumeStats volumeStats,
    required DateTime scannedAt,
    required bool isFromCache,
    bool isIncremental = false,
    int changedFilesCount = 0,
  }) {
    final categories = StorageCategory.values
        .map(
          (category) => CategoryUsage(
            category: category,
            bytes: _categoryBytes[category] ?? 0,
            fileCount: _categoryCounts[category] ?? 0,
          ),
        )
        .toList(growable: false);

    final biggestFolders = _folderBytes.entries
        .map(
          (entry) => FolderUsage(
            path: entry.key,
            name: folderDisplayName(entry.key, _normalizedRoot),
            bytes: entry.value,
            fileCount: _folderCounts[entry.key] ?? 0,
          ),
        )
        .toList(growable: false)
      ..sort((a, b) => b.bytes.compareTo(a.bytes));

    return StorageScanSnapshot(
      volumeStats: volumeStats,
      categories: categories,
      biggestFolders: biggestFolders
          .take(ScanSnapshotAggregator.maxBiggestFolders)
          .toList(growable: false),
      totalScannedBytes: _totalScannedBytes,
      totalFiles: _totalFiles,
      scannedAt: scannedAt,
      isFromCache: isFromCache,
      rootPath: rootPath,
      isIncremental: isIncremental,
      changedFilesCount: changedFilesCount,
    );
  }

  /// Builds lightweight [ScanSnapshotEntry] rows (totals per category and
  /// top-level folder only, never file copies).
  List<ScanSnapshotEntry> buildDailySnapshots({required DateTime scannedAt}) {
    final utc = scannedAt.toUtc();
    final dateStr =
        '${utc.year.toString().padLeft(4, '0')}-'
        '${utc.month.toString().padLeft(2, '0')}-'
        '${utc.day.toString().padLeft(2, '0')}';

    final snapshots = <ScanSnapshotEntry>[
      ScanSnapshotEntry(
        folderPath: _normalizedRoot,
        snapshotDate: dateStr,
        totalBytes: _totalScannedBytes,
        fileCount: _totalFiles,
        categoryBreakdownJson: _encodeCategoryMap(
          _categoryBytes,
          _categoryCounts,
        ),
        createdAt: utc,
      ),
    ];

    for (final entry in _folderBytes.entries) {
      if (entry.key == _normalizedRoot) {
        continue;
      }
      snapshots.add(
        ScanSnapshotEntry(
          folderPath: entry.key,
          snapshotDate: dateStr,
          totalBytes: entry.value,
          fileCount: _folderCounts[entry.key] ?? 0,
          categoryBreakdownJson: _encodeCategoryMap(
            _folderCategoryBytes[entry.key] ?? const <StorageCategory, int>{},
            _folderCategoryCounts[entry.key] ?? const <StorageCategory, int>{},
          ),
          createdAt: utc,
        ),
      );
    }

    return snapshots;
  }

  static String _encodeCategoryMap(
    Map<StorageCategory, int> bytesMap,
    Map<StorageCategory, int> countsMap,
  ) {
    final payload = <String, Map<String, int>>{};
    for (final category in StorageCategory.values) {
      final bytes = bytesMap[category] ?? 0;
      final count = countsMap[category] ?? 0;
      if (bytes > 0 || count > 0) {
        payload[category.storageKey] = <String, int>{
          'bytes': bytes,
          'fileCount': count,
        };
      }
    }
    return jsonEncode(payload);
  }

  /// Normalizes a directory path for consistent prefix matching.
  static String normalizeDirPath(String path) {
    final replaced = path.replaceAll('\\', '/');
    if (replaced.length > 1 && replaced.endsWith('/')) {
      return replaced.substring(0, replaced.length - 1);
    }
    return replaced;
  }

  /// Returns the top-level folder under [normalizedRoot] for [filePath].
  static String? topLevelFolder(String filePath, String normalizedRoot) {
    final normalizedFile = filePath.replaceAll('\\', '/');
    if (normalizedRoot == '/') {
      final segments = normalizedFile
          .split('/')
          .where((s) => s.isNotEmpty)
          .toList();
      if (segments.length <= 1) {
        return '/';
      }
      return '/${segments.first}';
    }

    final prefix = '$normalizedRoot/';
    if (!normalizedFile.startsWith(prefix)) {
      return null;
    }

    final relative = normalizedFile.substring(prefix.length);
    final slashIndex = relative.indexOf('/');
    if (slashIndex <= 0) {
      return normalizedRoot;
    }

    return '$normalizedRoot/${relative.substring(0, slashIndex)}';
  }

  /// Returns a human-readable display name for [folderPath].
  static String folderDisplayName(String folderPath, String normalizedRoot) {
    if (folderPath == normalizedRoot) {
      final last = folderPath.split('/').where((s) => s.isNotEmpty).lastOrNull;
      return last == null ? '/' : '$last (root files)';
    }
    final last = folderPath.split('/').where((s) => s.isNotEmpty).lastOrNull;
    return last ?? folderPath;
  }
}

/// Aggregates flat [ScanCacheEntry] records into a [StorageScanSnapshot].
abstract final class ScanSnapshotAggregator {
  /// Maximum number of top directories surfaced in [StorageScanSnapshot.biggestFolders].
  static const int maxBiggestFolders = 8;

  /// Builds a [StorageScanSnapshot] from [entries] and [volumeStats].
  static StorageScanSnapshot aggregate({
    required List<ScanCacheEntry> entries,
    required DiskVolumeStats volumeStats,
    required String rootPath,
    required DateTime scannedAt,
    required bool isFromCache,
  }) {
    final accumulator = StreamingSnapshotAccumulator(rootPath: rootPath);
    for (final entry in entries) {
      accumulator.addEntry(entry);
    }
    return accumulator.build(
      volumeStats: volumeStats,
      scannedAt: scannedAt,
      isFromCache: isFromCache,
    );
  }
}
