import 'package:storage_keeper/features/developer/domain/developer_models.dart';
import 'package:storage_keeper/features/developer/domain/git_maintenance_models.dart';

/// Parsed output of `git count-objects -v`.
class GitCountObjectsSnapshot {
  /// Creates a [GitCountObjectsSnapshot].
  const GitCountObjectsSnapshot({
    required this.looseObjects,
    required this.looseBytes,
    required this.packCount,
    required this.packBytes,
  });

  /// Number of loose objects.
  final int looseObjects;

  /// Size of loose objects in bytes.
  final int looseBytes;

  /// Number of pack files.
  final int packCount;

  /// Size of pack files in bytes.
  final int packBytes;
}

/// Pure-Dart parsers and evaluators for Git repository maintenance output.
abstract final class GitMaintenanceParser {
  static const Set<String> _protectedExactNames = <String>{
    'main',
    'master',
    'develop',
    'trunk',
    'production',
    'prod',
    'staging',
  };

  static final RegExp _aheadRegex = RegExp(r'ahead (\d+)');

  /// Evaluates whether [repo] is eligible for a safe fast-forward pull.
  static GitPullEligibility evaluatePullEligibility(GitRepoInfo repo) {
    if (repo.currentBranch.startsWith('HEAD')) {
      return GitPullEligibility.detachedHead;
    }
    if (repo.remoteName == null || repo.remoteName!.isEmpty) {
      return GitPullEligibility.noRemote;
    }
    if (repo.hasUncommittedChanges) {
      return GitPullEligibility.dirtyWorkingTree;
    }
    if (repo.unpushedCommits > 0) {
      return GitPullEligibility.notFastForward;
    }
    if (repo.commitsBehind == 0) {
      return GitPullEligibility.alreadyUpToDate;
    }
    return GitPullEligibility.eligible;
  }

  /// Resolves the default branch name from `git symbolic-ref --short` output
  /// or falls back to `main` / `master` among [localBranches].
  static String? parseDefaultBranch(
    String? symbolicRefOutput,
    List<String> localBranches,
  ) {
    final trimmed = symbolicRefOutput?.trim() ?? '';
    if (trimmed.isNotEmpty) {
      final slashIndex = trimmed.indexOf('/');
      final candidate =
          slashIndex >= 0 ? trimmed.substring(slashIndex + 1) : trimmed;
      if (candidate.isNotEmpty) {
        return candidate;
      }
    }
    if (localBranches.contains('main')) {
      return 'main';
    }
    if (localBranches.contains('master')) {
      return 'master';
    }
    return null;
  }

  /// Returns `true` if [branchName] is the default branch or a protected branch.
  static bool isProtectedBranch(String branchName, String? defaultBranch) {
    final trimmed = branchName.trim();
    if (trimmed.isEmpty) {
      return true;
    }
    if (defaultBranch != null && trimmed == defaultBranch) {
      return true;
    }
    if (_protectedExactNames.contains(trimmed)) {
      return true;
    }
    if (trimmed.startsWith('release/') || trimmed.startsWith('hotfix/')) {
      return true;
    }
    return false;
  }

  /// Parses `git branch --merged` output into a set of branch names.
  static Set<String> parseMergedBranches(String output) {
    final merged = <String>{};
    for (final rawLine in output.split('\n')) {
      var line = rawLine.trim();
      if (line.isEmpty) {
        continue;
      }
      if (line.startsWith('* ') || line.startsWith('+ ')) {
        line = line.substring(2).trim();
      }
      if (line.isNotEmpty && !line.startsWith('(')) {
        merged.add(line);
      }
    }
    return merged;
  }

  /// Parses `git for-each-ref --format=%(refname:short)|%(objectname)|%(committerdate:unix)|%(HEAD)|%(upstream:track) refs/heads`.
  static List<GitBranchInfo> parseBranches(
    String forEachRefOutput, {
    required Set<String> mergedBranches,
    String? defaultBranch,
    DateTime? now,
    int staleDays = 90,
  }) {
    final referenceNow = now ?? DateTime.now();
    final branches = <GitBranchInfo>[];

    for (final rawLine in forEachRefOutput.split('\n')) {
      final line = rawLine.trimRight();
      if (line.isEmpty) {
        continue;
      }
      final parts = line.split('|');
      if (parts.length < 4) {
        continue;
      }
      final name = parts[0].trim();
      final commitId = parts[1].trim();
      final epochSeconds = int.tryParse(parts[2].trim());
      final isCurrent = parts[3].trim() == '*';
      final track = parts.length > 4 ? parts[4] : '';

      if (name.isEmpty || commitId.isEmpty) {
        continue;
      }

      final lastCommitDate = epochSeconds == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              epochSeconds * 1000,
              isUtc: true,
            ).toLocal();

      final isStale = lastCommitDate != null &&
          referenceNow.difference(lastCommitDate).inDays >= staleDays;
      final aheadMatch = _aheadRegex.firstMatch(track);
      final unpushedCommits =
          aheadMatch != null ? (int.tryParse(aheadMatch.group(1)!) ?? 0) : 0;

      branches.add(
        GitBranchInfo(
          name: name,
          commitId: commitId,
          lastCommitDate: lastCommitDate,
          isMerged: mergedBranches.contains(name),
          isStale: isStale,
          isCurrent: isCurrent,
          isDefault: defaultBranch != null && name == defaultBranch,
          isProtected: isProtectedBranch(name, defaultBranch),
          unpushedCommits: unpushedCommits,
        ),
      );
    }

    return branches;
  }

  /// Parses `git stash list --format=%gd|%ct|%s`.
  static List<GitStashInfo> parseStashes(
    String stashListOutput, {
    DateTime? now,
    int oldDays = 30,
  }) {
    final referenceNow = now ?? DateTime.now();
    final stashes = <GitStashInfo>[];

    for (final rawLine in stashListOutput.split('\n')) {
      final line = rawLine.trimRight();
      if (line.isEmpty) {
        continue;
      }
      final firstSep = line.indexOf('|');
      if (firstSep <= 0) {
        continue;
      }
      final secondSep = line.indexOf('|', firstSep + 1);
      if (secondSep <= firstSep) {
        continue;
      }

      final refName = line.substring(0, firstSep).trim();
      final epochStr = line.substring(firstSep + 1, secondSep).trim();
      final message = line.substring(secondSep + 1).trim();
      final epochSeconds = int.tryParse(epochStr);

      final createdAt = epochSeconds == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              epochSeconds * 1000,
              isUtc: true,
            ).toLocal();

      final ageDays = createdAt == null
          ? 0
          : referenceNow.difference(createdAt).inDays.clamp(0, 100000);

      stashes.add(
        GitStashInfo(
          refName: refName,
          message: message,
          createdAt: createdAt,
          ageDays: ageDays,
          isOld: ageDays >= oldDays,
        ),
      );
    }

    return stashes;
  }

  /// Parses `git count-objects -v` output.
  static GitCountObjectsSnapshot parseCountObjects(String output) {
    var looseObjects = 0;
    var looseKiB = 0;
    var packCount = 0;
    var packKiB = 0;

    for (final rawLine in output.split('\n')) {
      final colonIdx = rawLine.indexOf(':');
      if (colonIdx <= 0) {
        continue;
      }
      final key = rawLine.substring(0, colonIdx).trim();
      final value = int.tryParse(rawLine.substring(colonIdx + 1).trim()) ?? 0;
      switch (key) {
        case 'count':
          looseObjects = value;
        case 'size':
          looseKiB = value;
        case 'packs':
          packCount = value;
        case 'size-pack':
          packKiB = value;
      }
    }

    return GitCountObjectsSnapshot(
      looseObjects: looseObjects,
      looseBytes: looseKiB * 1024,
      packCount: packCount,
      packBytes: packKiB * 1024,
    );
  }

  /// Builds a [GitHistoryReport] with safe, non-rewriting cleanup suggestions
  /// when `.git` exceeds [largeHistoryThresholdBytes].
  static GitHistoryReport buildHistoryReport({
    required int gitDirBytes,
    required GitCountObjectsSnapshot countObjects,
    int largeHistoryThresholdBytes = 100 * 1024 * 1024,
  }) {
    final isLarge = gitDirBytes >= largeHistoryThresholdBytes;
    final suggestions = <GitCleanupSuggestion>[];

    if (isLarge) {
      suggestions.addAll(const <GitCleanupSuggestion>[
        GitCleanupSuggestion(
          title: 'Prune unreachable loose objects',
          description:
              'Safely packs and prunes unreachable objects without rewriting any commit history.',
          command: 'git gc --prune=now',
          rewritesHistory: false,
        ),
        GitCleanupSuggestion(
          title: 'Repack object database',
          description:
              'Consolidates pack files and improves delta compression without changing commits.',
          command: 'git repack -a -d --depth=250 --window=250',
          rewritesHistory: false,
        ),
        GitCleanupSuggestion(
          title: 'Expire old reflog entries',
          description:
              'Removes reflog entries older than 90 days before running garbage collection.',
          command: 'git reflog expire --expire=90.days.ago --all && git gc',
          rewritesHistory: false,
        ),
        GitCleanupSuggestion(
          title: 'Audit large historical blobs (manual only)',
          description:
              'If old binaries were committed in the past, inspect them manually with git-filter-repo. Storage Keeper never rewrites history automatically.',
          command: 'git filter-repo --analyze',
          rewritesHistory: true,
        ),
      ]);
    }

    return GitHistoryReport(
      gitDirBytes: gitDirBytes,
      packBytes: countObjects.packBytes,
      looseObjects: countObjects.looseObjects,
      packCount: countObjects.packCount,
      isUnusuallyLarge: isLarge,
      suggestions: suggestions,
    );
  }
}
