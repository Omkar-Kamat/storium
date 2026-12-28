import 'dart:async';
import 'dart:collection';
import 'dart:io';

import '../database/app_database.dart';
import '../database/models/unified_index_models.dart';
import '../database/repositories/index_scan_session_repository.dart';
import '../database/repositories/index_volume_repository.dart';
import '../database/repositories/unified_index_repository.dart';
import '../services/protected_location_checker.dart';
import '../services/settings_service.dart';
import 'enumeration_models.dart';
import 'filesystem_watcher.dart';
import 'incremental_scan_service.dart';
import 'persistent_scan_service.dart';
import 'scan_resource_profile.dart';

/// Completeness state of an [IndexScanSnapshot] (SCN-07, SCN-08).
enum ScanCompletenessState {
  /// No cached index data exists yet and no scan is active.
  empty,

  /// Initial or incomplete scan is streaming live partial results that are
  /// not yet complete.
  scanningPartial,

  /// Cached results are shown immediately while a background refresh runs.
  cachedRefreshing,

  /// Index is complete and up to date for the scanned root.
  cachedComplete,

  /// Cached results exist, but the latest scan was partial, paused,
  /// cancelled, or encountered errors (not complete).
  cachedIncomplete,

  /// Target root or drive is currently offline; cached results are preserved.
  offline,
}

/// Request to open a root in [IndexScanCoordinator].
class IndexScanCoordinatorRequest {
  /// Creates an [IndexScanCoordinatorRequest].
  const IndexScanCoordinatorRequest({
    required this.rootPath,
    this.volumeKey,
    this.mountPath,
    this.volumeLabel = '',
    this.filesystemType = '',
    this.isRemovable = false,
    this.protectedPaths = const <String>[],
    this.homeDirectoryPath,
    this.profileOverride,
    this.concurrencyOverride,
    this.watcher,
    this.refreshInBackground = true,
    this.forceReconciliation = false,
    this.streamingSnapshotInterval = const Duration(milliseconds: 250),
    this.topDirectoriesLimit = 25,
  });

  /// Root directory to open and/or scan.
  final String rootPath;

  /// Optional stable volume key; defaults to `path:<mountPath>`.
  final String? volumeKey;

  /// Optional mount path; defaults to [rootPath].
  final String? mountPath;

  /// Human-readable volume label.
  final String volumeLabel;

  /// Filesystem type (e.g. `ext4`, `btrfs`).
  final String filesystemType;

  /// Whether the volume is removable/external.
  final bool isRemovable;

  /// Protected paths to exclude.
  final List<String> protectedPaths;

  /// Optional home directory override for protected-location matching.
  final String? homeDirectoryPath;

  /// Optional explicit resource profile override; when null, the persisted
  /// preference (defaulting to [ScanPerformanceProfile.balanced]) is used.
  final ScanPerformanceProfile? profileOverride;

  /// Optional explicit worker count override (for testing/benchmarking).
  final int? concurrencyOverride;

  /// Optional active [FilesystemWatcher] for incremental refresh.
  final FilesystemWatcher? watcher;

  /// Whether to schedule a background refresh/scan after emitting cached data.
  final bool refreshInBackground;

  /// Whether to force full reconciliation when refreshing cached data.
  final bool forceReconciliation;

  /// Minimum interval between intermediate streaming snapshots during a scan.
  final Duration streamingSnapshotInterval;

  /// Maximum number of top child directory aggregates included in snapshots.
  final int topDirectoriesLimit;
}

/// Snapshot emitted by [IndexScanCoordinator] combining cached/live accounting,
/// directory aggregates, and explicit completeness labelling (SCN-07, SCN-08).
class IndexScanSnapshot {
  /// Creates an [IndexScanSnapshot].
  const IndexScanSnapshot({
    required this.rootPath,
    required this.completeness,
    required this.completenessLabel,
    required this.hasCachedData,
    required this.isComplete,
    required this.isPartial,
    required this.isRefreshing,
    required this.isStale,
    required this.isVolumeOffline,
    required this.isPausedForUserWork,
    required this.profile,
    this.volume,
    this.session,
    this.accounting,
    this.topDirectories = const <IndexDirectoryAggregate>[],
    this.filesDiscovered = 0,
    this.dirsDiscovered = 0,
    this.writtenEntries = 0,
    this.errorCount = 0,
    this.skippedCount = 0,
    this.currentPath = '',
    this.lastRefreshResult,
  });

  /// Normalized root path.
  final String rootPath;

  /// Overall completeness state.
  final ScanCompletenessState completeness;

  /// Plain-language completeness label suitable for UI display.
  final String completenessLabel;

  /// Whether any cached or committed entries are available to display.
  final bool hasCachedData;

  /// True only when the latest scan reached [ScanSessionStatus.completed]
  /// without staleness or errors.
  final bool isComplete;

  /// True whenever results are partial or still being discovered.
  final bool isPartial;

  /// True while a background refresh or scan is active.
  final bool isRefreshing;

  /// True when the index is known to be stale or incomplete.
  final bool isStale;

  /// True when the target volume/root is offline.
  final bool isVolumeOffline;

  /// True when background indexing is temporarily paused for user-visible work.
  final bool isPausedForUserWork;

  /// Active resource profile.
  final ScanPerformanceProfile profile;

  /// Persisted volume metadata, if known.
  final IndexVolume? volume;

  /// Latest or active scan session, if known.
  final IndexScanSession? session;

  /// Hard-link-aware storage accounting summary, if available.
  final StorageAccountingSummary? accounting;

  /// Top direct child directory aggregates ordered by logical size descending.
  final List<IndexDirectoryAggregate> topDirectories;

  /// Live files discovered so far during an active scan.
  final int filesDiscovered;

  /// Live directories discovered so far during an active scan.
  final int dirsDiscovered;

  /// Entries durably committed to SQLite so far during an active scan.
  final int writtenEntries;

  /// Filesystem errors encountered during the latest/active scan.
  final int errorCount;

  /// Skipped locations encountered during the latest/active scan.
  final int skippedCount;

  /// Most recent path processed during an active scan.
  final String currentPath;

  /// Outcome of the most recent incremental refresh, if one completed.
  final IncrementalRefreshResult? lastRefreshResult;
}

/// Coordinates instant cached startup, progressive first-scan streaming,
/// resource profiles, and user-visible priority over background indexing
/// (SCN-07, SCN-08, SCN-21, SCN-24).
abstract interface class IndexScanCoordinator {
  /// Returns the currently active [ScanPerformanceProfile].
  Future<ScanPerformanceProfile> getProfile();

  /// Updates the active [ScanPerformanceProfile] (persisting it if a
  /// [SettingsService] is configured).
  Future<void> setProfile(ScanPerformanceProfile profile);

  /// Whether user-visible work currently holds priority over background
  /// indexing.
  bool get hasActiveUserWork;

  /// Executes [task] with user-visible priority, pausing/deferring background
  /// indexing until [task] completes (SCN-21).
  Future<T> runUserVisibleTask<T>(Future<T> Function() task);

  /// Increments active user-visible work depth and pauses background indexing.
  Future<void> beginUserVisibleWork();

  /// Decrements active user-visible work depth and resumes background indexing
  /// when no user-visible work remains.
  Future<void> endUserVisibleWork();

  /// Immediately emits cached index results for [request] (if any) and
  /// optionally runs a background refresh or streaming initial scan.
  Stream<IndexScanSnapshot> openRoot(IndexScanCoordinatorRequest request);

  /// Cancels any active background scan cleanly.
  Future<void> cancelActiveScan();
}

/// Default pure-Dart implementation of [IndexScanCoordinator].
class DefaultIndexScanCoordinator implements IndexScanCoordinator {
  /// Creates a [DefaultIndexScanCoordinator].
  DefaultIndexScanCoordinator({
    required AppDatabase database,
    PersistentScanService? persistentScanService,
    IncrementalScanService? incrementalScanService,
    IndexVolumeRepository? volumeRepository,
    IndexScanSessionRepository? sessionRepository,
    UnifiedIndexRepository? indexRepository,
    SettingsService? settingsService,
  }) : _volumeRepository =
           volumeRepository ?? SqliteIndexVolumeRepository(database),
       _sessionRepository =
           sessionRepository ?? SqliteIndexScanSessionRepository(database),
       _indexRepository =
           indexRepository ?? SqliteUnifiedIndexRepository(database),
       _persistentScanService =
           persistentScanService ??
           DefaultPersistentScanService(database: database),
       _incrementalScanService =
           incrementalScanService ??
           DefaultIncrementalScanService(database: database),
       _profileStore = settingsService == null
           ? null
           : ScanProfilePreferenceStore(settingsService);

  final IndexVolumeRepository _volumeRepository;
  final IndexScanSessionRepository _sessionRepository;
  final UnifiedIndexRepository _indexRepository;
  final PersistentScanService _persistentScanService;
  final IncrementalScanService _incrementalScanService;
  final ScanProfilePreferenceStore? _profileStore;

  ScanPerformanceProfile? _cachedProfile;
  int _activeUserTasks = 0;
  final Queue<Completer<void>> _userWorkWaiters = Queue<Completer<void>>();
  PersistentScanHandle? _activeScanHandle;
  bool _pausedForUserWork = false;
  bool _cancelled = false;

  @override
  bool get hasActiveUserWork => _activeUserTasks > 0;

  @override
  Future<ScanPerformanceProfile> getProfile() async {
    if (_cachedProfile != null) {
      return _cachedProfile!;
    }
    final loaded = _profileStore == null
        ? ScanPerformanceProfile.balanced
        : await _profileStore.load();
    _cachedProfile = loaded;
    return loaded;
  }

  @override
  Future<void> setProfile(ScanPerformanceProfile profile) async {
    _cachedProfile = profile;
    if (_profileStore != null) {
      await _profileStore.save(profile);
    }
  }

  @override
  Future<T> runUserVisibleTask<T>(Future<T> Function() task) async {
    await beginUserVisibleWork();
    try {
      return await task();
    } finally {
      await endUserVisibleWork();
    }
  }

  @override
  Future<void> beginUserVisibleWork() async {
    _activeUserTasks++;
    if (_activeUserTasks == 1 && _activeScanHandle != null) {
      _pausedForUserWork = true;
      await _activeScanHandle!.pause();
    }
  }

  @override
  Future<void> endUserVisibleWork() async {
    if (_activeUserTasks <= 0) {
      return;
    }
    _activeUserTasks--;
    if (_activeUserTasks == 0) {
      if (_pausedForUserWork && _activeScanHandle != null) {
        _pausedForUserWork = false;
        await _activeScanHandle!.resume();
      }
      while (_userWorkWaiters.isNotEmpty) {
        final waiter = _userWorkWaiters.removeFirst();
        if (!waiter.isCompleted) {
          waiter.complete();
        }
      }
    }
  }

  Future<void> _waitForUserWorkClear() async {
    while (_activeUserTasks > 0) {
      final waiter = Completer<void>();
      _userWorkWaiters.addLast(waiter);
      await waiter.future;
    }
  }

  @override
  Future<void> cancelActiveScan() async {
    _cancelled = true;
    final handle = _activeScanHandle;
    if (handle != null) {
      await handle.cancel();
    }
  }

  @override
  Stream<IndexScanSnapshot> openRoot(IndexScanCoordinatorRequest request) {
    final controller = StreamController<IndexScanSnapshot>();
    _cancelled = false;

    unawaited(() async {
      try {
        final normalizedRoot = ProtectedLocationChecker.normalizePath(
          request.rootPath,
        );
        final mountPath = ProtectedLocationChecker.normalizePath(
          request.mountPath ?? normalizedRoot,
        );
        final volumeKey = request.volumeKey ?? 'path:$mountPath';
        final profile = request.profileOverride ?? await getProfile();
        final profileConfig = ScanResourceProfileConfig.forProfile(profile);

        // 1. SCN-07: Immediately load and emit cached results from SQLite.
        final initialSnapshot = await _loadCachedSnapshot(
          normalizedRoot: normalizedRoot,
          volumeKey: volumeKey,
          mountPath: mountPath,
          profile: profile,
          isRefreshing: request.refreshInBackground,
          topDirectoriesLimit: request.topDirectoriesLimit,
        );
        if (!controller.isClosed) {
          controller.add(initialSnapshot);
        }

        if (!request.refreshInBackground || _cancelled) {
          await controller.close();
          return;
        }

        // Check if root exists on disk; if not and we have cached data, mark
        // offline without deleting anything.
        if (!Directory(normalizedRoot).existsSync()) {
          if (initialSnapshot.volume != null) {
            await _volumeRepository.setOnlineState(
              initialSnapshot.volume!.id!,
              isOnline: false,
            );
          }
          final offlineSnapshot = await _loadCachedSnapshot(
            normalizedRoot: normalizedRoot,
            volumeKey: volumeKey,
            mountPath: mountPath,
            profile: profile,
            isRefreshing: false,
            topDirectoriesLimit: request.topDirectoriesLimit,
            forceOffline: true,
          );
          if (!controller.isClosed) {
            controller.add(offlineSnapshot);
          }
          await controller.close();
          return;
        }

        // 2. SCN-21: Wait if user-visible work currently holds priority.
        await _waitForUserWorkClear();
        if (_cancelled || controller.isClosed) {
          await controller.close();
          return;
        }

        final existingVolume = initialSnapshot.volume;
        final existingSession = initialSnapshot.session;
        final canIncrementalRefresh =
            existingVolume != null &&
            existingSession != null &&
            existingSession.status == ScanSessionStatus.completed &&
            !existingSession.isStale;

        if (canIncrementalRefresh) {
          // 3a. SCN-07: Refresh in background while cached results remain
          // visible.
          final refreshResult = await _incrementalScanService.refresh(
            IncrementalRefreshRequest(
              rootPath: normalizedRoot,
              watcher: request.watcher,
              forceReconciliation: request.forceReconciliation,
              volumeKey: volumeKey,
              mountPath: mountPath,
              volumeLabel: request.volumeLabel,
              filesystemType: request.filesystemType,
              isRemovable: request.isRemovable,
              protectedPaths: request.protectedPaths,
              homeDirectoryPath: request.homeDirectoryPath,
              performanceProfile: profile,
              concurrencyOverride: request.concurrencyOverride,
            ),
          );

          final updatedSnapshot = await _loadCachedSnapshot(
            normalizedRoot: normalizedRoot,
            volumeKey: volumeKey,
            mountPath: mountPath,
            profile: profile,
            isRefreshing: false,
            topDirectoriesLimit: request.topDirectoriesLimit,
            lastRefreshResult: refreshResult,
          );
          if (!controller.isClosed) {
            controller.add(updatedSnapshot);
          }
        } else {
          // 3b. SCN-08: First scan (or resuming incomplete scan) — stream
          // live partial results clearly labelled as not complete.
          await _runStreamingInitialScan(
            controller: controller,
            request: request,
            normalizedRoot: normalizedRoot,
            volumeKey: volumeKey,
            mountPath: mountPath,
            profile: profile,
            profileConfig: profileConfig,
            existingSession: existingSession,
          );
        }
      } catch (error, stackTrace) {
        if (!controller.isClosed) {
          controller.addError(error, stackTrace);
        }
      } finally {
        _activeScanHandle = null;
        _pausedForUserWork = false;
        if (!controller.isClosed) {
          await controller.close();
        }
      }
    }());

    return controller.stream;
  }

  Future<void> _runStreamingInitialScan({
    required StreamController<IndexScanSnapshot> controller,
    required IndexScanCoordinatorRequest request,
    required String normalizedRoot,
    required String volumeKey,
    required String mountPath,
    required ScanPerformanceProfile profile,
    required ScanResourceProfileConfig profileConfig,
    required IndexScanSession? existingSession,
  }) async {
    final canResume =
        existingSession != null &&
        (existingSession.status == ScanSessionStatus.paused ||
            existingSession.status == ScanSessionStatus.incomplete) &&
        existingSession.checkpointCursor != null;

    final writerConfig = profileConfig.toWriterConfig();
    final handle = canResume
        ? await _persistentScanService.resumeScan(
            existingSession.id!,
            options: PersistentScanOptions(
              protectedPaths: request.protectedPaths,
              homeDirectoryPath: request.homeDirectoryPath,
              performanceProfile: profile,
              concurrencyOverride: request.concurrencyOverride,
              writerConfig: writerConfig,
            ),
          )
        : await _persistentScanService.startScan(
            PersistentScanRequest(
              rootPath: normalizedRoot,
              volumeKey: volumeKey,
              mountPath: mountPath,
              volumeLabel: request.volumeLabel,
              filesystemType: request.filesystemType,
              isRemovable: request.isRemovable,
              protectedPaths: request.protectedPaths,
              homeDirectoryPath: request.homeDirectoryPath,
              performanceProfile: profile,
              concurrencyOverride: request.concurrencyOverride,
              writerConfig: writerConfig,
            ),
          );

    _activeScanHandle = handle;
    if (_activeUserTasks > 0) {
      _pausedForUserWork = true;
      await handle.pause();
    }

    var lastEmitAt = DateTime.fromMillisecondsSinceEpoch(0);
    var lastWritten = -1;
    var emitting = false;

    final sub = handle.progress.listen((progress) async {
      if (controller.isClosed || emitting) {
        return;
      }
      final now = DateTime.now();
      final elapsed = now.difference(lastEmitAt);
      final newWrites = progress.writtenEntries > lastWritten;
      if (!newWrites && elapsed < request.streamingSnapshotInterval) {
        return;
      }
      if (elapsed < request.streamingSnapshotInterval &&
          progress.writtenEntries - lastWritten < profileConfig.writerBatchSize) {
        return;
      }

      emitting = true;
      try {
        lastEmitAt = now;
        lastWritten = progress.writtenEntries;

        final accounting = await _indexRepository.computeVolumeAccounting(
          progress.volumeId,
        );
        final topDirs = await _loadTopDirectories(
          normalizedRoot,
          limit: request.topDirectoriesLimit,
        );

        if (!controller.isClosed) {
          controller.add(
            IndexScanSnapshot(
              rootPath: normalizedRoot,
              completeness: ScanCompletenessState.scanningPartial,
              completenessLabel:
                  'Partial results — scan in progress (not complete)',
              hasCachedData:
                  accounting.entryCount > 0 || progress.filesDiscovered > 0,
              isComplete: false,
              isPartial: true,
              isRefreshing: true,
              isStale: true,
              isVolumeOffline: false,
              isPausedForUserWork: _pausedForUserWork,
              profile: profile,
              accounting: accounting,
              topDirectories: topDirs,
              filesDiscovered: progress.filesDiscovered,
              dirsDiscovered: progress.dirsDiscovered,
              writtenEntries: progress.writtenEntries,
              errorCount: progress.errorCount,
              skippedCount: progress.skippedCount,
              currentPath: progress.currentPath,
            ),
          );
        }
      } finally {
        emitting = false;
      }
    });

    final result = await handle.result;
    await sub.cancel();

    final finalSnapshot = await _loadCachedSnapshot(
      normalizedRoot: normalizedRoot,
      volumeKey: volumeKey,
      mountPath: mountPath,
      profile: profile,
      isRefreshing: false,
      topDirectoriesLimit: request.topDirectoriesLimit,
      filesDiscoveredOverride: result.filesDiscovered,
      dirsDiscoveredOverride: result.dirsDiscovered,
      writtenEntriesOverride: result.writtenEntries,
      errorCountOverride: result.errorCount,
      skippedCountOverride: result.skippedCount,
    );
    if (!controller.isClosed) {
      controller.add(finalSnapshot);
    }
  }

  Future<IndexScanSnapshot> _loadCachedSnapshot({
    required String normalizedRoot,
    required String volumeKey,
    required String mountPath,
    required ScanPerformanceProfile profile,
    required bool isRefreshing,
    required int topDirectoriesLimit,
    bool forceOffline = false,
    IncrementalRefreshResult? lastRefreshResult,
    int? filesDiscoveredOverride,
    int? dirsDiscoveredOverride,
    int? writtenEntriesOverride,
    int? errorCountOverride,
    int? skippedCountOverride,
  }) async {
    final volume =
        await _volumeRepository.getByKey(volumeKey) ??
        await _volumeRepository.getByMountPath(mountPath);

    if (volume == null || volume.id == null) {
      return IndexScanSnapshot(
        rootPath: normalizedRoot,
        completeness: isRefreshing
            ? ScanCompletenessState.scanningPartial
            : ScanCompletenessState.empty,
        completenessLabel: isRefreshing
            ? 'Partial results — starting initial scan (not complete)'
            : 'No scan data yet',
        hasCachedData: false,
        isComplete: false,
        isPartial: isRefreshing,
        isRefreshing: isRefreshing,
        isStale: false,
        isVolumeOffline: forceOffline,
        isPausedForUserWork: _pausedForUserWork,
        profile: profile,
      );
    }

    final session = await _sessionRepository.getLatestForVolume(
      volume.id!,
      rootPath: normalizedRoot,
    );
    final accounting = await _indexRepository.computeVolumeAccounting(
      volume.id!,
    );
    final topDirs = await _loadTopDirectories(
      normalizedRoot,
      limit: topDirectoriesLimit,
    );

    final isOffline = forceOffline || !volume.isOnline;
    final hasCached =
        accounting.entryCount > 0 ||
        topDirs.isNotEmpty;

    final sessionComplete =
        session != null &&
        session.status == ScanSessionStatus.completed &&
        !session.isStale;

    final ScanCompletenessState completeness;
    final String label;
    if (isOffline) {
      completeness = ScanCompletenessState.offline;
      label = 'Drive offline — showing cached results';
    } else if (isRefreshing && hasCached) {
      completeness = ScanCompletenessState.cachedRefreshing;
      label = 'Showing cached results — refreshing in background';
    } else if (isRefreshing) {
      completeness = ScanCompletenessState.scanningPartial;
      label = 'Partial results — scan in progress (not complete)';
    } else if (sessionComplete) {
      completeness = ScanCompletenessState.cachedComplete;
      label = 'Up to date';
    } else if (hasCached) {
      completeness = ScanCompletenessState.cachedIncomplete;
      label = 'Partial results — scan incomplete (not complete)';
    } else {
      completeness = ScanCompletenessState.empty;
      label = 'No scan data yet';
    }

    return IndexScanSnapshot(
      rootPath: normalizedRoot,
      completeness: completeness,
      completenessLabel: label,
      hasCachedData: hasCached,
      isComplete: !isRefreshing && !isOffline && sessionComplete,
      isPartial:
          isRefreshing ||
          (!sessionComplete && hasCached) ||
          completeness == ScanCompletenessState.scanningPartial,
      isRefreshing: isRefreshing,
      isStale: !sessionComplete,
      isVolumeOffline: isOffline,
      isPausedForUserWork: _pausedForUserWork,
      profile: profile,
      volume: volume,
      session: session,
      accounting: accounting,
      topDirectories: topDirs,
      filesDiscovered:
          filesDiscoveredOverride ?? session?.filesDiscovered ?? accounting.entryCount,
      dirsDiscovered:
          dirsDiscoveredOverride ??
          session?.dirsDiscovered ??
          topDirs.length,
      writtenEntries: writtenEntriesOverride ?? accounting.entryCount,
      errorCount: errorCountOverride ?? session?.errorCount ?? 0,
      skippedCount: skippedCountOverride ?? session?.skippedCount ?? 0,
      lastRefreshResult: lastRefreshResult,
    );
  }

  Future<List<IndexDirectoryAggregate>> _loadTopDirectories(
    String normalizedRoot, {
    required int limit,
  }) async {
    final rootEntry = await _indexRepository.getByPath(normalizedRoot);
    if (rootEntry == null || rootEntry.id == null) {
      return const <IndexDirectoryAggregate>[];
    }
    return _indexRepository.listChildAggregates(rootEntry.id!, limit: limit);
  }
}
