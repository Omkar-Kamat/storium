import 'dart:async';
import 'dart:io';

import '../database/app_database.dart';
import '../database/app_database_schema.dart';
import '../database/models/unified_index_models.dart';
import '../database/repositories/index_scan_session_repository.dart';
import '../database/repositories/index_volume_repository.dart';
import '../database/repositories/unified_index_repository.dart';
import '../services/protected_location_checker.dart';
import 'batched_index_writer.dart';
import 'directory_enumerator.dart';
import 'enumeration_models.dart';
import 'parallel_directory_enumerator.dart';

/// Request to start a persistent, resumable scan into the unified index
/// (SCN-12..16, SCN-22, IDX-09).
class PersistentScanRequest {
  /// Creates a [PersistentScanRequest].
  const PersistentScanRequest({
    required this.rootPath,
    this.volumeKey,
    this.mountPath,
    this.volumeLabel = '',
    this.filesystemType = '',
    this.isRemovable = false,
    this.metadataStage = EnumerationMetadataStage.basicMetadata,
    this.protectedPaths = const <String>[],
    this.homeDirectoryPath,
    this.performanceProfile = ScanPerformanceProfile.balanced,
    this.concurrencyOverride,
    this.crossMountBoundaries = false,
    this.includeSymlinks = false,
    this.writerConfig = const BatchedIndexWriterConfig(),
  });

  /// Root directory to scan.
  final String rootPath;

  /// Stable volume identifier; defaults to `mountPath` or `rootPath` if null.
  final String? volumeKey;

  /// Mount point path; defaults to [rootPath] if null.
  final String? mountPath;

  /// Human-readable volume label.
  final String volumeLabel;

  /// Filesystem type (e.g. `ext4`, `btrfs`).
  final String filesystemType;

  /// Whether the volume is removable/external.
  final bool isRemovable;

  /// Metadata detail level to collect.
  final EnumerationMetadataStage metadataStage;

  /// Protected paths to exclude.
  final List<String> protectedPaths;

  /// Optional home directory override for protected-location matching.
  final String? homeDirectoryPath;

  /// Resource profile controlling worker concurrency.
  final ScanPerformanceProfile performanceProfile;

  /// Optional explicit worker count override.
  final int? concurrencyOverride;

  /// Whether to cross filesystem mount boundaries.
  final bool crossMountBoundaries;

  /// Whether to include symlink entries in the index.
  final bool includeSymlinks;

  /// Batched SQLite writer configuration.
  final BatchedIndexWriterConfig writerConfig;
}

/// Optional overrides when resuming an interrupted or paused scan session.
class PersistentScanOptions {
  /// Creates [PersistentScanOptions].
  const PersistentScanOptions({
    this.protectedPaths = const <String>[],
    this.homeDirectoryPath,
    this.performanceProfile = ScanPerformanceProfile.balanced,
    this.concurrencyOverride,
    this.writerConfig = const BatchedIndexWriterConfig(),
  });

  /// Protected paths to exclude.
  final List<String> protectedPaths;

  /// Optional home directory override.
  final String? homeDirectoryPath;

  /// Resource profile controlling worker concurrency.
  final ScanPerformanceProfile performanceProfile;

  /// Optional explicit worker count override.
  final int? concurrencyOverride;

  /// Batched SQLite writer configuration.
  final BatchedIndexWriterConfig writerConfig;
}

/// Live progress emitted by a persistent scan session.
class PersistentScanProgress {
  /// Creates a [PersistentScanProgress].
  const PersistentScanProgress({
    required this.sessionId,
    required this.volumeId,
    required this.generation,
    required this.filesDiscovered,
    required this.dirsDiscovered,
    required this.logicalBytes,
    required this.allocatedBytes,
    required this.writtenEntries,
    required this.queuedEntries,
    required this.errorCount,
    required this.skippedCount,
    required this.currentPath,
    required this.isPaused,
  });

  /// Active scan session ID.
  final int sessionId;

  /// Target volume ID.
  final int volumeId;

  /// Scan generation number.
  final int generation;

  /// Cumulative files discovered.
  final int filesDiscovered;

  /// Cumulative directories enumerated.
  final int dirsDiscovered;

  /// Cumulative logical bytes discovered.
  final int logicalBytes;

  /// Cumulative allocated bytes discovered.
  final int allocatedBytes;

  /// Entries durably committed to SQLite so far.
  final int writtenEntries;

  /// Entries currently buffered in the bounded writer queue.
  final int queuedEntries;

  /// Filesystem errors encountered so far.
  final int errorCount;

  /// Skipped locations encountered so far.
  final int skippedCount;

  /// Most recent path being processed.
  final String currentPath;

  /// Whether the scan is currently paused.
  final bool isPaused;
}

/// Final outcome of a persistent scan session.
class PersistentScanResult {
  /// Creates a [PersistentScanResult].
  const PersistentScanResult({
    required this.sessionId,
    required this.volumeId,
    required this.generation,
    required this.status,
    required this.coverageStatus,
    required this.isStale,
    required this.isVolumeOffline,
    required this.filesDiscovered,
    required this.dirsDiscovered,
    required this.writtenEntries,
    required this.prunedEntries,
    required this.markedStaleEntries,
    required this.errorCount,
    required this.skippedCount,
    required this.elapsedMs,
  });

  /// Completed or stopped scan session ID.
  final int sessionId;

  /// Volume ID.
  final int volumeId;

  /// Scan generation number.
  final int generation;

  /// Final session status.
  final ScanSessionStatus status;

  /// Enumeration coverage status.
  final EnumerationCoverageStatus coverageStatus;

  /// Whether the index results for this root/session are marked stale.
  final bool isStale;

  /// Whether the target volume is offline/disconnected.
  final bool isVolumeOffline;

  /// Total files discovered in this run.
  final int filesDiscovered;

  /// Total directories enumerated in this run.
  final int dirsDiscovered;

  /// Total entries written to SQLite in this run.
  final int writtenEntries;

  /// Entries pruned as deleted after a verified complete scan.
  final int prunedEntries;

  /// Entries marked stale after a partial, cancelled, or failed scan.
  final int markedStaleEntries;

  /// Total filesystem errors encountered.
  final int errorCount;

  /// Total skipped locations.
  final int skippedCount;

  /// Elapsed wall-clock time in milliseconds.
  final int elapsedMs;
}

/// Handle for controlling an active persistent scan session.
abstract interface class PersistentScanHandle {
  /// Active scan session ID.
  int get sessionId;

  /// Target volume ID.
  int get volumeId;

  /// Monotonic scan generation number.
  int get generation;

  /// Stream of live progress snapshots.
  Stream<PersistentScanProgress> get progress;

  /// Completes when the scan finishes, pauses cleanly, or is cancelled.
  Future<PersistentScanResult> get result;

  /// Pauses enumeration and flushes a durable checkpoint to SQLite.
  Future<void> pause();

  /// Resumes a paused scan session.
  Future<void> resume();

  /// Cancels the scan cleanly, preserving already-written index data and
  /// marking unseen entries stale without deleting them.
  Future<void> cancel();
}

/// Coordinates directory enumeration with bounded batched SQLite persistence,
/// incremental directory aggregates, durable checkpoints, and safe handling
/// of partial scans, permission failures, and offline drives (SCN-12..16,
/// SCN-22, IDX-09).
abstract interface class PersistentScanService {
  /// Starts a new persistent scan for [request].
  Future<PersistentScanHandle> startScan(PersistentScanRequest request);

  /// Resumes a paused or interrupted scan [sessionId] from its last durable
  /// checkpoint.
  Future<PersistentScanHandle> resumeScan(
    int sessionId, {
    PersistentScanOptions options = const PersistentScanOptions(),
  });

  /// Lists sessions that have not yet reached [ScanSessionStatus.completed].
  Future<List<IndexScanSession>> listIncompleteSessions();
}

/// Default implementation of [PersistentScanService].
class DefaultPersistentScanService implements PersistentScanService {
  /// Creates a [DefaultPersistentScanService].
  DefaultPersistentScanService({
    required AppDatabase database,
    IndexVolumeRepository? volumeRepository,
    IndexScanSessionRepository? sessionRepository,
    UnifiedIndexRepository? indexRepository,
    DirectoryEnumerator? enumerator,
  }) : _database = database,
       _volumeRepository =
           volumeRepository ?? SqliteIndexVolumeRepository(database),
       _sessionRepository =
           sessionRepository ?? SqliteIndexScanSessionRepository(database),
       _indexRepository =
           indexRepository ?? SqliteUnifiedIndexRepository(database),
       _enumerator = enumerator ?? const ParallelDirectoryEnumerator();

  final AppDatabase _database;
  final IndexVolumeRepository _volumeRepository;
  final IndexScanSessionRepository _sessionRepository;
  final UnifiedIndexRepository _indexRepository;
  final DirectoryEnumerator _enumerator;

  @override
  Future<List<IndexScanSession>> listIncompleteSessions() {
    return _sessionRepository.listIncompleteSessions();
  }

  @override
  Future<PersistentScanHandle> startScan(PersistentScanRequest request) async {
    final normalizedRoot = ProtectedLocationChecker.normalizePath(
      request.rootPath,
    );
    final now = DateTime.now().millisecondsSinceEpoch;
    final mountPath = ProtectedLocationChecker.normalizePath(
      request.mountPath ?? normalizedRoot,
    );
    final volumeKey = request.volumeKey ?? 'path:$mountPath';

    final volume = await _volumeRepository.upsertVolume(
      IndexVolume(
        volumeKey: volumeKey,
        mountPath: mountPath,
        label: request.volumeLabel,
        filesystemType: request.filesystemType,
        isRemovable: request.isRemovable,
        lastSeenAt: now,
        createdAt: now,
        updatedAt: now,
      ),
    );

    final session = await _sessionRepository.startSession(
      volumeId: volume.id!,
      rootPath: normalizedRoot,
      startedAt: now,
    );

    return _runSession(
      volume: volume,
      session: session,
      normalizedRoot: normalizedRoot,
      metadataStage: request.metadataStage,
      protectedPaths: request.protectedPaths,
      homeDirectoryPath: request.homeDirectoryPath,
      performanceProfile: request.performanceProfile,
      concurrencyOverride: request.concurrencyOverride,
      crossMountBoundaries: request.crossMountBoundaries,
      includeSymlinks: request.includeSymlinks,
      writerConfig: request.writerConfig,
      resumeDirectories: null,
    );
  }

  @override
  Future<PersistentScanHandle> resumeScan(
    int sessionId, {
    PersistentScanOptions options = const PersistentScanOptions(),
  }) async {
    final existing = await _sessionRepository.getById(sessionId);
    if (existing == null) {
      throw StateError('Scan session $sessionId does not exist.');
    }
    final volume = await _volumeRepository.getById(existing.volumeId);
    if (volume == null) {
      throw StateError(
        'Volume ${existing.volumeId} for session $sessionId does not exist.',
      );
    }

    final cursor = ScanCheckpointCursor.tryDecode(existing.checkpointCursor);
    final resumeDirs = (cursor != null && cursor.pendingDirs.isNotEmpty)
        ? cursor.pendingDirs
        : null;

    _database.raw.execute(
      'UPDATE ${AppDatabaseSchema.indexScanSessionsTable} '
      'SET status = ?, completed_at = NULL '
      'WHERE id = ?',
      <Object?>[ScanSessionStatus.running.dbValue, sessionId],
    );
    final refreshed = (await _sessionRepository.getById(sessionId))!;

    return _runSession(
      volume: volume,
      session: refreshed,
      normalizedRoot: existing.rootPath,
      metadataStage: EnumerationMetadataStage.basicMetadata,
      protectedPaths: options.protectedPaths,
      homeDirectoryPath: options.homeDirectoryPath,
      performanceProfile: options.performanceProfile,
      concurrencyOverride: options.concurrencyOverride,
      crossMountBoundaries: false,
      includeSymlinks: false,
      writerConfig: options.writerConfig,
      resumeDirectories: resumeDirs,
    );
  }

  Future<PersistentScanHandle> _runSession({
    required IndexVolume volume,
    required IndexScanSession session,
    required String normalizedRoot,
    required EnumerationMetadataStage metadataStage,
    required List<String> protectedPaths,
    required String? homeDirectoryPath,
    required ScanPerformanceProfile performanceProfile,
    required int? concurrencyOverride,
    required bool crossMountBoundaries,
    required bool includeSymlinks,
    required BatchedIndexWriterConfig writerConfig,
    required List<String>? resumeDirectories,
  }) async {
    // Check if root/drive is accessible before enumerating.
    if (!Directory(normalizedRoot).existsSync()) {
      await _volumeRepository.setOnlineState(volume.id!, isOnline: false);
      await _sessionRepository.finishSession(
        session.id!,
        status: ScanSessionStatus.incomplete,
        errorMessage: 'Target root is unavailable or drive is disconnected.',
      );
      await _sessionRepository.markStale(session.id!);
      return _ImmediateScanHandle(
        sessionId: session.id!,
        volumeId: volume.id!,
        generation: session.generation,
        resultValue: PersistentScanResult(
          sessionId: session.id!,
          volumeId: volume.id!,
          generation: session.generation,
          status: ScanSessionStatus.incomplete,
          coverageStatus: EnumerationCoverageStatus.partial,
          isStale: true,
          isVolumeOffline: true,
          filesDiscovered: session.filesDiscovered,
          dirsDiscovered: session.dirsDiscovered,
          writtenEntries: 0,
          prunedEntries: 0,
          markedStaleEntries: 0,
          errorCount: 1,
          skippedCount: 0,
          elapsedMs: 0,
        ),
      );
    }

    await _volumeRepository.setOnlineState(volume.id!, isOnline: true);

    final handle = _ActivePersistentScanHandle(
      database: _database,
      volumeRepository: _volumeRepository,
      sessionRepository: _sessionRepository,
      indexRepository: _indexRepository,
      enumerator: _enumerator,
      volume: volume,
      session: session,
      normalizedRoot: normalizedRoot,
      metadataStage: metadataStage,
      protectedPaths: protectedPaths,
      homeDirectoryPath: homeDirectoryPath,
      performanceProfile: performanceProfile,
      concurrencyOverride: concurrencyOverride,
      crossMountBoundaries: crossMountBoundaries,
      includeSymlinks: includeSymlinks,
      writerConfig: writerConfig,
      resumeDirectories: resumeDirectories,
    );
    handle.start();
    return handle;
  }
}

class _ImmediateScanHandle implements PersistentScanHandle {
  _ImmediateScanHandle({
    required this.sessionId,
    required this.volumeId,
    required this.generation,
    required PersistentScanResult resultValue,
  }) : _result = Future<PersistentScanResult>.value(resultValue);

  @override
  final int sessionId;

  @override
  final int volumeId;

  @override
  final int generation;

  final Future<PersistentScanResult> _result;

  @override
  Stream<PersistentScanProgress> get progress =>
      const Stream<PersistentScanProgress>.empty();

  @override
  Future<PersistentScanResult> get result => _result;

  @override
  Future<void> pause() async {}

  @override
  Future<void> resume() async {}

  @override
  Future<void> cancel() async {}
}

class _ActivePersistentScanHandle implements PersistentScanHandle {
  _ActivePersistentScanHandle({
    required this.database,
    required this.volumeRepository,
    required this.sessionRepository,
    required this.indexRepository,
    required this.enumerator,
    required this.volume,
    required this.session,
    required this.normalizedRoot,
    required this.metadataStage,
    required this.protectedPaths,
    required this.homeDirectoryPath,
    required this.performanceProfile,
    required this.concurrencyOverride,
    required this.crossMountBoundaries,
    required this.includeSymlinks,
    required this.writerConfig,
    required this.resumeDirectories,
  });

  final AppDatabase database;
  final IndexVolumeRepository volumeRepository;
  final IndexScanSessionRepository sessionRepository;
  final UnifiedIndexRepository indexRepository;
  final DirectoryEnumerator enumerator;
  final IndexVolume volume;
  final IndexScanSession session;
  final String normalizedRoot;
  final EnumerationMetadataStage metadataStage;
  final List<String> protectedPaths;
  final String? homeDirectoryPath;
  final ScanPerformanceProfile performanceProfile;
  final int? concurrencyOverride;
  final bool crossMountBoundaries;
  final bool includeSymlinks;
  final BatchedIndexWriterConfig writerConfig;
  final List<String>? resumeDirectories;

  final StreamController<PersistentScanProgress> _progressController =
      StreamController<PersistentScanProgress>.broadcast();
  final Completer<PersistentScanResult> _resultCompleter =
      Completer<PersistentScanResult>();
  final Stopwatch _stopwatch = Stopwatch();

  late final BatchedIndexWriter _writer;
  late final DirectoryEnumerationSession _enumSession;
  StreamSubscription<EnumerationBatch>? _batchSub;
  StreamSubscription<EnumerationProgress>? _progressSub;

  bool _userPaused = false;
  bool _backpressurePaused = false;
  bool _cancelRequested = false;
  bool _finished = false;
  ScanCheckpointCursor? _latestCursor;
  EnumerationProgress? _latestEnumProgress;

  @override
  int get sessionId => session.id!;

  @override
  int get volumeId => volume.id!;

  @override
  int get generation => session.generation;

  @override
  Stream<PersistentScanProgress> get progress => _progressController.stream;

  @override
  Future<PersistentScanResult> get result => _resultCompleter.future;

  void start() {
    _stopwatch.start();
    _writer = BatchedIndexWriter(
      database: database,
      session: session,
      config: writerConfig,
      onHighWater: () {
        if (!_userPaused && !_backpressurePaused && !_cancelRequested) {
          _backpressurePaused = true;
          _enumSession.pause();
        }
      },
      onLowWater: () {
        if (_backpressurePaused) {
          _backpressurePaused = false;
          if (!_userPaused && !_cancelRequested) {
            _enumSession.resume();
          }
        }
      },
    );

    _enumSession = enumerator.enumerate(
      EnumerationRequest(
        rootPath: normalizedRoot,
        metadataStage: metadataStage,
        protectedPaths: protectedPaths,
        homeDirectoryPath: homeDirectoryPath,
        performanceProfile: performanceProfile,
        concurrencyOverride: concurrencyOverride,
        crossMountBoundaries: crossMountBoundaries,
        includeSymlinks: includeSymlinks,
        includeDirectories: true,
        resumeDirectories: resumeDirectories,
        emitCheckpointFrontier: true,
      ),
    );

    _progressSub = _enumSession.progress.listen((p) {
      _latestEnumProgress = p;
      if (p.pendingDirPaths.isNotEmpty) {
        _latestCursor = ScanCheckpointCursor(
          rootPath: normalizedRoot,
          pendingDirs: p.pendingDirPaths,
          lastCommittedPath: p.currentPath,
        );
      }
      _emitProgress(p);
    });

    _batchSub = _enumSession.batches.listen((batch) {
      _writer.enqueue(
        batch.entries,
        checkpoint: _latestCursor,
        progress: _latestEnumProgress,
      );
    });

    _enumSession.result.then(
      _onEnumerationFinished,
      onError: _onEnumerationError,
    );
  }

  void _emitProgress(EnumerationProgress p) {
    if (_progressController.isClosed) {
      return;
    }
    _progressController.add(
      PersistentScanProgress(
        sessionId: sessionId,
        volumeId: volumeId,
        generation: generation,
        filesDiscovered: p.filesDiscovered,
        dirsDiscovered: p.dirsDiscovered,
        logicalBytes: p.logicalBytes,
        allocatedBytes: p.allocatedBytes,
        writtenEntries: _writer.totalWrittenEntries,
        queuedEntries: _writer.queuedCount,
        errorCount: p.errorCount,
        skippedCount: p.skippedCount,
        currentPath: p.currentPath,
        isPaused: _userPaused,
      ),
    );
  }

  @override
  Future<void> pause() async {
    if (_finished || _cancelRequested || _userPaused) {
      return;
    }
    _userPaused = true;
    await _enumSession.pause();
    // Allow any in-flight IPC batches/progress to settle briefly.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    _writer.flush(checkpoint: _latestCursor, progress: _latestEnumProgress);
    database.raw.execute(
      'UPDATE ${AppDatabaseSchema.indexScanSessionsTable} '
      'SET status = ? WHERE id = ?',
      <Object?>[ScanSessionStatus.paused.dbValue, sessionId],
    );
  }

  @override
  Future<void> resume() async {
    if (_finished || _cancelRequested || !_userPaused) {
      return;
    }
    _userPaused = false;
    database.raw.execute(
      'UPDATE ${AppDatabaseSchema.indexScanSessionsTable} '
      'SET status = ? WHERE id = ?',
      <Object?>[ScanSessionStatus.running.dbValue, sessionId],
    );
    if (!_backpressurePaused) {
      await _enumSession.resume();
    }
  }

  @override
  Future<void> cancel() async {
    if (_finished) {
      await _resultCompleter.future;
      return;
    }
    _cancelRequested = true;
    _userPaused = false;
    await _enumSession.cancel();
    await _resultCompleter.future;
  }

  Future<void> _onEnumerationFinished(EnumerationResult enumResult) async {
    if (_finished) {
      return;
    }
    _finished = true;

    try {
      await _batchSub?.cancel();
      await _progressSub?.cancel();

      final finalProgress = EnumerationProgress(
        filesDiscovered: enumResult.filesDiscovered,
        dirsDiscovered: enumResult.dirsDiscovered,
        symlinksDiscovered: enumResult.symlinksDiscovered,
        logicalBytes: enumResult.logicalBytes,
        allocatedBytes: enumResult.allocatedBytes,
        skippedCount: enumResult.skippedCount,
        errorCount: enumResult.errorCount,
        activeWorkers: 0,
        pendingDirs: 0,
        currentPath: normalizedRoot,
      );

      _writer.flush(checkpoint: _latestCursor, progress: finalProgress);

      final rootDisappeared = !Directory(normalizedRoot).existsSync();
      var isStale = false;
      var isOffline = false;
      var pruned = 0;
      var markedStale = 0;
      late ScanSessionStatus finalStatus;

      if (rootDisappeared) {
        isOffline = true;
        isStale = true;
        finalStatus = ScanSessionStatus.incomplete;
        await volumeRepository.setOnlineState(volumeId, isOnline: false);
        await sessionRepository.finishSession(
          sessionId,
          status: finalStatus,
          errorMessage: 'Drive disconnected or root path unavailable.',
        );
        await sessionRepository.markStale(sessionId);
      } else if (enumResult.coverageStatus ==
          EnumerationCoverageStatus.cancelled) {
        isStale = true;
        finalStatus = ScanSessionStatus.cancelled;
        markedStale = await indexRepository.markUnseenAsStale(
          volumeId: volumeId,
          currentGeneration: generation,
          rootPathPrefix: normalizedRoot,
        );
        await sessionRepository.finishSession(sessionId, status: finalStatus);
        await sessionRepository.markStale(sessionId);
      } else if (enumResult.coverageStatus ==
              EnumerationCoverageStatus.complete &&
          enumResult.errorCount == 0 &&
          resumeDirectories == null) {
        // Only prune unseen entries after a full, error-free scan of the root.
        finalStatus = ScanSessionStatus.completed;
        pruned = _writer.pruneStaleEntriesWithAggregates(
          completedGeneration: generation,
          rootPathPrefix: normalizedRoot,
        );
        await sessionRepository.finishSession(sessionId, status: finalStatus);
        final now = DateTime.now().millisecondsSinceEpoch;
        await volumeRepository.upsertVolume(
          volume.copyWith(
            isOnline: true,
            lastSeenAt: now,
            lastScannedAt: now,
            updatedAt: now,
          ),
        );
      } else {
        // Partial scan, permission failure, or resumed partial coverage:
        // never delete unseen entries; mark them visibly stale (IDX-09).
        isStale = true;
        finalStatus = ScanSessionStatus.completed;
        markedStale = await indexRepository.markUnseenAsStale(
          volumeId: volumeId,
          currentGeneration: generation,
          rootPathPrefix: normalizedRoot,
        );
        await sessionRepository.finishSession(sessionId, status: finalStatus);
        await sessionRepository.markStale(sessionId);
      }

      final written = _writer.totalWrittenEntries;
      _writer.close();
      _stopwatch.stop();

      if (!_resultCompleter.isCompleted) {
        _resultCompleter.complete(
          PersistentScanResult(
            sessionId: sessionId,
            volumeId: volumeId,
            generation: generation,
            status: finalStatus,
            coverageStatus: enumResult.coverageStatus,
            isStale: isStale,
            isVolumeOffline: isOffline,
            filesDiscovered: enumResult.filesDiscovered,
            dirsDiscovered: enumResult.dirsDiscovered,
            writtenEntries: written,
            prunedEntries: pruned,
            markedStaleEntries: markedStale,
            errorCount: enumResult.errorCount,
            skippedCount: enumResult.skippedCount,
            elapsedMs: _stopwatch.elapsedMilliseconds,
          ),
        );
      }
    } catch (error, stackTrace) {
      _writer.close();
      _stopwatch.stop();
      if (!_resultCompleter.isCompleted) {
        _resultCompleter.completeError(error, stackTrace);
      }
    } finally {
      if (!_progressController.isClosed) {
        await _progressController.close();
      }
    }
  }

  Future<void> _onEnumerationError(Object error, StackTrace stackTrace) async {
    if (_finished) {
      return;
    }
    _finished = true;
    await _batchSub?.cancel();
    await _progressSub?.cancel();
    _writer.flush(checkpoint: _latestCursor, progress: _latestEnumProgress);
    _writer.close();
    _stopwatch.stop();
    await sessionRepository.finishSession(
      sessionId,
      status: ScanSessionStatus.failed,
      errorMessage: error.toString(),
    );
    await sessionRepository.markStale(sessionId);
    if (!_resultCompleter.isCompleted) {
      _resultCompleter.completeError(error, stackTrace);
    }
    if (!_progressController.isClosed) {
      await _progressController.close();
    }
  }
}
