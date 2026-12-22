import 'package:storage_keeper/core/services/safe_trash_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_cache_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';

/// Service for scanning and safely cleaning regenerable developer artifacts,
/// global toolchain/package caches, and optional Docker resources.
abstract interface class DeveloperCacheService {
  /// Scans [repos] for regenerable dependency, build, and tool cache folders.
  ///
  /// Strictly excludes source files and `.git` directories, and flags
  /// repositories with uncommitted or untracked changes.
  Future<List<ProjectArtifact>> scanProjectArtifacts(List<GitRepoInfo> repos);

  /// Scans known local package manager caches, toolchain caches, and old SDK
  /// versions on this machine.
  Future<List<GlobalCacheItem>> scanGlobalCaches();

  /// Inspects local Docker containers, images, and volumes using read-only
  /// `docker` commands.
  Future<DockerSummary> inspectDocker();

  /// Builds a plan for cleaning regenerable artifacts in repositories not
  /// touched in [notTouchedInDays] days.
  ///
  /// Repositories with dirty Git state are placed in
  /// [StaleProjectCleanPlan.skippedDirtyItems] unless
  /// [includeDirtyWithConfirmation] is `true`.
  StaleProjectCleanPlan planStaleProjectCleanup({
    required List<GitRepoInfo> repos,
    required List<ProjectArtifact> artifacts,
    required int notTouchedInDays,
    bool includeDirtyWithConfirmation = false,
    bool dryRun = true,
    DateTime? now,
  });

  /// Moves [items] to Safe Trash using the shorter developer artifact retention.
  ///
  /// Refuses any item from a dirty repository unless [confirmedDirtyRepos] is
  /// `true`, and always refuses `.git` or non-regenerable paths.
  Future<DeveloperCleanResult> cleanProjectArtifacts(
    List<ProjectArtifact> items, {
    bool confirmedDirtyRepos = false,
  });

  /// Moves local [items] (non-Docker) to Safe Trash using the shorter developer
  /// artifact retention.
  Future<DeveloperCleanResult> cleanGlobalCaches(List<GlobalCacheItem> items);

  /// Executes Docker's own removal commands for confirmed [dockerItems].
  Future<DeveloperCleanResult> executeDockerCleanup(
    List<GlobalCacheItem> dockerItems,
  );

  /// Returns the configured Safe Trash retention in days for developer
  /// artifacts (defaults to 7).
  Future<int> getDevArtifactRetentionDays();

  /// Updates the Safe Trash retention in days for developer artifacts.
  Future<void> setDevArtifactRetentionDays(int days);

  /// Undoes the most recent Safe Trash action.
  Future<TrashUndoResult> undoLastTrash();

  /// Groups discovered [repos] and [artifacts] into project-level hibernation
  /// summaries with type, size, last activity, recoverable bytes, Git warnings,
  /// and restoration commands.
  List<HibernationProjectSummary> buildProjectSummaries({
    required List<GitRepoInfo> repos,
    required List<ProjectArtifact> artifacts,
    List<HibernatedProjectRecord> hibernatedRecords =
        const <HibernatedProjectRecord>[],
  });

  /// Hibernates [projects] by moving only verified regenerable items to Safe
  /// Trash (Recovery), preserving source code, Git history, configuration,
  /// manifests, lock files, and user-created files.
  ///
  /// Blocks any project with uncommitted changes unless
  /// [confirmedUncommitted] is `true`.
  Future<DeveloperCleanResult> hibernateProjects(
    List<HibernationProjectSummary> projects, {
    bool confirmedUncommitted = false,
  });

  /// Loads previously recorded hibernated projects and their restoration
  /// commands.
  Future<List<HibernatedProjectRecord>> loadHibernatedProjects();

  /// Dismisses a persisted hibernated project record for [repoPath].
  Future<void> dismissHibernatedProject(String repoPath);

  /// Executes a supported [command] inside [projectPath] with explicit user
  /// approval.
  Future<RestorationRunResult> runRestorationCommand(
    String projectPath,
    RestorationCommand command,
  );
}
