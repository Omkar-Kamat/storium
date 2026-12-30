import 'fast_navigation_models.dart';

/// Contract for local-only universal search and command palette indexing.
abstract interface class FastNavigationService {
  /// Searches actions, screens, settings, recommendations, projects, apps,
  /// folders, and files locally for [query].
  ///
  /// Supports structured [filters], deterministic local natural-language parsing
  /// ([parseNaturalLanguage]), and offset pagination ([offset], [limit]).
  /// When [query] is empty and [filters] is empty, returns common actions,
  /// screens, top settings, and active recommendations without running a broad
  /// disk query.
  Future<FastNavigationSearchResults> search(
    String query, {
    bool includeLabs = false,
    bool includeHibernation = false,
    FastNavigationCategory? categoryFilter,
    SearchFilters? filters,
    bool parseNaturalLanguage = true,
    int offset = 0,
    int limit = 30,
  });
}
