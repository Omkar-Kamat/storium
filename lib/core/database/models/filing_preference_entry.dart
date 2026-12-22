/// Learned destination preference stored in `filing_preferences`.
class FilingPreferenceEntry {
  /// Creates a [FilingPreferenceEntry].
  const FilingPreferenceEntry({
    required this.pattern,
    required this.destinationPath,
    required this.lastUsedAt,
    required this.createdAt,
    this.id,
    this.patternType = 'keyword',
    this.usageCount = 1,
  });

  /// Database primary key, or `null` before insertion.
  final int? id;

  /// Match pattern (e.g. `.pdf`, `receipt`, or source folder name).
  final String pattern;

  /// Type of pattern (`keyword`, `extension`, `mime`, `source_folder`).
  final String patternType;

  /// Learned destination folder path.
  final String destinationPath;

  /// Number of times the user filed matching items to [destinationPath].
  final int usageCount;

  /// UTC timestamp when this preference was most recently reinforced.
  final DateTime lastUsedAt;

  /// UTC timestamp when this preference was first recorded.
  final DateTime createdAt;

  /// Returns a copy of this entry with the given fields replaced.
  FilingPreferenceEntry copyWith({
    int? id,
    String? pattern,
    String? patternType,
    String? destinationPath,
    int? usageCount,
    DateTime? lastUsedAt,
    DateTime? createdAt,
  }) {
    return FilingPreferenceEntry(
      id: id ?? this.id,
      pattern: pattern ?? this.pattern,
      patternType: patternType ?? this.patternType,
      destinationPath: destinationPath ?? this.destinationPath,
      usageCount: usageCount ?? this.usageCount,
      lastUsedAt: lastUsedAt ?? this.lastUsedAt,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
