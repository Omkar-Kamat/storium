import 'dart:typed_data';

import '../../dashboard/domain/storage_category.dart';

/// Active tool tab on the Cleanup screen.
enum CleanupTab {
  /// Safe junk categories (caches, thumbnails, trash, logs, packages).
  junk,

  /// Largest files across the user's home/scan directory.
  biggestFiles,

  /// Files not opened or changed for a chosen period, plus used installers/archives.
  forgottenFiles,

  /// Two-stage exact duplicate and similar photo finder.
  duplicates,
}

/// Kind of inline preview available for a scanned file.
enum FilePreviewKind {
  /// Raster image preview rendered from local bytes.
  image,

  /// Plain-text snippet preview.
  text,

  /// No inline preview available.
  none,
}

/// Sortable columns for the Biggest Files and Forgotten Files lists.
enum FileSortField {
  /// Sort by file size in bytes.
  size('Size'),

  /// Sort alphabetically by file name.
  name('Name'),

  /// Sort by storage category.
  type('Type'),

  /// Sort by parent folder path.
  folder('Folder'),

  /// Sort by last modified timestamp.
  modifiedAt('Modified'),

  /// Sort by last accessed (opened) timestamp.
  accessedAt('Last opened');

  const FileSortField(this.label);

  /// Human-readable label shown in the sort selector.
  final String label;
}

/// Sort direction for file lists.
enum SortDirection {
  /// Smallest/oldest/A-Z first.
  ascending,

  /// Largest/newest/Z-A first.
  descending,
}

/// Inactivity threshold for the Forgotten Files tool.
enum ForgottenPeriod {
  /// 30 days without being opened or modified.
  thirtyDays('30 days', Duration(days: 30)),

  /// 90 days without being opened or modified.
  ninetyDays('90 days', Duration(days: 90)),

  /// 6 months (~180 days) without being opened or modified.
  sixMonths('6 months', Duration(days: 180)),

  /// 1 year (365 days) without being opened or modified.
  oneYear('1 year', Duration(days: 365)),

  /// 2 years (730 days) without being opened or modified.
  twoYears('2 years', Duration(days: 730));

  const ForgottenPeriod(this.label, this.duration);

  /// Human-readable period label.
  final String label;

  /// Duration threshold for inactivity.
  final Duration duration;
}

/// Filter mode within the Forgotten Files tool.
enum ForgottenFilterMode {
  /// Show both untouched files and already-used installers/archives.
  all('All forgotten'),

  /// Show only files not opened or modified within the chosen period.
  untouchedOnly('Untouched'),

  /// Show only installers and archives that appear already used.
  usedInstallersAndArchives('Used installers & archives');

  const ForgottenFilterMode(this.label);

  /// Human-readable chip label.
  final String label;
}

/// Metadata for a single file discovered for the Biggest or Forgotten tools.
class ScannedFileItem {
  /// Creates a [ScannedFileItem].
  const ScannedFileItem({
    required this.path,
    required this.name,
    required this.folder,
    required this.sizeBytes,
    required this.modifiedAt,
    required this.category,
    required this.extension,
    required this.isInstaller,
    required this.isArchive,
    required this.isUsedInstallerOrArchive,
    required this.previewKind,
    this.accessedAt,
  });

  /// Absolute file path on disk.
  final String path;

  /// Base file name including extension.
  final String name;

  /// Parent directory path.
  final String folder;

  /// File size in bytes.
  final int sizeBytes;

  /// Last modified UTC timestamp.
  final DateTime modifiedAt;

  /// Last accessed (opened) UTC timestamp, if reported by the OS.
  final DateTime? accessedAt;

  /// High-level storage category.
  final StorageCategory category;

  /// Lowercase file extension without leading dot (empty if none).
  final String extension;

  /// Whether this file is a software installer/package.
  final bool isInstaller;

  /// Whether this file is a compressed archive or disk image.
  final bool isArchive;

  /// Whether heuristics indicate this installer or archive was already used.
  final bool isUsedInstallerOrArchive;

  /// Kind of local preview supported for this file.
  final FilePreviewKind previewKind;

  /// Most recent of [modifiedAt] and [accessedAt].
  DateTime get lastActivityAt {
    final accessed = accessedAt;
    if (accessed == null) {
      return modifiedAt;
    }
    return accessed.isAfter(modifiedAt) ? accessed : modifiedAt;
  }

  /// Returns `true` if the file was neither opened nor modified since [cutoff].
  bool isUntouchedSince(DateTime cutoff) {
    return !lastActivityAt.isAfter(cutoff);
  }
}

/// Result of loading a local preview for a [ScannedFileItem].
class FilePreviewData {
  /// Creates a [FilePreviewData].
  const FilePreviewData({
    required this.path,
    required this.kind,
    this.imageBytes,
    this.textSnippet,
    this.errorMessage,
  });

  /// File path this preview belongs to.
  final String path;

  /// Kind of preview payload.
  final FilePreviewKind kind;

  /// Decoded bytes for image previews.
  final Uint8List? imageBytes;

  /// Truncated UTF-8 snippet for text previews.
  final String? textSnippet;

  /// Human-readable error if the preview could not be read.
  final String? errorMessage;
}

/// Result of scanning files for the Biggest Files and Forgotten Files tools.
class FileFinderScanResult {
  /// Creates a [FileFinderScanResult].
  const FileFinderScanResult({
    required this.files,
    required this.scannedAt,
    required this.scannedDirectoryCount,
    required this.rootPath,
  });

  /// All discovered files.
  final List<ScannedFileItem> files;

  /// UTC timestamp when the scan completed.
  final DateTime scannedAt;

  /// Number of directories visited during the scan.
  final int scannedDirectoryCount;

  /// Root directory that was scanned.
  final String rootPath;
}
