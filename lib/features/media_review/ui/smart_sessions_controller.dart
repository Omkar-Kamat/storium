import 'package:flutter/foundation.dart';

import '../domain/folder_target_models.dart';
import '../domain/media_models.dart';
import '../domain/smart_session_models.dart';
import '../domain/smart_session_service.dart';

/// View-model controller managing ready-made review session summaries,
/// deck construction, and confirmation-gated folder suggestions.
class SmartSessionsController extends ChangeNotifier {
  /// Creates a [SmartSessionsController].
  SmartSessionsController({
    required this.service,
  });

  /// Pure-Dart service powering smart session analysis and suggestions.
  final SmartSessionService service;

  List<SmartSessionSummary> _summaries = const <SmartSessionSummary>[];
  bool _isLoadingSummaries = false;
  bool _isBuildingDeck = false;
  String? _errorMessage;

  /// Latest computed session summaries for the picker.
  List<SmartSessionSummary> get summaries =>
      List<SmartSessionSummary>.unmodifiable(_summaries);

  /// Whether session summaries are currently being computed.
  bool get isLoadingSummaries => _isLoadingSummaries;

  /// Whether a selected session deck is currently being built.
  bool get isBuildingDeck => _isBuildingDeck;

  /// Latest user-facing error message, if any.
  String? get errorMessage => _errorMessage;

  /// Refreshes session summaries from [allItems], emitting fast metadata
  /// counts immediately followed by deep blurry/duplicate analysis.
  Future<void> loadSummaries(List<MediaItem> allItems) async {
    _isLoadingSummaries = true;
    _errorMessage = null;
    notifyListeners();

    try {
      _summaries = await service.buildSessionSummaries(
        allItems,
        includeDeepAnalysis: false,
      );
      notifyListeners();

      _summaries = await service.buildSessionSummaries(allItems);
    } catch (error) {
      _errorMessage = 'Failed to analyze sessions: $error';
    } finally {
      _isLoadingSummaries = false;
      notifyListeners();
    }
  }

  /// Builds the ordered [SmartSessionDeck] for [kind].
  Future<SmartSessionDeck?> buildDeck(
    SmartSessionKind kind,
    List<MediaItem> allItems,
  ) async {
    _isBuildingDeck = true;
    _errorMessage = null;
    notifyListeners();

    try {
      return await service.buildSessionDeck(kind, allItems);
    } catch (error) {
      _errorMessage = 'Failed to build session "${kind.title}": $error';
      return null;
    } finally {
      _isBuildingDeck = false;
      notifyListeners();
    }
  }

  /// Returns an optional folder suggestion for [item] from [targets],
  /// always requiring explicit user confirmation before any move.
  FolderSuggestion? suggestFolderForItem(
    MediaItem item,
    List<FolderTarget> targets,
  ) {
    return service.suggestFolderForItem(item, targets);
  }
}
