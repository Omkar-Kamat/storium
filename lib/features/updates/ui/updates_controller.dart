import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';
import 'package:storage_keeper/features/updates/domain/update_service.dart';

/// View-model coordinating cached update hydration, background checks, and filters.
class UpdatesController extends ChangeNotifier {
  /// Creates an [UpdatesController] backed by [service].
  UpdatesController({
    required this._service,
    this.backgroundCheckInterval = const Duration(minutes: 30),
    this.enablePeriodicBackgroundChecks = true,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final UpdateService _service;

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

  Timer? _backgroundTimer;
  Future<void>? _activeCheck;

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

  /// Updates matching all active filters and search query.
  List<PendingUpdate> get filteredUpdates {
    final all = _snapshot?.updates ?? const <PendingUpdate>[];
    final query = _searchQuery.trim().toLowerCase();
    return all.where((update) {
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
      if (_disposed) {
        return;
      }
      if (cached != null) {
        _snapshot = cached;
      }
      _lastCheckedAt = lastChecked ?? cached?.checkedAt;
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
    super.dispose();
  }
}
