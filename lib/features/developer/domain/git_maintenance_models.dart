/// Result of fetching a single Git repository from its configured remote(s).
class GitFetchRepoResult {
  /// Creates a [GitFetchRepoResult].
  const GitFetchRepoResult({
    required this.repoPath,
    required this.repoName,
    required this.success,
    this.errorMessage,
    this.summary,
  });

  /// Absolute path to the repository.
  final String repoPath;

  /// Display name of the repository.
  final String repoName;

  /// Whether `git fetch` succeeded.
  final bool success;

  /// Per-repository error message when [success] is `false`.
  final String? errorMessage;

  /// Brief summary of fetch output when available.
  final String? summary;
}

/// Progress snapshot emitted while fetching multiple repositories.
class GitFetchProgress {
  /// Creates a [GitFetchProgress].
  const GitFetchProgress({
    required this.completedCount,
    required this.totalCount,
    required this.currentRepoName,
    required this.resultsSoFar,
  });

  /// Number of repositories processed so far.
  final int completedCount;

  /// Total repositories scheduled for fetching.
  final int totalCount;

  /// Name of the repository currently being fetched.
  final String currentRepoName;

  /// Results collected so far.
  final List<GitFetchRepoResult> resultsSoFar;
}

/// Aggregate result of fetching all discovered repositories.
class GitFetchAllResult {
  /// Creates a [GitFetchAllResult].
  const GitFetchAllResult({
    required this.results,
    required this.startedAt,
    required this.completedAt,
  });

  /// Per-repository fetch outcomes.
  final List<GitFetchRepoResult> results;

  /// Timestamp when the batch fetch started.
  final DateTime startedAt;

  /// Timestamp when the batch fetch finished.
  final DateTime completedAt;

  /// Number of repositories fetched without error.
  int get succeededCount => results.where((r) => r.success).length;

  /// Number of repositories that failed to fetch.
  int get failedCount => results.where((r) => !r.success).length;

  /// Results for repositories that failed to fetch.
  List<GitFetchRepoResult> get failures =>
      results.where((r) => !r.success).toList(growable: false);
}

/// Eligibility status for performing a safe fast-forward pull.
enum GitPullEligibility {
  /// Working tree is clean and branch can be fast-forwarded.
  eligible,

  /// Working tree has uncommitted or untracked changes.
  dirtyWorkingTree,

  /// Repository has no configured remote.
  noRemote,

  /// Current branch is detached HEAD.
  detachedHead,

  /// Local branch has unpushed commits or has diverged from upstream.
  notFastForward,

  /// Local branch is already up to date with upstream.
  alreadyUpToDate,
}

/// Result of attempting a fast-forward pull on a repository.
class GitPullResult {
  /// Creates a [GitPullResult].
  const GitPullResult({
    required this.repoPath,
    required this.eligibility,
    required this.success,
    required this.message,
  });

  /// Absolute path to the repository.
  final String repoPath;

  /// Pre-check eligibility status.
  final GitPullEligibility eligibility;

  /// Whether the pull succeeded (or was already up to date without error).
  final bool success;

  /// Human-readable outcome or refusal reason.
  final String message;
}

/// Metadata for a local Git branch evaluated during housekeeping.
class GitBranchInfo {
  /// Creates a [GitBranchInfo].
  const GitBranchInfo({
    required this.name,
    required this.commitId,
    required this.lastCommitDate,
    required this.isMerged,
    required this.isStale,
    required this.isCurrent,
    required this.isDefault,
    required this.isProtected,
    this.unpushedCommits = 0,
  });

  /// Short local branch name (e.g. `feature/login`).
  final String name;

  /// Full 40-character (or SHA-256) commit ID at the branch tip.
  final String commitId;

  /// Timestamp of the tip commit on this branch.
  final DateTime? lastCommitDate;

  /// Whether this branch is already merged into the base/current branch.
  final bool isMerged;

  /// Whether this branch has had no commits within the stale threshold.
  final bool isStale;

  /// Whether this branch is currently checked out (`HEAD`).
  final bool isCurrent;

  /// Whether this branch is the repository's default branch.
  final bool isDefault;

  /// Whether this branch matches a protected branch rule.
  final bool isProtected;

  /// Number of unpushed commits ahead of upstream, if known.
  final int unpushedCommits;

  /// Abbreviated 7-character commit ID for display.
  String get shortCommitId =>
      commitId.length > 7 ? commitId.substring(0, 7) : commitId;

  /// Whether this branch may be offered for deletion.
  ///
  /// Never offers the currently checked-out branch, the default branch, or
  /// protected branches.
  bool get canOfferDelete =>
      !isCurrent && !isDefault && !isProtected && (isMerged || isStale);
}

/// Metadata for a Git stash entry.
class GitStashInfo {
  /// Creates a [GitStashInfo].
  const GitStashInfo({
    required this.refName,
    required this.message,
    required this.createdAt,
    required this.ageDays,
    required this.isOld,
  });

  /// Stash reference name (e.g. `stash@{0}`).
  final String refName;

  /// Stash summary message.
  final String message;

  /// Timestamp when the stash was created.
  final DateTime? createdAt;

  /// Age of the stash in whole days.
  final int ageDays;

  /// Whether this stash exceeds the old-stash threshold.
  final bool isOld;
}

/// A safe, non-destructive cleanup suggestion for large Git history.
class GitCleanupSuggestion {
  /// Creates a [GitCleanupSuggestion].
  const GitCleanupSuggestion({
    required this.title,
    required this.description,
    required this.command,
    required this.rewritesHistory,
  });

  /// Short action title.
  final String title;

  /// Plain-language explanation of what this command does.
  final String description;

  /// Shell command the user can review or run manually.
  final String command;

  /// Whether this suggestion involves history rewriting (never auto-run).
  final bool rewritesHistory;
}

/// History and object database size report for a repository.
class GitHistoryReport {
  /// Creates a [GitHistoryReport].
  const GitHistoryReport({
    required this.gitDirBytes,
    required this.packBytes,
    required this.looseObjects,
    required this.packCount,
    required this.isUnusuallyLarge,
    required this.suggestions,
  });

  /// Total size of the `.git` directory in bytes.
  final int gitDirBytes;

  /// Size of packed objects in bytes.
  final int packBytes;

  /// Number of loose objects reported by `git count-objects`.
  final int looseObjects;

  /// Number of pack files.
  final int packCount;

  /// Whether `.git` size exceeds the large-history threshold.
  final bool isUnusuallyLarge;

  /// Safe cleanup suggestions (and manual-only notes if history is huge).
  final List<GitCleanupSuggestion> suggestions;
}

/// Full maintenance inspection snapshot for a single repository.
class RepoMaintenanceDetails {
  /// Creates a [RepoMaintenanceDetails].
  const RepoMaintenanceDetails({
    required this.repoPath,
    required this.defaultBranch,
    required this.branches,
    required this.stashes,
    required this.historyReport,
    required this.unpushedCommitsCount,
    required this.uncommittedCount,
    required this.inspectedAt,
  });

  /// Absolute path to the repository.
  final String repoPath;

  /// Detected default branch name (e.g. `main`), or `null` if unknown.
  final String? defaultBranch;

  /// All local branches inspected in this repository.
  final List<GitBranchInfo> branches;

  /// All stashes in this repository.
  final List<GitStashInfo> stashes;

  /// History and `.git` size report.
  final GitHistoryReport historyReport;

  /// Number of unpushed commits on the current branch.
  final int unpushedCommitsCount;

  /// Number of uncommitted/untracked changes in the working tree.
  final int uncommittedCount;

  /// Timestamp when inspection completed.
  final DateTime inspectedAt;

  /// Local branches eligible to be offered for deletion (merged or stale,
  /// never current, default, or protected).
  List<GitBranchInfo> get deletableBranches =>
      branches.where((b) => b.canOfferDelete).toList(growable: false);

  /// Stashes considered old.
  List<GitStashInfo> get oldStashes =>
      stashes.where((s) => s.isOld).toList(growable: false);

  /// Whether the repository has unpushed commits or uncommitted changes.
  bool get hasUnpushedOrDirtyWork =>
      unpushedCommitsCount > 0 || uncommittedCount > 0;
}

/// Result of deleting or recreating a local Git branch.
class BranchDeleteResult {
  /// Creates a [BranchDeleteResult].
  const BranchDeleteResult({
    required this.repoPath,
    required this.branchName,
    required this.commitId,
    required this.success,
    required this.message,
    this.actionLogId,
  });

  /// Absolute path to the repository.
  final String repoPath;

  /// Branch name that was deleted or restored.
  final String branchName;

  /// Recorded tip commit ID.
  final String commitId;

  /// Whether the operation succeeded.
  final bool success;

  /// Human-readable status message.
  final String message;

  /// Database ID of the recorded `action_log` entry, if logged.
  final int? actionLogId;
}
