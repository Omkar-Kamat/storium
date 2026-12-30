import 'dart:math' as math;

import '../domain/recommendation_models.dart';

/// Deterministic, offline ranker that scores and sorts [RecommendationCandidate]s
/// by urgency, confidence, and potential benefit (reclaimable size and items).
class RecommendationRanker {
  /// Creates a [RecommendationRanker].
  const RecommendationRanker();

  /// Computes a deterministic ranking score for [candidate] (`HOM-02`).
  ///
  /// Higher scores indicate higher priority in the Attention Feed.
  double score(RecommendationCandidate candidate) {
    final urgencyScore = switch (candidate.urgency) {
      RecommendationUrgency.critical => 500.0,
      RecommendationUrgency.high => 300.0,
      RecommendationUrgency.medium => 150.0,
      RecommendationUrgency.low => 50.0,
    };

    final confidenceScore = switch (candidate.confidence) {
      RecommendationConfidence.verified => 90.0,
      RecommendationConfidence.high => 65.0,
      RecommendationConfidence.medium => 35.0,
      RecommendationConfidence.low => 10.0,
    };

    final sizeBenefit = candidate.sizeBytes <= 0
        ? 0.0
        : math.min(
            220.0,
            math.log(1.0 + (candidate.sizeBytes / 1000000.0)) * 22.0,
          );

    final itemBenefit = candidate.itemCount <= 0
        ? 0.0
        : math.min(
            60.0,
            math.log(1.0 + candidate.itemCount) * 14.0,
          );

    return urgencyScore + confidenceScore + sizeBenefit + itemBenefit;
  }

  /// Converts a floating-point [score] into an integer priority for SQLite.
  int toPriorityInt(double score) => score.round().clamp(0, 100000);

  /// Comparator that orders [RecommendationCandidate]s highest-priority first.
  int compareCandidates(
    RecommendationCandidate a,
    RecommendationCandidate b,
  ) {
    final scoreCompare = score(b).compareTo(score(a));
    if (scoreCompare != 0) {
      return scoreCompare;
    }

    final urgencyCompare = b.urgency.weight.compareTo(a.urgency.weight);
    if (urgencyCompare != 0) {
      return urgencyCompare;
    }

    final confidenceCompare =
        b.confidence.weight.compareTo(a.confidence.weight);
    if (confidenceCompare != 0) {
      return confidenceCompare;
    }

    final sizeCompare = b.sizeBytes.compareTo(a.sizeBytes);
    if (sizeCompare != 0) {
      return sizeCompare;
    }

    final countCompare = b.itemCount.compareTo(a.itemCount);
    if (countCompare != 0) {
      return countCompare;
    }

    return a.key.compareTo(b.key);
  }

  /// Comparator that orders [RecommendationItem]s highest-priority first.
  int compareItems(RecommendationItem a, RecommendationItem b) {
    final scoreCompare = b.score.compareTo(a.score);
    if (scoreCompare != 0) {
      return scoreCompare;
    }
    return compareCandidates(a.candidate, b.candidate);
  }

  /// Returns a new list of [candidates] sorted highest-priority first.
  List<RecommendationCandidate> rank(
    Iterable<RecommendationCandidate> candidates,
  ) {
    final sorted = List<RecommendationCandidate>.of(candidates);
    sorted.sort(compareCandidates);
    return sorted;
  }
}
