import 'package:flutter/foundation.dart';
import 'package:storage_keeper/core/operations/operation_models.dart';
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
  List<HibernationProjectSummary> _projectSummaries =
      const <HibernationProjectSummary>[];
  List<HibernatedProjectRecord> _hibernatedRecords =
      const <HibernatedProjectRecord>[];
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
  bool _isRestoring = false;
  String? _restoringCommandKey;
  RestorationRunResult? _lastRestorationResult;
  WakeProjectResult? _lastWakeResult;
  ProjectHibernationState? _stateFilter;
  String? _errorMessage;
  DeveloperCleanResult? _lastCleanResult;
  bool _initialized = false;

  /// Discovered per-project regenerable artifacts.
  List<ProjectArtifact> get projectArtifacts => _projectArtifacts;

  /// Project-level hibernation summaries (type, size, activity, recoverable).
  List<HibernationProjectSummary> get projectSummaries => _projectSummaries;

  /// Persisted records of recently hibernated projects and restore commands.
  List<HibernatedProjectRecord> get hibernatedRecords => _hibernatedRecords;

  /// Whether a supported restoration command is currently running.
  bool get isRestoring => _isRestoring;

  /// Key (`<repoPath>::<commandId>`) of the currently running restore command.
  String? get restoringCommandKey => _restoringCommandKey;

  /// Result of the most recent restoration command execution.
  RestorationRunResult? get lastRestorationResult => _lastRestorationResult;

  /// Result of the most recent Wake Project batch execution.
  WakeProjectResult? get lastWakeResult => _lastWakeResult;

  /// Active lifecycle state filter, or `null` for all projects.
  ProjectHibernationState? get stateFilter => _stateFilter;

  /// Filtered [projectSummaries] matching [stateFilter].
  List<HibernationProjectSummary> get filteredProjectSummaries {
    final filter = _stateFilter;
    if (filter == null) {
      return _projectSummaries;
    }
    return _projectSummaries
        .where((s) => s.state == filter)
        .toList(growable: false);
  }

  /// Updates the active [ProjectHibernationState] filter.
  void setStateFilter(ProjectHibernationState? filter) {
    if (_stateFilter == filter) {
      return;
    }
    _stateFilter = filter;
    notifyListeners();
  }

  /// Total disk size across all summarized projects.
  int get totalProjectSizeBytes =>
      _projectSummaries.fold<int>(0, (sum, p) => sum + p.totalSizeBytes);

  /// Projects inactive for [staleDaysThreshold] days with recoverable items.
  List<HibernationProjectSummary> get inactiveProjects {
    final now = _clock();
    return _projectSummaries
        .where(
          (p) =>
              p.recoverableBytes > 0 &&
              p.isInactive(days: _staleDaysThreshold, now: now),
        )
        .toList(growable: false);
  }

  /// Total recoverable bytes across [inactiveProjects].
  int get inactiveRecoverableBytes =>
      inactiveProjects.fold<int>(0, (sum, p) => sum + p.recoverableBytes);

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
        _service.loadHibernatedProjects(),
      ]);
      _projectArtifacts = results[0] as List<ProjectArtifact>;
      _globalCaches = results[1] as List<GlobalCacheItem>;
      _hibernatedRecords = results[2] as List<HibernatedProjectRecord>;
      _rebuildSummaries(repos);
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

  /// Dismisses the last restoration command output banner.
  void clearRestorationResult() {
    _lastRestorationResult = null;
    notifyListeners();
  }

  /// Dismisses the last Wake Project result banner.
  void clearWakeResult() {
    _lastWakeResult = null;
    notifyListeners();
  }

  /// Prepares a reviewable [HibernationPlan] for [projects] (`DEV-05`).
  Future<HibernationPlan> prepareHibernationPlan(
    List<HibernationProjectSummary> projects, {
    bool confirmedUncommitted = false,
  }) {
    return _service.prepareHibernationPlan(
      projects,
      confirmedUncommitted: confirmedUncommitted,
    );
  }

  /// Executes a reviewed [plan] after explicit user approval (`DEV-05`).
  Future<DeveloperCleanResult> executeHibernationPlan(
    HibernationPlan plan,
    List<GitRepoInfo> repos, {
    bool confirmedUncommitted = false,
  }) async {
    _isCleaning = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final result = await _service.executeHibernationPlan(
        plan,
        confirmedUncommitted: confirmedUncommitted,
      );
      await _applyCleanResult(result, repos);
      return result;
    } catch (error) {
      _errorMessage = 'Hibernation failed: $error';
      rethrow;
    } finally {
      _isCleaning = false;
      notifyListeners();
    }
  }

  Future<void> _applyCleanResult(
    DeveloperCleanResult result,
    List<GitRepoInfo> repos,
  ) async {
    final removedPaths = <String>{
      ...result.trashedEntries.map((e) => e.originalPath),
      for (final record in result.hibernatedProjects)
        ...record.removedItems.map((i) => i.path),
    };
    _projectArtifacts = _projectArtifacts
        .where((a) => !removedPaths.contains(a.path))
        .toList(growable: false);
    _selectedProjectIds.removeWhere(
      (id) => !_projectArtifacts.any((a) => a.id == id),
    );
    _hibernatedRecords = await _service.loadHibernatedProjects();
    if (_hibernatedRecords.isEmpty && result.hibernatedProjects.isNotEmpty) {
      _hibernatedRecords = result.hibernatedProjects;
    }
    _rebuildSummaries(repos);
    _lastCleanResult = result;
  }

  /// Builds a reviewed, ecosystem-specific [WakeProjectPlan] (`DEV-08`).
  Future<WakeProjectPlan> buildWakeProjectPlan(
    HibernatedProjectRecord manifest,
  ) {
    return _service.buildWakeProjectPlan(manifest);
  }

  /// Executes approved Wake Project commands and refreshes manifest/state
  /// (`DEV-06` to `DEV-09`).
  Future<WakeProjectResult> executeWakeProject(
    WakeProjectPlan plan,
    List<GitRepoInfo> repos, {
    required bool approved,
    Set<String>? selectedCommandIds,
  }) async {
    _isRestoring = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final result = await _service.executeWakeProject(
        plan,
        approved: approved,
        selectedCommandIds: selectedCommandIds,
      );
      _lastWakeResult = result;
      _hibernatedRecords = await _service.loadHibernatedProjects();
      _rebuildSummaries(repos);
      return result;
    } finally {
      _isRestoring = false;
      notifyListeners();
    }
  }

  /// Restores a hibernated project from Recovery and refreshes summaries.
  Future<OperationUndoResult> undoHibernation(
    HibernatedProjectRecord manifest,
    List<GitRepoInfo> repos,
  ) async {
    _isCleaning = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final result = await _service.undoHibernation(manifest);
      _hibernatedRecords = await _service.loadHibernatedProjects();
      _rebuildSummaries(repos);
      return result;
    } finally {
      _isCleaning = false;
      notifyListeners();
    }
  }

  /// Rebuilds [projectSummaries] from [repos], current artifacts, and records.
  void _rebuildSummaries(List<GitRepoInfo> repos) {
    _projectSummaries = _service.buildProjectSummaries(
      repos: repos,
      artifacts: _projectArtifacts,
      hibernatedRecords: _hibernatedRecords,
    );
  }

  /// Hibernates a single [project] by moving only verified regenerable folders
  /// to Safe Trash (Recovery). Blocks projects with uncommitted changes unless
  /// [confirmedUncommitted] is `true`.
  Future<DeveloperCleanResult> hibernateProject(
    HibernationProjectSummary project,
    List<GitRepoInfo> repos, {
    bool confirmedUncommitted = false,
  }) {
    return _runHibernation(
      <HibernationProjectSummary>[project],
      repos,
      confirmedUncommitted: confirmedUncommitted,
    );
  }

  /// Hibernates all projects inactive for [staleDaysThreshold] days.
  ///
  /// Projects with uncommitted changes are blocked unless
  /// [confirmedUncommitted] is `true`.
  Future<DeveloperCleanResult> hibernateInactiveProjects(
    List<GitRepoInfo> repos, {
    bool confirmedUncommitted = false,
  }) {
    final targets = inactiveProjects
        .where((p) => !p.hasUncommittedChanges || confirmedUncommitted)
        .toList(growable: false);
    return _runHibernation(
      targets,
      repos,
      confirmedUncommitted: confirmedUncommitted,
    );
  }

  Future<DeveloperCleanResult> _runHibernation(
    List<HibernationProjectSummary> projects,
    List<GitRepoInfo> repos, {
    required bool confirmedUncommitted,
  }) async {
    _isCleaning = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final result = await _service.hibernateProjects(
        projects,
        confirmedUncommitted: confirmedUncommitted,
      );
      await _applyCleanResult(result, repos);
      return result;
    } catch (error) {
      _errorMessage = 'Hibernation failed: $error';
      rethrow;
    } finally {
      _isCleaning = false;
      notifyListeners();
    }
  }

  /// Executes a supported [command] inside [projectPath] after user approval.
  Future<RestorationRunResult> runRestorationCommand(
    String projectPath,
    RestorationCommand command,
  ) async {
    _isRestoring = true;
    _restoringCommandKey = '$projectPath::${command.id}';
    _errorMessage = null;
    notifyListeners();
    try {
      final result = await _service.runRestorationCommand(
        projectPath,
        command,
      );
      _lastRestorationResult = result;
      return result;
    } finally {
      _isRestoring = false;
      _restoringCommandKey = null;
      notifyListeners();
    }
  }

  /// Dismisses a persisted hibernated project record for [repoPath].
  Future<void> dismissHibernatedRecord(
    String repoPath,
    List<GitRepoInfo> repos,
  ) async {
    await _service.dismissHibernatedProject(repoPath);
    _hibernatedRecords = _hibernatedRecords
        .where((r) => r.repoPath != repoPath)
        .toList(growable: false);
    _rebuildSummaries(repos);
    notifyListeners();
  }
}
