/// Kind of long-running operation tracked for pause, resume, and recovery.
enum LongOperationKind {
  /// Background storage scan (`ScanCheckpoint`).
  storageScan('storage_scan', 'Storage scan'),

  /// Batch file move into a destination folder.
  batchMove('batch_move', 'File move'),

  /// Batch move of files to Recovery.
  batchRecovery('batch_recovery', 'Move to Recovery'),

  /// Batch restore of files from Recovery.
  batchRestore('batch_restore', 'Restore from Recovery'),

  /// Unified File Inbox swipe review session.
  reviewSession('review_session', 'Review session');

  const LongOperationKind(this.storageValue, this.label);

  /// Persisted string identifier.
  final String storageValue;

  /// Plain-language label shown in UI prompts.
  final String label;

  /// Parses [storageValue] into a [LongOperationKind].
  static LongOperationKind fromStorage(String value) {
    return LongOperationKind.values.firstWhere(
      (kind) => kind.storageValue == value,
      orElse: () => LongOperationKind.batchMove,
    );
  }
}

/// Lifecycle state of a tracked long-running operation.
enum LongOperationStatus {
  /// Actively executing right now.
  running('running'),

  /// Explicitly paused by the user or paused due to a recoverable condition.
  paused('paused'),

  /// Detected as `running` when the app restarted (power loss / crash / close).
  interrupted('interrupted'),

  /// Finished all items cleanly.
  completed('completed'),

  /// Cancelled by the user without rolling back completed items.
  cancelled('cancelled'),

  /// All completed items were reversed via the action log.
  rolledBack('rolled_back'),

  /// Stopped due to a non-recoverable error.
  failed('failed');

  const LongOperationStatus(this.storageValue);

  /// Persisted string identifier.
  final String storageValue;

  /// Whether this status represents an unfinished operation.
  bool get isUnfinished =>
      this == running || this == paused || this == interrupted;

  /// Parses [storageValue] into a [LongOperationStatus].
  static LongOperationStatus fromStorage(String value) {
    return LongOperationStatus.values.firstWhere(
      (status) => status.storageValue == value,
      orElse: () => LongOperationStatus.interrupted,
    );
  }
}

/// Per-item execution state inside a [LongOperationRecord].
enum LongOperationItemStatus {
  /// Not yet processed.
  pending('pending'),

  /// Successfully processed and logged in `action_log`.
  completed('completed'),

  /// Skipped cleanly (e.g., source file disappeared before its turn).
  skipped('skipped'),

  /// Failed or paused on this item.
  failed('failed');

  const LongOperationItemStatus(this.storageValue);

  /// Persisted string identifier.
  final String storageValue;

  /// Parses [storageValue] into a [LongOperationItemStatus].
  static LongOperationItemStatus fromStorage(String value) {
    return LongOperationItemStatus.values.firstWhere(
      (status) => status.storageValue == value,
      orElse: () => LongOperationItemStatus.pending,
    );
  }
}

/// Single planned item in a resumable batch operation.
class LongOperationItemState {
  /// Creates a [LongOperationItemState].
  const LongOperationItemState({
    required this.sourcePath,
    required this.destinationDir,
    this.expectedSizeBytes,
    this.expectedModifiedMs,
    this.status = LongOperationItemStatus.pending,
    this.actualDestinationPath,
    this.actionLogId,
    this.errorMessage,
  });

  /// Original file path before moving.
  final String sourcePath;

  /// Target folder path (or holding area label for Recovery).
  final String destinationDir;

  /// Expected file size in bytes captured when the batch was queued.
  final int? expectedSizeBytes;

  /// Expected UTC modified timestamp (ms) captured when the batch was queued.
  final int? expectedModifiedMs;

  /// Current status of this item.
  final LongOperationItemStatus status;

  /// Final destination path once moved.
  final String? actualDestinationPath;

  /// Recorded `action_log.id` once moved, used for rollback.
  final int? actionLogId;

  /// Optional error message if [status] is [LongOperationItemStatus.failed].
  final String? errorMessage;

  /// Returns a copy with updated fields.
  LongOperationItemState copyWith({
    LongOperationItemStatus? status,
    String? actualDestinationPath,
    int? actionLogId,
    String? errorMessage,
    bool clearError = false,
  }) {
    return LongOperationItemState(
      sourcePath: sourcePath,
      destinationDir: destinationDir,
      expectedSizeBytes: expectedSizeBytes,
      expectedModifiedMs: expectedModifiedMs,
      status: status ?? this.status,
      actualDestinationPath:
          actualDestinationPath ?? this.actualDestinationPath,
      actionLogId: actionLogId ?? this.actionLogId,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }

  /// Serializes this item to a JSON map.
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'sourcePath': sourcePath,
      'destinationDir': destinationDir,
      'expectedSizeBytes': expectedSizeBytes,
      'expectedModifiedMs': expectedModifiedMs,
      'status': status.storageValue,
      'actualDestinationPath': actualDestinationPath,
      'actionLogId': actionLogId,
      'errorMessage': errorMessage,
    };
  }

  /// Parses a [LongOperationItemState] from JSON, or `null` if invalid.
  static LongOperationItemState? tryParse(Object? raw) {
    if (raw is! Map<String, dynamic>) {
      return null;
    }
    final sourcePath = raw['sourcePath'] as String?;
    final destinationDir = raw['destinationDir'] as String?;
    if (sourcePath == null || destinationDir == null) {
      return null;
    }
    return LongOperationItemState(
      sourcePath: sourcePath,
      destinationDir: destinationDir,
      expectedSizeBytes: raw['expectedSizeBytes'] as int?,
      expectedModifiedMs: raw['expectedModifiedMs'] as int?,
      status: LongOperationItemStatus.fromStorage(
        raw['status'] as String? ?? 'pending',
      ),
      actualDestinationPath: raw['actualDestinationPath'] as String?,
      actionLogId: raw['actionLogId'] as int?,
      errorMessage: raw['errorMessage'] as String?,
    );
  }
}

/// Persisted journal record for a resumable long-running operation.
class LongOperationRecord {
  /// Creates a [LongOperationRecord].
  const LongOperationRecord({
    required this.id,
    required this.kind,
    required this.title,
    required this.status,
    required this.items,
    required this.currentIndex,
    required this.createdAtUtc,
    required this.updatedAtUtc,
    this.rootOrTarget,
    this.errorMessage,
  });

  /// Unique operation identifier.
  final String id;

  /// Operation kind.
  final LongOperationKind kind;

  /// Plain-language title (e.g., `"Moving 42 files to Finance"`).
  final String title;

  /// Current lifecycle status.
  final LongOperationStatus status;

  /// Optional root folder or target destination path.
  final String? rootOrTarget;

  /// Ordered items in this batch operation.
  final List<LongOperationItemState> items;

  /// Index of the next item to process.
  final int currentIndex;

  /// UTC timestamp when the operation started.
  final DateTime createdAtUtc;

  /// UTC timestamp when the operation was last updated.
  final DateTime updatedAtUtc;

  /// Optional error or pause reason message.
  final String? errorMessage;

  /// Number of items already completed.
  int get completedCount =>
      items.where((i) => i.status == LongOperationItemStatus.completed).length;

  /// Number of items skipped.
  int get skippedCount =>
      items.where((i) => i.status == LongOperationItemStatus.skipped).length;

  /// Number of items remaining.
  int get remainingCount =>
      items.where((i) => i.status == LongOperationItemStatus.pending).length;

  /// Whether at least one completed item can be rolled back via `action_log`.
  bool get canRollBack => items.any(
        (i) =>
            i.status == LongOperationItemStatus.completed &&
            (i.actionLogId ?? 0) > 0,
      );

  /// Returns a copy with updated fields.
  LongOperationRecord copyWith({
    LongOperationStatus? status,
    List<LongOperationItemState>? items,
    int? currentIndex,
    DateTime? updatedAtUtc,
    String? errorMessage,
    bool clearError = false,
  }) {
    return LongOperationRecord(
      id: id,
      kind: kind,
      title: title,
      status: status ?? this.status,
      rootOrTarget: rootOrTarget,
      items: items ?? this.items,
      currentIndex: currentIndex ?? this.currentIndex,
      createdAtUtc: createdAtUtc,
      updatedAtUtc: updatedAtUtc ?? this.updatedAtUtc,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }

  /// Serializes this record to a JSON map.
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'kind': kind.storageValue,
      'title': title,
      'status': status.storageValue,
      'rootOrTarget': rootOrTarget,
      'items': items.map((i) => i.toJson()).toList(growable: false),
      'currentIndex': currentIndex,
      'createdAtUtc': createdAtUtc.toUtc().millisecondsSinceEpoch,
      'updatedAtUtc': updatedAtUtc.toUtc().millisecondsSinceEpoch,
      'errorMessage': errorMessage,
    };
  }

  /// Parses a [LongOperationRecord] from JSON, or `null` if invalid.
  static LongOperationRecord? tryParse(Object? raw) {
    if (raw is! Map<String, dynamic>) {
      return null;
    }
    final id = raw['id'] as String?;
    final kindRaw = raw['kind'] as String?;
    final title = raw['title'] as String?;
    final statusRaw = raw['status'] as String?;
    final itemsRaw = raw['items'] as List<dynamic>?;
    final currentIndex = raw['currentIndex'] as int?;
    final createdAtMs = raw['createdAtUtc'] as int?;
    final updatedAtMs = raw['updatedAtUtc'] as int?;
    if (id == null ||
        kindRaw == null ||
        title == null ||
        statusRaw == null ||
        itemsRaw == null ||
        currentIndex == null ||
        createdAtMs == null ||
        updatedAtMs == null) {
      return null;
    }

    final parsedItems = itemsRaw
        .map(LongOperationItemState.tryParse)
        .whereType<LongOperationItemState>()
        .toList(growable: false);

    return LongOperationRecord(
      id: id,
      kind: LongOperationKind.fromStorage(kindRaw),
      title: title,
      status: LongOperationStatus.fromStorage(statusRaw),
      rootOrTarget: raw['rootOrTarget'] as String?,
      items: parsedItems,
      currentIndex: currentIndex,
      createdAtUtc: DateTime.fromMillisecondsSinceEpoch(createdAtMs, isUtc: true),
      updatedAtUtc: DateTime.fromMillisecondsSinceEpoch(updatedAtMs, isUtc: true),
      errorMessage: raw['errorMessage'] as String?,
    );
  }
}

/// Summary of an unfinished operation detected at app startup.
class UnfinishedOperationSummary {
  /// Creates an [UnfinishedOperationSummary].
  const UnfinishedOperationSummary({
    required this.id,
    required this.kind,
    required this.title,
    required this.description,
    required this.canResume,
    required this.canRollBack,
    this.completedCount = 0,
    this.totalCount = 0,
    this.rootOrTarget,
    this.updatedAtUtc,
    this.errorMessage,
  });

  /// Operation identifier (or synthetic ID for scan/review session).
  final String id;

  /// Operation kind.
  final LongOperationKind kind;

  /// Plain-language title.
  final String title;

  /// Plain-language status/progress description.
  final String description;

  /// Whether the operation can be resumed from its saved checkpoint.
  final bool canResume;

  /// Whether completed mutations can be rolled back via `action_log`.
  final bool canRollBack;

  /// Number of items completed so far.
  final int completedCount;

  /// Total items in the operation (0 if unknown, e.g. storage scan).
  final int totalCount;

  /// Optional folder/target path associated with the operation.
  final String? rootOrTarget;

  /// Last recorded update timestamp.
  final DateTime? updatedAtUtc;

  /// Optional error or pause reason message.
  final String? errorMessage;
}

/// Result of rolling back an unfinished operation via `action_log`.
class OperationRollbackResult {
  /// Creates an [OperationRollbackResult].
  const OperationRollbackResult({
    required this.revertedCount,
    this.failedCount = 0,
    this.warnings = const <String>[],
  });

  /// Number of completed items successfully reverted.
  final int revertedCount;

  /// Number of items that could not be reverted.
  final int failedCount;

  /// Human-readable warnings for any items that could not be reverted.
  final List<String> warnings;

  /// Whether all items reverted cleanly.
  bool get isClean => failedCount == 0;
}
