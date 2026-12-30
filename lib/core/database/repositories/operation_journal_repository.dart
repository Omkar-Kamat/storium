import 'package:sqlite3/sqlite3.dart';

import '../../operations/operation_models.dart';
import '../../safety/safety_models.dart';
import '../../scanner/enumeration_models.dart';
import '../app_database.dart';
import '../app_database_schema.dart';

/// Persisted header record in `operation_journals`.
class OperationJournalRecord {
  /// Creates an [OperationJournalRecord].
  const OperationJournalRecord({
    required this.id,
    required this.planVersion,
    required this.kind,
    required this.entryPoint,
    required this.status,
    required this.supportsUndo,
    required this.approvalGranted,
    required this.totalSteps,
    required this.completedSteps,
    required this.failedSteps,
    required this.skippedSteps,
    required this.potentialSavingsBytes,
    required this.heldInRecoveryBytes,
    required this.actuallyReclaimedBytes,
    required this.createdAtUtc,
    required this.updatedAtUtc,
    this.undoLimitationReason,
    this.approvalSummary,
    this.errorMessage,
    this.completedAtUtc,
  });

  /// Unique operation identifier.
  final String id;

  /// Plan contract version.
  final int planVersion;

  /// Operation kind.
  final PipelineOperationKind kind;

  /// Requesting entry point.
  final SafetyEntryPoint entryPoint;

  /// Current lifecycle status.
  final OperationJournalStatus status;

  /// Whether batch undo is supported.
  final bool supportsUndo;

  /// Reason when [supportsUndo] is `false`.
  final String? undoLimitationReason;

  /// Whether explicit approval was granted.
  final bool approvalGranted;

  /// Optional approval note.
  final String? approvalSummary;

  /// Total planned steps.
  final int totalSteps;

  /// Committed steps count.
  final int completedSteps;

  /// Failed steps count.
  final int failedSteps;

  /// Skipped steps count.
  final int skippedSteps;

  /// Potential savings in bytes (`SAF-13`).
  final int potentialSavingsBytes;

  /// Bytes held in Recovery (`SAF-13`).
  final int heldInRecoveryBytes;

  /// Actual bytes reclaimed on disk (`SAF-13`).
  final int actuallyReclaimedBytes;

  /// Optional error summary.
  final String? errorMessage;

  /// Creation timestamp (UTC).
  final DateTime createdAtUtc;

  /// Last update timestamp (UTC).
  final DateTime updatedAtUtc;

  /// Completion timestamp (UTC), if finished.
  final DateTime? completedAtUtc;

  /// Returns a copy with updated fields.
  OperationJournalRecord copyWith({
    OperationJournalStatus? status,
    bool? approvalGranted,
    String? approvalSummary,
    int? completedSteps,
    int? failedSteps,
    int? skippedSteps,
    int? potentialSavingsBytes,
    int? heldInRecoveryBytes,
    int? actuallyReclaimedBytes,
    String? errorMessage,
    DateTime? updatedAtUtc,
    DateTime? completedAtUtc,
  }) {
    return OperationJournalRecord(
      id: id,
      planVersion: planVersion,
      kind: kind,
      entryPoint: entryPoint,
      status: status ?? this.status,
      supportsUndo: supportsUndo,
      undoLimitationReason: undoLimitationReason,
      approvalGranted: approvalGranted ?? this.approvalGranted,
      approvalSummary: approvalSummary ?? this.approvalSummary,
      totalSteps: totalSteps,
      completedSteps: completedSteps ?? this.completedSteps,
      failedSteps: failedSteps ?? this.failedSteps,
      skippedSteps: skippedSteps ?? this.skippedSteps,
      potentialSavingsBytes:
          potentialSavingsBytes ?? this.potentialSavingsBytes,
      heldInRecoveryBytes: heldInRecoveryBytes ?? this.heldInRecoveryBytes,
      actuallyReclaimedBytes:
          actuallyReclaimedBytes ?? this.actuallyReclaimedBytes,
      errorMessage: errorMessage ?? this.errorMessage,
      createdAtUtc: createdAtUtc,
      updatedAtUtc: updatedAtUtc ?? this.updatedAtUtc,
      completedAtUtc: completedAtUtc ?? this.completedAtUtc,
    );
  }
}

/// Persisted step record in `operation_journal_steps`.
class OperationJournalStepRecord {
  /// Creates an [OperationJournalStepRecord].
  const OperationJournalStepRecord({
    required this.operationId,
    required this.stepIndex,
    required this.stepKind,
    required this.sourcePath,
    required this.status,
    required this.updatedAtUtc,
    this.id,
    this.destinationPath,
    this.stagingPath,
    this.actualDestinationPath,
    this.expectedSizeBytes,
    this.expectedModifiedMs,
    this.expectedDeviceId,
    this.expectedInode,
    this.expectedChangedMs,
    this.verifiedSha256,
    this.bytesProcessed = 0,
    this.isCrossDevice = false,
    this.isReversible = true,
    this.actionLogId,
    this.trashIndexId,
    this.failureCode,
    this.errorMessage,
  });

  /// SQLite row primary key.
  final int? id;

  /// Parent operation ID.
  final String operationId;

  /// Zero-based step index.
  final int stepIndex;

  /// Step operation kind.
  final PipelineOperationKind stepKind;

  /// Source path.
  final String sourcePath;

  /// Planned destination path.
  final String? destinationPath;

  /// Temporary `.staging.*` path during cross-drive copy.
  final String? stagingPath;

  /// Final destination path after commit.
  final String? actualDestinationPath;

  /// Planned size in bytes.
  final int? expectedSizeBytes;

  /// Planned mtime (UTC ms).
  final int? expectedModifiedMs;

  /// Planned `st_dev`.
  final int? expectedDeviceId;

  /// Planned `st_ino`.
  final int? expectedInode;

  /// Planned `st_ctim` (ms).
  final int? expectedChangedMs;

  /// Verified SHA-256 digest for cross-drive copies.
  final String? verifiedSha256;

  /// Bytes processed in this step.
  final int bytesProcessed;

  /// Whether this step crosses filesystems.
  final bool isCrossDevice;

  /// Whether this step can be undone.
  final bool isReversible;

  /// Current durable step status.
  final OperationStepStatus status;

  /// Linked `action_log.id`.
  final int? actionLogId;

  /// Linked `trash_index.id`.
  final int? trashIndexId;

  /// Structured failure code name, if failed/skipped.
  final String? failureCode;

  /// Error message, if any.
  final String? errorMessage;

  /// Last update timestamp (UTC).
  final DateTime updatedAtUtc;

  /// Reconstructs the [FileIdentitySnapshot] if identity fields were saved.
  FileIdentitySnapshot? get expectedIdentity {
    if (expectedSizeBytes == null || expectedModifiedMs == null) {
      return null;
    }
    return FileIdentitySnapshot(
      path: sourcePath,
      kind: EnumeratedEntryKind.file,
      sizeBytes: expectedSizeBytes!,
      modifiedAtMs: expectedModifiedMs!,
      deviceId: expectedDeviceId,
      inode: expectedInode,
      changedAtMs: expectedChangedMs,
    );
  }

  /// Returns a copy with updated fields.
  OperationJournalStepRecord copyWith({
    String? destinationPath,
    String? stagingPath,
    bool clearStagingPath = false,
    String? actualDestinationPath,
    String? verifiedSha256,
    int? bytesProcessed,
    bool? isCrossDevice,
    OperationStepStatus? status,
    int? actionLogId,
    int? trashIndexId,
    String? failureCode,
    String? errorMessage,
    DateTime? updatedAtUtc,
  }) {
    return OperationJournalStepRecord(
      id: id,
      operationId: operationId,
      stepIndex: stepIndex,
      stepKind: stepKind,
      sourcePath: sourcePath,
      destinationPath: destinationPath ?? this.destinationPath,
      stagingPath: clearStagingPath ? null : (stagingPath ?? this.stagingPath),
      actualDestinationPath:
          actualDestinationPath ?? this.actualDestinationPath,
      expectedSizeBytes: expectedSizeBytes,
      expectedModifiedMs: expectedModifiedMs,
      expectedDeviceId: expectedDeviceId,
      expectedInode: expectedInode,
      expectedChangedMs: expectedChangedMs,
      verifiedSha256: verifiedSha256 ?? this.verifiedSha256,
      bytesProcessed: bytesProcessed ?? this.bytesProcessed,
      isCrossDevice: isCrossDevice ?? this.isCrossDevice,
      isReversible: isReversible,
      status: status ?? this.status,
      actionLogId: actionLogId ?? this.actionLogId,
      trashIndexId: trashIndexId ?? this.trashIndexId,
      failureCode: failureCode ?? this.failureCode,
      errorMessage: errorMessage ?? this.errorMessage,
      updatedAtUtc: updatedAtUtc ?? this.updatedAtUtc,
    );
  }
}

/// Durable repository for `operation_journals` and `operation_journal_steps`.
abstract interface class OperationJournalRepository {
  /// Inserts or replaces an operation journal header and all its steps
  /// atomically inside a SQLite transaction.
  Future<void> saveJournalWithSteps(
    OperationJournalRecord journal,
    List<OperationJournalStepRecord> steps,
  );

  /// Updates an existing operation journal header.
  Future<void> updateJournal(OperationJournalRecord journal);

  /// Updates a single operation step record.
  Future<void> updateStep(OperationJournalStepRecord step);

  /// Fetches a journal header by [operationId], or `null` if absent.
  Future<OperationJournalRecord?> getJournal(String operationId);

  /// Fetches all steps for [operationId], ordered by `step_index ASC`.
  Future<List<OperationJournalStepRecord>> getSteps(String operationId);

  /// Lists all unfinished journals (`running`, `validating`, `interrupted`).
  Future<List<OperationJournalRecord>> listUnfinishedJournals();

  /// Lists recent journals newest-first.
  Future<List<OperationJournalRecord>> listRecentJournals({int limit = 50});
}

/// SQLite-backed implementation of [OperationJournalRepository].
class SqliteOperationJournalRepository implements OperationJournalRepository {
  /// Creates a [SqliteOperationJournalRepository].
  SqliteOperationJournalRepository(this._database);

  final AppDatabase _database;

  @override
  Future<void> saveJournalWithSteps(
    OperationJournalRecord journal,
    List<OperationJournalStepRecord> steps,
  ) async {
    final db = _database.raw;
    db.execute('BEGIN IMMEDIATE');
    try {
      _upsertJournalRow(db, journal);
      final stepStmt = db.prepare('''
        INSERT INTO ${AppDatabaseSchema.operationJournalStepsTable} (
          operation_id, step_index, step_kind, source_path, destination_path,
          staging_path, actual_destination_path, expected_size_bytes,
          expected_modified_ms, expected_device_id, expected_inode,
          expected_changed_ms, verified_sha256, bytes_processed,
          is_cross_device, is_reversible, status, action_log_id,
          trash_index_id, failure_code, error_message, updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(operation_id, step_index) DO UPDATE SET
          step_kind = excluded.step_kind,
          source_path = excluded.source_path,
          destination_path = excluded.destination_path,
          staging_path = excluded.staging_path,
          actual_destination_path = excluded.actual_destination_path,
          verified_sha256 = excluded.verified_sha256,
          bytes_processed = excluded.bytes_processed,
          is_cross_device = excluded.is_cross_device,
          is_reversible = excluded.is_reversible,
          status = excluded.status,
          action_log_id = excluded.action_log_id,
          trash_index_id = excluded.trash_index_id,
          failure_code = excluded.failure_code,
          error_message = excluded.error_message,
          updated_at = excluded.updated_at
      ''');
      try {
        for (final step in steps) {
          stepStmt.execute(_stepArgs(step));
        }
      } finally {
        stepStmt.close();
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  @override
  Future<void> updateJournal(OperationJournalRecord journal) async {
    _upsertJournalRow(_database.raw, journal);
  }

  @override
  Future<void> updateStep(OperationJournalStepRecord step) async {
    _database.raw.execute(
      '''
      UPDATE ${AppDatabaseSchema.operationJournalStepsTable}
      SET destination_path = ?,
          staging_path = ?,
          actual_destination_path = ?,
          verified_sha256 = ?,
          bytes_processed = ?,
          is_cross_device = ?,
          status = ?,
          action_log_id = ?,
          trash_index_id = ?,
          failure_code = ?,
          error_message = ?,
          updated_at = ?
      WHERE operation_id = ? AND step_index = ?
      ''',
      <Object?>[
        step.destinationPath,
        step.stagingPath,
        step.actualDestinationPath,
        step.verifiedSha256,
        step.bytesProcessed,
        step.isCrossDevice ? 1 : 0,
        step.status.storageValue,
        step.actionLogId,
        step.trashIndexId,
        step.failureCode,
        step.errorMessage,
        step.updatedAtUtc.toUtc().millisecondsSinceEpoch,
        step.operationId,
        step.stepIndex,
      ],
    );
  }

  @override
  Future<OperationJournalRecord?> getJournal(String operationId) async {
    final rows = _database.raw.select(
      'SELECT * FROM ${AppDatabaseSchema.operationJournalsTable} WHERE id = ?',
      <Object?>[operationId],
    );
    if (rows.isEmpty) {
      return null;
    }
    return _mapJournal(rows.first);
  }

  @override
  Future<List<OperationJournalStepRecord>> getSteps(String operationId) async {
    final rows = _database.raw.select(
      'SELECT * FROM ${AppDatabaseSchema.operationJournalStepsTable} '
      'WHERE operation_id = ? ORDER BY step_index ASC',
      <Object?>[operationId],
    );
    return rows.map(_mapStep).toList(growable: false);
  }

  @override
  Future<List<OperationJournalRecord>> listUnfinishedJournals() async {
    final rows = _database.raw.select(
      'SELECT * FROM ${AppDatabaseSchema.operationJournalsTable} '
      'WHERE status IN (?, ?, ?) ORDER BY updated_at DESC',
      <Object?>[
        OperationJournalStatus.running.storageValue,
        OperationJournalStatus.validating.storageValue,
        OperationJournalStatus.interrupted.storageValue,
      ],
    );
    return rows.map(_mapJournal).toList(growable: false);
  }

  @override
  Future<List<OperationJournalRecord>> listRecentJournals({
    int limit = 50,
  }) async {
    final rows = _database.raw.select(
      'SELECT * FROM ${AppDatabaseSchema.operationJournalsTable} '
      'ORDER BY created_at DESC LIMIT ?',
      <Object?>[limit],
    );
    return rows.map(_mapJournal).toList(growable: false);
  }

  void _upsertJournalRow(Database db, OperationJournalRecord journal) {
    db.execute(
      '''
      INSERT INTO ${AppDatabaseSchema.operationJournalsTable} (
        id, plan_version, kind, entry_point, status, supports_undo,
        undo_limitation_reason, approval_granted, approval_summary,
        total_steps, completed_steps, failed_steps, skipped_steps,
        potential_savings_bytes, held_in_recovery_bytes,
        actually_reclaimed_bytes, error_message, created_at, updated_at,
        completed_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        status = excluded.status,
        approval_granted = excluded.approval_granted,
        approval_summary = excluded.approval_summary,
        completed_steps = excluded.completed_steps,
        failed_steps = excluded.failed_steps,
        skipped_steps = excluded.skipped_steps,
        potential_savings_bytes = excluded.potential_savings_bytes,
        held_in_recovery_bytes = excluded.held_in_recovery_bytes,
        actually_reclaimed_bytes = excluded.actually_reclaimed_bytes,
        error_message = excluded.error_message,
        updated_at = excluded.updated_at,
        completed_at = excluded.completed_at
      ''',
      <Object?>[
        journal.id,
        journal.planVersion,
        journal.kind.storageValue,
        journal.entryPoint.name,
        journal.status.storageValue,
        journal.supportsUndo ? 1 : 0,
        journal.undoLimitationReason,
        journal.approvalGranted ? 1 : 0,
        journal.approvalSummary,
        journal.totalSteps,
        journal.completedSteps,
        journal.failedSteps,
        journal.skippedSteps,
        journal.potentialSavingsBytes,
        journal.heldInRecoveryBytes,
        journal.actuallyReclaimedBytes,
        journal.errorMessage,
        journal.createdAtUtc.toUtc().millisecondsSinceEpoch,
        journal.updatedAtUtc.toUtc().millisecondsSinceEpoch,
        journal.completedAtUtc?.toUtc().millisecondsSinceEpoch,
      ],
    );
  }

  List<Object?> _stepArgs(OperationJournalStepRecord step) => <Object?>[
    step.operationId,
    step.stepIndex,
    step.stepKind.storageValue,
    step.sourcePath,
    step.destinationPath,
    step.stagingPath,
    step.actualDestinationPath,
    step.expectedSizeBytes,
    step.expectedModifiedMs,
    step.expectedDeviceId,
    step.expectedInode,
    step.expectedChangedMs,
    step.verifiedSha256,
    step.bytesProcessed,
    step.isCrossDevice ? 1 : 0,
    step.isReversible ? 1 : 0,
    step.status.storageValue,
    step.actionLogId,
    step.trashIndexId,
    step.failureCode,
    step.errorMessage,
    step.updatedAtUtc.toUtc().millisecondsSinceEpoch,
  ];

  OperationJournalRecord _mapJournal(Row row) {
    final entryPointName = row['entry_point']! as String;
    final entryPoint = SafetyEntryPoint.values.firstWhere(
      (e) => e.name == entryPointName,
      orElse: () => SafetyEntryPoint.ui,
    );
    final completedAtMs = row['completed_at'] as int?;
    return OperationJournalRecord(
      id: row['id']! as String,
      planVersion: row['plan_version']! as int,
      kind: PipelineOperationKind.fromStorage(row['kind']! as String),
      entryPoint: entryPoint,
      status: OperationJournalStatus.fromStorage(row['status']! as String),
      supportsUndo: (row['supports_undo']! as int) != 0,
      undoLimitationReason: row['undo_limitation_reason'] as String?,
      approvalGranted: (row['approval_granted']! as int) != 0,
      approvalSummary: row['approval_summary'] as String?,
      totalSteps: row['total_steps']! as int,
      completedSteps: row['completed_steps']! as int,
      failedSteps: row['failed_steps']! as int,
      skippedSteps: row['skipped_steps']! as int,
      potentialSavingsBytes: row['potential_savings_bytes']! as int,
      heldInRecoveryBytes: row['held_in_recovery_bytes']! as int,
      actuallyReclaimedBytes: row['actually_reclaimed_bytes']! as int,
      errorMessage: row['error_message'] as String?,
      createdAtUtc: DateTime.fromMillisecondsSinceEpoch(
        row['created_at']! as int,
        isUtc: true,
      ),
      updatedAtUtc: DateTime.fromMillisecondsSinceEpoch(
        row['updated_at']! as int,
        isUtc: true,
      ),
      completedAtUtc: completedAtMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(completedAtMs, isUtc: true),
    );
  }

  OperationJournalStepRecord _mapStep(Row row) {
    return OperationJournalStepRecord(
      id: row['id']! as int,
      operationId: row['operation_id']! as String,
      stepIndex: row['step_index']! as int,
      stepKind: PipelineOperationKind.fromStorage(row['step_kind']! as String),
      sourcePath: row['source_path']! as String,
      destinationPath: row['destination_path'] as String?,
      stagingPath: row['staging_path'] as String?,
      actualDestinationPath: row['actual_destination_path'] as String?,
      expectedSizeBytes: row['expected_size_bytes'] as int?,
      expectedModifiedMs: row['expected_modified_ms'] as int?,
      expectedDeviceId: row['expected_device_id'] as int?,
      expectedInode: row['expected_inode'] as int?,
      expectedChangedMs: row['expected_changed_ms'] as int?,
      verifiedSha256: row['verified_sha256'] as String?,
      bytesProcessed: row['bytes_processed']! as int,
      isCrossDevice: (row['is_cross_device']! as int) != 0,
      isReversible: (row['is_reversible']! as int) != 0,
      status: OperationStepStatus.fromStorage(row['status']! as String),
      actionLogId: row['action_log_id'] as int?,
      trashIndexId: row['trash_index_id'] as int?,
      failureCode: row['failure_code'] as String?,
      errorMessage: row['error_message'] as String?,
      updatedAtUtc: DateTime.fromMillisecondsSinceEpoch(
        row['updated_at']! as int,
        isUtc: true,
      ),
    );
  }
}

/// Pure in-memory implementation of [OperationJournalRepository] used when
/// callers construct pipeline-backed services in isolation without SQLite.
class InMemoryOperationJournalRepository implements OperationJournalRepository {
  final Map<String, OperationJournalRecord> _journals =
      <String, OperationJournalRecord>{};
  final Map<String, List<OperationJournalStepRecord>> _steps =
      <String, List<OperationJournalStepRecord>>{};

  @override
  Future<void> saveJournalWithSteps(
    OperationJournalRecord journal,
    List<OperationJournalStepRecord> steps,
  ) async {
    _journals[journal.id] = journal;
    _steps[journal.id] = List<OperationJournalStepRecord>.from(steps)
      ..sort((a, b) => a.stepIndex.compareTo(b.stepIndex));
  }

  @override
  Future<void> updateJournal(OperationJournalRecord journal) async {
    _journals[journal.id] = journal;
  }

  @override
  Future<void> updateStep(OperationJournalStepRecord step) async {
    final list = _steps.putIfAbsent(
      step.operationId,
      () => <OperationJournalStepRecord>[],
    );
    final idx = list.indexWhere((s) => s.stepIndex == step.stepIndex);
    if (idx >= 0) {
      list[idx] = step;
    } else {
      list.add(step);
      list.sort((a, b) => a.stepIndex.compareTo(b.stepIndex));
    }
  }

  @override
  Future<OperationJournalRecord?> getJournal(String operationId) async =>
      _journals[operationId];

  @override
  Future<List<OperationJournalStepRecord>> getSteps(String operationId) async =>
      List<OperationJournalStepRecord>.unmodifiable(
        _steps[operationId] ?? const <OperationJournalStepRecord>[],
      );

  @override
  Future<List<OperationJournalRecord>> listUnfinishedJournals() async {
    return _journals.values
        .where((j) => j.status.isUnfinished)
        .toList(growable: false)
      ..sort((a, b) => b.updatedAtUtc.compareTo(a.updatedAtUtc));
  }

  @override
  Future<List<OperationJournalRecord>> listRecentJournals({
    int limit = 50,
  }) async {
    final list = _journals.values.toList(growable: false)
      ..sort((a, b) => b.updatedAtUtc.compareTo(a.updatedAtUtc));
    return list.take(limit).toList(growable: false);
  }
}
