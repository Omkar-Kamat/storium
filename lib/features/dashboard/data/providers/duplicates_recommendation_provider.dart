import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/features/cleanup/domain/duplicate_models.dart';
import 'package:storage_keeper/features/cleanup/domain/duplicate_service.dart';

import '../../domain/recommendation_models.dart';
import '../../domain/recommendation_provider.dart';

/// Contributes exact duplicate and similar photo recommendations to the
/// Attention Feed.
class DuplicatesRecommendationProvider implements RecommendationProvider {
  /// Creates a [DuplicatesRecommendationProvider].
  const DuplicatesRecommendationProvider(
    this._duplicateService, {
    this.cachedResultLoader,
    this.scanOnDemand = false,
  });

  final DuplicateService _duplicateService;

  /// Optional loader for a previously completed [DuplicateScanResult].
  final Future<DuplicateScanResult?> Function()? cachedResultLoader;

  /// Whether to run a full disk duplicate scan when no cached result is given.
  final bool scanOnDemand;

  @override
  RecommendationSource get source => RecommendationSource.duplicates;

  @override
  Future<List<RecommendationCandidate>> getRecommendations() async {
    final result = await _loadResult();
    if (result == null) {
      return const <RecommendationCandidate>[];
    }

    final candidates = <RecommendationCandidate>[];

    if (result.exactGroups.isNotEmpty) {
      final extraBytes = result.exactGroups.fold<int>(
        0,
        (sum, group) => sum + group.defaultReclaimableBytes,
      );
      final groupCount = result.exactGroups.length;
      final urgency = extraBytes >= 1000000000
          ? RecommendationUrgency.high
          : extraBytes >= 100000000
              ? RecommendationUrgency.medium
              : RecommendationUrgency.low;

      candidates.add(
        RecommendationCandidate(
          key: 'duplicates:exact',
          source: RecommendationSource.duplicates,
          title: 'Review $groupCount duplicate file '
              '${groupCount == 1 ? 'group' : 'groups'}',
          explanation:
              'Keep the best copy and move ${ByteFormatter.format(extraBytes)} '
              'of extra copies to Recovery.',
          sizeBytes: extraBytes,
          itemCount: groupCount,
          urgency: urgency,
          targetPath: result.rootPath,
          materialSignature:
              'exact:$groupCount:${extraBytes ~/ 5000000}:${urgency.name}',
          action: RecommendationAction(
            id: 'open_duplicates_exact',
            label: 'Review',
            destination: 'storage',
            targetPath: result.rootPath,
            parameters: const <String, String>{'tab': 'duplicates'},
          ),
        ),
      );
    }

    if (result.similarPhotoGroups.isNotEmpty) {
      final extraBytes = result.similarPhotoGroups.fold<int>(
        0,
        (sum, group) => sum + group.defaultReclaimableBytes,
      );
      final groupCount = result.similarPhotoGroups.length;
      final urgency = extraBytes >= 500000000
          ? RecommendationUrgency.medium
          : RecommendationUrgency.low;

      candidates.add(
        RecommendationCandidate(
          key: 'duplicates:similar_photos',
          source: RecommendationSource.duplicates,
          title: 'Compare $groupCount similar photo '
              '${groupCount == 1 ? 'set' : 'sets'}',
          explanation:
              'Pick the clearest photo to keep and move '
              '${ByteFormatter.format(extraBytes)} of extra shots to Recovery.',
          sizeBytes: extraBytes,
          itemCount: groupCount,
          urgency: urgency,
          targetPath: result.rootPath,
          materialSignature:
              'similar:$groupCount:${extraBytes ~/ 5000000}:${urgency.name}',
          action: RecommendationAction(
            id: 'open_duplicates_similar',
            label: 'Review',
            destination: 'storage',
            targetPath: result.rootPath,
            parameters: const <String, String>{'tab': 'duplicates'},
          ),
        ),
      );
    }

    return candidates;
  }

  Future<DuplicateScanResult?> _loadResult() async {
    if (cachedResultLoader != null) {
      final cached = await cachedResultLoader!();
      if (cached != null) {
        return cached;
      }
    }
    if (!scanOnDemand) {
      return null;
    }
    return _duplicateService.scanDuplicates();
  }
}
