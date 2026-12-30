import '../../cleanup/domain/duplicate_models.dart';
import '../../updates/domain/update_models.dart';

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

  /// Old installers, incomplete downloads, and unnecessary temp files.
  installersAndTemp('Installers & temp'),

  /// Native package manager artifacts (APT, Snap, Flatpak, system logs/crashes).
  packageArtifacts('Package artifacts'),

  /// Potentially abandoned application data for manual review.
  abandonedAppData('Abandoned app data'),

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

/// Detailed classification of a Smart Cleanup item (`CLN-01` to `CLN-06`).
enum SmartCleanupItemKind {
  /// Verified disposable application cache.
  disposableCache,

  /// Verified developer build output.
  buildOutput,

  /// Important application state (protected).
  applicationState,

  /// Old installer package or disk image.
  oldInstaller,

  /// Incomplete download file.
  incompleteDownload,

  /// Unnecessary temporary or backup file.
  temporaryFile,

  /// Native package manager artifact (APT, Snap, Flatpak, logs, crash).
  packageArtifact,

  /// Potentially abandoned app data needing manual review.
  abandonedAppData,

  /// Exact duplicate or similar photo.
  duplicate,

  /// Large file.
  largeFile,

  /// Older file or download.
  oldFile,

  /// Protected because an app, dev process, or file lock is active (`CLN-06`).
  activeProtected,

  /// Protected user folder, system path, or source code.
  protectedLocation,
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
    this.itemKind = SmartCleanupItemKind.oldFile,
    this.appName,
    this.consequence,
    this.regenerationRequirement,
    this.requiresAdmin = false,
    this.isIrreversible = false,
    this.isProtectedByActiveProcess = false,
    this.packageCleanupOption,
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

  /// Detailed classification kind (`CLN-01` to `CLN-06`).
  final SmartCleanupItemKind itemKind;

  /// Recognised application name, if applicable (`CLN-01`).
  final String? appName;

  /// Plain-language consequence of removing this item (`CLN-07`).
  final String? consequence;

  /// Plain-language explanation of what must be regenerated (`CLN-07`).
  final String? regenerationRequirement;

  /// Whether executing this item requires administrator authorisation (`CLN-10`).
  final bool requiresAdmin;

  /// Whether removal bypasses file Recovery (e.g. native package cleanup).
  final bool isIrreversible;

  /// Whether this item is protected due to a running app/dev process (`CLN-06`).
  final bool isProtectedByActiveProcess;

  /// Backing native package cleanup option for [SmartCleanupItemKind.packageArtifact].
  final PostUpdateCleanupOption? packageCleanupOption;

  /// Whether this item can be selected and included in a cleanup plan.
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

/// A deduplicated entry inside a [SmartCleanupPlan] (`CLN-07`, `CLN-08`).
class SmartCleanupPlanEntry {
  /// Creates a [SmartCleanupPlanEntry].
  const SmartCleanupPlanEntry({
    required this.item,
    required this.potentialSavingsBytes,
    required this.consequence,
    required this.regenerationRequirement,
    required this.isPackageArtifact,
  });

  /// Underlying cleanup item.
  final SmartCleanupItem item;

  /// Honest deduplicated potential saving in bytes.
  final int potentialSavingsBytes;

  /// Plain-language consequence of executing this entry.
  final String consequence;

  /// What must be regenerated or why it cannot be regenerated.
  final String regenerationRequirement;

  /// Whether this entry runs via native package manager cleanup (`CLN-04`)
  /// rather than moving files to Recovery.
  final bool isPackageArtifact;
}

/// One deduplicated Smart Cleanup plan requiring explicit user approval
/// (`CLN-07`, `CLN-08`).
class SmartCleanupPlan {
  /// Creates a [SmartCleanupPlan].
  const SmartCleanupPlan({
    required this.planId,
    required this.createdAt,
    required this.entries,
    required this.potentialSavingsBytes,
    required this.recoverableBytes,
    required this.immediateReclaimCandidateBytes,
    required this.requiresAdminAuth,
    required this.hasIrreversibleItems,
    this.deduplicatedOverlapCount = 0,
    this.skippedProtectedPaths = const <String>[],
    this.warnings = const <String>[],
  });

  /// Unique plan identifier.
  final String planId;

  /// UTC timestamp when the plan was constructed.
  final DateTime createdAt;

  /// Deduplicated, non-overlapping entries to clean.
  final List<SmartCleanupPlanEntry> entries;

  /// Total estimated potential savings across all deduplicated entries.
  final int potentialSavingsBytes;

  /// Bytes that will move to Recovery (still on disk until Recovery is emptied).
  final int recoverableBytes;

  /// Bytes from native package artifacts that free disk space immediately.
  final int immediateReclaimCandidateBytes;

  /// Whether executing this plan requires administrator authorisation (`CLN-10`).
  final bool requiresAdminAuth;

  /// Whether any entry bypasses file Recovery (e.g. native package cleanup).
  final bool hasIrreversibleItems;

  /// Number of overlapping/duplicate selections collapsed during deduplication.
  final int deduplicatedOverlapCount;

  /// Protected paths that were excluded from the plan.
  final List<String> skippedProtectedPaths;

  /// Plain-language warnings surfaced before approval.
  final List<String> warnings;

  /// Whether there is at least one actionable entry.
  bool get isEmpty => entries.isEmpty;

  /// Recoverable file/folder entries routed through Recovery.
  List<SmartCleanupPlanEntry> get recoverableEntries => entries
      .where((entry) => !entry.isPackageArtifact)
      .toList(growable: false);

  /// Native package manager artifact entries (`CLN-04`).
  List<SmartCleanupPlanEntry> get packageArtifactEntries => entries
      .where((entry) => entry.isPackageArtifact)
      .toList(growable: false);
}

/// Result of executing an approved [SmartCleanupPlan], measuring actual
/// reclaimed disk space separately from Recovery (`CLN-09`, `CLN-10`).
class SmartCleanupExecutionResult {
  /// Creates a [SmartCleanupExecutionResult].
  const SmartCleanupExecutionResult({
    required this.planId,
    required this.movedCount,
    required this.packageCleanupsCompleted,
    required this.potentialSavingsBytes,
    required this.heldInRecoveryBytes,
    required this.actuallyReclaimedBytes,
    required this.reconciliationNote,
    this.measuredFreeSpaceBeforeBytes,
    this.measuredFreeSpaceAfterBytes,
    this.movedPaths = const <String>[],
    this.trashEntryIds = const <int>[],
    this.failedPaths = const <String>[],
    this.operationId,
    this.adminAuthCancelled = false,
    this.errorMessage,
  });

  /// Executed plan identifier.
  final String planId;

  /// Number of files/folders moved to Recovery.
  final int movedCount;

  /// Number of native package cleanup tasks completed.
  final int packageCleanupsCompleted;

  /// Total potential savings of the approved plan.
  final int potentialSavingsBytes;

  /// Bytes moved to Recovery (still occupying disk space until emptied).
  final int heldInRecoveryBytes;

  /// Actual disk space freed by execution (strictly separate from Recovery).
  final int actuallyReclaimedBytes;

  /// Plain-language summary explaining Recovery vs actual freed space.
  final String reconciliationNote;

  /// Measured free space on target volume before execution, if available.
  final int? measuredFreeSpaceBeforeBytes;

  /// Measured free space on target volume after execution, if available.
  final int? measuredFreeSpaceAfterBytes;

  /// Original paths moved to Recovery.
  final List<String> movedPaths;

  /// Created Recovery (`trash_index`) entry IDs for Undo.
  final List<int> trashEntryIds;

  /// Paths or package tasks that failed.
  final List<String> failedPaths;

  /// Shared operation pipeline ID if executed via `OperationPipeline`.
  final String? operationId;

  /// Whether execution stopped because administrator authentication was cancelled.
  final bool adminAuthCancelled;

  /// Error message if any failure occurred.
  final String? errorMessage;

  /// Total completed items (Recovery moves + package cleanups).
  int get totalCompletedCount => movedCount + packageCleanupsCompleted;
}
