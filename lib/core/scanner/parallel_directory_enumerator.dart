import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import '../../features/dashboard/domain/file_categorizer.dart';
import '../services/protected_location_checker.dart';
import 'directory_enumerator.dart';
import 'enumeration_models.dart';
import 'linux_storage_inspector.dart';
import 'posix_lstat.dart';

/// Bounded parallel [DirectoryEnumerator] running off the UI isolate (SCN-03..06,
/// SCN-19, SCN-20, SCN-23, SCN-26).
class ParallelDirectoryEnumerator implements DirectoryEnumerator {
  /// Creates a [ParallelDirectoryEnumerator].
  const ParallelDirectoryEnumerator();

  @override
  DirectoryEnumerationSession enumerate(EnumerationRequest request) {
    return _ParallelEnumerationSession(request);
  }
}

class _ParallelEnumerationSession implements DirectoryEnumerationSession {
  _ParallelEnumerationSession(this._request) {
    _start();
  }

  final EnumerationRequest _request;
  final StreamController<EnumerationBatch> _batchController =
      StreamController<EnumerationBatch>.broadcast();
  final StreamController<EnumerationProgress> _progressController =
      StreamController<EnumerationProgress>.broadcast();
  final Completer<EnumerationResult> _resultCompleter =
      Completer<EnumerationResult>();

  ReceivePort? _receivePort;
  StreamSubscription<dynamic>? _receiveSub;
  SendPort? _coordinatorPort;
  bool _isClosed = false;
  bool _cancelRequested = false;
  bool _pauseRequested = false;

  @override
  Stream<EnumerationBatch> get batches => _batchController.stream;

  @override
  Stream<EnumerationProgress> get progress => _progressController.stream;

  @override
  Future<EnumerationResult> get result => _resultCompleter.future;

  Future<void> _start() async {
    final receivePort = ReceivePort();
    _receivePort = receivePort;

    _receiveSub = receivePort.listen((message) {
      if (message is SendPort) {
        _coordinatorPort = message;
        if (_cancelRequested) {
          message.send(_CoordCommand.cancel);
        } else if (_pauseRequested) {
          message.send(_CoordCommand.pause);
        }
      } else if (message is EnumerationBatch) {
        if (!_batchController.isClosed) {
          _batchController.add(message);
        }
      } else if (message is EnumerationProgress) {
        if (!_progressController.isClosed) {
          _progressController.add(message);
        }
      } else if (message is EnumerationResult) {
        _finishWithResult(message);
      } else if (message is _CoordError) {
        _finishWithError(StateError(message.message));
      }
    });

    try {
      await Isolate.spawn(
        _coordinatorEntrypoint,
        _CoordinatorInit(
          replyPort: receivePort.sendPort,
          request: _request,
        ),
        debugName: 'StoriumEnumerationCoordinator',
      );
    } catch (error, stackTrace) {
      _finishWithError(error, stackTrace);
    }
  }

  @override
  Future<void> pause() async {
    _pauseRequested = true;
    _coordinatorPort?.send(_CoordCommand.pause);
  }

  @override
  Future<void> resume() async {
    _pauseRequested = false;
    _coordinatorPort?.send(_CoordCommand.resume);
  }

  @override
  Future<void> cancel() async {
    _cancelRequested = true;
    _coordinatorPort?.send(_CoordCommand.cancel);
    await _resultCompleter.future;
  }

  void _finishWithResult(EnumerationResult result) {
    if (_isClosed) {
      return;
    }
    _isClosed = true;
    if (!_resultCompleter.isCompleted) {
      _resultCompleter.complete(result);
    }
    _cleanupPorts();
  }

  void _finishWithError(Object error, [StackTrace? stackTrace]) {
    if (_isClosed) {
      return;
    }
    _isClosed = true;
    if (!_resultCompleter.isCompleted) {
      _resultCompleter.completeError(error, stackTrace);
    }
    _cleanupPorts();
  }

  Future<void> _cleanupPorts() async {
    await _receiveSub?.cancel();
    _receiveSub = null;
    _receivePort?.close();
    _receivePort = null;
    if (!_batchController.isClosed) {
      await _batchController.close();
    }
    if (!_progressController.isClosed) {
      await _progressController.close();
    }
  }
}

enum _CoordCommand { pause, resume, cancel }

class _CoordinatorInit {
  const _CoordinatorInit({
    required this.replyPort,
    required this.request,
  });

  final SendPort replyPort;
  final EnumerationRequest request;
}

class _CoordError {
  const _CoordError(this.message);
  final String message;
}

class _WorkerInit {
  const _WorkerInit({
    required this.workerId,
    required this.coordinatorPort,
    required this.protectedPaths,
    required this.homeDirectoryPath,
    required this.virtualMountPoints,
    required this.rootDeviceId,
    required this.crossMountBoundaries,
    required this.metadataStage,
    required this.includeSymlinks,
    required this.includeDirectories,
    required this.batchSize,
  });

  final int workerId;
  final SendPort coordinatorPort;
  final List<String> protectedPaths;
  final String? homeDirectoryPath;
  final Set<String> virtualMountPoints;
  final int? rootDeviceId;
  final bool crossMountBoundaries;
  final EnumerationMetadataStage metadataStage;
  final bool includeSymlinks;
  final bool includeDirectories;
  final int batchSize;
}

class _DiscoveredDir {
  const _DiscoveredDir({
    required this.path,
    required this.deviceId,
    required this.inode,
  });

  final String path;
  final int? deviceId;
  final int? inode;
}

class _WorkerBatch {
  const _WorkerBatch({
    required this.entries,
    required this.filesDelta,
    required this.logicalBytesDelta,
    required this.allocatedBytesDelta,
    required this.uniquePhysicalBytesDelta,
    required this.hardLinkedFilesDelta,
    required this.hardLinkedInodes,
  });

  final List<EnumeratedEntry> entries;
  final int filesDelta;
  final int logicalBytesDelta;
  final int allocatedBytesDelta;
  final int uniquePhysicalBytesDelta;
  final int hardLinkedFilesDelta;
  final List<_HardLinkSample> hardLinkedInodes;
}

class _HardLinkSample {
  const _HardLinkSample({
    required this.deviceId,
    required this.inode,
    required this.allocatedSizeBytes,
  });

  final int deviceId;
  final int inode;
  final int allocatedSizeBytes;
}

class _WorkerTaskDone {
  const _WorkerTaskDone({
    required this.workerId,
    required this.lastPath,
    required this.dirsEnumeratedDelta,
    required this.symlinksDelta,
    required this.discoveredDirs,
    required this.skipped,
    required this.errors,
  });

  final int workerId;
  final String lastPath;
  final int dirsEnumeratedDelta;
  final int symlinksDelta;
  final List<_DiscoveredDir> discoveredDirs;
  final List<SkippedLocation> skipped;
  final List<EnumerationError> errors;
}

class _WorkerDispatch {
  const _WorkerDispatch(this.dirPaths);
  final List<String> dirPaths;
}

class _WorkerShutdown {
  const _WorkerShutdown();
}

Future<void> _coordinatorEntrypoint(_CoordinatorInit init) async {
  final stopwatch = Stopwatch()..start();
  final controlPort = ReceivePort();
  init.replyPort.send(controlPort.sendPort);

  var isCancelled = false;
  var isPaused = false;
  Completer<void>? pauseCompleter;
  void Function()? onControlWake;

  final controlSub = controlPort.listen((message) {
    if (message == _CoordCommand.cancel) {
      isCancelled = true;
      isPaused = false;
      pauseCompleter?.complete();
      pauseCompleter = null;
      onControlWake?.call();
    } else if (message == _CoordCommand.pause) {
      if (!isCancelled && !isPaused) {
        isPaused = true;
        pauseCompleter = Completer<void>();
      }
    } else if (message == _CoordCommand.resume) {
      if (isPaused) {
        isPaused = false;
        pauseCompleter?.complete();
        pauseCompleter = null;
        onControlWake?.call();
      }
    }
  });

  final lstat = PosixLstat();
  try {
    final req = init.request;
    final normalizedRoot = ProtectedLocationChecker.normalizePath(req.rootPath);
    const inspector = LinuxStorageInspector();
    final mounts = inspector.readMounts();
    final virtualMounts = LinuxStorageInspector.virtualMountPoints(mounts);
    final mediaClass = inspector.detectMediaClass(
      normalizedRoot,
      mounts: mounts,
    );
    final workerCount = AdaptiveConcurrencyPolicy.recommendConcurrency(
      mediaClass,
      profile: req.performanceProfile,
      override: req.concurrencyOverride,
    );

    final checker = ProtectedLocationChecker(
      req.protectedPaths,
      homeDirectoryPath: req.homeDirectoryPath,
    );

    final state = _CoordinatorState(
      request: req,
      normalizedRoot: normalizedRoot,
      mediaClass: mediaClass,
      workerCount: workerCount,
    );

    // Pre-flight checks on rootPath (SCN-19, SCN-20, SCN-23).
    if (checker.isProtected(normalizedRoot, operation: ProtectedOperation.scan)) {
      state.recordSkip(
        SkippedLocation(
          path: normalizedRoot,
          reason: SkippedLocationReason.protectedLocation,
        ),
      );
      init.replyPort.send(state.buildResult(stopwatch.elapsedMilliseconds));
      return;
    }

    if (virtualMounts.contains(normalizedRoot) ||
        mediaClass == StorageMediaClass.virtual) {
      state.recordSkip(
        SkippedLocation(
          path: normalizedRoot,
          reason: SkippedLocationReason.virtualFilesystem,
        ),
      );
      init.replyPort.send(state.buildResult(stopwatch.elapsedMilliseconds));
      return;
    }

    final rootStat = lstat.lstat(normalizedRoot);
    if (rootStat == null) {
      state.recordError(
        EnumerationError(
          path: normalizedRoot,
          message: 'Unable to stat root directory',
          osErrorCode: lstat.lastErrno == 0 ? null : lstat.lastErrno,
        ),
      );
      init.replyPort.send(state.buildResult(stopwatch.elapsedMilliseconds));
      return;
    }

    if (rootStat.kind == EnumeratedEntryKind.symlink) {
      state.symlinksDiscovered++;
      state.recordSkip(
        SkippedLocation(
          path: normalizedRoot,
          reason: SkippedLocationReason.symlink,
        ),
      );
      init.replyPort.send(state.buildResult(stopwatch.elapsedMilliseconds));
      return;
    }

    if (rootStat.kind != EnumeratedEntryKind.directory) {
      state.recordError(
        EnumerationError(
          path: normalizedRoot,
          message: 'Root path is not a directory',
        ),
      );
      init.replyPort.send(state.buildResult(stopwatch.elapsedMilliseconds));
      return;
    }

    final rootDeviceId = rootStat.deviceId;
    if (req.resumeDirectories == null) {
      state.markDirVisited(rootStat.deviceId, rootStat.inode);
    }

    if (req.includeDirectories && req.resumeDirectories == null) {
      final rootName = _basename(normalizedRoot);
      init.replyPort.send(
        EnumerationBatch(
          entries: <EnumeratedEntry>[
            EnumeratedEntry(
              path: normalizedRoot,
              parentPath: _parentPath(normalizedRoot),
              name: rootName,
              kind: EnumeratedEntryKind.directory,
              modifiedAtMs: rootStat.modifiedAtMs,
              changedAtMs: rootStat.changedAtMs,
              deviceId: rootStat.deviceId,
              inode: rootStat.inode,
              linkCount: rootStat.linkCount,
              permissions: rootStat.permissions,
              categoryKey: 'folder',
              isHidden: rootName.startsWith('.'),
            ),
          ],
          filesDiscovered: 0,
          dirsDiscovered: 0,
          logicalBytes: 0,
          allocatedBytes: 0,
        ),
      );
    }

    if (workerCount == 1) {
      await _runSingleWorkerInCoordinator(
        state: state,
        checker: checker,
        lstat: lstat,
        virtualMounts: virtualMounts,
        rootDeviceId: rootDeviceId,
        replyPort: init.replyPort,
        isCancelled: () => isCancelled,
        waitIfPaused: () async {
          if (isPaused && pauseCompleter != null) {
            await pauseCompleter!.future;
          }
        },
        stopwatch: stopwatch,
      );
    } else {
      await _runWorkerPool(
        state: state,
        checker: checker,
        virtualMounts: virtualMounts,
        rootDeviceId: rootDeviceId,
        replyPort: init.replyPort,
        isCancelled: () => isCancelled,
        isPaused: () => isPaused,
        setWakeCallback: (cb) => onControlWake = cb,
        stopwatch: stopwatch,
      );
    }

    init.replyPort.send(
      state.buildResult(
        stopwatch.elapsedMilliseconds,
        cancelled: isCancelled,
      ),
    );
  } catch (error) {
    init.replyPort.send(_CoordError(error.toString()));
  } finally {
    lstat.dispose();
    await controlSub.cancel();
    controlPort.close();
  }
}

Future<void> _runSingleWorkerInCoordinator({
  required _CoordinatorState state,
  required ProtectedLocationChecker checker,
  required PosixLstat lstat,
  required Set<String> virtualMounts,
  required int? rootDeviceId,
  required SendPort replyPort,
  required bool Function() isCancelled,
  required Future<void> Function() waitIfPaused,
  required Stopwatch stopwatch,
}) async {
  final req = state.request;
  final pending = <String>[
    ...(req.resumeDirectories ?? <String>[state.normalizedRoot]),
  ];
  var batch = <EnumeratedEntry>[];
  var lastProgressMs = 0;
  var dirsSinceYield = 0;

  void flushBatch() {
    if (batch.isEmpty) {
      return;
    }
    replyPort.send(
      EnumerationBatch(
        entries: batch,
        filesDiscovered: state.filesDiscovered,
        dirsDiscovered: state.dirsDiscovered,
        logicalBytes: state.logicalBytes,
        allocatedBytes: state.allocatedBytes,
      ),
    );
    batch = <EnumeratedEntry>[];
  }

  while (pending.isNotEmpty) {
    if (isCancelled()) {
      break;
    }
    if (req.emitCheckpointFrontier) {
      // Flush any completed batches and emit frontier before blocking on pause.
      flushBatch();
      replyPort.send(
        state.buildProgress(
          activeWorkers: 0,
          pendingDirs: pending.length,
          currentPath: pending.last,
          pendingDirPaths: List<String>.unmodifiable(pending),
        ),
      );
    }
    await waitIfPaused();
    if (isCancelled()) {
      break;
    }

    final dirPath = pending.removeLast();
    state.dirsDiscovered++;

    final outcome = _enumerateSingleDirectory(
      dirPath: dirPath,
      checker: checker,
      lstat: lstat,
      virtualMounts: virtualMounts,
      rootDeviceId: rootDeviceId,
      crossMountBoundaries: req.crossMountBoundaries,
      metadataStage: req.metadataStage,
      includeSymlinks: req.includeSymlinks,
      includeDirectories: req.includeDirectories,
      onEntry: (entry, stat) {
        if (entry.kind == EnumeratedEntryKind.file) {
          state.recordFile(entry, stat);
        }
        batch.add(entry);
        if (batch.length >= req.batchSize) {
          flushBatch();
        }
      },
    );

    state.symlinksDiscovered += outcome.symlinksDelta;
    for (final skip in outcome.skipped) {
      state.recordSkip(skip);
    }
    for (final err in outcome.errors) {
      state.recordError(err);
    }
    for (final sub in outcome.discoveredDirs) {
      if (state.markDirVisited(sub.deviceId, sub.inode)) {
        pending.add(sub.path);
      } else {
        state.recordSkip(
          SkippedLocation(
            path: sub.path,
            reason: SkippedLocationReason.duplicateDirectory,
          ),
        );
      }
    }

    final elapsed = stopwatch.elapsedMilliseconds;
    dirsSinceYield++;
    if (elapsed - lastProgressMs >= 80) {
      lastProgressMs = elapsed;
      dirsSinceYield = 0;
      replyPort.send(
        state.buildProgress(
          activeWorkers: 1,
          pendingDirs: pending.length,
          currentPath: dirPath,
          pendingDirPaths: req.emitCheckpointFrontier
              ? List<String>.unmodifiable(pending)
              : const <String>[],
        ),
      );
      await Future<void>.delayed(Duration.zero);
    } else if (dirsSinceYield >= 8) {
      dirsSinceYield = 0;
      await Future<void>.delayed(Duration.zero);
    }
  }

  flushBatch();
}

Future<void> _runWorkerPool({
  required _CoordinatorState state,
  required ProtectedLocationChecker checker,
  required Set<String> virtualMounts,
  required int? rootDeviceId,
  required SendPort replyPort,
  required bool Function() isCancelled,
  required bool Function() isPaused,
  required void Function(void Function()? cb) setWakeCallback,
  required Stopwatch stopwatch,
}) async {
  final req = state.request;
  final pending = <String>[
    ...(req.resumeDirectories ?? <String>[state.normalizedRoot]),
  ];
  final workerPorts = List<SendPort?>.filled(state.workerCount, null);
  final workerBusy = List<bool>.filled(state.workerCount, false);
  final workerInFlight = List<List<String>>.generate(
    state.workerCount,
    (_) => const <String>[],
  );
  final workerRecvPorts = <ReceivePort>[];
  final workerSubs = <StreamSubscription<dynamic>>[];
  final doneCompleter = Completer<void>();
  var lastProgressMs = 0;

  List<String> captureFrontier() {
    if (!req.emitCheckpointFrontier) {
      return const <String>[];
    }
    return List<String>.unmodifiable(<String>[
      for (final chunk in workerInFlight) ...chunk,
      ...pending,
    ]);
  }

  void maybeFinish() {
    if (doneCompleter.isCompleted) {
      return;
    }
    final anyBusy = workerBusy.any((b) => b);
    if (isCancelled() || (!isPaused() && pending.isEmpty && !anyBusy)) {
      doneCompleter.complete();
    }
  }

  void dispatchAvailable() {
    if (isCancelled() || isPaused() || pending.isEmpty) {
      maybeFinish();
      return;
    }

    for (var i = 0; i < state.workerCount; i++) {
      if (pending.isEmpty) {
        break;
      }
      final port = workerPorts[i];
      if (port == null || workerBusy[i]) {
        continue;
      }
      // Spread small queues quickly across all workers; batch up to 8 dirs
      // when queue is deep to minimize IPC round trips.
      final chunkSize = pending.length <= state.workerCount * 2
          ? 1
          : math.min(8, math.max(1, pending.length ~/ (state.workerCount * 2)));
      final chunk = <String>[];
      for (var k = 0; k < chunkSize && pending.isNotEmpty; k++) {
        chunk.add(pending.removeLast());
      }
      workerBusy[i] = true;
      workerInFlight[i] = chunk;
      port.send(_WorkerDispatch(chunk));
    }
    maybeFinish();
  }

  setWakeCallback(dispatchAvailable);

  for (var i = 0; i < state.workerCount; i++) {
    final recv = ReceivePort();
    workerRecvPorts.add(recv);
    final workerId = i;
    final sub = recv.listen((message) {
      if (message is SendPort) {
        workerPorts[workerId] = message;
        dispatchAvailable();
      } else if (message is _WorkerBatch) {
        state.applyWorkerBatch(message);
        replyPort.send(
          EnumerationBatch(
            entries: message.entries,
            filesDiscovered: state.filesDiscovered,
            dirsDiscovered: state.dirsDiscovered,
            logicalBytes: state.logicalBytes,
            allocatedBytes: state.allocatedBytes,
          ),
        );
      } else if (message is _WorkerTaskDone) {
        workerBusy[workerId] = false;
        workerInFlight[workerId] = const <String>[];
        state.dirsDiscovered += message.dirsEnumeratedDelta;
        state.symlinksDiscovered += message.symlinksDelta;
        for (final skip in message.skipped) {
          state.recordSkip(skip);
        }
        for (final err in message.errors) {
          state.recordError(err);
        }
        for (final subDir in message.discoveredDirs) {
          if (state.markDirVisited(subDir.deviceId, subDir.inode)) {
            pending.add(subDir.path);
          } else {
            state.recordSkip(
              SkippedLocation(
                path: subDir.path,
                reason: SkippedLocationReason.duplicateDirectory,
              ),
            );
          }
        }

        final elapsed = stopwatch.elapsedMilliseconds;
        if (isPaused() || elapsed - lastProgressMs >= 80) {
          lastProgressMs = elapsed;
          final active = workerBusy.where((b) => b).length;
          replyPort.send(
            state.buildProgress(
              activeWorkers: active,
              pendingDirs: pending.length,
              currentPath: message.lastPath,
              pendingDirPaths: captureFrontier(),
            ),
          );
        }
        dispatchAvailable();
      }
    });
    workerSubs.add(sub);

    await Isolate.spawn(
      _workerEntrypoint,
      _WorkerInit(
        workerId: workerId,
        coordinatorPort: recv.sendPort,
        protectedPaths: checker.paths,
        homeDirectoryPath: req.homeDirectoryPath,
        virtualMountPoints: virtualMounts,
        rootDeviceId: rootDeviceId,
        crossMountBoundaries: req.crossMountBoundaries,
        metadataStage: req.metadataStage,
        includeSymlinks: req.includeSymlinks,
        includeDirectories: req.includeDirectories,
        batchSize: req.batchSize,
      ),
      debugName: 'StoriumEnumWorker-$workerId',
    );
  }

  await doneCompleter.future;
  setWakeCallback(null);

  for (final port in workerPorts) {
    port?.send(const _WorkerShutdown());
  }
  for (final sub in workerSubs) {
    await sub.cancel();
  }
  for (final recv in workerRecvPorts) {
    recv.close();
  }
}

Future<void> _workerEntrypoint(_WorkerInit init) async {
  final recv = ReceivePort();
  init.coordinatorPort.send(recv.sendPort);

  final checker = ProtectedLocationChecker(
    init.protectedPaths,
    homeDirectoryPath: init.homeDirectoryPath,
  );
  final lstat = PosixLstat();

  try {
    await for (final message in recv) {
      if (message is _WorkerShutdown) {
        break;
      }
      if (message is _WorkerDispatch) {
        var batch = <EnumeratedEntry>[];
        var filesDelta = 0;
        var logicalDelta = 0;
        var allocatedDelta = 0;
        var uniquePhysDelta = 0;
        var hardLinkedDelta = 0;
        var hardLinkedInodes = <_HardLinkSample>[];
        var dirsDelta = 0;
        var symlinksDelta = 0;
        final discoveredDirs = <_DiscoveredDir>[];
        final skipped = <SkippedLocation>[];
        final errors = <EnumerationError>[];
        var lastPath = '';

        void flushBatch() {
          if (batch.isEmpty) {
            return;
          }
          init.coordinatorPort.send(
            _WorkerBatch(
              entries: batch,
              filesDelta: filesDelta,
              logicalBytesDelta: logicalDelta,
              allocatedBytesDelta: allocatedDelta,
              uniquePhysicalBytesDelta: uniquePhysDelta,
              hardLinkedFilesDelta: hardLinkedDelta,
              hardLinkedInodes: hardLinkedInodes,
            ),
          );
          batch = <EnumeratedEntry>[];
          filesDelta = 0;
          logicalDelta = 0;
          allocatedDelta = 0;
          uniquePhysDelta = 0;
          hardLinkedDelta = 0;
          hardLinkedInodes = <_HardLinkSample>[];
        }

        for (final dirPath in message.dirPaths) {
          lastPath = dirPath;
          dirsDelta++;
          final outcome = _enumerateSingleDirectory(
            dirPath: dirPath,
            checker: checker,
            lstat: lstat,
            virtualMounts: init.virtualMountPoints,
            rootDeviceId: init.rootDeviceId,
            crossMountBoundaries: init.crossMountBoundaries,
            metadataStage: init.metadataStage,
            includeSymlinks: init.includeSymlinks,
            includeDirectories: init.includeDirectories,
            onEntry: (entry, stat) {
              if (entry.kind == EnumeratedEntryKind.file) {
                filesDelta++;
                logicalDelta += entry.logicalSizeBytes;
                allocatedDelta += entry.allocatedSizeBytes;
                if (stat != null &&
                    stat.linkCount > 1 &&
                    stat.deviceId != null &&
                    stat.inode != null) {
                  hardLinkedDelta++;
                  hardLinkedInodes.add(
                    _HardLinkSample(
                      deviceId: stat.deviceId!,
                      inode: stat.inode!,
                      allocatedSizeBytes: entry.allocatedSizeBytes,
                    ),
                  );
                } else {
                  uniquePhysDelta += entry.allocatedSizeBytes;
                }
              }
              batch.add(entry);
              if (batch.length >= init.batchSize) {
                flushBatch();
              }
            },
          );
          symlinksDelta += outcome.symlinksDelta;
          discoveredDirs.addAll(outcome.discoveredDirs);
          skipped.addAll(outcome.skipped);
          errors.addAll(outcome.errors);
        }

        flushBatch();
        init.coordinatorPort.send(
          _WorkerTaskDone(
            workerId: init.workerId,
            lastPath: lastPath,
            dirsEnumeratedDelta: dirsDelta,
            symlinksDelta: symlinksDelta,
            discoveredDirs: discoveredDirs,
            skipped: skipped,
            errors: errors,
          ),
        );
      }
    }
  } finally {
    lstat.dispose();
    recv.close();
  }
}

class _SingleDirOutcome {
  const _SingleDirOutcome({
    required this.symlinksDelta,
    required this.discoveredDirs,
    required this.skipped,
    required this.errors,
  });

  final int symlinksDelta;
  final List<_DiscoveredDir> discoveredDirs;
  final List<SkippedLocation> skipped;
  final List<EnumerationError> errors;
}

_SingleDirOutcome _enumerateSingleDirectory({
  required String dirPath,
  required ProtectedLocationChecker checker,
  required PosixLstat lstat,
  required Set<String> virtualMounts,
  required int? rootDeviceId,
  required bool crossMountBoundaries,
  required EnumerationMetadataStage metadataStage,
  required bool includeSymlinks,
  required bool includeDirectories,
  required void Function(EnumeratedEntry entry, PosixStatResult? stat) onEntry,
}) {
  var symlinksDelta = 0;
  final discoveredDirs = <_DiscoveredDir>[];
  final skipped = <SkippedLocation>[];
  final errors = <EnumerationError>[];

  final List<FileSystemEntity> children;
  try {
    children = Directory(dirPath).listSync(followLinks: false);
  } on FileSystemException catch (e) {
    errors.add(
      EnumerationError(
        path: dirPath,
        message: e.message,
        osErrorCode: e.osError?.errorCode,
      ),
    );
    return _SingleDirOutcome(
      symlinksDelta: symlinksDelta,
      discoveredDirs: discoveredDirs,
      skipped: skipped,
      errors: errors,
    );
  }

  for (final entity in children) {
    final entityPath = entity.path;

    if (checker.isProtected(entityPath, operation: ProtectedOperation.scan)) {
      skipped.add(
        SkippedLocation(
          path: entityPath,
          reason: SkippedLocationReason.protectedLocation,
        ),
      );
      continue;
    }

    if (entity is Link) {
      symlinksDelta++;
      skipped.add(
        SkippedLocation(
          path: entityPath,
          reason: SkippedLocationReason.symlink,
        ),
      );
      if (includeSymlinks) {
        final name = _basename(entityPath);
        onEntry(
          EnumeratedEntry(
            path: entityPath,
            parentPath: dirPath,
            name: name,
            kind: EnumeratedEntryKind.symlink,
            isHidden: name.startsWith('.'),
          ),
          null,
        );
      }
      continue;
    }

    if (entity is Directory) {
      if (virtualMounts.contains(entityPath)) {
        skipped.add(
          SkippedLocation(
            path: entityPath,
            reason: SkippedLocationReason.virtualFilesystem,
          ),
        );
        continue;
      }

      final dirStat = lstat.lstat(entityPath);
      if (dirStat == null) {
        errors.add(
          EnumerationError(
            path: entityPath,
            message: 'Unable to stat directory',
            osErrorCode: lstat.lastErrno == 0 ? null : lstat.lastErrno,
          ),
        );
        continue;
      }

      if (dirStat.kind == EnumeratedEntryKind.symlink) {
        symlinksDelta++;
        skipped.add(
          SkippedLocation(
            path: entityPath,
            reason: SkippedLocationReason.symlink,
          ),
        );
        continue;
      }

      if (!crossMountBoundaries &&
          rootDeviceId != null &&
          dirStat.deviceId != null &&
          dirStat.deviceId != rootDeviceId) {
        skipped.add(
          SkippedLocation(
            path: entityPath,
            reason: SkippedLocationReason.mountBoundary,
            detail: 'dev=${dirStat.deviceId}',
          ),
        );
        continue;
      }

      discoveredDirs.add(
        _DiscoveredDir(
          path: entityPath,
          deviceId: dirStat.deviceId,
          inode: dirStat.inode,
        ),
      );

      if (includeDirectories) {
        final name = _basename(entityPath);
        onEntry(
          EnumeratedEntry(
            path: entityPath,
            parentPath: dirPath,
            name: name,
            kind: EnumeratedEntryKind.directory,
            modifiedAtMs: dirStat.modifiedAtMs,
            changedAtMs: dirStat.changedAtMs,
            deviceId: dirStat.deviceId,
            inode: dirStat.inode,
            linkCount: dirStat.linkCount,
            permissions: dirStat.permissions,
            categoryKey: 'folder',
            isHidden: name.startsWith('.'),
          ),
          dirStat,
        );
      }
      continue;
    }

    if (entity is File) {
      final name = _basename(entityPath);
      if (metadataStage == EnumerationMetadataStage.discoveryOnly) {
        onEntry(
          EnumeratedEntry(
            path: entityPath,
            parentPath: dirPath,
            name: name,
            kind: EnumeratedEntryKind.file,
            isHidden: name.startsWith('.'),
          ),
          null,
        );
        continue;
      }

      final stat = lstat.lstat(entityPath);
      if (stat == null) {
        errors.add(
          EnumerationError(
            path: entityPath,
            message: 'Unable to stat file',
            osErrorCode: lstat.lastErrno == 0 ? null : lstat.lastErrno,
          ),
        );
        continue;
      }

      if (stat.kind == EnumeratedEntryKind.symlink) {
        symlinksDelta++;
        skipped.add(
          SkippedLocation(
            path: entityPath,
            reason: SkippedLocationReason.symlink,
          ),
        );
        continue;
      }

      if (stat.kind != EnumeratedEntryKind.file) {
        continue;
      }

      final categoryKey = FileCategorizer.categorize(entityPath).storageKey;
      onEntry(
        EnumeratedEntry(
          path: entityPath,
          parentPath: dirPath,
          name: name,
          kind: EnumeratedEntryKind.file,
          logicalSizeBytes: stat.logicalSizeBytes,
          allocatedSizeBytes: stat.allocatedSizeBytes,
          modifiedAtMs: stat.modifiedAtMs,
          changedAtMs: stat.changedAtMs,
          deviceId: stat.deviceId,
          inode: stat.inode,
          linkCount: stat.linkCount,
          permissions: stat.permissions,
          categoryKey: categoryKey,
          isHidden: name.startsWith('.'),
        ),
        stat,
      );
    }
  }

  return _SingleDirOutcome(
    symlinksDelta: symlinksDelta,
    discoveredDirs: discoveredDirs,
    skipped: skipped,
    errors: errors,
  );
}

class _CoordinatorState {
  _CoordinatorState({
    required this.request,
    required this.normalizedRoot,
    required this.mediaClass,
    required this.workerCount,
  });

  final EnumerationRequest request;
  final String normalizedRoot;
  final StorageMediaClass mediaClass;
  final int workerCount;

  final Map<int, Set<int>> _visitedDirs = <int, Set<int>>{};
  final Map<int, Set<int>> _seenHardLinks = <int, Set<int>>{};

  int filesDiscovered = 0;
  int dirsDiscovered = 0;
  int symlinksDiscovered = 0;
  int logicalBytes = 0;
  int allocatedBytes = 0;
  int uniquePhysicalBytes = 0;
  int hardLinkedFiles = 0;

  int skippedCount = 0;
  final Map<SkippedLocationReason, int> skippedByReason =
      <SkippedLocationReason, int>{};
  final List<SkippedLocation> skippedSamples = <SkippedLocation>[];

  int errorCount = 0;
  final List<EnumerationError> errorSamples = <EnumerationError>[];

  bool markDirVisited(int? deviceId, int? inode) {
    if (deviceId == null || inode == null) {
      return true;
    }
    return _visitedDirs.putIfAbsent(deviceId, () => <int>{}).add(inode);
  }

  void recordFile(EnumeratedEntry entry, PosixStatResult? stat) {
    filesDiscovered++;
    logicalBytes += entry.logicalSizeBytes;
    allocatedBytes += entry.allocatedSizeBytes;
    if (stat != null &&
        stat.linkCount > 1 &&
        stat.deviceId != null &&
        stat.inode != null) {
      hardLinkedFiles++;
      final isFirst = _seenHardLinks
          .putIfAbsent(stat.deviceId!, () => <int>{})
          .add(stat.inode!);
      if (isFirst) {
        uniquePhysicalBytes += entry.allocatedSizeBytes;
      }
    } else {
      uniquePhysicalBytes += entry.allocatedSizeBytes;
    }
  }

  void applyWorkerBatch(_WorkerBatch batch) {
    filesDiscovered += batch.filesDelta;
    logicalBytes += batch.logicalBytesDelta;
    allocatedBytes += batch.allocatedBytesDelta;
    uniquePhysicalBytes += batch.uniquePhysicalBytesDelta;
    hardLinkedFiles += batch.hardLinkedFilesDelta;
    for (final sample in batch.hardLinkedInodes) {
      final isFirst = _seenHardLinks
          .putIfAbsent(sample.deviceId, () => <int>{})
          .add(sample.inode);
      if (isFirst) {
        uniquePhysicalBytes += sample.allocatedSizeBytes;
      }
    }
  }

  void recordSkip(SkippedLocation skip) {
    skippedCount++;
    skippedByReason[skip.reason] = (skippedByReason[skip.reason] ?? 0) + 1;
    if (skippedSamples.length < request.maxRecordedSkips) {
      skippedSamples.add(skip);
    }
  }

  void recordError(EnumerationError error) {
    errorCount++;
    if (errorSamples.length < request.maxRecordedErrors) {
      errorSamples.add(error);
    }
  }

  EnumerationProgress buildProgress({
    required int activeWorkers,
    required int pendingDirs,
    required String currentPath,
    List<String> pendingDirPaths = const <String>[],
  }) {
    return EnumerationProgress(
      filesDiscovered: filesDiscovered,
      dirsDiscovered: dirsDiscovered,
      symlinksDiscovered: symlinksDiscovered,
      logicalBytes: logicalBytes,
      allocatedBytes: allocatedBytes,
      skippedCount: skippedCount,
      errorCount: errorCount,
      activeWorkers: activeWorkers,
      pendingDirs: pendingDirs,
      currentPath: currentPath,
      pendingDirPaths: pendingDirPaths,
    );
  }

  EnumerationResult buildResult(int elapsedMs, {bool cancelled = false}) {
    final coverageStatus = cancelled
        ? EnumerationCoverageStatus.cancelled
        : (errorCount > 0
            ? EnumerationCoverageStatus.partial
            : EnumerationCoverageStatus.complete);

    return EnumerationResult(
      rootPath: normalizedRoot,
      mediaClass: mediaClass,
      workerCount: workerCount,
      coverageStatus: coverageStatus,
      filesDiscovered: filesDiscovered,
      dirsDiscovered: dirsDiscovered,
      symlinksDiscovered: symlinksDiscovered,
      logicalBytes: logicalBytes,
      allocatedBytes: allocatedBytes,
      uniquePhysicalBytes: uniquePhysicalBytes,
      hardLinkedFiles: hardLinkedFiles,
      skippedCount: skippedCount,
      skippedByReason: Map<SkippedLocationReason, int>.unmodifiable(
        skippedByReason,
      ),
      skippedSamples: List<SkippedLocation>.unmodifiable(skippedSamples),
      errorCount: errorCount,
      errorSamples: List<EnumerationError>.unmodifiable(errorSamples),
      elapsedMs: elapsedMs,
    );
  }
}

String _basename(String path) {
  if (path.isEmpty || path == '/') {
    return '/';
  }
  final idx = path.lastIndexOf('/');
  return idx < 0 ? path : path.substring(idx + 1);
}

String _parentPath(String path) {
  if (path.isEmpty || path == '/') {
    return '/';
  }
  final idx = path.lastIndexOf('/');
  return idx <= 0 ? '/' : path.substring(0, idx);
}
