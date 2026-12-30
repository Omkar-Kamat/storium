import 'dart:convert';
import 'dart:io';

import '../database/models/action_log_entry.dart';
import '../database/models/trash_index_entry.dart';
import '../database/repositories/action_log_repository.dart';
import '../database/repositories/operation_journal_repository.dart';
import '../database/repositories/trash_index_repository.dart';
import '../safety/safety_models.dart';
import '../safety/safety_policy.dart';
import '../services/protected_location_checker.dart';
import 'index_operation_updater.dart';
import 'operation_file_system.dart';
import 'operation_models.dart';

/// Journal-boundary checkpoints where fault-injection tests can simulate
/// process crashes or power loss (`OPS-08`, `SAF-07`).
enum OperationJournalBoundary {
  /// Before persisting the initial `planned` journal.
  beforeSavePlan,

  /// Immediately after persisting `planned` journal + steps.
  afterSavePlan,

  /// After transitioning journal to `validating`.
  afterMarkValidating,

  /// After transitioning journal to `running`.
  afterMarkRunning,

  /// Before executing a step.
  beforeStepExecute,

  /// Immediately after recording `staging` in the step journal.
  afterStepStaging,

  /// Immediately after recording `copiedVerified` in the step journal.
  afterStepCopiedVerified,

  /// Before marking step `committed` in the step journal.
  beforeStepCommit,

  /// Immediately after marking step `committed` in the step journal.
  afterStepCommit,

  /// Immediately after updating the unified index (`IDX-11`).
  afterIndexUpdate,

  /// Immediately after marking the journal `completed`.
  afterMarkCompleted,

  /// Before reverting a step during batch undo.
  beforeUndoStep,

  /// After reverting a step during batch undo.
  afterUndoStep,
}

/// Optional fault-injection hook invoked at [OperationJournalBoundary] points.
typedef OperationJournalFaultHook =
    Future<void> Function(
      OperationJournalBoundary boundary,
      String operationId,
      int? stepIndex,
    );

/// Shared V3 transactional operation pipeline (`SAF-05` to `SAF-08`, `SAF-12`,
/// `SAF-13`, `IDX-11`, `OPS-08`).
abstract interface class OperationPipeline {
  /// Stage 1: Builds an immutable, versioned [OperationPlan].
  Future<OperationPlan> preparePlan(OperationRequest request);

  /// Stage 2: Runs protection, identity, permission, conflict, and space checks.
  Future<OperationCheckReport> runChecks(OperationPlan plan);

  /// Stage 3: Builds a preview with reversibility and separated space savings
  /// (`SAF-13`).
  Future<OperationPreview> buildPreview(
    OperationPlan plan, {
    OperationCheckReport? checks,
  });

  /// Stages 4–10: Enforces [approval], revalidates, journals durably, executes,
  /// verifies cross-drive copies, records history, and updates the unified index.
  Future<OperationExecutionResult> executePlan(
    OperationPlan plan, {
    required OperationApproval approval,
    bool forceCrossDeviceForTest = false,
    OperationExecutionControl? control,
  });

  /// Reverses supported moves, renames, and recoverable removals in reverse
  /// order (`SAF-08`). Never claims undo for irreversible operations.
  Future<OperationUndoResult> undoBatch(
    String operationId, {
    OperationConflictStrategy conflictStrategy = OperationConflictStrategy.fail,
  });

  /// Detects interrupted operations at startup, cleans up orphaned `.staging.*`
  /// files, and returns accurate recovery reports (`OPS-08`).
  Future<List<InterruptedOperationReport>> recoverInterruptedOperations();

  /// Resumes an interrupted operation's remaining `pending` steps.
  Future<OperationExecutionResult> resumeInterruptedOperation(
    String operationId, {
    OperationExecutionControl? control,
  });

  /// Marks an interrupted operation as `cancelled` without rolling back
  /// already-committed steps.
  Future<void> acknowledgeInterruptedOperation(String operationId);
}

/// Default pure-Dart implementation of [OperationPipeline].
class DefaultOperationPipeline implements OperationPipeline {
  /// Creates a [DefaultOperationPipeline].
  DefaultOperationPipeline({
    required this.safetyPolicy,
    required this.fileSystem,
    required this.journalRepository,
    required this.actionLogRepository,
    required this.trashIndexRepository,
    required this.holdingDirectoryPath,
    this.indexUpdater,
    this.journalFaultHook,
    this.driveVerifier,
    DateTime Function()? clock,
    this.defaultRetentionDays = 30,
  }) : _clock = clock ?? DateTime.now;

  /// Central safety policy.
  final SafetyPolicy safetyPolicy;

  /// Operation filesystem abstraction.
  final OperationFileSystem fileSystem;

  /// Durable operation journal repository.
  final OperationJournalRepository journalRepository;

  /// Action log repository.
  final ActionLogRepository actionLogRepository;

  /// Trash index repository.
  final TrashIndexRepository trashIndexRepository;

  /// Recovery holding directory path.
  final String holdingDirectoryPath;

  /// Optional unified index updater (`IDX-11`).
  final IndexOperationUpdater? indexUpdater;

  /// Optional fault-injection hook for journal boundaries.
  final OperationJournalFaultHook? journalFaultHook;

  /// Optional external-drive verifier blocking disconnected, mismatched, or
  /// read-only drives (`DRV-06`, `DRV-07`).
  final Future<({bool isAvailable, String? reason, bool isReadOnly})> Function(
    String path, {
    int? expectedDeviceId,
    bool requireWritable,
  })? driveVerifier;
  final DateTime Function() _clock;
  /// Default Recovery retention period in days.
  final int defaultRetentionDays;

  int _idSequence = 0;

  @override
  Future<OperationPlan> preparePlan(OperationRequest request) async {
    final now = _clock().toUtc();
    final opId =
        request.operationId ??
        'op_${now.microsecondsSinceEpoch}_${++_idSequence}';

    final steps = <OperationStepPlan>[];
    for (var i = 0; i < request.items.length; i++) {
      final item = request.items[i];
      final normalizedSource = ProtectedLocationChecker.normalizePath(
        item.sourcePath,
      );
      final identity = await safetyPolicy.captureIdentity(normalizedSource);

      var destinationPath = item.destinationPath == null
          ? null
          : ProtectedLocationChecker.normalizePath(item.destinationPath!);
      if (request.kind == PipelineOperationKind.trash &&
          destinationPath == null) {
        destinationPath = _allocateHoldingPath(
          opId: opId,
          stepIndex: i,
          sourcePath: normalizedSource,
        );
      }

      var isCrossDevice = false;
      if (destinationPath != null && identity != null) {
        final destParent = File(destinationPath).parent.path;
        isCrossDevice = await fileSystem.isCrossDevice(
          normalizedSource,
          destParent,
        );
      }

      steps.add(
        OperationStepPlan(
          stepIndex: i,
          kind: request.kind,
          sourcePath: normalizedSource,
          destinationPath: destinationPath,
          allowedDestinationRoot: item.allowedDestinationRoot,
          expectedIdentity: identity,
          sizeBytes: identity?.sizeBytes ?? 0,
          isCrossDevice: isCrossDevice,
          isReversible: request.kind.supportsBatchUndo,
          trashIndexId: item.trashIndexId,
          retentionDays: item.retentionDays,
          actionType: item.actionType,
          extraUndoData: item.extraUndoData,
        ),
      );
    }

    final supportsUndo = request.kind.supportsBatchUndo;
    final undoLimitationReason = switch (request.kind) {
      PipelineOperationKind.purge =>
        'Permanent clearing cannot be undone.',
      PipelineOperationKind.packageMaintenance =>
        'System package maintenance cannot be undone through file undo.',
      PipelineOperationKind.restore =>
        'Restore operations are already returning files from Recovery.',
      _ => null,
    };

    return OperationPlan(
      operationId: opId,
      kind: request.kind,
      entryPoint: request.entryPoint,
      steps: List<OperationStepPlan>.unmodifiable(steps),
      createdAtUtc: now,
      supportsUndo: supportsUndo,
      undoLimitationReason: undoLimitationReason,
      requiresExplicitApproval:
          request.kind.isDestructive ||
          request.kind == PipelineOperationKind.packageMaintenance,
      requiresAdminAuth: request.requiresAdminAuth,
      conflictStrategy: request.conflictStrategy,
    );
  }

  @override
  Future<OperationCheckReport> runChecks(OperationPlan plan) async {
    final blocking = <OperationStepCheckIssue>[];
    final warnings = <OperationStepCheckIssue>[];
    var requiredCrossDeviceBytes = 0;
    int? minAvailableBytes;

    // Check global Read-Only mode first (SAF-14, SAF-15).
    try {
      await safetyPolicy.ensureWritable(
        entryPoint: plan.entryPoint,
        operation: _toSafetyOperation(plan.kind),
      );
    } on SafetyPolicyException catch (error) {
      blocking.add(
        OperationStepCheckIssue(
          stepIndex: 0,
          sourcePath: plan.steps.isEmpty ? '' : plan.steps.first.sourcePath,
          code: OperationFailureCode.safetyBlocked,
          message: error.message,
        ),
      );
      return OperationCheckReport(
        operationId: plan.operationId,
        passed: false,
        blockingIssues: blocking,
        warnings: warnings,
        totalRequiredBytes: 0,
      );
    }

    final virtualRemoved = <String>{};
    final virtualCreated = <String>{};

    for (final step in plan.steps) {
      // SAF-12: Never automatically purge recoverable personal files.
      if (step.kind == PipelineOperationKind.purge &&
          plan.entryPoint == SafetyEntryPoint.automation &&
          _isPersonalPath(step.sourcePath)) {
        blocking.add(
          OperationStepCheckIssue(
            stepIndex: step.stepIndex,
            sourcePath: step.sourcePath,
            code: OperationFailureCode.safetyBlocked,
            message:
                'Personal files in Recovery cannot be cleared automatically.',
          ),
        );
        continue;
      }

      // Skip source existence check during pre-check only if we want to report
      // sourceMissing cleanly. For intra-batch rename chains/cycles, an earlier
      // step in the same plan may create the temporary or chained source.
      final createdEarlier =
          plan.kind == PipelineOperationKind.rename &&
          virtualCreated.contains(step.sourcePath) &&
          !virtualRemoved.contains(step.sourcePath);
      if (!createdEarlier) {
        final srcType = await fileSystem.entityType(step.sourcePath);
        if (srcType == FileSystemEntityType.notFound) {
          blocking.add(
            OperationStepCheckIssue(
              stepIndex: step.stepIndex,
              sourcePath: step.sourcePath,
              code: OperationFailureCode.sourceMissing,
              message: 'Source no longer exists: ${step.sourcePath}',
            ),
          );
          continue;
        }
      }

      // Drive identity, disconnect, and read-only check (DRV-06, DRV-07).
      if (driveVerifier != null) {
        final srcDriveCheck = await driveVerifier!(
          step.sourcePath,
          expectedDeviceId: step.expectedIdentity?.deviceId,
          requireWritable: true,
        );
        if (!srcDriveCheck.isAvailable) {
          blocking.add(
            OperationStepCheckIssue(
              stepIndex: step.stepIndex,
              sourcePath: step.sourcePath,
              destinationPath: step.destinationPath,
              code: srcDriveCheck.isReadOnly
                  ? OperationFailureCode.safetyBlocked
                  : OperationFailureCode.volumeDisconnected,
              message: srcDriveCheck.reason ??
                  'Drive is disconnected or cannot be modified: ${step.sourcePath}',
            ),
          );
          continue;
        }
        if (step.destinationPath != null) {
          final destParent = File(step.destinationPath!).parent.path;
          final dstDriveCheck = await driveVerifier!(
            destParent,
            requireWritable: true,
          );
          if (!dstDriveCheck.isAvailable) {
            blocking.add(
              OperationStepCheckIssue(
                stepIndex: step.stepIndex,
                sourcePath: step.sourcePath,
                destinationPath: step.destinationPath,
                code: dstDriveCheck.isReadOnly
                    ? OperationFailureCode.safetyBlocked
                    : OperationFailureCode.volumeDisconnected,
                message: dstDriveCheck.reason ??
                    'Destination drive is disconnected or read-only: $destParent',
              ),
            );
            continue;
          }
        }
      }

      // SafetyPolicy check (protected paths, sync folder warning, containment).
      try {
        final checkResult = await safetyPolicy.validateOperation(
          SafetyCheckRequest(
            entryPoint: plan.entryPoint,
            operation: _toSafetyOperation(step.kind),
            sourcePath: step.sourcePath,
            destinationPath: step.destinationPath,
            destinationRoot: step.allowedDestinationRoot,
            // Approval is evaluated at stage 4; here we check path & policy rules.
            approval: SafetyApproval.confirmed,
            expectedIdentity: step.expectedIdentity,
          ),
        );

        for (final warning in checkResult.warnings) {
          warnings.add(
            OperationStepCheckIssue(
              stepIndex: step.stepIndex,
              sourcePath: step.sourcePath,
              destinationPath: step.destinationPath,
              code: OperationFailureCode.safetyBlocked,
              message: warning,
              isWarningOnly: true,
            ),
          );
        }
      } on SafetyPolicyException catch (error) {
        blocking.add(
          OperationStepCheckIssue(
            stepIndex: step.stepIndex,
            sourcePath: step.sourcePath,
            destinationPath: step.destinationPath,
            code: _mapViolationCode(error.code),
            message: error.message,
          ),
        );
        continue;
      }

      // Never overwrite a conflicting destination file silently.
      if (step.destinationPath != null &&
          step.kind != PipelineOperationKind.purge) {
        final destPath = step.destinationPath!;
        final vacatedSource =
            step.extraUndoData?['vacated_source'] as String?;
        final vacatedEarlier =
            plan.kind == PipelineOperationKind.rename &&
            ((virtualRemoved.contains(destPath) &&
                    !virtualCreated.contains(destPath)) ||
                (vacatedSource != null &&
                    virtualRemoved.contains(vacatedSource)));
        final occupiedEarlier =
            plan.kind == PipelineOperationKind.rename &&
            virtualCreated.contains(destPath) &&
            !virtualRemoved.contains(destPath);
        final dstType = vacatedEarlier
            ? FileSystemEntityType.notFound
            : await fileSystem.entityType(destPath);
        if ((occupiedEarlier || dstType != FileSystemEntityType.notFound) &&
            plan.conflictStrategy == OperationConflictStrategy.fail) {
          blocking.add(
            OperationStepCheckIssue(
              stepIndex: step.stepIndex,
              sourcePath: step.sourcePath,
              destinationPath: step.destinationPath,
              code: OperationFailureCode.destinationConflict,
              message:
                  'Destination already exists and will not be overwritten: '
                  '${step.destinationPath}',
            ),
          );
          continue;
        }
      }

      if (plan.kind == PipelineOperationKind.rename) {
        virtualRemoved.add(step.sourcePath);
        virtualCreated.remove(step.sourcePath);
        if (step.destinationPath != null) {
          virtualCreated.add(step.destinationPath!);
          virtualRemoved.remove(step.destinationPath!);
        }
      }

      if (step.isCrossDevice && step.destinationPath != null) {
        requiredCrossDeviceBytes += step.sizeBytes;
        final destParent = File(step.destinationPath!).parent.path;
        final avail = await fileSystem.availableFreeBytes(destParent);
        if (avail != null) {
          minAvailableBytes = minAvailableBytes == null
              ? avail
              : (avail < minAvailableBytes ? avail : minAvailableBytes);
        }
      }
    }

    if (minAvailableBytes != null &&
        requiredCrossDeviceBytes > minAvailableBytes) {
      blocking.add(
        OperationStepCheckIssue(
          stepIndex: 0,
          sourcePath: plan.steps.first.sourcePath,
          code: OperationFailureCode.diskFull,
          message:
              'Not enough free space on destination volume '
              '(need $requiredCrossDeviceBytes bytes, '
              'available $minAvailableBytes bytes).',
        ),
      );
    }

    return OperationCheckReport(
      operationId: plan.operationId,
      passed: blocking.isEmpty,
      blockingIssues: blocking,
      warnings: warnings,
      totalRequiredBytes: requiredCrossDeviceBytes,
      availableDestinationBytes: minAvailableBytes,
    );
  }

  @override
  Future<OperationPreview> buildPreview(
    OperationPlan plan, {
    OperationCheckReport? checks,
  }) async {
    final totalBytes = plan.steps.fold<int>(
      0,
      (sum, step) => sum + step.sizeBytes,
    );
    final crossDeviceCount = plan.steps.where((s) => s.isCrossDevice).length;

    // SAF-13: Separate potential savings, space held in Recovery, and
    // actual reclaimed space.
    final int potentialSavings;
    final int heldInRecovery;
    final int actuallyReclaimed;

    switch (plan.kind) {
      case PipelineOperationKind.trash:
        potentialSavings = totalBytes;
        heldInRecovery = totalBytes;
        actuallyReclaimed = 0;
      case PipelineOperationKind.purge:
        potentialSavings = 0;
        heldInRecovery = 0;
        actuallyReclaimed = totalBytes;
      case PipelineOperationKind.move:
      case PipelineOperationKind.rename:
      case PipelineOperationKind.restore:
      case PipelineOperationKind.packageMaintenance:
        potentialSavings = 0;
        heldInRecovery = 0;
        actuallyReclaimed = 0;
    }

    final warnings = <String>[
      if (checks != null) ...checks.warnings.map((w) => w.message),
      if (!plan.supportsUndo && plan.undoLimitationReason != null)
        plan.undoLimitationReason!,
      if (plan.kind == PipelineOperationKind.trash && totalBytes > 0)
        'Moving items to Recovery does not free disk space until they are cleared.',
    ];

    return OperationPreview(
      operationId: plan.operationId,
      kind: plan.kind,
      itemCount: plan.steps.length,
      totalBytes: totalBytes,
      potentialSavingsBytes: potentialSavings,
      heldInRecoveryBytes: heldInRecovery,
      actuallyReclaimedBytes: actuallyReclaimed,
      supportsUndo: plan.supportsUndo,
      undoLimitationReason: plan.undoLimitationReason,
      requiresExplicitApproval: plan.requiresExplicitApproval,
      requiresAdminAuth: plan.requiresAdminAuth,
      crossDeviceStepCount: crossDeviceCount,
      warnings: warnings,
    );
  }

  @override
  Future<OperationExecutionResult> executePlan(
    OperationPlan plan, {
    required OperationApproval approval,
    bool forceCrossDeviceForTest = false,
    OperationExecutionControl? control,
  }) async {
    // Stage 4: Approval enforcement.
    if (plan.requiresExplicitApproval && !approval.userApproved) {
      throw SafetyPolicyException(
        code: SafetyViolationCode.explicitApprovalRequired,
        message: 'Explicit user confirmation is required before ${plan.kind.label}.',
        entryPoint: plan.entryPoint,
      );
    }
    if (plan.requiresAdminAuth && !approval.adminAuthorized) {
      throw SafetyPolicyException(
        code: SafetyViolationCode.explicitApprovalRequired,
        message: 'Administrator authorisation is required for this operation.',
        entryPoint: plan.entryPoint,
      );
    }

    // Stage 6a: Persist durable planned journal before execution.
    await journalFaultHook?.call(
      OperationJournalBoundary.beforeSavePlan,
      plan.operationId,
      null,
    );
    final now = _clock().toUtc();
    final preview = await buildPreview(plan);
    final journal = OperationJournalRecord(
      id: plan.operationId,
      planVersion: plan.planVersion,
      kind: plan.kind,
      entryPoint: plan.entryPoint,
      status: OperationJournalStatus.planned,
      supportsUndo: plan.supportsUndo,
      undoLimitationReason: plan.undoLimitationReason,
      approvalGranted: approval.userApproved,
      approvalSummary: approval.summary,
      totalSteps: plan.steps.length,
      completedSteps: 0,
      failedSteps: 0,
      skippedSteps: 0,
      potentialSavingsBytes: preview.potentialSavingsBytes,
      heldInRecoveryBytes: preview.heldInRecoveryBytes,
      actuallyReclaimedBytes: preview.actuallyReclaimedBytes,
      createdAtUtc: plan.createdAtUtc,
      updatedAtUtc: now,
    );

    final stepRecords = plan.steps
        .map(
          (step) => OperationJournalStepRecord(
            operationId: plan.operationId,
            stepIndex: step.stepIndex,
            stepKind: step.kind,
            sourcePath: step.sourcePath,
            destinationPath: step.destinationPath,
            expectedSizeBytes: step.expectedIdentity?.sizeBytes ?? step.sizeBytes,
            expectedModifiedMs: step.expectedIdentity?.modifiedAtMs,
            expectedDeviceId: step.expectedIdentity?.deviceId,
            expectedInode: step.expectedIdentity?.inode,
            expectedChangedMs: step.expectedIdentity?.changedAtMs,
            isCrossDevice: step.isCrossDevice || forceCrossDeviceForTest,
            isReversible: step.isReversible,
            status: OperationStepStatus.pending,
            updatedAtUtc: now,
          ),
        )
        .toList(growable: true);

    await journalRepository.saveJournalWithSteps(journal, stepRecords);
    await journalFaultHook?.call(
      OperationJournalBoundary.afterSavePlan,
      plan.operationId,
      null,
    );

    return _runJournaledSteps(
      journal: journal,
      plan: plan,
      steps: stepRecords,
      approval: approval,
      forceCrossDeviceForTest: forceCrossDeviceForTest,
      control: control,
    );
  }

  Future<OperationExecutionResult> _runJournaledSteps({
    required OperationJournalRecord journal,
    required OperationPlan plan,
    required List<OperationJournalStepRecord> steps,
    required OperationApproval approval,
    bool forceCrossDeviceForTest = false,
    OperationExecutionControl? control,
  }) async {
    final totalBytes = plan.steps.fold<int>(0, (sum, s) => sum + s.sizeBytes);
    final priority = control?.priority ?? OperationPriority.userBatch;

    void emitProgress(
      OperationLifecycleState state, {
      required int completed,
      required int failed,
      required int skipped,
      required int bytesProcessed,
      required int heldBytes,
      required int reclaimedBytes,
      String? currentSourcePath,
      String? currentDestinationPath,
      String? message,
      OperationFailureCode? failureCode,
      String? errorMessage,
    }) {
      control?.onProgress?.call(
        OperationProgress(
          operationId: journal.id,
          kind: journal.kind,
          entryPoint: journal.entryPoint,
          priority: priority,
          state: state,
          completedSteps: completed,
          totalSteps: steps.length,
          failedSteps: failed,
          skippedSteps: skipped,
          bytesProcessed: bytesProcessed,
          totalBytes: totalBytes,
          potentialSavingsBytes: journal.potentialSavingsBytes,
          heldInRecoveryBytes: heldBytes,
          actuallyReclaimedBytes: reclaimedBytes,
          supportsPause: journal.kind.supportsPause,
          timestampUtc: _clock().toUtc(),
          currentSourcePath: currentSourcePath,
          currentDestinationPath: currentDestinationPath,
          message: message,
          failureCode: failureCode,
          errorMessage: errorMessage,
        ),
      );
    }

    // Stage 5: Revalidation.
    journal = journal.copyWith(
      status: OperationJournalStatus.validating,
      updatedAtUtc: _clock().toUtc(),
    );
    await journalRepository.updateJournal(journal);
    emitProgress(
      OperationLifecycleState.validating,
      completed: 0,
      failed: 0,
      skipped: 0,
      bytesProcessed: 0,
      heldBytes: 0,
      reclaimedBytes: 0,
      message: 'Validating ${journal.kind.label.toLowerCase()}...',
    );
    await journalFaultHook?.call(
      OperationJournalBoundary.afterMarkValidating,
      journal.id,
      null,
    );

    // Stage 6b: Mark running.
    journal = journal.copyWith(
      status: OperationJournalStatus.running,
      updatedAtUtc: _clock().toUtc(),
    );
    await journalRepository.updateJournal(journal);
    emitProgress(
      OperationLifecycleState.running,
      completed: 0,
      failed: 0,
      skipped: 0,
      bytesProcessed: 0,
      heldBytes: 0,
      reclaimedBytes: 0,
      message: 'Starting ${journal.kind.label.toLowerCase()}...',
    );
    await journalFaultHook?.call(
      OperationJournalBoundary.afterMarkRunning,
      journal.id,
      null,
    );

    final outcomes = <OperationStepOutcome>[];
    var completedCount = 0;
    var failedCount = 0;
    var skippedCount = 0;
    var bytesProcessed = 0;
    var heldBytes = 0;
    var reclaimedBytes = 0;
    var indexUpdatedAny = false;
    var cancelledAtBoundary = false;
    var disconnectedMidOp = false;
    String? topLevelError;

    for (var i = 0; i < steps.length; i++) {
      var stepRecord = steps[i];
      final stepPlan = plan.steps[i];

      if (stepRecord.status == OperationStepStatus.committed) {
        completedCount++;
        bytesProcessed += stepRecord.bytesProcessed;
        if (stepRecord.stepKind == PipelineOperationKind.trash) {
          heldBytes += stepRecord.bytesProcessed;
        } else if (stepRecord.stepKind == PipelineOperationKind.purge) {
          reclaimedBytes += stepRecord.bytesProcessed;
        }
        outcomes.add(
          OperationStepOutcome(
            stepIndex: stepRecord.stepIndex,
            sourcePath: stepRecord.sourcePath,
            destinationPath: stepRecord.actualDestinationPath,
            status: OperationStepStatus.committed,
            bytesProcessed: stepRecord.bytesProcessed,
            actionLogId: stepRecord.actionLogId,
            trashIndexId: stepRecord.trashIndexId,
            verifiedSha256: stepRecord.verifiedSha256,
          ),
        );
        continue;
      }

      // Safe-boundary pause check (OPS-02).
      if (control?.waitIfPaused != null) {
        await control!.waitIfPaused!();
      }

      // Safe-boundary cancellation check (OPS-02).
      if (control?.isCancellationRequested?.call() ?? false) {
        cancelledAtBoundary = true;
        for (var j = i; j < steps.length; j++) {
          final remaining = steps[j];
          if (remaining.status == OperationStepStatus.committed) {
            continue;
          }
          final skippedRecord = remaining.copyWith(
            status: OperationStepStatus.skipped,
            failureCode: OperationFailureCode.cancelled.name,
            errorMessage: 'Cancelled at safe boundary.',
            updatedAtUtc: _clock().toUtc(),
          );
          await journalRepository.updateStep(skippedRecord);
          skippedCount++;
          outcomes.add(
            OperationStepOutcome(
              stepIndex: remaining.stepIndex,
              sourcePath: remaining.sourcePath,
              status: OperationStepStatus.skipped,
              failureCode: OperationFailureCode.cancelled,
              errorMessage: 'Cancelled at safe boundary.',
            ),
          );
        }
        break;
      }

      // Mid-operation drive disconnect and identity check (SAF-10, DRV-06).
      var srcOnline = await fileSystem.isVolumeAvailable(
        stepPlan.sourcePath,
        expectedDeviceId: stepRecord.expectedDeviceId,
      );
      String? disconnectMessage;
      if (srcOnline && driveVerifier != null) {
        final srcDriveCheck = await driveVerifier!(
          stepPlan.sourcePath,
          expectedDeviceId: stepRecord.expectedDeviceId,
          requireWritable: true,
        );
        if (!srcDriveCheck.isAvailable) {
          srcOnline = false;
          disconnectMessage = srcDriveCheck.reason;
        } else if (stepPlan.destinationPath != null) {
          final dstDriveCheck = await driveVerifier!(
            File(stepPlan.destinationPath!).parent.path,
            requireWritable: true,
          );
          if (!dstDriveCheck.isAvailable) {
            srcOnline = false;
            disconnectMessage = dstDriveCheck.reason;
          }
        }
      }
      if (!srcOnline) {
        disconnectedMidOp = true;
        topLevelError = disconnectMessage ??
            'Drive disconnected mid-operation. Remaining steps were stopped safely.';
        for (var j = i; j < steps.length; j++) {
          final remaining = steps[j];
          if (remaining.status == OperationStepStatus.committed) {
            continue;
          }
          final failedRecord = remaining.copyWith(
            status: OperationStepStatus.failed,
            failureCode: OperationFailureCode.volumeDisconnected.name,
            errorMessage: topLevelError,
            updatedAtUtc: _clock().toUtc(),
          );
          await journalRepository.updateStep(failedRecord);
          failedCount++;
          outcomes.add(
            OperationStepOutcome(
              stepIndex: remaining.stepIndex,
              sourcePath: remaining.sourcePath,
              status: OperationStepStatus.failed,
              failureCode: OperationFailureCode.volumeDisconnected,
              errorMessage: topLevelError,
            ),
          );
        }
        break;
      }

      emitProgress(
        OperationLifecycleState.running,
        completed: completedCount,
        failed: failedCount,
        skipped: skippedCount,
        bytesProcessed: bytesProcessed,
        heldBytes: heldBytes,
        reclaimedBytes: reclaimedBytes,
        currentSourcePath: stepPlan.sourcePath,
        currentDestinationPath: stepPlan.destinationPath,
        message: 'Processing ${i + 1} of ${steps.length}...',
      );

      await journalFaultHook?.call(
        OperationJournalBoundary.beforeStepExecute,
        journal.id,
        stepRecord.stepIndex,
      );

      // Revalidate safety + identity immediately before modification (SAF-02).
      try {
        // SAF-12: Never automatically purge recoverable personal files.
        if (stepPlan.kind == PipelineOperationKind.purge &&
            plan.entryPoint == SafetyEntryPoint.automation &&
            _isPersonalPath(stepPlan.sourcePath)) {
          throw const SafetyPolicyException(
            code: SafetyViolationCode.protectedLocation,
            message:
                'Personal files in Recovery cannot be cleared automatically.',
          );
        }

        await safetyPolicy.validateOperation(
          SafetyCheckRequest(
            entryPoint: plan.entryPoint,
            operation: _toSafetyOperation(stepPlan.kind),
            sourcePath: stepPlan.sourcePath,
            destinationPath: stepPlan.destinationPath,
            destinationRoot: stepPlan.allowedDestinationRoot,
            approval: SafetyApproval(
              explicitUserApproval: approval.userApproved,
              syncFolderAcknowledged: approval.acknowledgeSyncFolders,
            ),
            expectedIdentity:
                stepPlan.expectedIdentity ?? stepRecord.expectedIdentity,
          ),
        );
      } on SafetyPolicyException catch (error) {
        final failureCode = _mapViolationCode(error.code);
        stepRecord = stepRecord.copyWith(
          status: OperationStepStatus.failed,
          failureCode: failureCode.name,
          errorMessage: error.message,
          updatedAtUtc: _clock().toUtc(),
        );
        await journalRepository.updateStep(stepRecord);
        failedCount++;
        outcomes.add(
          OperationStepOutcome(
            stepIndex: stepRecord.stepIndex,
            sourcePath: stepRecord.sourcePath,
            status: OperationStepStatus.failed,
            failureCode: failureCode,
            errorMessage: error.message,
          ),
        );
        continue;
      }

      stepRecord = stepRecord.copyWith(
        status: OperationStepStatus.revalidated,
        updatedAtUtc: _clock().toUtc(),
      );
      await journalRepository.updateStep(stepRecord);

      // Stage 7 & 8: Execute & verify.
      try {
        final outcome = await _executeSingleStep(
          journal: journal,
          plan: plan,
          stepRecord: stepRecord,
          stepPlan: stepPlan,
          forceCrossDevice: forceCrossDeviceForTest,
        );
        stepRecord = outcome.updatedStep;
        if (stepRecord.status == OperationStepStatus.committed) {
          completedCount++;
          bytesProcessed += stepRecord.bytesProcessed;
          if (stepRecord.stepKind == PipelineOperationKind.trash) {
            heldBytes += stepRecord.bytesProcessed;
          } else if (stepRecord.stepKind == PipelineOperationKind.purge) {
            reclaimedBytes += stepRecord.bytesProcessed;
          }
          // Stage 10: Update unified index (IDX-11).
          final updater = indexUpdater;
          if (updater != null) {
            await updater.applyStep(
              kind: stepRecord.stepKind,
              sourcePath: stepRecord.sourcePath,
              destinationPath: stepRecord.actualDestinationPath,
              sizeBytes: stepRecord.bytesProcessed,
            );
            indexUpdatedAny = true;
            await journalFaultHook?.call(
              OperationJournalBoundary.afterIndexUpdate,
              journal.id,
              stepRecord.stepIndex,
            );
          }
        } else if (stepRecord.status == OperationStepStatus.skipped) {
          skippedCount++;
        } else {
          failedCount++;
        }
        outcomes.add(outcome.stepOutcome);
      } on OperationIoException catch (error) {
        stepRecord = stepRecord.copyWith(
          status: OperationStepStatus.failed,
          failureCode: error.code.name,
          errorMessage: error.message,
          updatedAtUtc: _clock().toUtc(),
        );
        await journalRepository.updateStep(stepRecord);
        failedCount++;
        outcomes.add(
          OperationStepOutcome(
            stepIndex: stepRecord.stepIndex,
            sourcePath: stepRecord.sourcePath,
            status: OperationStepStatus.failed,
            failureCode: error.code,
            errorMessage: error.message,
          ),
        );
        if (error.code == OperationFailureCode.volumeDisconnected) {
          disconnectedMidOp = true;
          topLevelError =
              'Drive disconnected mid-operation. Remaining steps were stopped safely.';
          for (var j = i + 1; j < steps.length; j++) {
            final remaining = steps[j];
            if (remaining.status == OperationStepStatus.committed) {
              continue;
            }
            final failedRecord = remaining.copyWith(
              status: OperationStepStatus.failed,
              failureCode: OperationFailureCode.volumeDisconnected.name,
              errorMessage: topLevelError,
              updatedAtUtc: _clock().toUtc(),
            );
            await journalRepository.updateStep(failedRecord);
            failedCount++;
            outcomes.add(
              OperationStepOutcome(
                stepIndex: remaining.stepIndex,
                sourcePath: remaining.sourcePath,
                status: OperationStepStatus.failed,
                failureCode: OperationFailureCode.volumeDisconnected,
                errorMessage: topLevelError,
              ),
            );
          }
          break;
        }
      }
    }

    final OperationJournalStatus finalStatus;
    if (cancelledAtBoundary) {
      finalStatus = OperationJournalStatus.cancelled;
    } else {
      finalStatus = _computeFinalStatus(
        total: steps.length,
        completed: completedCount,
        failed: failedCount,
        skipped: skippedCount,
      );
    }

    final finishedAt = _clock().toUtc();
    journal = journal.copyWith(
      status: finalStatus,
      completedSteps: completedCount,
      failedSteps: failedCount,
      skippedSteps: skippedCount,
      heldInRecoveryBytes: heldBytes,
      actuallyReclaimedBytes: reclaimedBytes,
      errorMessage: topLevelError ??
          (disconnectedMidOp
              ? 'Drive disconnected mid-operation.'
              : null),
      updatedAtUtc: finishedAt,
      completedAtUtc: finishedAt,
    );
    await journalRepository.updateJournal(journal);
    await journalFaultHook?.call(
      OperationJournalBoundary.afterMarkCompleted,
      journal.id,
      null,
    );

    final terminalLifecycle = switch (finalStatus) {
      OperationJournalStatus.completed => OperationLifecycleState.completed,
      OperationJournalStatus.partiallyCompleted =>
        OperationLifecycleState.partiallyCompleted,
      OperationJournalStatus.cancelled => OperationLifecycleState.cancelled,
      _ => OperationLifecycleState.failed,
    };
    emitProgress(
      terminalLifecycle,
      completed: completedCount,
      failed: failedCount,
      skipped: skippedCount,
      bytesProcessed: bytesProcessed,
      heldBytes: heldBytes,
      reclaimedBytes: reclaimedBytes,
      message: topLevelError ??
          (cancelledAtBoundary
              ? 'Cancelled safely ($completedCount completed, $skippedCount skipped).'
              : '${journal.kind.label} finished.'),
      failureCode: disconnectedMidOp
          ? OperationFailureCode.volumeDisconnected
          : null,
      errorMessage: topLevelError,
    );

    return OperationExecutionResult(
      operationId: journal.id,
      kind: journal.kind,
      status: finalStatus,
      stepOutcomes: List<OperationStepOutcome>.unmodifiable(outcomes),
      completedCount: completedCount,
      failedCount: failedCount,
      skippedCount: skippedCount,
      supportsUndo: journal.supportsUndo,
      undoLimitationReason: journal.undoLimitationReason,
      potentialSavingsBytes: journal.potentialSavingsBytes,
      heldInRecoveryBytes: heldBytes,
      actuallyReclaimedBytes: reclaimedBytes,
      indexUpdated: indexUpdatedAny,
      errorMessage: topLevelError,
    );
  }

  Future<({OperationJournalStepRecord updatedStep, OperationStepOutcome stepOutcome})>
  _executeSingleStep({
    required OperationJournalRecord journal,
    required OperationPlan plan,
    required OperationJournalStepRecord stepRecord,
    required OperationStepPlan stepPlan,
    required bool forceCrossDevice,
  }) async {
    var current = stepRecord;
    final now = _clock().toUtc();

    if (stepPlan.kind == PipelineOperationKind.purge) {
      final sizeBytes =
          (stepPlan.extraUndoData?['sizeBytes'] as int?) ?? stepPlan.sizeBytes;
      await fileSystem.deleteEntity(stepPlan.sourcePath);
      if (stepPlan.trashIndexId != null) {
        await trashIndexRepository.deleteById(stepPlan.trashIndexId!);
      }
      final logEntry = await actionLogRepository.insert(
        ActionLogEntry(
          actionType: 'purge',
          targetPath: stepPlan.sourcePath,
          undoData: jsonEncode(<String, Object?>{
            'operationId': journal.id,
            'stepIndex': stepPlan.stepIndex,
            'trashIndexId': stepPlan.trashIndexId,
            'sizeBytes': sizeBytes,
            'bytesReclaimed': sizeBytes,
            'reversible': false,
            ...?stepPlan.extraUndoData,
          }),
          createdAt: now,
        ),
      );
      await journalFaultHook?.call(
        OperationJournalBoundary.beforeStepCommit,
        journal.id,
        stepPlan.stepIndex,
      );
      current = current.copyWith(
        bytesProcessed: sizeBytes,
        status: OperationStepStatus.committed,
        actionLogId: logEntry.id,
        updatedAtUtc: _clock().toUtc(),
      );
      await journalRepository.updateStep(current);
      await journalFaultHook?.call(
        OperationJournalBoundary.afterStepCommit,
        journal.id,
        stepPlan.stepIndex,
      );
      return (
        updatedStep: current,
        stepOutcome: OperationStepOutcome(
          stepIndex: current.stepIndex,
          sourcePath: current.sourcePath,
          status: OperationStepStatus.committed,
          bytesProcessed: sizeBytes,
          actionLogId: logEntry.id,
        ),
      );
    }

    if (stepPlan.kind == PipelineOperationKind.packageMaintenance) {
      current = current.copyWith(
        status: OperationStepStatus.committed,
        updatedAtUtc: _clock().toUtc(),
      );
      await journalRepository.updateStep(current);
      return (
        updatedStep: current,
        stepOutcome: OperationStepOutcome(
          stepIndex: current.stepIndex,
          sourcePath: current.sourcePath,
          status: OperationStepStatus.committed,
        ),
      );
    }

    final destinationPath = stepPlan.destinationPath;
    if (destinationPath == null) {
      throw const OperationIoException(
        code: OperationFailureCode.other,
        message: 'Destination path is required.',
      );
    }

    // Check destination conflict cleanly according to plan conflictStrategy.
    final dstType = await fileSystem.entityType(destinationPath);
    if (dstType != FileSystemEntityType.notFound) {
      if (plan.conflictStrategy == OperationConflictStrategy.skip) {
        current = current.copyWith(
          status: OperationStepStatus.skipped,
          failureCode: OperationFailureCode.destinationConflict.name,
          errorMessage: 'Destination already exists: $destinationPath',
          updatedAtUtc: _clock().toUtc(),
        );
        await journalRepository.updateStep(current);
        return (
          updatedStep: current,
          stepOutcome: OperationStepOutcome(
            stepIndex: current.stepIndex,
            sourcePath: current.sourcePath,
            destinationPath: destinationPath,
            status: OperationStepStatus.skipped,
            failureCode: OperationFailureCode.destinationConflict,
            errorMessage: current.errorMessage,
          ),
        );
      }
      throw OperationIoException(
        code: OperationFailureCode.destinationConflict,
        message: 'Destination already exists: $destinationPath',
        path: destinationPath,
      );
    }

    final stagingPath = _buildStagingPath(
      destinationPath: destinationPath,
      operationId: journal.id,
      stepIndex: stepPlan.stepIndex,
    );

    final actionType =
        stepPlan.actionType ??
        switch (stepPlan.kind) {
          PipelineOperationKind.move => 'move_file',
          PipelineOperationKind.rename => 'rename_file',
          PipelineOperationKind.trash => 'trash',
          PipelineOperationKind.restore => 'restore',
          PipelineOperationKind.purge => 'purge',
          PipelineOperationKind.packageMaintenance => 'package_maintenance',
        };

    final pendingLog = await actionLogRepository.insert(
      ActionLogEntry(
        actionType: actionType,
        targetPath: stepPlan.sourcePath,
        destinationPath: destinationPath,
        status: ActionLogStatus.pending,
        undoData: jsonEncode(<String, Object?>{
          'operationId': journal.id,
          'stepIndex': stepPlan.stepIndex,
          'originalPath': stepPlan.sourcePath,
          'destinationPath': destinationPath,
          'sizeBytes': stepPlan.sizeBytes,
          'trashIndexId': stepPlan.trashIndexId,
          ...?stepPlan.extraUndoData,
        }),
        createdAt: now,
      ),
    );
    final logId = pendingLog.id;

    final OperationTransferResult transfer;
    try {
      transfer = await fileSystem.moveEntity(
        sourcePath: stepPlan.sourcePath,
        destinationPath: destinationPath,
        stagingPath: stagingPath,
        forceCrossDevice: forceCrossDevice || stepPlan.isCrossDevice,
        onStagingStarted: (path) async {
          current = current.copyWith(
            stagingPath: path,
            status: OperationStepStatus.staging,
            updatedAtUtc: _clock().toUtc(),
          );
          await journalRepository.updateStep(current);
          await journalFaultHook?.call(
            OperationJournalBoundary.afterStepStaging,
            journal.id,
            stepPlan.stepIndex,
          );
        },
        onCopyVerified: (sha256) async {
          current = current.copyWith(
            verifiedSha256: sha256,
            status: OperationStepStatus.copiedVerified,
            updatedAtUtc: _clock().toUtc(),
          );
          await journalRepository.updateStep(current);
          await journalFaultHook?.call(
            OperationJournalBoundary.afterStepCopiedVerified,
            journal.id,
            stepPlan.stepIndex,
          );
        },
      );
    } catch (_) {
      if (logId != null) {
        await actionLogRepository.updateStatus(logId, ActionLogStatus.failed);
      }
      rethrow;
    }

    // Stage 9: Record in trash_index and finalize action_log.
    var trashIndexId = stepPlan.trashIndexId;
    try {
      if (stepPlan.kind == PipelineOperationKind.trash) {
        final retentionDays = stepPlan.retentionDays ?? defaultRetentionDays;
        final trashRow = await trashIndexRepository.insert(
          TrashIndexEntry(
            originalPath: stepPlan.sourcePath,
            holdingPath: destinationPath,
            sizeBytes: transfer.bytesTransferred,
            deletedAt: now,
            expiresAt: now.add(Duration(days: retentionDays)),
            actionLogId: logId,
          ),
        );
        trashIndexId = trashRow.id;
      } else if (stepPlan.kind == PipelineOperationKind.restore &&
          trashIndexId != null) {
        await trashIndexRepository.markRestored(trashIndexId, restoredAt: now);
      }
    } catch (_) {
      // Roll back the file move if DB persistence fails.
      try {
        await fileSystem.moveEntity(
          sourcePath: destinationPath,
          destinationPath: stepPlan.sourcePath,
          stagingPath: '${stepPlan.sourcePath}.rollback.${journal.id}',
          forceCrossDevice: forceCrossDevice || stepPlan.isCrossDevice,
        );
      } catch (_) {
        // Best-effort rollback; original DB error takes precedence.
      }
      if (logId != null) {
        await actionLogRepository.updateStatus(logId, ActionLogStatus.failed);
      }
      rethrow;
    }

    if (logId != null) {
      await actionLogRepository.updateStatus(logId, ActionLogStatus.applied);
    }

    await journalFaultHook?.call(
      OperationJournalBoundary.beforeStepCommit,
      journal.id,
      stepPlan.stepIndex,
    );

    current = current.copyWith(
      actualDestinationPath: destinationPath,
      clearStagingPath: true,
      verifiedSha256: transfer.verifiedSha256,
      bytesProcessed: transfer.bytesTransferred,
      isCrossDevice: transfer.usedCrossDeviceCopy,
      status: OperationStepStatus.committed,
      actionLogId: logId,
      trashIndexId: trashIndexId,
      updatedAtUtc: _clock().toUtc(),
    );
    await journalRepository.updateStep(current);

    await journalFaultHook?.call(
      OperationJournalBoundary.afterStepCommit,
      journal.id,
      stepPlan.stepIndex,
    );

    return (
      updatedStep: current,
      stepOutcome: OperationStepOutcome(
        stepIndex: current.stepIndex,
        sourcePath: current.sourcePath,
        destinationPath: destinationPath,
        status: OperationStepStatus.committed,
        bytesProcessed: transfer.bytesTransferred,
        actionLogId: logId,
        trashIndexId: trashIndexId,
        verifiedSha256: transfer.verifiedSha256,
      ),
    );
  }

  @override
  Future<OperationUndoResult> undoBatch(
    String operationId, {
    OperationConflictStrategy conflictStrategy = OperationConflictStrategy.fail,
  }) async {
    final journal = await journalRepository.getJournal(operationId);
    if (journal == null) {
      return OperationUndoResult(
        operationId: operationId,
        supported: false,
        revertedCount: 0,
        skippedCount: 0,
        failedCount: 0,
        indexUpdated: false,
        reason: 'Operation record not found: $operationId',
      );
    }

    if (!journal.supportsUndo || !journal.kind.supportsBatchUndo) {
      return OperationUndoResult(
        operationId: operationId,
        supported: false,
        revertedCount: 0,
        skippedCount: 0,
        failedCount: 0,
        indexUpdated: false,
        reason:
            journal.undoLimitationReason ??
            '${journal.kind.label} cannot be undone.',
      );
    }

    final steps = await journalRepository.getSteps(operationId);
    final committed = steps
        .where((s) => s.status == OperationStepStatus.committed)
        .toList(growable: false)
        .reversed;

    var reverted = 0;
    var skipped = 0;
    var failed = 0;
    var indexUpdatedAny = false;
    final failures = <String>[];

    for (final step in committed) {
      await journalFaultHook?.call(
        OperationJournalBoundary.beforeUndoStep,
        operationId,
        step.stepIndex,
      );

      final currentDest = step.actualDestinationPath ?? step.destinationPath;
      if (currentDest == null) {
        failed++;
        failures.add('Missing destination path for step ${step.stepIndex}.');
        continue;
      }

      // Never overwrite a conflicting file silently on undo.
      final origType = await fileSystem.entityType(step.sourcePath);
      if (origType != FileSystemEntityType.notFound) {
        if (conflictStrategy == OperationConflictStrategy.skip) {
          skipped++;
          continue;
        }
        failed++;
        failures.add(
          'Cannot undo ${step.sourcePath}: a file already exists there.',
        );
        continue;
      }

      try {
        final stagingPath = _buildStagingPath(
          destinationPath: step.sourcePath,
          operationId: '${operationId}_undo',
          stepIndex: step.stepIndex,
        );
        await fileSystem.moveEntity(
          sourcePath: currentDest,
          destinationPath: step.sourcePath,
          stagingPath: stagingPath,
        );

        final now = _clock().toUtc();
        if (step.actionLogId != null) {
          await actionLogRepository.updateStatus(
            step.actionLogId!,
            ActionLogStatus.undone,
            undoneAt: now,
          );
        }
        if (step.stepKind == PipelineOperationKind.trash &&
            step.trashIndexId != null) {
          await trashIndexRepository.markRestored(
            step.trashIndexId!,
            restoredAt: now,
          );
        }

        await journalRepository.updateStep(
          step.copyWith(
            status: OperationStepStatus.undone,
            updatedAtUtc: now,
          ),
        );

        final updater = indexUpdater;
        if (updater != null) {
          await updater.revertStep(
            originalKind: step.stepKind,
            originalSourcePath: step.sourcePath,
            actualDestinationPath: currentDest,
            sizeBytes: step.bytesProcessed,
          );
          indexUpdatedAny = true;
        }

        reverted++;
        await journalFaultHook?.call(
          OperationJournalBoundary.afterUndoStep,
          operationId,
          step.stepIndex,
        );
      } on OperationIoException catch (error) {
        failed++;
        failures.add(error.message);
      }
    }

    if (failed == 0 && skipped == 0) {
      await journalRepository.updateJournal(
        journal.copyWith(
          status: OperationJournalStatus.rolledBack,
          updatedAtUtc: _clock().toUtc(),
        ),
      );
    }

    return OperationUndoResult(
      operationId: operationId,
      supported: true,
      revertedCount: reverted,
      skippedCount: skipped,
      failedCount: failed,
      indexUpdated: indexUpdatedAny,
      failures: failures,
      reason: failed == 0
          ? 'Reverted $reverted item(s).'
          : 'Reverted $reverted item(s) with $failed failure(s).',
    );
  }

  @override
  Future<List<InterruptedOperationReport>>
  recoverInterruptedOperations() async {
    final unfinished = await journalRepository.listUnfinishedJournals();
    final reports = <InterruptedOperationReport>[];

    for (var journal in unfinished) {
      final now = _clock().toUtc();
      if (journal.status.isInterruptedCandidate) {
        journal = journal.copyWith(
          status: OperationJournalStatus.interrupted,
          updatedAtUtc: now,
          errorMessage:
              journal.errorMessage ??
              'Interrupted before completion (app closed or crashed).',
        );
        await journalRepository.updateJournal(journal);
      }

      final steps = await journalRepository.getSteps(journal.id);
      var committed = 0;
      var copiedVerified = 0;
      var staging = 0;
      var pending = 0;
      var failed = 0;
      var cleanedStaging = 0;

      for (final step in steps) {
        if (step.stagingPath != null) {
          final removed = await fileSystem.cleanupStagingPath(
            step.stagingPath!,
          );
          if (removed) {
            cleanedStaging++;
          }
        }

        switch (step.status) {
          case OperationStepStatus.committed:
            committed++;
          case OperationStepStatus.copiedVerified:
            final srcMissing =
                await fileSystem.entityType(step.sourcePath) ==
                FileSystemEntityType.notFound;
            final dstExists =
                step.destinationPath != null &&
                await fileSystem.entityType(step.destinationPath!) !=
                    FileSystemEntityType.notFound;
            if (srcMissing && dstExists) {
              // File move already completed on disk right before step commit.
              await journalRepository.updateStep(
                step.copyWith(
                  status: OperationStepStatus.committed,
                  actualDestinationPath: step.destinationPath,
                  clearStagingPath: true,
                  updatedAtUtc: now,
                ),
              );
              committed++;
            } else {
              copiedVerified++;
              // Reset to pending so resume re-copies cleanly from source.
              await journalRepository.updateStep(
                step.copyWith(
                  status: OperationStepStatus.pending,
                  clearStagingPath: true,
                  updatedAtUtc: now,
                ),
              );
            }
          case OperationStepStatus.staging:
          case OperationStepStatus.revalidated:
            staging++;
            await journalRepository.updateStep(
              step.copyWith(
                status: OperationStepStatus.pending,
                clearStagingPath: true,
                updatedAtUtc: now,
              ),
            );
          case OperationStepStatus.pending:
            pending++;
          case OperationStepStatus.failed:
            failed++;
          case OperationStepStatus.undone:
          case OperationStepStatus.skipped:
            break;
        }
      }

      final remainingCount = pending + staging + copiedVerified;
      final canResume = remainingCount > 0;
      final canRollback = journal.supportsUndo && committed > 0;

      reports.add(
        InterruptedOperationReport(
          operationId: journal.id,
          kind: journal.kind,
          status: journal.status,
          totalSteps: journal.totalSteps,
          committedSteps: committed,
          copiedVerifiedSteps: copiedVerified,
          stagingSteps: staging,
          pendingSteps: pending,
          failedSteps: failed,
          cleanedStagingFiles: cleanedStaging,
          canResume: canResume,
          canRollback: canRollback,
          supportsUndo: journal.supportsUndo,
          updatedAtUtc: journal.updatedAtUtc,
          summary:
              '${journal.kind.label} was interrupted: '
              '$committed/${journal.totalSteps} completed, '
              '$remainingCount remaining.',
        ),
      );
    }

    return reports;
  }

  @override
  Future<OperationExecutionResult> resumeInterruptedOperation(
    String operationId, {
    OperationExecutionControl? control,
  }) async {
    final journal = await journalRepository.getJournal(operationId);
    if (journal == null) {
      throw OperationIoException(
        code: OperationFailureCode.other,
        message: 'Interrupted operation not found: $operationId',
      );
    }
    final stepRecords = await journalRepository.getSteps(operationId);
    final planSteps = stepRecords
        .map(
          (s) => OperationStepPlan(
            stepIndex: s.stepIndex,
            kind: s.stepKind,
            sourcePath: s.sourcePath,
            destinationPath: s.destinationPath,
            expectedIdentity: s.expectedIdentity,
            sizeBytes: s.expectedSizeBytes ?? s.bytesProcessed,
            isCrossDevice: s.isCrossDevice,
            isReversible: s.isReversible,
            trashIndexId: s.trashIndexId,
          ),
        )
        .toList(growable: false);

    final plan = OperationPlan(
      operationId: journal.id,
      planVersion: journal.planVersion,
      kind: journal.kind,
      entryPoint: journal.entryPoint,
      steps: planSteps,
      createdAtUtc: journal.createdAtUtc,
      supportsUndo: journal.supportsUndo,
      undoLimitationReason: journal.undoLimitationReason,
    );

    return _runJournaledSteps(
      journal: journal,
      plan: plan,
      steps: stepRecords,
      approval: OperationApproval(
        userApproved: journal.approvalGranted,
        summary: journal.approvalSummary,
      ),
      control: control,
    );
  }

  @override
  Future<void> acknowledgeInterruptedOperation(String operationId) async {
    final journal = await journalRepository.getJournal(operationId);
    if (journal == null) {
      return;
    }
    final now = _clock().toUtc();
    await journalRepository.updateJournal(
      journal.copyWith(
        status: OperationJournalStatus.cancelled,
        updatedAtUtc: now,
        completedAtUtc: now,
      ),
    );
  }

  SafetyOperationKind _toSafetyOperation(PipelineOperationKind kind) {
    return switch (kind) {
      PipelineOperationKind.move => SafetyOperationKind.filing,
      PipelineOperationKind.rename => SafetyOperationKind.rename,
      PipelineOperationKind.trash => SafetyOperationKind.trash,
      PipelineOperationKind.restore => SafetyOperationKind.restore,
      PipelineOperationKind.purge => SafetyOperationKind.purge,
      PipelineOperationKind.packageMaintenance => SafetyOperationKind.maintenance,
    };
  }

  OperationFailureCode _mapViolationCode(SafetyViolationCode code) {
    return switch (code) {
      SafetyViolationCode.sourceMissing => OperationFailureCode.sourceMissing,
      SafetyViolationCode.identityMismatch =>
        OperationFailureCode.identityMismatch,
      SafetyViolationCode.readOnlyMode ||
      SafetyViolationCode.protectedLocation ||
      SafetyViolationCode.syncFolderWarning ||
      SafetyViolationCode.explicitApprovalRequired ||
      SafetyViolationCode.symlinkRace ||
      SafetyViolationCode.destinationOutsideRoot =>
        OperationFailureCode.safetyBlocked,
    };
  }

  OperationJournalStatus _computeFinalStatus({
    required int total,
    required int completed,
    required int failed,
    required int skipped,
  }) {
    if (failed == 0 && skipped == 0) {
      return OperationJournalStatus.completed;
    }
    if (completed == 0 && failed > 0) {
      return OperationJournalStatus.failed;
    }
    return OperationJournalStatus.partiallyCompleted;
  }

  String _allocateHoldingPath({
    required String opId,
    required int stepIndex,
    required String sourcePath,
  }) {
    final base = _baseName(sourcePath);
    final sanitizedOp = opId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final prefix = holdingDirectoryPath.endsWith('/')
        ? holdingDirectoryPath
        : '$holdingDirectoryPath/';
    return '$prefix${sanitizedOp}_${stepIndex}_$base';
  }

  String _buildStagingPath({
    required String destinationPath,
    required String operationId,
    required int stepIndex,
  }) {
    final parent = File(destinationPath).parent.path;
    final name = _baseName(destinationPath);
    final sanitizedOp = operationId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final prefix = parent.endsWith('/') ? parent : '$parent/';
    return '$prefix.staging.$sanitizedOp.$stepIndex.$name';
  }

  String _baseName(String path) {
    final normalized = path.endsWith('/') && path.length > 1
        ? path.substring(0, path.length - 1)
        : path;
    final idx = normalized.lastIndexOf('/');
    return idx < 0 ? normalized : normalized.substring(idx + 1);
  }

  bool _isPersonalPath(String path) {
    final lower = path.toLowerCase();
    const segments = <String>[
      '/documents/',
      '/pictures/',
      '/videos/',
      '/music/',
      '/desktop/',
      '/downloads/',
    ];
    for (final seg in segments) {
      if (lower.contains(seg)) {
        return true;
      }
    }
    return false;
  }
}
