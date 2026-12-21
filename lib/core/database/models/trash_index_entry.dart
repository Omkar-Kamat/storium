/// Immutable record in the `trash_index` table for recoverable staging.
class TrashIndexEntry {
  /// Creates a [TrashIndexEntry].
  const TrashIndexEntry({
    required this.originalPath,
    required this.holdingPath,
    required this.sizeBytes,
    required this.deletedAt,
    required this.expiresAt,
    this.id,
    this.restoredAt,
    this.actionLogId,
  });

  /// Database primary key, or `null` before insertion.
  final int? id;

  /// Original filesystem path before staging/trashing.
  final String originalPath;

  /// Current path in the recoverable holding/trash directory.
  final String holdingPath;

  /// File size in bytes when staged.
  final int sizeBytes;

  /// UTC timestamp when the file was moved to holding.
  final DateTime deletedAt;

  /// UTC timestamp when the item becomes eligible for user-confirmed purge.
  final DateTime expiresAt;

  /// UTC timestamp when the file was restored, or `null` if still in trash.
  final DateTime? restoredAt;

  /// Optional foreign key referencing the corresponding `action_log` entry.
  final int? actionLogId;

  /// Returns a copy of this entry with the given fields replaced.
  TrashIndexEntry copyWith({
    int? id,
    String? originalPath,
    String? holdingPath,
    int? sizeBytes,
    DateTime? deletedAt,
    DateTime? expiresAt,
    DateTime? restoredAt,
    int? actionLogId,
  }) {
    return TrashIndexEntry(
      id: id ?? this.id,
      originalPath: originalPath ?? this.originalPath,
      holdingPath: holdingPath ?? this.holdingPath,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      deletedAt: deletedAt ?? this.deletedAt,
      expiresAt: expiresAt ?? this.expiresAt,
      restoredAt: restoredAt ?? this.restoredAt,
      actionLogId: actionLogId ?? this.actionLogId,
    );
  }
}
