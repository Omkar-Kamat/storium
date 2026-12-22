import 'fast_navigation_models.dart';

/// Contract for local-only universal search and command palette indexing.
abstract interface class FastNavigationService {
  /// Searches actions, screens, settings, recommendations, folders, and files
  /// locally for [query].
  ///
  /// When [query] is empty, returns common actions, screens, top settings, and
  /// active recommendations without running a broad disk query.
  Future<FastNavigationSearchResults> search(
    String query, {
    bool isV2Navigation = true,
    bool includeLabs = false,
    bool includeHibernation = false,
    FastNavigationCategory? categoryFilter,
  });
}
