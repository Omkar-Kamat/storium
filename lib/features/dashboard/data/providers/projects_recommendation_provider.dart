import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/features/developer/domain/developer_repo_service.dart';

import '../../domain/recommendation_models.dart';
import '../../domain/recommendation_provider.dart';

/// Contributes local developer project recommendations (unused build files and
/// unpushed work) to the Attention Feed.
class ProjectsRecommendationProvider implements RecommendationProvider {
  /// Creates a [ProjectsRecommendationProvider].
  const ProjectsRecommendationProvider(
    this._developerRepoService, {
    DateTime Function()? clock,
    this.staleDaysThreshold = 30,
    this.minBuildBytesThreshold = 50000000,
  }) : _clock = clock ?? _defaultUtcClock;

  final DeveloperRepoService _developerRepoService;
  final DateTime Function() _clock;

  /// Number of days since last commit before build files are considered unused.
  final int staleDaysThreshold;

  /// Minimum total unused build bytes before surfacing a recommendation.
  final int minBuildBytesThreshold;

  static DateTime _defaultUtcClock() => DateTime.now().toUtc();

  @override
  RecommendationSource get source => RecommendationSource.projects;

  @override
  Future<List<RecommendationCandidate>> getRecommendations() async {
    final scan = await _developerRepoService.loadCachedResult();
    if (scan == null || scan.repositories.isEmpty) {
      return const <RecommendationCandidate>[];
    }

    final now = _clock().toUtc();
    final staleCutoff = now.subtract(Duration(days: staleDaysThreshold));
    final candidates = <RecommendationCandidate>[];

    final staleWithBuilds = scan.repositories.where((repo) {
      if (repo.regenerableBytes <= 0) {
        return false;
      }
      final lastCommit = repo.lastCommitDate?.toUtc();
      return lastCommit != null && lastCommit.isBefore(staleCutoff);
    }).toList(growable: false);

    final totalUnusedBuildBytes = staleWithBuilds.fold<int>(
      0,
      (sum, repo) => sum + repo.regenerableBytes,
    );

    if (totalUnusedBuildBytes >= minBuildBytesThreshold &&
        staleWithBuilds.isNotEmpty) {
      final count = staleWithBuilds.length;
      final urgency = totalUnusedBuildBytes >= 2000000000
          ? RecommendationUrgency.high
          : RecommendationUrgency.medium;

      candidates.add(
        RecommendationCandidate(
          key: 'projects:unused_build_files',
          source: RecommendationSource.projects,
          title: 'Clean unused build files in $count '
              '${count == 1 ? 'project' : 'projects'}',
          explanation:
              'Projects not touched in $staleDaysThreshold+ days hold '
              '${ByteFormatter.format(totalUnusedBuildBytes)} of build and '
              'dependency folders that can be rebuilt anytime.',
          sizeBytes: totalUnusedBuildBytes,
          itemCount: count,
          urgency: urgency,
          materialSignature:
              'builds:$count:${totalUnusedBuildBytes ~/ 25000000}:${urgency.name}',
          action: const RecommendationAction(
            id: 'open_project_caches',
            label: 'Review',
            destination: 'storage',
            parameters: <String, String>{'mode': 'hibernation'},
          ),
        ),
      );
    }

    final unpushedRepos = scan.repositories
        .where((repo) => repo.unpushedCommits > 0)
        .toList(growable: false);

    if (unpushedRepos.isNotEmpty) {
      final totalCommits = unpushedRepos.fold<int>(
        0,
        (sum, repo) => sum + repo.unpushedCommits,
      );
      final count = unpushedRepos.length;
      candidates.add(
        RecommendationCandidate(
          key: 'projects:unpushed_commits',
          source: RecommendationSource.projects,
          title: '$count ${count == 1 ? 'project has' : 'projects have'} '
              'unpushed commits',
          explanation:
              '$totalCommits local ${totalCommits == 1 ? 'commit is' : 'commits are'} '
              'not yet backed up to a remote repository.',
          itemCount: count,
          urgency: RecommendationUrgency.medium,
          materialSignature: 'unpushed:$count:$totalCommits',
          action: const RecommendationAction(
            id: 'open_projects_unpushed',
            label: 'Review',
            destination: 'labs',
            parameters: <String, String>{'tab': 'developer_repos'},
          ),
        ),
      );
    }

    return candidates;
  }
}
