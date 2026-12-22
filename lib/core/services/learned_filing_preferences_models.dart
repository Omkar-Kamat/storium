import '../database/models/filing_preference_entry.dart';

/// Pattern category for a learned filing preference.
enum FilingPatternType {
  /// Filename keyword or prefix pattern (e.g. `screenshot`, `receipt`).
  keyword('keyword', 'Name pattern'),

  /// File extension pattern (e.g. `.pdf`, `.png`).
  extension('extension', 'File extension'),

  /// Source folder name/path pattern (e.g. `Downloads`).
  sourceFolder('source_folder', 'Source folder'),

  /// Broad file type pattern (e.g. `photo`, `document`).
  fileType('file_type', 'File type');

  const FilingPatternType(this.storageValue, this.label);

  /// Persisted string value stored in `filing_preferences.pattern_type`.
  final String storageValue;

  /// Human-friendly label for UI display.
  final String label;

  /// Parses a [FilingPatternType] from [value], defaulting to [keyword].
  static FilingPatternType fromStorageValue(String value) {
    return FilingPatternType.values.firstWhere(
      (type) => type.storageValue == value,
      orElse: () => FilingPatternType.keyword,
    );
  }
}

/// Minimal local metadata for a file being filed or evaluated for suggestions.
class FilingItemMetadata {
  /// Creates a [FilingItemMetadata].
  const FilingItemMetadata({
    required this.filePath,
    required this.fileName,
    required this.fileType,
    this.sourceFolderLabel,
  });

  /// Full path to the file on disk.
  final String filePath;

  /// File name including extension.
  final String fileName;

  /// File type category (`photo`, `video`, `audio`, `document`, `archive`, `other`).
  final String fileType;

  /// Friendly label of the parent folder (e.g. `Downloads`).
  final String? sourceFolderLabel;
}

/// Locally recorded filing decision used to detect repeated filing habits.
class FilingDecisionRecord {
  /// Creates a [FilingDecisionRecord].
  const FilingDecisionRecord({
    required this.fileType,
    required this.extension,
    required this.sourceFolder,
    required this.sourceFolderLabel,
    required this.destinationPath,
    required this.destinationLabel,
    required this.recordedAt,
    this.namePattern,
  });

  /// Deserializes a [FilingDecisionRecord] from JSON.
  factory FilingDecisionRecord.fromJson(Map<String, Object?> json) {
    return FilingDecisionRecord(
      fileType: (json['fileType'] as String?) ?? 'other',
      extension: (json['extension'] as String?) ?? '',
      sourceFolder: (json['sourceFolder'] as String?) ?? '',
      sourceFolderLabel: (json['sourceFolderLabel'] as String?) ?? '',
      namePattern: json['namePattern'] as String?,
      destinationPath: (json['destinationPath'] as String?) ?? '',
      destinationLabel: (json['destinationLabel'] as String?) ?? '',
      recordedAt: DateTime.fromMillisecondsSinceEpoch(
        (json['recordedAtMs'] as int?) ?? 0,
        isUtc: true,
      ),
    );
  }

  /// Broad file type (`photo`, `video`, `audio`, `document`, `archive`, `other`).
  final String fileType;

  /// Lowercase file extension with leading dot (e.g. `.png`), or empty string.
  final String extension;

  /// Normalized parent directory path where the file came from.
  final String sourceFolder;

  /// Friendly name of the source folder (e.g. `Downloads`).
  final String sourceFolderLabel;

  /// Extracted filename keyword/prefix pattern, if any (e.g. `screenshot`).
  final String? namePattern;

  /// Normalized chosen destination folder path.
  final String destinationPath;

  /// Friendly name of the destination folder.
  final String destinationLabel;

  /// UTC timestamp when the filing decision occurred.
  final DateTime recordedAt;

  /// Serializes this record to a JSON-compatible map.
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'fileType': fileType,
      'extension': extension,
      'sourceFolder': sourceFolder,
      'sourceFolderLabel': sourceFolderLabel,
      if (namePattern != null) 'namePattern': namePattern,
      'destinationPath': destinationPath,
      'destinationLabel': destinationLabel,
      'recordedAtMs': recordedAt.toUtc().millisecondsSinceEpoch,
    };
  }
}

/// One-time prompt offered when a clear filing pattern is detected.
class FilingPreferenceOffer {
  /// Creates a [FilingPreferenceOffer].
  const FilingPreferenceOffer({
    required this.pattern,
    required this.patternType,
    required this.patternLabel,
    required this.promptText,
    required this.destinationPath,
    required this.destinationLabel,
    required this.matchCount,
  });

  /// Underlying match pattern (e.g. `screenshot`, `.pdf`, `Downloads`, `photo`).
  final String pattern;

  /// Pattern category (`keyword`, `extension`, `source_folder`, `file_type`).
  final String patternType;

  /// Human-readable plural label used in the prompt (e.g. `screenshots`).
  final String patternLabel;

  /// Prompt shown to the user (e.g. `Remember this destination for future screenshots?`).
  final String promptText;

  /// Destination folder path observed in the pattern.
  final String destinationPath;

  /// Friendly name of the destination folder.
  final String destinationLabel;

  /// Number of matching filing decisions observed.
  final int matchCount;

  /// Unique key identifying this offer so it is only shown once.
  String get offerKey => '$patternType::$pattern::$destinationPath';
}

/// Suggested destination for a file based on a remembered preference.
class FilingDestinationSuggestion {
  /// Creates a [FilingDestinationSuggestion].
  const FilingDestinationSuggestion({
    required this.preference,
    required this.destinationPath,
    required this.destinationLabel,
    required this.reasonLabel,
  });

  /// Remembered preference that produced this suggestion.
  final FilingPreferenceEntry preference;

  /// Suggested destination folder path.
  final String destinationPath;

  /// Friendly name of the suggested destination folder.
  final String destinationLabel;

  /// Plain-language explanation (e.g. `Based on your preference for screenshots`).
  final String reasonLabel;
}
