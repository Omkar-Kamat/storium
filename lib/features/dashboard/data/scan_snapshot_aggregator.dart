import '../../../core/database/models/scan_cache_entry.dart';
import '../domain/storage_category.dart';
import '../domain/storage_scan_models.dart';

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
    final categoryBytes = <StorageCategory, int>{
      for (final category in StorageCategory.values) category: 0,
    };
    final categoryCounts = <StorageCategory, int>{
      for (final category in StorageCategory.values) category: 0,
    };

    final folderBytes = <String, int>{};
    final folderCounts = <String, int>{};

    final normalizedRoot = _normalizeDirPath(rootPath);
    var totalScannedBytes = 0;

    for (final entry in entries) {
      final category = StorageCategory.fromStorageKey(entry.category);
      categoryBytes[category] = (categoryBytes[category] ?? 0) + entry.sizeBytes;
      categoryCounts[category] = (categoryCounts[category] ?? 0) + 1;
      totalScannedBytes += entry.sizeBytes;

      final topFolder = _topLevelFolder(entry.path, normalizedRoot);
      if (topFolder != null) {
        folderBytes[topFolder] = (folderBytes[topFolder] ?? 0) + entry.sizeBytes;
        folderCounts[topFolder] = (folderCounts[topFolder] ?? 0) + 1;
      }
    }

    final categories = StorageCategory.values
        .map(
          (category) => CategoryUsage(
            category: category,
            bytes: categoryBytes[category] ?? 0,
            fileCount: categoryCounts[category] ?? 0,
          ),
        )
        .toList(growable: false);

    final biggestFolders = folderBytes.entries
        .map(
          (entry) => FolderUsage(
            path: entry.key,
            name: _folderDisplayName(entry.key, normalizedRoot),
            bytes: entry.value,
            fileCount: folderCounts[entry.key] ?? 0,
          ),
        )
        .toList(growable: false)
      ..sort((a, b) => b.bytes.compareTo(a.bytes));

    return StorageScanSnapshot(
      volumeStats: volumeStats,
      categories: categories,
      biggestFolders: biggestFolders.take(maxBiggestFolders).toList(growable: false),
      totalScannedBytes: totalScannedBytes,
      totalFiles: entries.length,
      scannedAt: scannedAt,
      isFromCache: isFromCache,
      rootPath: rootPath,
    );
  }

  static String _normalizeDirPath(String path) {
    final replaced = path.replaceAll('\\', '/');
    if (replaced.length > 1 && replaced.endsWith('/')) {
      return replaced.substring(0, replaced.length - 1);
    }
    return replaced;
  }

  static String? _topLevelFolder(String filePath, String normalizedRoot) {
    final normalizedFile = filePath.replaceAll('\\', '/');
    if (normalizedRoot == '/') {
      final segments = normalizedFile.split('/').where((s) => s.isNotEmpty).toList();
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

  static String _folderDisplayName(String folderPath, String normalizedRoot) {
    if (folderPath == normalizedRoot) {
      final last = folderPath.split('/').where((s) => s.isNotEmpty).lastOrNull;
      return last == null ? '/' : '$last (root files)';
    }
    final last = folderPath.split('/').where((s) => s.isNotEmpty).lastOrNull;
    return last ?? folderPath;
  }
}
