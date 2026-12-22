/// Immutable record in the `inbox_items` table for the V2 File Inbox.
class InboxItemEntry {
  /// Creates an [InboxItemEntry].
  const InboxItemEntry({
    required this.path,
    required this.source,
    required this.name,
    required this.mediaType,
    required this.sizeBytes,
    required this.modifiedAt,
    required this.detectedAt,
    this.id,
    this.reviewStatus = 'pending',
    this.reviewedAt,
    this.reviewAction,
    this.suggestedDestination,
  });

  /// Database primary key, or `null` before insertion.
  final int? id;

  /// Unique absolute path of the file in the inbox.
  final String path;

  /// Origin bucket (e.g. `downloads`, `media`, `documents`, `audio`).
  final String source;

  /// Display file name.
  final String name;

  /// File kind (`photo`, `video`, `audio`, `document`, `other`).
  final String mediaType;

  /// File size in bytes.
  final int sizeBytes;

  /// UTC modification timestamp of the file.
  final DateTime modifiedAt;

  /// UTC timestamp when the item entered the inbox.
  final DateTime detectedAt;

  /// Review status (`pending`, `reviewed`, `filed`, `trashed`, `kept`, `skipped`).
  final String reviewStatus;

  /// UTC timestamp when the item was reviewed, or `null` if still pending.
  final DateTime? reviewedAt;

  /// Action taken during review, if any.
  final String? reviewAction;

  /// Optional learned or rule-suggested destination folder.
  final String? suggestedDestination;

  /// Returns a copy of this entry with the given fields replaced.
  InboxItemEntry copyWith({
    int? id,
    String? path,
    String? source,
    String? name,
    String? mediaType,
    int? sizeBytes,
    DateTime? modifiedAt,
    DateTime? detectedAt,
    String? reviewStatus,
    DateTime? reviewedAt,
    String? reviewAction,
    String? suggestedDestination,
  }) {
    return InboxItemEntry(
      id: id ?? this.id,
      path: path ?? this.path,
      source: source ?? this.source,
      name: name ?? this.name,
      mediaType: mediaType ?? this.mediaType,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      modifiedAt: modifiedAt ?? this.modifiedAt,
      detectedAt: detectedAt ?? this.detectedAt,
      reviewStatus: reviewStatus ?? this.reviewStatus,
      reviewedAt: reviewedAt ?? this.reviewedAt,
      reviewAction: reviewAction ?? this.reviewAction,
      suggestedDestination: suggestedDestination ?? this.suggestedDestination,
    );
  }
}
