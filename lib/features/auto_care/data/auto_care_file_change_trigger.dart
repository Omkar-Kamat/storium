import 'dart:async';

import '../../../core/scanner/filesystem_watcher.dart';

/// Callback invoked when relevant file changes require incremental indexing.
typedef IndexRefreshCallback = Future<void> Function(
  Set<String> dirtyDirectories,
  bool needsReconciliation,
);

/// Callback invoked to refresh recommendations after relevant file changes.
typedef RecommendationsRefreshCallback = Future<void> Function();

/// Debounced pure-Dart coordinator that listens to [FilesystemWatcher]
/// changes, filters out internal/irrelevant paths, and triggers incremental
/// indexing and recommendation refreshes (`AUT-03`).
class AutoCareFileChangeTrigger {
  /// Creates an [AutoCareFileChangeTrigger].
  AutoCareFileChangeTrigger({
    required this.watcher,
    this.onRefreshIndex,
    this.onRefreshRecommendations,
    this.shouldSuppressRefresh,
    this.debounceDuration = const Duration(seconds: 3),
    this.minCooldown = const Duration(seconds: 15),
    DateTime Function()? clock,
  }) : _clock = clock ?? _defaultUtcClock;

  /// Active filesystem watcher supplying OS change notifications.
  final FilesystemWatcher watcher;

  /// Callback to trigger incremental indexing for dirty directories.
  final IndexRefreshCallback? onRefreshIndex;

  /// Callback to refresh Attention Feed recommendations.
  final RecommendationsRefreshCallback? onRefreshRecommendations;

  /// Optional predicate returning `true` when background refresh should be
  /// suppressed (e.g. Auto Care paused or high system load).
  final Future<bool> Function()? shouldSuppressRefresh;

  /// Debounce window before draining and processing watcher events.
  final Duration debounceDuration;

  /// Minimum cooldown between consecutive triggered refreshes.
  final Duration minCooldown;

  final DateTime Function() _clock;
  StreamSubscription<void>? _subscription;
  Timer? _debounceTimer;
  DateTime? _lastTriggeredAt;
  bool _isRunning = false;
  bool _disposed = false;

  /// Number of refreshes triggered during this session (useful for diagnostics).
  int get triggerCount => _triggerCount;
  int _triggerCount = 0;

  static DateTime _defaultUtcClock() => DateTime.now().toUtc();

  /// Starts listening to [watcher.changes]. Safe to call multiple times.
  void start() {
    if (_disposed || _subscription != null) {
      return;
    }
    _subscription = watcher.changes.listen((_) {
      _scheduleDebouncedCheck();
    });
  }

  void _scheduleDebouncedCheck() {
    if (_disposed) {
      return;
    }
    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounceDuration, () {
      unawaited(processPendingChanges());
    });
  }

  /// Drains pending watcher events and triggers indexing + recommendations
  /// if any relevant file changes occurred. Returns `true` if triggered.
  Future<bool> processPendingChanges({bool ignoreCooldown = false}) async {
    if (_disposed || _isRunning) {
      return false;
    }

    final batch = watcher.drainEvents();
    if (batch.isEmpty) {
      return false;
    }

    final relevantDirs = <String>{
      for (final dir in batch.dirtyDirectories)
        if (isRelevantPath(dir)) dir,
    };
    final hasRelevantPaths = batch.dirtyPaths.any(isRelevantPath) ||
        batch.moveHints.any(
          (m) => isRelevantPath(m.fromPath) || isRelevantPath(m.toPath),
        );

    if (!batch.needsReconciliation &&
        relevantDirs.isEmpty &&
        !hasRelevantPaths) {
      return false;
    }

    if (shouldSuppressRefresh != null && await shouldSuppressRefresh!()) {
      return false;
    }

    final now = _clock().toUtc();
    if (!ignoreCooldown &&
        _lastTriggeredAt != null &&
        now.difference(_lastTriggeredAt!) < minCooldown) {
      return false;
    }

    _isRunning = true;
    try {
      _lastTriggeredAt = now;
      if (onRefreshIndex != null) {
        await onRefreshIndex!(relevantDirs, batch.needsReconciliation);
      }
      if (onRefreshRecommendations != null) {
        await onRefreshRecommendations!();
      }
      _triggerCount++;
      return true;
    } finally {
      _isRunning = false;
    }
  }

  /// Returns `true` if [rawPath] is a user-relevant path that should trigger
  /// indexing/recommendation updates (excluding internal DB/WAL, Recovery, and
  /// VCS internals).
  static bool isRelevantPath(String rawPath) {
    final normalized = rawPath.replaceAll('\\', '/').toLowerCase();
    if (normalized.isEmpty) {
      return false;
    }
    if (normalized.contains('/.git/') ||
        normalized.endsWith('/.git') ||
        normalized.endsWith('/storium') ||
        normalized.contains('/storium/') ||
        normalized.contains('/storium_holding/') ||
        normalized.endsWith('/storium.db') ||
        normalized.endsWith('/storage_keeper') ||
        normalized.contains('/storage_keeper/') ||
        normalized.contains('/storage_keeper_holding/') ||
        normalized.endsWith('.db-wal') ||
        normalized.endsWith('.db-shm') ||
        normalized.endsWith('.db-journal') ||
        normalized.endsWith('/storage_keeper.db') ||
        normalized.startsWith('/proc/') ||
        normalized.startsWith('/sys/') ||
        normalized.startsWith('/dev/')) {
      return false;
    }
    return true;
  }

  /// Stops listening and cancels any pending debounce timer.
  Future<void> dispose() async {
    _disposed = true;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    await _subscription?.cancel();
    _subscription = null;
  }
}
