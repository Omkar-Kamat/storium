import 'folder_target_models.dart';
import 'media_models.dart';

/// Ready-made review session presets that prioritize what to review first.
enum SmartSessionKind {
  /// Screenshots detected by filename or folder conventions.
  screenshots(
    'screenshots',
    'Screenshots',
    'Clean up old captures, UI clippings, and temporary grabs.',
  ),

  /// Blurry or low-detail photos ranked from blurriest to sharpest.
  blurryPhotos(
    'blurry_photos',
    'Blurry Photos',
    'Review out-of-focus shots and motion-blurred photos first.',
  ),

  /// Exact duplicates and near-duplicate photos grouped together.
  duplicates(
    'duplicates',
    'Duplicates & Near-Duplicates',
    'Spot identical copies and burst-shot lookalikes to trim.',
  ),

  /// Videos ordered from largest file size to smallest.
  largestVideos(
    'largest_videos',
    'Largest Videos',
    'Reclaim the most space fast by reviewing your heaviest clips.',
  ),

  /// Photos, videos, and audio captured or modified this month.
  thisMonthsMedia(
    'this_months_media',
    "This Month's New Media",
    'Sort and tidy recent captures before they pile up.',
  ),

  /// Curated 20-item high-impact deck designed for a two-minute session.
  quick20(
    'quick_20',
    'Quick 20',
    'A focused 2-minute session of top candidates to keep or trim.',
  );

  const SmartSessionKind(this.storageValue, this.title, this.subtitle);

  /// Stable string identifier.
  final String storageValue;

  /// Human-readable session title.
  final String title;

  /// Short description shown in the session picker.
  final String subtitle;
}

/// Summary card metadata for a ready-made review session in the picker.
class SmartSessionSummary {
  /// Creates a [SmartSessionSummary].
  const SmartSessionSummary({
    required this.kind,
    required this.itemCount,
    required this.totalBytes,
    required this.estimatedDuration,
    this.isAnalyzing = false,
  });

  /// Preset kind.
  final SmartSessionKind kind;

  /// Number of items that will be queued in this session.
  final int itemCount;

  /// Combined size in bytes of items in this session.
  final int totalBytes;

  /// Estimated time required to review this session.
  final Duration estimatedDuration;

  /// Whether background analysis (e.g., blur or duplicate scan) is still running.
  final bool isAnalyzing;

  /// Display title from [kind].
  String get title => kind.title;

  /// Display subtitle from [kind].
  String get subtitle => kind.subtitle;

  /// Human-readable time estimate such as `~2 min` or `< 1 min`.
  String get estimatedTimeLabel {
    if (itemCount == 0) {
      return '0 min';
    }
    if (kind == SmartSessionKind.quick20 && itemCount <= 20) {
      final seconds = estimatedDuration.inSeconds;
      if (seconds < 60) {
        return '< 1 min';
      }
      return '~2 min';
    }
    final minutes = (estimatedDuration.inSeconds / 60).ceil();
    if (minutes <= 1 && estimatedDuration.inSeconds < 60) {
      return '< 1 min';
    }
    return '~$minutes min';
  }
}

/// Materialized review deck for a chosen [SmartSessionKind].
class SmartSessionDeck {
  /// Creates a [SmartSessionDeck].
  const SmartSessionDeck({
    required this.kind,
    required this.items,
    this.itemHints = const <String, String>{},
  });

  /// Preset kind that produced this deck.
  final SmartSessionKind kind;

  /// Ordered media items to review in the swipe stack.
  final List<MediaItem> items;

  /// Optional per-item context badge (e.g., `Blur score`, `Duplicate group`).
  final Map<String, String> itemHints;

  /// Human-readable session title.
  String get title => kind.title;
}

/// Optional folder filing suggestion based on date and file type.
///
/// Suggestions never move files automatically — explicit user confirmation
/// is always required.
class FolderSuggestion {
  /// Creates a [FolderSuggestion].
  const FolderSuggestion({
    required this.target,
    required this.suggestedSubfolderLabel,
    required this.reason,
    this.recommendedDateMode = DateSubfolderMode.yearMonth,
  });

  /// Existing user-configured [FolderTarget] to file into.
  final FolderTarget target;

  /// Preview label of the suggested relative destination (e.g., `2026/2026-12`).
  final String suggestedSubfolderLabel;

  /// Short explanation shown to the user (e.g., `Photo · Dec 2026`).
  final String reason;

  /// Date subfolder mode to apply if the user confirms this suggestion.
  final DateSubfolderMode recommendedDateMode;

  /// Returns a [FolderTarget] configured with [recommendedDateMode] for
  /// executing the move after explicit user confirmation.
  FolderTarget get targetWithSuggestedDateMode => target.dateSubfolderMode ==
          DateSubfolderMode.none
      ? target.copyWith(dateSubfolderMode: recommendedDateMode)
      : target;
}
