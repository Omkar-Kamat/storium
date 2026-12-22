import 'dart:typed_data';

import '../../../core/services/learned_filing_preferences_models.dart';
import '../../../core/services/safe_file_mover.dart';
import 'file_inbox_models.dart';

/// Display mode for desktop Swipe Review 2.0.
enum InboxReviewMode {
  /// Focused single-file card stack with gestures, buttons, and keyboard control.
  single('single', 'Single'),

  /// Multi-select grid view with batch actions.
  grid('grid', 'Grid');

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
  });

  /// Deserializes an [InboxSwipeSessionState] from JSON.
  factory InboxSwipeSessionState.fromJson(Map<String, Object?> json) {
    final queueRaw = json['queuePaths'];
    final trayRaw = json['reviewTrayPaths'];
    final laterRaw = json['laterPaths'];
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

  /// Active review mode (`single` or `grid`).
  final InboxReviewMode viewMode;

  /// UTC timestamp of the last session update.
  final DateTime updatedAt;

  /// Whether there is still work to resume (remaining cards or staged tray items).
  bool get hasPendingWork =>
      currentIndex < queuePaths.length || reviewTrayPaths.isNotEmpty;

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
    };
  }
}
