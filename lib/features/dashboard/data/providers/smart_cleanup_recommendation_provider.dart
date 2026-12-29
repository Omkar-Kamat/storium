import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/features/cleanup/domain/best_copy_summary.dart';
import 'package:storage_keeper/features/cleanup/domain/duplicate_models.dart';
import 'package:storage_keeper/features/storage/domain/smart_cleanup_models.dart';
import 'package:storage_keeper/features/storage/domain/smart_cleanup_service.dart';

import '../../domain/recommendation_models.dart';
import '../../domain/recommendation_provider.dart';

/// Feeds the Smart Cleanup groups (**Regenerable** and **Needs review**) into
/// the Attention Feed recommendation engine.
///
/// **Protected** items are excluded by default and never recommended.
class SmartCleanupRecommendationProvider implements RecommendationProvider {
  /// Creates a [SmartCleanupRecommendationProvider].
  const SmartCleanupRecommendationProvider(
    this._smartCleanupService, {
    this.cachedResultLoader,
    this.minRegenerableBytes = 10 * 1024 * 1024,
    this.minNeedsReviewBytes = 100 * 1024 * 1024,
  });

  final SmartCleanupService _smartCleanupService;

  /// Optional loader returning a previously completed [SmartCleanupScanResult].
  final Future<SmartCleanupScanResult?> Function()? cachedResultLoader;

  /// Minimum regenerable size in bytes before surfacing a recommendation.
  final int minRegenerableBytes;

  /// Minimum needs-review size in bytes before surfacing a large/old recommendation.
  final int minNeedsReviewBytes;

  @override
  RecommendationSource get source => RecommendationSource.cleanup;

  @override
  Future<List<RecommendationCandidate>> getRecommendations() async {
    final result = await _loadResult();
    final candidates = <RecommendationCandidate>[];

    // 1. Regenerable group (verified caches & build output).
    final regenerable = result.summaryFor(SmartCleanupGroup.regenerable);
    if (regenerable.itemCount > 0 &&
        regenerable.totalBytes >= minRegenerableBytes) {
      final urgency = regenerable.totalBytes >= 2000000000
          ? RecommendationUrgency.high
          : regenerable.totalBytes >= 250000000
              ? RecommendationUrgency.medium
              : RecommendationUrgency.low;
      final sizeLabel = ByteFormatter.format(regenerable.totalBytes);
      final coveredPaths = result
          .itemsForGroup(SmartCleanupGroup.regenerable)
          .map((item) => item.path)
          .toList(growable: false);
      candidates.add(
        RecommendationCandidate(
          key: 'smart_cleanup:regenerable',
          source: RecommendationSource.cleanup,
          title: 'Clean $sizeLabel of regenerable caches & build output',
          explanation:
              'Verified caches and build folders that can be rebuilt anytime. '
              'Preview and move to Recovery in one click.',
          sizeBytes: regenerable.totalBytes,
          itemCount: regenerable.itemCount,
          urgency: urgency,
          confidence: RecommendationConfidence.verified,
          targetPath: result.rootPath,
          coveredPaths: coveredPaths,
          reasons: <String>[
            'Verified safe-to-rebuild app caches and build artifacts',
            'Moves to Recovery first — nothing is deleted permanently',
          ],
          materialSignature:
              'regen:${regenerable.itemCount}:${regenerable.totalBytes ~/ 10000000}:${urgency.name}',
          action: RecommendationAction(
            id: 'open_smart_cleanup_regenerable',
            label: 'Review',
            destination: 'storage',
            targetPath: result.rootPath,
            parameters: const <String, String>{
              'mode': 'smart_cleanup',
              'group': 'regenerable',
              'filter': 'cachesAndBuildOutput',
            },
          ),
        ),
      );
    }

    // 2. Needs review: Duplicates & Best Copy.
    final duplicateExtras = result
        .itemsForGroup(SmartCleanupGroup.needsReview)
        .where(
          (item) =>
              item.filters.contains(SmartCleanupFilter.duplicates) &&
              !item.isSuggestedKeep,
        )
        .toList(growable: false);
    if (result.duplicateGroups.isNotEmpty || duplicateExtras.isNotEmpty) {
      final groups = result.duplicateGroups;
      final extraBytes = groups.isNotEmpty
          ? groups.fold<int>(
              0,
              (sum, group) => sum + group.defaultReclaimableBytes,
            )
          : duplicateExtras.fold<int>(
              0,
              (sum, item) => sum + item.sizeBytes,
            );
      final count = groups.isNotEmpty ? groups.length : duplicateExtras.length;
      final urgency = extraBytes >= 1000000000
          ? RecommendationUrgency.high
          : extraBytes >= 100000000
              ? RecommendationUrgency.medium
              : RecommendationUrgency.low;
      final title = groups.isNotEmpty
          ? BestCopySummaryBuilder.buildTitle(groups)
          : 'Review ${duplicateExtras.length} duplicate '
                '${duplicateExtras.length == 1 ? 'copy' : 'copies'}';
      final explanation = groups.isNotEmpty
          ? BestCopySummaryBuilder.buildExplanation(groups)
          : 'Keep the best copy and move ${ByteFormatter.format(extraBytes)} '
                'of extra copies to Recovery after your approval.';
      final hasOnlyExactGroups = groups.isNotEmpty &&
          groups.every((group) => group.kind == DuplicateKind.exact);
      final dupCoveredPaths = duplicateExtras
          .map((item) => item.path)
          .toList(growable: false);
      candidates.add(
        RecommendationCandidate(
          key: 'smart_cleanup:duplicates',
          source: RecommendationSource.duplicates,
          title: title,
          explanation: explanation,
          sizeBytes: extraBytes,
          itemCount: count,
          urgency: urgency,
          confidence: hasOnlyExactGroups
              ? RecommendationConfidence.high
              : RecommendationConfidence.medium,
          targetPath: result.rootPath,
          coveredPaths: dupCoveredPaths,
          reasons: <String>[
            hasOnlyExactGroups
                ? 'Exact copies verified by size and content'
                : 'Includes similar photos that require your manual review',
            'Protected backups and preferred copies stay untouched',
          ],
          materialSignature:
              'dups:$count:${extraBytes ~/ 5000000}:${urgency.name}',
          action: RecommendationAction(
            id: 'open_smart_cleanup_duplicates',
            label: 'Review',
            destination: 'storage',
            targetPath: result.rootPath,
            parameters: const <String, String>{
              'mode': 'smart_cleanup',
              'group': 'needsReview',
              'filter': 'duplicates',
            },
          ),
        ),
      );
    }

    // 3. Needs review: Large files & old downloads/files.
    final largeOrOld = result
        .itemsForGroup(SmartCleanupGroup.needsReview)
        .where(
          (item) =>
              item.filters.contains(SmartCleanupFilter.largeFiles) ||
              item.filters.contains(SmartCleanupFilter.oldFiles),
        )
        .toList(growable: false);
    if (largeOrOld.isNotEmpty) {
      final totalBytes = largeOrOld.fold<int>(
        0,
        (sum, item) => sum + item.sizeBytes,
      );
      if (totalBytes >= minNeedsReviewBytes) {
        final hasOld = largeOrOld.any(
          (item) => item.filters.contains(SmartCleanupFilter.oldFiles),
        );
        final urgency = totalBytes >= 2000000000
            ? RecommendationUrgency.high
            : totalBytes >= 500000000
                ? RecommendationUrgency.medium
                : RecommendationUrgency.low;
        final largeOldCoveredPaths = largeOrOld
            .map((item) => item.path)
            .toList(growable: false);
        candidates.add(
          RecommendationCandidate(
            key: 'smart_cleanup:large_and_old',
            source: RecommendationSource.cleanup,
            title:
                'Review ${largeOrOld.length} large or older files (${ByteFormatter.format(totalBytes)})',
            explanation:
                'Large files and older downloads that may no longer be needed. '
                'Nothing is moved without your approval.',
            sizeBytes: totalBytes,
            itemCount: largeOrOld.length,
            urgency: urgency,
            confidence: RecommendationConfidence.low,
            targetPath: result.rootPath,
            coveredPaths: largeOldCoveredPaths,
            reasons: const <String>[
              'Personal or older files — requires your review before moving',
            ],
            materialSignature:
                'large_old:${largeOrOld.length}:${totalBytes ~/ 10000000}:${urgency.name}',
            action: RecommendationAction(
              id: 'open_smart_cleanup_large_old',
              label: 'Review',
              destination: 'storage',
              targetPath: result.rootPath,
              parameters: <String, String>{
                'mode': 'smart_cleanup',
                'group': 'needsReview',
                'filter': hasOld ? 'oldFiles' : 'largeFiles',
              },
            ),
          ),
        );
      }
    }

    return candidates;
  }

  Future<SmartCleanupScanResult> _loadResult() async {
    if (cachedResultLoader != null) {
      final cached = await cachedResultLoader!();
      if (cached != null) {
        return cached;
      }
    }
    // Fast initial pass (skips heavy full-disk duplicate hashing on startup).
    return _smartCleanupService.scan(includeDuplicates: false);
  }
}
