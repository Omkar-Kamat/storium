import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../../core/database/models/scan_snapshot_entry.dart';
import '../../../core/database/models/storage_snapshot_record.dart';
import '../../../core/database/models/unified_index_models.dart';
import '../../../core/database/repositories/index_scan_session_repository.dart';
import '../../../core/database/repositories/index_volume_repository.dart';
import '../../../core/database/repositories/protected_locations_repository.dart';
import '../../../core/database/repositories/scan_snapshots_repository.dart';
import '../../../core/database/repositories/storage_snapshots_repository.dart';
import '../../../core/database/repositories/unified_index_repository.dart';
import '../../../core/scanner/enumeration_models.dart';
import '../../../core/scanner/filesystem_watcher.dart';
import '../../../core/scanner/index_scan_coordinator.dart';
import '../../../core/services/protected_location_checker.dart';
import '../../../core/services/settings_service.dart';
import '../../storage/domain/snapshot_retention_policy.dart';
import '../domain/storage_category.dart';
import '../domain/storage_scan_models.dart';
import '../domain/storage_scanner.dart';
import 'disk_space_provider.dart';
import 'protected_location_filter.dart';

/// V3 [StorageScanner] backed by [IndexScanCoordinator] and the shared
/// unified SQLite index (`index_volumes`, `index_entries`,
/// `index_directory_aggregates`) (CON-01, SCN-02, SCN-07, SCN-08).
class SharedIndexStorageScanner implements StorageScanner {
  /// Creates a [SharedIndexStorageScanner].
  SharedIndexStorageScanner({
    required this.unifiedIndexRepository,
    required this.indexVolumeRepository,
    required this.indexScanSessionRepository,
    required this.coordinator,
    this.settingsService,
    this.scanSnapshotsRepository,
    this.storageSnapshotsRepository,
    this.snapshotRetentionService,
    this.protectedLocationsRepository,
    this.diskSpaceProvider = const LinuxDiskSpaceProvider(),
    this.watcher,
    this.profileOverride,
    this.concurrencyOverride,
    DateTime Function()? clock,
  }) : _clock = clock ?? _defaultUtcClock;

  static const String _keyLastRoot = 'dashboard_last_root';

  /// Shared unified index repository.
  final UnifiedIndexRepository unifiedIndexRepository;

  /// Shared volume repository.
  final IndexVolumeRepository indexVolumeRepository;

  /// Shared scan session repository.
  final IndexScanSessionRepository indexScanSessionRepository;

  /// Central V3 scan coordinator.
  final IndexScanCoordinator coordinator;

  /// Optional settings service for resolving the last scan root.
  final SettingsService? settingsService;

  /// Optional daily snapshot repository for History / Storage Timeline parity.
  final ScanSnapshotsRepository? scanSnapshotsRepository;

  /// Optional V3 compact historical snapshots repository (SNP-01).
  final StorageSnapshotsRepository? storageSnapshotsRepository;

  /// Optional snapshot retention policy service for auto-compaction (SNP-06).
  final SnapshotRetentionService? snapshotRetentionService;

  /// Optional user-protected locations repository.
  final ProtectedLocationsRepository? protectedLocationsRepository;

  /// Disk space provider for volume totals.
  final DiskSpaceProvider diskSpaceProvider;

  /// Optional filesystem watcher for incremental refresh.
  final FilesystemWatcher? watcher;

  /// Optional resource profile override.
  final ScanPerformanceProfile? profileOverride;

  /// Optional worker concurrency override.
  final int? concurrencyOverride;

  final DateTime Function() _clock;

  static DateTime _defaultUtcClock() => DateTime.now().toUtc();

  Future<String> _resolveRootPath(String? rootPath) async {
    if (rootPath != null && rootPath.trim().isNotEmpty) {
      return ProtectedLocationFilter.normalizePath(rootPath.trim());
    }
    final lastRoot = await settingsService?.getString(_keyLastRoot);
    if (lastRoot != null && lastRoot.trim().isNotEmpty) {
      return ProtectedLocationFilter.normalizePath(lastRoot.trim());
    }
    final home = Platform.environment['HOME'] ?? Directory.current.path;
    return ProtectedLocationFilter.normalizePath(home);
  }

  @override
  Future<StorageScanSnapshot?> loadCachedSnapshot() async {
    final rootPath = await _resolveRootPath(null);
    final rootEntry = await unifiedIndexRepository.getByPath(rootPath);
    if (rootEntry == null || rootEntry.id == null) {
      return null;
    }

    final rootAggregate = await unifiedIndexRepository.getDirectoryAggregate(
      rootEntry.id!,
    );
    final childAggregates = await unifiedIndexRepository.listChildAggregates(
      rootEntry.id!,
      limit: 15,
    );

    final volumeStats = await diskSpaceProvider.getVolumeStats(rootPath);
    final categories = _buildCategoriesFromBreakdown(
      _decodeBreakdownJson(rootAggregate?.categoryBreakdownJson),
    );
    final biggestFolders = await _buildBiggestFolders(childAggregates);
    final scannedAtMs = rootAggregate?.computedAt ?? rootEntry.indexedAt;

    return StorageScanSnapshot(
      rootPath: rootPath,
      volumeStats: volumeStats,
      categories: categories,
      biggestFolders: biggestFolders,
      totalScannedBytes:
          rootAggregate?.logicalSizeBytes ?? rootEntry.logicalSizeBytes,
      totalFiles: rootAggregate?.recursiveFileCount ?? 0,
      scannedAt: DateTime.fromMillisecondsSinceEpoch(scannedAtMs, isUtc: true),
      isFromCache: true,
    );
  }

  @override
  Future<bool> hasInterruptedScan({String? rootPath}) async {
    final resolvedRoot = await _resolveRootPath(rootPath);
    final incomplete = await indexScanSessionRepository.listIncompleteSessions();
    return incomplete.any((s) => s.rootPath == resolvedRoot);
  }

  @override
  Future<void> clearInterruptedScan() async {
    final rootPath = await _resolveRootPath(null);
    final incomplete = await indexScanSessionRepository.listIncompleteSessions();
    final nowMs = _clock().toUtc().millisecondsSinceEpoch;
    for (final session in incomplete) {
      if (session.id == null || session.rootPath != rootPath) {
        continue;
      }
      await indexScanSessionRepository.finishSession(
        session.id!,
        status: ScanSessionStatus.cancelled,
        completedAt: nowMs,
      );
    }
  }

  @override
  StorageScanSession startScan({
    String? rootPath,
    bool forceFullRescan = false,
  }) {
    final session = _SharedIndexScanSession(
      scanner: this,
      requestedRootPath: rootPath,
      forceFullRescan: forceFullRescan,
    );
    unawaited(session.run());
    return session;
  }

  Future<List<FolderUsage>> _buildBiggestFolders(
    List<IndexDirectoryAggregate> aggregates,
  ) async {
    final folders = <FolderUsage>[];
    for (final agg in aggregates) {
      final dirEntry = await unifiedIndexRepository.getById(agg.directoryId);
      if (dirEntry == null) {
        continue;
      }
      folders.add(
        FolderUsage(
          path: dirEntry.path,
          name: dirEntry.name,
          bytes: agg.logicalSizeBytes,
          fileCount: agg.recursiveFileCount,
        ),
      );
    }
    return folders;
  }

  List<CategoryUsage> _buildCategoriesFromBreakdown(
    Map<String, int> breakdown,
  ) {
    final result = <CategoryUsage>[];
    for (final category in StorageCategory.values) {
      final bytes = breakdown[category.storageKey] ?? 0;
      if (bytes <= 0) {
        continue;
      }
      result.add(
        CategoryUsage(
          category: category,
          bytes: bytes,
          fileCount: 0,
        ),
      );
    }
    result.sort((a, b) => b.bytes.compareTo(a.bytes));
    return result;
  }

  Future<void> _persistDailySnapshots({
    required String rootPath,
    required DateTime scannedAt,
    required IndexDirectoryAggregate? rootAggregate,
    required List<FolderUsage> biggestFolders,
    required List<IndexDirectoryAggregate> childAggregates,
    IndexVolume? volume,
    IndexScanSession? session,
  }) async {
    final utc = scannedAt.toUtc();
    final dateStr =
        '${utc.year.toString().padLeft(4, '0')}-'
        '${utc.month.toString().padLeft(2, '0')}-'
        '${utc.day.toString().padLeft(2, '0')}';

    final rootBreakdownMap = _decodeBreakdownJson(
      rootAggregate?.categoryBreakdownJson,
    );

    final repo = scanSnapshotsRepository;
    if (repo != null) {
      final rootBreakdownJson = rootAggregate == null
          ? null
          : _encodeTimelineBreakdown(rootBreakdownMap);

      await repo.upsert(
        ScanSnapshotEntry(
          folderPath: rootPath,
          snapshotDate: dateStr,
          totalBytes: rootAggregate?.logicalSizeBytes ?? 0,
          fileCount: rootAggregate?.recursiveFileCount ?? 0,
          categoryBreakdownJson: rootBreakdownJson,
          createdAt: utc,
        ),
      );

      final aggById = <int, IndexDirectoryAggregate>{
        for (final agg in childAggregates) agg.directoryId: agg,
      };
      for (final folder in biggestFolders) {
        final dirEntry = await unifiedIndexRepository.getByPath(folder.path);
        final agg = dirEntry?.id == null ? null : aggById[dirEntry!.id!];
        await repo.upsert(
          ScanSnapshotEntry(
            folderPath: folder.path,
            snapshotDate: dateStr,
            totalBytes: folder.bytes,
            fileCount: folder.fileCount,
            categoryBreakdownJson: agg == null
                ? null
                : _encodeTimelineBreakdown(
                    _decodeBreakdownJson(agg.categoryBreakdownJson),
                  ),
            createdAt: utc,
          ),
        );
      }
    }

    final v3Repo = storageSnapshotsRepository;
    if (v3Repo != null) {
      await _persistV3CompactSnapshot(
        v3Repo: v3Repo,
        rootPath: rootPath,
        dateStr: dateStr,
        utc: utc,
        rootAggregate: rootAggregate,
        rootBreakdownMap: rootBreakdownMap,
        biggestFolders: biggestFolders,
        childAggregates: childAggregates,
        volume: volume,
        session: session,
      );
    }
  }

  Future<void> _persistV3CompactSnapshot({
    required StorageSnapshotsRepository v3Repo,
    required String rootPath,
    required String dateStr,
    required DateTime utc,
    required IndexDirectoryAggregate? rootAggregate,
    required Map<String, int> rootBreakdownMap,
    required List<FolderUsage> biggestFolders,
    required List<IndexDirectoryAggregate> childAggregates,
    required IndexVolume? volume,
    required IndexScanSession? session,
  }) async {
    final volumeKey = volume?.volumeKey ?? rootPath;
    final volumeLabel = (volume != null && volume.label.trim().isNotEmpty)
        ? volume.label.trim()
        : rootPath;
    final snapshotKey = '$volumeKey::$dateStr';

    final aggById = <int, IndexDirectoryAggregate>{
      for (final agg in childAggregates) agg.directoryId: agg,
    };
    final folderSummaries = <StorageSnapshotFolderSummary>[];
    for (final folder in biggestFolders) {
      final dirEntry = await unifiedIndexRepository.getByPath(folder.path);
      final agg = dirEntry?.id == null ? null : aggById[dirEntry!.id!];
      final folderCats = agg == null
          ? const <String, int>{}
          : _decodeBreakdownJson(agg.categoryBreakdownJson);
      folderSummaries.add(
        StorageSnapshotFolderSummary(
          folderPath: folder.path,
          totalBytes: folder.bytes,
          allocatedBytes: agg?.allocatedSizeBytes ?? folder.bytes,
          fileCount: folder.fileCount,
          categoryBreakdown: folderCats,
        ),
      );
    }

    final totalFiles = rootAggregate?.recursiveFileCount ?? 0;
    const maxCompactFiles = 2000;
    const largeFileThresholdBytes = 1024 * 1024;
    final fileRecords = <StorageSnapshotFileRecord>[];

    final volumeId = volume?.id;
    if (volumeId != null) {
      final page = await unifiedIndexRepository.queryEntriesKeyset(
        IndexEntryQuery(
          volumeId: volumeId,
          pathPrefix: rootPath,
          entryKind: IndexEntryKind.file,
        ),
        limit: maxCompactFiles,
      );
      for (final entry in page.items) {
        if (totalFiles > maxCompactFiles &&
            entry.logicalSizeBytes < largeFileThresholdBytes) {
          continue;
        }
        final slashIdx = entry.path.lastIndexOf('/');
        final parentPath = slashIdx > 0
            ? entry.path.substring(0, slashIdx)
            : '/';
        fileRecords.add(
          StorageSnapshotFileRecord(
            path: entry.path,
            name: entry.name,
            parentPath: parentPath,
            category: entry.category,
            sizeBytes: entry.logicalSizeBytes,
            modifiedAt: DateTime.fromMillisecondsSinceEpoch(
              entry.modifiedAt,
              isUtc: true,
            ),
          ),
        );
      }
    }

    final record = StorageSnapshotRecord(
      snapshotKey: snapshotKey,
      volumeKey: volumeKey,
      volumeLabel: volumeLabel,
      rootPath: rootPath,
      snapshotDate: dateStr,
      capturedAt: utc,
      totalBytes: rootAggregate?.logicalSizeBytes ?? session?.logicalBytes ?? 0,
      allocatedBytes:
          rootAggregate?.allocatedSizeBytes ?? session?.allocatedBytes ?? 0,
      fileCount: totalFiles,
      dirCount: rootAggregate?.recursiveDirCount ?? session?.dirsDiscovered ?? 0,
      skippedCount: session?.skippedCount ?? 0,
      isStale:
          (session?.isStale ?? false) ||
          (session != null && session.status != ScanSessionStatus.completed),
      detailLevel: SnapshotDetailLevel.detailed,
      categoryBreakdown: rootBreakdownMap,
      folderSummaries: folderSummaries,
    );

    await v3Repo.upsertSnapshot(record, files: fileRecords);

    final retentionService = snapshotRetentionService;
    if (retentionService != null) {
      final policy = await retentionService.getPolicy();
      if (policy.autoCompact) {
        await retentionService.applyRetention(asOfUtc: utc);
      }
    }
  }

  static Map<String, int> _decodeBreakdownJson(String? rawJson) {
    if (rawJson == null || rawJson.isEmpty) {
      return const <String, int>{};
    }
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) {
        return const <String, int>{};
      }
      final result = <String, int>{};
      for (final entry in decoded.entries) {
        final value = entry.value;
        if (value is num) {
          result[entry.key] = value.toInt();
        } else if (value is Map<String, dynamic>) {
          final bytes = value['bytes'];
          if (bytes is num) {
            result[entry.key] = bytes.toInt();
          }
        }
      }
      return result;
    } catch (_) {
      return const <String, int>{};
    }
  }

  static String _encodeTimelineBreakdown(Map<String, int> breakdown) {
    final payload = <String, Map<String, int>>{};
    for (final entry in breakdown.entries) {
      if (entry.value > 0) {
        payload[entry.key] = <String, int>{'bytes': entry.value};
      }
    }
    return jsonEncode(payload);
  }
}

class _SharedIndexScanSession implements StorageScanSession {
  _SharedIndexScanSession({
    required this.scanner,
    required this.requestedRootPath,
    required this.forceFullRescan,
  });

  final SharedIndexStorageScanner scanner;
  final String? requestedRootPath;
  final bool forceFullRescan;

  final StreamController<ScanProgress> _progressController =
      StreamController<ScanProgress>.broadcast();
  final Completer<StorageScanSnapshot> _resultCompleter =
      Completer<StorageScanSnapshot>();

  bool _isPaused = false;
  bool _isCancelled = false;

  @override
  Stream<ScanProgress> get progress => _progressController.stream;

  @override
  Future<StorageScanSnapshot> get result => _resultCompleter.future;

  @override
  bool get isPaused => _isPaused;

  @override
  Future<void> pause() async {
    _isPaused = true;
    await scanner.coordinator.beginUserVisibleWork();
  }

  @override
  Future<void> resume() async {
    _isPaused = false;
    await scanner.coordinator.endUserVisibleWork();
  }

  @override
  Future<void> cancel() async {
    _isCancelled = true;
    await scanner.coordinator.cancelActiveScan();
  }

  Future<void> run() async {
    try {
      final resolvedRoot = await scanner._resolveRootPath(requestedRootPath);
      final checker = await ProtectedLocationChecker.load(
        scanner.protectedLocationsRepository,
        settingsService: scanner.settingsService,
      );

      IndexScanSnapshot? latest;
      final stream = scanner.coordinator.openRoot(
        IndexScanCoordinatorRequest(
          rootPath: resolvedRoot,
          protectedPaths: checker.userProtectedPaths,
          profileOverride: scanner.profileOverride,
          concurrencyOverride: scanner.concurrencyOverride,
          watcher: scanner.watcher,
          forceReconciliation: forceFullRescan,
        ),
      );

      await for (final snap in stream) {
        latest = snap;
        if (_isCancelled) {
          break;
        }
        if (!_progressController.isClosed) {
          _progressController.add(
            ScanProgress(
              scannedFiles: snap.accounting?.entryCount ?? snap.filesDiscovered,
              scannedBytes: snap.accounting?.logicalSizeBytes ?? 0,
              currentPath: snap.currentPath,
              isComplete: snap.isComplete && !snap.isRefreshing,
              isCancelled: _isCancelled,
              isPaused: _isPaused,
              isIncremental:
                  snap.completeness == ScanCompletenessState.cachedRefreshing,
            ),
          );
        }
      }

      if (_isCancelled) {
        if (!_progressController.isClosed) {
          _progressController.add(
            ScanProgress(
              scannedFiles: latest?.accounting?.entryCount ?? 0,
              scannedBytes: latest?.accounting?.logicalSizeBytes ?? 0,
              currentPath: latest?.currentPath ?? resolvedRoot,
              isCancelled: true,
            ),
          );
        }
        if (!_resultCompleter.isCompleted) {
          _resultCompleter.completeError(const ScanCancelledException());
        }
        return;
      }

      final rootEntry = await scanner.unifiedIndexRepository.getByPath(
        resolvedRoot,
      );
      final rootAggregate = rootEntry?.id == null
          ? null
          : await scanner.unifiedIndexRepository.getDirectoryAggregate(
              rootEntry!.id!,
            );
      final childAggregates = rootEntry?.id == null
          ? const <IndexDirectoryAggregate>[]
          : await scanner.unifiedIndexRepository.listChildAggregates(
              rootEntry!.id!,
              limit: 15,
            );

      final volumeStats = await scanner.diskSpaceProvider.getVolumeStats(
        resolvedRoot,
      );
      final categories = scanner._buildCategoriesFromBreakdown(
        SharedIndexStorageScanner._decodeBreakdownJson(
          rootAggregate?.categoryBreakdownJson,
        ),
      );
      final biggestFolders = await scanner._buildBiggestFolders(
        childAggregates,
      );
      final totalBytes =
          rootAggregate?.logicalSizeBytes ??
          latest?.accounting?.logicalSizeBytes ??
          0;
      final totalFiles =
          rootAggregate?.recursiveFileCount ??
          latest?.accounting?.entryCount ??
          0;
      final scannedAt = scanner._clock().toUtc();

      await scanner.settingsService?.setString(
        SharedIndexStorageScanner._keyLastRoot,
        resolvedRoot,
      );
      await scanner._persistDailySnapshots(
        rootPath: resolvedRoot,
        scannedAt: scannedAt,
        rootAggregate: rootAggregate,
        biggestFolders: biggestFolders,
        childAggregates: childAggregates,
        volume: latest?.volume,
        session: latest?.session,
      );

      final snapshot = StorageScanSnapshot(
        rootPath: resolvedRoot,
        volumeStats: volumeStats,
        categories: categories,
        biggestFolders: biggestFolders,
        totalScannedBytes: totalBytes,
        totalFiles: totalFiles,
        scannedAt: scannedAt,
        isFromCache: false,
      );

      if (!_progressController.isClosed) {
        _progressController.add(
          ScanProgress(
            scannedFiles: totalFiles,
            scannedBytes: totalBytes,
            currentPath: resolvedRoot,
            isComplete: true,
          ),
        );
      }
      if (!_resultCompleter.isCompleted) {
        _resultCompleter.complete(snapshot);
      }
    } catch (error, stackTrace) {
      if (!_resultCompleter.isCompleted) {
        _resultCompleter.completeError(error, stackTrace);
      }
    } finally {
      await _progressController.close();
    }
  }
}
