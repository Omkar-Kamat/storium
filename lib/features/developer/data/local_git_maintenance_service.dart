import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:storage_keeper/core/database/models/action_log_entry.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/safety/safety.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/developer/data/git_maintenance_parser.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';
import 'package:storage_keeper/features/developer/domain/git_maintenance_models.dart';
import 'package:storage_keeper/features/developer/domain/git_maintenance_service.dart';

/// Result of running a `git` CLI command.
class GitCommandResult {
  /// Creates a [GitCommandResult].
  const GitCommandResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
  });

  /// Exit code returned by `git`.
  final int exitCode;

  /// Standard output string.
  final String stdout;

  /// Standard error string.
  final String stderr;
}

/// Injectable runner for executing `git` commands in a repository directory.
typedef GitCommandRunner = Future<GitCommandResult> Function(
  List<String> args, {
  required String workingDirectory,
});

/// Injectable `.git` directory size calculator in bytes.
typedef GitDirSizeCalculator = Future<int> Function(String repoPath);

/// Local implementation of [GitMaintenanceService] using the user's existing
/// `git` binary, config, and credential helpers.
class LocalGitMaintenanceService implements GitMaintenanceService {
  /// Creates a [LocalGitMaintenanceService].
  LocalGitMaintenanceService({
    required ActionLogRepository actionLogRepository,
    GitCommandRunner? commandRunner,
    GitDirSizeCalculator? gitDirSizeCalculator,
    DateTime Function()? clock,
    SettingsService? settingsService,
    SafetyPolicy? safetyPolicy,
  }) : this._(
          actionLogRepository: actionLogRepository,
          commandRunner: commandRunner,
          gitDirSizeCalculator: gitDirSizeCalculator,
          clock: clock,
          settingsService: settingsService,
          safetyPolicy: safetyPolicy,
        );

  LocalGitMaintenanceService._({
    required this._actionLogRepository,
    GitCommandRunner? commandRunner,
    GitDirSizeCalculator? gitDirSizeCalculator,
    DateTime Function()? clock,
    SettingsService? settingsService,
    SafetyPolicy? safetyPolicy,
  })  : _commandRunner = commandRunner ?? _defaultCommandRunner,
        _gitDirSizeCalculator =
            gitDirSizeCalculator ?? _defaultGitDirSizeCalculator,
        _clock = clock ?? DateTime.now,
        _safetyPolicy = safetyPolicy ??
            DefaultSafetyPolicy(settingsService: settingsService);

  /// Action log type used when recording a deleted Git branch.
  static const String branchDeleteActionType = 'git_branch_delete';

  final ActionLogRepository _actionLogRepository;
  final GitCommandRunner _commandRunner;
  final GitDirSizeCalculator _gitDirSizeCalculator;
  final DateTime Function() _clock;
  final SafetyPolicy _safetyPolicy;

  @override
  Future<GitFetchAllResult> fetchAllRepositories(
    List<GitRepoInfo> repositories, {
    GitFetchProgressCallback? onProgress,
  }) async {
    await _safetyPolicy.ensureWritable(
      entryPoint: SafetyEntryPoint.labs,
      operation: SafetyOperationKind.developer,
    );
    final startedAt = _clock();
    final results = <GitFetchRepoResult>[];
    final total = repositories.length;

    for (var i = 0; i < total; i++) {
      final repo = repositories[i];
      onProgress?.call(
        GitFetchProgress(
          completedCount: i,
          totalCount: total,
          currentRepoName: repo.name,
          resultsSoFar: List<GitFetchRepoResult>.unmodifiable(results),
        ),
      );

      if (repo.remoteName == null || repo.remoteName!.isEmpty) {
        results.add(
          GitFetchRepoResult(
            repoPath: repo.path,
            repoName: repo.name,
            success: false,
            errorMessage: 'No remote configured.',
          ),
        );
        continue;
      }

      try {
        final cmd = await _commandRunner(
          const <String>['fetch', '--all', '--prune'],
          workingDirectory: repo.path,
        );
        if (cmd.exitCode == 0) {
          final summaryText = cmd.stderr.trim().isNotEmpty
              ? cmd.stderr.trim()
              : cmd.stdout.trim();
          results.add(
            GitFetchRepoResult(
              repoPath: repo.path,
              repoName: repo.name,
              success: true,
              summary: summaryText.isEmpty ? 'Up to date' : summaryText,
            ),
          );
        } else {
          final errorText = cmd.stderr.trim().isNotEmpty
              ? cmd.stderr.trim()
              : (cmd.stdout.trim().isNotEmpty
                  ? cmd.stdout.trim()
                  : 'git fetch exited with code ${cmd.exitCode}');
          results.add(
            GitFetchRepoResult(
              repoPath: repo.path,
              repoName: repo.name,
              success: false,
              errorMessage: errorText,
            ),
          );
        }
      } catch (error) {
        results.add(
          GitFetchRepoResult(
            repoPath: repo.path,
            repoName: repo.name,
            success: false,
            errorMessage: error.toString(),
          ),
        );
      }
    }

    onProgress?.call(
      GitFetchProgress(
        completedCount: total,
        totalCount: total,
        currentRepoName: '',
        resultsSoFar: List<GitFetchRepoResult>.unmodifiable(results),
      ),
    );

    return GitFetchAllResult(
      results: List<GitFetchRepoResult>.unmodifiable(results),
      startedAt: startedAt,
      completedAt: _clock(),
    );
  }

  @override
  GitPullEligibility evaluatePullEligibility(GitRepoInfo repo) =>
      GitMaintenanceParser.evaluatePullEligibility(repo);

  @override
  Future<GitPullResult> pullFastForwardIfClean(GitRepoInfo repo) async {
    await _safetyPolicy.ensureWritable(
      entryPoint: SafetyEntryPoint.labs,
      operation: SafetyOperationKind.developer,
      targetPath: repo.path,
    );
    final eligibility = evaluatePullEligibility(repo);
    switch (eligibility) {
      case GitPullEligibility.detachedHead:
        return GitPullResult(
          repoPath: repo.path,
          eligibility: eligibility,
          success: false,
          message: 'Cannot pull while HEAD is detached.',
        );
      case GitPullEligibility.noRemote:
        return GitPullResult(
          repoPath: repo.path,
          eligibility: eligibility,
          success: false,
          message: 'No remote is configured for this repository.',
        );
      case GitPullEligibility.dirtyWorkingTree:
        return GitPullResult(
          repoPath: repo.path,
          eligibility: eligibility,
          success: false,
          message:
              'Working tree has uncommitted changes. Commit or stash them before pulling.',
        );
      case GitPullEligibility.notFastForward:
        return GitPullResult(
          repoPath: repo.path,
          eligibility: eligibility,
          success: false,
          message:
              'Local branch has unpushed commits; only simple fast-forward pulls are allowed.',
        );
      case GitPullEligibility.alreadyUpToDate:
      case GitPullEligibility.eligible:
        break;
    }

    // Re-verify live working tree cleanliness before running pull.
    final statusCmd = await _commandRunner(
      const <String>['status', '--porcelain'],
      workingDirectory: repo.path,
    );
    if (statusCmd.exitCode != 0) {
      return GitPullResult(
        repoPath: repo.path,
        eligibility: eligibility,
        success: false,
        message: statusCmd.stderr.trim().isNotEmpty
            ? statusCmd.stderr.trim()
            : 'Unable to verify working tree status.',
      );
    }
    if (statusCmd.stdout.trim().isNotEmpty) {
      return GitPullResult(
        repoPath: repo.path,
        eligibility: GitPullEligibility.dirtyWorkingTree,
        success: false,
        message:
            'Working tree has uncommitted changes. Commit or stash them before pulling.',
      );
    }

    final pullCmd = await _commandRunner(
      const <String>['pull', '--ff-only'],
      workingDirectory: repo.path,
    );
    if (pullCmd.exitCode == 0) {
      final out = pullCmd.stdout.trim();
      return GitPullResult(
        repoPath: repo.path,
        eligibility: eligibility,
        success: true,
        message: out.isEmpty ? 'Fast-forward pull completed.' : out,
      );
    }

    final err = pullCmd.stderr.trim().isNotEmpty
        ? pullCmd.stderr.trim()
        : pullCmd.stdout.trim();
    return GitPullResult(
      repoPath: repo.path,
      eligibility: GitPullEligibility.notFastForward,
      success: false,
      message: err.isEmpty
          ? 'Pull aborted: branch cannot be fast-forwarded.'
          : err,
    );
  }

  @override
  Future<RepoMaintenanceDetails> inspectRepository(
    GitRepoInfo repo, {
    int staleBranchDays = 90,
    int oldStashDays = 30,
    int largeHistoryThresholdBytes = 100 * 1024 * 1024,
  }) async {
    final now = _clock();

    final symRefCmd = await _commandRunner(
      const <String>['symbolic-ref', '--short', 'refs/remotes/origin/HEAD'],
      workingDirectory: repo.path,
    );

    final refsCmd = await _commandRunner(
      const <String>[
        'for-each-ref',
        '--format=%(refname:short)|%(objectname)|%(committerdate:unix)|%(HEAD)|%(upstream:track)',
        'refs/heads',
      ],
      workingDirectory: repo.path,
    );

    final rawBranchNames = refsCmd.exitCode == 0
        ? refsCmd.stdout
            .split('\n')
            .map((l) => l.split('|').first.trim())
            .where((n) => n.isNotEmpty)
            .toList(growable: false)
        : const <String>[];

    final defaultBranch = GitMaintenanceParser.parseDefaultBranch(
      symRefCmd.exitCode == 0 ? symRefCmd.stdout : null,
      rawBranchNames,
    );

    final mergedArgs = defaultBranch != null
        ? <String>['branch', '--merged', defaultBranch]
        : const <String>['branch', '--merged'];
    final mergedCmd = await _commandRunner(
      mergedArgs,
      workingDirectory: repo.path,
    );
    final mergedBranches = mergedCmd.exitCode == 0
        ? GitMaintenanceParser.parseMergedBranches(mergedCmd.stdout)
        : <String>{};

    final branches = refsCmd.exitCode == 0
        ? GitMaintenanceParser.parseBranches(
            refsCmd.stdout,
            mergedBranches: mergedBranches,
            defaultBranch: defaultBranch,
            now: now,
            staleDays: staleBranchDays,
          )
        : const <GitBranchInfo>[];

    final stashCmd = await _commandRunner(
      const <String>['stash', 'list', '--format=%gd|%ct|%s'],
      workingDirectory: repo.path,
    );
    final stashes = stashCmd.exitCode == 0
        ? GitMaintenanceParser.parseStashes(
            stashCmd.stdout,
            now: now,
            oldDays: oldStashDays,
          )
        : const <GitStashInfo>[];

    final countCmd = await _commandRunner(
      const <String>['count-objects', '-v'],
      workingDirectory: repo.path,
    );
    final countSnapshot = countCmd.exitCode == 0
        ? GitMaintenanceParser.parseCountObjects(countCmd.stdout)
        : const GitCountObjectsSnapshot(
            looseObjects: 0,
            looseBytes: 0,
            packCount: 0,
            packBytes: 0,
          );
    final gitDirBytes = await _gitDirSizeCalculator(repo.path);
    final historyReport = GitMaintenanceParser.buildHistoryReport(
      gitDirBytes: gitDirBytes,
      countObjects: countSnapshot,
      largeHistoryThresholdBytes: largeHistoryThresholdBytes,
    );

    return RepoMaintenanceDetails(
      repoPath: repo.path,
      defaultBranch: defaultBranch,
      branches: branches,
      stashes: stashes,
      historyReport: historyReport,
      unpushedCommitsCount: repo.unpushedCommits,
      uncommittedCount: repo.uncommittedCount,
      inspectedAt: now,
    );
  }

  @override
  Future<BranchDeleteResult> deleteBranch({
    required String repoPath,
    required String branchName,
    required String commitId,
    String? defaultBranch,
    bool force = false,
  }) async {
    await _safetyPolicy.ensureWritable(
      entryPoint: SafetyEntryPoint.labs,
      operation: SafetyOperationKind.developer,
      targetPath: repoPath,
    );
    if (GitMaintenanceParser.isProtectedBranch(branchName, defaultBranch)) {
      return BranchDeleteResult(
        repoPath: repoPath,
        branchName: branchName,
        commitId: commitId,
        success: false,
        message: 'Cannot delete default or protected branch "$branchName".',
      );
    }

    // Resolve exact tip commit ID before deletion so Undo can recreate it.
    final revParse = await _commandRunner(
      <String>['rev-parse', 'refs/heads/$branchName'],
      workingDirectory: repoPath,
    );
    final resolvedCommitId = revParse.exitCode == 0 &&
            revParse.stdout.trim().isNotEmpty
        ? revParse.stdout.trim()
        : commitId;

    if (resolvedCommitId.isEmpty) {
      return BranchDeleteResult(
        repoPath: repoPath,
        branchName: branchName,
        commitId: commitId,
        success: false,
        message: 'Could not resolve tip commit ID for "$branchName".',
      );
    }

    final logged = await _actionLogRepository.insert(
      ActionLogEntry(
        actionType: branchDeleteActionType,
        targetPath: repoPath,
        destinationPath: branchName,
        undoData: jsonEncode(<String, Object?>{
          'repoPath': repoPath,
          'branchName': branchName,
          'commitId': resolvedCommitId,
          'force': force,
        }),
        createdAt: _clock().toUtc(),
      ),
    );

    final deleteCmd = await _commandRunner(
      <String>['branch', force ? '-D' : '-d', '--', branchName],
      workingDirectory: repoPath,
    );

    if (deleteCmd.exitCode == 0) {
      return BranchDeleteResult(
        repoPath: repoPath,
        branchName: branchName,
        commitId: resolvedCommitId,
        actionLogId: logged.id,
        success: true,
        message:
            'Deleted branch "$branchName" (recorded commit ${resolvedCommitId.substring(0, resolvedCommitId.length > 7 ? 7 : resolvedCommitId.length)}).',
      );
    }

    if (logged.id != null) {
      await _actionLogRepository.updateStatus(
        logged.id!,
        ActionLogStatus.failed,
      );
    }
    final err = deleteCmd.stderr.trim().isNotEmpty
        ? deleteCmd.stderr.trim()
        : deleteCmd.stdout.trim();
    return BranchDeleteResult(
      repoPath: repoPath,
      branchName: branchName,
      commitId: resolvedCommitId,
      success: false,
      message: err.isEmpty ? 'Failed to delete branch "$branchName".' : err,
    );
  }

  @override
  Future<BranchDeleteResult> undoDeleteBranch({
    required int actionLogId,
    required String repoPath,
    required String branchName,
    required String commitId,
  }) async {
    await _safetyPolicy.ensureWritable(
      entryPoint: SafetyEntryPoint.labs,
      operation: SafetyOperationKind.restore,
      targetPath: repoPath,
    );
    final recreateCmd = await _commandRunner(
      <String>['branch', '--', branchName, commitId],
      workingDirectory: repoPath,
    );

    if (recreateCmd.exitCode == 0) {
      await _actionLogRepository.markUndone(
        actionLogId,
        undoneAt: _clock().toUtc(),
      );
      return BranchDeleteResult(
        repoPath: repoPath,
        branchName: branchName,
        commitId: commitId,
        actionLogId: actionLogId,
        success: true,
        message:
            'Recreated branch "$branchName" at ${commitId.substring(0, commitId.length > 7 ? 7 : commitId.length)}.',
      );
    }

    final err = recreateCmd.stderr.trim().isNotEmpty
        ? recreateCmd.stderr.trim()
        : recreateCmd.stdout.trim();
    return BranchDeleteResult(
      repoPath: repoPath,
      branchName: branchName,
      commitId: commitId,
      actionLogId: actionLogId,
      success: false,
      message: err.isEmpty ? 'Failed to recreate branch "$branchName".' : err,
    );
  }

  static Future<GitCommandResult> _defaultCommandRunner(
    List<String> args, {
    required String workingDirectory,
  }) async {
    try {
      final result = await Process.run(
        'git',
        args,
        workingDirectory: workingDirectory,
        environment: const <String, String>{
          'GIT_TERMINAL_PROMPT': '0',
          'GIT_SSH_COMMAND': 'ssh -o BatchMode=yes',
        },
      ).timeout(const Duration(seconds: 60));
      return GitCommandResult(
        exitCode: result.exitCode,
        stdout: result.stdout is String ? result.stdout as String : '',
        stderr: result.stderr is String ? result.stderr as String : '',
      );
    } on TimeoutException {
      return const GitCommandResult(
        exitCode: -1,
        stdout: '',
        stderr: 'git command timed out after 60 seconds.',
      );
    }
  }

  static Future<int> _defaultGitDirSizeCalculator(String repoPath) async {
    final gitEntry = Directory('$repoPath${Platform.pathSeparator}.git');
    if (!await gitEntry.exists()) {
      return 0;
    }
    var total = 0;
    try {
      await for (final entity in gitEntry.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is File) {
          try {
            total += await entity.length();
          } catch (_) {
            // Skip unreadable files.
          }
        }
      }
    } catch (_) {
      // Skip unreadable directories.
    }
    return total;
  }
}
