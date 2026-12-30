import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:storage_keeper/core/auth/auth.dart';
import 'package:storage_keeper/core/services/notification_service.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';
import 'package:storage_keeper/features/updates/domain/update_service.dart';

/// View-model coordinating cached update hydration, background checks, and filters.
class UpdatesController extends ChangeNotifier {
  /// Creates an [UpdatesController] backed by [service].
  UpdatesController({
    required this._service,
    this._notificationService,
    this._adminSessionService,
    this.backgroundCheckInterval = const Duration(minutes: 30),
    this.enablePeriodicBackgroundChecks = true,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    final sessionService = _adminSessionService;
    if (sessionService != null) {
      _adminSessionStatus = sessionService.currentStatus;
      _adminStatusSub = sessionService.statusStream.listen((status) {
        _adminSessionStatus = status;
        _notify();
      });
    }
  }

  final UpdateService _service;
  final DesktopNotificationService? _notificationService;
  final AdminSessionService? _adminSessionService;

  /// Interval between automatic background checks while the screen is active.
  final Duration backgroundCheckInterval;

  /// Whether to schedule periodic background checks on [initialize].
  final bool enablePeriodicBackgroundChecks;

  final DateTime Function() _clock;

  UpdateCheckSnapshot? _snapshot;
  DateTime? _lastCheckedAt;
  bool _isChecking = false;
  bool _isBackgroundChecking = false;
  bool _initialized = false;
  bool _disposed = false;
  String? _errorMessage;

  UpdateSource? _sourceFilter;
  bool _securityOnly = false;
  bool _restartOnly = false;
  String _searchQuery = '';

  final Set<String> _selectedIds = <String>{};
  bool _isInstalling = false;
  UpdateInstallProgress? _installProgress;
  List<String> _liveLogs = const <String>[];
  UpdateInstallResult? _lastInstallResult;
  List<PendingUpdate> _lastAttemptedUpdates = const <PendingUpdate>[];
  bool _restartBannerDismissed = false;

  List<PostUpdateCleanupOption> _cleanupOptions =
      const <PostUpdateCleanupOption>[];
  final Set<String> _selectedCleanupIds = <String>{};
  bool _isScanningCleanup = false;
  bool _isRunningCleanup = false;
  bool _showCleanupPanel = false;
  PostUpdateCleanupResult? _lastCleanupResult;

  List<UpdateHistoryEntry> _history = const <UpdateHistoryEntry>[];

  Timer? _backgroundTimer;
  Future<void>? _activeCheck;
  StreamSubscription<AdminSessionStatus>? _adminStatusSub;
  AdminSessionStatus? _adminSessionStatus;

  /// Current administrator session status, when connected.
  AdminSessionStatus? get adminSessionStatus => _adminSessionStatus;

  /// Most recent update snapshot, if any.
  UpdateCheckSnapshot? get snapshot => _snapshot;

  /// Timestamp of the last completed check (UTC).
  DateTime? get lastCheckedAt => _lastCheckedAt ?? _snapshot?.checkedAt;

  /// Whether a foreground or background check is currently running.
  bool get isChecking => _isChecking;

  /// Whether the active check was triggered in the background.
  bool get isBackgroundChecking => _isBackgroundChecking;

  /// Error message from the most recent failed check, if any.
  String? get errorMessage => _errorMessage;

  /// Active source filter (`null` means show all sources).
  UpdateSource? get sourceFilter => _sourceFilter;

  /// Whether only security updates are shown.
  bool get securityOnly => _securityOnly;

  /// Whether only updates requiring a restart are shown.
  bool get restartOnly => _restartOnly;

  /// Current search query filtering by name, package ID, or notes.
  String get searchQuery => _searchQuery;

  /// IDs of currently selected pending updates.
  Set<String> get selectedIds => Set<String>.unmodifiable(_selectedIds);

  /// Pending updates currently selected by the user.
  List<PendingUpdate> get selectedUpdates {
    final all = _snapshot?.updates ?? const <PendingUpdate>[];
    return all
        .where((update) => _selectedIds.contains(update.id))
        .toList(growable: false);
  }

  /// Whether an update installation or admin cleanup is currently running.
  bool get isInstalling => _isInstalling;

  /// Latest live progress emitted during update install or cleanup.
  UpdateInstallProgress? get installProgress => _installProgress;

  /// Live readable log lines from the active or most recent operation.
  List<String> get liveLogs => _liveLogs;

  /// Result of the most recent update installation run.
  UpdateInstallResult? get lastInstallResult => _lastInstallResult;

  /// Whether a failed/cancelled install can be retried.
  bool get canRetryInstall =>
      !_isInstalling &&
      _lastAttemptedUpdates.isNotEmpty &&
      _lastInstallResult != null &&
      !_lastInstallResult!.isSuccess;

  /// Whether the restart-needed banner should be visible.
  bool get showRestartBanner =>
      !_restartBannerDismissed &&
      ((_snapshot?.systemRebootRequired ?? false) ||
          (_lastInstallResult?.rebootRequired ?? false));

  /// Available post-update and deferred Prompt 14 admin cleanup options.
  List<PostUpdateCleanupOption> get cleanupOptions => _cleanupOptions;

  /// Selected cleanup option IDs.
  Set<String> get selectedCleanupIds =>
      Set<String>.unmodifiable(_selectedCleanupIds);

  /// Whether post-update cleanup options are being scanned.
  bool get isScanningCleanup => _isScanningCleanup;

  /// Whether post-update cleanup is currently executing.
  bool get isRunningCleanup => _isRunningCleanup;

  /// Whether the post-update / admin cleanup card is shown.
  bool get showCleanupPanel => _showCleanupPanel;

  /// Result of the most recent cleanup run.
  PostUpdateCleanupResult? get lastCleanupResult => _lastCleanupResult;

  /// Persisted update & cleanup history ordered newest-first.
  List<UpdateHistoryEntry> get history => _history;

  /// Updates matching all active filters and search query.
  List<PendingUpdate> get filteredUpdates {
    final all = _snapshot?.updates ?? const <PendingUpdate>[];
    return _applyFilters(all);
  }

  /// Pending System (APT), Snap, and Flatpak updates (excludes dev toolchains).
  List<PendingUpdate> get maintainUpdates {
    final all = _snapshot?.updates ?? const <PendingUpdate>[];
    return all
        .where((update) => update.source != UpdateSource.developer)
        .toList(growable: false);
  }

  /// Pending developer toolchain updates (only shown in Labs).
  List<PendingUpdate> get developerUpdates {
    final all = _snapshot?.updates ?? const <PendingUpdate>[];
    return all
        .where((update) => update.source == UpdateSource.developer)
        .toList(growable: false);
  }

  /// Maintain updates matching all active filters and search query.
  List<PendingUpdate> get filteredMaintainUpdates {
    return _applyFilters(maintainUpdates);
  }

  List<PendingUpdate> _applyFilters(List<PendingUpdate> updates) {
    final query = _searchQuery.trim().toLowerCase();
    return updates.where((update) {
      if (_sourceFilter != null && update.source != _sourceFilter) {
        return false;
      }
      if (_securityOnly && !update.isSecurity) {
        return false;
      }
      if (_restartOnly && !update.requiresRestart) {
        return false;
      }
      if (query.isNotEmpty) {
        final haystack =
            '${update.name} ${update.packageName} ${update.notes ?? ''}'
                .toLowerCase();
        if (!haystack.contains(query)) {
          return false;
        }
      }
      return true;
    }).toList(growable: false);
  }

  /// Loads cached results immediately and triggers a background check if stale.
  Future<void> initialize() async {
    if (_initialized || _disposed) {
      return;
    }
    _initialized = true;

    try {
      final cached = await _service.loadCachedSnapshot();
      final lastChecked = await _service.getLastCheckedAt();
      final history = await _service.loadHistory();
      if (_disposed) {
        return;
      }
      if (cached != null) {
        _snapshot = cached;
      }
      _lastCheckedAt = lastChecked ?? cached?.checkedAt;
      _history = history;
      _notify();
    } catch (_) {
      // Cache read failures are non-fatal; a background check will refresh.
    }

    if (enablePeriodicBackgroundChecks) {
      _backgroundTimer?.cancel();
      _backgroundTimer = Timer.periodic(backgroundCheckInterval, (_) {
        unawaited(checkInBackground());
      });
    }

    final last = _lastCheckedAt;
    final isStale = last == null ||
        _clock().toUtc().difference(last.toUtc()) >= backgroundCheckInterval;
    if (isStale) {
      unawaited(checkInBackground());
    }
  }

  /// Runs an on-demand update check.
  Future<void> checkNow() {
    return _runCheck(background: false);
  }

  /// Runs a silent background update check without blocking existing results.
  Future<void> checkInBackground() {
    return _runCheck(background: true);
  }

  Future<void> _runCheck({required bool background}) async {
    if (_disposed) {
      return;
    }
    if (_activeCheck != null) {
      if (!background && _isBackgroundChecking) {
        _isBackgroundChecking = false;
        _notify();
      }
      return _activeCheck;
    }

    _isChecking = true;
    _isBackgroundChecking = background;
    _errorMessage = null;
    _notify();

    final future = _performCheck();
    _activeCheck = future;
    try {
      await future;
    } finally {
      _activeCheck = null;
    }
  }

  Future<void> _performCheck() async {
    try {
      final result = await _service.checkForUpdates();
      if (_disposed) {
        return;
      }
      _snapshot = result;
      _lastCheckedAt = result.checkedAt;
      _errorMessage = null;
      final validIds = result.updates.map((u) => u.id).toSet();
      _selectedIds.removeWhere((id) => !validIds.contains(id));
      if (result.updates.isNotEmpty && _notificationService != null) {
        unawaited(
          _notificationService.notifyUpdatesReady(
            updateCount: result.updates.length,
            securityCount: result.securityCount,
          ),
        );
      }
    } catch (error) {
      if (_disposed) {
        return;
      }
      _errorMessage = 'Failed to check for updates: $error';
    } finally {
      if (!_disposed) {
        _isChecking = false;
        _isBackgroundChecking = false;
        _notify();
      }
    }
  }

  /// Updates the active source filter.
  void setSourceFilter(UpdateSource? source) {
    if (_sourceFilter == source) {
      return;
    }
    _sourceFilter = source;
    _notify();
  }

  /// Toggles filtering to security updates only.
  void setSecurityOnly(bool value) {
    if (_securityOnly == value) {
      return;
    }
    _securityOnly = value;
    _notify();
  }

  /// Toggles filtering to updates that require a restart.
  void setRestartOnly(bool value) {
    if (_restartOnly == value) {
      return;
    }
    _restartOnly = value;
    _notify();
  }

  /// Updates the text search query.
  void setSearchQuery(String query) {
    if (_searchQuery == query) {
      return;
    }
    _searchQuery = query;
    _notify();
  }

  /// Resets all active filters and search text.
  void clearFilters() {
    _sourceFilter = null;
    _securityOnly = false;
    _restartOnly = false;
    _searchQuery = '';
    _notify();
  }

  /// Toggles selection of a pending update by [updateId].
  void toggleSelection(String updateId) {
    if (_isInstalling || _isRunningCleanup) {
      return;
    }
    if (!_selectedIds.remove(updateId)) {
      _selectedIds.add(updateId);
    }
    _notify();
  }

  /// Selects all currently filtered updates.
  void selectAllFiltered() {
    if (_isInstalling || _isRunningCleanup) {
      return;
    }
    for (final update in filteredUpdates) {
      _selectedIds.add(update.id);
    }
    _notify();
  }

  /// Clears all selected updates.
  void clearSelection() {
    if (_selectedIds.isEmpty) {
      return;
    }
    _selectedIds.clear();
    _notify();
  }

  /// Installs currently selected updates.
  Future<void> installSelected() {
    return _install(selectedUpdates);
  }

  /// Installs all pending updates in the current snapshot.
  Future<void> installAll() {
    return _install(_snapshot?.updates ?? const <PendingUpdate>[]);
  }

  /// Installs all pending System, Snap, and Flatpak updates (excludes dev toolchains).
  Future<void> installAllMaintainUpdates() {
    return _install(maintainUpdates);
  }

  /// Installs all pending developer toolchain updates (Labs only).
  Future<void> installDeveloperToolchains() {
    return _install(developerUpdates);
  }

  /// Retries the most recent failed or cancelled update installation.
  Future<void> retryLastInstall() {
    return _install(_lastAttemptedUpdates);
  }

  Future<void> _install(List<PendingUpdate> targets) async {
    if (_disposed || _isInstalling || _isRunningCleanup || targets.isEmpty) {
      return;
    }

    _isInstalling = true;
    _lastAttemptedUpdates = List<PendingUpdate>.unmodifiable(targets);
    _lastInstallResult = null;
    _errorMessage = null;
    _liveLogs = const <String>[];
    _installProgress = UpdateInstallProgress(
      phase: UpdateInstallPhase.authenticating,
      stepLabel: 'Preparing ${targets.length} update(s)…',
      completedSteps: 0,
      totalSteps: targets.length,
    );
    _notify();

    try {
      final result = await _service.installUpdates(
        targets,
        onProgress: (progress) {
          if (_disposed) {
            return;
          }
          _installProgress = progress;
          _liveLogs = progress.logLines;
          _notify();
        },
      );
      if (_disposed) {
        return;
      }
      _lastInstallResult = result;
      _liveLogs = result.logs;
      for (final id in result.succeededIds) {
        _selectedIds.remove(id);
      }
      if (result.rebootRequired) {
        _restartBannerDismissed = false;
      }

      // Refresh cached snapshot & history after install.
      final updatedSnapshot = await _service.loadCachedSnapshot();
      if (updatedSnapshot != null) {
        _snapshot = updatedSnapshot;
      }
      _history = await _service.loadHistory();
      _notify();

      // After updates succeed (or partially succeed), scan for old versions
      // and leftover packages so we can offer post-update cleanup.
      if (result.succeededIds.isNotEmpty) {
        unawaited(scanPostUpdateCleanup());
      }
    } catch (error) {
      if (_disposed) {
        return;
      }
      _errorMessage = 'Update installation failed: $error';
      _notify();
    } finally {
      if (!_disposed) {
        _isInstalling = false;
        _notify();
      }
    }
  }

  /// Dismisses the restart-needed banner for the current session ("Restart later").
  void dismissRestartBanner() {
    if (_restartBannerDismissed) {
      return;
    }
    _restartBannerDismissed = true;
    _notify();
  }

  /// Triggers a system restart after explicit user confirmation.
  Future<void> requestRestart() async {
    try {
      await _service.requestSystemRestart();
    } catch (error) {
      _errorMessage = 'Unable to restart automatically: $error';
      _notify();
    }
  }

  /// Scans for post-update leftovers and Prompt 14 deferred admin cleanup items.
  Future<void> scanPostUpdateCleanup({bool openPanel = true}) async {
    if (_disposed || _isScanningCleanup) {
      return;
    }
    _isScanningCleanup = true;
    if (openPanel) {
      _showCleanupPanel = true;
    }
    _lastCleanupResult = null;
    _notify();

    try {
      final options = await _service.scanPostUpdateCleanup();
      if (_disposed) {
        return;
      }
      _cleanupOptions = options;
      _selectedCleanupIds
        ..clear()
        ..addAll(
          options
              .where((o) => !o.fromPrompt14 || o.itemCount > 0 || o.estimatedBytes > 0)
              .map((o) => o.id),
        );
    } catch (error) {
      if (_disposed) {
        return;
      }
      _errorMessage = 'Failed to scan post-update cleanup: $error';
    } finally {
      if (!_disposed) {
        _isScanningCleanup = false;
        _notify();
      }
    }
  }

  /// Toggles selection of a post-update or admin cleanup option.
  void toggleCleanupOption(String optionId) {
    if (_isRunningCleanup || _isInstalling) {
      return;
    }
    if (!_selectedCleanupIds.remove(optionId)) {
      _selectedCleanupIds.add(optionId);
    }
    _notify();
  }

  /// Executes the selected post-update / admin cleanup tasks.
  Future<void> runSelectedCleanup() async {
    if (_disposed || _isRunningCleanup || _isInstalling) {
      return;
    }
    final selected = _cleanupOptions
        .where((o) => _selectedCleanupIds.contains(o.id))
        .toList(growable: false);
    if (selected.isEmpty) {
      return;
    }

    _isRunningCleanup = true;
    _lastCleanupResult = null;
    _errorMessage = null;
    _liveLogs = const <String>[];
    _installProgress = UpdateInstallProgress(
      phase: UpdateInstallPhase.authenticating,
      stepLabel: 'Preparing ${selected.length} cleanup task(s)…',
      completedSteps: 0,
      totalSteps: selected.length,
    );
    _notify();

    try {
      final result = await _service.runPostUpdateCleanup(
        selected,
        onProgress: (progress) {
          if (_disposed) {
            return;
          }
          _installProgress = progress;
          _liveLogs = progress.logLines;
          _notify();
        },
      );
      if (_disposed) {
        return;
      }
      _lastCleanupResult = result;
      _liveLogs = result.logs;
      _history = await _service.loadHistory();
      // Refresh cleanup estimates after running.
      final refreshed = await _service.scanPostUpdateCleanup();
      if (!_disposed) {
        _cleanupOptions = refreshed;
      }
    } catch (error) {
      if (_disposed) {
        return;
      }
      _errorMessage = 'System cleanup failed: $error';
    } finally {
      if (!_disposed) {
        _isRunningCleanup = false;
        _notify();
      }
    }
  }

  /// Closes the post-update / admin cleanup card.
  void dismissCleanupPanel() {
    if (!_showCleanupPanel) {
      return;
    }
    _showCleanupPanel = false;
    _notify();
  }

  /// Reloads persisted update history.
  Future<void> refreshHistory() async {
    try {
      final items = await _service.loadHistory();
      if (_disposed) {
        return;
      }
      _history = items;
      _notify();
    } catch (_) {
      // Non-fatal.
    }
  }

  /// Immediately locks any active administrator maintenance session.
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
    _backgroundTimer?.cancel();
    _backgroundTimer = null;
    unawaited(_adminStatusSub?.cancel());
    super.dispose();
  }
}
