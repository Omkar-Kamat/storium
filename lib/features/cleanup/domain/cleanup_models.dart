import '../../../core/database/models/trash_index_entry.dart';

/// Identifiers for the seven safe-cleanup categories supported by Storium.
enum CleanupCategoryId {
  /// General application caches in the user's home directory.
  userCaches,

  /// Generated image and video thumbnail caches.
  thumbnailsCache,

  /// Rotated or old system log files.
  oldLogs,

  /// Files currently sitting in the desktop Trash bin.
  desktopTrash,

  /// Web browser cache files in the user's home directory.
  browserCaches,

  /// Leftover system package downloads (e.g., `.deb` archives).
  packageDownloads,

  /// Old system crash report files.
  crashReports,
}

/// A single file discovered for potential cleanup.
class CleanupItem {
  /// Creates a [CleanupItem].
  const CleanupItem({
    required this.path,
    required this.name,
    required this.sizeBytes,
    this.modifiedAt,
  });

  /// Absolute path to the file on disk.
  final String path;

  /// Display name or relative path within its category.
  final String name;

  /// File size in bytes.
  final int sizeBytes;

  /// Last modified timestamp (UTC), if available.
  final DateTime? modifiedAt;
}

/// A cleanup category with its total size, explanation, and discovered files.
class CleanupCategory {
  /// Creates a [CleanupCategory].
  const CleanupCategory({
    required this.id,
    required this.title,
    required this.explanation,
    required this.requiresAdmin,
    required this.items,
    required this.totalBytes,
    this.adminNotice,
    this.accessRestricted = false,
  });

  /// Unique category identifier.
  final CleanupCategoryId id;

  /// User-facing category title.
  final String title;

  /// Plain-language explanation of what this category contains and why it is safe.
  final String explanation;

  /// Whether cleaning this category requires administrator privileges.
  final bool requiresAdmin;

  /// Notice shown when [requiresAdmin] is `true`.
  final String? adminNotice;

  /// Whether scanning this category encountered a permission-restricted path.
  final bool accessRestricted;

  /// Exact list of files discovered in this category.
  final List<CleanupItem> items;

  /// Total size in bytes across [items].
  final int totalBytes;

  /// Number of files in this category.
  int get itemCount => items.length;

  /// Whether this category can be selected for Safe Trash cleanup.
  bool get isCleanable => !requiresAdmin && items.isNotEmpty;
}

/// Result of scanning all cleanup categories.
class CleanupScanResult {
  /// Creates a [CleanupScanResult].
  const CleanupScanResult({
    required this.categories,
    required this.scannedAt,
  });

  /// Discovered cleanup categories in display order.
  final List<CleanupCategory> categories;

  /// UTC timestamp when the scan completed.
  final DateTime scannedAt;

  /// Total bytes across all user-cleanable categories.
  int get cleanableBytes => categories
      .where((category) => !category.requiresAdmin)
      .fold<int>(0, (sum, category) => sum + category.totalBytes);

  /// Total bytes across all categories (including admin-required ones).
  int get totalBytes => categories.fold<int>(
        0,
        (sum, category) => sum + category.totalBytes,
      );
}

/// A single item that failed to move to Safe Trash during cleanup.
class CleanupFailure {
  /// Creates a [CleanupFailure].
  const CleanupFailure({
    required this.path,
    required this.reason,
  });

  /// Path of the file that could not be moved.
  final String path;

  /// Human-readable reason for the failure.
  final String reason;
}

/// Summary of executing a cleanup (or dry-run simulation).
class CleanupExecutionResult {
  /// Creates a [CleanupExecutionResult].
  const CleanupExecutionResult({
    required this.isDryRun,
    required this.recoveredBytes,
    required this.cleanedItemCount,
    required this.movedEntries,
    required this.failures,
    required this.completedAt,
    this.undone = false,
  });

  /// Whether this run was a dry-run simulation (no files moved).
  final bool isDryRun;

  /// Total bytes moved to Safe Trash (or simulated in dry-run mode).
  final int recoveredBytes;

  /// Number of files moved to Safe Trash (or simulated in dry-run mode).
  final int cleanedItemCount;

  /// Safe Trash entries created during this run, used for batch Undo.
  final List<TrashIndexEntry> movedEntries;

  /// Any files that could not be moved.
  final List<CleanupFailure> failures;

  /// UTC timestamp when the run finished.
  final DateTime completedAt;

  /// Whether this cleanup batch has already been undone.
  final bool undone;

  /// Returns a copy with [undone] updated.
  CleanupExecutionResult copyWith({bool? undone}) {
    return CleanupExecutionResult(
      isDryRun: isDryRun,
      recoveredBytes: recoveredBytes,
      cleanedItemCount: cleanedItemCount,
      movedEntries: movedEntries,
      failures: failures,
      completedAt: completedAt,
      undone: undone ?? this.undone,
    );
  }
}

/// Summary of undoing a completed cleanup batch.
class CleanupUndoResult {
  /// Creates a [CleanupUndoResult].
  const CleanupUndoResult({
    required this.restoredCount,
    required this.restoredBytes,
    required this.failures,
  });

  /// Number of files successfully restored from Safe Trash.
  final int restoredCount;

  /// Total bytes restored.
  final int restoredBytes;

  /// Any files that could not be restored.
  final List<CleanupFailure> failures;
}
