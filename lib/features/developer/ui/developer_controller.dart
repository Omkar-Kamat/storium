import 'package:flutter/foundation.dart';
import 'package:storage_keeper/features/developer/domain/developer_models.dart';
import 'package:storage_keeper/features/developer/domain/developer_repo_service.dart';
import 'package:storage_keeper/features/developer/domain/git_maintenance_models.dart';
import 'package:storage_keeper/features/developer/domain/git_maintenance_service.dart';

/// State controller for the Developer repositories screen.
class DeveloperController extends ChangeNotifier {
  /// Creates a [DeveloperController].
  DeveloperController({
    required DeveloperRepoService service,
    GitMaintenanceService? maintenanceService,
    DateTime Function()? clock,
  }) : this._(
          service: service,
          maintenanceService: maintenanceService,
          clock: clock,
        );

  DeveloperController._({
    required this._service,
    this._maintenanceService,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final DeveloperRepoService _service;
  final GitMaintenanceService? _maintenanceService;
  final DateTime Function() _clock;

  List<String> _scanFolders = const <String>[];
  DeveloperScanResult? _scanResult;
  bool _isLoading = false;
  bool _isScanning = false;
  DeveloperScanProgress? _progress;
  String? _errorMessage;

  String _searchQuery = '';
  RepoSortField _sortField = RepoSortField.size;
  bool _sortAscending = false;
  final Set<RepoQuickFilter> _activeFilters = <RepoQuickFilter>{};
  ProjectType? _selectedProjectType;

  List<GitRepoInfo>? _cachedFiltered;

  bool _isFetchingAll = false;
  GitFetchProgress? _fetchProgress;
  GitFetchAllResult? _lastFetchResult;
  String? _maintenanceMessage;
  BranchDeleteResult? _lastDeletedBranch;
  bool _isInspectingRepo = false;
  RepoMaintenanceDetails? _selectedRepoDetails;
  final Map<String, GitPullResult> _pullResults = <String, GitPullResult>{};

  /// Whether repository maintenance actions are available.
  bool get hasMaintenanceService => _maintenanceService != null;

  /// Whether a batch `git fetch` across all repositories is running.
  bool get isFetchingAll => _isFetchingAll;

  /// Live progress of the active batch fetch, if any.
  GitFetchProgress? get fetchProgress => _fetchProgress;

  /// Result of the most recent batch fetch, if not dismissed.
  GitFetchAllResult? get lastFetchResult => _lastFetchResult;

  /// Latest status message from a pull or branch maintenance action.
  String? get maintenanceMessage => _maintenanceMessage;

  /// Most recently deleted branch, available for quick one-click Undo.
  BranchDeleteResult? get lastDeletedBranch => _lastDeletedBranch;

  /// Whether a single repository inspection is currently running.
  bool get isInspectingRepo => _isInspectingRepo;

  /// Detailed maintenance inspection for the currently opened repository.
  RepoMaintenanceDetails? get selectedRepoDetails => _selectedRepoDetails;

  /// Latest pull result keyed by repository path.
  Map<String, GitPullResult> get pullResults =>
      Map<String, GitPullResult>.unmodifiable(_pullResults);

  /// Configured root folders to scan.
  List<String> get scanFolders => _scanFolders;

  /// Latest completed scan result, if available.
  DeveloperScanResult? get scanResult => _scanResult;

  /// Whether initial settings/cache load is in progress.
  bool get isLoading => _isLoading;

  /// Whether a background repository scan is currently running.
  bool get isScanning => _isScanning;

  /// Live progress of the active scan.
  DeveloperScanProgress? get progress => _progress;

  /// Latest non-fatal error message, if any.
  String? get errorMessage => _errorMessage;

  /// Current search query string.
  String get searchQuery => _searchQuery;

  /// Active sort field.
  RepoSortField get sortField => _sortField;

  /// Whether sorting is ascending.
  bool get sortAscending => _sortAscending;

  /// Active quick filter chips.
  Set<RepoQuickFilter> get activeFilters => Set<RepoQuickFilter>.unmodifiable(
        _activeFilters,
      );

  /// Active project type filter, or `null` for all types.
  ProjectType? get selectedProjectType => _selectedProjectType;

  /// All discovered repositories from the latest scan.
  List<GitRepoInfo> get allRepositories =>
      _scanResult?.repositories ?? const <GitRepoInfo>[];

  /// Repositories matching the current search, filters, and sort order.
  List<GitRepoInfo> get filteredRepositories =>
      _cachedFiltered ??= _computeFilteredRepositories();

  /// Total bytes of [filteredRepositories].
  int get filteredTotalBytes => filteredRepositories.fold<int>(
        0,
        (sum, repo) => sum + repo.sizeBytes,
      );

  /// Total regenerable bytes of [filteredRepositories].
  int get filteredRegenerableBytes => filteredRepositories.fold<int>(
        0,
        (sum, repo) => sum + repo.regenerableBytes,
      );

  /// Count of repositories with uncommitted changes in [allRepositories].
  int get dirtyRepoCount =>
      allRepositories.where((r) => r.hasUncommittedChanges).length;

  /// Count of repositories untouched for 90+ days in [allRepositories].
  int get staleRepoCount {
    final now = _clock();
    return allRepositories.where((r) => r.isStale(now: now)).length;
  }

  /// Loads persisted scan folders and cached scan results.
  Future<void> initialize() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      _scanFolders = await _service.loadScanFolders();
      _scanResult = await _service.loadCachedResult();
      _invalidateFiltered();
    } catch (error) {
      _errorMessage = 'Failed to load developer settings: $error';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Opens the native folder picker and adds the selected folder.
  Future<void> addFolderFromPicker() async {
    try {
      final picked = await _service.pickScanFolder();
      if (picked != null && picked.trim().isNotEmpty) {
        await addFolderPath(picked);
      }
    } catch (error) {
      _errorMessage = 'Failed to pick folder: $error';
      notifyListeners();
    }
  }

  /// Adds [folderPath] to the scan list and triggers a scan.
  Future<void> addFolderPath(String folderPath) async {
    final trimmed = folderPath.trim();
    if (trimmed.isEmpty) {
      return;
    }
    if (_scanFolders.contains(trimmed)) {
      return;
    }
    _scanFolders = List<String>.unmodifiable(<String>[
      ..._scanFolders,
      trimmed,
    ]);
    await _service.saveScanFolders(_scanFolders);
    notifyListeners();
    await scan();
  }

  /// Removes [folderPath] from the scan list and refreshes if needed.
  Future<void> removeFolder(String folderPath) async {
    _scanFolders = List<String>.unmodifiable(
      _scanFolders.where((f) => f != folderPath),
    );
    await _service.saveScanFolders(_scanFolders);
    notifyListeners();
    await scan();
  }

  /// Scans all configured [scanFolders] in a background isolate.
  Future<void> scan() async {
    if (_isScanning) {
      return;
    }
    _isScanning = true;
    _errorMessage = null;
    _progress = DeveloperScanProgress(
      scannedFolders: 0,
      totalFolders: _scanFolders.length,
      reposFound: 0,
    );
    notifyListeners();

    try {
      _scanResult = await _service.scanRepositories(
        _scanFolders,
        onProgress: (progress) {
          _progress = progress;
          notifyListeners();
        },
      );
      _invalidateFiltered();
    } catch (error) {
      _errorMessage = 'Repository scan failed: $error';
    } finally {
      _isScanning = false;
      _progress = null;
      notifyListeners();
    }
  }

  /// Updates the search query and refreshes the filtered list.
  void setSearchQuery(String query) {
    if (_searchQuery == query) {
      return;
    }
    _searchQuery = query;
    _invalidateFiltered();
    notifyListeners();
  }

  /// Updates the sort field (using a sensible default direction).
  void setSortField(RepoSortField field) {
    if (_sortField == field) {
      return;
    }
    _sortField = field;
    _sortAscending = field == RepoSortField.name;
    _invalidateFiltered();
    notifyListeners();
  }

  /// Toggles ascending vs descending sort order.
  void toggleSortDirection() {
    _sortAscending = !_sortAscending;
    _invalidateFiltered();
    notifyListeners();
  }

  /// Toggles a [RepoQuickFilter] chip.
  void toggleQuickFilter(RepoQuickFilter filter) {
    if (!_activeFilters.add(filter)) {
      _activeFilters.remove(filter);
    }
    _invalidateFiltered();
    notifyListeners();
  }

  /// Sets the [ProjectType] filter (`null` shows all types).
  void setProjectTypeFilter(ProjectType? type) {
    if (_selectedProjectType == type) {
      return;
    }
    _selectedProjectType = type;
    _invalidateFiltered();
    notifyListeners();
  }

  /// Clears search and all active filters.
  void clearFilters() {
    _searchQuery = '';
    _activeFilters.clear();
    _selectedProjectType = null;
    _invalidateFiltered();
    notifyListeners();
  }

  /// Fetches all discovered repositories in one click with progress and
  /// per-repository error reporting.
  Future<void> fetchAllRepositories() async {
    final maintenance = _maintenanceService;
    if (maintenance == null || _isFetchingAll || allRepositories.isEmpty) {
      return;
    }

    _isFetchingAll = true;
    _fetchProgress = GitFetchProgress(
      completedCount: 0,
      totalCount: allRepositories.length,
      currentRepoName: allRepositories.first.name,
      resultsSoFar: const <GitFetchRepoResult>[],
    );
    _lastFetchResult = null;
    _maintenanceMessage = null;
    notifyListeners();

    try {
      _lastFetchResult = await maintenance.fetchAllRepositories(
        allRepositories,
        onProgress: (progress) {
          _fetchProgress = progress;
          notifyListeners();
        },
      );
      await scan();
    } catch (error) {
      _maintenanceMessage = 'Fetch all failed: $error';
    } finally {
      _isFetchingAll = false;
      _fetchProgress = null;
      notifyListeners();
    }
  }

  /// Dismisses the batch fetch summary banner.
  void dismissFetchResult() {
    _lastFetchResult = null;
    notifyListeners();
  }

  /// Dismisses the latest maintenance status banner.
  void dismissMaintenanceMessage() {
    _maintenanceMessage = null;
    notifyListeners();
  }

  /// Evaluates whether [repo] is eligible for a safe fast-forward pull.
  GitPullEligibility evaluatePullEligibility(GitRepoInfo repo) {
    final maintenance = _maintenanceService;
    if (maintenance == null) {
      return GitPullEligibility.noRemote;
    }
    return maintenance.evaluatePullEligibility(repo);
  }

  /// Pulls [repo] only when the working tree is clean and fast-forwardable.
  Future<GitPullResult?> pullFastForward(GitRepoInfo repo) async {
    final maintenance = _maintenanceService;
    if (maintenance == null) {
      return null;
    }
    final result = await maintenance.pullFastForwardIfClean(repo);
    _pullResults[repo.path] = result;
    _maintenanceMessage = '${repo.name}: ${result.message}';
    notifyListeners();
    if (result.success) {
      await scan();
    }
    return result;
  }

  /// Inspects [repo] for merged/stale branches, old stashes, and large history.
  Future<RepoMaintenanceDetails?> inspectRepository(GitRepoInfo repo) async {
    final maintenance = _maintenanceService;
    if (maintenance == null) {
      return null;
    }
    _isInspectingRepo = true;
    _selectedRepoDetails = null;
    notifyListeners();
    try {
      _selectedRepoDetails = await maintenance.inspectRepository(repo);
      return _selectedRepoDetails;
    } catch (error) {
      _maintenanceMessage = 'Failed to inspect ${repo.name}: $error';
      return null;
    } finally {
      _isInspectingRepo = false;
      notifyListeners();
    }
  }

  /// Records [branch.commitId] in the action log and deletes [branch].
  Future<BranchDeleteResult?> deleteBranch({
    required GitRepoInfo repo,
    required GitBranchInfo branch,
    bool force = false,
  }) async {
    final maintenance = _maintenanceService;
    if (maintenance == null) {
      return null;
    }
    final result = await maintenance.deleteBranch(
      repoPath: repo.path,
      branchName: branch.name,
      commitId: branch.commitId,
      defaultBranch: _selectedRepoDetails?.defaultBranch,
      force: force,
    );
    _maintenanceMessage = result.message;
    if (result.success) {
      _lastDeletedBranch = result;
      _selectedRepoDetails = await maintenance.inspectRepository(repo);
    }
    notifyListeners();
    return result;
  }

  /// Recreates the most recently deleted branch using its recorded commit ID.
  Future<BranchDeleteResult?> undoLastBranchDelete({
    GitRepoInfo? repoToRefresh,
  }) async {
    final maintenance = _maintenanceService;
    final deleted = _lastDeletedBranch;
    if (maintenance == null ||
        deleted == null ||
        deleted.actionLogId == null) {
      return null;
    }
    final result = await maintenance.undoDeleteBranch(
      actionLogId: deleted.actionLogId!,
      repoPath: deleted.repoPath,
      branchName: deleted.branchName,
      commitId: deleted.commitId,
    );
    _maintenanceMessage = result.message;
    if (result.success) {
      _lastDeletedBranch = null;
      if (repoToRefresh != null &&
          repoToRefresh.path == deleted.repoPath) {
        _selectedRepoDetails = await maintenance.inspectRepository(repoToRefresh);
      }
    }
    notifyListeners();
    return result;
  }

  void _invalidateFiltered() {
    _cachedFiltered = null;
  }

  List<GitRepoInfo> _computeFilteredRepositories() {
    final now = _clock();
    final query = _searchQuery.trim().toLowerCase();

    final filtered = allRepositories.where((repo) {
      if (_selectedProjectType != null &&
          repo.projectType != _selectedProjectType) {
        return false;
      }
      if (_activeFilters.contains(RepoQuickFilter.hasUncommitted) &&
          !repo.hasUncommittedChanges) {
        return false;
      }
      if (_activeFilters.contains(RepoQuickFilter.stale90Days) &&
          !repo.isStale(now: now)) {
        return false;
      }
      if (_activeFilters.contains(RepoQuickFilter.unpushed) &&
          repo.unpushedCommits <= 0) {
        return false;
      }
      if (_activeFilters.contains(RepoQuickFilter.behindRemote) &&
          repo.commitsBehind <= 0) {
        return false;
      }
      if (query.isNotEmpty) {
        final matchesName = repo.name.toLowerCase().contains(query);
        final matchesPath = repo.path.toLowerCase().contains(query);
        final matchesBranch = repo.currentBranch.toLowerCase().contains(query);
        final matchesRemote =
            (repo.remoteUrl ?? '').toLowerCase().contains(query);
        final matchesType = repo.projectType.label.toLowerCase().contains(query);
        if (!matchesName &&
            !matchesPath &&
            !matchesBranch &&
            !matchesRemote &&
            !matchesType) {
          return false;
        }
      }
      return true;
    }).toList();

    filtered.sort((a, b) {
      final cmp = switch (_sortField) {
        RepoSortField.name =>
          a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        RepoSortField.size => a.sizeBytes.compareTo(b.sizeBytes),
        RepoSortField.regenerableSize =>
          a.regenerableBytes.compareTo(b.regenerableBytes),
        RepoSortField.lastCommit => _compareDates(
            a.lastCommitDate,
            b.lastCommitDate,
          ),
        RepoSortField.uncommitted =>
          a.uncommittedCount.compareTo(b.uncommittedCount),
      };
      if (cmp != 0) {
        return _sortAscending ? cmp : -cmp;
      }
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

    return List<GitRepoInfo>.unmodifiable(filtered);
  }

  static int _compareDates(DateTime? a, DateTime? b) {
    if (a == null && b == null) {
      return 0;
    }
    if (a == null) {
      return -1;
    }
    if (b == null) {
      return 1;
    }
    return a.compareTo(b);
  }
}
