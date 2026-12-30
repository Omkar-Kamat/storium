import 'dart:async';
import 'dart:collection';

import '../safety/safety_models.dart';
import '../services/protected_location_checker.dart';
import 'operation_models.dart';
import 'operation_pipeline.dart';

/// Snapshot of a scheduled operation's current state in [OperationScheduler].
class ScheduledOperationSnapshot {
  /// Creates a [ScheduledOperationSnapshot].
  const ScheduledOperationSnapshot({
    required this.operationId,
    required this.kind,
    required this.priority,
    required this.state,
    required this.supportsPause,
    required this.totalSteps,
    required this.completedSteps,
    required this.affectedPaths,
    this.bytesProcessed = 0,
    this.totalBytes = 0,
    this.currentPath,
    this.message,
  });

  /// Operation identifier.
  final String operationId;

  /// Operation kind.
  final PipelineOperationKind kind;

  /// Assigned scheduling priority.
  final OperationPriority priority;

  /// Current lifecycle state.
  final OperationLifecycleState state;

  /// Whether cooperative pause is supported (`OPS-02`).
  final bool supportsPause;

  /// Total steps in the plan.
  final int totalSteps;

  /// Completed steps so far.
  final int completedSteps;

  /// Normalized paths touched by this operation.
  final Set<String> affectedPaths;

  /// Bytes processed so far.
  final int bytesProcessed;

  /// Total logical bytes across all steps.
  final int totalBytes;

  /// Path currently being processed, if known.
  final String? currentPath;

  /// Latest plain-language status message, if any.
  final String? message;
}

/// Handle returned by [OperationScheduler.submitPlan] for observing progress
/// and requesting pause, resume, or safe-boundary cancellation (`OPS-02`).
abstract interface class ScheduledOperationHandle {
  /// Unique operation identifier.
  String get operationId;

  /// Assigned scheduling priority.
  OperationPriority get priority;

  /// Whether cooperative pause is supported for this operation.
  bool get supportsPause;

  /// Current lifecycle state.
  OperationLifecycleState get state;

  /// Live progress stream for this operation.
  Stream<OperationProgress> get progress;

  /// Future completing with the final [OperationExecutionResult].
  Future<OperationExecutionResult> get result;

  /// Requests cooperative pause at the next safe step boundary (`OPS-02`).
  /// Returns `false` if pause is not supported or the operation is terminal.
  Future<bool> pause();

  /// Resumes a paused operation.
  Future<bool> resume();

  /// Requests cancellation at the next safe step boundary (`OPS-02`).
  /// If still queued, cancels immediately without touching disk.
  Future<void> cancel();
}

/// Global operation scheduler coordinating priorities, conflict queuing,
/// cooperative pause/resume, safe-boundary cancellation, and unified
/// progress/logging (`OPS-02`, `OPS-03`, `SAF-09`, `CON-08`).
abstract interface class OperationScheduler {
  /// Broadcast stream of progress updates across all scheduled operations.
  Stream<OperationProgress> get progressStream;

  /// Broadcast stream of structured log and error events (`CON-08`).
  Stream<OperationLogEvent> get logStream;

  /// Recent structured log events (newest last, bounded).
  List<OperationLogEvent> get recentLogs;

  /// Snapshots of all currently queued or active operations.
  List<ScheduledOperationSnapshot> get activeAndQueued;

  /// Submits a prepared [OperationPlan] to the global scheduler.
  ScheduledOperationHandle submitPlan(
    OperationPlan plan, {
    required OperationApproval approval,
    OperationPriority priority = OperationPriority.userBatch,
    bool forceCrossDeviceForTest = false,
  });

  /// Requests cooperative pause for the operation with [operationId].
  /// Returns `false` if the operation is not found or does not support pause.
  Future<bool> pauseOperation(String operationId);

  /// Resumes a paused operation with [operationId].
  Future<bool> resumeOperation(String operationId);

  /// Requests safe-boundary cancellation for the operation with [operationId].
  Future<void> cancelOperation(String operationId);

  /// Releases stream controllers and cancels pending queued work.
  Future<void> dispose();
}

/// Default pure-Dart implementation of [OperationScheduler].
class DefaultOperationScheduler implements OperationScheduler {
  /// Creates a [DefaultOperationScheduler].
  DefaultOperationScheduler({
    required this.pipeline,
    this.maxConcurrentOperations = 2,
    this.maxRecentLogs = 200,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// Underlying transactional operation pipeline.
  final OperationPipeline pipeline;

  /// Maximum number of non-conflicting operations that may run concurrently.
  final int maxConcurrentOperations;

  /// Maximum number of recent log events retained in memory.
  final int maxRecentLogs;

  final DateTime Function() _clock;

  final StreamController<OperationProgress> _progressController =
      StreamController<OperationProgress>.broadcast();
  final StreamController<OperationLogEvent> _logController =
      StreamController<OperationLogEvent>.broadcast();
  final ListQueue<OperationLogEvent> _recentLogs =
      ListQueue<OperationLogEvent>();

  final List<_ScheduledEntry> _queue = <_ScheduledEntry>[];
  final Map<String, _ScheduledEntry> _active = <String, _ScheduledEntry>{};
  int _submissionSeq = 0;
  bool _disposed = false;

  @override
  Stream<OperationProgress> get progressStream => _progressController.stream;

  @override
  Stream<OperationLogEvent> get logStream => _logController.stream;

  @override
  List<OperationLogEvent> get recentLogs =>
      List<OperationLogEvent>.unmodifiable(_recentLogs);

  @override
  List<ScheduledOperationSnapshot> get activeAndQueued {
    return <_ScheduledEntry>[
      ..._active.values,
      ..._queue,
    ].map((e) => e.toSnapshot()).toList(growable: false);
  }

  @override
  Future<bool> pauseOperation(String operationId) async {
    final entry = _findEntry(operationId);
    if (entry == null) {
      return false;
    }
    return entry.pause();
  }

  @override
  Future<bool> resumeOperation(String operationId) async {
    final entry = _findEntry(operationId);
    if (entry == null) {
      return false;
    }
    return entry.resume();
  }

  @override
  Future<void> cancelOperation(String operationId) async {
    final entry = _findEntry(operationId);
    if (entry == null) {
      return;
    }
    await entry.cancel();
  }

  _ScheduledEntry? _findEntry(String operationId) {
    final active = _active[operationId];
    if (active != null) {
      return active;
    }
    for (final queued in _queue) {
      if (queued.operationId == operationId) {
        return queued;
      }
    }
    return null;
  }

  @override
  ScheduledOperationHandle submitPlan(
    OperationPlan plan, {
    required OperationApproval approval,
    OperationPriority priority = OperationPriority.userBatch,
    bool forceCrossDeviceForTest = false,
  }) {
    if (_disposed) {
      throw StateError('OperationScheduler has been disposed.');
    }

    final affectedPaths = _extractAffectedPaths(plan);
    final entry = _ScheduledEntry(
      scheduler: this,
      plan: plan,
      approval: approval,
      priority: priority,
      affectedPaths: affectedPaths,
      sequence: ++_submissionSeq,
      forceCrossDeviceForTest: forceCrossDeviceForTest,
    );

    final conflictsWithActive = _hasConflictWithActive(affectedPaths);
    _queue.add(entry);
    _sortQueue();

    final queueReason = conflictsWithActive
        ? 'Queued behind a conflicting active operation (${priority.label}).'
        : 'Queued (${priority.label}).';
    entry.emitProgress(
      OperationLifecycleState.queued,
      message: queueReason,
    );
    _emitLog(
      operationId: plan.operationId,
      kind: plan.kind,
      entryPoint: plan.entryPoint,
      severity: conflictsWithActive
          ? OperationLogSeverity.warning
          : OperationLogSeverity.info,
      state: OperationLifecycleState.queued,
      message: queueReason,
      path: plan.steps.isEmpty ? null : plan.steps.first.sourcePath,
    );

    _dispatch();
    return entry;
  }

  void _sortQueue() {
    _queue.sort((a, b) {
      final byPriority = b.priority.rank.compareTo(a.priority.rank);
      if (byPriority != 0) {
        return byPriority;
      }
      return a.sequence.compareTo(b.sequence);
    });
  }

  void _dispatch() {
    if (_disposed) {
      return;
    }
    var i = 0;
    while (i < _queue.length && _active.length < maxConcurrentOperations) {
      final candidate = _queue[i];
      if (_hasConflictWithActive(candidate.affectedPaths)) {
        i++;
        continue;
      }
      _queue.removeAt(i);
      _active[candidate.plan.operationId] = candidate;
      unawaited(_runEntry(candidate));
    }
  }

  Future<void> _runEntry(_ScheduledEntry entry) async {
    final plan = entry.plan;
    try {
      final result = await pipeline.executePlan(
        plan,
        approval: entry.approval,
        forceCrossDeviceForTest: entry.forceCrossDeviceForTest,
        control: OperationExecutionControl(
          priority: entry.priority,
          isCancellationRequested: () => entry.cancelRequested,
          waitIfPaused: entry.waitIfPaused,
          onProgress: (progress) {
            entry.updateFromProgress(progress);
          },
        ),
      );

      final severity = switch (result.status) {
        OperationJournalStatus.completed => OperationLogSeverity.info,
        OperationJournalStatus.partiallyCompleted ||
        OperationJournalStatus.cancelled => OperationLogSeverity.warning,
        _ => OperationLogSeverity.error,
      };
      _emitLog(
        operationId: plan.operationId,
        kind: plan.kind,
        entryPoint: plan.entryPoint,
        severity: severity,
        state: entry.state,
        message: result.errorMessage ??
            '${plan.kind.label}: ${result.completedCount}/${plan.steps.length} completed.',
        failureCode: result.stepOutcomes
            .where((s) => s.failureCode != null)
            .map((s) => s.failureCode)
            .firstOrNull,
      );

      entry.complete(result);
    } catch (error, stackTrace) {
      _emitLog(
        operationId: plan.operationId,
        kind: plan.kind,
        entryPoint: plan.entryPoint,
        severity: OperationLogSeverity.error,
        state: OperationLifecycleState.failed,
        message: error.toString(),
      );
      entry.completeError(error, stackTrace);
    } finally {
      _active.remove(plan.operationId);
      _dispatch();
    }
  }

  bool _hasConflictWithActive(Set<String> candidatePaths) {
    if (candidatePaths.isEmpty) {
      return false;
    }
    for (final active in _active.values) {
      if (_pathsConflict(candidatePaths, active.affectedPaths)) {
        return true;
      }
    }
    return false;
  }

  static bool _pathsConflict(Set<String> a, Set<String> b) {
    for (final pathA in a) {
      for (final pathB in b) {
        if (pathA == pathB) {
          return true;
        }
        if (pathA == '/' || pathB == '/') {
          return true;
        }
        if (pathB.startsWith('$pathA/') || pathA.startsWith('$pathB/')) {
          return true;
        }
      }
    }
    return false;
  }

  static Set<String> _extractAffectedPaths(OperationPlan plan) {
    final paths = <String>{};
    for (final step in plan.steps) {
      paths.add(ProtectedLocationChecker.normalizePath(step.sourcePath));
      if (step.destinationPath != null) {
        paths.add(
          ProtectedLocationChecker.normalizePath(step.destinationPath!),
        );
      }
    }
    return paths;
  }

  void _emitLog({
    required String operationId,
    required PipelineOperationKind kind,
    required SafetyEntryPoint entryPoint,
    required OperationLogSeverity severity,
    required OperationLifecycleState state,
    required String message,
    OperationFailureCode? failureCode,
    String? path,
  }) {
    if (_disposed) {
      return;
    }
    final event = OperationLogEvent(
      operationId: operationId,
      kind: kind,
      entryPoint: entryPoint,
      severity: severity,
      state: state,
      message: message,
      timestampUtc: _clock().toUtc(),
      failureCode: failureCode,
      path: path,
    );
    _recentLogs.addLast(event);
    while (_recentLogs.length > maxRecentLogs) {
      _recentLogs.removeFirst();
    }
    if (!_logController.isClosed) {
      _logController.add(event);
    }
  }

  void _cancelQueued(_ScheduledEntry entry) {
    final removed = _queue.remove(entry);
    if (!removed) {
      return;
    }
    final totalBytes = entry.plan.steps.fold<int>(
      0,
      (sum, s) => sum + s.sizeBytes,
    );
    final outcomes = entry.plan.steps
        .map(
          (step) => OperationStepOutcome(
            stepIndex: step.stepIndex,
            sourcePath: step.sourcePath,
            status: OperationStepStatus.skipped,
            failureCode: OperationFailureCode.cancelled,
            errorMessage: 'Cancelled while queued.',
          ),
        )
        .toList(growable: false);
    entry.emitProgress(
      OperationLifecycleState.cancelled,
      skippedSteps: outcomes.length,
      message: 'Cancelled while queued.',
    );
    _emitLog(
      operationId: entry.plan.operationId,
      kind: entry.plan.kind,
      entryPoint: entry.plan.entryPoint,
      severity: OperationLogSeverity.warning,
      state: OperationLifecycleState.cancelled,
      message: 'Cancelled while queued.',
    );
    entry.complete(
      OperationExecutionResult(
        operationId: entry.plan.operationId,
        kind: entry.plan.kind,
        status: OperationJournalStatus.cancelled,
        stepOutcomes: outcomes,
        completedCount: 0,
        failedCount: 0,
        skippedCount: outcomes.length,
        supportsUndo: entry.plan.supportsUndo,
        undoLimitationReason: entry.plan.undoLimitationReason,
        potentialSavingsBytes:
            entry.plan.kind == PipelineOperationKind.trash ? totalBytes : 0,
        heldInRecoveryBytes: 0,
        actuallyReclaimedBytes: 0,
        indexUpdated: false,
      ),
    );
  }

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    final queuedCopy = List<_ScheduledEntry>.from(_queue);
    for (final entry in queuedCopy) {
      _cancelQueued(entry);
    }
    for (final active in _active.values) {
      unawaited(active.cancel());
    }
    await _progressController.close();
    await _logController.close();
  }
}

class _ScheduledEntry implements ScheduledOperationHandle {
  _ScheduledEntry({
    required this.scheduler,
    required this.plan,
    required this.approval,
    required this.priority,
    required this.affectedPaths,
    required this.sequence,
    required this.forceCrossDeviceForTest,
  });

  final DefaultOperationScheduler scheduler;
  final OperationPlan plan;
  @override
  final OperationPriority priority;
  final OperationApproval approval;
  final Set<String> affectedPaths;
  final int sequence;
  final bool forceCrossDeviceForTest;

  final StreamController<OperationProgress> _progressController =
      StreamController<OperationProgress>.broadcast();
  final Completer<OperationExecutionResult> _resultCompleter =
      Completer<OperationExecutionResult>();

  OperationLifecycleState _state = OperationLifecycleState.queued;
  int _completedSteps = 0;
  int _failedSteps = 0;
  int _skippedSteps = 0;
  int _bytesProcessed = 0;
  int _heldBytes = 0;
  int _reclaimedBytes = 0;
  String? _lastCurrentPath;
  String? _lastMessage;
  bool _pauseRequested = false;
  bool cancelRequested = false;
  Completer<void>? _resumeCompleter;

  @override
  String get operationId => plan.operationId;

  @override
  bool get supportsPause => plan.kind.supportsPause;

  @override
  OperationLifecycleState get state => _state;

  @override
  Stream<OperationProgress> get progress => _progressController.stream;

  @override
  Future<OperationExecutionResult> get result => _resultCompleter.future;

  Future<void> waitIfPaused() async {
    if (!_pauseRequested || cancelRequested) {
      return;
    }
    _state = OperationLifecycleState.paused;
    emitProgress(
      OperationLifecycleState.paused,
      message: 'Paused at safe boundary.',
    );
    scheduler._emitLog(
      operationId: plan.operationId,
      kind: plan.kind,
      entryPoint: plan.entryPoint,
      severity: OperationLogSeverity.info,
      state: OperationLifecycleState.paused,
      message: 'Paused at safe boundary.',
    );
    final gate = _resumeCompleter ??= Completer<void>();
    await gate.future;
  }

  @override
  Future<bool> pause() async {
    if (!supportsPause || _state.isTerminal || cancelRequested) {
      return false;
    }
    if (_state == OperationLifecycleState.queued) {
      // Cannot pause an unstarted queued operation; it hasn't started yet.
      return false;
    }
    _pauseRequested = true;
    return true;
  }

  @override
  Future<bool> resume() async {
    if (!_pauseRequested || _state.isTerminal) {
      return false;
    }
    _pauseRequested = false;
    if (_resumeCompleter != null && !_resumeCompleter!.isCompleted) {
      _resumeCompleter!.complete();
    }
    _resumeCompleter = null;
    if (_state == OperationLifecycleState.paused) {
      _state = OperationLifecycleState.running;
      emitProgress(OperationLifecycleState.running, message: 'Resumed.');
      scheduler._emitLog(
        operationId: plan.operationId,
        kind: plan.kind,
        entryPoint: plan.entryPoint,
        severity: OperationLogSeverity.info,
        state: OperationLifecycleState.running,
        message: 'Resumed.',
      );
    }
    return true;
  }

  @override
  Future<void> cancel() async {
    if (_state.isTerminal) {
      return;
    }
    cancelRequested = true;
    _pauseRequested = false;
    if (_resumeCompleter != null && !_resumeCompleter!.isCompleted) {
      _resumeCompleter!.complete();
    }
    _resumeCompleter = null;
    if (_state == OperationLifecycleState.queued) {
      scheduler._cancelQueued(this);
    }
  }

  void updateFromProgress(OperationProgress progress) {
    _state = progress.state;
    _completedSteps = progress.completedSteps;
    _failedSteps = progress.failedSteps;
    _skippedSteps = progress.skippedSteps;
    _bytesProcessed = progress.bytesProcessed;
    _heldBytes = progress.heldInRecoveryBytes;
    _reclaimedBytes = progress.actuallyReclaimedBytes;
    _lastCurrentPath = progress.currentSourcePath ?? _lastCurrentPath;
    _lastMessage = progress.message ?? progress.errorMessage ?? _lastMessage;
    if (!_progressController.isClosed) {
      _progressController.add(progress);
    }
    if (!scheduler._disposed && !scheduler._progressController.isClosed) {
      scheduler._progressController.add(progress);
    }
  }

  void emitProgress(
    OperationLifecycleState state, {
    int? skippedSteps,
    String? message,
  }) {
    _state = state;
    if (message != null) {
      _lastMessage = message;
    }
    if (skippedSteps != null) {
      _skippedSteps = skippedSteps;
    }
    final totalBytes = plan.steps.fold<int>(0, (sum, s) => sum + s.sizeBytes);
    final snapshot = OperationProgress(
      operationId: plan.operationId,
      kind: plan.kind,
      entryPoint: plan.entryPoint,
      priority: priority,
      state: state,
      completedSteps: _completedSteps,
      totalSteps: plan.steps.length,
      failedSteps: _failedSteps,
      skippedSteps: _skippedSteps,
      bytesProcessed: _bytesProcessed,
      totalBytes: totalBytes,
      potentialSavingsBytes:
          plan.kind == PipelineOperationKind.trash ? totalBytes : 0,
      heldInRecoveryBytes: _heldBytes,
      actuallyReclaimedBytes: _reclaimedBytes,
      supportsPause: supportsPause,
      timestampUtc: scheduler._clock().toUtc(),
      message: message,
    );
    if (!_progressController.isClosed) {
      _progressController.add(snapshot);
    }
    if (!scheduler._disposed && !scheduler._progressController.isClosed) {
      scheduler._progressController.add(snapshot);
    }
  }

  void complete(OperationExecutionResult result) {
    _state = switch (result.status) {
      OperationJournalStatus.completed => OperationLifecycleState.completed,
      OperationJournalStatus.partiallyCompleted =>
        OperationLifecycleState.partiallyCompleted,
      OperationJournalStatus.cancelled => OperationLifecycleState.cancelled,
      _ => OperationLifecycleState.failed,
    };
    if (!_resultCompleter.isCompleted) {
      _resultCompleter.complete(result);
    }
    unawaited(_progressController.close());
  }

  void completeError(Object error, StackTrace stackTrace) {
    _state = OperationLifecycleState.failed;
    if (!_resultCompleter.isCompleted) {
      _resultCompleter.completeError(error, stackTrace);
    }
    unawaited(_progressController.close());
  }

  ScheduledOperationSnapshot toSnapshot() {
    final totalBytes = plan.steps.fold<int>(0, (sum, s) => sum + s.sizeBytes);
    return ScheduledOperationSnapshot(
      operationId: plan.operationId,
      kind: plan.kind,
      priority: priority,
      state: _state,
      supportsPause: supportsPause,
      totalSteps: plan.steps.length,
      completedSteps: _completedSteps,
      affectedPaths: affectedPaths,
      bytesProcessed: _bytesProcessed,
      totalBytes: totalBytes,
      currentPath: _lastCurrentPath,
      message: _lastMessage,
    );
  }
}
