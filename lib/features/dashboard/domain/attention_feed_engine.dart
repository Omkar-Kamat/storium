import 'recommendation_models.dart';

/// Engine powering the V2 Attention Feed on the Home screen.
///
/// Collects recommendations from registered [RecommendationProvider]s, ranks
/// them deterministically by benefit and urgency, and enforces persistent
/// `Review`, `Remind me later` (snooze), and `Ignore` decisions.
abstract interface class AttentionFeedEngine {
  /// Queries all registered providers, reconciles snoozed/ignored state, and
  /// returns the active, ranked Attention Feed.
  Future<List<RecommendationItem>> refresh();

  /// Returns the currently active, ranked Attention Feed without re-scanning
  /// providers unless no refresh has been run yet.
  Future<List<RecommendationItem>> getActiveFeed();

  /// Applies a user [decision] (`review`, `remindLater`, or `ignore`) to the
  /// recommendation identified by [key].
  ///
  /// When [decision] is [RecommendationDecision.remindLater], either
  /// [snoozeDuration] or [remindAt] must be provided (defaults to 24 hours if
  /// neither is specified).
  Future<RecommendationDecisionResult> decide(
    String key, {
    required RecommendationDecision decision,
    Duration? snoozeDuration,
    DateTime? remindAt,
  });
}
