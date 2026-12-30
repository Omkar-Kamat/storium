import '../../../core/services/learned_filing_preferences_models.dart';
import 'file_inbox_models.dart';

/// Action planned for an item in an [InboxBatchPlan].
enum InboxPlanAction {
  /// Move the item (and any paired sidecars) into [destinationDir].
  move('Move'),

  /// Keep the item in place and mark it reviewed.
  keep('Keep here'),

  /// Move the item (and any paired sidecars) to Recovery.
  trash('Move to Recovery'),

  /// Leave the item untouched in the inbox.
  skip('Skip');

  const InboxPlanAction(this.label);

  /// Plain-language action label.
  final String label;
}

/// Source/confidence of a suggested destination (`INB-03`).
enum InboxSuggestionConfidence {
  /// Matched a remembered user preference or strong local decision history.
  learned('Learned'),

  /// Matched one of the user's configured Folder Targets.
  targetMatch('Folder target'),

  /// Derived locally from file type, metadata, or date heuristics.
  heuristic('Suggested'),

  /// Explicitly chosen or edited by the user.
  manual('Manual');

  const InboxSuggestionConfidence(this.label);

  /// Display label for the confidence badge.
  final String label;
}

/// Strategy for resolving destination/name conflicts before execution (`INB-09`).
enum InboxConflictResolution {
  /// Keep both files by appending a numeric suffix such as `photo (1).jpg`.
  rename('Keep both (rename)'),

  /// Skip moving the conflicting file.
  skip('Skip conflicting'),

  /// Block execution until the user changes destination or resolves manually.
  fail('Require manual resolution');

  const InboxConflictResolution(this.label);

  /// Display label for the conflict resolution option.
  final String label;
}

/// Kind of conflict detected during batch plan validation (`INB-09`).
enum InboxConflictKind {
  /// A file already exists at the destination path on disk.
  existingOnDisk,

  /// Two items in the same batch plan resolve to the same destination path.
  intraBatchCollision,

  /// The destination path is identical to the source path.
  sameAsSource,

  /// The destination folder is protected or read-only.
  protectedDestination,
}

/// Conflict detected for a specific file in an [InboxBatchPlanItem] (`INB-09`).
class InboxPlanConflict {
  /// Creates an [InboxPlanConflict].
  const InboxPlanConflict({
    required this.sourcePath,
    required this.intendedDestinationPath,
    required this.kind,
    required this.description,
    this.resolvedDestinationPath,
    this.isResolved = false,
  });

  /// Source file path.
  final String sourcePath;

  /// Original target path before conflict resolution.
  final String intendedDestinationPath;

  /// Resolved path after applying [InboxConflictResolution], if resolved.
  final String? resolvedDestinationPath;

  /// Kind of conflict.
  final InboxConflictKind kind;

  /// Plain-language explanation of the conflict.
  final String description;

  /// Whether this conflict has been resolved and is safe to execute.
  final bool isResolved;
}

/// Single reviewable entry in an [InboxBatchPlan] (`INB-04`, `INB-10`).
class InboxBatchPlanItem {
  /// Creates an [InboxBatchPlanItem].
  const InboxBatchPlanItem({
    required this.id,
    required this.primaryItem,
    required this.action,
    required this.reason,
    required this.confidence,
    this.associatedItems = const <FileInboxItem>[],
    this.suggestedDestinationDir,
    this.destinationDir,
    this.foldersToCreate = const <String>[],
    this.conflicts = const <InboxPlanConflict>[],
    this.conflictResolution = InboxConflictResolution.rename,
    this.resolvedDestinationPaths = const <String, String>{},
    this.isRejected = false,
  });

  /// Unique identifier for this plan item.
  final String id;

  /// Primary inbox item.
  final FileInboxItem primaryItem;

  /// Associated sidecar/paired files that move/act together (`INB-08`).
  final List<FileInboxItem> associatedItems;

  /// Planned action.
  final InboxPlanAction action;

  /// Initially suggested destination directory, if any.
  final String? suggestedDestinationDir;

  /// Current destination directory (editable by the user).
  final String? destinationDir;

  /// Plain-language explanation of why this suggestion was made.
  final String reason;

  /// Confidence/source of this suggestion.
  final InboxSuggestionConfidence confidence;

  /// Directory paths that do not yet exist and will be created (`INB-05`).
  final List<String> foldersToCreate;

  /// Conflicts detected for this item and its associated files (`INB-09`).
  final List<InboxPlanConflict> conflicts;

  /// Active conflict resolution strategy.
  final InboxConflictResolution conflictResolution;

  /// Final resolved destination path keyed by each file's `sourcePath`.
  final Map<String, String> resolvedDestinationPaths;

  /// Whether the user rejected/excluded this suggestion (`INB-10`).
  final bool isRejected;

  /// All files represented by this plan item (primary + sidecars).
  List<FileInboxItem> get allFiles =>
      <FileInboxItem>[primaryItem, ...associatedItems];

  /// Whether this item will perform a filesystem or review action.
  bool get isActive => !isRejected && action != InboxPlanAction.skip;

  /// Whether any unresolved conflict blocks execution for this item.
  bool get hasUnresolvedConflicts =>
      isActive && conflicts.any((c) => !c.isResolved);

  /// Returns a copy with updated fields.
  InboxBatchPlanItem copyWith({
    String? id,
    FileInboxItem? primaryItem,
    List<FileInboxItem>? associatedItems,
    InboxPlanAction? action,
    String? suggestedDestinationDir,
    String? destinationDir,
    String? reason,
    InboxSuggestionConfidence? confidence,
    List<String>? foldersToCreate,
    List<InboxPlanConflict>? conflicts,
    InboxConflictResolution? conflictResolution,
    Map<String, String>? resolvedDestinationPaths,
    bool? isRejected,
  }) {
    return InboxBatchPlanItem(
      id: id ?? this.id,
      primaryItem: primaryItem ?? this.primaryItem,
      associatedItems: associatedItems ?? this.associatedItems,
      action: action ?? this.action,
      suggestedDestinationDir:
          suggestedDestinationDir ?? this.suggestedDestinationDir,
      destinationDir: destinationDir ?? this.destinationDir,
      reason: reason ?? this.reason,
      confidence: confidence ?? this.confidence,
      foldersToCreate: foldersToCreate ?? this.foldersToCreate,
      conflicts: conflicts ?? this.conflicts,
      conflictResolution: conflictResolution ?? this.conflictResolution,
      resolvedDestinationPaths:
          resolvedDestinationPaths ?? this.resolvedDestinationPaths,
      isRejected: isRejected ?? this.isRejected,
    );
  }
}

/// Reviewable batch organisation plan (`INB-04`, `INB-05`, `INB-09`, `INB-10`).
class InboxBatchPlan {
  /// Creates an [InboxBatchPlan].
  const InboxBatchPlan({
    required this.planId,
    required this.createdAt,
    required this.items,
  });

  /// Unique plan identifier.
  final String planId;

  /// Timestamp when the plan was generated (UTC).
  final DateTime createdAt;

  /// Individual reviewable plan items.
  final List<InboxBatchPlanItem> items;

  /// Active (non-rejected, non-skip) items.
  List<InboxBatchPlanItem> get activeItems =>
      items.where((item) => item.isActive).toList(growable: false);

  /// Distinct folders that must be created before/during execution (`INB-05`).
  List<String> get foldersToCreate {
    final seen = <String>{};
    final ordered = <String>[];
    for (final item in activeItems) {
      if (item.action != InboxPlanAction.move) {
        continue;
      }
      for (final folder in item.foldersToCreate) {
        if (seen.add(folder)) {
          ordered.add(folder);
        }
      }
    }
    return ordered;
  }

  /// Number of active move items.
  int get totalMoveCount =>
      activeItems.where((i) => i.action == InboxPlanAction.move).length;

  /// Total individual files affected (including associated sidecars).
  int get totalFileCount => activeItems.fold<int>(
    0,
    (sum, item) => sum + item.allFiles.length,
  );

  /// Total logical bytes across all active items (including sidecars).
  int get totalBytes => activeItems.fold<int>(
    0,
    (sum, item) =>
        sum + item.allFiles.fold<int>(0, (s, f) => s + f.sizeBytes),
  );

  /// Number of unresolved conflicts across active items.
  int get unresolvedConflictCount => activeItems.fold<int>(
    0,
    (sum, item) =>
        sum + item.conflicts.where((conflict) => !conflict.isResolved).length,
  );

  /// Whether the plan has at least one active item and zero unresolved conflicts.
  bool get isReadyToExecute =>
      activeItems.isNotEmpty && unresolvedConflictCount == 0;

  /// Returns a copy with updated [items].
  InboxBatchPlan copyWith({
    String? planId,
    DateTime? createdAt,
    List<InboxBatchPlanItem>? items,
  }) {
    return InboxBatchPlan(
      planId: planId ?? this.planId,
      createdAt: createdAt ?? this.createdAt,
      items: items ?? this.items,
    );
  }
}

/// Result of executing an approved [InboxBatchPlan] via the shared operation
/// pipeline (`INB-11`).
class InboxBatchExecutionResult {
  /// Creates an [InboxBatchExecutionResult].
  const InboxBatchExecutionResult({
    this.operationId,
    this.movedCount = 0,
    this.keptCount = 0,
    this.trashedCount = 0,
    this.skippedCount = 0,
    this.createdFolders = const <String>[],
    this.failedItems = const <String>[],
    this.preferenceOffers = const <FilingPreferenceOffer>[],
    this.supportsBatchUndo = false,
  });

  /// Operation pipeline ID for batch undo (`INB-11`).
  final String? operationId;

  /// Number of individual files moved.
  final int movedCount;

  /// Number of items kept in place.
  final int keptCount;

  /// Number of individual files moved to Recovery.
  final int trashedCount;

  /// Number of items skipped or rejected.
  final int skippedCount;

  /// Folders created during execution.
  final List<String> createdFolders;

  /// Plain-language descriptions of any failed items.
  final List<String> failedItems;

  /// New local filing pattern offers detected after execution.
  final List<FilingPreferenceOffer> preferenceOffers;

  /// Whether [operationId] can be undone as a batch.
  final bool supportsBatchUndo;
}
