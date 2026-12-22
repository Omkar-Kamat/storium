/// Immutable record in the `ignored_items` table.
class IgnoredItemEntry {
  /// Creates an [IgnoredItemEntry].
  const IgnoredItemEntry({
    required this.path,
    required this.itemType,
    required this.ignoredAt,
    this.id,
    this.reason,
  });

  /// Database primary key, or `null` before insertion.
  final int? id;

  /// File, folder, or item identifier that was ignored.
  final String path;

  /// Kind of ignored item (e.g. `file`, `folder`, `duplicate_group`).
  final String itemType;

  /// Optional user-facing reason or note.
  final String? reason;

  /// UTC timestamp when the item was ignored.
  final DateTime ignoredAt;

  /// Returns a copy of this entry with the given fields replaced.
  IgnoredItemEntry copyWith({
    int? id,
    String? path,
    String? itemType,
    String? reason,
    DateTime? ignoredAt,
  }) {
    return IgnoredItemEntry(
      id: id ?? this.id,
      path: path ?? this.path,
      itemType: itemType ?? this.itemType,
      reason: reason ?? this.reason,
      ignoredAt: ignoredAt ?? this.ignoredAt,
    );
  }
}
