import '../safety/safety_models.dart';

/// Kind of operation executed through the shared V3 operation pipeline.
enum PipelineOperationKind {
  /// Move files or directories to a new destination folder.
  move('move', 'Move files'),

  /// Rename files or directories in place.
  rename('rename', 'Rename files'),

  /// Move files or directories into recoverable Recovery/holding storage.
  trash('trash', 'Move to Recovery'),

  /// Restore files or directories from Recovery back to disk.
  restore('restore', 'Restore from Recovery'),

  /// Permanently purge items from Recovery (irreversible).
  purge('purge', 'Clear permanently'),

  /// System or package maintenance action (irreversible via file undo).
  packageMaintenance('package_maintenance', 'System maintenance');

  const PipelineOperationKind(this.storageValue, this.label);

  /// Persisted string identifier in `operation_journals`.
  final String storageValue;

  /// Plain-language label shown in Activity and previews.
  final String label;

  /// Whether this operation kind supports batch undo (`SAF-08`).
  bool get supportsBatchUndo => switch (this) {
    PipelineOperationKind.move ||
    PipelineOperationKind.rename ||
    PipelineOperationKind.trash => true,
    PipelineOperationKind.restore ||
    PipelineOperationKind.purge ||
    PipelineOperationKind.packageMaintenance => false,
  };

  /// Whether this operation kind supports cooperative pause at safe step
  /// boundaries (`OPS-02`).
  bool get supportsPause => switch (this) {
    PipelineOperationKind.move ||
    PipelineOperationKind.rename ||
    PipelineOperationKind.trash ||
    PipelineOperationKind.restore => true,
    PipelineOperationKind.purge ||
    PipelineOperationKind.packageMaintenance => false,
  };

  /// Whether this operation kind is destructive or removes items from their
  /// current location.
  bool get isDestructive =>
      this == PipelineOperationKind.trash ||
      this == PipelineOperationKind.purge;

  /// Parses [storageValue] into a [PipelineOperationKind].
  static PipelineOperationKind fromStorage(String value) {
    return PipelineOperationKind.values.firstWhere(
      (kind) => kind.storageValue == value,
      orElse: () => PipelineOperationKind.move,
    );
  }
}

/// Lifecycle state of a journaled operation in `operation_journals`.
enum OperationJournalStatus {
  /// Plan persisted, checks/preview not yet started or awaiting approval.
  planned('planned'),

  /// Revalidating identities and safety checks immediately before execution.
  validating('validating'),

  /// Actively executing steps and writing to disk.
  running('running'),

  /// All steps completed and index updated.
  completed('completed'),

  /// Some steps succeeded and some failed or were skipped.
  partiallyCompleted('partially_completed'),

  /// Detected as `running` or `validating` after an unexpected restart (`OPS-08`).
  interrupted('interrupted'),

  /// All committed steps were reversed via batch undo (`SAF-08`).
  rolledBack('rolled_back'),

  /// Cancelled cleanly at a safe boundary.
  cancelled('cancelled'),

  /// Failed before completing any steps or aborted due to fatal error.
  failed('failed');

  const OperationJournalStatus(this.storageValue);

  /// Persisted string identifier.
  final String storageValue;

  /// Whether this operation was left unfinished by a crash or restart.
  bool get isInterruptedCandidate =>
      this == OperationJournalStatus.running ||
      this == OperationJournalStatus.validating;

  /// Whether this operation still needs user attention or recovery at startup.
  bool get isUnfinished =>
      this == OperationJournalStatus.running ||
      this == OperationJournalStatus.validating ||
      this == OperationJournalStatus.interrupted;

  /// Parses [storageValue] into an [OperationJournalStatus].
  static OperationJournalStatus fromStorage(String value) {
    return OperationJournalStatus.values.firstWhere(
      (status) => status.storageValue == value,
      orElse: () => OperationJournalStatus.interrupted,
    );
  }
}

/// Durable execution state of a single step in `operation_journal_steps`.
enum OperationStepStatus {
  /// Planned, not yet revalidated or executed.
  pending('pending'),

  /// Identity and destination conflict revalidation passed.
  revalidated('revalidated'),

  /// Cross-device copy is writing to `.staging.*` on the destination volume.
  staging('staging'),

  /// Cross-device copy completed, flushed, and verified (size + SHA-256),
  /// before removing source (`SAF-06`).
  copiedVerified('copied_verified'),

  /// Step completed on disk, `action_log` recorded, and index updated.
  committed('committed'),

  /// Step was reversed by batch undo (`SAF-08`).
  undone('undone'),

  /// Step was skipped cleanly (e.g., source vanished before execution or
  /// non-silent conflict skipped).
  skipped('skipped'),

  /// Step failed with a recorded error.
  failed('failed');

  const OperationStepStatus(this.storageValue);

  /// Persisted string identifier.
  final String storageValue;

  /// Parses [storageValue] into an [OperationStepStatus].
  static OperationStepStatus fromStorage(String value) {
    return OperationStepStatus.values.firstWhere(
      (status) => status.storageValue == value,
      orElse: () => OperationStepStatus.pending,
    );
  }
}

/// Reason a pipeline check or execution step failed.
enum OperationFailureCode {
  /// Blocked by `SafetyPolicy` (read-only mode, protected location, approval).
  safetyBlocked,

  /// Source file or directory no longer exists.
  sourceMissing,

  /// Source identity changed between planning and execution (`SAF-02`).
  identityMismatch,

  /// Destination already exists; silent overwrite is forbidden.
  destinationConflict,

  /// Insufficient free disk space (`ENOSPC`).
  diskFull,

  /// Operating system denied permission (`EACCES` / `EPERM`).
  permissionDenied,

  /// Storage volume or mount disconnected mid-operation (`SAF-10`, `ENODEV`/`EIO`).
  volumeDisconnected,

  /// Cross-drive copy verification failed (size or SHA-256 mismatch, `SAF-06`).
  verificationFailed,

  /// Operation cancelled at a safe boundary.
  cancelled,

  /// Operation does not support rollback/undo (`SAF-08`).
  undoUnsupported,

  /// Unexpected I/O or internal error.
  other,
}

/// Single planned step inside an [OperationPlan].
class OperationStepPlan {
  /// Creates an [OperationStepPlan].
  const OperationStepPlan({
    required this.stepIndex,
    required this.kind,
    required this.sourcePath,
    this.destinationPath,
    this.allowedDestinationRoot,
    this.expectedIdentity,
    this.sizeBytes = 0,
    this.isCrossDevice = false,
    this.isReversible = true,
    this.trashIndexId,
    this.retentionDays,
    this.actionType,
    this.extraUndoData,
  });

  /// Zero-based index within the parent [OperationPlan].
  final int stepIndex;

  /// Operation kind for this step.
  final PipelineOperationKind kind;

  /// Source file or directory path.
  final String sourcePath;

  /// Target destination path (or holding path for `trash` once allocated).
  final String? destinationPath;

  /// Optional root directory that [destinationPath] must remain inside.
  final String? allowedDestinationRoot;

  /// Point-in-time `lstat` identity captured when planning (`SAF-02`).
  final FileIdentitySnapshot? expectedIdentity;

  /// Logical byte size of the target at planning time.
  final int sizeBytes;

  /// Whether source and destination reside on different filesystems/devices.
  final bool isCrossDevice;

  /// Whether this individual step can be undone.
  final bool isReversible;

  /// Optional `trash_index.id` when restoring or purging from Recovery.
  final int? trashIndexId;

  /// Optional retention override in days for `trash` steps.
  final int? retentionDays;

  /// Optional caller-supplied `action_log.action_type` override.
  final String? actionType;

  /// Optional extra metadata merged into `action_log.undo_data`.
  final Map<String, Object?>? extraUndoData;

  /// Returns a copy with updated fields.
  OperationStepPlan copyWith({
    String? destinationPath,
    FileIdentitySnapshot? expectedIdentity,
    int? sizeBytes,
    bool? isCrossDevice,
    bool? isReversible,
  }) {
    return OperationStepPlan(
      stepIndex: stepIndex,
      kind: kind,
      sourcePath: sourcePath,
      destinationPath: destinationPath ?? this.destinationPath,
      allowedDestinationRoot: allowedDestinationRoot,
      expectedIdentity: expectedIdentity ?? this.expectedIdentity,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      isCrossDevice: isCrossDevice ?? this.isCrossDevice,
      isReversible: isReversible ?? this.isReversible,
      trashIndexId: trashIndexId,
      retentionDays: retentionDays,
      actionType: actionType,
      extraUndoData: extraUndoData,
    );
  }
}

/// Immutable, versioned plan produced by stage 1 of [OperationPipeline].
class OperationPlan {
  /// Creates an [OperationPlan].
  const OperationPlan({
    required this.operationId,
    required this.kind,
    required this.entryPoint,
    required this.steps,
    required this.createdAtUtc,
    this.planVersion = currentPlanVersion,
    this.supportsUndo = true,
    this.undoLimitationReason,
    this.requiresExplicitApproval = false,
    this.requiresAdminAuth = false,
    this.conflictStrategy = OperationConflictStrategy.fail,
  });

  /// Current schema version of [OperationPlan].
  static const int currentPlanVersion = 1;

  /// Unique identifier for this planned operation.
  final String operationId;

  /// Version of the plan contract.
  final int planVersion;

  /// High-level kind of operation.
  final PipelineOperationKind kind;

  /// Entry point requesting the operation (`SAF-15`).
  final SafetyEntryPoint entryPoint;

  /// Ordered list of planned steps.
  final List<OperationStepPlan> steps;

  /// UTC timestamp when the plan was created.
  final DateTime createdAtUtc;

  /// Whether batch undo is supported for this plan (`SAF-08`).
  final bool supportsUndo;

  /// Plain-language explanation when [supportsUndo] is `false`.
  final String? undoLimitationReason;

  /// Whether explicit user approval is required before execution (`SAF-04`).
  final bool requiresExplicitApproval;

  /// Whether scoped administrator authorisation is required.
  final bool requiresAdminAuth;

  /// How destination file conflicts are handled (never silent overwrite).
  final OperationConflictStrategy conflictStrategy;
}

/// Conflict policy when a destination or restoration path already exists.
enum OperationConflictStrategy {
  /// Fail the conflicting step rather than overwriting or renaming.
  fail,

  /// Skip the conflicting step cleanly and report it.
  skip,
}

/// Input item for preparing an [OperationPlan].
class OperationRequestItem {
  /// Creates an [OperationRequestItem].
  const OperationRequestItem({
    required this.sourcePath,
    this.destinationPath,
    this.allowedDestinationRoot,
    this.trashIndexId,
    this.retentionDays,
    this.actionType,
    this.extraUndoData,
  });

  /// Source file or directory path.
  final String sourcePath;

  /// Destination file or directory path (required for move, rename, restore).
  final String? destinationPath;

  /// Optional destination containment boundary.
  final String? allowedDestinationRoot;

  /// Optional `trash_index.id` for restore/purge.
  final int? trashIndexId;

  /// Optional retention days override for `trash`.
  final int? retentionDays;

  /// Optional caller-supplied `action_log.action_type` override.
  final String? actionType;

  /// Optional extra metadata merged into `action_log.undo_data`.
  final Map<String, Object?>? extraUndoData;
}

/// High-level request submitted to [OperationPipeline.preparePlan].
class OperationRequest {
  /// Creates an [OperationRequest].
  const OperationRequest({
    required this.kind,
    required this.entryPoint,
    required this.items,
    this.operationId,
    this.conflictStrategy = OperationConflictStrategy.fail,
    this.requiresAdminAuth = false,
  });

  /// Kind of operation to plan.
  final PipelineOperationKind kind;

  /// Entry point requesting the operation.
  final SafetyEntryPoint entryPoint;

  /// Items included in the batch.
  final List<OperationRequestItem> items;

  /// Optional caller-supplied operation ID.
  final String? operationId;

  /// Strategy when destination already exists (never silent overwrite).
  final OperationConflictStrategy conflictStrategy;

  /// Whether scoped administrator authorisation is required.
  final bool requiresAdminAuth;
}

/// Per-step diagnostic produced during stage 2 (`runChecks`).
class OperationStepCheckIssue {
  /// Creates an [OperationStepCheckIssue].
  const OperationStepCheckIssue({
    required this.stepIndex,
    required this.sourcePath,
    required this.code,
    required this.message,
    this.destinationPath,
    this.isWarningOnly = false,
  });

  /// Step index that triggered this issue.
  final int stepIndex;

  /// Source path checked.
  final String sourcePath;

  /// Destination path checked, if any.
  final String? destinationPath;

  /// Structured failure code.
  final OperationFailureCode code;

  /// Plain-language explanation.
  final String message;

  /// `true` for non-blocking warnings (such as sync-folder notice).
  final bool isWarningOnly;
}

/// Result of stage 2 (`runChecks`) across all steps in an [OperationPlan].
class OperationCheckReport {
  /// Creates an [OperationCheckReport].
  const OperationCheckReport({
    required this.operationId,
    required this.passed,
    required this.blockingIssues,
    required this.warnings,
    required this.totalRequiredBytes,
    this.availableDestinationBytes,
  });

  /// Operation identifier.
  final String operationId;

  /// `true` when there are zero [blockingIssues].
  final bool passed;

  /// Issues that prevent execution unless resolved.
  final List<OperationStepCheckIssue> blockingIssues;

  /// Non-blocking warnings (e.g. sync folder notice).
  final List<OperationStepCheckIssue> warnings;

  /// Total bytes required for cross-device copies or staging.
  final int totalRequiredBytes;

  /// Minimum available free bytes observed on target volumes, if known.
  final int? availableDestinationBytes;
}

/// Stage 3 preview separating potential, held-in-Recovery, and reclaimed space
/// (`SAF-13`), plus reversibility and consequences.
class OperationPreview {
  /// Creates an [OperationPreview].
  const OperationPreview({
    required this.operationId,
    required this.kind,
    required this.itemCount,
    required this.totalBytes,
    required this.potentialSavingsBytes,
    required this.heldInRecoveryBytes,
    required this.actuallyReclaimedBytes,
    required this.supportsUndo,
    required this.requiresExplicitApproval,
    required this.requiresAdminAuth,
    required this.crossDeviceStepCount,
    required this.warnings,
    this.undoLimitationReason,
  });

  /// Operation identifier.
  final String operationId;

  /// Kind of operation.
  final PipelineOperationKind kind;

  /// Number of items in the plan.
  final int itemCount;

  /// Total logical bytes across all planned items.
  final int totalBytes;

  /// Estimated space that could be freed once permanently cleared (`SAF-13`).
  final int potentialSavingsBytes;

  /// Bytes that will sit in Recovery (not yet freeing disk space, `SAF-13`).
  final int heldInRecoveryBytes;

  /// Bytes that will be immediately and permanently reclaimed (`SAF-13`).
  final int actuallyReclaimedBytes;

  /// Whether batch undo is supported for this operation (`SAF-08`).
  final bool supportsUndo;

  /// Explanation if [supportsUndo] is `false`.
  final String? undoLimitationReason;

  /// Whether explicit user approval is required before execution (`SAF-04`).
  final bool requiresExplicitApproval;

  /// Whether scoped administrator authorisation is required.
  final bool requiresAdminAuth;

  /// Number of steps requiring cross-filesystem copy + verification (`SAF-06`).
  final int crossDeviceStepCount;

  /// Plain-language warnings surfaced before approval.
  final List<String> warnings;
}

/// Stage 4 explicit approval and optional scoped admin token.
class OperationApproval {
  /// Creates an [OperationApproval].
  const OperationApproval({
    required this.userApproved,
    this.adminAuthorized = false,
    this.acknowledgeSyncFolders = false,
    this.approvedAtUtc,
    this.summary,
  });

  /// Whether the user explicitly confirmed this operation.
  final bool userApproved;

  /// Whether scoped administrator authorisation was granted for this batch.
  final bool adminAuthorized;

  /// Whether the user acknowledged sync-folder warnings.
  final bool acknowledgeSyncFolders;

  /// UTC timestamp of approval.
  final DateTime? approvedAtUtc;

  /// Optional human-readable approval note stored in the journal.
  final String? summary;
}

/// Outcome of executing a single step in stage 7-10.
class OperationStepOutcome {
  /// Creates an [OperationStepOutcome].
  const OperationStepOutcome({
    required this.stepIndex,
    required this.sourcePath,
    required this.status,
    this.destinationPath,
    this.bytesProcessed = 0,
    this.actionLogId,
    this.trashIndexId,
    this.verifiedSha256,
    this.failureCode,
    this.errorMessage,
  });

  /// Zero-based step index.
  final int stepIndex;

  /// Source path.
  final String sourcePath;

  /// Final destination path if committed.
  final String? destinationPath;

  /// Final step status.
  final OperationStepStatus status;

  /// Bytes moved, copied, or reclaimed.
  final int bytesProcessed;

  /// Recorded `action_log.id` if logged.
  final int? actionLogId;

  /// Recorded `trash_index.id` if moved to Recovery.
  final int? trashIndexId;

  /// Verified SHA-256 digest for cross-drive copies (`SAF-06`).
  final String? verifiedSha256;

  /// Failure code if [status] is [OperationStepStatus.failed] or `skipped`.
  final OperationFailureCode? failureCode;

  /// Plain-language error message if any.
  final String? errorMessage;
}

/// Final outcome of executing an [OperationPlan] through all 10 stages.
class OperationExecutionResult {
  /// Creates an [OperationExecutionResult].
  const OperationExecutionResult({
    required this.operationId,
    required this.kind,
    required this.status,
    required this.stepOutcomes,
    required this.completedCount,
    required this.failedCount,
    required this.skippedCount,
    required this.supportsUndo,
    required this.potentialSavingsBytes,
    required this.heldInRecoveryBytes,
    required this.actuallyReclaimedBytes,
    required this.indexUpdated,
    this.undoLimitationReason,
    this.errorMessage,
  });

  /// Operation identifier.
  final String operationId;

  /// Operation kind.
  final PipelineOperationKind kind;

  /// Overall journal status after execution.
  final OperationJournalStatus status;

  /// Per-step outcomes in plan order.
  final List<OperationStepOutcome> stepOutcomes;

  /// Number of committed steps.
  final int completedCount;

  /// Number of failed steps.
  final int failedCount;

  /// Number of skipped steps.
  final int skippedCount;

  /// Whether batch undo is available (`SAF-08`).
  final bool supportsUndo;

  /// Explanation if [supportsUndo] is `false`.
  final String? undoLimitationReason;

  /// Potential savings (bytes) tracked separately (`SAF-13`).
  final int potentialSavingsBytes;

  /// Space held in Recovery (bytes) tracked separately (`SAF-13`).
  final int heldInRecoveryBytes;

  /// Actual space reclaimed on disk (bytes) tracked separately (`SAF-13`).
  final int actuallyReclaimedBytes;

  /// Whether the unified index was updated (`IDX-11`).
  final bool indexUpdated;

  /// Top-level error message if failed or partially completed.
  final String? errorMessage;
}

/// Result of undoing a completed or partially completed batch (`SAF-08`).
class OperationUndoResult {
  /// Creates an [OperationUndoResult].
  const OperationUndoResult({
    required this.operationId,
    required this.supported,
    required this.revertedCount,
    required this.skippedCount,
    required this.failedCount,
    required this.indexUpdated,
    this.reason,
    this.failures = const <String>[],
  });

  /// Operation identifier.
  final String operationId;

  /// Whether undo is supported for this operation (`false` for purge/maint).
  final bool supported;

  /// Number of steps successfully reversed.
  final int revertedCount;

  /// Number of steps skipped (e.g., destination conflict with skip strategy).
  final int skippedCount;

  /// Number of steps that failed to reverse.
  final int failedCount;

  /// Whether the unified index was updated after undo (`IDX-11`).
  final bool indexUpdated;

  /// Plain-language summary or limitation reason.
  final String? reason;

  /// Per-step failure descriptions.
  final List<String> failures;

  /// `true` when [supported] is true and every committed step was reverted.
  bool get fullyReverted =>
      supported && failedCount == 0 && skippedCount == 0;
}

/// Startup report for an operation interrupted by crash or restart (`OPS-08`).
class InterruptedOperationReport {
  /// Creates an [InterruptedOperationReport].
  const InterruptedOperationReport({
    required this.operationId,
    required this.kind,
    required this.status,
    required this.totalSteps,
    required this.committedSteps,
    required this.copiedVerifiedSteps,
    required this.stagingSteps,
    required this.pendingSteps,
    required this.failedSteps,
    required this.cleanedStagingFiles,
    required this.canResume,
    required this.canRollback,
    required this.supportsUndo,
    required this.summary,
    this.updatedAtUtc,
  });

  /// Operation identifier.
  final String operationId;

  /// Kind of operation that was interrupted.
  final PipelineOperationKind kind;

  /// Current status (typically [OperationJournalStatus.interrupted]).
  final OperationJournalStatus status;

  /// Total steps in the operation plan.
  final int totalSteps;

  /// Steps already committed before interruption.
  final int committedSteps;

  /// Steps where cross-drive copy was verified before crash (`SAF-06`).
  final int copiedVerifiedSteps;

  /// Steps that were mid-staging when interrupted.
  final int stagingSteps;

  /// Steps not yet started.
  final int pendingSteps;

  /// Steps that had failed.
  final int failedSteps;

  /// Number of orphaned `.staging.*` files cleaned up during recovery.
  final int cleanedStagingFiles;

  /// Whether remaining pending/verified steps can be resumed.
  final bool canResume;

  /// Whether already-committed steps can be rolled back.
  final bool canRollback;

  /// Whether the operation kind supports undo.
  final bool supportsUndo;

  /// Plain-language summary for Activity / startup recovery UI.
  final String summary;

  /// Last journal update timestamp.
  final DateTime? updatedAtUtc;
}

/// Scheduling priority for operations managed by `OperationScheduler`
/// (`OPS-02`, `OPS-03`).
enum OperationPriority {
  /// Immediate user-triggered action (e.g. single swipe, rename, restore).
  userImmediate(3, 'Immediate'),

  /// User-initiated batch operation (e.g. cleanup, duplicate removal, bulk move).
  userBatch(2, 'User batch'),

  /// Background or scheduled maintenance (e.g. Auto Care, automation rules).
  background(1, 'Background');

  const OperationPriority(this.rank, this.label);

  /// Numeric rank where higher values run before lower values.
  final int rank;

  /// Plain-language priority label.
  final String label;
}

/// Live lifecycle state of a scheduled operation (`OPS-02`, `CON-08`).
enum OperationLifecycleState {
  /// Waiting in the global queue (due to concurrency limit or path conflict).
  queued,

  /// Running pre-execution safety and identity revalidation.
  validating,

  /// Actively executing steps.
  running,

  /// Paused cleanly at a safe step boundary.
  paused,

  /// Completed all steps successfully.
  completed,

  /// Completed with some failed or skipped steps.
  partiallyCompleted,

  /// Cancelled cleanly at a safe step boundary.
  cancelled,

  /// Aborted or failed without completing steps.
  failed;

  /// Whether the operation has reached a terminal state.
  bool get isTerminal => switch (this) {
    OperationLifecycleState.completed ||
    OperationLifecycleState.partiallyCompleted ||
    OperationLifecycleState.cancelled ||
    OperationLifecycleState.failed => true,
    OperationLifecycleState.queued ||
    OperationLifecycleState.validating ||
    OperationLifecycleState.running ||
    OperationLifecycleState.paused => false,
  };
}

/// Unified progress snapshot emitted by `OperationPipeline` and
/// `OperationScheduler` (`OPS-02`, `CON-08`).
class OperationProgress {
  /// Creates an [OperationProgress].
  const OperationProgress({
    required this.operationId,
    required this.kind,
    required this.entryPoint,
    required this.priority,
    required this.state,
    required this.completedSteps,
    required this.totalSteps,
    required this.failedSteps,
    required this.skippedSteps,
    required this.bytesProcessed,
    required this.totalBytes,
    required this.potentialSavingsBytes,
    required this.heldInRecoveryBytes,
    required this.actuallyReclaimedBytes,
    required this.supportsPause,
    required this.timestampUtc,
    this.currentSourcePath,
    this.currentDestinationPath,
    this.message,
    this.failureCode,
    this.errorMessage,
  });

  /// Operation identifier.
  final String operationId;

  /// Operation kind.
  final PipelineOperationKind kind;

  /// Requesting entry point (`SAF-15`).
  final SafetyEntryPoint entryPoint;

  /// Assigned scheduling priority.
  final OperationPriority priority;

  /// Current lifecycle state.
  final OperationLifecycleState state;

  /// Completed steps so far.
  final int completedSteps;

  /// Total steps in the operation.
  final int totalSteps;

  /// Failed steps so far.
  final int failedSteps;

  /// Skipped steps so far.
  final int skippedSteps;

  /// Bytes processed so far.
  final int bytesProcessed;

  /// Total logical bytes across all steps.
  final int totalBytes;

  /// Potential savings tracked separately (`SAF-13`).
  final int potentialSavingsBytes;

  /// Space held in Recovery tracked separately (`SAF-13`).
  final int heldInRecoveryBytes;

  /// Actual space reclaimed on disk tracked separately (`SAF-13`).
  final int actuallyReclaimedBytes;

  /// Whether cooperative pause is supported for this operation.
  final bool supportsPause;

  /// UTC timestamp of this progress event.
  final DateTime timestampUtc;

  /// Source path of the step currently being processed, if any.
  final String? currentSourcePath;

  /// Destination path of the step currently being processed, if any.
  final String? currentDestinationPath;

  /// Plain-language status message.
  final String? message;

  /// Structured failure code if an error occurred.
  final OperationFailureCode? failureCode;

  /// Plain-language error description if an error occurred.
  final String? errorMessage;

  /// Completion ratio in `[0.0, 1.0]`.
  double get fraction =>
      totalSteps <= 0 ? 0.0 : (completedSteps + failedSteps + skippedSteps) / totalSteps;
}

/// Severity level for structured pipeline/scheduler log events (`CON-08`).
enum OperationLogSeverity {
  /// Informational lifecycle or progress event.
  info,

  /// Non-fatal warning (e.g. skipped item, sync folder notice, queued conflict).
  warning,

  /// Error or failure event.
  error,
}

/// Structured log event emitted by `OperationScheduler` (`CON-08`).
class OperationLogEvent {
  /// Creates an [OperationLogEvent].
  const OperationLogEvent({
    required this.operationId,
    required this.kind,
    required this.entryPoint,
    required this.severity,
    required this.state,
    required this.message,
    required this.timestampUtc,
    this.failureCode,
    this.path,
  });

  /// Operation identifier.
  final String operationId;

  /// Operation kind.
  final PipelineOperationKind kind;

  /// Requesting entry point.
  final SafetyEntryPoint entryPoint;

  /// Event severity.
  final OperationLogSeverity severity;

  /// Lifecycle state when the event occurred.
  final OperationLifecycleState state;

  /// Plain-language log message.
  final String message;

  /// UTC timestamp.
  final DateTime timestampUtc;

  /// Optional structured failure code.
  final OperationFailureCode? failureCode;

  /// Optional affected path.
  final String? path;
}

/// Cooperative execution control passed into `OperationPipeline.executePlan`
/// for pause, safe-boundary cancellation, and live progress (`OPS-02`, `CON-08`).
class OperationExecutionControl {
  /// Creates an [OperationExecutionControl].
  const OperationExecutionControl({
    this.isCancellationRequested,
    this.waitIfPaused,
    this.onProgress,
    this.priority = OperationPriority.userBatch,
  });

  /// Returns `true` when cancellation has been requested at the next safe
  /// boundary.
  final bool Function()? isCancellationRequested;

  /// Waits while the operation is paused; completes when resumed or cancelled.
  final Future<void> Function()? waitIfPaused;

  /// Callback invoked with live [OperationProgress] snapshots.
  final void Function(OperationProgress progress)? onProgress;

  /// Scheduling priority for progress metadata.
  final OperationPriority priority;
}
