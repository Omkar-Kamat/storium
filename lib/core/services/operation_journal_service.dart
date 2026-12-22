import 'dart:convert';
import 'dart:io';

import '../database/models/action_log_entry.dart';
import '../database/repositories/action_log_repository.dart';
import 'operation_recovery_models.dart';
import 'safe_file_mover.dart';
import 'safe_trash_service.dart';
import 'settings_service.dart';

/// Contract for persisting long-running operation state, detecting unfinished
/// operations on startup, and rolling back or discarding them using `action_log`.
abstract interface class OperationJournalService {
  /// Settings key storing persisted [LongOperationRecord]s.
  static const String journalSettingsKey = 'v2_long_operations_journal';

  /// Synthetic ID used when an interrupted storage scan checkpoint is detected.
  static const String interruptedScanId = '__interrupted_storage_scan__';

  /// Synthetic ID used when an unfinished File Inbox review session is detected.
  static const String unfinishedReviewSessionId = '__unfinished_review_session__';

  /// Synthetic ID used when orphaned `pending` `action_log` entries are found.
  static const String orphanedPendingLogId = '__orphaned_pending_actions__';

  /// Saves or updates [record] in the persistent journal.
  Future<void> saveRecord(LongOperationRecord record);

  /// Loads a single [LongOperationRecord] by [id], or `null` if not found.
  Future<LongOperationRecord?> getRecord(String id);

  /// Returns all persisted [LongOperationRecord]s, newest-first.
  Future<List<LongOperationRecord>> listRecords();

  /// Detects all unfinished operations (batch moves/trash/restore, interrupted
  /// storage scans, unfinished review sessions, and orphaned `pending` actions).
  ///
  /// Any batch operation still marked `running` from a previous run is
  /// transitioned to `interrupted` and any orphaned `.staging.*` temp files
  /// in its destination folders are cleaned up.
  Future<List<UnfinishedOperationSummary>> detectUnfinishedOperations();

  /// Rolls back completed actions of [operationId] in reverse order using
  /// `action_log` and marks the operation as [LongOperationStatus.rolledBack].
  Future<OperationRollbackResult> rollbackOperation(String operationId);

  /// Marks [operationId] as [LongOperationStatus.cancelled] (or clears its
  /// checkpoint for scans/review sessions) without reverting completed moves.
  Future<void> discardOperation(String operationId);

  /// Prunes old finished (`completed`, `cancelled`, `rolledBack`) records,
  /// keeping at most [keepRecent] finished records.
  Future<void> pruneFinished({int keepRecent = 20});
}

/// [SettingsService]- and `action_log`-backed implementation of
/// [OperationJournalService].
class SettingsOperationJournalService implements OperationJournalService {
  /// Creates a [SettingsOperationJournalService].
  SettingsOperationJournalService({
    required this.settingsService,
    required this.actionLogRepository,
    required this.safeFileMover,
    this.safeTrashService,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  static const String _scanCheckpointKey = 'dashboard_scan_checkpoint';
  static const String _reviewSessionKey = 'v2_inbox_swipe_session';

  /// Persistent settings store.
  final SettingsService settingsService;

  /// Action log repository used for rollback and orphaned pending detection.
  final ActionLogRepository actionLogRepository;

  /// Safe file mover used to undo completed file moves.
  final SafeFileMover safeFileMover;

  /// Optional Safe Trash service used to undo completed Recovery moves.
  final SafeTrashService? safeTrashService;

  final DateTime Function() _clock;

  @override
  Future<void> saveRecord(LongOperationRecord record) async {
    final records = await _loadAllMutable();
    final idx = records.indexWhere((r) => r.id == record.id);
    if (idx >= 0) {
      records[idx] = record;
    } else {
      records.insert(0, record);
    }
    await _saveAll(records);
  }

  @override
  Future<LongOperationRecord?> getRecord(String id) async {
    final records = await listRecords();
    for (final record in records) {
      if (record.id == id) {
        return record;
      }
    }
    return null;
  }

  @override
  Future<List<LongOperationRecord>> listRecords() async {
    final records = await _loadAllMutable();
    records.sort((a, b) => b.updatedAtUtc.compareTo(a.updatedAtUtc));
    return List<LongOperationRecord>.unmodifiable(records);
  }

  @override
  Future<List<UnfinishedOperationSummary>> detectUnfinishedOperations() async {
    final summaries = <UnfinishedOperationSummary>[];
    final records = await _loadAllMutable();
    var journalDirty = false;

    for (var i = 0; i < records.length; i++) {
      var record = records[i];
      if (!record.status.isUnfinished) {
        continue;
      }
      if (record.status == LongOperationStatus.running) {
        record = record.copyWith(
          status: LongOperationStatus.interrupted,
          updatedAtUtc: _clock().toUtc(),
          errorMessage: record.errorMessage ??
              'Interrupted before completion (app closed or power lost).',
        );
        records[i] = record;
        journalDirty = true;
      }

      // Clean up any orphaned .staging.* files in destination directories.
      final destDirs = record.items.map((item) => item.destinationDir).toSet();
      for (final dir in destDirs) {
        await safeFileMover.cleanupOrphanedStagingFiles(dir);
      }

      final completed = record.completedCount;
      final total = record.items.length;
      final statusLabel = switch (record.status) {
        LongOperationStatus.paused => 'Paused',
        LongOperationStatus.interrupted => 'Interrupted',
        _ => 'In progress',
      };
      summaries.add(
        UnfinishedOperationSummary(
          id: record.id,
          kind: record.kind,
          title: record.title,
          description:
              '$statusLabel — $completed of $total ${total == 1 ? 'item' : 'items'} completed.'
              '${record.errorMessage != null ? ' ${record.errorMessage}' : ''}',
          canResume: record.remainingCount > 0 ||
              record.items.any(
                (item) => item.status == LongOperationItemStatus.failed,
              ),
          canRollBack: record.canRollBack,
          completedCount: completed,
          totalCount: total,
          rootOrTarget: record.rootOrTarget,
          updatedAtUtc: record.updatedAtUtc,
          errorMessage: record.errorMessage,
        ),
      );
    }

    if (journalDirty) {
      await _saveAll(records);
    }

    // Check for an interrupted storage scan checkpoint.
    final scanSummary = await _detectInterruptedScan();
    if (scanSummary != null) {
      summaries.add(scanSummary);
    }

    // Check for an unfinished File Inbox review session.
    final reviewSummary = await _detectUnfinishedReviewSession();
    if (reviewSummary != null) {
      summaries.add(reviewSummary);
    }

    // Check for orphaned pending action_log entries (e.g., power loss mid-move).
    final orphanedPending = await actionLogRepository.getRecent(
      status: ActionLogStatus.pending,
    );
    if (orphanedPending.isNotEmpty) {
      for (final entry in orphanedPending) {
        final dest = entry.destinationPath;
        if (dest != null && dest.isNotEmpty) {
          final idx = dest.lastIndexOf(Platform.pathSeparator);
          if (idx > 0) {
            await safeFileMover.cleanupOrphanedStagingFiles(
              dest.substring(0, idx),
            );
          }
        }
      }
      summaries.add(
        UnfinishedOperationSummary(
          id: OperationJournalService.orphanedPendingLogId,
          kind: LongOperationKind.batchMove,
          title: 'Incomplete file action',
          description:
              '${orphanedPending.length} file ${orphanedPending.length == 1 ? 'action was' : 'actions were'} '
              'interrupted mid-flight before finishing.',
          canResume: false,
          canRollBack: true,
          totalCount: orphanedPending.length,
          updatedAtUtc: orphanedPending.first.createdAt,
        ),
      );
    }

    return List<UnfinishedOperationSummary>.unmodifiable(summaries);
  }

  @override
  Future<OperationRollbackResult> rollbackOperation(String operationId) async {
    if (operationId == OperationJournalService.interruptedScanId ||
        operationId == OperationJournalService.unfinishedReviewSessionId) {
      await discardOperation(operationId);
      return const OperationRollbackResult(revertedCount: 0);
    }

    if (operationId == OperationJournalService.orphanedPendingLogId) {
      return _rollbackOrphanedPending();
    }

    final records = await _loadAllMutable();
    final idx = records.indexWhere((r) => r.id == operationId);
    if (idx < 0) {
      return const OperationRollbackResult(revertedCount: 0);
    }

    final record = records[idx];
    var reverted = 0;
    var failed = 0;
    final warnings = <String>[];

    // Roll back completed items in reverse order.
    final updatedItems = List<LongOperationItemState>.from(record.items);
    for (var i = updatedItems.length - 1; i >= 0; i--) {
      final item = updatedItems[i];
      if (item.status != LongOperationItemStatus.completed) {
        continue;
      }
      final logId = item.actionLogId;
      if (logId == null || logId <= 0) {
        continue;
      }

      try {
        final logEntry = await actionLogRepository.getById(logId);
        if (logEntry == null || logEntry.status == ActionLogStatus.undone) {
          continue;
        }
        if (record.kind == LongOperationKind.batchRecovery) {
          final trashService = safeTrashService;
          if (trashService != null) {
            final active = await trashService.listActive();
            final matching = active.where((t) => t.actionLogId == logId);
            if (matching.isNotEmpty) {
              await trashService.restore(matching.first);
              reverted++;
              continue;
            }
          }
          // Fallback: if destinationPath is present and file exists, move back.
          if (logEntry.destinationPath != null &&
              await File(logEntry.destinationPath!).exists()) {
            await safeFileMover.undoMove(
              SafeMoveRecord(
                originalPath: logEntry.targetPath,
                destinationPath: logEntry.destinationPath!,
                sizeBytes: item.expectedSizeBytes ?? 0,
                actionLogId: logId,
              ),
            );
            reverted++;
          }
        } else {
          final destPath = item.actualDestinationPath ?? logEntry.destinationPath;
          if (destPath == null || destPath.isEmpty) {
            failed++;
            warnings.add('Missing destination path for ${item.sourcePath}');
            continue;
          }
          await safeFileMover.undoMove(
            SafeMoveRecord(
              originalPath: logEntry.targetPath,
              destinationPath: destPath,
              sizeBytes: item.expectedSizeBytes ?? 0,
              actionLogId: logId,
            ),
          );
          reverted++;
        }
      } catch (error) {
        failed++;
        warnings.add('Could not roll back ${item.sourcePath}: $error');
      }
    }

    records[idx] = record.copyWith(
      status: LongOperationStatus.rolledBack,
      items: updatedItems,
      updatedAtUtc: _clock().toUtc(),
      clearError: true,
    );
    await _saveAll(records);

    return OperationRollbackResult(
      revertedCount: reverted,
      failedCount: failed,
      warnings: List<String>.unmodifiable(warnings),
    );
  }

  @override
  Future<void> discardOperation(String operationId) async {
    if (operationId == OperationJournalService.interruptedScanId) {
      await settingsService.remove(_scanCheckpointKey);
      return;
    }
    if (operationId == OperationJournalService.unfinishedReviewSessionId) {
      await settingsService.remove(_reviewSessionKey);
      return;
    }
    if (operationId == OperationJournalService.orphanedPendingLogId) {
      final pending = await actionLogRepository.getRecent(
        limit: 100,
        status: ActionLogStatus.pending,
      );
      for (final entry in pending) {
        if (entry.id != null) {
          await actionLogRepository.updateStatus(
            entry.id!,
            ActionLogStatus.failed,
          );
        }
      }
      return;
    }

    final records = await _loadAllMutable();
    final idx = records.indexWhere((r) => r.id == operationId);
    if (idx < 0) {
      return;
    }
    records[idx] = records[idx].copyWith(
      status: LongOperationStatus.cancelled,
      updatedAtUtc: _clock().toUtc(),
    );
    await _saveAll(records);
  }

  @override
  Future<void> pruneFinished({int keepRecent = 20}) async {
    final records = await _loadAllMutable();
    final unfinished = records.where((r) => r.status.isUnfinished).toList();
    final finished = records.where((r) => !r.status.isUnfinished).toList()
      ..sort((a, b) => b.updatedAtUtc.compareTo(a.updatedAtUtc));
    final keptFinished = finished.take(keepRecent).toList();
    await _saveAll(<LongOperationRecord>[...unfinished, ...keptFinished]);
  }

  Future<OperationRollbackResult> _rollbackOrphanedPending() async {
    final pending = await actionLogRepository.getRecent(
      limit: 100,
      status: ActionLogStatus.pending,
    );
    var reverted = 0;
    var failed = 0;
    final warnings = <String>[];

    for (final entry in pending) {
      final id = entry.id;
      if (id == null) {
        continue;
      }
      try {
        final dest = entry.destinationPath;
        final srcExists = await File(entry.targetPath).exists();
        final destExists = dest != null && await File(dest).exists();

        if (!srcExists && destExists) {
          // Move completed on disk before crash; restore to original path.
          await safeFileMover.undoMove(
            SafeMoveRecord(
              originalPath: entry.targetPath,
              destinationPath: dest,
              sizeBytes: 0,
              actionLogId: id,
            ),
          );
          reverted++;
        } else {
          // Source still intact (or both missing); mark pending entry failed.
          if (dest != null && dest.isNotEmpty) {
            final idx = dest.lastIndexOf(Platform.pathSeparator);
            if (idx > 0) {
              await safeFileMover.cleanupOrphanedStagingFiles(
                dest.substring(0, idx),
              );
            }
          }
          await actionLogRepository.updateStatus(id, ActionLogStatus.failed);
          reverted++;
        }
      } catch (error) {
        failed++;
        warnings.add('Could not recover pending action for ${entry.targetPath}: $error');
      }
    }

    return OperationRollbackResult(
      revertedCount: reverted,
      failedCount: failed,
      warnings: List<String>.unmodifiable(warnings),
    );
  }

  Future<UnfinishedOperationSummary?> _detectInterruptedScan() async {
    final raw = await settingsService.getString(_scanCheckpointKey);
    if (raw == null || raw.isEmpty) {
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return null;
      }
      final rootPath = decoded['rootPath'] as String?;
      final scannedFiles = decoded['scannedFiles'] as int? ?? 0;
      final startedAtMs = decoded['startedAtUtc'] as int?;
      if (rootPath == null || rootPath.isEmpty) {
        return null;
      }
      return UnfinishedOperationSummary(
        id: OperationJournalService.interruptedScanId,
        kind: LongOperationKind.storageScan,
        title: 'Unfinished storage scan',
        description:
            'Paused after scanning $scannedFiles files in $rootPath.',
        canResume: true,
        canRollBack: false,
        completedCount: scannedFiles,
        rootOrTarget: rootPath,
        updatedAtUtc: startedAtMs == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(startedAtMs, isUtc: true),
      );
    } catch (_) {
      return null;
    }
  }

  Future<UnfinishedOperationSummary?> _detectUnfinishedReviewSession() async {
    final raw = await settingsService.getString(_reviewSessionKey);
    if (raw == null || raw.isEmpty) {
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return null;
      }
      final queue = decoded['queuePaths'] as List<dynamic>?;
      final currentIndex = decoded['currentIndex'] as int? ?? 0;
      final updatedAtMs = decoded['updatedAtUtc'] as int?;
      if (queue == null || queue.isEmpty || currentIndex >= queue.length) {
        return null;
      }
      return UnfinishedOperationSummary(
        id: OperationJournalService.unfinishedReviewSessionId,
        kind: LongOperationKind.reviewSession,
        title: 'Unfinished File Inbox review',
        description:
            'Reviewed $currentIndex of ${queue.length} files.',
        canResume: true,
        canRollBack: false,
        completedCount: currentIndex,
        totalCount: queue.length,
        updatedAtUtc: updatedAtMs == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(updatedAtMs, isUtc: true),
      );
    } catch (_) {
      return null;
    }
  }

  Future<List<LongOperationRecord>> _loadAllMutable() async {
    final raw = await settingsService.getString(
      OperationJournalService.journalSettingsKey,
    );
    if (raw == null || raw.isEmpty) {
      return <LongOperationRecord>[];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List<dynamic>) {
        return <LongOperationRecord>[];
      }
      return decoded
          .map(LongOperationRecord.tryParse)
          .whereType<LongOperationRecord>()
          .toList(growable: true);
    } catch (_) {
      return <LongOperationRecord>[];
    }
  }

  Future<void> _saveAll(List<LongOperationRecord> records) async {
    final encoded = jsonEncode(
      records.map((r) => r.toJson()).toList(growable: false),
    );
    await settingsService.setString(
      OperationJournalService.journalSettingsKey,
      encoded,
    );
  }
}
