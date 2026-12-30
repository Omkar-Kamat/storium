import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:storage_keeper/core/auth/auth.dart';
import 'package:storage_keeper/features/applications/domain/application_models.dart';
import 'package:storage_keeper/features/applications/domain/application_service.dart';

/// Prepared removal plan presented to the user for review before execution (`APP-05`, `APP-07`, `APP-08`).
class PreparedRemovalPlan {
  /// Creates a [PreparedRemovalPlan].
  const PreparedRemovalPlan({
    required this.apps,
    required this.previews,
    required this.prerequisites,
  });

  /// Selected applications in this plan.
  final List<InstalledApplication> apps;

  /// Dry-run previews per application.
  final List<ApplicationRemovalPreview> previews;

  /// System prerequisite check results.
  final MaintenancePrerequisiteStatus prerequisites;

  /// Whether any selected application requires administrator privileges.
  bool get requiresAdmin => apps.any((a) => a.requiresAdminForRemoval);

  /// Whether any preview or prerequisite blocks execution.
  bool get isBlocked =>
      !prerequisites.canProceed || previews.any((p) => p.isBlocked);
}

/// View-model for the Applications area in Maintain (`APP-01`–`APP-10`).
class ApplicationsController extends ChangeNotifier {
  /// Creates an [ApplicationsController].
  ApplicationsController({
    required this._service,
    this._adminSessionService,
    this._onRebootDetected,
  }) {
    final sessionService = _adminSessionService;
    if (sessionService != null) {
      _adminSessionStatus = sessionService.currentStatus;
      _adminStatusSub = sessionService.statusStream.listen((status) {
        _adminSessionStatus = status;
        _notify();
      });
    }
  }

  final ApplicationService _service;
  final AdminSessionService? _adminSessionService;
  final void Function()? _onRebootDetected;

  ApplicationInventorySnapshot? _snapshot;
  bool _isLoading = false;
  bool _initialized = false;
  bool _disposed = false;
  String? _errorMessage;

  AppPackageSource? _sourceFilter;
  bool _multiFormatOnly = false;
  bool _showSystemPackages = false;
  String _searchQuery = '';

  final Set<String> _selectedIds = <String>{};
  bool _isPreparingPlan = false;
  bool _isRemoving = false;
  int _completedCount = 0;
  int _totalCount = 0;
  InstalledApplication? _currentRemovingApp;
  List<String> _liveLogs = const <String>[];
  ApplicationBatchRemovalResult? _lastResult;

  StreamSubscription<AdminSessionStatus>? _adminStatusSub;
  AdminSessionStatus? _adminSessionStatus;

  /// Current administrator session status, if available.
  AdminSessionStatus? get adminSessionStatus => _adminSessionStatus;

  /// Most recent inventory snapshot.
  ApplicationInventorySnapshot? get snapshot => _snapshot;

  /// Whether inventory is currently loading.
  bool get isLoading => _isLoading;

  /// Error message from the most recent failed load, if any.
  String? get errorMessage => _errorMessage;

  /// Active source filter (`null` shows all sources).
  AppPackageSource? get sourceFilter => _sourceFilter;

  /// Whether to show only apps installed in multiple formats (`APP-03`).
  bool get multiFormatOnly => _multiFormatOnly;

  /// Whether low-level system libraries/runtimes are shown.
  bool get showSystemPackages => _showSystemPackages;

  /// Current search query.
  String get searchQuery => _searchQuery;

  /// Selected application IDs for batch removal.
  Set<String> get selectedIds => Set<String>.unmodifiable(_selectedIds);

  /// Selected applications matching current snapshot.
  List<InstalledApplication> get selectedApps {
    final all = _snapshot?.apps ?? const <InstalledApplication>[];
    return all
        .where((app) => _selectedIds.contains(app.id))
        .toList(growable: false);
  }

  /// Whether a removal plan preview is being prepared.
  bool get isPreparingPlan => _isPreparingPlan;

  /// Whether a removal plan is currently executing.
  bool get isRemoving => _isRemoving;

  /// Number of completed items in the active removal batch.
  int get completedCount => _completedCount;

  /// Total items in the active removal batch.
  int get totalCount => _totalCount;

  /// Currently executing application, if any.
  InstalledApplication? get currentRemovingApp => _currentRemovingApp;

  /// Live output lines from the active or last removal batch.
  List<String> get liveLogs => _liveLogs;

  /// Result of the most recent removal batch.
  ApplicationBatchRemovalResult? get lastResult => _lastResult;

  /// Filtered list of applications matching active filters and search.
  List<InstalledApplication> get filteredApps {
    final all = _snapshot?.apps ?? const <InstalledApplication>[];
    final query = _searchQuery.trim().toLowerCase();
    return all.where((app) {
      if (!_showSystemPackages && app.isSystemPackage) {
        return false;
      }
      if (_sourceFilter != null && app.source != _sourceFilter) {
        return false;
      }
      if (_multiFormatOnly && !app.hasMultipleFormats) {
        return false;
      }
      if (query.isNotEmpty) {
        final matchesName = app.name.toLowerCase().contains(query);
        final matchesPkg = app.packageName.toLowerCase().contains(query);
        final matchesDesc = app.description.toLowerCase().contains(query);
        if (!matchesName && !matchesPkg && !matchesDesc) {
          return false;
        }
      }
      return true;
    }).toList(growable: false);
  }

  /// Loads the initial inventory once.
  Future<void> initialize() async {
    if (_initialized) {
      return;
    }
    _initialized = true;
    await refresh();
  }

  /// Reloads the installed applications inventory.
  Future<void> refresh() async {
    if (_isLoading) {
      return;
    }
    _isLoading = true;
    _errorMessage = null;
    _notify();

    try {
      final loaded = await _service.loadInventory();
      _snapshot = loaded;
      final validIds = loaded.apps.map((a) => a.id).toSet();
      _selectedIds.removeWhere((id) => !validIds.contains(id));
    } catch (error) {
      _errorMessage = 'Could not load installed applications: $error';
    } finally {
      _isLoading = false;
      _notify();
    }
  }

  /// Sets the package source filter.
  void setSourceFilter(AppPackageSource? source) {
    if (_sourceFilter == source) {
      return;
    }
    _sourceFilter = source;
    _notify();
  }

  /// Toggles filtering to multi-format apps only.
  void setMultiFormatOnly(bool value) {
    if (_multiFormatOnly == value) {
      return;
    }
    _multiFormatOnly = value;
    _notify();
  }

  /// Toggles visibility of system libraries and base snaps.
  void setShowSystemPackages(bool value) {
    if (_showSystemPackages == value) {
      return;
    }
    _showSystemPackages = value;
    _notify();
  }

  /// Updates the search query.
  void setSearchQuery(String query) {
    if (_searchQuery == query) {
      return;
    }
    _searchQuery = query;
    _notify();
  }

  /// Toggles selection of [appId] for batch removal.
  void toggleSelected(String appId) {
    if (_selectedIds.contains(appId)) {
      _selectedIds.remove(appId);
    } else {
      _selectedIds.add(appId);
    }
    _notify();
  }

  /// Clears all selected applications.
  void clearSelection() {
    if (_selectedIds.isEmpty) {
      return;
    }
    _selectedIds.clear();
    _notify();
  }

  /// Runs prerequisite checks and dry-run previews for [apps] (`APP-05`, `APP-07`).
  Future<PreparedRemovalPlan> prepareRemovalPlan(
    List<InstalledApplication> apps,
  ) async {
    _isPreparingPlan = true;
    _notify();
    try {
      final prerequisitesFuture = _service.checkPrerequisites(apps);
      final previewsFuture = Future.wait<ApplicationRemovalPreview>(
        apps.map(_service.previewRemoval),
      );
      final prerequisites = await prerequisitesFuture;
      final previews = await previewsFuture;
      return PreparedRemovalPlan(
        apps: List<InstalledApplication>.unmodifiable(apps),
        previews: List<ApplicationRemovalPreview>.unmodifiable(previews),
        prerequisites: prerequisites,
      );
    } finally {
      _isPreparingPlan = false;
      _notify();
    }
  }

  /// Executes an approved removal plan (`APP-08`, `APP-09`, `APP-10`).
  Future<ApplicationBatchRemovalResult> executeRemovalPlan(
    List<InstalledApplication> apps,
  ) async {
    _isRemoving = true;
    _completedCount = 0;
    _totalCount = apps.length;
    _currentRemovingApp = null;
    _liveLogs = const <String>[];
    _lastResult = null;
    _notify();

    try {
      final result = await _service.removeApplications(
        apps,
        onLogLine: (line) {
          _liveLogs = <String>[..._liveLogs.take(200), line];
          _notify();
        },
        onProgress: (completed, total, current) {
          _completedCount = completed;
          _totalCount = total;
          _currentRemovingApp = current;
          _notify();
        },
      );
      _lastResult = result;
      for (final outcome in result.outcomes) {
        if (outcome.succeeded) {
          _selectedIds.remove(outcome.app.id);
        }
      }
      if (result.rebootRequired) {
        _onRebootDetected?.call();
      }
      await refresh();
      return result;
    } finally {
      _isRemoving = false;
      _currentRemovingApp = null;
      _notify();
    }
  }

  /// Dismisses the last removal batch summary banner.
  void dismissLastResult() {
    if (_lastResult == null) {
      return;
    }
    _lastResult = null;
    _notify();
  }

  /// Manually locks the active administrator session (`AUTH-09`).
  Future<void> lockAdminSession() async {
    await _adminSessionService?.lockNow();
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_adminStatusSub?.cancel());
    super.dispose();
  }
}
