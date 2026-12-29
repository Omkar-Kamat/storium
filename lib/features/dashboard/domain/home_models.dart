import '../../storage/domain/smart_cleanup_models.dart';
import 'recommendation_models.dart';

/// Connected storage drive summary shown on the Home screen (`HOM-01`).
class HomeDriveOverview {
  /// Creates a [HomeDriveOverview].
  const HomeDriveOverview({
    required this.id,
    required this.label,
    required this.mountPath,
    required this.fileSystemType,
    required this.totalBytes,
    required this.usedBytes,
    required this.freeBytes,
    this.isPrimary = false,
    this.isRemovable = false,
    this.isReadOnly = false,
    this.transport,
  });

  /// Stable identifier for this drive (typically [mountPath]).
  final String id;

  /// Human-readable drive label (e.g., `'System & Home'`, `'Backup USB'`).
  final String label;

  /// Mount point path on disk.
  final String mountPath;

  /// Filesystem type (e.g., `'ext4'`, `'exfat'`).
  final String fileSystemType;

  /// Total drive capacity in bytes.
  final int totalBytes;

  /// Used bytes reported by the filesystem.
  final int usedBytes;

  /// Available free bytes reported by the filesystem.
  final int freeBytes;

  /// Whether this is the primary system/home volume.
  final bool isPrimary;

  /// Whether this drive is removable/external.
  final bool isRemovable;

  /// Whether this drive is currently mounted read-only.
  final bool isReadOnly;

  /// Optional bus transport (e.g., `'usb'`, `'nvme'`).
  final String? transport;

  /// Used fraction in `[0.0, 1.0]`.
  double get usedFraction =>
      totalBytes <= 0 ? 0.0 : (usedBytes / totalBytes).clamp(0.0, 1.0);
}

/// Summary of meaningful storage changes since the user's last visit (`HOM-06`).
class HomeChangeSummary {
  /// Creates a [HomeChangeSummary].
  const HomeChangeSummary({
    required this.headline,
    this.lastVisitAt,
    this.freeSpaceDeltaBytes = 0,
    this.usedSpaceDeltaBytes = 0,
    this.details = const <String>[],
    this.hasMeaningfulChanges = false,
  });

  /// Quiet empty summary when no meaningful change occurred.
  const HomeChangeSummary.none({this.lastVisitAt})
      : headline = '',
        freeSpaceDeltaBytes = 0,
        usedSpaceDeltaBytes = 0,
        details = const <String>[],
        hasMeaningfulChanges = false;

  /// Timestamp of the previous recorded Home visit, if any.
  final DateTime? lastVisitAt;

  /// Change in free space since the last visit (positive = more free space).
  final int freeSpaceDeltaBytes;

  /// Change in used space since the last visit (positive = more used space).
  final int usedSpaceDeltaBytes;

  /// Plain-language summary headline.
  final String headline;

  /// Supporting plain-language bullet points explaining what changed.
  final List<String> details;

  /// Whether the changes are meaningful enough to surface on Home.
  final bool hasMeaningfulChanges;
}

/// Category of step included in a Quick Care plan (`HOM-04`).
enum QuickCareStepKind {
  /// Verified regenerable caches and temporary files via [SmartCleanupService].
  regenerableCleanup,

  /// Exact byte-verified duplicate copies via [SmartCleanupService].
  exactDuplicates,

  /// Unsorted files waiting in Downloads via [DownloadsInboxService].
  reviewDownloads,

  /// Pending system/app updates or restart via [UpdateService].
  reviewUpdates,
}

/// One reviewable step inside a [QuickCarePlan] (`HOM-04`).
class QuickCareStep {
  /// Creates a [QuickCareStep].
  const QuickCareStep({
    required this.id,
    required this.kind,
    required this.title,
    required this.explanation,
    required this.consequence,
    required this.itemCount,
    required this.estimatedBytes,
    required this.canExecuteInQuickCare,
    this.isSelected = true,
    this.cleanupItems = const <SmartCleanupItem>[],
    this.followUpAction,
  });

  /// Stable step identifier.
  final String id;

  /// Step category.
  final QuickCareStepKind kind;

  /// Plain-language step title.
  final String title;

  /// Plain-language explanation of what this step targets.
  final String explanation;

  /// Plain-language consequence (e.g. Recovery semantics vs review navigation).
  final String consequence;

  /// Number of items covered by this step.
  final int itemCount;

  /// Estimated bytes affected (reclaimable for cleanup, download size for updates).
  final int estimatedBytes;

  /// Whether Quick Care can execute this step directly upon confirmation.
  final bool canExecuteInQuickCare;

  /// Whether the user has selected this executable step in the plan.
  final bool isSelected;

  /// Underlying [SmartCleanupItem]s from [SmartCleanupService], if applicable.
  final List<SmartCleanupItem> cleanupItems;

  /// Navigation action for review-only steps.
  final RecommendationAction? followUpAction;

  /// Returns a copy with [isSelected] updated.
  QuickCareStep copyWith({bool? isSelected}) {
    return QuickCareStep(
      id: id,
      kind: kind,
      title: title,
      explanation: explanation,
      consequence: consequence,
      itemCount: itemCount,
      estimatedBytes: estimatedBytes,
      canExecuteInQuickCare: canExecuteInQuickCare,
      isSelected: isSelected ?? this.isSelected,
      cleanupItems: cleanupItems,
      followUpAction: followUpAction,
    );
  }
}

/// Combined, reviewable Quick Care plan built from existing feature engines
/// (`HOM-04`, `HOM-05`).
class QuickCarePlan {
  /// Creates a [QuickCarePlan].
  const QuickCarePlan({
    required this.planId,
    required this.createdAt,
    required this.steps,
    this.deduplicatedCleanupPlan,
    this.estimatedRecoveryBytes = 0,
    this.estimatedImmediateReclaimBytes = 0,
    this.deduplicatedOverlapCount = 0,
    this.warnings = const <String>[],
  });

  /// Unique identifier for this plan.
  final String planId;

  /// UTC creation timestamp.
  final DateTime createdAt;

  /// Ordered steps in this plan.
  final List<QuickCareStep> steps;

  /// Deduplicated [SmartCleanupPlan] built by [SmartCleanupService].
  final SmartCleanupPlan? deduplicatedCleanupPlan;

  /// Honest deduplicated bytes that will move to Recovery (still on disk until
  /// Recovery is emptied).
  final int estimatedRecoveryBytes;

  /// Honest bytes from native package cleanup that free space immediately.
  final int estimatedImmediateReclaimBytes;

  /// Number of overlapping items collapsed during deduplication.
  final int deduplicatedOverlapCount;

  /// Honest warnings or limitations (e.g., similar photos excluded).
  final List<String> warnings;

  /// Whether at least one selected step can be executed directly in Quick Care.
  bool get hasExecutableSteps =>
      steps.any((step) => step.canExecuteInQuickCare && step.isSelected);

  /// Whether at least one step is review-only (Downloads or Updates).
  bool get hasReviewOnlySteps =>
      steps.any((step) => !step.canExecuteInQuickCare);

  /// Whether there are any steps in this plan.
  bool get isEmpty => steps.isEmpty;
}

/// Honest outcome of executing an approved [QuickCarePlan] (`HOM-04`, `CLN-09`).
class QuickCareExecutionResult {
  /// Creates a [QuickCareExecutionResult].
  const QuickCareExecutionResult({
    required this.movedCount,
    required this.packageCleanupsCompleted,
    required this.heldInRecoveryBytes,
    required this.actuallyReclaimedBytes,
    required this.reconciliationNote,
    this.failedPaths = const <String>[],
    this.adminAuthCancelled = false,
    this.errorMessage,
  });

  /// Number of files/folders moved to Recovery.
  final int movedCount;

  /// Number of native package cleanup tasks completed.
  final int packageCleanupsCompleted;

  /// Bytes moved to Recovery (still occupying disk space until purged).
  final int heldInRecoveryBytes;

  /// Actual bytes freed on disk.
  final int actuallyReclaimedBytes;

  /// Plain-language accounting explanation.
  final String reconciliationNote;

  /// Paths that failed during execution.
  final List<String> failedPaths;

  /// Whether administrator authorisation was cancelled.
  final bool adminAuthCancelled;

  /// Optional error message if execution failed.
  final String? errorMessage;
}
