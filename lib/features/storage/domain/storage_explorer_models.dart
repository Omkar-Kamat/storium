import 'dart:typed_data';

import '../../dashboard/domain/storage_category.dart';
import '../../dashboard/domain/storage_scan_models.dart';

/// Kind of entry displayed in the unified Storage Explorer.
enum ExplorerEntryKind {
  /// Directory aggregating all descendant files.
  folder,

  /// Individual file on disk.
  file,
}

/// Sort fields supported by the Storage Explorer.
enum ExplorerSortField {
  /// Sort by total size in bytes.
  size('Size'),

  /// Sort by last modified timestamp (age).
  age('Age'),

  /// Sort by storage category / type.
  type('Type'),

  /// Sort alphabetically by entry name.
  name('Name');

  const ExplorerSortField(this.label);

  /// Human-readable sort label.
  final String label;
}

/// Sort direction for the Storage Explorer list.
enum ExplorerSortDirection {
  /// Smallest / oldest / A-Z first.
  ascending,

  /// Largest / newest / Z-A first.
  descending,
}

/// Kind of inline or Quick Look preview available for an entry.
enum ExplorerPreviewKind {
  /// Raster image preview.
  image,

  /// Plain-text snippet preview.
  text,

  /// No inline content preview available.
  none,
}

/// Single folder or file row displayed in the Storage Explorer.
class ExplorerEntry {
  /// Creates an [ExplorerEntry].
  const ExplorerEntry({
    required this.path,
    required this.name,
    required this.parentPath,
    required this.kind,
    required this.sizeBytes,
    required this.modifiedAt,
    required this.category,
    this.fileCount = 1,
    this.extension = '',
    this.isProtected = false,
    this.isSystemProtected = false,
    this.previewKind = ExplorerPreviewKind.none,
  });

  /// Absolute path on disk.
  final String path;

  /// Display name (file name or folder name).
  final String name;

  /// Parent directory path.
  final String parentPath;

  /// Whether this entry is a folder or a file.
  final ExplorerEntryKind kind;

  /// Total size in bytes (aggregated recursively for folders).
  final int sizeBytes;

  /// Last modified timestamp (latest descendant timestamp for folders).
  final DateTime modifiedAt;

  /// Primary storage category.
  final StorageCategory category;

  /// Number of files contained (1 for files, recursive count for folders).
  final int fileCount;

  /// Lowercase file extension without leading dot, or empty for folders.
  final String extension;

  /// Whether this path is in protected locations.
  final bool isProtected;

  /// Whether this path is a built-in system protected location.
  final bool isSystemProtected;

  /// Preview type available for this entry.
  final ExplorerPreviewKind previewKind;

  /// Returns `true` when this entry represents a folder.
  bool get isFolder => kind == ExplorerEntryKind.folder;

  /// Returns a copy with updated protection flags.
  ExplorerEntry copyWith({
    bool? isProtected,
    bool? isSystemProtected,
  }) {
    return ExplorerEntry(
      path: path,
      name: name,
      parentPath: parentPath,
      kind: kind,
      sizeBytes: sizeBytes,
      modifiedAt: modifiedAt,
      category: category,
      fileCount: fileCount,
      extension: extension,
      isProtected: isProtected ?? this.isProtected,
      isSystemProtected: isSystemProtected ?? this.isSystemProtected,
      previewKind: previewKind,
    );
  }
}

/// Clickable breadcrumb segment from the drive/scan root down to the current folder.
class ExplorerBreadcrumb {
  /// Creates an [ExplorerBreadcrumb].
  const ExplorerBreadcrumb({
    required this.label,
    required this.path,
  });

  /// Short segment label.
  final String label;

  /// Absolute directory path represented by this segment.
  final String path;
}

/// Size filter presets for the Storage Explorer and treemap (EXP-05).
enum ExplorerSizeFilter {
  /// No size restriction.
  any('Any size'),

  /// Files/folders under 1 MiB.
  under1Mb('< 1 MB'),

  /// Files/folders at least 10 MiB.
  over10Mb('>= 10 MB'),

  /// Files/folders at least 100 MiB.
  over100Mb('>= 100 MB'),

  /// Files/folders at least 1 GiB.
  over1Gb('>= 1 GB');

  const ExplorerSizeFilter(this.label);

  /// Human-readable filter label.
  final String label;

  /// Minimum logical size in bytes, or `null` if unbounded below.
  int? get minBytes => switch (this) {
    ExplorerSizeFilter.any => null,
    ExplorerSizeFilter.under1Mb => null,
    ExplorerSizeFilter.over10Mb => 10 * 1024 * 1024,
    ExplorerSizeFilter.over100Mb => 100 * 1024 * 1024,
    ExplorerSizeFilter.over1Gb => 1024 * 1024 * 1024,
  };

  /// Maximum logical size in bytes, or `null` if unbounded above.
  int? get maxBytes => switch (this) {
    ExplorerSizeFilter.under1Mb => 1024 * 1024 - 1,
    _ => null,
  };

  /// Returns whether [sizeBytes] satisfies this filter.
  bool matches(int sizeBytes) {
    final min = minBytes;
    if (min != null && sizeBytes < min) {
      return false;
    }
    final max = maxBytes;
    if (max != null && sizeBytes > max) {
      return false;
    }
    return true;
  }
}

/// Age filter presets for the Storage Explorer and treemap (EXP-05).
enum ExplorerAgeFilter {
  /// No age restriction.
  any('Any age'),

  /// Modified within the last 7 days.
  last7Days('Last 7 days'),

  /// Modified within the last 30 days.
  last30Days('Last 30 days'),

  /// Not modified for at least 90 days.
  olderThan90Days('90+ days old'),

  /// Not modified for at least 365 days.
  olderThan1Year('1+ year old');

  const ExplorerAgeFilter(this.label);

  /// Human-readable filter label.
  final String label;

  /// Minimum modification epoch ms (inclusive), or `null`.
  int? minModifiedAtMs(DateTime now) => switch (this) {
    ExplorerAgeFilter.last7Days =>
      now.subtract(const Duration(days: 7)).millisecondsSinceEpoch,
    ExplorerAgeFilter.last30Days =>
      now.subtract(const Duration(days: 30)).millisecondsSinceEpoch,
    _ => null,
  };

  /// Maximum modification epoch ms (inclusive), or `null`.
  int? maxModifiedAtMs(DateTime now) => switch (this) {
    ExplorerAgeFilter.olderThan90Days =>
      now.subtract(const Duration(days: 90)).millisecondsSinceEpoch,
    ExplorerAgeFilter.olderThan1Year =>
      now.subtract(const Duration(days: 365)).millisecondsSinceEpoch,
    _ => null,
  };

  /// Returns whether [modifiedAt] satisfies this filter relative to [now].
  bool matches(DateTime modifiedAt, {DateTime? now}) {
    final ref = now ?? DateTime.now().toUtc();
    final ms = modifiedAt.toUtc().millisecondsSinceEpoch;
    final minMs = minModifiedAtMs(ref);
    if (minMs != null && ms < minMs) {
      return false;
    }
    final maxMs = maxModifiedAtMs(ref);
    if (maxMs != null && ms > maxMs) {
      return false;
    }
    return true;
  }
}

/// Honest accounting separating indexed, inaccessible, and unaccounted storage
/// on the active volume (EXP-07).
class StorageSpaceBreakdown {
  /// Creates a [StorageSpaceBreakdown].
  const StorageSpaceBreakdown({
    this.volumeTotalBytes = 0,
    this.volumeUsedBytes = 0,
    this.volumeFreeBytes = 0,
    this.indexedBytes = 0,
    this.volumeIndexedBytes = 0,
    this.inaccessibleCount = 0,
    this.unaccountedBytes = 0,
  });

  /// Total capacity of the mounted volume.
  final int volumeTotalBytes;

  /// OS-reported used bytes on the mounted volume.
  final int volumeUsedBytes;

  /// OS-reported free bytes on the mounted volume.
  final int volumeFreeBytes;

  /// Total indexed bytes in the current folder/filter scope.
  final int indexedBytes;

  /// Total indexed bytes under the volume/scan root.
  final int volumeIndexedBytes;

  /// Number of inaccessible or skipped locations during the latest scan.
  final int inaccessibleCount;

  /// Used bytes on the volume not accounted for by the indexed root
  /// (e.g., OS/system directories, other users, filesystem overhead).
  final int unaccountedBytes;
}

/// Complete view state returned by [StorageExplorerService] for a folder or search.
class ExplorerViewSnapshot {
  /// Creates an [ExplorerViewSnapshot].
  const ExplorerViewSnapshot({
    required this.rootPath,
    required this.currentPath,
    required this.breadcrumbs,
    required this.volumeStats,
    required this.categories,
    required this.entries,
    required this.totalScannedBytes,
    required this.totalFileCount,
    this.isSearchActive = false,
    this.spaceBreakdown = const StorageSpaceBreakdown(),
  });

  /// Root directory of the drive/scan overview.
  final String rootPath;

  /// Directory currently being viewed.
  final String currentPath;

  /// Breadcrumb trail from [rootPath] to [currentPath].
  final List<ExplorerBreadcrumb> breadcrumbs;

  /// Disk capacity and free space metrics.
  final DiskVolumeStats volumeStats;

  /// Category breakdown for the current scope (or drive overview).
  final List<CategoryUsage> categories;

  /// Filtered and sorted folder/file entries in the current view.
  final List<ExplorerEntry> entries;

  /// Total scanned bytes in the current scope.
  final int totalScannedBytes;

  /// Total number of scanned files in the current scope.
  final int totalFileCount;

  /// Whether [entries] are the result of a global/subtree search.
  final bool isSearchActive;

  /// Breakdown of indexed, inaccessible, unaccounted, and free storage.
  final StorageSpaceBreakdown spaceBreakdown;
}

/// Loaded preview payload for an [ExplorerEntry].
class ExplorerPreviewData {
  /// Creates an [ExplorerPreviewData].
  const ExplorerPreviewData({
    required this.path,
    required this.kind,
    this.imageBytes,
    this.textSnippet,
    this.errorMessage,
  });

  /// Path of the previewed file.
  final String path;

  /// Preview kind.
  final ExplorerPreviewKind kind;

  /// Image bytes when [kind] is [ExplorerPreviewKind.image].
  final Uint8List? imageBytes;

  /// Text snippet when [kind] is [ExplorerPreviewKind.text].
  final String? textSnippet;

  /// Friendly error or skip message when preview could not be loaded.
  final String? errorMessage;
}
