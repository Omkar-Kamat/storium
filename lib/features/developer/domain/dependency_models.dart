import 'package:storage_keeper/features/developer/domain/developer_models.dart';

/// Classification of an available package version update.
enum UpdateSeverity {
  /// Package is already at the latest available version.
  none('Up to date'),

  /// Only the patch version component increases (`x.y.Z`).
  patch('Patch'),

  /// The minor version component increases (`x.Y.z`).
  minor('Minor'),

  /// The major version component increases (`X.y.z`).
  major('Major'),

  /// Version numbers could not be compared reliably.
  unknown('Unknown');

  const UpdateSeverity(this.label);

  /// Human-readable label for UI badges.
  final String label;
}

/// Severity level of a security advisory reported by an ecosystem audit tool.
enum AdvisorySeverity {
  /// Critical severity vulnerability.
  critical('Critical', 5),

  /// High severity vulnerability.
  high('High', 4),

  /// Moderate / medium severity vulnerability.
  moderate('Moderate', 3),

  /// Low severity vulnerability.
  low('Low', 2),

  /// Informational / unrated advisory.
  info('Info', 1),

  /// Severity could not be determined.
  unknown('Unknown', 0);

  const AdvisorySeverity(this.label, this.rank);

  /// Human-readable label.
  final String label;

  /// Numeric rank for sorting (higher is more severe).
  final int rank;
}

/// Execution outcome for an ecosystem CLI inspection step.
enum ToolExecutionStatus {
  /// Tool ran and output was parsed successfully.
  ok,

  /// Required CLI tool is not installed or not on `PATH`.
  missingTool,

  /// Tool ran but returned an error or unparseable output.
  error,

  /// No manifest/lockfile or no official CLI inspection available.
  unsupported,
}

/// Detected dependency manifest and lockfile for a repository.
class DependencyFileInfo {
  /// Creates a [DependencyFileInfo].
  const DependencyFileInfo({
    required this.ecosystem,
    required this.packageManagerLabel,
    this.manifestFile,
    this.lockFile,
    this.isFlutterProject = false,
  });

  /// Primary ecosystem detected for the project.
  final ProjectType ecosystem;

  /// Human-readable package manager label (e.g., `flutter pub`, `npm`, `cargo`).
  final String packageManagerLabel;

  /// Relative filename of the dependency manifest (e.g., `pubspec.yaml`).
  final String? manifestFile;

  /// Relative filename of the lockfile (e.g., `pubspec.lock`).
  final String? lockFile;

  /// Whether this Dart/Flutter project depends on Flutter SDK.
  final bool isFlutterProject;

  /// Whether at least a manifest or lockfile was detected.
  bool get hasManifestOrLockfile => manifestFile != null || lockFile != null;
}

/// A known security advisory affecting a dependency.
class SecurityAdvisory {
  /// Creates a [SecurityAdvisory].
  const SecurityAdvisory({
    required this.id,
    required this.packageName,
    required this.title,
    required this.severity,
    this.url,
    this.vulnerableRange,
    this.patchedVersion,
  });

  /// Advisory identifier (e.g., `GHSA-...`, `CVE-...`, `RUSTSEC-...`).
  final String id;

  /// Affected package name.
  final String packageName;

  /// Short human-readable summary of the advisory.
  final String title;

  /// Advisory severity level.
  final AdvisorySeverity severity;

  /// Optional reference URL.
  final String? url;

  /// Optional vulnerable version range string.
  final String? vulnerableRange;

  /// Optional patched version string.
  final String? patchedVersion;
}

/// A single dependency entry within a project.
class ProjectDependency {
  /// Creates a [ProjectDependency].
  const ProjectDependency({
    required this.name,
    this.currentVersion,
    this.wantedVersion,
    this.latestVersion,
    this.updateSeverity = UpdateSeverity.none,
    this.isDirect = true,
    this.license,
    this.advisories = const <SecurityAdvisory>[],
  });

  /// Package name.
  final String name;

  /// Currently installed or locked version.
  final String? currentVersion;

  /// Highest version allowed by the project's version constraint.
  final String? wantedVersion;

  /// Latest published version available in the registry.
  final String? latestVersion;

  /// Patch / minor / major classification of `currentVersion` -> `latestVersion`.
  final UpdateSeverity updateSeverity;

  /// Whether this is a direct dependency in the manifest (vs transitive).
  final bool isDirect;

  /// SPDX or declared license string, if known.
  final String? license;

  /// Known security advisories affecting this package.
  final List<SecurityAdvisory> advisories;

  /// Whether a newer version than [currentVersion] is available.
  bool get isOutdated =>
      updateSeverity == UpdateSeverity.patch ||
      updateSeverity == UpdateSeverity.minor ||
      updateSeverity == UpdateSeverity.major;

  /// Highest advisory severity affecting this package, or `null` if none.
  AdvisorySeverity? get highestAdvisorySeverity {
    if (advisories.isEmpty) {
      return null;
    }
    var highest = advisories.first.severity;
    for (final advisory in advisories.skip(1)) {
      if (advisory.severity.rank > highest.rank) {
        highest = advisory.severity;
      }
    }
    return highest;
  }

  /// Returns a copy of this dependency with updated fields.
  ProjectDependency copyWith({
    String? currentVersion,
    String? wantedVersion,
    String? latestVersion,
    UpdateSeverity? updateSeverity,
    bool? isDirect,
    String? license,
    List<SecurityAdvisory>? advisories,
  }) {
    return ProjectDependency(
      name: name,
      currentVersion: currentVersion ?? this.currentVersion,
      wantedVersion: wantedVersion ?? this.wantedVersion,
      latestVersion: latestVersion ?? this.latestVersion,
      updateSeverity: updateSeverity ?? this.updateSeverity,
      isDirect: isDirect ?? this.isDirect,
      license: license ?? this.license,
      advisories: advisories ?? this.advisories,
    );
  }
}

/// Complete dependency, advisory, and license report for a single repository.
class ProjectDependencyReport {
  /// Creates a [ProjectDependencyReport].
  const ProjectDependencyReport({
    required this.repo,
    required this.files,
    required this.dependencies,
    required this.advisories,
    required this.outdatedToolStatus,
    required this.auditToolStatus,
    required this.licenseToolStatus,
    required this.scannedAt,
    this.errorMessage,
  });

  /// Inspected repository.
  final GitRepoInfo repo;

  /// Detected manifest and lockfile metadata.
  final DependencyFileInfo files;

  /// Discovered dependencies with current/wanted/latest versions and licenses.
  final List<ProjectDependency> dependencies;

  /// All security advisories discovered in this project.
  final List<SecurityAdvisory> advisories;

  /// Outcome of running the ecosystem's outdated-package tool.
  final ToolExecutionStatus outdatedToolStatus;

  /// Outcome of running the ecosystem's security audit tool.
  final ToolExecutionStatus auditToolStatus;

  /// Outcome of running license inspection.
  final ToolExecutionStatus licenseToolStatus;

  /// Timestamp when this report was generated.
  final DateTime scannedAt;

  /// Optional diagnostic or tool error message.
  final String? errorMessage;

  /// Count of outdated dependencies.
  int get outdatedCount =>
      dependencies.where((dep) => dep.isOutdated).length;

  /// Count of dependencies with at least one security advisory.
  int get vulnerableCount =>
      dependencies.where((dep) => dep.advisories.isNotEmpty).length;
}

/// Cross-project aggregation of a package shared across repositories.
class CrossProjectPackageUsage {
  /// Creates a [CrossProjectPackageUsage].
  const CrossProjectPackageUsage({
    required this.packageName,
    required this.ecosystem,
    required this.versionsByProject,
    required this.sharedCacheBytes,
  });

  /// Package name.
  final String packageName;

  /// Ecosystem of the package.
  final ProjectType ecosystem;

  /// Map of project display name (or path) -> installed version string.
  final Map<String, String> versionsByProject;

  /// Estimated bytes occupied by this package in local shared package caches.
  final int sharedCacheBytes;

  /// Number of projects using this package.
  int get projectCount => versionsByProject.length;

  /// Distinct non-empty version strings used across projects.
  Set<String> get distinctVersions => versionsByProject.values
      .where((v) => v.trim().isNotEmpty && v != 'unknown')
      .toSet();

  /// Whether multiple distinct versions are used across projects.
  bool get hasVersionMismatch => distinctVersions.length > 1;
}

/// Result of attempting to update a single dependency on a new Git branch.
class DependencyUpdateResult {
  /// Creates a [DependencyUpdateResult].
  const DependencyUpdateResult({
    required this.repoPath,
    required this.packageName,
    required this.succeeded,
    this.targetVersion,
    this.branchName,
    this.previousBranch,
    this.refusalReason,
    this.updateCommand,
    this.testCommand,
    this.testsPassed,
    this.testOutput = '',
    this.gitDiff = '',
    this.errorMessage,
    this.reverted = false,
  });

  /// Repository root path.
  final String repoPath;

  /// Updated package name.
  final String packageName;

  /// Target version requested (if specified).
  final String? targetVersion;

  /// Whether the branch creation and dependency update command succeeded.
  final bool succeeded;

  /// New branch created for this update (never `main` or the original branch).
  final String? branchName;

  /// Original branch checked out before creating [branchName].
  final String? previousBranch;

  /// Non-null when a pre-flight safety check refused the update.
  final String? refusalReason;

  /// Package manager update command that was executed.
  final String? updateCommand;

  /// Project test command that was executed.
  final String? testCommand;

  /// Whether the project's test suite passed (`null` if tests were not run).
  final bool? testsPassed;

  /// Combined stdout/stderr from the project's test run.
  final String testOutput;

  /// `git diff` output showing manifest and lockfile changes on the new branch.
  final String gitDiff;

  /// Error message if the update or revert failed.
  final String? errorMessage;

  /// Whether this update has been reverted back to [previousBranch].
  final bool reverted;

  /// Returns a copy marked as reverted.
  DependencyUpdateResult copyWith({bool? reverted, String? errorMessage}) {
    return DependencyUpdateResult(
      repoPath: repoPath,
      packageName: packageName,
      targetVersion: targetVersion,
      succeeded: succeeded,
      branchName: branchName,
      previousBranch: previousBranch,
      refusalReason: refusalReason,
      updateCommand: updateCommand,
      testCommand: testCommand,
      testsPassed: testsPassed,
      testOutput: testOutput,
      gitDiff: gitDiff,
      errorMessage: errorMessage ?? this.errorMessage,
      reverted: reverted ?? this.reverted,
    );
  }
}
