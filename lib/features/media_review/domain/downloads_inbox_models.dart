import '../../../core/database/models/trash_index_entry.dart';
import '../../../core/services/safe_file_mover.dart';
import '../../automation/domain/sorting_rule_models.dart';

/// A single file waiting for triage in the Downloads inbox.
class DownloadsInboxItem {
  /// Creates a [DownloadsInboxItem].
  const DownloadsInboxItem({
    required this.path,
    required this.name,
    required this.extension,
    required this.sizeBytes,
    required this.modifiedAt,
    required this.categoryLabel,
    this.matchedRule,
    this.suggestedDestination,
  });

  /// Full path to the file in Downloads.
  final String path;

  /// Base file name.
  final String name;

  /// Lowercase extension without leading dot.
  final String extension;

  /// File size in bytes.
  final int sizeBytes;

  /// Last modified timestamp (newest arrivals appear first).
  final DateTime modifiedAt;

  /// Plain-language category label (`PDF`, `Photo`, `Audio`, `Archive`, etc.).
  final String categoryLabel;

  /// Matching user sorting rule, if any.
  final SortingRule? matchedRule;

  /// Suggested destination folder path (from [matchedRule] or file type).
  final String? suggestedDestination;
}

/// Decision taken on a [DownloadsInboxItem].
enum DownloadsInboxDecision {
  /// Keep the file in Downloads for now.
  keep,

  /// File the item into a destination folder.
  file,

  /// Move the item to Safe Trash.
  delete,
}

/// Undo handle for a single Downloads inbox decision.
class DownloadsInboxUndoRecord {
  /// Creates a [DownloadsInboxUndoRecord].
  const DownloadsInboxUndoRecord({
    required this.item,
    required this.decision,
    this.moveRecord,
    this.trashEntry,
  });

  /// The item that was acted upon.
  final DownloadsInboxItem item;

  /// The decision that was applied.
  final DownloadsInboxDecision decision;

  /// Move record if [decision] was [DownloadsInboxDecision.file].
  final SafeMoveRecord? moveRecord;

  /// Trash entry if [decision] was [DownloadsInboxDecision.delete].
  final TrashIndexEntry? trashEntry;
}
