import 'package:storage_keeper/core/database/models/trash_index_entry.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';

/// Category of a regenerable developer artifact or cache.
enum DeveloperArtifactKind {
  /// Per-project dependency folder (e.g. `node_modules`, `.venv`).
  projectDependency('Dependencies'),

  /// Per-project build or output folder (e.g. `build`, `dist`, `target`).
  projectBuild('Build output'),

  /// Per-project tool cache (e.g. `.dart_tool`, `.next`, `.pytest_cache`).
  projectCache('Tool cache'),

  /// Global package manager cache (e.g. `~/.npm`, `~/.cache/pip`, `~/.pub-cache`).
  globalPackageCache('Package cache'),

  /// Global language toolchain cache (e.g. `~/.cache/go-build`, `~/.gradle/caches`).
  globalToolchainCache('Toolchain cache'),

  /// Old or unused SDK / runtime version (e.g. `~/.nvm/versions/node/*`).
  oldSdkVersion('Old SDK version'),

  /// Stopped or unused Docker container.
  dockerContainer('Docker container'),

  /// Unused or dangling Docker image.
  dockerImage('Docker image'),

  /// Unused Docker volume.
  dockerVolume('Docker volume');

  const DeveloperArtifactKind(this.label);

  /// Human-readable category label.
  final String label;

  /// Whether this kind is managed by Docker rather than the local filesystem.
  bool get isDocker =>
      this == dockerContainer || this == dockerImage || this == dockerVolume;
}

/// A regenerable dependency, build, or cache folder inside a Git repository.
class ProjectArtifact {
  /// Creates a [ProjectArtifact].
  const ProjectArtifact({
    required this.id,
    required this.repoPath,
    required this.repoName,
    required this.projectType,
    required this.dirName,
    required this.path,
    required this.kind,
    required this.sizeBytes,
    required this.lastActivity,
    required this.rebuildCommand,
    required this.isGitClean,
    this.containsUntrackedFiles = false,
  });

  /// Stable identifier (typically [path]).
  final String id;

  /// Root path of the owning Git repository.
  final String repoPath;

  /// Display name of the owning Git repository.
  final String repoName;

  /// Detected project ecosystem.
  final ProjectType projectType;

  /// Relative directory name (e.g. `node_modules`, `build`, `.dart_tool`).
  final String dirName;

  /// Absolute path to the regenerable directory.
  final String path;

  /// Classification of the artifact.
  final DeveloperArtifactKind kind;

  /// Recursive size in bytes on disk.
  final int sizeBytes;

  /// Most recent modification timestamp inside the artifact or repo.
  final DateTime? lastActivity;

  /// Command that rebuilds or re-downloads this artifact.
  final String rebuildCommand;

  /// Whether the owning repository has a clean Git working tree.
  final bool isGitClean;

  /// Whether `git status` reported untracked (non-ignored) files inside this path.
  final bool containsUntrackedFiles;

  /// Whether this artifact can be offered without explicit dirty-repo confirmation.
  bool get isSafeByDefault => isGitClean && !containsUntrackedFiles;
}

/// A global package manager cache, toolchain cache, old SDK, or Docker item.
class GlobalCacheItem {
  /// Creates a [GlobalCacheItem].
  const GlobalCacheItem({
    required this.id,
    required this.name,
    required this.categoryLabel,
    required this.path,
    required this.kind,
    required this.sizeBytes,
    required this.lastActivity,
    required this.rebuildCommand,
    this.dockerCommand,
    this.dockerArgs = const <String>[],
  });

  /// Stable identifier.
  final String id;

  /// Human-readable item name (e.g. `npm cache`, `node v18.19.0`).
  final String name;

  /// Grouping label (e.g. `Package Manager Caches`, `Docker`).
  final String categoryLabel;

  /// Filesystem path for local caches, or resource identifier for Docker items.
  final String path;

  /// Classification of the cache item.
  final DeveloperArtifactKind kind;

  /// Size in bytes on disk or reported by Docker.
  final int sizeBytes;

  /// Most recent modification or creation timestamp, if known.
  final DateTime? lastActivity;

  /// Command that rebuilds or re-pulls this cache/item.
  final String rebuildCommand;

  /// Executable name for Docker operations (e.g. `docker`), or `null` for local FS.
  final String? dockerCommand;

  /// Exact arguments passed to [dockerCommand] when executing removal.
  final List<String> dockerArgs;

  /// Whether this item is removed via Docker's own CLI rather than Safe Trash.
  bool get isDocker => kind.isDocker;

  /// Human-readable preview of the exact Docker command, if applicable.
  String? get dockerCommandPreview =>
      dockerCommand == null ? null : '$dockerCommand ${dockerArgs.join(' ')}';
}

/// Result of inspecting local Docker containers, images, and volumes.
class DockerSummary {
  /// Creates a [DockerSummary].
  const DockerSummary({
    required this.isInstalled,
    required this.isDaemonRunning,
    required this.items,
    this.errorMessage,
  });

  /// Convenience empty summary when Docker inspection has not been run.
  const DockerSummary.notInspected()
      : isInstalled = false,
        isDaemonRunning = false,
        items = const <GlobalCacheItem>[],
        errorMessage = null;

  /// Whether the `docker` binary is available on `PATH`.
  final bool isInstalled;

  /// Whether the Docker daemon responded to read-only inspection commands.
  final bool isDaemonRunning;

  /// Reclaimable Docker containers, images, and volumes.
  final List<GlobalCacheItem> items;

  /// Optional status or error detail when Docker is unavailable.
  final String? errorMessage;

  /// Total reclaimable bytes across [items].
  int get totalBytes => items.fold<int>(0, (sum, item) => sum + item.sizeBytes);
}

/// Plan produced by `'clean projects not touched in N days'` (dry-run or live).
class StaleProjectCleanPlan {
  /// Creates a [StaleProjectCleanPlan].
  const StaleProjectCleanPlan({
    required this.daysThreshold,
    required this.dryRun,
    required this.eligibleItems,
    required this.skippedDirtyItems,
    required this.staleRepoCount,
  });

  /// Inactivity threshold in days.
  final int daysThreshold;

  /// Whether this plan represents a dry-run preview without modifying disk.
  final bool dryRun;

  /// Artifacts that will be (or were) moved to Safe Trash.
  final List<ProjectArtifact> eligibleItems;

  /// Artifacts skipped because their repository has uncommitted changes.
  final List<ProjectArtifact> skippedDirtyItems;

  /// Number of repositories matching the inactivity threshold.
  final int staleRepoCount;

  /// Total bytes in [eligibleItems].
  int get totalBytes =>
      eligibleItems.fold<int>(0, (sum, item) => sum + item.sizeBytes);

  /// Total bytes skipped due to dirty Git state.
  int get skippedDirtyBytes =>
      skippedDirtyItems.fold<int>(0, (sum, item) => sum + item.sizeBytes);
}

/// Failure recorded while cleaning a single developer artifact or cache.
class DeveloperCleanFailure {
  /// Creates a [DeveloperCleanFailure].
  const DeveloperCleanFailure({
    required this.label,
    required this.path,
    required this.reason,
  });

  /// Human-readable item label.
  final String label;

  /// Target path or Docker resource identifier.
  final String path;

  /// Error explanation.
  final String reason;
}

/// Summary of a completed developer cache / build cleanup operation.
class DeveloperCleanResult {
  /// Creates a [DeveloperCleanResult].
  const DeveloperCleanResult({
    required this.cleanedCount,
    required this.freedBytes,
    required this.trashedEntries,
    required this.failures,
    this.executedDockerCommands = const <String>[],
    this.retentionDaysUsed,
    this.hibernatedProjects = const <HibernatedProjectRecord>[],
  });

  /// Number of artifacts/caches cleaned.
  final int cleanedCount;

  /// Total bytes freed or moved to Safe Trash.
  final int freedBytes;

  /// Safe Trash entries created (for local filesystem artifacts).
  final List<TrashIndexEntry> trashedEntries;

  /// Non-fatal failures encountered during cleanup.
  final List<DeveloperCleanFailure> failures;

  /// Docker commands executed, if any.
  final List<String> executedDockerCommands;

  /// Retention days applied to [trashedEntries].
  final int? retentionDaysUsed;

  /// Projects hibernated during this operation, with restoration commands.
  final List<HibernatedProjectRecord> hibernatedProjects;
}

/// A command that restores dependencies or build outputs after hibernation.
class RestorationCommand {
  /// Creates a [RestorationCommand].
  const RestorationCommand({
    required this.id,
    required this.displayCommand,
    required this.description,
    this.executable,
    this.args = const <String>[],
  });

  /// Reconstructs a [RestorationCommand] from JSON.
  factory RestorationCommand.fromJson(Map<String, Object?> json) {
    final rawArgs = json['args'] as List<Object?>? ?? const <Object?>[];
    return RestorationCommand(
      id: json['id'] as String? ?? '',
      displayCommand: json['displayCommand'] as String? ?? '',
      description: json['description'] as String? ?? '',
      executable: json['executable'] as String?,
      args: rawArgs.whereType<String>().toList(growable: false),
    );
  }

  /// Stable identifier for deduplicating commands within a project.
  final String id;

  /// Human-readable command string (e.g. `flutter pub get`).
  final String displayCommand;

  /// Plain-language description of what this command restores.
  final String description;

  /// Executable name when directly runnable by Storium, or `null` for manual
  /// or multi-step shell instructions.
  final String? executable;

  /// Arguments passed to [executable].
  final List<String> args;

  /// Whether Storium can run this command directly with user approval.
  bool get isSupported => executable != null && executable!.trim().isNotEmpty;

  /// Serializes this command to JSON.
  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'displayCommand': displayCommand,
        'description': description,
        'executable': executable,
        'args': args,
      };
}

/// Persisted record of a hibernated project and its restoration commands.
class HibernatedProjectRecord {
  /// Creates a [HibernatedProjectRecord].
  const HibernatedProjectRecord({
    required this.repoPath,
    required this.repoName,
    required this.projectType,
    required this.hibernatedAt,
    required this.freedBytes,
    required this.removedDirNames,
    required this.restorationCommands,
  });

  /// Reconstructs a [HibernatedProjectRecord] from JSON.
  factory HibernatedProjectRecord.fromJson(Map<String, Object?> json) {
    final typeName = json['projectType'] as String? ?? ProjectType.other.name;
    final projectType = ProjectType.values.firstWhere(
      (e) => e.name == typeName,
      orElse: () => ProjectType.other,
    );
    final rawDirs =
        json['removedDirNames'] as List<Object?>? ?? const <Object?>[];
    final rawCommands =
        json['restorationCommands'] as List<Object?>? ?? const <Object?>[];
    final hibernatedMs = json['hibernatedAtMs'] as int? ?? 0;

    return HibernatedProjectRecord(
      repoPath: json['repoPath'] as String? ?? '',
      repoName: json['repoName'] as String? ?? '',
      projectType: projectType,
      hibernatedAt: DateTime.fromMillisecondsSinceEpoch(
        hibernatedMs,
        isUtc: true,
      ).toLocal(),
      freedBytes: json['freedBytes'] as int? ?? 0,
      removedDirNames: rawDirs.whereType<String>().toList(growable: false),
      restorationCommands: rawCommands
          .whereType<Map<String, Object?>>()
          .map(RestorationCommand.fromJson)
          .toList(growable: false),
    );
  }

  /// Absolute path to the project root.
  final String repoPath;

  /// Display name of the project.
  final String repoName;

  /// Detected project ecosystem.
  final ProjectType projectType;

  /// Timestamp when the project was hibernated.
  final DateTime hibernatedAt;

  /// Total bytes moved to Recovery during hibernation.
  final int freedBytes;

  /// Verified regenerable directory names moved to Recovery.
  final List<String> removedDirNames;

  /// Commands to restore dependencies or build outputs.
  final List<RestorationCommand> restorationCommands;

  /// Serializes this record to JSON.
  Map<String, Object?> toJson() => <String, Object?>{
        'repoPath': repoPath,
        'repoName': repoName,
        'projectType': projectType.name,
        'hibernatedAtMs': hibernatedAt.toUtc().millisecondsSinceEpoch,
        'freedBytes': freedBytes,
        'removedDirNames': removedDirNames,
        'restorationCommands':
            restorationCommands.map((c) => c.toJson()).toList(growable: false),
      };
}

/// Project-level summary for Project Hibernation.
class HibernationProjectSummary {
  /// Creates a [HibernationProjectSummary].
  const HibernationProjectSummary({
    required this.repo,
    required this.artifacts,
    required this.lastActivity,
    required this.totalSizeBytes,
    required this.recoverableBytes,
    required this.hasUncommittedChanges,
    required this.gitStatusWarnings,
    required this.restorationCommands,
    this.hibernatedRecord,
  });

  /// Owning repository metadata.
  final GitRepoInfo repo;

  /// Verified regenerable artifacts inside this project.
  final List<ProjectArtifact> artifacts;

  /// Latest activity timestamp (commit or artifact modification).
  final DateTime? lastActivity;

  /// Total size of the project on disk in bytes.
  final int totalSizeBytes;

  /// Total size of verified regenerable items in bytes.
  final int recoverableBytes;

  /// Whether the project has uncommitted or untracked changes.
  final bool hasUncommittedChanges;

  /// Basic Git status awareness warnings (uncommitted, unpushed, behind).
  final List<String> gitStatusWarnings;

  /// Restoration commands for this project's regenerable items.
  final List<RestorationCommand> restorationCommands;

  /// Latest hibernation record for this project, if previously hibernated.
  final HibernatedProjectRecord? hibernatedRecord;

  /// Whether this project has been inactive for at least [days].
  bool isInactive({required int days, DateTime? now}) {
    final activity = lastActivity;
    if (activity == null) {
      return false;
    }
    final cutoff = (now ?? DateTime.now()).subtract(Duration(days: days));
    return activity.isBefore(cutoff);
  }
}

/// Result of running a supported restoration command in a hibernated project.
class RestorationRunResult {
  /// Creates a [RestorationRunResult].
  const RestorationRunResult({
    required this.projectPath,
    required this.command,
    required this.exitCode,
    required this.stdout,
    required this.stderr,
    this.missingTool = false,
  });

  /// Project root directory where the command ran.
  final String projectPath;

  /// Command that was executed.
  final RestorationCommand command;

  /// Process exit code (`-1` when the tool was missing or timed out).
  final int exitCode;

  /// Captured standard output.
  final String stdout;

  /// Captured standard error.
  final String stderr;

  /// Whether the required CLI executable could not be found on `PATH`.
  final bool missingTool;

  /// Whether the command completed successfully.
  bool get succeeded => exitCode == 0 && !missingTool;
}
