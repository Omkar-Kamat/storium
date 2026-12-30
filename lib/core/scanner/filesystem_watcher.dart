import 'dart:async';
import 'dart:collection';
import 'dart:io';

import '../services/protected_location_checker.dart';
import 'enumeration_models.dart';
import 'posix_lstat.dart';

/// Hint from an OS move/rename event (`FileSystemMoveEvent`).
class WatcherMoveHint {
  /// Creates a [WatcherMoveHint].
  const WatcherMoveHint({required this.fromPath, required this.toPath});

  /// Original path before move/rename.
  final String fromPath;

  /// Destination path after move/rename.
  final String toPath;
}

/// Result of starting a [FilesystemWatcher] on a root directory.
class WatcherStartResult {
  /// Creates a [WatcherStartResult].
  const WatcherStartResult({
    required this.attachedDirectories,
    required this.budgetExceeded,
    required this.rootMissing,
    this.reason,
  });

  /// Number of directories actively watched.
  final int attachedDirectories;

  /// Whether the directory watch budget was exceeded.
  final bool budgetExceeded;

  /// Whether the target root directory did not exist or was inaccessible.
  final bool rootMissing;

  /// Optional reason why full watch coverage was not achieved.
  final String? reason;
}

/// Snapshot of accumulated filesystem events drained from [FilesystemWatcher].
class WatcherEventBatch {
  /// Creates a [WatcherEventBatch].
  const WatcherEventBatch({
    required this.dirtyDirectories,
    required this.dirtyPaths,
    required this.moveHints,
    required this.needsReconciliation,
    this.reconciliationReason,
  });

  /// Empty batch with no changes and no reconciliation required.
  static const WatcherEventBatch empty = WatcherEventBatch(
    dirtyDirectories: <String>{},
    dirtyPaths: <String>{},
    moveHints: <WatcherMoveHint>[],
    needsReconciliation: false,
  );

  /// Parent directories where filesystem changes occurred.
  final Set<String> dirtyDirectories;

  /// Specific file or directory paths reported by OS events.
  final Set<String> dirtyPaths;

  /// OS-reported move/rename hints (must still be identity-validated).
  final List<WatcherMoveHint> moveHints;

  /// Whether missed events, overflow, watcher loss, or budget limits require
  /// tree reconciliation.
  final bool needsReconciliation;

  /// Optional diagnostic reason for [needsReconciliation].
  final String? reconciliationReason;

  /// Whether no changes and no reconciliation flags are present.
  bool get isEmpty =>
      dirtyDirectories.isEmpty &&
      dirtyPaths.isEmpty &&
      moveHints.isEmpty &&
      !needsReconciliation;
}

/// Pure-Dart interface for Linux filesystem notifications and overflow/loss
/// tracking (SCN-10).
abstract interface class FilesystemWatcher {
  /// Whether the watcher is currently active.
  bool get isWatching;

  /// Normalized root directory currently watched, if any.
  String? get watchedRootPath;

  /// Whether overflow, watcher loss, or budget limits require reconciliation.
  bool get needsReconciliation;

  /// Reason reconciliation is required, if any.
  String? get reconciliationReason;

  /// Number of directories currently watched.
  int get watchedDirectoryCount;

  /// Broadcast stream notified when events arrive or reconciliation is flagged.
  Stream<void> get changes;

  /// Starts watching [rootPath] and its non-protected subdirectories.
  Future<WatcherStartResult> startWatching(
    String rootPath, {
    List<String> protectedPaths = const <String>[],
    String? homeDirectoryPath,
    bool crossMountBoundaries = false,
  });

  /// Atomically returns and clears accumulated events and reconciliation flags.
  WatcherEventBatch drainEvents();

  /// Marks that reconciliation is required (e.g. changes during a scan).
  void markNeedsReconciliation(String reason);

  /// Stops watching and releases all OS watch descriptors.
  Future<void> stop();
}

/// Linux `inotify`-backed [FilesystemWatcher] using non-recursive
/// `Directory.watch(recursive: false)` per directory (SCN-10).
///
/// Enforces [ProtectedLocationChecker], avoids symlink loops and mount
/// boundaries, dynamically attaches watches to newly created subdirectories,
/// and flags [needsReconciliation] on watch budget overflow, event queue
/// overflow, or stream loss/errors.
class InotifyFilesystemWatcher implements FilesystemWatcher {
  /// Creates an [InotifyFilesystemWatcher].
  InotifyFilesystemWatcher({
    this.maxWatchedDirectories = 8192,
    this.maxDirtyPaths = 10000,
    this.maxDirtyDirectories = 5000,
  });

  /// Maximum directory watches opened before flagging [needsReconciliation].
  final int maxWatchedDirectories;

  /// Maximum buffered dirty file/dir paths before flagging overflow.
  final int maxDirtyPaths;

  /// Maximum buffered dirty directories before flagging overflow.
  final int maxDirtyDirectories;

  final Map<String, StreamSubscription<FileSystemEvent>> _subscriptions =
      <String, StreamSubscription<FileSystemEvent>>{};
  final Set<String> _dirtyDirectories = <String>{};
  final Set<String> _dirtyPaths = <String>{};
  final List<WatcherMoveHint> _moveHints = <WatcherMoveHint>[];
  final StreamController<void> _changesController =
      StreamController<void>.broadcast();

  String? _watchedRootPath;
  ProtectedLocationChecker? _checker;
  bool _crossMountBoundaries = false;
  int? _rootDeviceId;
  bool _isWatching = false;
  bool _isStopping = false;
  bool _needsReconciliation = false;
  bool _watchBudgetExhausted = false;
  String? _reconciliationReason;
  final Map<int, Set<int>> _visitedDirs = <int, Set<int>>{};

  @override
  bool get isWatching => _isWatching;

  @override
  String? get watchedRootPath => _watchedRootPath;

  @override
  bool get needsReconciliation => _needsReconciliation;

  @override
  String? get reconciliationReason => _reconciliationReason;

  @override
  int get watchedDirectoryCount => _subscriptions.length;

  @override
  Stream<void> get changes => _changesController.stream;

  @override
  Future<WatcherStartResult> startWatching(
    String rootPath, {
    List<String> protectedPaths = const <String>[],
    String? homeDirectoryPath,
    bool crossMountBoundaries = false,
  }) async {
    await stop();

    final normalizedRoot = _normalizePath(rootPath);
    _watchedRootPath = normalizedRoot;
    _crossMountBoundaries = crossMountBoundaries;
    _checker = ProtectedLocationChecker(
      protectedPaths,
      homeDirectoryPath: homeDirectoryPath,
    );

    final lstat = PosixLstat();
    try {
      final rootStat = lstat.lstat(normalizedRoot);
      if (rootStat == null || rootStat.kind != EnumeratedEntryKind.directory) {
        _needsReconciliation = true;
        _reconciliationReason = 'root_missing';
        return const WatcherStartResult(
          attachedDirectories: 0,
          budgetExceeded: false,
          rootMissing: true,
          reason: 'root_missing',
        );
      }

      _rootDeviceId = rootStat.deviceId;
      _isWatching = true;
      final effectiveCap = _effectiveWatchCap();
      final queue = Queue<String>()..add(normalizedRoot);
      var budgetExceeded = false;

      while (queue.isNotEmpty) {
        final dirPath = queue.removeFirst();
        if (_subscriptions.containsKey(dirPath)) {
          continue;
        }
        if (_subscriptions.length >= effectiveCap) {
          budgetExceeded = true;
          _flagReconciliation('watch_budget_exceeded');
          break;
        }

        final dirStat = lstat.lstat(dirPath);
        if (dirStat == null || dirStat.kind != EnumeratedEntryKind.directory) {
          continue;
        }
        if (!_crossMountBoundaries &&
            _rootDeviceId != null &&
            dirStat.deviceId != null &&
            dirStat.deviceId != _rootDeviceId) {
          continue;
        }
        if (!_markDirVisited(dirStat.deviceId, dirStat.inode)) {
          continue;
        }

        if (!_attachWatch(dirPath)) {
          _flagReconciliation('watch_attach_failed');
          break;
        }

        try {
          final children = Directory(dirPath).listSync(followLinks: false);
          for (final child in children) {
            if (child is! Directory) {
              continue;
            }
            final childPath = _normalizePath(child.path);
            if (_checker?.isProtected(
                  childPath,
                  operation: ProtectedOperation.scan,
                ) ??
                false) {
              continue;
            }
            queue.add(childPath);
          }
        } on FileSystemException {
          _flagReconciliation('directory_list_error');
        }
      }

      return WatcherStartResult(
        attachedDirectories: _subscriptions.length,
        budgetExceeded: budgetExceeded,
        rootMissing: false,
        reason: _reconciliationReason,
      );
    } finally {
      lstat.dispose();
    }
  }

  @override
  WatcherEventBatch drainEvents() {
    final effectiveNeedsReconciliation =
        _needsReconciliation || _watchBudgetExhausted;
    if (_dirtyDirectories.isEmpty &&
        _dirtyPaths.isEmpty &&
        _moveHints.isEmpty &&
        !effectiveNeedsReconciliation) {
      return WatcherEventBatch.empty;
    }

    final batch = WatcherEventBatch(
      dirtyDirectories: Set<String>.from(_dirtyDirectories),
      dirtyPaths: Set<String>.from(_dirtyPaths),
      moveHints: List<WatcherMoveHint>.from(_moveHints),
      needsReconciliation: effectiveNeedsReconciliation,
      reconciliationReason:
          _reconciliationReason ??
          (_watchBudgetExhausted ? 'watch_budget_exceeded' : null),
    );

    _dirtyDirectories.clear();
    _dirtyPaths.clear();
    _moveHints.clear();
    _needsReconciliation = _watchBudgetExhausted;
    _reconciliationReason =
        _watchBudgetExhausted ? 'watch_budget_exceeded' : null;

    return batch;
  }

  @override
  void markNeedsReconciliation(String reason) {
    _flagReconciliation(reason);
    _notifyChanges();
  }

  @override
  Future<void> stop() async {
    _isStopping = true;
    _isWatching = false;
    final subs = _subscriptions.values.toList(growable: false);
    _subscriptions.clear();
    for (final sub in subs) {
      await sub.cancel();
    }
    _dirtyDirectories.clear();
    _dirtyPaths.clear();
    _moveHints.clear();
    _visitedDirs.clear();
    _needsReconciliation = false;
    _watchBudgetExhausted = false;
    _reconciliationReason = null;
    _reconciliationReason = null;
    _watchedRootPath = null;
    _rootDeviceId = null;
    _isStopping = false;
  }

  bool _attachWatch(String dirPath) {
    if (_subscriptions.containsKey(dirPath)) {
      return true;
    }
    try {
      final stream = Directory(dirPath).watch();
      // Subscription is stored in _subscriptions[dirPath] and cancelled in stop()
      // or on deletion.
      // ignore: cancel_subscriptions
      late final StreamSubscription<FileSystemEvent> sub;
      sub = stream.listen(
        (event) => _handleEvent(dirPath, event),
        onError: (Object error, StackTrace stackTrace) {
          _subscriptions.remove(dirPath);
          _flagReconciliation('watcher_error: $error');
          _notifyChanges();
        },
        onDone: () {
          final wasTracked = _subscriptions.remove(dirPath) != null;
          if (!_isStopping && wasTracked) {
            if (!Directory(dirPath).existsSync()) {
              _dirtyPaths.add(dirPath);
              final parent = _parentPath(dirPath);
              if (parent.isNotEmpty) {
                _dirtyDirectories.add(parent);
              }
              if (dirPath == _watchedRootPath) {
                _flagReconciliation('root_deleted');
              }
            } else {
              _flagReconciliation('watcher_stream_closed');
            }
            _notifyChanges();
          }
        },
        cancelOnError: false,
      );
      _subscriptions[dirPath] = sub;
      return true;
    } on FileSystemException {
      return false;
    }
  }

  void _handleEvent(String watchedDir, FileSystemEvent event) {
    if (_isStopping) {
      return;
    }
    final eventPath = _normalizePath(event.path);
    if (_checker?.isProtected(eventPath, operation: ProtectedOperation.scan) ??
        false) {
      return;
    }

    _dirtyDirectories.add(watchedDir);
    _dirtyPaths.add(eventPath);

    if (event is FileSystemMoveEvent) {
      final dest = event.destination;
      if (dest != null && dest.isNotEmpty) {
        final normalizedDest = _normalizePath(dest);
        if (!(_checker?.isProtected(
              normalizedDest,
              operation: ProtectedOperation.scan,
            ) ??
            false)) {
          _dirtyPaths.add(normalizedDest);
          final destParent = _parentPath(normalizedDest);
          if (destParent.isNotEmpty) {
            _dirtyDirectories.add(destParent);
          }
          _moveHints.add(
            WatcherMoveHint(fromPath: eventPath, toPath: normalizedDest),
          );
          if (event.isDirectory) {
            _attachSubtreeLater(normalizedDest);
          }
        }
      }
    } else if (event is FileSystemCreateEvent) {
      if (event.isDirectory) {
        _dirtyDirectories.add(eventPath);
        _attachSubtreeLater(eventPath);
      }
    } else if (event is FileSystemDeleteEvent) {
      final sub = _subscriptions.remove(eventPath);
      if (sub != null) {
        unawaited(sub.cancel());
      }
      if (eventPath == _watchedRootPath) {
        _flagReconciliation('root_deleted');
      }
    }

    if (_dirtyPaths.length >= maxDirtyPaths ||
        _dirtyDirectories.length >= maxDirtyDirectories) {
      _flagReconciliation('dirty_queue_overflow');
    }

    _notifyChanges();
  }

  void _attachSubtreeLater(String dirPath) {
    if (_isStopping || !_isWatching) {
      return;
    }
    final cap = _effectiveWatchCap();
    final lstat = PosixLstat();
    try {
      final queue = Queue<String>()..add(dirPath);
      while (queue.isNotEmpty) {
        final current = queue.removeFirst();
        if (_subscriptions.containsKey(current)) {
          continue;
        }
        if (_subscriptions.length >= cap) {
          _flagReconciliation('watch_budget_exceeded');
          break;
        }
        if (_checker?.isProtected(
              current,
              operation: ProtectedOperation.scan,
            ) ??
            false) {
          continue;
        }
        final stat = lstat.lstat(current);
        if (stat == null || stat.kind != EnumeratedEntryKind.directory) {
          continue;
        }
        if (!_crossMountBoundaries &&
            _rootDeviceId != null &&
            stat.deviceId != null &&
            stat.deviceId != _rootDeviceId) {
          continue;
        }
        if (!_markDirVisited(stat.deviceId, stat.inode)) {
          continue;
        }
        if (!_attachWatch(current)) {
          _flagReconciliation('watch_attach_failed');
          break;
        }
        _dirtyDirectories.add(current);

        try {
          final children = Directory(current).listSync(followLinks: false);
          for (final child in children) {
            final childPath = _normalizePath(child.path);
            if (_checker?.isProtected(
                  childPath,
                  operation: ProtectedOperation.scan,
                ) ??
                false) {
              continue;
            }
            _dirtyPaths.add(childPath);
            if (child is Directory) {
              queue.add(childPath);
            }
          }
        } on FileSystemException {
          _flagReconciliation('directory_list_error');
        }
      }
    } finally {
      lstat.dispose();
    }
  }

  int _effectiveWatchCap() {
    try {
      final file = File('/proc/sys/fs/inotify/max_user_watches');
      if (file.existsSync()) {
        final parsed = int.tryParse(file.readAsStringSync().trim());
        if (parsed != null && parsed > 64) {
          final half = parsed ~/ 2;
          return half < maxWatchedDirectories ? half : maxWatchedDirectories;
        }
      }
    } catch (_) {
      // Fall back to configured maxWatchedDirectories.
    }
    return maxWatchedDirectories;
  }

  bool _markDirVisited(int? deviceId, int? inode) {
    if (deviceId == null || inode == null) {
      return true;
    }
    return _visitedDirs.putIfAbsent(deviceId, () => <int>{}).add(inode);
  }

  void _flagReconciliation(String reason) {
    if (reason == 'watch_budget_exceeded' || reason == 'watch_attach_failed') {
      _watchBudgetExhausted = true;
    }
    _needsReconciliation = true;
    _reconciliationReason ??= reason;
  }

  void _notifyChanges() {
    if (!_changesController.isClosed) {
      _changesController.add(null);
    }
  }

  static String _normalizePath(String path) {
    if (path.length > 1 && path.endsWith('/')) {
      return path.substring(0, path.length - 1);
    }
    return path;
  }

  static String _parentPath(String path) {
    if (path == '/' || path.isEmpty) {
      return '';
    }
    final idx = path.lastIndexOf('/');
    if (idx < 0) {
      return '';
    }
    if (idx == 0) {
      return '/';
    }
    return path.substring(0, idx);
  }
}
