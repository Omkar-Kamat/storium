/// Immutable record in the `recommendations` table for V2 Home & Auto Care.
class RecommendationEntry {
  /// Creates a [RecommendationEntry].
  const RecommendationEntry({
    required this.type,
    required this.createdAt,
    required this.updatedAt,
    this.id,
    this.title = '',
    this.description = '',
    this.targetPath,
    this.sizeBytes = 0,
    this.priority = 0,
    this.status = 'active',
    this.snoozedUntil,
  });

  /// Database primary key, or `null` before insertion.
  final int? id;

  /// Recommendation category (e.g. `junk_cleanup`, `duplicates`, `updates`).
  final String type;

  /// Plain-language title shown to the user.
  final String title;

  /// Plain-language summary of what the recommendation does.
  final String description;

  /// Optional target path or folder associated with this recommendation.
  final String? targetPath;

  /// Estimated reclaimable or affected bytes.
  final int sizeBytes;

  /// Ranking priority (higher values appear first).
  final int priority;

  /// Lifecycle status (`active`, `snoozed`, `dismissed`, `completed`).
  final String status;

  /// Optional UTC timestamp until which the recommendation is snoozed.
  final DateTime? snoozedUntil;

  /// UTC timestamp when the recommendation was created.
  final DateTime createdAt;

  /// UTC timestamp when the recommendation was last updated.
  final DateTime updatedAt;

  /// Returns a copy of this entry with the given fields replaced.
  RecommendationEntry copyWith({
    int? id,
    String? type,
    String? title,
    String? description,
    String? targetPath,
    int? sizeBytes,
    int? priority,
    String? status,
    DateTime? snoozedUntil,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return RecommendationEntry(
      id: id ?? this.id,
      type: type ?? this.type,
      title: title ?? this.title,
      description: description ?? this.description,
      targetPath: targetPath ?? this.targetPath,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      priority: priority ?? this.priority,
      status: status ?? this.status,
      snoozedUntil: snoozedUntil ?? this.snoozedUntil,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
