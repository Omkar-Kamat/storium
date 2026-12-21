import 'package:flutter/foundation.dart';
import 'package:storage_keeper/features/developer/domain/dependency_manager_service.dart';
import 'package:storage_keeper/features/developer/domain/dependency_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';

/// Sub-view inside the Dependency Manager tab.
enum DependencySubView {
  /// Per-project dependency, advisory, and license breakdown.
  byProject,

  /// Cross-project shared package usage and cache footprint.
  crossProject,
}

/// Controller for inspecting and safely updating dependencies across projects.
class DependencyManagerController extends ChangeNotifier {
  /// Creates a [DependencyManagerController].
  DependencyManagerController({required DependencyManagerService service})
      : this._(service: service);

  DependencyManagerController._({required this._service});

  final DependencyManagerService _service;

  bool _isScanning = false;
  int _scanCompleted = 0;
  int _scanTotal = 0;
  String _currentScanningRepo = '';
  bool _isUpdating = false;
  String? _errorMessage;

  List<ProjectDependencyReport> _reports = const <ProjectDependencyReport>[];
  List<CrossProjectPackageUsage> _crossProjectUsages =
      const <CrossProjectPackageUsage>[];
  DependencyUpdateResult? _lastUpdateResult;

  DependencySubView _activeSubView = DependencySubView.byProject;
  String _searchQuery = '';
  bool _onlyOutdated = false;
  bool _onlyWithAdvisories = false;
  UpdateSeverity? _severityFilter;

  /// Whether a multi-project dependency scan is currently running.
  bool get isScanning => _isScanning;

  /// Completed repository count during the active scan.
  int get scanCompleted => _scanCompleted;

  /// Total repository count during the active scan.
  int get scanTotal => _scanTotal;

  /// Name of the repository currently being inspected.
  String get currentScanningRepo => _currentScanningRepo;

  /// Whether a dependency update or revert is currently running.
  bool get isUpdating => _isUpdating;

  /// Top-level error message, if any.
  String? get errorMessage => _errorMessage;

  /// All inspected project dependency reports.
  List<ProjectDependencyReport> get reports => _reports;

  /// Cross-project shared package usages.
  List<CrossProjectPackageUsage> get crossProjectUsages => _crossProjectUsages;

  /// Most recent dependency update or revert result.
  DependencyUpdateResult? get lastUpdateResult => _lastUpdateResult;

  /// Active sub-view (`byProject` or `crossProject`).
  DependencySubView get activeSubView => _activeSubView;

  /// Current search filter text.
  String get searchQuery => _searchQuery;

  /// Whether to show only outdated dependencies.
  bool get onlyOutdated => _onlyOutdated;

  /// Whether to show only dependencies with security advisories.
  bool get onlyWithAdvisories => _onlyWithAdvisories;

  /// Optional update severity filter (`patch`, `minor`, `major`).
  UpdateSeverity? get severityFilter => _severityFilter;

  /// Total number of outdated dependencies across all scanned projects.
  int get totalOutdatedCount =>
      _reports.fold<int>(0, (sum, report) => sum + report.outdatedCount);

  /// Total number of security advisories across all scanned projects.
  int get totalAdvisoryCount =>
      _reports.fold<int>(0, (sum, report) => sum + report.advisories.length);

  /// Total shared cache bytes across cross-project packages.
  int get totalSharedCacheBytes => _crossProjectUsages.fold<int>(
        0,
        (sum, usage) => sum + usage.sharedCacheBytes,
      );

  /// Filtered dependencies for a given [report].
  List<ProjectDependency> filteredDependencies(ProjectDependencyReport report) {
    final query = _searchQuery.trim().toLowerCase();
    return report.dependencies.where((dep) {
      if (_onlyOutdated && !dep.isOutdated) {
        return false;
      }
      if (_onlyWithAdvisories && dep.advisories.isEmpty) {
        return false;
      }
      if (_severityFilter != null && dep.updateSeverity != _severityFilter) {
        return false;
      }
      if (query.isNotEmpty) {
        final nameMatch = dep.name.toLowerCase().contains(query);
        final repoMatch = report.repo.name.toLowerCase().contains(query);
        final licenseMatch =
            (dep.license ?? '').toLowerCase().contains(query);
        if (!nameMatch && !repoMatch && !licenseMatch) {
          return false;
        }
      }
      return true;
    }).toList(growable: false);
  }

  /// Filtered cross-project usages matching [searchQuery].
  List<CrossProjectPackageUsage> get filteredCrossProjectUsages {
    final query = _searchQuery.trim().toLowerCase();
    if (query.isEmpty) {
      return _crossProjectUsages;
    }
    return _crossProjectUsages.where((usage) {
      if (usage.packageName.toLowerCase().contains(query)) {
        return true;
      }
      return usage.versionsByProject.keys
          .any((project) => project.toLowerCase().contains(query));
    }).toList(growable: false);
  }

  /// Scans all [repos] for manifests, lockfiles, outdated packages, advisories,
  /// and licenses, then builds the cross-project summary.
  Future<void> scanProjects(List<GitRepoInfo> repos) async {
    if (_isScanning) {
      return;
    }
    _isScanning = true;
    _errorMessage = null;
    _scanCompleted = 0;
    _scanTotal = repos.length;
    _currentScanningRepo = '';
    notifyListeners();

    try {
      final scanned = await _service.inspectAllProjects(
        repos,
        onProgress: (completed, total, currentRepo) {
          _scanCompleted = completed;
          _scanTotal = total;
          _currentScanningRepo = currentRepo;
          notifyListeners();
        },
      );
      _reports = scanned;
      _crossProjectUsages = await _service.buildCrossProjectSummary(scanned);
    } catch (error) {
      _errorMessage = error.toString();
    } finally {
      _isScanning = false;
      notifyListeners();
    }
  }

  /// Switches between `By Project` and `Cross-Project` views.
  void setSubView(DependencySubView view) {
    if (_activeSubView == view) {
      return;
    }
    _activeSubView = view;
    notifyListeners();
  }

  /// Updates the search query.
  void setSearchQuery(String query) {
    if (_searchQuery == query) {
      return;
    }
    _searchQuery = query;
    notifyListeners();
  }

  /// Toggles filtering to outdated packages only.
  void setOnlyOutdated(bool value) {
    if (_onlyOutdated == value) {
      return;
    }
    _onlyOutdated = value;
    notifyListeners();
  }

  /// Toggles filtering to packages with security advisories only.
  void setOnlyWithAdvisories(bool value) {
    if (_onlyWithAdvisories == value) {
      return;
    }
    _onlyWithAdvisories = value;
    notifyListeners();
  }

  /// Filters by a specific [UpdateSeverity] or `null` for all.
  void setSeverityFilter(UpdateSeverity? severity) {
    if (_severityFilter == severity) {
      return;
    }
    _severityFilter = severity;
    notifyListeners();
  }

  /// Attempts to update [dependency] inside [repo] on a new Git branch.
  Future<DependencyUpdateResult> updateDependency({
    required GitRepoInfo repo,
    required ProjectDependency dependency,
    String? targetVersion,
  }) async {
    _isUpdating = true;
    notifyListeners();
    try {
      final result = await _service.updateDependencyOnNewBranch(
        repo: repo,
        dependency: dependency,
        targetVersion: targetVersion,
      );
      _lastUpdateResult = result;
      return result;
    } finally {
      _isUpdating = false;
      notifyListeners();
    }
  }

  /// Reverts [result] back to its original branch and deletes the update branch.
  Future<DependencyUpdateResult> revertUpdate({
    required GitRepoInfo repo,
    required DependencyUpdateResult result,
  }) async {
    _isUpdating = true;
    notifyListeners();
    try {
      final reverted = await _service.revertDependencyUpdate(
        repo: repo,
        previousResult: result,
      );
      _lastUpdateResult = reverted;
      return reverted;
    } finally {
      _isUpdating = false;
      notifyListeners();
    }
  }

  /// Clears the most recent update result banner.
  void dismissUpdateResult() {
    _lastUpdateResult = null;
    notifyListeners();
  }
}
