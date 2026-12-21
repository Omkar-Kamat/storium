import 'package:storage_keeper/features/developer/domain/dependency_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';

/// Progress callback for multi-project dependency inspection.
typedef DependencyScanProgressCallback = void Function(
  int completed,
  int total,
  String currentRepoName,
);

/// Pure-Dart service contract for inspecting and safely updating project
/// dependencies across supported developer ecosystems.
abstract interface class DependencyManagerService {
  /// Inspects dependency files, outdated packages, security advisories, and
  /// licenses for a single [repo] using its ecosystem's official CLI tooling.
  Future<ProjectDependencyReport> inspectProject(GitRepoInfo repo);

  /// Inspects all provided [repos] sequentially or in small batches and returns
  /// their dependency reports.
  Future<List<ProjectDependencyReport>> inspectAllProjects(
    List<GitRepoInfo> repos, {
    DependencyScanProgressCallback? onProgress,
  });

  /// Aggregates packages across [reports] to show shared usage, version
  /// mismatches, and shared local cache space.
  Future<List<CrossProjectPackageUsage>> buildCrossProjectSummary(
    List<ProjectDependencyReport> reports,
  );

  /// Safely updates [dependency] on a brand-new Git branch.
  ///
  /// Refuses if the working tree is dirty or HEAD is detached, never commits to
  /// `main` (or any existing branch), runs the project's test suite, and
  /// returns the resulting `git diff` and test output.
  Future<DependencyUpdateResult> updateDependencyOnNewBranch({
    required GitRepoInfo repo,
    required ProjectDependency dependency,
    String? targetVersion,
  });

  /// Reverts a previous [DependencyUpdateResult] by discarding uncommitted
  /// changes on the update branch, checking out `previousBranch`, and deleting
  /// the temporary update branch.
  Future<DependencyUpdateResult> revertDependencyUpdate({
    required GitRepoInfo repo,
    required DependencyUpdateResult previousResult,
  });
}
