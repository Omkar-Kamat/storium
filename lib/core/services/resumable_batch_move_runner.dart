import 'dart:async';
import 'dart:io';

import 'operation_journal_service.dart';
import 'operation_recovery_models.dart';
import 'safe_file_mover.dart';

/// Progress snapshot emitted by [ResumableBatchMoveSession].
class BatchMoveProgress {
  /// Creates a [BatchMoveProgress].
  const BatchMoveProgress({
    required this.operationId,
    required this.status,
    required this.completedCount,
    required this.skippedCount,
    required this.failedCount,
    required this.totalCount,
    this.currentPath,
    this.message,
  });

  /// Operation identifier in [OperationJournalService].
  final String operationId;

  /// Current lifecycle status.
  final LongOperationStatus status;

  /// Number of items moved so far.
  final int completedCount;

  /// Number of items skipped because they disappeared before their turn.
  final int skippedCount;

  /// Number of items that failed.
  final int failedCount;

  /// Total items in the batch.
  final int totalCount;

  /// Path currently being processed, if any.
  final String? currentPath;

  /// Optional status or pause reason message.
  final String? message;
}

/// Active handle for a running or paused resumable batch move operation.
class ResumableBatchMoveSession {
  ResumableBatchMoveSession._({
    required LongOperationRecord initialRecord,
    required this._journalService,
    required this._safeFileMover,
    required this._clock,
    required this._sleepJumpThreshold,
    required this._actionType,
  }) : _record = initialRecord {
    _run();
  }

  final OperationJournalService _journalService;
  final SafeFileMover _safeFileMover;
  final DateTime Function() _clock;
  final Duration _sleepJumpThreshold;
  final String _actionType;

  final StreamController<BatchMoveProgress> _progressController =
      StreamController<BatchMoveProgress>.broadcast();
  final Completer<LongOperationRecord> _resultCompleter =
      Completer<LongOperationRecord>();

  LongOperationRecord _record;
  bool _pauseRequested = false;
  bool _cancelRequested = false;
  Completer<void>? _resumeSignal;
  Completer<void>? _pausedAckSignal;

  /// Stream of live progress updates.
  Stream<BatchMoveProgress> get progress => _progressController.stream;

  /// Future resolving to the final [LongOperationRecord] when the session
  /// finishes, pauses for app close, cancels, or fails.
  Future<LongOperationRecord> get result => _resultCompleter.future;

  /// Latest persisted [LongOperationRecord].
  LongOperationRecord get currentRecord => _record;

  /// Whether the session is currently paused.
  bool get isPaused => _record.status == LongOperationStatus.paused;

  /// Pauses the batch after the current item completes and persists state.
  Future<void> pause() async {
    if (_cancelRequested ||
        _record.status == LongOperationStatus.paused ||
        _resultCompleter.isCompleted) {
      return;
    }
    _pauseRequested = true;
    final ack = _pausedAckSignal ??= Completer<void>();
    await Future.any<void>(<Future<void>>[
      ack.future,
      _resultCompleter.future.then((_) {}),
    ]);
  }

  /// Resumes a paused batch (either in-memory or from disk).
  Future<void> resume() async {
    if (_cancelRequested) {
      return;
    }
    _pauseRequested = false;
    final signal = _resumeSignal;
    if (signal != null && !signal.isCompleted) {
      signal.complete();
    }
  }

  /// Cancels the batch cleanly without rolling back already-moved items.
  Future<void> cancel() async {
    _cancelRequested = true;
    _pauseRequested = false;
    final signal = _resumeSignal;
    if (signal != null && !signal.isCompleted) {
      signal.complete();
    }
  }

  Future<void> _run() async {
    try {
      _record = _record.copyWith(
        status: LongOperationStatus.running,
        updatedAtUtc: _clock().toUtc(),
        clearError: true,
      );
      await _journalService.saveRecord(_record);
      _emitProgress();

      var lastTickUtc = _clock().toUtc();
      final items = List<LongOperationItemState>.from(_record.items);

      for (var i = _record.currentIndex; i < items.length; i++) {
        // Handle pause/cancel between items.
        if (_cancelRequested) {
          await _finishCancelled(items, i);
          return;
        }
        if (_pauseRequested) {
          final shouldContinue = await _waitWhilePaused(items, i);
          if (!shouldContinue) {
            return;
          }
          lastTickUtc = _clock().toUtc();
        }

        final item = items[i];
        if (item.status == LongOperationItemStatus.completed ||
            item.status == LongOperationItemStatus.skipped) {
          continue;
        }

        // Detect laptop sleep / long suspend via wall-clock jump.
        final nowUtc = _clock().toUtc();
        if (nowUtc.difference(lastTickUtc) > _sleepJumpThreshold) {
          final destAccessible = await _verifyDestinationAccessible(
            item.destinationDir,
          );
          if (!destAccessible) {
            await _pauseWithError(
              items,
              i,
              'Destination folder is unavailable after sleep. '
              'Reconnect the drive and resume.',
            );
            final shouldContinue = await _waitWhilePaused(items, i);
            if (!shouldContinue) {
              return;
            }
          }
        }
        lastTickUtc = nowUtc;

        _emitProgress(currentPath: item.sourcePath);

        try {
          final moveRecord = await _safeFileMover.moveFile(
            sourcePath: item.sourcePath,
            destinationDir: item.destinationDir,
            actionType: _actionType,
            expectedSizeBytes: item.expectedSizeBytes,
            expectedModifiedMs: item.expectedModifiedMs,
          );
          items[i] = item.copyWith(
            status: LongOperationItemStatus.completed,
            actualDestinationPath: moveRecord.destinationPath,
            actionLogId: moveRecord.actionLogId,
            clearError: true,
          );
          _record = _record.copyWith(
            items: items,
            currentIndex: i + 1,
            updatedAtUtc: _clock().toUtc(),
          );
          await _journalService.saveRecord(_record);
          _emitProgress(currentPath: item.sourcePath);
        } on SafeMoveException catch (error) {
          if (error.reason == SafeMoveFailureReason.sourceMissing) {
            // File disappeared before its turn: skip cleanly and continue.
            items[i] = item.copyWith(
              status: LongOperationItemStatus.skipped,
              errorMessage: error.message,
            );
            _record = _record.copyWith(
              items: items,
              currentIndex: i + 1,
              updatedAtUtc: _clock().toUtc(),
            );
            await _journalService.saveRecord(_record);
            _emitProgress(currentPath: item.sourcePath);
            continue;
          }

          if (error.reason == SafeMoveFailureReason.diskFull ||
              error.reason == SafeMoveFailureReason.permissionDenied ||
              error.reason == SafeMoveFailureReason.fileChanged ||
              error.reason == SafeMoveFailureReason.destinationUnavailable) {
            items[i] = item.copyWith(
              status: LongOperationItemStatus.failed,
              errorMessage: error.message,
            );
            await _pauseWithError(items, i, error.message);
            final shouldContinue = await _waitWhilePaused(items, i);
            if (!shouldContinue) {
              return;
            }
            // Retry or advance if resumed.
            i--;
            continue;
          }

          items[i] = item.copyWith(
            status: LongOperationItemStatus.failed,
            errorMessage: error.message,
          );
          _record = _record.copyWith(
            status: LongOperationStatus.failed,
            items: items,
            currentIndex: i,
            updatedAtUtc: _clock().toUtc(),
            errorMessage: error.message,
          );
          await _journalService.saveRecord(_record);
          _emitProgress(message: error.message);
          _complete(_record);
          return;
        }
      }

      _record = _record.copyWith(
        status: LongOperationStatus.completed,
        items: items,
        currentIndex: items.length,
        updatedAtUtc: _clock().toUtc(),
        clearError: true,
      );
      await _journalService.saveRecord(_record);
      _emitProgress();
      _complete(_record);
    } catch (error) {
      _record = _record.copyWith(
        status: LongOperationStatus.failed,
        updatedAtUtc: _clock().toUtc(),
        errorMessage: error.toString(),
      );
      await _journalService.saveRecord(_record);
      _emitProgress(message: error.toString());
      _complete(_record);
    }
  }

  Future<bool> _waitWhilePaused(
    List<LongOperationItemState> items,
    int index,
  ) async {
    if (_record.status != LongOperationStatus.paused) {
      _record = _record.copyWith(
        status: LongOperationStatus.paused,
        items: items,
        currentIndex: index,
        updatedAtUtc: _clock().toUtc(),
      );
      await _journalService.saveRecord(_record);
      _emitProgress();
    }
    final ack = _pausedAckSignal;
    if (ack != null && !ack.isCompleted) {
      ack.complete();
    }
    _pausedAckSignal = null;

    final signal = Completer<void>();
    _resumeSignal = signal;
    await signal.future;
    _resumeSignal = null;

    if (_cancelRequested) {
      await _finishCancelled(items, index);
      return false;
    }

    _record = _record.copyWith(
      status: LongOperationStatus.running,
      updatedAtUtc: _clock().toUtc(),
      clearError: true,
    );
    await _journalService.saveRecord(_record);
    _emitProgress();
    return true;
  }

  Future<void> _pauseWithError(
    List<LongOperationItemState> items,
    int index,
    String message,
  ) async {
    _pauseRequested = true;
    _record = _record.copyWith(
      status: LongOperationStatus.paused,
      items: items,
      currentIndex: index,
      updatedAtUtc: _clock().toUtc(),
      errorMessage: message,
    );
    await _journalService.saveRecord(_record);
    _emitProgress(message: message);
  }

  Future<void> _finishCancelled(
    List<LongOperationItemState> items,
    int index,
  ) async {
    _record = _record.copyWith(
      status: LongOperationStatus.cancelled,
      items: items,
      currentIndex: index,
      updatedAtUtc: _clock().toUtc(),
    );
    await _journalService.saveRecord(_record);
    _emitProgress();
    _complete(_record);
  }

  Future<bool> _verifyDestinationAccessible(String destinationDir) async {
    try {
      final dir = Directory(destinationDir);
      if (await dir.exists()) {
        return true;
      }
      await dir.create(recursive: true);
      return await dir.exists();
    } on FileSystemException {
      return false;
    }
  }

  void _emitProgress({String? currentPath, String? message}) {
    if (_progressController.isClosed) {
      return;
    }
    _progressController.add(
      BatchMoveProgress(
        operationId: _record.id,
        status: _record.status,
        completedCount: _record.completedCount,
        skippedCount: _record.skippedCount,
        failedCount: _record.items
            .where((i) => i.status == LongOperationItemStatus.failed)
            .length,
        totalCount: _record.items.length,
        currentPath: currentPath,
        message: message ?? _record.errorMessage,
      ),
    );
  }

  void _complete(LongOperationRecord record) {
    if (!_resultCompleter.isCompleted) {
      _resultCompleter.complete(record);
    }
    unawaited(_progressController.close());
  }
}

/// Pure-Dart runner for starting and resuming interruptible batch file moves.
class ResumableBatchMoveRunner {
  /// Creates a [ResumableBatchMoveRunner].
  ResumableBatchMoveRunner({
    required this.journalService,
    required this.safeFileMover,
    DateTime Function()? clock,
    this.sleepJumpThreshold = const Duration(seconds: 30),
  }) : _clock = clock ?? DateTime.now;

  /// Persistent operation journal.
  final OperationJournalService journalService;

  /// Safe file mover used for each item.
  final SafeFileMover safeFileMover;

  final DateTime Function() _clock;

  /// Wall-clock jump threshold treated as a potential laptop sleep/wake event.
  final Duration sleepJumpThreshold;

  /// Queues and starts a new resumable batch move operation.
  Future<ResumableBatchMoveSession> startBatch({
    required String title,
    required List<String> sourcePaths,
    required String destinationDir,
    LongOperationKind kind = LongOperationKind.batchMove,
    String actionType = 'move_file',
  }) async {
    final now = _clock().toUtc();
    final items = <LongOperationItemState>[];
    for (final path in sourcePaths) {
      int? sizeBytes;
      int? modifiedMs;
      try {
        final stat = await File(path).stat();
        if (stat.type == FileSystemEntityType.file) {
          sizeBytes = stat.size;
          modifiedMs = stat.modified.toUtc().millisecondsSinceEpoch;
        }
      } on FileSystemException {
        // Handled cleanly when the item is reached.
      }
      items.add(
        LongOperationItemState(
          sourcePath: path,
          destinationDir: destinationDir,
          expectedSizeBytes: sizeBytes,
          expectedModifiedMs: modifiedMs,
        ),
      );
    }

    final record = LongOperationRecord(
      id: 'op_${now.microsecondsSinceEpoch}',
      kind: kind,
      title: title,
      status: LongOperationStatus.running,
      rootOrTarget: destinationDir,
      items: items,
      currentIndex: 0,
      createdAtUtc: now,
      updatedAtUtc: now,
    );
    await journalService.saveRecord(record);

    return ResumableBatchMoveSession._(
      initialRecord: record,
      journalService: journalService,
      safeFileMover: safeFileMover,
      clock: _clock,
      sleepJumpThreshold: sleepJumpThreshold,
      actionType: actionType,
    );
  }

  /// Resumes a previously paused or interrupted [record].
  Future<ResumableBatchMoveSession> resumeBatch(
    LongOperationRecord record, {
    String actionType = 'move_file',
  }) async {
    // Reset any failed item at currentIndex back to pending so it can retry.
    final updatedItems = List<LongOperationItemState>.from(record.items);
    if (record.currentIndex >= 0 && record.currentIndex < updatedItems.length) {
      final current = updatedItems[record.currentIndex];
      if (current.status == LongOperationItemStatus.failed) {
        updatedItems[record.currentIndex] = current.copyWith(
          status: LongOperationItemStatus.pending,
          clearError: true,
        );
      }
    }
    final resumed = record.copyWith(
      items: updatedItems,
      status: LongOperationStatus.running,
      updatedAtUtc: _clock().toUtc(),
      clearError: true,
    );
    await journalService.saveRecord(resumed);

    return ResumableBatchMoveSession._(
      initialRecord: resumed,
      journalService: journalService,
      safeFileMover: safeFileMover,
      clock: _clock,
      sleepJumpThreshold: sleepJumpThreshold,
      actionType: actionType,
    );
  }
}
