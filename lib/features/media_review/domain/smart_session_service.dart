import 'folder_target_models.dart';
import 'media_models.dart';
import 'smart_session_models.dart';

/// Pure-Dart service for building smart review sessions, estimating session
/// durations, and proposing optional confirmation-gated folder suggestions.
abstract interface class SmartSessionService {
  /// Builds summary counts and time estimates for all ready-made sessions.
  ///
  /// When [includeDeepAnalysis] is `false`, only fast metadata-based sessions
  /// are computed immediately; when `true`, blurry photo and duplicate analysis
  /// are also evaluated.
  Future<List<SmartSessionSummary>> buildSessionSummaries(
    List<MediaItem> allItems, {
    bool includeDeepAnalysis = true,
    DateTime? now,
  });

  /// Builds the ordered [SmartSessionDeck] for [kind] from [allItems].
  Future<SmartSessionDeck> buildSessionDeck(
    SmartSessionKind kind,
    List<MediaItem> allItems, {
    DateTime? now,
  });

  /// Returns an optional folder suggestion for [item] from configured [targets]
  /// using file type and capture date, or `null` if no target matches.
  ///
  /// Never moves files automatically; the UI must always require explicit user
  /// confirmation before executing any move.
  FolderSuggestion? suggestFolderForItem(
    MediaItem item,
    List<FolderTarget> targets,
  );
}
