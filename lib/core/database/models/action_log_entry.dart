/// Lifecycle status of a logged file operation.
enum ActionLogStatus {
  /// Operation is recorded before execution.
  pending('pending'),

  /// Operation completed and can be undone.
  applied('applied'),

  /// Operation has been reversed.
  undone('undone'),

  /// Operation failed before completion.
  failed('failed');

  const ActionLogStatus(this.storageValue);

  /// String representation persisted in SQLite.
  final String storageValue;

  /// Parses a stored [storageValue] into an [ActionLogStatus].
  static ActionLogStatus fromStorage(String storageValue) {
    for (final status in ActionLogStatus.values) {
      if (status.storageValue == storageValue) {
        return status;
      }
    }
    throw ArgumentError.value(
      storageValue,
      'storageValue',
      'Unknown ActionLogStatus',
    );
  }
}

/// Immutable record in the `action_log` table.
class ActionLogEntry {
  /// Creates an [ActionLogEntry].
  const ActionLogEntry({
    required this.actionType,
    required this.targetPath,
    required this.undoData,
    required this.createdAt,
    this.id,
    this.destinationPath,
    this.status = ActionLogStatus.applied,
    this.undoneAt,
  });

  /// Database primary key, or `null` before insertion.
  final int? id;

  /// Operation kind (for example `trash`, `restore`, `move`, or `rename`).
  final String actionType;

  /// Primary file path affected by the action.
  final String targetPath;

  /// Optional destination or holding path involved in the action.
  final String? destinationPath;

  /// Serialized metadata describing how to reverse this action.
  final String undoData;

  /// Current status of the logged action.
  final ActionLogStatus status;

  /// UTC timestamp when the action was recorded.
  final DateTime createdAt;

  /// UTC timestamp when the action was undone, if applicable.
  final DateTime? undoneAt;

  /// Returns a copy of this entry with the given fields replaced.
  ActionLogEntry copyWith({
    int? id,
    String? actionType,
    String? targetPath,
    String? destinationPath,
    String? undoData,
    ActionLogStatus? status,
    DateTime? createdAt,
    DateTime? undoneAt,
  }) {
    return ActionLogEntry(
      id: id ?? this.id,
      actionType: actionType ?? this.actionType,
      targetPath: targetPath ?? this.targetPath,
      destinationPath: destinationPath ?? this.destinationPath,
      undoData: undoData ?? this.undoData,
      status: status ?? this.status,
      createdAt: createdAt ?? this.createdAt,
      undoneAt: undoneAt ?? this.undoneAt,
    );
  }
}
