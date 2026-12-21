import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/features/developer/data/git_maintenance_parser.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';
import 'package:storage_keeper/features/developer/domain/git_maintenance_models.dart';

GitRepoInfo _repo({
  String currentBranch = 'main',
  String? remoteName = 'origin',
  int uncommittedCount = 0,
  int unpushedCommits = 0,
  int commitsBehind = 0,
}) {
  return GitRepoInfo(
    name: 'sample',
    path: '/tmp/sample',
    projectType: ProjectType.flutterDart,
    currentBranch: currentBranch,
    remoteName: remoteName,
    remoteUrl: remoteName == null ? null : 'git@example.com:org/sample.git',
    lastCommitDate: DateTime(2026, 12, 20),
    uncommittedCount: uncommittedCount,
    unpushedCommits: unpushedCommits,
    commitsBehind: commitsBehind,
    sizeBytes: 1024,
    regenerableBytes: 0,
    regenerableDirs: const <String>[],
  );
}

void main() {
  test('evaluatePullEligibility enforces clean tree and fast-forward', () {
    expect(
      GitMaintenanceParser.evaluatePullEligibility(_repo(commitsBehind: 2)),
      GitPullEligibility.eligible,
    );
    expect(
      GitMaintenanceParser.evaluatePullEligibility(
        _repo(uncommittedCount: 1, commitsBehind: 2),
      ),
      GitPullEligibility.dirtyWorkingTree,
    );
    expect(
      GitMaintenanceParser.evaluatePullEligibility(
        _repo(unpushedCommits: 1, commitsBehind: 2),
      ),
      GitPullEligibility.notFastForward,
    );
    expect(
      GitMaintenanceParser.evaluatePullEligibility(
        _repo(currentBranch: 'HEAD (detached)', commitsBehind: 2),
      ),
      GitPullEligibility.detachedHead,
    );
    expect(
      GitMaintenanceParser.evaluatePullEligibility(_repo(remoteName: null)),
      GitPullEligibility.noRemote,
    );
    expect(
      GitMaintenanceParser.evaluatePullEligibility(_repo()),
      GitPullEligibility.alreadyUpToDate,
    );
  });

  test('parseBranches never offers default, current, or protected branches', () {
    final now = DateTime(2026, 12, 21);
    final oldEpoch =
        now.subtract(const Duration(days: 120)).toUtc().millisecondsSinceEpoch ~/
            1000;
    final recentEpoch =
        now.subtract(const Duration(days: 5)).toUtc().millisecondsSinceEpoch ~/
            1000;

    final defaultBranch = GitMaintenanceParser.parseDefaultBranch(
      'origin/trunk\n',
      const <String>['trunk', 'develop', 'feature/done', 'feature/stale'],
    );
    expect(defaultBranch, 'trunk');

    final merged = GitMaintenanceParser.parseMergedBranches(
      '* trunk\n  develop\n  feature/done\n',
    );
    final branches = GitMaintenanceParser.parseBranches(
      'trunk|1111111111111111|$recentEpoch|*|\n'
      'develop|2222222222222222|$oldEpoch| |\n'
      'release/1.0|3333333333333333|$oldEpoch| |\n'
      'feature/done|4444444444444444|$recentEpoch| |\n'
      'feature/stale|5555555555555555|$oldEpoch| |[ahead 2]\n',
      mergedBranches: merged,
      defaultBranch: defaultBranch,
      now: now,
    );

    final byName = {for (final b in branches) b.name: b};
    expect(byName['trunk']!.canOfferDelete, isFalse);
    expect(byName['develop']!.canOfferDelete, isFalse);
    expect(byName['release/1.0']!.canOfferDelete, isFalse);
    expect(byName['feature/done']!.canOfferDelete, isTrue);
    expect(byName['feature/done']!.isMerged, isTrue);
    expect(byName['feature/stale']!.canOfferDelete, isTrue);
    expect(byName['feature/stale']!.isStale, isTrue);
    expect(byName['feature/stale']!.unpushedCommits, 2);
  });

  test('parseStashes marks stashes older than threshold', () {
    final now = DateTime(2026, 12, 21);
    final oldEpoch =
        now.subtract(const Duration(days: 45)).toUtc().millisecondsSinceEpoch ~/
            1000;
    final freshEpoch =
        now.subtract(const Duration(days: 3)).toUtc().millisecondsSinceEpoch ~/
            1000;

    final stashes = GitMaintenanceParser.parseStashes(
      'stash@{0}|$freshEpoch|WIP on main: quick fix\n'
      'stash@{1}|$oldEpoch|WIP on feature: old work | with pipe\n',
      now: now,
    );

    expect(stashes, hasLength(2));
    expect(stashes[0].isOld, isFalse);
    expect(stashes[0].ageDays, 3);
    expect(stashes[1].isOld, isTrue);
    expect(stashes[1].ageDays, 45);
    expect(stashes[1].message, 'WIP on feature: old work | with pipe');
  });

  test('buildHistoryReport flags large .git and offers safe suggestions', () {
    final count = GitMaintenanceParser.parseCountObjects(
      'count: 150\nsize: 2048\nin-pack: 5000\npacks: 3\nsize-pack: 122880\n',
    );
    expect(count.looseObjects, 150);
    expect(count.packBytes, 122880 * 1024);

    final report = GitMaintenanceParser.buildHistoryReport(
      gitDirBytes: 150 * 1024 * 1024,
      countObjects: count,
    );
    expect(report.isUnusuallyLarge, isTrue);
    expect(report.suggestions, isNotEmpty);
    expect(
      report.suggestions.any((s) => !s.rewritesHistory),
      isTrue,
    );
    expect(
      report.suggestions.any((s) => s.rewritesHistory),
      isTrue,
    );
  });
}
