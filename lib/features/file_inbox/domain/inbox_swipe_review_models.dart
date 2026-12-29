import 'dart:typed_data';

import '../../../core/database/models/favourite_folder_entry.dart';
import '../../../core/services/learned_filing_preferences_models.dart';
import '../../../core/services/safe_file_mover.dart';
import 'file_inbox_models.dart';

/// Display mode for the unified review workspace.
enum InboxReviewMode {
  /// Focused single-file card stack with gestures, buttons, and keyboard control.
  single('single', 'Single'),

  /// Multi-select grid view with batch actions.
  grid('grid', 'Grid'),

  /// Large preview stage paired with a horizontal thumbnail filmstrip.
  filmstrip('filmstrip', 'Filmstrip');

  const InboxReviewMode(this.storageValue, this.label);

  /// Persisted string representation.
  final String storageValue;

  /// Human-friendly label.
  final String label;

  /// Parses an [InboxReviewMode] from [value], defaulting to [single].
  static InboxReviewMode fromStorageValue(String? value) {
    return InboxReviewMode.values.firstWhere(
      (mode) => mode.storageValue == value,
      orElse: () => InboxReviewMode.single,
    );
  }
}

/// Review decision applied to one or more [FileInboxItem]s.
enum InboxSwipeDecision {
  /// Stage item(s) in the Review Tray (not yet moved to Recovery).
  removeToTray,

  /// Mark item(s) as kept in place.
  keep,

  /// Defer item to decide later.
  later,

  /// File item(s) into a favourite destination folder.
  fileToFolder,
}

/// Record of a single [FileInboxItem] moved into a destination folder.
class InboxFiledRecord {
  /// Creates an [InboxFiledRecord].
  const InboxFiledRecord({
    required this.item,
    required this.destinationFolder,
    required this.moveRecord,
  });

  /// Original inbox item before moving.
  final FileInboxItem item;

  /// Destination folder path.
  final String destinationFolder;

  /// Underlying [SafeMoveRecord] for `action_log` undo.
  final SafeMoveRecord moveRecord;
}

/// Outcome of filing one or more [FileInboxItem]s into a favourite folder.
class InboxFileMoveResult {
  /// Creates an [InboxFileMoveResult].
  const InboxFileMoveResult({
    this.moved = const <InboxFiledRecord>[],
    this.failures = const <String>[],
    this.preferenceOffer,
  });

  /// Successfully moved item records.
  final List<InboxFiledRecord> moved;

  /// Human-readable errors for any items that failed to move.
  final List<String> failures;

  /// Optional one-time offer to remember a detected filing destination pattern.
  final FilingPreferenceOffer? preferenceOffer;
}

/// Full-size preview payload for [FileInboxItem].
class InboxFullPreviewData {
  /// Creates an [InboxFullPreviewData].
  const InboxFullPreviewData({
    required this.item,
    this.imageBytes,
    this.textPreview,
    this.isTruncated = false,
    this.errorMessage,
  });

  /// Item being previewed.
  final FileInboxItem item;

  /// Full-resolution image bytes when [item] is a photo.
  final Uint8List? imageBytes;

  /// Extracted text snippet when [item] is a text/document file.
  final String? textPreview;

  /// Whether [textPreview] was truncated to the preview limit.
  final bool isTruncated;

  /// Optional error message if full preview could not be loaded.
  final String? errorMessage;
}

/// A staged file-to-folder decision awaiting final commit.
class StagedFileDecision {
  /// Creates a [StagedFileDecision].
  const StagedFileDecision({
    required this.item,
    required this.target,
  });

  /// File staged to be moved.
  final FileInboxItem item;

  /// Destination favourite folder.
  final FavouriteFolderEntry target;
}

/// Serializable target folder reference for persisted staged file decisions.
class StagedFileTarget {
  /// Creates a [StagedFileTarget].
  const StagedFileTarget({
    required this.filePath,
    required this.folderPath,
    required this.folderLabel,
  });

  /// Deserializes a [StagedFileTarget] from JSON.
  factory StagedFileTarget.fromJson(Map<String, Object?> json) {
    return StagedFileTarget(
      filePath: (json['filePath'] as String?) ?? '',
      folderPath: (json['folderPath'] as String?) ?? '',
      folderLabel: (json['folderLabel'] as String?) ?? '',
    );
  }

  /// Path of the staged file.
  final String filePath;

  /// Destination folder path.
  final String folderPath;

  /// Destination folder display label.
  final String folderLabel;

  /// Serializes this target to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
    'filePath': filePath,
    'folderPath': folderPath,
    'folderLabel': folderLabel,
  };
}

/// Final summary of every affected file staged before commit.
class ReviewCommitSummary {
  /// Creates a [ReviewCommitSummary].
  const ReviewCommitSummary({
    this.removals = const <FileInboxItem>[],
    this.filings = const <StagedFileDecision>[],
    this.keeps = const <FileInboxItem>[],
    this.deferred = const <FileInboxItem>[],
  });

  /// Files staged to move to Recovery.
  final List<FileInboxItem> removals;

  /// Files staged to move to favourite folders.
  final List<StagedFileDecision> filings;

  /// Files staged to mark as kept in place.
  final List<FileInboxItem> keeps;

  /// Files deferred for later.
  final List<FileInboxItem> deferred;

  /// Total files that will be modified or recorded on commit.
  int get totalAffectedCount => removals.length + filings.length + keeps.length;

  /// Total bytes of files staged for Recovery.
  int get totalRemovalBytes =>
      removals.fold<int>(0, (sum, item) => sum + item.sizeBytes);

  /// Total bytes of files staged for filing.
  int get totalFilingBytes =>
      filings.fold<int>(0, (sum, entry) => sum + entry.item.sizeBytes);

  /// Whether there is at least one staged decision to commit.
  bool get hasChanges => totalAffectedCount > 0;
}

/// Result of committing all staged review decisions.
class ReviewCommitResult {
  /// Creates a [ReviewCommitResult].
  const ReviewCommitResult({
    this.trashedCount = 0,
    this.filedCount = 0,
    this.keptCount = 0,
    this.savedBytes = 0,
    this.failures = const <String>[],
  });

  /// Number of files moved to Recovery.
  final int trashedCount;

  /// Number of files moved to destination folders.
  final int filedCount;

  /// Number of files marked as kept in place.
  final int keptCount;

  /// Total bytes moved to Recovery.
  final int savedBytes;

  /// Human-readable error messages for any failed items.
  final List<String> failures;

  /// Total files committed across all operations.
  int get totalCommitted => trashedCount + filedCount + keptCount;
}

/// Persisted resumable state for an Inbox Swipe Review session.
class InboxSwipeSessionState {
  /// Creates an [InboxSwipeSessionState].
  const InboxSwipeSessionState({
    required this.queuePaths,
    required this.currentIndex,
    required this.reviewTrayPaths,
    required this.laterPaths,
    required this.keptCount,
    required this.filedCount,
    required this.trashedCount,
    required this.savedBytes,
    required this.viewMode,
    required this.updatedAt,
    this.stagedKeepPaths = const <String>[],
    this.stagedFiles = const <StagedFileTarget>[],
    this.smartSessionKind,
    this.isGrouped = false,
  });

  /// Deserializes an [InboxSwipeSessionState] from JSON.
  factory InboxSwipeSessionState.fromJson(Map<String, Object?> json) {
    final queueRaw = json['queuePaths'];
    final trayRaw = json['reviewTrayPaths'];
    final laterRaw = json['laterPaths'];
    final stagedKeepRaw = json['stagedKeepPaths'];
    final stagedFilesRaw = json['stagedFiles'];
    return InboxSwipeSessionState(
      queuePaths: queueRaw is List
          ? queueRaw.whereType<String>().toList(growable: false)
          : const <String>[],
      currentIndex: (json['currentIndex'] as int?) ?? 0,
      reviewTrayPaths: trayRaw is List
          ? trayRaw.whereType<String>().toList(growable: false)
          : const <String>[],
      laterPaths: laterRaw is List
          ? laterRaw.whereType<String>().toList(growable: false)
          : const <String>[],
      keptCount: (json['keptCount'] as int?) ?? 0,
      filedCount: (json['filedCount'] as int?) ?? 0,
      trashedCount: (json['trashedCount'] as int?) ?? 0,
      savedBytes: (json['savedBytes'] as int?) ?? 0,
      viewMode: InboxReviewMode.fromStorageValue(json['viewMode'] as String?),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        (json['updatedAtMs'] as int?) ?? 0,
        isUtc: true,
      ),
      stagedKeepPaths: stagedKeepRaw is List
          ? stagedKeepRaw.whereType<String>().toList(growable: false)
          : const <String>[],
      stagedFiles: stagedFilesRaw is List
          ? stagedFilesRaw
                .whereType<Map<Object?, Object?>>()
                .map(
                  (entry) => StagedFileTarget.fromJson(
                    entry.map((k, v) => MapEntry(k.toString(), v)),
                  ),
                )
                .where((entry) => entry.filePath.isNotEmpty)
                .toList(growable: false)
          : const <StagedFileTarget>[],
      smartSessionKind: json['smartSessionKind'] as String?,
      isGrouped: (json['isGrouped'] as bool?) ?? false,
    );
  }

  /// Ordered file paths in the review queue.
  final List<String> queuePaths;

  /// Current position in [queuePaths].
  final int currentIndex;

  /// Paths currently staged in the Review Tray.
  final List<String> reviewTrayPaths;

  /// Paths deferred for later in this session.
  final List<String> laterPaths;

  /// Number of items kept in place during this session.
  final int keptCount;

  /// Number of items filed into folders during this session.
  final int filedCount;

  /// Number of items confirmed moved to Recovery during this session.
  final int trashedCount;

  /// Total bytes moved to Recovery during this session.
  final int savedBytes;

  /// Active review mode (`single`, `grid`, or `filmstrip`).
  final InboxReviewMode viewMode;

  /// UTC timestamp of the last session update.
  final DateTime updatedAt;

  /// Paths staged to be marked as kept in place on commit.
  final List<String> stagedKeepPaths;

  /// Files staged to be moved to favourite folders on commit.
  final List<StagedFileTarget> stagedFiles;

  /// Active smart session identifier, if any.
  final String? smartSessionKind;

  /// Whether grouped review mode is enabled.
  final bool isGrouped;

  /// Whether there is still work to resume (remaining cards or staged items).
  bool get hasPendingWork =>
      currentIndex < queuePaths.length ||
      reviewTrayPaths.isNotEmpty ||
      stagedKeepPaths.isNotEmpty ||
      stagedFiles.isNotEmpty;

  /// Serializes this session state to a JSON-compatible map.
  Map<String, Object?> toJson() {
    return <String, Object?>{
      'queuePaths': queuePaths,
      'currentIndex': currentIndex,
      'reviewTrayPaths': reviewTrayPaths,
      'laterPaths': laterPaths,
      'keptCount': keptCount,
      'filedCount': filedCount,
      'trashedCount': trashedCount,
      'savedBytes': savedBytes,
      'viewMode': viewMode.storageValue,
      'updatedAtMs': updatedAt.toUtc().millisecondsSinceEpoch,
      'stagedKeepPaths': stagedKeepPaths,
      'stagedFiles': stagedFiles.map((e) => e.toJson()).toList(growable: false),
      if (smartSessionKind != null) 'smartSessionKind': smartSessionKind,
      'isGrouped': isGrouped,
    };
  }
}
