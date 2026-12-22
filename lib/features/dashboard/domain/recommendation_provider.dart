import 'recommendation_models.dart';

/// Contract for a feature that contributes recommendations to the Attention Feed.
///
/// Each feature (`cleanup`, `duplicates`, `downloads`, `updates`, `projects`)
/// implements this interface to surface actionable, plain-language suggestions
/// offline and without any AI model.
abstract interface class RecommendationProvider {
  /// Feature area represented by this provider.
  RecommendationSource get source;

  /// Evaluates current local state and returns candidate recommendations.
  Future<List<RecommendationCandidate>> getRecommendations();
}
