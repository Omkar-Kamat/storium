import '../../../core/database/models/rule_entry.dart';
import '../../../core/database/models/trash_index_entry.dart';
import '../../../core/services/safe_file_mover.dart';

/// Supported condition types for user-created sorting rules.
enum RuleConditionField {
  /// Matches when the filename (case-insensitive) contains a keyword.
  nameContains('name_contains', 'File name contains'),

  /// Matches when the file extension equals one of the comma-separated values.
  extensionIs('extension_is', 'File extension is'),

  /// Matches a broad file category (`receipt`, `document`, `image`, `audio`, `video`, `archive`, `installer`).
  fileCategory('file_category', 'File type is'),

  /// Matches when the file was last modified more than N days ago.
  olderThanDays('older_than_days', 'Older than (days)');

  const RuleConditionField(this.storageValue, this.label);

  /// Value stored in SQLite `rules.rule_type`.
  final String storageValue;

  /// Friendly label shown in the rule form.
  final String label;

  /// Parses a stored [value] into a [RuleConditionField], defaulting to [nameContains].
  static RuleConditionField fromStorage(String value) {
    for (final field in RuleConditionField.values) {
      if (field.storageValue == value) {
        return field;
      }
    }
    return RuleConditionField.nameContains;
  }
}

/// Supported actions when a sorting rule matches a file.
enum RuleActionType {
  /// Moves the file into the configured destination folder.
  moveToFolder('move', 'Move to folder'),

  /// Flags/moves the file to Safe Trash after explicit user confirmation.
  stageToTrash('stage_trash', 'Move to Safe Trash (with confirmation)');

  const RuleActionType(this.storageValue, this.label);

  /// Value stored in SQLite `rules.action`.
  final String storageValue;

  /// Friendly label shown in the rule form.
  final String label;

  /// Parses a stored [value] into a [RuleActionType], defaulting to [moveToFolder].
  static RuleActionType fromStorage(String value) {
    for (final action in RuleActionType.values) {
      if (action.storageValue == value) {
        return action;
      }
    }
    return RuleActionType.moveToFolder;
  }
}

/// Friendly sorting rule backed by the SQLite `rules` table.
class SortingRule {
  /// Creates a [SortingRule].
  const SortingRule({
    required this.name,
    required this.conditionField,
    required this.pattern,
    required this.actionType,
    required this.createdAt,
    required this.updatedAt,
    this.id,
    this.destination,
    this.isEnabled = true,
    this.priority = 0,
  });

  /// Converts a database [RuleEntry] into a [SortingRule].
  factory SortingRule.fromEntry(RuleEntry entry) {
    return SortingRule(
      id: entry.id,
      name: entry.name,
      conditionField: RuleConditionField.fromStorage(entry.ruleType),
      pattern: entry.pattern,
      actionType: RuleActionType.fromStorage(entry.action),
      destination: entry.destination,
      isEnabled: entry.isEnabled,
      priority: entry.priority,
      createdAt: entry.createdAt,
      updatedAt: entry.updatedAt,
    );
  }

  /// Database primary key, or `null` before insertion.
  final int? id;

  /// Friendly rule name (e.g. `Receipts go to Finance`).
  final String name;

  /// Condition evaluated against candidate files.
  final RuleConditionField conditionField;

  /// Match expression (keyword, extensions, category name, or day count).
  final String pattern;

  /// Action taken when the rule matches.
  final RuleActionType actionType;

  /// Destination folder path (or friendly folder name) for [RuleActionType.moveToFolder].
  final String? destination;

  /// Whether this rule is active.
  final bool isEnabled;

  /// Evaluation priority (lower runs first).
  final int priority;

  /// Creation timestamp (UTC).
  final DateTime createdAt;

  /// Last update timestamp (UTC).
  final DateTime updatedAt;

  /// Converts this rule back into a database [RuleEntry].
  RuleEntry toEntry() {
    return RuleEntry(
      id: id,
      name: name,
      ruleType: conditionField.storageValue,
      pattern: pattern,
      action: actionType.storageValue,
      destination: destination,
      isEnabled: isEnabled,
      priority: priority,
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
  }

  /// Human-readable summary of what this rule does.
  String get summary {
    final conditionText = switch (conditionField) {
      RuleConditionField.nameContains => 'name contains "$pattern"',
      RuleConditionField.extensionIs => 'extension is $pattern',
      RuleConditionField.fileCategory => 'type is $pattern',
      RuleConditionField.olderThanDays => 'older than $pattern days',
    };
    final actionText = switch (actionType) {
      RuleActionType.moveToFolder =>
        'move to ${destination?.isNotEmpty == true ? destination : "chosen folder"}',
      RuleActionType.stageToTrash => 'move to Safe Trash',
    };
    return 'When $conditionText → $actionText';
  }

  /// Evaluates whether a file with [fileName] and [modifiedAt] matches this rule.
  bool matches({
    required String fileName,
    required DateTime modifiedAt,
    DateTime? now,
  }) {
    if (!isEnabled) {
      return false;
    }
    final trimmed = pattern.trim();
    if (trimmed.isEmpty) {
      return false;
    }

    final lowerName = fileName.toLowerCase();
    switch (conditionField) {
      case RuleConditionField.nameContains:
        final keywords = trimmed
            .split(',')
            .map((k) => k.trim().toLowerCase())
            .where((k) => k.isNotEmpty);
        return keywords.any(lowerName.contains);

      case RuleConditionField.extensionIs:
        final dot = lowerName.lastIndexOf('.');
        if (dot < 0 || dot == lowerName.length - 1) {
          return false;
        }
        final ext = lowerName.substring(dot + 1);
        final allowed = trimmed
            .split(',')
            .map((e) => e.trim().toLowerCase().replaceFirst('.', ''))
            .where((e) => e.isNotEmpty);
        return allowed.contains(ext);

      case RuleConditionField.fileCategory:
        return _matchesCategory(lowerName, trimmed.toLowerCase());

      case RuleConditionField.olderThanDays:
        final days = int.tryParse(trimmed);
        if (days == null || days < 0) {
          return false;
        }
        final ref = now ?? DateTime.now();
        return ref.difference(modifiedAt).inDays >= days;
    }
  }

  static bool _matchesCategory(String lowerName, String category) {
    final dot = lowerName.lastIndexOf('.');
    final ext =
        (dot >= 0 && dot < lowerName.length - 1) ? lowerName.substring(dot + 1) : '';
    switch (category) {
      case 'receipt':
      case 'receipts':
        return lowerName.contains('receipt') ||
            lowerName.contains('invoice') ||
            lowerName.contains('tax') ||
            lowerName.contains('bill');
      case 'document':
      case 'documents':
        return const <String>{
          'pdf',
          'txt',
          'md',
          'csv',
          'doc',
          'docx',
          'odt',
          'rtf',
          'xlsx',
          'ods',
          'json',
        }.contains(ext);
      case 'audio':
        return const <String>{
          'mp3',
          'wav',
          'flac',
          'aac',
          'ogg',
          'm4a',
          'opus',
        }.contains(ext);
      case 'image':
      case 'images':
      case 'photo':
      case 'photos':
        return const <String>{
          'png',
          'jpg',
          'jpeg',
          'webp',
          'gif',
          'bmp',
          'heic',
        }.contains(ext);
      case 'video':
      case 'videos':
        return const <String>{
          'mp4',
          'mkv',
          'avi',
          'mov',
          'webm',
        }.contains(ext);
      case 'archive':
      case 'archives':
        return const <String>{
          'zip',
          'tar',
          'gz',
          'xz',
          '7z',
          'rar',
        }.contains(ext);
      case 'installer':
      case 'installers':
        return const <String>{
          'deb',
          'rpm',
          'appimage',
          'iso',
        }.contains(ext);
      default:
        return false;
    }
  }

  /// Returns a copy with updated fields.
  SortingRule copyWith({
    int? id,
    String? name,
    RuleConditionField? conditionField,
    String? pattern,
    RuleActionType? actionType,
    String? destination,
    bool? isEnabled,
    int? priority,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return SortingRule(
      id: id ?? this.id,
      name: name ?? this.name,
      conditionField: conditionField ?? this.conditionField,
      pattern: pattern ?? this.pattern,
      actionType: actionType ?? this.actionType,
      destination: destination ?? this.destination,
      isEnabled: isEnabled ?? this.isEnabled,
      priority: priority ?? this.priority,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

/// A file matched by a [SortingRule] during preview or triage.
class RuleMatchCandidate {
  /// Creates a [RuleMatchCandidate].
  const RuleMatchCandidate({
    required this.path,
    required this.name,
    required this.sizeBytes,
    required this.modifiedAt,
    required this.rule,
    this.resolvedDestination,
  });

  /// Full path to the matched file.
  final String path;

  /// Base file name.
  final String name;

  /// File size in bytes.
  final int sizeBytes;

  /// File modification timestamp.
  final DateTime modifiedAt;

  /// Rule that matched this file.
  final SortingRule rule;

  /// Resolved destination directory path (if [SortingRule.actionType] is move).
  final String? resolvedDestination;
}

/// Result of applying confirmed [RuleMatchCandidate] actions.
class RuleApplyResult {
  /// Creates a [RuleApplyResult].
  const RuleApplyResult({
    required this.movedRecords,
    required this.trashedEntries,
    required this.failures,
  });

  /// Files safely moved to destination folders.
  final List<SafeMoveRecord> movedRecords;

  /// Files safely moved to Safe Trash holding area.
  final List<TrashIndexEntry> trashedEntries;

  /// Error messages for any items that failed.
  final List<String> failures;

  /// Total files successfully processed.
  int get totalProcessed => movedRecords.length + trashedEntries.length;
}
