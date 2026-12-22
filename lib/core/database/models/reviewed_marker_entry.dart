/// Immutable record in the `reviewed_markers` table.
class ReviewedMarkerEntry {
  /// Creates a [ReviewedMarkerEntry].
  const ReviewedMarkerEntry({
    required this.path,
    required this.markerType,
    required this.decision,
    required this.reviewedAt,
  });

  /// File path that has been reviewed.
  final String path;

  /// Context in which the file was reviewed (e.g. `inbox`, `best_copy`).
  final String markerType;

  /// Decision recorded (e.g. `kept`, `filed`, `trashed`, `skipped`).
  final String decision;

  /// UTC timestamp when the file was marked reviewed.
  final DateTime reviewedAt;

  /// Returns a copy of this entry with the given fields replaced.
  ReviewedMarkerEntry copyWith({
    String? path,
    String? markerType,
    String? decision,
    DateTime? reviewedAt,
  }) {
    return ReviewedMarkerEntry(
      path: path ?? this.path,
      markerType: markerType ?? this.markerType,
      decision: decision ?? this.decision,
      reviewedAt: reviewedAt ?? this.reviewedAt,
    );
  }
}
