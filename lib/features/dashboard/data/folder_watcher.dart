import 'dart:async';
import 'dart:io';

import 'protected_location_filter.dart';

/// Tracks directory changes between incremental scans using OS file watches.
abstract interface class FolderWatcher {
  /// Whether the watcher is currently active for [watchedRootPath].
  bool get isWatching;

  /// Root directory currently being watched, if any.
  String? get watchedRootPath;

  /// Starts watching [rootPath] for filesystem changes.
  Future<void> startWatching(
    String rootPath, {
    ProtectedLocationFilter? protectedFilter,
  });

  /// Returns the set of dirty directories since the last call, or `null` if
  /// watching was not active or overflowed (requiring an mtime walk).
  Set<String>? takeDirtyDirectories();

  /// Stops watching and releases OS resources.
  Future<void> stop();
}

/// `dart:io` `Directory.watch` implementation of [FolderWatcher].
///
/// On Linux `inotify` is non-recursive, so this watcher attaches per-directory
/// watches up to [maxWatchedDirectories] (skipping protected locations) and
/// falls back to an mtime incremental walk if the tree exceeds the watch budget.
class LocalFolderWatcher implements FolderWatcher {
  /// Creates a [LocalFolderWatcher].
  LocalFolderWatcher({
    this.maxDirtyDirectories = 5000,
    this.maxWatchedDirectories = 1024,
  });

  /// Maximum dirty directory paths buffered before falling back to an mtime walk.
  final int maxDirtyDirectories;

  /// Maximum directory watches opened before falling back to an mtime walk.
  final int maxWatchedDirectories;

  final List<StreamSubscription<FileSystemEvent>> _subscriptions =
      <StreamSubscription<FileSystemEvent>>[];
  final Set<String> _watchedPaths = <String>{};
  String? _watchedRootPath;
  ProtectedLocationFilter? _protectedFilter;
  final Set<String> _dirtyDirs = <String>{};
  bool _hasOverflow = false;
  bool _isWatching = false;

  @override
  bool get isWatching => _isWatching && !_hasOverflow;

  @override
  String? get watchedRootPath => _watchedRootPath;

  @override
  Future<void> startWatching(
    String rootPath, {
    ProtectedLocationFilter? protectedFilter,
  }) async {
    final normalizedRoot = ProtectedLocationFilter.normalizePath(rootPath);
    if (_isWatching && _watchedRootPath == normalizedRoot && !_hasOverflow) {
      _protectedFilter = protectedFilter;
      return;
    }

    await stop();
    _watchedRootPath = normalizedRoot;
    _protectedFilter = protectedFilter;
    _dirtyDirs.clear();
    _hasOverflow = false;

    final rootDir = Directory(normalizedRoot);
    if (!await rootDir.exists()) {
      _hasOverflow = true;
      return;
    }

    final queue = <Directory>[rootDir];
    while (queue.isNotEmpty) {
      final current = queue.removeLast();
      final normalized = ProtectedLocationFilter.normalizePath(current.path);
      if (_protectedFilter?.isProtected(normalized) ?? false) {
        continue;
      }
      if (_watchedPaths.length >= maxWatchedDirectories) {
        _hasOverflow = true;
        await _cancelSubscriptions();
        return;
      }

      if (!_attachWatch(current, normalized)) {
        _hasOverflow = true;
        await _cancelSubscriptions();
        return;
      }

      try {
        await for (final entity in current.list(followLinks: false)) {
          if (entity is Directory) {
            final childPath = ProtectedLocationFilter.normalizePath(entity.path);
            if (!(_protectedFilter?.isProtected(childPath) ?? false)) {
              queue.add(entity);
            }
          }
        }
      } on FileSystemException {
        // Skip unreadable subdirectories without aborting watching.
      }
    }

    _isWatching = true;
  }

  bool _attachWatch(Directory dir, String normalizedPath) {
    if (_watchedPaths.contains(normalizedPath)) {
      return true;
    }
    try {
      final stream = dir.watch();
      final sub = stream.listen(
        _onEvent,
        onError: (_) {
          _hasOverflow = true;
          _dirtyDirs.clear();
        },
        cancelOnError: false,
      );
      _subscriptions.add(sub);
      _watchedPaths.add(normalizedPath);
      return true;
    } on FileSystemException {
      return false;
    }
  }

  void _onEvent(FileSystemEvent event) {
    if (_hasOverflow) {
      return;
    }
    final eventPath = ProtectedLocationFilter.normalizePath(event.path);
    if (_protectedFilter?.isProtected(eventPath) ?? false) {
      return;
    }

    final parent = _parentDirectory(eventPath);
    final dirToMark = parent.isEmpty ? (_watchedRootPath ?? eventPath) : parent;
    _dirtyDirs.add(dirToMark);

    if (event is FileSystemCreateEvent && event.isDirectory) {
      if (_watchedPaths.length < maxWatchedDirectories) {
        _attachWatch(Directory(eventPath), eventPath);
      } else {
        _hasOverflow = true;
        _dirtyDirs.clear();
        return;
      }
    }

    if (event is FileSystemMoveEvent && event.destination != null) {
      final destPath = ProtectedLocationFilter.normalizePath(event.destination!);
      if (!(_protectedFilter?.isProtected(destPath) ?? false)) {
        final destParent = _parentDirectory(destPath);
        _dirtyDirs.add(
          destParent.isEmpty ? (_watchedRootPath ?? destPath) : destParent,
        );
      }
    }

    if (_dirtyDirs.length > maxDirtyDirectories) {
      _hasOverflow = true;
      _dirtyDirs.clear();
    }
  }

  static String _parentDirectory(String path) {
    final idx = path.lastIndexOf('/');
    if (idx <= 0) {
      return idx == 0 ? '/' : '';
    }
    return path.substring(0, idx);
  }

  @override
  Set<String>? takeDirtyDirectories() {
    if (!_isWatching || _hasOverflow) {
      _hasOverflow = false;
      _dirtyDirs.clear();
      return null;
    }
    final snapshot = Set<String>.from(_dirtyDirs);
    _dirtyDirs.clear();
    return snapshot;
  }

  Future<void> _cancelSubscriptions() async {
    for (final sub in _subscriptions) {
      await sub.cancel();
    }
    _subscriptions.clear();
    _watchedPaths.clear();
    _isWatching = false;
  }

  @override
  Future<void> stop() async {
    await _cancelSubscriptions();
    _watchedRootPath = null;
    _dirtyDirs.clear();
    _hasOverflow = false;
  }
}
