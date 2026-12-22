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
