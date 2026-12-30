import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/features/media_review/domain/downloads_inbox_service.dart';

import '../../domain/recommendation_models.dart';
import '../../domain/recommendation_provider.dart';

/// Contributes Downloads folder triage recommendations to the Attention Feed.
class DownloadsRecommendationProvider implements RecommendationProvider {
  /// Creates a [DownloadsRecommendationProvider].
  const DownloadsRecommendationProvider(
    this._downloadsInboxService, {
    this.minItemsThreshold = 5,
  });

  final DownloadsInboxService _downloadsInboxService;

  /// Minimum number of waiting files before surfacing a recommendation.
  final int minItemsThreshold;

  @override
  RecommendationSource get source => RecommendationSource.downloads;

  @override
  Future<List<RecommendationCandidate>> getRecommendations() async {
    final items = await _downloadsInboxService.loadInboxItems();
    if (items.length < minItemsThreshold) {
      return const <RecommendationCandidate>[];
    }

    final totalBytes = items.fold<int>(0, (sum, item) => sum + item.sizeBytes);
    final folderPath = await _downloadsInboxService.getDownloadsFolderPath();

    final urgency = items.length >= 30 || totalBytes >= 2000000000
        ? RecommendationUrgency.high
        : items.length >= 12
            ? RecommendationUrgency.medium
            : RecommendationUrgency.low;

    return <RecommendationCandidate>[
      RecommendationCandidate(
        key: 'downloads:inbox',
        source: RecommendationSource.downloads,
        title: 'Sort ${items.length} files in Downloads',
        explanation:
            'File or clear ${ByteFormatter.format(totalBytes)} of recent '
            'downloads into folders or Recovery.',
        sizeBytes: totalBytes,
        itemCount: items.length,
        urgency: urgency,
        targetPath: folderPath,
        coveredPaths: items.map((item) => item.path).toList(growable: false),
        reasons: const <String>[
          'Unsorted arrivals waiting in Downloads',
          'You choose whether to file, keep, or move to Recovery',
        ],
        materialSignature:
            'downloads:${items.length}:${totalBytes ~/ 10000000}:${urgency.name}',
        action: RecommendationAction(
          id: 'open_downloads_inbox',
          label: 'Review',
          destination: 'organise',
          targetPath: folderPath,
          parameters: const <String, String>{'tab': 'downloads'},
        ),
      ),
    ];
  }
}
