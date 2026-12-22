import '../../cleanup/domain/duplicate_models.dart';

/// Top-level safety and action classification for Smart Cleanup items.
enum SmartCleanupGroup {
  /// Verified caches and build output that can be rebuilt when needed.
  regenerable('Regenerable'),

  /// Duplicates, old downloads, and large files that require user approval.
  needsReview('Needs review'),

  /// Source code, important folders, and system files excluded by default.
  protected('Protected');

  const SmartCleanupGroup(this.label);

  /// Plain-language display label.
  final String label;
}

/// Filters available on the Smart Cleanup view.
enum SmartCleanupFilter {
  /// Show all items in the active group.
  all('All'),

  /// Verified caches and developer build output.
  cachesAndBuildOutput('Caches & build output'),

  /// Large files above the size threshold.
  largeFiles('Large files'),

  /// Older files and downloads (using last-opened time when available).
  oldFiles('Old files'),

  /// Exact duplicates and similar photos.
  duplicates('Duplicates'),

  /// Protected source code, important folders, and system files.
  protected('Protected');

  const SmartCleanupFilter(this.label);

  /// Plain-language filter chip label.
  final String label;
}

/// Sort options for Smart Cleanup items.
enum SmartCleanupSortField {
  /// Sort by size in bytes.
  size('Size'),

  /// Sort by last opened time (or modified time when unsure).
  lastOpened('Last opened'),

  /// Sort alphabetically by name.
  name('Name');

  const SmartCleanupSortField(this.label);

  /// Display label.
  final String label;
}

/// Reliability of a file's last-opened timestamp.
enum LastOpenedStatus {
  /// A distinct last-opened (`atime`) timestamp was observed on disk.
  known,

  /// Last-opened time could not be reliably confirmed (e.g., `relatime` or
  /// cache-only metadata), so age alone does not prove the file is unused.
  uncertain,
}

/// A single file or folder surfaced in the Smart Cleanup view.
class SmartCleanupItem {
  /// Creates a [SmartCleanupItem].
  const SmartCleanupItem({
    required this.path,
    required this.name,
    required this.sizeBytes,
    required this.group,
    required this.filters,
    required this.reason,
    this.detailNote,
    this.modifiedAt,
    this.lastOpenedAt,
    this.lastOpenedStatus = LastOpenedStatus.uncertain,
    this.isFolder = false,
    this.duplicateGroupId,
    this.isSuggestedKeep = false,
    this.rebuildNote,
  });

  /// Absolute path on disk.
  final String path;

  /// Display name.
  final String name;

  /// Size in bytes.
  final int sizeBytes;

  /// Group classification (`regenerable`, `needsReview`, `protected`).
  final SmartCleanupGroup group;

  /// Filter tags matching this item.
  final Set<SmartCleanupFilter> filters;

  /// Short plain-language reason shown on the row.
  final String reason;

  /// Optional secondary note (e.g., uncertainty notice or rebuild note).
  final String? detailNote;

  /// Last modified timestamp (UTC), if known.
  final DateTime? modifiedAt;

  /// Last opened timestamp (UTC), if reliably known.
  final DateTime? lastOpenedAt;

  /// Whether [lastOpenedAt] is reliably known or uncertain.
  final LastOpenedStatus lastOpenedStatus;

  /// Whether this entry represents a directory (e.g., a build cache folder).
  final bool isFolder;

  /// Identifier linking copies in the same duplicate/similar set.
  final String? duplicateGroupId;

  /// Whether this copy is suggested to keep in a duplicate group.
  final bool isSuggestedKeep;

  /// Optional note explaining how a regenerable item is rebuilt.
  final String? rebuildNote;

  /// Whether this item can be selected and moved to Recovery.
  bool get isSelectable => group != SmartCleanupGroup.protected;

  /// Human-friendly description of when the file was last opened or why we
  /// are unsure.
  String get usageSummary {
    if (lastOpenedStatus == LastOpenedStatus.known && lastOpenedAt != null) {
      return 'Last opened ${_formatRelativeAge(lastOpenedAt!)}';
    }
    if (modifiedAt != null) {
      return 'Last opened unknown · modified ${_formatRelativeAge(modifiedAt!)}';
    }
    return 'Last opened unknown';
  }

  static String _formatRelativeAge(DateTime timestampUtc) {
    final days = DateTime.now().toUtc().difference(timestampUtc).inDays;
    if (days <= 0) {
      return 'today';
    }
    if (days == 1) {
      return '1 day ago';
    }
    if (days < 30) {
      return '$days days ago';
    }
    final months = days ~/ 30;
    if (months < 12) {
      return months == 1 ? '1 month ago' : '$months months ago';
    }
    final years = days ~/ 365;
    return years == 1 ? '1 year ago' : '$years years ago';
  }
}

/// Summary metrics for one [SmartCleanupGroup].
class SmartCleanupGroupSummary {
  /// Creates a [SmartCleanupGroupSummary].
  const SmartCleanupGroupSummary({
    required this.group,
    required this.itemCount,
    required this.totalBytes,
  });

  /// Target group.
  final SmartCleanupGroup group;

  /// Number of items in this group.
  final int itemCount;

  /// Combined bytes across items in this group.
  final int totalBytes;
}

/// Complete Smart Cleanup scan result across all three groups.
class SmartCleanupScanResult {
  /// Creates a [SmartCleanupScanResult].
  const SmartCleanupScanResult({
    required this.items,
    required this.scannedAt,
    required this.rootPath,
    this.duplicateGroups = const <DuplicateGroup>[],
  });

  /// All discovered items across `regenerable`, `needsReview`, and `protected`.
  final List<SmartCleanupItem> items;

  /// UTC timestamp when the scan completed.
  final DateTime scannedAt;

  /// Root directory that was scanned.
  final String rootPath;

  /// Related exact-duplicate and similar-photo groups for Best Copy review.
  final List<DuplicateGroup> duplicateGroups;

  /// Items belonging to [group].
  List<SmartCleanupItem> itemsForGroup(SmartCleanupGroup group) =>
      items.where((item) => item.group == group).toList(growable: false);

  /// Summary for [group].
  SmartCleanupGroupSummary summaryFor(SmartCleanupGroup group) {
    var count = 0;
    var bytes = 0;
    for (final item in items) {
      if (item.group == group) {
        count++;
        bytes += item.sizeBytes;
      }
    }
    return SmartCleanupGroupSummary(
      group: group,
      itemCount: count,
      totalBytes: bytes,
    );
  }
}

/// Result of moving approved Smart Cleanup items to Recovery.
class SmartCleanupMoveResult {
  /// Creates a [SmartCleanupMoveResult].
  const SmartCleanupMoveResult({
    required this.movedCount,
    required this.movedBytes,
    required this.movedPaths,
    required this.trashEntryIds,
    this.failedPaths = const <String>[],
  });

  /// Number of items moved to Recovery.
  final int movedCount;

  /// Combined size of items moved to Recovery (still on disk until emptied).
  final int movedBytes;

  /// Original paths of items moved to Recovery.
  final List<String> movedPaths;

  /// Created Recovery (`trash_index`) entry IDs for Undo.
  final List<int> trashEntryIds;

  /// Paths that could not be moved.
  final List<String> failedPaths;
}
