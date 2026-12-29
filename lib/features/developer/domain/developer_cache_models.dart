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
    this.operationIds = const <String>[],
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

  /// Shared operation pipeline batch IDs created during this operation.
  final List<String> operationIds;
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

/// Lifecycle state of a project with respect to Project Hibernation (`DEV-07`).
enum ProjectHibernationState {
  /// Project is active and has no pending hibernated items.
  active('Active'),

  /// Project has been hibernated and its regenerable items moved to Recovery.
  hibernated('Hibernated'),

  /// Some, but not all, regenerable items or restore steps have been restored.
  partiallyRestored('Partially restored');

  const ProjectHibernationState(this.label);

  /// Human-readable status label.
  final String label;
}

/// Execution status of a single restoration step inside a manifest.
enum RestorationStepStatus {
  /// Step has not been run yet.
  pending('Pending'),

  /// Step completed with exit code 0.
  succeeded('Succeeded'),

  /// Step failed or required tool was missing.
  failed('Failed'),

  /// Step requires manual user action and cannot be run automatically.
  manual('Manual');

  const RestorationStepStatus(this.label);

  /// Human-readable status label.
  final String label;
}

/// Metadata for a single regenerable folder recorded in a restoration manifest.
class HibernatedArtifactRecord {
  /// Creates a [HibernatedArtifactRecord].
  const HibernatedArtifactRecord({
    required this.dirName,
    required this.path,
    required this.kind,
    required this.sizeBytes,
    this.trashEntryId,
  });

  /// Reconstructs a [HibernatedArtifactRecord] from JSON.
  factory HibernatedArtifactRecord.fromJson(Map<String, Object?> json) {
    final kindName =
        json['kind'] as String? ?? DeveloperArtifactKind.projectCache.name;
    final kind = DeveloperArtifactKind.values.firstWhere(
      (k) => k.name == kindName,
      orElse: () => DeveloperArtifactKind.projectCache,
    );
    return HibernatedArtifactRecord(
      dirName: json['dirName'] as String? ?? '',
      path: json['path'] as String? ?? '',
      kind: kind,
      sizeBytes: json['sizeBytes'] as int? ?? 0,
      trashEntryId: json['trashEntryId'] as int?,
    );
  }

  /// Relative directory name (e.g. `node_modules`).
  final String dirName;

  /// Absolute original path of the directory.
  final String path;

  /// Artifact classification.
  final DeveloperArtifactKind kind;

  /// Size in bytes at the time of hibernation.
  final int sizeBytes;

  /// Associated Recovery (`trash_index`) entry ID, if available.
  final int? trashEntryId;

  /// Serializes this record to JSON.
  Map<String, Object?> toJson() => <String, Object?>{
        'dirName': dirName,
        'path': path,
        'kind': kind.name,
        'sizeBytes': sizeBytes,
        'trashEntryId': trashEntryId,
      };
}

/// Tracked state of a [RestorationCommand] inside a [HibernatedProjectRecord].
class RestorationStepState {
  /// Creates a [RestorationStepState].
  const RestorationStepState({
    required this.command,
    required this.status,
    this.lastRunAt,
    this.lastError,
  });

  /// Reconstructs a [RestorationStepState] from JSON.
  factory RestorationStepState.fromJson(Map<String, Object?> json) {
    final cmdJson =
        json['command'] as Map<String, Object?>? ?? const <String, Object?>{};
    final command = RestorationCommand.fromJson(cmdJson);
    final statusName = json['status'] as String?;
    final status = RestorationStepStatus.values.firstWhere(
      (s) => s.name == statusName,
      orElse: () => command.isSupported
          ? RestorationStepStatus.pending
          : RestorationStepStatus.manual,
    );
    final lastRunMs = json['lastRunAtMs'] as int?;
    return RestorationStepState(
      command: command,
      status: status,
      lastRunAt: lastRunMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(lastRunMs, isUtc: true)
              .toLocal(),
      lastError: json['lastError'] as String?,
    );
  }

  /// Ecosystem-specific restoration command.
  final RestorationCommand command;

  /// Current execution status.
  final RestorationStepStatus status;

  /// Timestamp of the last execution attempt, if any.
  final DateTime? lastRunAt;

  /// Concise error message from the last failed attempt, if any.
  final String? lastError;

  /// Returns a copy with updated fields.
  RestorationStepState copyWith({
    RestorationStepStatus? status,
    DateTime? lastRunAt,
    String? lastError,
  }) {
    return RestorationStepState(
      command: command,
      status: status ?? this.status,
      lastRunAt: lastRunAt ?? this.lastRunAt,
      lastError: lastError,
    );
  }

  /// Serializes this step state to JSON.
  Map<String, Object?> toJson() => <String, Object?>{
        'command': command.toJson(),
        'status': status.name,
        'lastRunAtMs': lastRunAt?.toUtc().millisecondsSinceEpoch,
        'lastError': lastError,
      };
}

/// Persisted restoration manifest of a hibernated project (`DEV-06`, `DEV-07`).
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
    this.state = ProjectHibernationState.hibernated,
    this.operationId,
    this.removedItems = const <HibernatedArtifactRecord>[],
    this.restorationSteps = const <RestorationStepState>[],
    this.lastWakeAttemptAt,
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
    final rawItems =
        json['removedItems'] as List<Object?>? ?? const <Object?>[];
    final rawSteps =
        json['restorationSteps'] as List<Object?>? ?? const <Object?>[];
    final hibernatedMs = json['hibernatedAtMs'] as int? ?? 0;
    final lastWakeMs = json['lastWakeAttemptAtMs'] as int?;
    final stateName = json['state'] as String?;
    final state = ProjectHibernationState.values.firstWhere(
      (s) => s.name == stateName,
      orElse: () => ProjectHibernationState.hibernated,
    );
    final commands = rawCommands
        .whereType<Map<String, Object?>>()
        .map(RestorationCommand.fromJson)
        .toList(growable: false);
    final parsedSteps = rawSteps
        .whereType<Map<String, Object?>>()
        .map(RestorationStepState.fromJson)
        .toList(growable: false);
    final steps = parsedSteps.isNotEmpty
        ? parsedSteps
        : commands
            .map(
              (c) => RestorationStepState(
                command: c,
                status: c.isSupported
                    ? RestorationStepStatus.pending
                    : RestorationStepStatus.manual,
              ),
            )
            .toList(growable: false);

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
      restorationCommands: commands,
      state: state,
      operationId: json['operationId'] as String?,
      removedItems: rawItems
          .whereType<Map<String, Object?>>()
          .map(HibernatedArtifactRecord.fromJson)
          .toList(growable: false),
      restorationSteps: steps,
      lastWakeAttemptAt: lastWakeMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(lastWakeMs, isUtc: true)
              .toLocal(),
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

  /// Current hibernation lifecycle state.
  final ProjectHibernationState state;

  /// Shared operation pipeline batch ID, when executed via `OperationPipeline`.
  final String? operationId;

  /// Detailed metadata for each removed regenerable directory.
  final List<HibernatedArtifactRecord> removedItems;

  /// Tracked execution state for each restoration command.
  final List<RestorationStepState> restorationSteps;

  /// Timestamp of the most recent Wake Project attempt, if any.
  final DateTime? lastWakeAttemptAt;

  /// Effective restoration steps (synthesized from [restorationCommands] if
  /// [restorationSteps] is empty).
  List<RestorationStepState> get effectiveSteps {
    if (restorationSteps.isNotEmpty) {
      return restorationSteps;
    }
    return restorationCommands
        .map(
          (c) => RestorationStepState(
            command: c,
            status: c.isSupported
                ? RestorationStepStatus.pending
                : RestorationStepStatus.manual,
          ),
        )
        .toList(growable: false);
  }

  /// Returns a copy with updated manifest fields.
  HibernatedProjectRecord copyWith({
    ProjectHibernationState? state,
    String? operationId,
    List<HibernatedArtifactRecord>? removedItems,
    List<RestorationStepState>? restorationSteps,
    DateTime? lastWakeAttemptAt,
  }) {
    return HibernatedProjectRecord(
      repoPath: repoPath,
      repoName: repoName,
      projectType: projectType,
      hibernatedAt: hibernatedAt,
      freedBytes: freedBytes,
      removedDirNames: removedDirNames,
      restorationCommands: restorationCommands,
      state: state ?? this.state,
      operationId: operationId ?? this.operationId,
      removedItems: removedItems ?? this.removedItems,
      restorationSteps: restorationSteps ?? this.restorationSteps,
      lastWakeAttemptAt: lastWakeAttemptAt ?? this.lastWakeAttemptAt,
    );
  }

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
        'state': state.name,
        'operationId': operationId,
        'removedItems':
            removedItems.map((i) => i.toJson()).toList(growable: false),
        'restorationSteps':
            effectiveSteps.map((s) => s.toJson()).toList(growable: false),
        'lastWakeAttemptAtMs':
            lastWakeAttemptAt?.toUtc().millisecondsSinceEpoch,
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
    this.state = ProjectHibernationState.active,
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

  /// Current hibernation lifecycle state (`active`, `hibernated`, or
  /// `partiallyRestored`).
  final ProjectHibernationState state;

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

/// Reviewable plan for hibernating one or more projects (`DEV-05`).
class HibernationPlan {
  /// Creates a [HibernationPlan].
  const HibernationPlan({
    required this.projects,
    required this.includedArtifacts,
    required this.blockedProjects,
    required this.protectedCategories,
    required this.totalRecoverableBytes,
    required this.retentionDays,
    this.operationId,
    this.hasBlockingIssues = false,
    this.warnings = const <String>[],
  });

  /// Projects included in this hibernation plan.
  final List<HibernationProjectSummary> projects;

  /// Verified regenerable directories scheduled to move to Recovery.
  final List<ProjectArtifact> includedArtifacts;

  /// Projects excluded because of uncommitted changes or safety checks.
  final List<HibernationProjectSummary> blockedProjects;

  /// Plain-language list of protected categories never touched by hibernation.
  final List<String> protectedCategories;

  /// Total bytes scheduled to move to Recovery.
  final int totalRecoverableBytes;

  /// Safe Trash retention period in days.
  final int retentionDays;

  /// Prepared `OperationPipeline` batch ID, when pipeline is active.
  final String? operationId;

  /// Whether the underlying operation checks reported blocking errors.
  final bool hasBlockingIssues;

  /// Non-blocking warnings surfaced during plan preparation.
  final List<String> warnings;

  /// Plain-language reminder shown before approval.
  static const String safetyNotice =
      'Waking may need network access, installed tools, and available packages. '
      'Project Hibernation is not a backup.';
}

/// Reviewable plan for waking a hibernated or partially restored project
/// (`DEV-08`, `DEV-09`).
class WakeProjectPlan {
  /// Creates a [WakeProjectPlan].
  const WakeProjectPlan({
    required this.manifest,
    required this.steps,
    required this.supportedCommands,
    required this.manualSteps,
    required this.canUndoFromRecovery,
    this.warnings = const <String>[],
  });

  /// Persistent restoration manifest for the target project.
  final HibernatedProjectRecord manifest;

  /// All tracked restoration steps in execution order.
  final List<RestorationStepState> steps;

  /// Directly runnable ecosystem-specific commands.
  final List<RestorationCommand> supportedCommands;

  /// Manual steps that require user action outside Storium.
  final List<RestorationCommand> manualSteps;

  /// Whether the hibernation operation batch can be undone from Recovery.
  final bool canUndoFromRecovery;

  /// Environmental warnings (e.g. missing project folder or network notice).
  final List<String> warnings;

  /// Plain-language notice displayed before explicit user approval.
  static const String wakeNotice =
      'Waking may need network access, installed tools, and available packages. '
      'Project Hibernation is not a backup.';
}

/// Result of executing a reviewed Wake Project plan (`DEV-08`, `DEV-09`).
class WakeProjectResult {
  /// Creates a [WakeProjectResult].
  const WakeProjectResult({
    required this.manifest,
    required this.commandResults,
    required this.updatedState,
  });

  /// Updated persistent restoration manifest after running approved commands.
  final HibernatedProjectRecord manifest;

  /// Ordered results for each executed restoration command.
  final List<RestorationRunResult> commandResults;

  /// Resulting lifecycle state (`hibernated`, `partiallyRestored`, or `active`).
  final ProjectHibernationState updatedState;

  /// Number of commands that succeeded.
  int get succeededCount =>
      commandResults.where((r) => r.succeeded).length;

  /// Number of commands that failed or had missing tools.
  int get failedCount =>
      commandResults.where((r) => !r.succeeded).length;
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
