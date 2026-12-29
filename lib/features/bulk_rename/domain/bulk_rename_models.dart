import '../../../core/operations/operation_models.dart';

/// Case conversion modes supported by bulk rename (`REN-02`).
enum RenameCaseMode {
  /// Leave letter casing unchanged.
  none('Keep original'),

  /// Convert name to `lowercase`.
  lowercase('lowercase'),

  /// Convert name to `UPPERCASE`.
  uppercase('UPPERCASE'),

  /// Convert words to `Title Case`.
  titleCase('Title Case'),

  /// Capitalise only the first character (`Sentence case`).
  sentenceCase('Sentence case');

  const RenameCaseMode(this.label);

  /// Human-readable label for UI controls.
  final String label;
}

/// Date formatting options for date-based naming (`REN-03`).
enum RenameDateFormat {
  /// `2026-12-29`
  isoDate('YYYY-MM-DD'),

  /// `20261229`
  compactDate('YYYYMMDD'),

  /// `29-12-2026`
  dayMonthYear('DD-MM-YYYY'),

  /// `2026-12`
  yearMonth('YYYY-MM');

  const RenameDateFormat(this.label);

  /// Human-readable label for UI controls.
  final String label;
}

/// Where a formatted date token is placed in the filename (`REN-03`).
enum RenameDatePosition {
  /// Do not insert a date.
  none('None'),

  /// Prepend date before the stem.
  prefix('Prefix'),

  /// Append date after the stem.
  suffix('Suffix'),

  /// Replace the stem with the date.
  replace('Replace name');

  const RenameDatePosition(this.label);

  /// Human-readable label for UI controls.
  final String label;
}

/// Where sequential numbering is placed in the filename (`REN-03`).
enum RenameSequencePosition {
  /// Do not insert sequence numbers.
  none('None'),

  /// Prepend sequence number before the stem.
  prefix('Prefix'),

  /// Append sequence number after the stem.
  suffix('Suffix');

  const RenameSequencePosition(this.label);

  /// Human-readable label for UI controls.
  final String label;
}

/// Configuration for a bulk rename batch (`REN-01` to `REN-04`).
class BulkRenameRuleConfig {
  /// Creates a [BulkRenameRuleConfig].
  const BulkRenameRuleConfig({
    this.findText = '',
    this.replaceText = '',
    this.caseSensitiveFind = false,
    this.useRegex = false,
    this.applyToExtension = false,
    this.prefix = '',
    this.suffix = '',
    this.caseMode = RenameCaseMode.none,
    this.sequencePosition = RenameSequencePosition.none,
    this.sequenceStart = 1,
    this.sequenceStep = 1,
    this.sequencePadding = 3,
    this.sequenceSeparator = '_',
    this.datePosition = RenameDatePosition.none,
    this.dateFormat = RenameDateFormat.isoDate,
    this.preferMediaDateTaken = true,
    this.template = '',
  });

  /// Substring or regular expression to find.
  final String findText;

  /// Replacement text for matches of [findText].
  final String replaceText;

  /// Whether [findText] matching is case-sensitive.
  final bool caseSensitiveFind;

  /// Whether [findText] is interpreted as a regular expression.
  final bool useRegex;

  /// Whether text replacement and case conversion also apply to the extension.
  final bool applyToExtension;

  /// Text prepended to the stem.
  final String prefix;

  /// Text appended to the stem.
  final String suffix;

  /// Case conversion applied to the stem (and extension if [applyToExtension]).
  final RenameCaseMode caseMode;

  /// Sequential numbering placement.
  final RenameSequencePosition sequencePosition;

  /// Starting number for sequential numbering.
  final int sequenceStart;

  /// Increment per file for sequential numbering.
  final int sequenceStep;

  /// Minimum zero-padded width for sequence numbers (e.g., `3` -> `001`).
  final int sequencePadding;

  /// Separator inserted between sequence number and stem.
  final String sequenceSeparator;

  /// Date placement.
  final RenameDatePosition datePosition;

  /// Date formatting style.
  final RenameDateFormat dateFormat;

  /// Prefer media capture date (`dateTaken`) over file modified timestamp.
  final bool preferMediaDateTaken;

  /// Optional metadata template (e.g. `{date}_{stem}_{seq}`). When non-empty,
  /// overrides stem generation before prefix/suffix/case/find-replace.
  final String template;

  /// Returns a copy with updated fields.
  BulkRenameRuleConfig copyWith({
    String? findText,
    String? replaceText,
    bool? caseSensitiveFind,
    bool? useRegex,
    bool? applyToExtension,
    String? prefix,
    String? suffix,
    RenameCaseMode? caseMode,
    RenameSequencePosition? sequencePosition,
    int? sequenceStart,
    int? sequenceStep,
    int? sequencePadding,
    String? sequenceSeparator,
    RenameDatePosition? datePosition,
    RenameDateFormat? dateFormat,
    bool? preferMediaDateTaken,
    String? template,
  }) {
    return BulkRenameRuleConfig(
      findText: findText ?? this.findText,
      replaceText: replaceText ?? this.replaceText,
      caseSensitiveFind: caseSensitiveFind ?? this.caseSensitiveFind,
      useRegex: useRegex ?? this.useRegex,
      applyToExtension: applyToExtension ?? this.applyToExtension,
      prefix: prefix ?? this.prefix,
      suffix: suffix ?? this.suffix,
      caseMode: caseMode ?? this.caseMode,
      sequencePosition: sequencePosition ?? this.sequencePosition,
      sequenceStart: sequenceStart ?? this.sequenceStart,
      sequenceStep: sequenceStep ?? this.sequenceStep,
      sequencePadding: sequencePadding ?? this.sequencePadding,
      sequenceSeparator: sequenceSeparator ?? this.sequenceSeparator,
      datePosition: datePosition ?? this.datePosition,
      dateFormat: dateFormat ?? this.dateFormat,
      preferMediaDateTaken: preferMediaDateTaken ?? this.preferMediaDateTaken,
      template: template ?? this.template,
    );
  }
}

/// Input file/folder metadata for bulk rename preview and execution.
class BulkRenameItemInput {
  /// Creates a [BulkRenameItemInput].
  const BulkRenameItemInput({
    required this.path,
    this.isDirectory = false,
    this.sizeBytes = 0,
    this.modifiedAt,
    this.dateTaken,
    this.width,
    this.height,
    this.durationMs,
    this.category,
    this.isProtected = false,
  });

  /// Full normalized path of the item.
  final String path;

  /// Whether this item is a directory.
  final bool isDirectory;

  /// Size in bytes.
  final int sizeBytes;

  /// File modified timestamp.
  final DateTime? modifiedAt;

  /// Media capture date (EXIF / container tag) when available.
  final DateTime? dateTaken;

  /// Media pixel width when available.
  final int? width;

  /// Media pixel height when available.
  final int? height;

  /// Media duration in milliseconds when available.
  final int? durationMs;

  /// Storage category label (e.g. `photo`, `video`, `document`).
  final String? category;

  /// Whether the path is protected from modification by `SafetyPolicy`.
  final bool isProtected;
}

/// Validation and conflict states detected during rename preview (`REN-06`).
enum RenameIssueKind {
  /// Valid rename with no conflicts.
  none,

  /// Proposed name matches the original name.
  unchanged,

  /// Invalid filename (empty, `.`, `..`, `/`, `\0`, control chars, > 255 bytes,
  /// or invalid regex).
  invalidName,

  /// Two or more items in the batch resolve to the same target path.
  intraBatchCollision,

  /// Target path already exists on disk (and is not vacated by this batch).
  diskCollision,

  /// Case-only rename or case-insensitive collision detected.
  caseSensitivityConflict,

  /// Target or source is protected by `SafetyPolicy`.
  protectedPath,
}

/// Per-item live before/after preview entry (`REN-05`, `REN-06`).
class BulkRenamePreviewItem {
  /// Creates a [BulkRenamePreviewItem].
  const BulkRenamePreviewItem({
    required this.sourcePath,
    required this.parentDirectory,
    required this.originalName,
    required this.proposedName,
    required this.proposedPath,
    this.issue = RenameIssueKind.none,
    this.issueMessage,
    this.isCycleMember = false,
    this.isCaseOnlyChange = false,
    this.isWarningOnly = false,
  });

  /// Original full path.
  final String sourcePath;

  /// Parent directory path.
  final String parentDirectory;

  /// Original filename (basename).
  final String originalName;

  /// Proposed filename (basename).
  final String proposedName;

  /// Proposed full path.
  final String proposedPath;

  /// Validation/conflict issue kind.
  final RenameIssueKind issue;

  /// Plain-language explanation of [issue], if any.
  final String? issueMessage;

  /// Whether this item participates in a cyclic or chained rename (`REN-07`).
  final bool isCycleMember;

  /// Whether this rename only changes letter casing.
  final bool isCaseOnlyChange;

  /// Whether [issue] is a non-blocking warning (e.g. case-only on case-sensitive FS).
  final bool isWarningOnly;

  /// Whether the filename actually changes.
  bool get isChanged => originalName != proposedName;

  /// Whether this item has a blocking error that prevents execution.
  bool get isBlocking =>
      issue != RenameIssueKind.none &&
      issue != RenameIssueKind.unchanged &&
      !isWarningOnly;
}

/// Aggregate preview result for a bulk rename batch (`REN-05`, `REN-06`, `REN-07`).
class BulkRenamePreview {
  /// Creates a [BulkRenamePreview].
  const BulkRenamePreview({
    required this.items,
    this.regexError,
  });

  /// Per-item preview rows in input order.
  final List<BulkRenamePreviewItem> items;

  /// Non-null when [BulkRenameRuleConfig.useRegex] has invalid regex syntax.
  final String? regexError;

  /// Number of items whose names will change.
  int get changedCount => items.where((i) => i.isChanged && !i.isBlocking).length;

  /// Number of items with blocking issues.
  int get blockingCount => items.where((i) => i.isBlocking).length;

  /// Number of items with non-blocking warnings.
  int get warningCount => items.where((i) => i.isWarningOnly).length;

  /// Number of items participating in cycles or chains.
  int get cycleCount => items.where((i) => i.isCycleMember).length;

  /// Whether any blocking issue or regex error prevents applying the batch.
  bool get hasBlockingIssues => regexError != null || blockingCount > 0;

  /// Whether the batch has at least one valid rename and no blocking issues.
  bool get canApply => !hasBlockingIssues && changedCount > 0;
}

/// Result of executing a bulk rename batch through `OperationPipeline` (`REN-08`).
class BulkRenameExecutionResult {
  /// Creates a [BulkRenameExecutionResult].
  const BulkRenameExecutionResult({
    required this.succeeded,
    required this.renamedCount,
    this.operationId,
    this.supportsUndo = false,
    this.operationResult,
    this.errorMessage,
  });

  /// Whether the batch completed without failure.
  final bool succeeded;

  /// Number of user items whose names were changed.
  final int renamedCount;

  /// Operation ID recorded in `OperationPipeline` for undo (`REN-08`).
  final String? operationId;

  /// Whether this completed batch can be undone.
  final bool supportsUndo;

  /// Underlying pipeline execution result when executed.
  final OperationExecutionResult? operationResult;

  /// Plain-language error message when [succeeded] is false.
  final String? errorMessage;
}
