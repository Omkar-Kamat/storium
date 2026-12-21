import 'package:flutter/foundation.dart';
import 'package:storage_keeper/features/developer/domain/developer_cache_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_cache_service.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';

/// State controller for the Developer Cache & Build Cleaner view.
class DeveloperCacheController extends ChangeNotifier {
  /// Creates a [DeveloperCacheController].
  DeveloperCacheController({
    required DeveloperCacheService service,
    DateTime Function()? clock,
  }) : this._(service: service, clock: clock);

  DeveloperCacheController._({
    required this._service,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final DeveloperCacheService _service;
  final DateTime Function() _clock;

  List<ProjectArtifact> _projectArtifacts = const <ProjectArtifact>[];
  List<GlobalCacheItem> _globalCaches = const <GlobalCacheItem>[];
  DockerSummary _dockerSummary = const DockerSummary.notInspected();
  bool _includeDocker = false;

  final Set<String> _selectedProjectIds = <String>{};
  final Set<String> _selectedGlobalIds = <String>{};
  final Set<String> _selectedDockerIds = <String>{};

  int _devRetentionDays = 7;
  int _staleDaysThreshold = 90;
  bool _isScanning = false;
  bool _isInspectingDocker = false;
  bool _isCleaning = false;
  String? _errorMessage;
  DeveloperCleanResult? _lastCleanResult;
  bool _initialized = false;

  /// Discovered per-project regenerable artifacts.
  List<ProjectArtifact> get projectArtifacts => _projectArtifacts;

  /// Discovered local global package manager / toolchain / SDK caches.
  List<GlobalCacheItem> get globalCaches => _globalCaches;

  /// Latest Docker inspection summary.
  DockerSummary get dockerSummary => _dockerSummary;

  /// Whether optional Docker inspection is enabled.
  bool get includeDocker => _includeDocker;

  /// Selected per-project artifact IDs.
  Set<String> get selectedProjectIds =>
      Set<String>.unmodifiable(_selectedProjectIds);

  /// Selected local global cache IDs.
  Set<String> get selectedGlobalIds =>
      Set<String>.unmodifiable(_selectedGlobalIds);

  /// Selected Docker resource IDs.
  Set<String> get selectedDockerIds =>
      Set<String>.unmodifiable(_selectedDockerIds);

  /// Shorter Safe Trash retention in days for developer artifacts.
  int get devRetentionDays => _devRetentionDays;

  /// Inactivity threshold in days for `'clean projects not touched in N days'`.
  int get staleDaysThreshold => _staleDaysThreshold;

  /// Whether a cache/artifact scan is in progress.
  bool get isScanning => _isScanning;

  /// Whether Docker inspection is in progress.
  bool get isInspectingDocker => _isInspectingDocker;

  /// Whether a cleanup operation is running.
  bool get isCleaning => _isCleaning;

  /// Latest non-fatal error message, if any.
  String? get errorMessage => _errorMessage;

  /// Result of the most recent cleanup action.
  DeveloperCleanResult? get lastCleanResult => _lastCleanResult;

  /// Total bytes of all discovered project artifacts.
  int get totalProjectBytes =>
      _projectArtifacts.fold<int>(0, (sum, item) => sum + item.sizeBytes);

  /// Total bytes of selected project artifacts.
  int get selectedProjectBytes => _projectArtifacts
      .where((item) => _selectedProjectIds.contains(item.id))
      .fold<int>(0, (sum, item) => sum + item.sizeBytes);

  /// Total bytes of all discovered local global caches.
  int get totalGlobalBytes =>
      _globalCaches.fold<int>(0, (sum, item) => sum + item.sizeBytes);

  /// Total bytes of selected local global caches.
  int get selectedGlobalBytes => _globalCaches
      .where((item) => _selectedGlobalIds.contains(item.id))
      .fold<int>(0, (sum, item) => sum + item.sizeBytes);

  /// Total bytes of selected Docker resources.
  int get selectedDockerBytes => _dockerSummary.items
      .where((item) => _selectedDockerIds.contains(item.id))
      .fold<int>(0, (sum, item) => sum + item.sizeBytes);

  /// Selected project artifacts that belong to dirty/untracked repos.
  List<ProjectArtifact> get selectedDirtyArtifacts => _projectArtifacts
      .where(
        (item) =>
            _selectedProjectIds.contains(item.id) && !item.isSafeByDefault,
      )
      .toList(growable: false);

  /// Loads persisted retention settings once.
  Future<void> initialize() async {
    if (_initialized) {
      return;
    }
    _initialized = true;
    try {
      _devRetentionDays = await _service.getDevArtifactRetentionDays();
      notifyListeners();
    } catch (_) {
      // Fall back to default 7 days.
    }
  }

  /// Scans per-project artifacts for [repos] and global caches.
  Future<void> scanAll(List<GitRepoInfo> repos) async {
    _isScanning = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final results = await Future.wait<Object>(<Future<Object>>[
        _service.scanProjectArtifacts(repos),
        _service.scanGlobalCaches(),
      ]);
      _projectArtifacts = results[0] as List<ProjectArtifact>;
      _globalCaches = results[1] as List<GlobalCacheItem>;
      _selectedProjectIds.removeWhere(
        (id) => !_projectArtifacts.any((a) => a.id == id),
      );
      _selectedGlobalIds.removeWhere(
        (id) => !_globalCaches.any((g) => g.id == id),
      );
      if (_includeDocker) {
        _dockerSummary = await _service.inspectDocker();
        _selectedDockerIds.removeWhere(
          (id) => !_dockerSummary.items.any((d) => d.id == id),
        );
      }
    } catch (error) {
      _errorMessage = 'Cache scan failed: $error';
    } finally {
      _isScanning = false;
      notifyListeners();
    }
  }

  /// Enables or disables optional Docker inspection.
  Future<void> setIncludeDocker({required bool enabled}) async {
    _includeDocker = enabled;
    if (!enabled) {
      _dockerSummary = const DockerSummary.notInspected();
      _selectedDockerIds.clear();
      notifyListeners();
      return;
    }
    _isInspectingDocker = true;
    notifyListeners();
    try {
      _dockerSummary = await _service.inspectDocker();
    } catch (error) {
      _dockerSummary = DockerSummary(
        isInstalled: false,
        isDaemonRunning: false,
        items: const <GlobalCacheItem>[],
        errorMessage: error.toString(),
      );
    } finally {
      _isInspectingDocker = false;
      notifyListeners();
    }
  }

  /// Updates the shorter Safe Trash retention period for developer artifacts.
  Future<void> setDevRetentionDays(int days) async {
    await _service.setDevArtifactRetentionDays(days);
    _devRetentionDays = days;
    notifyListeners();
  }

  /// Updates the inactivity threshold for stale project cleanup.
  void setStaleDaysThreshold(int days) {
    _staleDaysThreshold = days;
    notifyListeners();
  }

  /// Toggles selection of a project artifact.
  void toggleProjectArtifact(String id) {
    if (!_selectedProjectIds.add(id)) {
      _selectedProjectIds.remove(id);
    }
    notifyListeners();
  }

  /// Selects all clean-repo project artifacts (or clears if all are selected).
  void selectAllCleanProjectArtifacts() {
    final cleanIds = _projectArtifacts
        .where((a) => a.isSafeByDefault)
        .map((a) => a.id)
        .toSet();
    if (_selectedProjectIds.containsAll(cleanIds) && cleanIds.isNotEmpty) {
      _selectedProjectIds.removeAll(cleanIds);
    } else {
      _selectedProjectIds.addAll(cleanIds);
    }
    notifyListeners();
  }

  /// Toggles selection of a global cache item.
  void toggleGlobalCache(String id) {
    if (!_selectedGlobalIds.add(id)) {
      _selectedGlobalIds.remove(id);
    }
    notifyListeners();
  }

  /// Toggles selection of a Docker item.
  void toggleDockerItem(String id) {
    if (!_selectedDockerIds.add(id)) {
      _selectedDockerIds.remove(id);
    }
    notifyListeners();
  }

  /// Builds a dry-run plan for `'clean projects not touched in N days'`.
  StaleProjectCleanPlan buildStaleDryRun(
    List<GitRepoInfo> repos, {
    bool includeDirtyWithConfirmation = false,
  }) {
    return _service.planStaleProjectCleanup(
      repos: repos,
      artifacts: _projectArtifacts,
      notTouchedInDays: _staleDaysThreshold,
      includeDirtyWithConfirmation: includeDirtyWithConfirmation,
      now: _clock(),
    );
  }

  /// Executes `'clean projects not touched in N days'` through Safe Trash.
  Future<DeveloperCleanResult> cleanStaleProjects(
    List<GitRepoInfo> repos, {
    bool includeDirtyWithConfirmation = false,
  }) async {
    final plan = _service.planStaleProjectCleanup(
      repos: repos,
      artifacts: _projectArtifacts,
      notTouchedInDays: _staleDaysThreshold,
      includeDirtyWithConfirmation: includeDirtyWithConfirmation,
      dryRun: false,
      now: _clock(),
    );
    return _runProjectClean(
      plan.eligibleItems,
      confirmedDirtyRepos: includeDirtyWithConfirmation,
    );
  }

  /// Cleans currently selected project artifacts via Safe Trash.
  Future<DeveloperCleanResult> cleanSelectedProjectArtifacts({
    bool confirmedDirtyRepos = false,
  }) async {
    final selected = _projectArtifacts
        .where((a) => _selectedProjectIds.contains(a.id))
        .toList(growable: false);
    return _runProjectClean(
      selected,
      confirmedDirtyRepos: confirmedDirtyRepos,
    );
  }

  Future<DeveloperCleanResult> _runProjectClean(
    List<ProjectArtifact> items, {
    required bool confirmedDirtyRepos,
  }) async {
    _isCleaning = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final result = await _service.cleanProjectArtifacts(
        items,
        confirmedDirtyRepos: confirmedDirtyRepos,
      );
      final removedPaths =
          result.trashedEntries.map((e) => e.originalPath).toSet();
      _projectArtifacts = _projectArtifacts
          .where((a) => !removedPaths.contains(a.path))
          .toList(growable: false);
      _selectedProjectIds.removeWhere(
        (id) => !_projectArtifacts.any((a) => a.id == id),
      );
      _lastCleanResult = result;
      return result;
    } catch (error) {
      _errorMessage = 'Cleanup failed: $error';
      rethrow;
    } finally {
      _isCleaning = false;
      notifyListeners();
    }
  }

  /// Cleans selected local global caches via Safe Trash.
  Future<DeveloperCleanResult> cleanSelectedGlobalCaches() async {
    final selected = _globalCaches
        .where((g) => _selectedGlobalIds.contains(g.id))
        .toList(growable: false);
    _isCleaning = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final result = await _service.cleanGlobalCaches(selected);
      final removedPaths =
          result.trashedEntries.map((e) => e.originalPath).toSet();
      _globalCaches = _globalCaches
          .where((g) => !removedPaths.contains(g.path))
          .toList(growable: false);
      _selectedGlobalIds.removeWhere(
        (id) => !_globalCaches.any((g) => g.id == id),
      );
      _lastCleanResult = result;
      return result;
    } catch (error) {
      _errorMessage = 'Global cache cleanup failed: $error';
      rethrow;
    } finally {
      _isCleaning = false;
      notifyListeners();
    }
  }

  /// Executes Docker's own commands for selected Docker items.
  Future<DeveloperCleanResult> cleanSelectedDockerItems() async {
    final selected = _dockerSummary.items
        .where((d) => _selectedDockerIds.contains(d.id))
        .toList(growable: false);
    _isCleaning = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final result = await _service.executeDockerCleanup(selected);
      _dockerSummary = await _service.inspectDocker();
      _selectedDockerIds.clear();
      _lastCleanResult = result;
      return result;
    } catch (error) {
      _errorMessage = 'Docker cleanup failed: $error';
      rethrow;
    } finally {
      _isCleaning = false;
      notifyListeners();
    }
  }

  /// Undoes the most recent Safe Trash operation and rescans [repos].
  Future<void> undoLastTrash(List<GitRepoInfo> repos) async {
    _isCleaning = true;
    notifyListeners();
    try {
      await _service.undoLastTrash();
      _lastCleanResult = null;
    } finally {
      _isCleaning = false;
      notifyListeners();
    }
    await scanAll(repos);
  }

  /// Dismisses the result banner.
  void clearLastResult() {
    _lastCleanResult = null;
    notifyListeners();
  }
}
