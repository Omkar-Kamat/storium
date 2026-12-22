import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/features/cleanup/domain/cleanup_service.dart';

import '../../domain/recommendation_models.dart';
import '../../domain/recommendation_provider.dart';

/// Contributes safe junk and cache cleanup recommendations to the Attention Feed.
class CleanupRecommendationProvider implements RecommendationProvider {
  /// Creates a [CleanupRecommendationProvider].
  const CleanupRecommendationProvider(
    this._cleanupService, {
    this.minBytesThreshold = 10000000,
  });

  final CleanupService _cleanupService;

  /// Minimum cleanable size in bytes before surfacing a recommendation.
  final int minBytesThreshold;

  @override
  RecommendationSource get source => RecommendationSource.cleanup;

  @override
  Future<List<RecommendationCandidate>> getRecommendations() async {
    final scan = await _cleanupService.scanCategories();
    final cleanable = scan.categories
        .where((c) => !c.requiresAdmin && c.totalBytes > 0)
        .toList(growable: false);

    final totalBytes = cleanable.fold<int>(0, (sum, c) => sum + c.totalBytes);
    if (totalBytes < minBytesThreshold) {
      return const <RecommendationCandidate>[];
    }

    final itemCount = cleanable.fold<int>(0, (sum, c) => sum + c.items.length);
    final urgency = totalBytes >= 2000000000
        ? RecommendationUrgency.high
        : totalBytes >= 250000000
            ? RecommendationUrgency.medium
            : RecommendationUrgency.low;

    final formattedSize = ByteFormatter.format(totalBytes);
    // Bucket size to nearest 10 MB so tiny cache fluctuations do not re-trigger
    // an ignored recommendation unless something material changes.
    final sizeBucket = totalBytes ~/ 10000000;

    return <RecommendationCandidate>[
      RecommendationCandidate(
        key: 'cleanup:safe_junk',
        source: RecommendationSource.cleanup,
        title: 'Clean $formattedSize of temporary files',
        explanation:
            'Move temporary app caches, thumbnails, and desktop trash items to '
            'Recovery. Your personal files are not touched.',
        sizeBytes: totalBytes,
        itemCount: itemCount,
        urgency: urgency,
        materialSignature: 'cleanup:$sizeBucket:${urgency.name}',
        action: const RecommendationAction(
          id: 'open_cleanup',
          label: 'Review',
          destination: 'storage',
          parameters: <String, String>{'tab': 'cleanup'},
        ),
      ),
    ];
  }
}
