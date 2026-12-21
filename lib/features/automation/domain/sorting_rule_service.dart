import 'sorting_rule_models.dart';

/// Pure-Dart service contract for managing and evaluating user sorting rules.
abstract interface class SortingRuleService {
  /// Loads all saved [SortingRule]s ordered by priority.
  Future<List<SortingRule>> loadRules({bool onlyEnabled = false});

  /// Creates or updates [rule] and returns the persisted copy.
  Future<SortingRule> saveRule(SortingRule rule);

  /// Enables or disables rule [id].
  Future<void> setRuleEnabled(int id, {required bool isEnabled});

  /// Deletes rule [id].
  Future<void> deleteRule(int id);

  /// Returns the first enabled rule matching [fileName] and [modifiedAt], or `null`.
  Future<SortingRule?> matchFile({
    required String fileName,
    required DateTime modifiedAt,
    List<SortingRule>? rules,
  });

  /// Previews files inside [folderPath] that match enabled [rules] (read-only).
  Future<List<RuleMatchCandidate>> previewMatches({
    required String folderPath,
    List<SortingRule>? rules,
  });

  /// Applies user-confirmed [candidates] (safe moves and/or Safe Trash).
  Future<RuleApplyResult> applyMatches(List<RuleMatchCandidate> candidates);

  /// Undoes a previous [RuleApplyResult].
  Future<void> undoApply(RuleApplyResult result);

  /// Opens a native folder picker for selecting a rule destination folder.
  Future<String?> pickDestinationFolder({String? initialPath});
}
