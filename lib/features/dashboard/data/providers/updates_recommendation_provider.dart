import 'package:storage_keeper/features/updates/domain/update_models.dart';
import 'package:storage_keeper/features/updates/domain/update_service.dart';

import '../../domain/recommendation_models.dart';
import '../../domain/recommendation_provider.dart';

/// Contributes pending system/app update and restart recommendations to the
/// Attention Feed using locally cached update snapshots.
class UpdatesRecommendationProvider implements RecommendationProvider {
  /// Creates an [UpdatesRecommendationProvider].
  const UpdatesRecommendationProvider(this._updateService);

  final UpdateService _updateService;

  @override
  RecommendationSource get source => RecommendationSource.updates;

  @override
  Future<List<RecommendationCandidate>> getRecommendations() async {
    final snapshot = await _updateService.loadCachedSnapshot();
    if (snapshot == null) {
      return const <RecommendationCandidate>[];
    }

    final candidates = <RecommendationCandidate>[];

    if (snapshot.systemRebootRequired) {
      candidates.add(
        const RecommendationCandidate(
          key: 'updates:reboot_required',
          source: RecommendationSource.updates,
          title: 'Restart needed to finish updates',
          explanation:
              'Recent system updates will finish applying after you restart '
              'your computer.',
          itemCount: 1,
          urgency: RecommendationUrgency.critical,
          confidence: RecommendationConfidence.verified,
          isReclaimableSavings: false,
          reasons: <String>[
            'System flagged a pending restart to complete installed updates',
          ],
          materialSignature: 'reboot_required:true',
          action: RecommendationAction(
            id: 'open_updates_reboot',
            label: 'Review',
            destination: 'maintain',
          ),
        ),
      );
    }

    final maintainUpdates = snapshot.updates
        .where((u) => u.source != UpdateSource.developer)
        .toList(growable: false);
    final securityUpdates =
        maintainUpdates.where((u) => u.isSecurity).toList(growable: false);
    final regularUpdates =
        maintainUpdates.where((u) => !u.isSecurity).toList(growable: false);

    if (securityUpdates.isNotEmpty) {
      final totalBytes = securityUpdates.fold<int>(
        0,
        (sum, u) => sum + (u.sizeBytes ?? 0),
      );
      final count = securityUpdates.length;
      final sigIds = securityUpdates.map((u) => '${u.id}@${u.newVersion}').join(',');
      candidates.add(
        RecommendationCandidate(
          key: 'updates:security',
          source: RecommendationSource.updates,
          title: 'Install $count security '
              '${count == 1 ? 'update' : 'updates'}',
          explanation:
              'Important security fixes are ready to install for your system '
              'and apps.',
          sizeBytes: totalBytes,
          itemCount: count,
          urgency: RecommendationUrgency.critical,
          confidence: RecommendationConfidence.verified,
          isReclaimableSavings: false,
          reasons: const <String>[
            'Security updates detected by native package managers',
          ],
          materialSignature: 'security:$sigIds',
          action: const RecommendationAction(
            id: 'open_updates_security',
            label: 'Update',
            destination: 'maintain',
            parameters: <String, String>{'filter': 'security'},
          ),
        ),
      );
    } else if (regularUpdates.isNotEmpty) {
      final totalBytes = regularUpdates.fold<int>(
        0,
        (sum, u) => sum + (u.sizeBytes ?? 0),
      );
      final count = regularUpdates.length;
      final sigIds = regularUpdates.map((u) => '${u.id}@${u.newVersion}').join(',');
      candidates.add(
        RecommendationCandidate(
          key: 'updates:available',
          source: RecommendationSource.updates,
          title: '$count app and system '
              '${count == 1 ? 'update is' : 'updates are'} ready',
          explanation:
              'Review and install pending updates when it is convenient for you.',
          sizeBytes: totalBytes,
          itemCount: count,
          urgency: count >= 10
              ? RecommendationUrgency.high
              : RecommendationUrgency.medium,
          confidence: RecommendationConfidence.verified,
          isReclaimableSavings: false,
          reasons: const <String>[
            'Pending updates detected by native package managers',
          ],
          materialSignature: 'updates:$sigIds',
          action: const RecommendationAction(
            id: 'open_updates',
            label: 'Review',
            destination: 'maintain',
          ),
        ),
      );
    }

    return candidates;
  }
}
