import 'package:storage_keeper/features/developer/domain/developer_models.dart';
import 'package:storage_keeper/features/developer/domain/git_maintenance_models.dart';

/// Progress callback invoked during batch repository fetching.
typedef GitFetchProgressCallback = void Function(GitFetchProgress progress);

/// Pure-Dart service for safe Git repository maintenance actions.
///
/// Uses the user's existing Git configuration and credentials without storing
/// any tokens or passwords in the app.
abstract interface class GitMaintenanceService {
  /// Fetches all [repositories] with remotes, reporting progress and
  /// per-repository errors without aborting the batch on individual failures.
  Future<GitFetchAllResult> fetchAllRepositories(
    List<GitRepoInfo> repositories, {
    GitFetchProgressCallback? onProgress,
  });

  /// Evaluates whether [repo] can be safely fast-forward pulled.
  GitPullEligibility evaluatePullEligibility(GitRepoInfo repo);

  /// Pulls [repo] only when the working tree is clean and the update is a
  /// simple fast-forward (`--ff-only`).
  Future<GitPullResult> pullFastForwardIfClean(GitRepoInfo repo);

  /// Inspects [repo] for merged/stale branches, old stashes, unpushed work,
  /// and unusually large `.git` history.
  Future<RepoMaintenanceDetails> inspectRepository(
    GitRepoInfo repo, {
    int staleBranchDays = 90,
    int oldStashDays = 30,
    int largeHistoryThresholdBytes = 100 * 1024 * 1024,
  });

  /// Records [commitId] in the action log and deletes [branchName] in
  /// [repoPath]. Never deletes default, protected, or checked-out branches.
  Future<BranchDeleteResult> deleteBranch({
    required String repoPath,
    required String branchName,
    required String commitId,
    String? defaultBranch,
    bool force = false,
  });

  /// Recreates a previously deleted branch at its recorded [commitId] and
  /// marks the corresponding action log entry as undone.
  Future<BranchDeleteResult> undoDeleteBranch({
    required int actionLogId,
    required String repoPath,
    required String branchName,
    required String commitId,
  });
}
