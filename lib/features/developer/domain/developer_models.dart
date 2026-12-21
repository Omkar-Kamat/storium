/// Supported developer project ecosystems detected in a repository.
enum ProjectType {
  /// Flutter or pure-Dart project (`pubspec.yaml`).
  flutterDart('Flutter / Dart'),

  /// Node.js / JavaScript / TypeScript project (`package.json`).
  node('Node'),

  /// Rust project (`Cargo.toml`).
  rust('Rust'),

  /// Go module project (`go.mod`).
  go('Go'),

  /// Java / JVM project (`pom.xml`, `build.gradle`, `build.gradle.kts`).
  java('Java'),

  /// Python project (`pyproject.toml`, `setup.py`, `requirements.txt`).
  python('Python'),

  /// Unclassified or multi-language repository.
  other('Other');

  const ProjectType(this.label);

  /// Human-readable display label.
  final String label;
}

/// Sort fields available for the Developer repository list.
enum RepoSortField {
  /// Sort by repository directory name.
  name('Name'),

  /// Sort by total size on disk.
  size('Total size'),

  /// Sort by regenerable build output size.
  regenerableSize('Regenerable size'),

  /// Sort by last commit date.
  lastCommit('Last commit'),

  /// Sort by number of uncommitted changes.
  uncommitted('Uncommitted changes');

  const RepoSortField(this.label);

  /// Human-readable label for sort dropdowns.
  final String label;
}

/// Quick boolean filters for narrowing discovered repositories.
enum RepoQuickFilter {
  /// Only repositories with staged, unstaged, or untracked changes.
  hasUncommitted('Has uncommitted work'),

  /// Only repositories with no commits in the last 90 days.
  stale90Days('Not touched in 90 days'),

  /// Only repositories with local commits ahead of upstream.
  unpushed('Unpushed commits'),

  /// Only repositories behind their local upstream tracking ref.
  behindRemote('Behind remote');

  const RepoQuickFilter(this.label);

  /// Human-readable chip label.
  final String label;
}

/// Read-only metadata and Git status snapshot for a single repository.
class GitRepoInfo {
  /// Creates a [GitRepoInfo].
  const GitRepoInfo({
    required this.name,
    required this.path,
    required this.projectType,
    required this.currentBranch,
    required this.remoteName,
    required this.remoteUrl,
    required this.lastCommitDate,
    required this.uncommittedCount,
    required this.unpushedCommits,
    required this.commitsBehind,
    required this.sizeBytes,
    required this.regenerableBytes,
    required this.regenerableDirs,
    this.isNested = false,
  });

  /// Reconstructs a [GitRepoInfo] from a JSON map.
  factory GitRepoInfo.fromJson(Map<String, Object?> json) {
    final typeName = json['projectType'] as String? ?? ProjectType.other.name;
    final projectType = ProjectType.values.firstWhere(
      (e) => e.name == typeName,
      orElse: () => ProjectType.other,
    );
    final lastCommitMs = json['lastCommitMs'] as int?;
    final dirsRaw = json['regenerableDirs'] as List<Object?>? ?? const [];

    return GitRepoInfo(
      name: json['name'] as String? ?? '',
      path: json['path'] as String? ?? '',
      projectType: projectType,
      currentBranch: json['currentBranch'] as String? ?? 'HEAD',
      remoteName: json['remoteName'] as String?,
      remoteUrl: json['remoteUrl'] as String?,
      lastCommitDate: lastCommitMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(lastCommitMs, isUtc: true)
              .toLocal(),
      uncommittedCount: json['uncommittedCount'] as int? ?? 0,
      unpushedCommits: json['unpushedCommits'] as int? ?? 0,
      commitsBehind: json['commitsBehind'] as int? ?? 0,
      sizeBytes: json['sizeBytes'] as int? ?? 0,
      regenerableBytes: json['regenerableBytes'] as int? ?? 0,
      regenerableDirs: dirsRaw.whereType<String>().toList(growable: false),
      isNested: json['isNested'] as bool? ?? false,
    );
  }

  /// Directory name of the repository.
  final String name;

  /// Absolute path to the repository root.
  final String path;

  /// Detected primary project ecosystem.
  final ProjectType projectType;

  /// Current checked-out branch, or `HEAD (detached)` / `HEAD` when unborn.
  final String currentBranch;

  /// Primary remote name (typically `origin`), or `null` if none configured.
  final String? remoteName;

  /// Primary remote URL, or `null` if none configured.
  final String? remoteUrl;

  /// Timestamp of the latest commit on `HEAD`, or `null` for unborn repos.
  final DateTime? lastCommitDate;

  /// Number of changed/untracked paths reported by `git status --porcelain`.
  final int uncommittedCount;

  /// Number of commits ahead of the configured upstream branch.
  final int unpushedCommits;

  /// Number of commits behind the configured upstream branch.
  final int commitsBehind;

  /// Total size on disk of the repository directory in bytes.
  final int sizeBytes;

  /// Bytes inside regenerable build/dependency folders (e.g. `node_modules`).
  final int regenerableBytes;

  /// Relative names/paths of detected regenerable folders in this repo.
  final List<String> regenerableDirs;

  /// Whether this repository is nested inside another scanned Git repository.
  final bool isNested;

  /// Whether there are any uncommitted or untracked changes.
  bool get hasUncommittedChanges => uncommittedCount > 0;

  /// Whether the repository has had no commits in at least [days] days.
  bool isStale({int days = 90, DateTime? now}) {
    final commitDate = lastCommitDate;
    if (commitDate == null) {
      return false;
    }
    final reference = now ?? DateTime.now();
    return reference.difference(commitDate).inDays >= days;
  }

  /// Serializes this snapshot to JSON for local caching.
  Map<String, Object?> toJson() => <String, Object?>{
        'name': name,
        'path': path,
        'projectType': projectType.name,
        'currentBranch': currentBranch,
        'remoteName': remoteName,
        'remoteUrl': remoteUrl,
        'lastCommitMs': lastCommitDate?.toUtc().millisecondsSinceEpoch,
        'uncommittedCount': uncommittedCount,
        'unpushedCommits': unpushedCommits,
        'commitsBehind': commitsBehind,
        'sizeBytes': sizeBytes,
        'regenerableBytes': regenerableBytes,
        'regenerableDirs': regenerableDirs,
        'isNested': isNested,
      };
}

/// Progress update emitted while scanning folders for Git repositories.
class DeveloperScanProgress {
  /// Creates a [DeveloperScanProgress].
  const DeveloperScanProgress({
    required this.scannedFolders,
    required this.totalFolders,
    required this.reposFound,
    this.currentPath,
  });

  /// Number of root scan folders completed so far.
  final int scannedFolders;

  /// Total number of root scan folders queued.
  final int totalFolders;

  /// Number of Git repositories discovered so far.
  final int reposFound;

  /// Current folder or repository being inspected.
  final String? currentPath;
}

/// Complete result of scanning user-selected developer folders.
class DeveloperScanResult {
  /// Creates a [DeveloperScanResult].
  const DeveloperScanResult({
    required this.scanFolders,
    required this.repositories,
    required this.scannedAt,
    this.warnings = const <String>[],
  });

  /// Reconstructs a [DeveloperScanResult] from a JSON map.
  factory DeveloperScanResult.fromJson(Map<String, Object?> json) {
    final foldersRaw = json['scanFolders'] as List<Object?>? ?? const [];
    final reposRaw = json['repositories'] as List<Object?>? ?? const [];
    final warningsRaw = json['warnings'] as List<Object?>? ?? const [];
    final scannedMs = json['scannedAtMs'] as int? ?? 0;

    return DeveloperScanResult(
      scanFolders: foldersRaw.whereType<String>().toList(growable: false),
      repositories: reposRaw
          .whereType<Map<String, Object?>>()
          .map(GitRepoInfo.fromJson)
          .toList(growable: false),
      scannedAt: DateTime.fromMillisecondsSinceEpoch(scannedMs, isUtc: true)
          .toLocal(),
      warnings: warningsRaw.whereType<String>().toList(growable: false),
    );
  }

  /// Root folders that were scanned.
  final List<String> scanFolders;

  /// Discovered repositories.
  final List<GitRepoInfo> repositories;

  /// Timestamp when the scan completed.
  final DateTime scannedAt;

  /// Non-fatal warnings (e.g., unreadable folders).
  final List<String> warnings;

  /// Combined disk usage of all discovered repositories.
  int get totalBytes =>
      repositories.fold<int>(0, (sum, repo) => sum + repo.sizeBytes);

  /// Combined regenerable build/dependency size across all repositories.
  int get totalRegenerableBytes =>
      repositories.fold<int>(0, (sum, repo) => sum + repo.regenerableBytes);

  /// Serializes this result to JSON for local caching.
  Map<String, Object?> toJson() => <String, Object?>{
        'scanFolders': scanFolders,
        'repositories': repositories.map((r) => r.toJson()).toList(),
        'scannedAtMs': scannedAt.toUtc().millisecondsSinceEpoch,
        'warnings': warnings,
      };
}
