import '../domain/recommendation_models.dart';
import 'recommendation_ranker.dart';

/// Deduplicates overlapping [RecommendationCandidate]s and computes honest
/// non-inflated potential savings (`HOM-05`).
class RecommendationDeduplicator {
  /// Creates a [RecommendationDeduplicator].
  const RecommendationDeduplicator({
    this.ranker = const RecommendationRanker(),
  });

  /// Ranker used to decide which overlapping suggestion takes precedence.
  final RecommendationRanker ranker;

  /// Normalizes a filesystem path for prefix and equality comparison.
  static String normalizePath(String rawPath) {
    final trimmed = rawPath.trim();
    if (trimmed.isEmpty || trimmed == '/') {
      return trimmed;
    }
    var end = trimmed.length;
    while (end > 1 && trimmed.codeUnitAt(end - 1) == 47) {
      end--;
    }
    return trimmed.substring(0, end);
  }

  /// Returns whether [a] and [b] represent the same path or an
  /// ancestor/descendant pair.
  static bool pathsOverlap(String a, String b) {
    final na = normalizePath(a);
    final nb = normalizePath(b);
    if (na.isEmpty || nb.isEmpty) {
      return false;
    }
    if (na == nb) {
      return true;
    }
    if (na == '/' || nb == '/') {
      return true;
    }
    return na.startsWith('$nb/') || nb.startsWith('$na/');
  }

  /// Deduplicates [candidates] by key and overlapping [coveredPaths].
  ///
  /// Higher-ranked candidates take precedence. A lower-ranked candidate whose
  /// covered paths are completely subsumed by higher-ranked candidates is
  /// suppressed so overlapping suggestions do not appear twice or inflate
  /// potential savings.
  List<RecommendationCandidate> deduplicateCandidates(
    Iterable<RecommendationCandidate> candidates,
  ) {
    final byKey = <String, RecommendationCandidate>{};
    for (final candidate in candidates) {
      final existing = byKey[candidate.key];
      if (existing == null ||
          ranker.compareCandidates(candidate, existing) < 0) {
        byKey[candidate.key] = candidate;
      }
    }

    final sorted = ranker.rank(byKey.values);
    final accepted = <RecommendationCandidate>[];
    final acceptedPaths = <String>[];

    for (final candidate in sorted) {
      final normalizedCovered = candidate.coveredPaths
          .map(normalizePath)
          .where((p) => p.isNotEmpty)
          .toList(growable: false);

      if (normalizedCovered.isNotEmpty && acceptedPaths.isNotEmpty) {
        final allSubsumed = normalizedCovered.every(
          (path) => acceptedPaths.any(
            (existing) => pathsOverlap(path, existing),
          ),
        );
        if (allSubsumed) {
          continue;
        }
      }

      accepted.add(candidate);
      acceptedPaths.addAll(normalizedCovered);
    }

    return List<RecommendationCandidate>.unmodifiable(accepted);
  }

  /// Computes honest, non-inflated reclaimable bytes across [items] (`HOM-05`).
  ///
  /// Excludes non-reclaimable items (such as pending update download sizes)
  /// and avoids double-counting items whose [coveredPaths] overlap with
  /// higher-priority items.
  int computeHonestSavingsBytes(Iterable<RecommendationItem> items) {
    final sorted = List<RecommendationItem>.of(items)
      ..sort(ranker.compareItems);

    var totalBytes = 0;
    final countedPaths = <String>[];

    for (final item in sorted) {
      if (!item.isReclaimableSavings || item.sizeBytes <= 0) {
        continue;
      }

      final normalizedCovered = item.coveredPaths
          .map(normalizePath)
          .where((p) => p.isNotEmpty)
          .toList(growable: false);

      if (normalizedCovered.isNotEmpty) {
        final allCoveredAlready = normalizedCovered.every(
          (path) => countedPaths.any((existing) => pathsOverlap(path, existing)),
        );
        if (allCoveredAlready) {
          continue;
        }
        countedPaths.addAll(normalizedCovered);
      }

      totalBytes += item.sizeBytes;
    }

    return totalBytes;
  }
}
