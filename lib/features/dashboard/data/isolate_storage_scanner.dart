import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import '../../../core/database/models/scan_cache_entry.dart';
import '../../../core/database/repositories/scan_cache_repository.dart';
import '../../../core/services/settings_service.dart';
import '../domain/file_categorizer.dart';
import '../domain/storage_scan_models.dart';
import '../domain/storage_scanner.dart';
import 'disk_space_provider.dart';
import 'scan_snapshot_aggregator.dart';

/// Background isolate-based [StorageScanner] with SQLite caching.
class IsolateStorageScanner implements StorageScanner {
  /// Creates an [IsolateStorageScanner].
  IsolateStorageScanner({
    required this.scanCacheRepository,
    required this.settingsService,
    this.diskSpaceProvider = const LinuxDiskSpaceProvider(),
    String? defaultRootPath,
  }) : _defaultRootPath =
           defaultRootPath ?? Platform.environment['HOME'] ?? '/';

  static const String _keyLastRoot = 'dashboard_last_scan_root';
  static const String _keyLastTotalBytes = 'dashboard_last_total_bytes';
  static const String _keyLastUsedBytes = 'dashboard_last_used_bytes';
  static const String _keyLastFreeBytes = 'dashboard_last_free_bytes';
  static const String _keyLastMountPath = 'dashboard_last_mount_path';
  static const String _keyLastScannedAt = 'dashboard_last_scanned_at';

  /// Repository used to persist and load cached file metadata.
  final ScanCacheRepository scanCacheRepository;

  /// Settings service used to cache volume stats and scan timestamps.
  final SettingsService settingsService;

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

    final entries = await scanCacheRepository.getAll();
    return ScanSnapshotAggregator.aggregate(
      entries: entries,
      volumeStats: DiskVolumeStats(
        totalBytes: totalBytes,
        usedBytes: usedBytes,
        freeBytes: freeBytes,
        mountPath: mountPath,
      ),
      rootPath: rootPath,
      scannedAt: scannedAt,
      isFromCache: true,
    );
  }

  @override
  StorageScanSession startScan({String? rootPath}) {
    final targetRoot = rootPath ?? _defaultRootPath;
    return _IsolateScanSession(
      rootPath: targetRoot,
      scanCacheRepository: scanCacheRepository,
      settingsService: settingsService,
      diskSpaceProvider: diskSpaceProvider,
    );
  }
}

class _IsolateScanSession implements StorageScanSession {
  _IsolateScanSession({
    required this.rootPath,
    required this.scanCacheRepository,
    required this.settingsService,
    required this.diskSpaceProvider,
  }) {
    _start();
  }

  final String rootPath;
  final ScanCacheRepository scanCacheRepository;
  final SettingsService settingsService;
  final DiskSpaceProvider diskSpaceProvider;

  final StreamController<ScanProgress> _progressController =
      StreamController<ScanProgress>.broadcast();
  final Completer<StorageScanSnapshot> _resultCompleter =
      Completer<StorageScanSnapshot>();

  ReceivePort? _receivePort;
  SendPort? _workerCancelPort;
  Isolate? _isolate;
  bool _cancelRequested = false;

  @override
  Stream<ScanProgress> get progress => _progressController.stream;

  @override
  Future<StorageScanSnapshot> get result => _resultCompleter.future;

  @override
  Future<void> cancel() async {
    _cancelRequested = true;
    _workerCancelPort?.send(true);
  }

  Future<void> _start() async {
    final receivePort = ReceivePort();
    _receivePort = receivePort;

    try {
      final volumeFuture = diskSpaceProvider.getVolumeStats(rootPath);
      _isolate = await Isolate.spawn<_ScanWorkerRequest>(
        _scanWorkerEntrypoint,
        _ScanWorkerRequest(
          replyPort: receivePort.sendPort,
          rootPath: rootPath,
        ),
        debugName: 'storage_scanner_worker',
      );

      await for (final message in receivePort) {
        if (message is SendPort) {
          _workerCancelPort = message;
          if (_cancelRequested) {
            message.send(true);
          }
        } else if (message is _WorkerProgressMessage) {
          if (!_progressController.isClosed) {
            _progressController.add(
              ScanProgress(
                scannedFiles: message.scannedFiles,
                scannedBytes: message.scannedBytes,
                currentPath: message.currentPath,
              ),
            );
          }
        } else if (message is _WorkerCancelledMessage) {
          if (!_progressController.isClosed) {
            _progressController.add(
              ScanProgress(
                scannedFiles: message.scannedFiles,
                scannedBytes: message.scannedBytes,
                currentPath: rootPath,
                isCancelled: true,
              ),
            );
          }
          if (!_resultCompleter.isCompleted) {
            _resultCompleter.completeError(const ScanCancelledException());
          }
          break;
        } else if (message is _WorkerCompletedMessage) {
          final volumeStats = await volumeFuture;
          final scannedAt = DateTime.now().toUtc();
          final entries = message.records
              .map(
                (record) => ScanCacheEntry(
                  path: record.path,
                  sizeBytes: record.sizeBytes,
                  modifiedAt: DateTime.fromMillisecondsSinceEpoch(
                    record.modifiedAtMs,
                    isUtc: true,
                  ),
                  category: record.categoryKey,
                  scannedAt: scannedAt,
                ),
              )
              .toList(growable: false);

          await _persistResults(
            entries: entries,
            volumeStats: volumeStats,
            scannedAt: scannedAt,
          );

          final snapshot = ScanSnapshotAggregator.aggregate(
            entries: entries,
            volumeStats: volumeStats,
            rootPath: rootPath,
            scannedAt: scannedAt,
            isFromCache: false,
          );

          if (!_progressController.isClosed) {
            _progressController.add(
              ScanProgress(
                scannedFiles: snapshot.totalFiles,
                scannedBytes: snapshot.totalScannedBytes,
                currentPath: rootPath,
                isComplete: true,
              ),
            );
          }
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

  Future<void> _persistResults({
    required List<ScanCacheEntry> entries,
    required DiskVolumeStats volumeStats,
    required DateTime scannedAt,
  }) async {
    await scanCacheRepository.clearAll();
    await scanCacheRepository.upsertBatch(entries);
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

class _ScanWorkerRequest {
  const _ScanWorkerRequest({
    required this.replyPort,
    required this.rootPath,
  });

  final SendPort replyPort;
  final String rootPath;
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

class _WorkerCancelledMessage {
  const _WorkerCancelledMessage({
    required this.scannedFiles,
    required this.scannedBytes,
  });

  final int scannedFiles;
  final int scannedBytes;
}

class _WorkerCompletedMessage {
  const _WorkerCompletedMessage(this.records);

  final List<_ScannedFileRecord> records;
}

class _WorkerErrorMessage {
  const _WorkerErrorMessage(this.message);

  final String message;
}

const Set<String> _excludedSystemDirs = <String>{
  '/proc',
  '/sys',
  '/dev',
  '/run',
};

Future<void> _scanWorkerEntrypoint(_ScanWorkerRequest request) async {
  final cancelPort = ReceivePort();
  request.replyPort.send(cancelPort.sendPort);

  var isCancelled = false;
  final cancelSub = cancelPort.listen((_) {
    isCancelled = true;
  });

  try {
    final rootDir = Directory(request.rootPath);
    if (!await rootDir.exists()) {
      request.replyPort.send(
        _WorkerErrorMessage('Scan directory does not exist: ${request.rootPath}'),
      );
      return;
    }

    final records = <_ScannedFileRecord>[];
    final queue = <Directory>[rootDir];
    var scannedFiles = 0;
    var scannedBytes = 0;
    var lastProgressReportMs = 0;
    var lastYieldMs = 0;
    final stopwatch = Stopwatch()..start();

    while (queue.isNotEmpty) {
      if (isCancelled) {
        request.replyPort.send(
          _WorkerCancelledMessage(
            scannedFiles: scannedFiles,
            scannedBytes: scannedBytes,
          ),
        );
        return;
      }

      final currentDir = queue.removeLast();
      if (_excludedSystemDirs.contains(currentDir.path)) {
        continue;
      }

      try {
        for (final entity in currentDir.listSync(
          followLinks: false,
        )) {
          if (isCancelled) {
            request.replyPort.send(
              _WorkerCancelledMessage(
                scannedFiles: scannedFiles,
                scannedBytes: scannedBytes,
              ),
            );
            return;
          }

          if (entity is Directory) {
            if (!_excludedSystemDirs.contains(entity.path)) {
              queue.add(entity);
            }
          } else if (entity is File) {
            try {
              final stat = entity.statSync();
              if (stat.type != FileSystemEntityType.file) {
                continue;
              }
              final category = FileCategorizer.categorize(entity.path);
              records.add(
                _ScannedFileRecord(
                  path: entity.path,
                  sizeBytes: stat.size,
                  modifiedAtMs: stat.modified.toUtc().millisecondsSinceEpoch,
                  categoryKey: category.storageKey,
                ),
              );
              scannedFiles++;
              scannedBytes += stat.size;

              final elapsedMs = stopwatch.elapsedMilliseconds;
              if (elapsedMs - lastProgressReportMs >= 80 ||
                  scannedFiles % 150 == 0) {
                lastProgressReportMs = elapsedMs;
                request.replyPort.send(
                  _WorkerProgressMessage(
                    scannedFiles: scannedFiles,
                    scannedBytes: scannedBytes,
                    currentPath: currentDir.path,
                  ),
                );
                // Yield after progress so cooperative cancel() calls are seen promptly.
                lastYieldMs = elapsedMs;
                await Future<void>.delayed(Duration.zero);
                if (isCancelled) {
                  request.replyPort.send(
                    _WorkerCancelledMessage(
                      scannedFiles: scannedFiles,
                      scannedBytes: scannedBytes,
                    ),
                  );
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

      // Yield periodically to the isolate event loop so cancel messages are processed promptly.
      final elapsedMs = stopwatch.elapsedMilliseconds;
      if (elapsedMs - lastYieldMs >= 40) {
        lastYieldMs = elapsedMs;
        await Future<void>.delayed(Duration.zero);
      }
    }

    request.replyPort.send(_WorkerCompletedMessage(records));
  } catch (error) {
    request.replyPort.send(_WorkerErrorMessage(error.toString()));
  } finally {
    await cancelSub.cancel();
    cancelPort.close();
  }
}
