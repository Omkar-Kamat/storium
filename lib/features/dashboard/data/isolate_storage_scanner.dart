import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import '../../../core/database/models/scan_cache_entry.dart';
import '../../../core/database/repositories/protected_locations_repository.dart';
import '../../../core/database/repositories/scan_cache_repository.dart';
import '../../../core/database/repositories/scan_snapshots_repository.dart';
import '../../../core/services/settings_service.dart';
import '../domain/file_categorizer.dart';
import '../domain/storage_scan_models.dart';
import '../domain/storage_scanner.dart';
import 'disk_space_provider.dart';
import 'folder_watcher.dart';
import 'protected_location_filter.dart';
import 'scan_checkpoint.dart';
import 'scan_snapshot_aggregator.dart';

/// Background isolate-based [StorageScanner] supporting incremental scans,
/// folder watching, pause/resume, mid-scan crash recovery, protected-location
/// filtering, and low-memory streaming persistence.
class IsolateStorageScanner implements StorageScanner {
  /// Creates an [IsolateStorageScanner].
  IsolateStorageScanner({
    required this.scanCacheRepository,
    required this.settingsService,
    this.scanSnapshotsRepository,
    this.protectedLocationsRepository,
    FolderWatcher? folderWatcher,
    this.diskSpaceProvider = const LinuxDiskSpaceProvider(),
    String? defaultRootPath,
  })  : folderWatcher = folderWatcher ?? LocalFolderWatcher(),
        _defaultRootPath =
            defaultRootPath ?? Platform.environment['HOME'] ?? '/';

  static const String _keyLastRoot = 'dashboard_last_scan_root';
  static const String _keyLastTotalBytes = 'dashboard_last_total_bytes';
  static const String _keyLastUsedBytes = 'dashboard_last_used_bytes';
  static const String _keyLastFreeBytes = 'dashboard_last_free_bytes';
  static const String _keyLastMountPath = 'dashboard_last_mount_path';
  static const String _keyLastScannedAt = 'dashboard_last_scanned_at';
  static const String _keyCheckpoint = 'dashboard_scan_checkpoint';

  static const int _pageSize = 5000;
  static const int _workerBatchSize = 1000;

  /// Repository used to persist and load cached file metadata.
  final ScanCacheRepository scanCacheRepository;

  /// Settings service used to cache volume stats, timestamps, and checkpoints.
  final SettingsService settingsService;

  /// Optional repository for lightweight daily category and folder snapshots.
  final ScanSnapshotsRepository? scanSnapshotsRepository;

  /// Optional repository for user-configured protected locations.
  final ProtectedLocationsRepository? protectedLocationsRepository;

  /// Watcher tracking dirty directories between incremental scans.
  final FolderWatcher folderWatcher;

  /// Provider used to query disk capacity and free space.
  final DiskSpaceProvider diskSpaceProvider;

  final String _defaultRootPath;

  @override
  Future<StorageScanSnapshot?> loadCachedSnapshot() async {
    final scannedAt = await settingsService.getDateTime(_keyLastScannedAt);
    if (scannedAt == null) {
      return null;
    }

    final rootPath =
        await settingsService.getString(_keyLastRoot) ?? _defaultRootPath;
    final totalBytes = await settingsService.getInt(_keyLastTotalBytes) ?? 0;
    final usedBytes = await settingsService.getInt(_keyLastUsedBytes) ?? 0;
    final freeBytes = await settingsService.getInt(_keyLastFreeBytes) ?? 0;
    final mountPath =
        await settingsService.getString(_keyLastMountPath) ?? rootPath;

    final accumulator = await _aggregateFromCachePaged(rootPath);
    return accumulator.build(
      volumeStats: DiskVolumeStats(
        totalBytes: totalBytes,
        usedBytes: usedBytes,
        freeBytes: freeBytes,
        mountPath: mountPath,
      ),
      scannedAt: scannedAt,
      isFromCache: true,
    );
  }

  @override
  Future<bool> hasInterruptedScan({String? rootPath}) async {
    final raw = await settingsService.getString(_keyCheckpoint);
    final checkpoint = ScanCheckpoint.tryParse(raw);
    if (checkpoint == null) {
      return false;
    }
    if (rootPath == null) {
      return true;
    }
    return ProtectedLocationFilter.normalizePath(checkpoint.rootPath) ==
        ProtectedLocationFilter.normalizePath(rootPath);
  }

  @override
  Future<void> clearInterruptedScan() async {
    await settingsService.remove(_keyCheckpoint);
  }

  @override
  StorageScanSession startScan({
    String? rootPath,
    bool forceFullRescan = false,
  }) {
    final targetRoot = rootPath ?? _defaultRootPath;
    return _IsolateScanSession(
      rootPath: targetRoot,
      forceFullRescan: forceFullRescan,
      scanCacheRepository: scanCacheRepository,
      settingsService: settingsService,
      scanSnapshotsRepository: scanSnapshotsRepository,
      protectedLocationsRepository: protectedLocationsRepository,
      folderWatcher: folderWatcher,
      diskSpaceProvider: diskSpaceProvider,
    );
  }

  /// Stops the background folder watcher and releases its OS resources.
  Future<void> dispose() => folderWatcher.stop();

  Future<StreamingSnapshotAccumulator> _aggregateFromCachePaged(
    String rootPath,
  ) async {
    final accumulator = StreamingSnapshotAccumulator(rootPath: rootPath);
    String? afterPath;
    while (true) {
      final page = await scanCacheRepository.getPageAfter(
        limit: _pageSize,
        afterPath: afterPath,
      );
      if (page.isEmpty) {
        break;
      }
      for (final entry in page) {
        accumulator.addEntry(entry);
      }
      if (page.length < _pageSize) {
        break;
      }
      afterPath = page.last.path;
    }
    return accumulator;
  }
}

class _IsolateScanSession implements StorageScanSession {
  _IsolateScanSession({
    required this.rootPath,
    required this.forceFullRescan,
    required this.scanCacheRepository,
    required this.settingsService,
    required this.scanSnapshotsRepository,
    required this.protectedLocationsRepository,
    required this.folderWatcher,
    required this.diskSpaceProvider,
  }) {
    _start();
  }

  final String rootPath;
  final bool forceFullRescan;
  final ScanCacheRepository scanCacheRepository;
  final SettingsService settingsService;
  final ScanSnapshotsRepository? scanSnapshotsRepository;
  final ProtectedLocationsRepository? protectedLocationsRepository;
  final FolderWatcher folderWatcher;
  final DiskSpaceProvider diskSpaceProvider;

  final StreamController<ScanProgress> _progressController =
      StreamController<ScanProgress>.broadcast();
  final Completer<StorageScanSnapshot> _resultCompleter =
      Completer<StorageScanSnapshot>();

  ReceivePort? _receivePort;
  SendPort? _workerControlPort;
  Isolate? _isolate;
  bool _cancelRequested = false;
  bool _pauseRequested = false;
  bool _isPaused = false;

  @override
  Stream<ScanProgress> get progress => _progressController.stream;

  @override
  Future<StorageScanSnapshot> get result => _resultCompleter.future;

  @override
  bool get isPaused => _isPaused;

  @override
  Future<void> pause() async {
    if (_cancelRequested || _isPaused) {
      return;
    }
    _pauseRequested = true;
    _workerControlPort?.send(_WorkerCommand.pause);
  }

  @override
  Future<void> resume() async {
    if (_cancelRequested) {
      return;
    }
    _pauseRequested = false;
    _workerControlPort?.send(_WorkerCommand.resume);
  }

  @override
  Future<void> cancel() async {
    _cancelRequested = true;
    _pauseRequested = false;
    _workerControlPort?.send(_WorkerCommand.cancel);
  }

  Future<void> _start() async {
    final receivePort = ReceivePort();
    _receivePort = receivePort;

    try {
      final volumeFuture = diskSpaceProvider.getVolumeStats(rootPath);
      final protectedFilter = await ProtectedLocationFilter.load(
        protectedLocationsRepository,
      );

      if (_cancelRequested) {
        await _clearCheckpoint();
        _completeCancelled();
        return;
      }

      final normalizedRoot = ProtectedLocationFilter.normalizePath(rootPath);
      ScanCheckpoint? checkpoint;
      if (forceFullRescan) {
        await _clearCheckpoint();
        await scanCacheRepository.clearAll();
      } else {
        final rawCheckpoint = await settingsService.getString(
          IsolateStorageScanner._keyCheckpoint,
        );
        final parsed = ScanCheckpoint.tryParse(rawCheckpoint);
        if (parsed != null &&
            ProtectedLocationFilter.normalizePath(parsed.rootPath) ==
                normalizedRoot) {
          checkpoint = parsed;
        }
      }

      final lastRoot = await settingsService.getString(
        IsolateStorageScanner._keyLastRoot,
      );
      final lastScannedAt = await settingsService.getDateTime(
        IsolateStorageScanner._keyLastScannedAt,
      );
      final hasPreviousScan =
          !forceFullRescan &&
          lastScannedAt != null &&
          lastRoot != null &&
          ProtectedLocationFilter.normalizePath(lastRoot) == normalizedRoot;

      Set<String>? dirtyDirs;
      var watchMode = false;
      if (hasPreviousScan &&
          checkpoint == null &&
          folderWatcher.isWatching &&
          folderWatcher.watchedRootPath == normalizedRoot) {
        dirtyDirs = folderWatcher.takeDirtyDirectories();
        if (dirtyDirs != null) {
          watchMode = true;
        }
      }

      // Fast path: folder watcher is active and reported zero changes.
      if (watchMode && dirtyDirs != null && dirtyDirs.isEmpty) {
        final volumeStats = await volumeFuture;
        final scannedAt = DateTime.now().toUtc();
        final snapshot = await _finalizeAndPersist(
          volumeStats: volumeStats,
          scannedAt: scannedAt,
          isIncremental: true,
          changedFilesCount: 0,
          protectedFilter: protectedFilter,
        );
        _emitProgress(
          ScanProgress(
            scannedFiles: snapshot.totalFiles,
            scannedBytes: snapshot.totalScannedBytes,
            currentPath: rootPath,
            isComplete: true,
            isIncremental: true,
          ),
        );
        if (!_resultCompleter.isCompleted) {
          _resultCompleter.complete(snapshot);
        }
        return;
      }

      // Load compact cached metadata (path -> (size, modifiedAtMs)) in pages
      // so incremental scans skip unchanged files without inflating RAM.
      final cachedMeta = <String, _CompactFileMeta>{};
      if (!forceFullRescan && (hasPreviousScan || checkpoint != null)) {
        await _loadCompactCachePaged(cachedMeta);
      }

      final initialPendingDirs = checkpoint != null
          ? checkpoint.pendingDirs
          : watchMode && dirtyDirs != null
              ? dirtyDirs.toList(growable: false)
              : <String>[rootPath];

      final isIncremental = !forceFullRescan && (hasPreviousScan || checkpoint != null);
      final startedAtUtc = checkpoint?.startedAtUtc ?? DateTime.now().toUtc();
      var changedFilesCount = checkpoint?.changedFilesCount ?? 0;

      // Serialize compact metadata into parallel typed lists for low-overhead
      // isolate transfer.
      final cachedPaths = cachedMeta.keys.toList(growable: false);
      final cachedSizes = List<int>.generate(
        cachedPaths.length,
        (i) => cachedMeta[cachedPaths[i]]!.sizeBytes,
        growable: false,
      );
      final cachedMtimes = List<int>.generate(
        cachedPaths.length,
        (i) => cachedMeta[cachedPaths[i]]!.modifiedAtMs,
        growable: false,
      );
      // Free main-isolate map if we're doing a watch-only scan or before worker
      // finishes; keep only if we need vanished-file cleanup.
      final trackGlobalVanished =
          !forceFullRescan &&
          hasPreviousScan &&
          checkpoint == null &&
          !watchMode;
      if (!trackGlobalVanished) {
        cachedMeta.clear();
      }

      _isolate = await Isolate.spawn<_ScanWorkerRequest>(
        _scanWorkerEntrypoint,
        _ScanWorkerRequest(
          replyPort: receivePort.sendPort,
          rootPath: rootPath,
          initialDirs: initialPendingDirs,
          protectedPaths: protectedFilter.paths,
          cachedPaths: cachedPaths,
          cachedSizes: cachedSizes,
          cachedMtimes: cachedMtimes,
          initialScannedFiles: checkpoint?.scannedFiles ?? 0,
          initialScannedBytes: checkpoint?.scannedBytes ?? 0,
          batchSize: IsolateStorageScanner._workerBatchSize,
          isWatchTargeted: watchMode,
        ),
        debugName: 'storage_scanner_worker',
      );

      await for (final message in receivePort) {
        if (message is SendPort) {
          _workerControlPort = message;
          if (_cancelRequested) {
            message.send(_WorkerCommand.cancel);
          } else if (_pauseRequested) {
            message.send(_WorkerCommand.pause);
          }
        } else if (message is _WorkerBatchMessage) {
          final nowUtc = DateTime.now().toUtc();
          if (message.upserts.isNotEmpty) {
            final entries = message.upserts
                .map(
                  (r) => ScanCacheEntry(
                    path: r.path,
                    sizeBytes: r.sizeBytes,
                    modifiedAt: DateTime.fromMillisecondsSinceEpoch(
                      r.modifiedAtMs,
                      isUtc: true,
                    ),
                    category: r.categoryKey,
                    scannedAt: nowUtc,
                  ),
                )
                .toList(growable: false);
            await scanCacheRepository.upsertBatch(entries);
            changedFilesCount += entries.length;
          }
          if (message.deletedPaths.isNotEmpty) {
            await scanCacheRepository.deleteByPaths(message.deletedPaths);
            changedFilesCount += message.deletedPaths.length;
          }
          if (trackGlobalVanished) {
            for (final seenPath in message.seenPaths) {
              cachedMeta.remove(seenPath);
            }
          }
          await _saveCheckpoint(
            ScanCheckpoint(
              rootPath: rootPath,
              pendingDirs: message.pendingDirs,
              scannedFiles: message.scannedFiles,
              scannedBytes: message.scannedBytes,
              changedFilesCount: changedFilesCount,
              isFullRescan: forceFullRescan,
              startedAtUtc: startedAtUtc,
            ),
          );
        } else if (message is _WorkerProgressMessage) {
          _emitProgress(
            ScanProgress(
              scannedFiles: message.scannedFiles,
              scannedBytes: message.scannedBytes,
              currentPath: message.currentPath,
              isPaused: _isPaused,
              isIncremental: isIncremental,
            ),
          );
        } else if (message is _WorkerPausedMessage) {
          _isPaused = true;
          await _saveCheckpoint(
            ScanCheckpoint(
              rootPath: rootPath,
              pendingDirs: message.pendingDirs,
              scannedFiles: message.scannedFiles,
              scannedBytes: message.scannedBytes,
              changedFilesCount: changedFilesCount,
              isFullRescan: forceFullRescan,
              startedAtUtc: startedAtUtc,
            ),
          );
          _emitProgress(
            ScanProgress(
              scannedFiles: message.scannedFiles,
              scannedBytes: message.scannedBytes,
              currentPath: message.currentPath,
              isPaused: true,
              isIncremental: isIncremental,
            ),
          );
        } else if (message is _WorkerResumedMessage) {
          _isPaused = false;
          _emitProgress(
            ScanProgress(
              scannedFiles: message.scannedFiles,
              scannedBytes: message.scannedBytes,
              currentPath: message.currentPath,
              isIncremental: isIncremental,
            ),
          );
        } else if (message is _WorkerCancelledMessage) {
          await _clearCheckpoint();
          _emitProgress(
            ScanProgress(
              scannedFiles: message.scannedFiles,
              scannedBytes: message.scannedBytes,
              currentPath: rootPath,
              isCancelled: true,
              isIncremental: isIncremental,
            ),
          );
          _completeCancelled();
          break;
        } else if (message is _WorkerCompletedMessage) {
          if (trackGlobalVanished && cachedMeta.isNotEmpty) {
            final vanished = cachedMeta.keys.toList(growable: false);
            cachedMeta.clear();
            for (var i = 0; i < vanished.length; i += 500) {
              final end = (i + 500).clamp(0, vanished.length);
              await scanCacheRepository.deleteByPaths(vanished.sublist(i, end));
            }
            changedFilesCount += vanished.length;
          }

          await _clearCheckpoint();
          final volumeStats = await volumeFuture;
          final scannedAt = DateTime.now().toUtc();

          final snapshot = await _finalizeAndPersist(
            volumeStats: volumeStats,
            scannedAt: scannedAt,
            isIncremental: isIncremental,
            changedFilesCount: changedFilesCount,
            protectedFilter: protectedFilter,
          );

          _emitProgress(
            ScanProgress(
              scannedFiles: snapshot.totalFiles,
              scannedBytes: snapshot.totalScannedBytes,
              currentPath: rootPath,
              isComplete: true,
              isIncremental: isIncremental,
            ),
          );
          if (!_resultCompleter.isCompleted) {
            _resultCompleter.complete(snapshot);
          }
          break;
        } else if (message is _WorkerErrorMessage) {
          if (!_resultCompleter.isCompleted) {
            _resultCompleter.completeError(
              FileSystemException(message.message, rootPath),
            );
          }
          break;
        }
      }
    } catch (error, stackTrace) {
      if (!_resultCompleter.isCompleted) {
        _resultCompleter.completeError(error, stackTrace);
      }
    } finally {
      _cleanup();
    }
  }

  Future<void> _loadCompactCachePaged(
    Map<String, _CompactFileMeta> target,
  ) async {
    String? afterPath;
    while (true) {
      final page = await scanCacheRepository.getPageAfter(
        limit: IsolateStorageScanner._pageSize,
        afterPath: afterPath,
      );
      if (page.isEmpty) {
        break;
      }
      for (final entry in page) {
        target[entry.path] = _CompactFileMeta(
          sizeBytes: entry.sizeBytes,
          modifiedAtMs: entry.modifiedAt.toUtc().millisecondsSinceEpoch,
        );
      }
      if (page.length < IsolateStorageScanner._pageSize) {
        break;
      }
      afterPath = page.last.path;
    }
  }

  Future<StorageScanSnapshot> _finalizeAndPersist({
    required DiskVolumeStats volumeStats,
    required DateTime scannedAt,
    required bool isIncremental,
    required int changedFilesCount,
    required ProtectedLocationFilter protectedFilter,
  }) async {
    final accumulator = StreamingSnapshotAccumulator(rootPath: rootPath);
    String? afterPath;
    while (true) {
      final page = await scanCacheRepository.getPageAfter(
        limit: IsolateStorageScanner._pageSize,
        afterPath: afterPath,
      );
      if (page.isEmpty) {
        break;
      }
      for (final entry in page) {
        accumulator.addEntry(entry);
      }
      if (page.length < IsolateStorageScanner._pageSize) {
        break;
      }
      afterPath = page.last.path;
    }

    await settingsService.setString(
      IsolateStorageScanner._keyLastRoot,
      rootPath,
    );
    await settingsService.setInt(
      IsolateStorageScanner._keyLastTotalBytes,
      volumeStats.totalBytes,
    );
    await settingsService.setInt(
      IsolateStorageScanner._keyLastUsedBytes,
      volumeStats.usedBytes,
    );
    await settingsService.setInt(
      IsolateStorageScanner._keyLastFreeBytes,
      volumeStats.freeBytes,
    );
    await settingsService.setString(
      IsolateStorageScanner._keyLastMountPath,
      volumeStats.mountPath,
    );
    await settingsService.setDateTime(
      IsolateStorageScanner._keyLastScannedAt,
      scannedAt,
    );

    if (scanSnapshotsRepository != null) {
      final dailySnapshots = accumulator.buildDailySnapshots(
        scannedAt: scannedAt,
      );
      for (final snap in dailySnapshots) {
        await scanSnapshotsRepository!.upsert(snap);
      }
    }

    // Start or refresh folder watching for future incremental scans.
    await folderWatcher.startWatching(
      rootPath,
      protectedFilter: protectedFilter,
    );

    return accumulator.build(
      volumeStats: volumeStats,
      scannedAt: scannedAt,
      isFromCache: false,
      isIncremental: isIncremental,
      changedFilesCount: changedFilesCount,
    );
  }

  Future<void> _saveCheckpoint(ScanCheckpoint checkpoint) async {
    await settingsService.setString(
      IsolateStorageScanner._keyCheckpoint,
      checkpoint.toJsonString(),
    );
  }

  Future<void> _clearCheckpoint() async {
    await settingsService.remove(IsolateStorageScanner._keyCheckpoint);
  }

  void _emitProgress(ScanProgress update) {
    if (!_progressController.isClosed) {
      _progressController.add(update);
    }
  }

  void _completeCancelled() {
    if (!_resultCompleter.isCompleted) {
      _resultCompleter.completeError(const ScanCancelledException());
    }
  }

  void _cleanup() {
    _receivePort?.close();
    _receivePort = null;
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    if (!_progressController.isClosed) {
      unawaited(_progressController.close());
    }
  }
}

class _CompactFileMeta {
  const _CompactFileMeta({
    required this.sizeBytes,
    required this.modifiedAtMs,
  });

  final int sizeBytes;
  final int modifiedAtMs;
}

enum _WorkerCommand { pause, resume, cancel }

class _ScanWorkerRequest {
  const _ScanWorkerRequest({
    required this.replyPort,
    required this.rootPath,
    required this.initialDirs,
    required this.protectedPaths,
    required this.cachedPaths,
    required this.cachedSizes,
    required this.cachedMtimes,
    required this.initialScannedFiles,
    required this.initialScannedBytes,
    required this.batchSize,
    required this.isWatchTargeted,
  });

  final SendPort replyPort;
  final String rootPath;
  final List<String> initialDirs;
  final List<String> protectedPaths;
  final List<String> cachedPaths;
  final List<int> cachedSizes;
  final List<int> cachedMtimes;
  final int initialScannedFiles;
  final int initialScannedBytes;
  final int batchSize;
  final bool isWatchTargeted;
}

class _ScannedFileRecord {
  const _ScannedFileRecord({
    required this.path,
    required this.sizeBytes,
    required this.modifiedAtMs,
    required this.categoryKey,
  });

  final String path;
  final int sizeBytes;
  final int modifiedAtMs;
  final String categoryKey;
}

class _WorkerBatchMessage {
  const _WorkerBatchMessage({
    required this.upserts,
    required this.deletedPaths,
    required this.seenPaths,
    required this.pendingDirs,
    required this.scannedFiles,
    required this.scannedBytes,
  });

  final List<_ScannedFileRecord> upserts;
  final List<String> deletedPaths;
  final List<String> seenPaths;
  final List<String> pendingDirs;
  final int scannedFiles;
  final int scannedBytes;
}

class _WorkerProgressMessage {
  const _WorkerProgressMessage({
    required this.scannedFiles,
    required this.scannedBytes,
    required this.currentPath,
  });

  final int scannedFiles;
  final int scannedBytes;
  final String currentPath;
}

class _WorkerPausedMessage {
  const _WorkerPausedMessage({
    required this.pendingDirs,
    required this.scannedFiles,
    required this.scannedBytes,
    required this.currentPath,
  });

  final List<String> pendingDirs;
  final int scannedFiles;
  final int scannedBytes;
  final String currentPath;
}

class _WorkerResumedMessage {
  const _WorkerResumedMessage({
    required this.scannedFiles,
    required this.scannedBytes,
    required this.currentPath,
  });

  final int scannedFiles;
  final int scannedBytes;
  final String currentPath;
}

class _WorkerCancelledMessage {
  const _WorkerCancelledMessage({
    required this.scannedFiles,
    required this.scannedBytes,
  });

  final int scannedFiles;
  final int scannedBytes;
}

class _WorkerCompletedMessage {
  const _WorkerCompletedMessage();
}

class _WorkerErrorMessage {
  const _WorkerErrorMessage(this.message);

  final String message;
}

Future<void> _scanWorkerEntrypoint(_ScanWorkerRequest request) async {
  final controlPort = ReceivePort();
  request.replyPort.send(controlPort.sendPort);

  var isCancelled = false;
  var isPaused = false;
  Completer<void>? pauseCompleter;

  final controlSub = controlPort.listen((message) {
    if (message == _WorkerCommand.cancel) {
      isCancelled = true;
      isPaused = false;
      pauseCompleter?.complete();
      pauseCompleter = null;
    } else if (message == _WorkerCommand.pause) {
      if (!isCancelled && !isPaused) {
        isPaused = true;
        pauseCompleter = Completer<void>();
      }
    } else if (message == _WorkerCommand.resume) {
      if (isPaused) {
        isPaused = false;
        pauseCompleter?.complete();
        pauseCompleter = null;
      }
    }
  });

  try {
    final rootDir = Directory(request.rootPath);
    if (!await rootDir.exists()) {
      request.replyPort.send(
        _WorkerErrorMessage(
          'Scan directory does not exist: ${request.rootPath}',
        ),
      );
      return;
    }

    final protectedFilter = ProtectedLocationFilter(request.protectedPaths);
    final cachedMeta = <String, _CompactFileMeta>{};
    for (var i = 0; i < request.cachedPaths.length; i++) {
      cachedMeta[request.cachedPaths[i]] = _CompactFileMeta(
        sizeBytes: request.cachedSizes[i],
        modifiedAtMs: request.cachedMtimes[i],
      );
    }

    // Group cached paths by parent directory for watch-targeted cleanup.
    final cachedByDir = <String, List<String>>{};
    final knownCachedDirs = <String>{};
    if (request.isWatchTargeted) {
      for (final path in request.cachedPaths) {
        final slash = path.lastIndexOf('/');
        final parent = slash <= 0 ? '/' : path.substring(0, slash);
        cachedByDir.putIfAbsent(parent, () => <String>[]).add(path);
        knownCachedDirs.add(parent);
      }
    }

    final queue = List<String>.from(request.initialDirs);
    var scannedFiles = request.initialScannedFiles;
    var scannedBytes = request.initialScannedBytes;
    var lastProgressReportMs = 0;
    var lastYieldMs = 0;
    final stopwatch = Stopwatch()..start();

    var upsertBatch = <_ScannedFileRecord>[];
    var deletedBatch = <String>[];
    var seenBatch = <String>[];

    void flushBatch(List<String> pendingDirsSnapshot) {
      if (upsertBatch.isEmpty &&
          deletedBatch.isEmpty &&
          seenBatch.isEmpty) {
        return;
      }
      request.replyPort.send(
        _WorkerBatchMessage(
          upserts: upsertBatch,
          deletedPaths: deletedBatch,
          seenPaths: seenBatch,
          pendingDirs: pendingDirsSnapshot,
          scannedFiles: scannedFiles,
          scannedBytes: scannedBytes,
        ),
      );
      upsertBatch = <_ScannedFileRecord>[];
      deletedBatch = <String>[];
      seenBatch = <String>[];
    }

    Future<bool> handlePauseOrCancel(String currentPath) async {
      if (isCancelled) {
        request.replyPort.send(
          _WorkerCancelledMessage(
            scannedFiles: scannedFiles,
            scannedBytes: scannedBytes,
          ),
        );
        return true;
      }
      if (isPaused) {
        final pendingSnapshot = <String>[...queue, currentPath];
        flushBatch(pendingSnapshot);
        request.replyPort.send(
          _WorkerPausedMessage(
            pendingDirs: pendingSnapshot,
            scannedFiles: scannedFiles,
            scannedBytes: scannedBytes,
            currentPath: currentPath,
          ),
        );
        await pauseCompleter?.future;
        if (isCancelled) {
          request.replyPort.send(
            _WorkerCancelledMessage(
              scannedFiles: scannedFiles,
              scannedBytes: scannedBytes,
            ),
          );
          return true;
        }
        request.replyPort.send(
          _WorkerResumedMessage(
            scannedFiles: scannedFiles,
            scannedBytes: scannedBytes,
            currentPath: currentPath,
          ),
        );
      }
      return false;
    }

    while (queue.isNotEmpty) {
      final currentDirPath = queue.removeLast();
      if (await handlePauseOrCancel(currentDirPath)) {
        return;
      }

      if (protectedFilter.isProtected(currentDirPath)) {
        continue;
      }

      final currentDir = Directory(currentDirPath);
      final normalizedDir = ProtectedLocationFilter.normalizePath(currentDirPath);
      final dirExists = await currentDir.exists();

      if (!dirExists) {
        if (request.isWatchTargeted) {
          final prefix = '$normalizedDir/';
          for (final cachedPath in request.cachedPaths) {
            if (cachedPath.startsWith(prefix)) {
              deletedBatch.add(cachedPath);
            }
          }
        }
        continue;
      }

      final seenInThisDir = request.isWatchTargeted ? <String>{} : null;

      try {
        await for (final entity in currentDir.list(followLinks: false)) {
          if (await handlePauseOrCancel(currentDirPath)) {
            return;
          }

          final entityPath = entity.path;
          if (protectedFilter.isProtected(entityPath)) {
            continue;
          }

          if (entity is Directory) {
            if (!request.isWatchTargeted ||
                !knownCachedDirs.contains(
                  ProtectedLocationFilter.normalizePath(entityPath),
                )) {
              queue.add(entityPath);
            }
          } else if (entity is File) {
            try {
              final stat = entity.statSync();
              if (stat.type != FileSystemEntityType.file) {
                continue;
              }
              final modifiedAtMs = stat.modified.toUtc().millisecondsSinceEpoch;
              final sizeBytes = stat.size;
              scannedFiles++;
              scannedBytes += sizeBytes;
              seenBatch.add(entityPath);
              seenInThisDir?.add(entityPath);

              final cached = cachedMeta[entityPath];
              final isUnchanged = cached != null &&
                  cached.sizeBytes == sizeBytes &&
                  cached.modifiedAtMs == modifiedAtMs;

              if (!isUnchanged) {
                final category = FileCategorizer.categorize(entityPath);
                upsertBatch.add(
                  _ScannedFileRecord(
                    path: entityPath,
                    sizeBytes: sizeBytes,
                    modifiedAtMs: modifiedAtMs,
                    categoryKey: category.storageKey,
                  ),
                );
              }

              if (upsertBatch.length + seenBatch.length >= request.batchSize) {
                flushBatch(<String>[...queue, currentDirPath]);
              }

              final elapsedMs = stopwatch.elapsedMilliseconds;
              if (elapsedMs - lastProgressReportMs >= 80 ||
                  scannedFiles % 250 == 0) {
                lastProgressReportMs = elapsedMs;
                request.replyPort.send(
                  _WorkerProgressMessage(
                    scannedFiles: scannedFiles,
                    scannedBytes: scannedBytes,
                    currentPath: currentDirPath,
                  ),
                );
                lastYieldMs = elapsedMs;
                await Future<void>.delayed(Duration.zero);
                if (await handlePauseOrCancel(currentDirPath)) {
                  return;
                }
              }
            } on FileSystemException {
              // Skip unreadable or vanished files without aborting the scan.
            }
          }
        }
      } on FileSystemException {
        // Skip unreadable directories (e.g., permission denied).
      }

      if (request.isWatchTargeted && seenInThisDir != null) {
        final previousInDir = cachedByDir[normalizedDir];
        if (previousInDir != null) {
          for (final oldPath in previousInDir) {
            if (!seenInThisDir.contains(oldPath)) {
              deletedBatch.add(oldPath);
            }
          }
        }
      }

      final elapsedMs = stopwatch.elapsedMilliseconds;
      if (elapsedMs - lastYieldMs >= 40) {
        lastYieldMs = elapsedMs;
        await Future<void>.delayed(Duration.zero);
      }
    }

    flushBatch(const <String>[]);
    request.replyPort.send(const _WorkerCompletedMessage());
  } catch (error) {
    request.replyPort.send(_WorkerErrorMessage(error.toString()));
  } finally {
    await controlSub.cancel();
    controlPort.close();
  }
}
