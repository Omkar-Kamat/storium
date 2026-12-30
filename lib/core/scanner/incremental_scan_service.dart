import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import '../../features/dashboard/domain/file_categorizer.dart';
import '../database/app_database.dart';
import '../database/app_database_schema.dart';
import '../database/models/unified_index_models.dart';
import '../database/repositories/index_scan_session_repository.dart';
import '../database/repositories/index_volume_repository.dart';
import '../database/repositories/unified_index_repository.dart';
import '../services/protected_location_checker.dart';
import 'directory_enumerator.dart';
import 'enumeration_models.dart';
import 'filesystem_watcher.dart';
import 'parallel_directory_enumerator.dart';
import 'posix_lstat.dart';

/// Strategy used for an incremental refresh (SCN-09, SCN-10).
enum IncrementalRefreshMode {
  /// Watcher was active with zero dirty paths and no reconciliation flags.
  noChangesFastPath,

  /// Watcher was active and only dirty directories/paths were inspected.
  targetedWatcher,

  /// Full tree reconciliation was executed (overflow, watcher loss, offline
  /// changes, changes during scan, or forced).
  fullReconciliation,

  /// Target root/volume is unavailable or disconnected; indexed entries were
  /// preserved without pruning.
  offlineVolume,
}

/// Request to refresh only what changed in the unified index (SCN-09..11,
/// IDX-12).
class IncrementalRefreshRequest {
  /// Creates an [IncrementalRefreshRequest].
  const IncrementalRefreshRequest({
    required this.rootPath,
    this.watcher,
    this.forceReconciliation = false,
    this.volumeKey,
    this.mountPath,
    this.volumeLabel = '',
    this.filesystemType = '',
    this.isRemovable = false,
    this.protectedPaths = const <String>[],
    this.homeDirectoryPath,
    this.performanceProfile = ScanPerformanceProfile.balanced,
    this.concurrencyOverride,
    this.crossMountBoundaries = false,
    this.includeSymlinks = false,
  });

  /// Root directory to refresh.
  final String rootPath;

  /// Optional active [FilesystemWatcher] to drain events from.
  final FilesystemWatcher? watcher;

  /// Forces full tree reconciliation even if [watcher] has no dirty events.
  final bool forceReconciliation;

  /// Stable volume identifier; defaults to [mountPath] or [rootPath].
  final String? volumeKey;

  /// Mount point path; defaults to [rootPath].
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

  /// Resource profile for reconciliation enumeration.
  final ScanPerformanceProfile performanceProfile;

  /// Optional explicit worker count override for reconciliation enumeration.
  final int? concurrencyOverride;

  /// Whether to cross filesystem mount boundaries.
  final bool crossMountBoundaries;

  /// Whether to include symlink entries.
  final bool includeSymlinks;
}

/// Outcome of an incremental refresh or reconciliation run.
class IncrementalRefreshResult {
  /// Creates an [IncrementalRefreshResult].
  const IncrementalRefreshResult({
    required this.sessionId,
    required this.volumeId,
    required this.generation,
    required this.mode,
    required this.coverageStatus,
    required this.isStale,
    required this.isVolumeOffline,
    required this.createdCount,
    required this.changedCount,
    required this.movedCount,
    required this.deletedCount,
    required this.unchangedCount,
    required this.inodeReuseCount,
    required this.invalidatedAnalysisCount,
    required this.elapsedMs,
    this.reconciliationReason,
  });

  /// Incremental scan session ID, or `0` on no-op fast path.
  final int sessionId;

  /// Target volume ID.
  final int volumeId;

  /// Generation number used or current generation on fast path.
  final int generation;

  /// Refresh strategy executed.
  final IncrementalRefreshMode mode;

  /// Enumeration coverage status.
  final EnumerationCoverageStatus coverageStatus;

  /// Whether the resulting index state is stale (partial/cancelled).
  final bool isStale;

  /// Whether the target volume/root was offline.
  final bool isVolumeOffline;

  /// Newly created entries added to the index.
  final int createdCount;

  /// Existing entries whose metadata or content changed.
  final int changedCount;

  /// Entries detected as moved or renamed via validated `(dev, inode)`.
  final int movedCount;

  /// Entries removed from the index after disappearing from disk.
  final int deletedCount;

  /// Existing entries verified unchanged during this refresh.
  final int unchangedCount;

  /// Disappeared/appeared pairs sharing `(dev, inode)` that were rejected as
  /// moves due to inode reuse.
  final int inodeReuseCount;

  /// Cached `index_entry_analysis` rows invalidated due to content/inode
  /// changes or inode reuse.
  final int invalidatedAnalysisCount;

  /// Diagnostic reason if reconciliation ran.
  final String? reconciliationReason;

  /// Wall-clock duration in milliseconds.
  final int elapsedMs;
}

/// Pure-Dart service for incremental index refreshes, Linux filesystem
/// notification draining, move/rename identity validation, and missed-event
/// reconciliation (SCN-09 to SCN-11, IDX-12).
abstract interface class IncrementalScanService {
  /// Refreshes only what changed under [IncrementalRefreshRequest.rootPath].
  Future<IncrementalRefreshResult> refresh(IncrementalRefreshRequest request);
}

/// Default SQLite + [ParallelDirectoryEnumerator] + [PosixLstat]
/// implementation of [IncrementalScanService].
class DefaultIncrementalScanService implements IncrementalScanService {
  /// Creates a [DefaultIncrementalScanService].
  DefaultIncrementalScanService({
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
  Future<IncrementalRefreshResult> refresh(
    IncrementalRefreshRequest request,
  ) async {
    final stopwatch = Stopwatch()..start();
    final normalizedRoot = _normalizePath(request.rootPath);
    final volume = await _resolveOrCreateVolume(request, normalizedRoot);
    final volumeId = volume.id!;

    // Verify root accessibility; preserve entries on offline/disconnected drive.
    if (!Directory(normalizedRoot).existsSync()) {
      await _volumeRepository.setOnlineState(volumeId, isOnline: false);
      stopwatch.stop();
      return IncrementalRefreshResult(
        sessionId: 0,
        volumeId: volumeId,
        generation: await _latestGeneration(volumeId),
        mode: IncrementalRefreshMode.offlineVolume,
        coverageStatus: EnumerationCoverageStatus.partial,
        isStale: true,
        isVolumeOffline: true,
        createdCount: 0,
        changedCount: 0,
        movedCount: 0,
        deletedCount: 0,
        unchangedCount: 0,
        inodeReuseCount: 0,
        invalidatedAnalysisCount: 0,
        reconciliationReason: 'root_offline',
        elapsedMs: stopwatch.elapsedMilliseconds,
      );
    }

    await _volumeRepository.setOnlineState(volumeId, isOnline: true);

    final watcher = request.watcher;
    final watcherCoversRoot =
        watcher != null &&
        watcher.isWatching &&
        watcher.watchedRootPath == normalizedRoot;
    final events = watcherCoversRoot
        ? watcher.drainEvents()
        : WatcherEventBatch.empty;

    // 0-dirty fast path when watcher is healthy and no reconciliation needed.
    if (!request.forceReconciliation && watcherCoversRoot && events.isEmpty) {
      final latestGen = await _latestGeneration(volumeId);
      if (latestGen > 0) {
        stopwatch.stop();
        return IncrementalRefreshResult(
          sessionId: 0,
          volumeId: volumeId,
          generation: latestGen,
          mode: IncrementalRefreshMode.noChangesFastPath,
          coverageStatus: EnumerationCoverageStatus.complete,
          isStale: false,
          isVolumeOffline: false,
          createdCount: 0,
          changedCount: 0,
          movedCount: 0,
          deletedCount: 0,
          unchangedCount: 0,
          inodeReuseCount: 0,
          invalidatedAnalysisCount: 0,
          elapsedMs: stopwatch.elapsedMilliseconds,
        );
      }
    }

    // Decide between targeted watcher refresh vs full reconciliation.
    final needsReconciliation =
        request.forceReconciliation ||
        !watcherCoversRoot ||
        events.needsReconciliation ||
        (await _latestGeneration(volumeId)) == 0;

    final reason = request.forceReconciliation
        ? 'forced_reconciliation'
        : !watcherCoversRoot
        ? 'watcher_inactive'
        : events.reconciliationReason;

    if (!needsReconciliation) {
      return _runTargetedRefresh(
        request: request,
        normalizedRoot: normalizedRoot,
        volume: volume,
        events: events,
        stopwatch: stopwatch,
      );
    }

    return _runFullReconciliation(
      request: request,
      normalizedRoot: normalizedRoot,
      volume: volume,
      reconciliationReason: reason,
      stopwatch: stopwatch,
    );
  }

  Future<IncrementalRefreshResult> _runTargetedRefresh({
    required IncrementalRefreshRequest request,
    required String normalizedRoot,
    required IndexVolume volume,
    required WatcherEventBatch events,
    required Stopwatch stopwatch,
  }) async {
    final volumeId = volume.id!;
    final latestGen = await _latestGeneration(volumeId);
    final session = await _sessionRepository.startSession(
      volumeId: volumeId,
      rootPath: normalizedRoot,
      kind: ScanKind.incremental,
    );
    final sessionId = session.id!;
    final generation = latestGen > 0 ? latestGen : session.generation;

    final checker = ProtectedLocationChecker(
      request.protectedPaths,
      homeDirectoryPath: request.homeDirectoryPath,
    );
    final lstat = PosixLstat();
    final helper = _IncrementalDbHelper(
      db: _database.raw,
      volumeId: volumeId,
      sessionId: sessionId,
      generation: generation,
      rootPath: normalizedRoot,
    );

    var createdCount = 0;
    var changedCount = 0;
    var movedCount = 0;
    var deletedCount = 0;
    var unchangedCount = 0;
    var inodeReuseCount = 0;
    var invalidatedAnalysisCount = 0;

    try {
      final dirsToInspect = <String>{};
      for (final dir in events.dirtyDirectories) {
        final norm = _normalizePath(dir);
        if (_isWithinOrEqualRoot(norm, normalizedRoot) &&
            !checker.isProtected(norm, operation: ProtectedOperation.scan)) {
          dirsToInspect.add(norm);
        }
      }
      for (final path in events.dirtyPaths) {
        final norm = _normalizePath(path);
        if (!_isWithinOrEqualRoot(norm, normalizedRoot) ||
            checker.isProtected(norm, operation: ProtectedOperation.scan)) {
          continue;
        }
        final parent = _parentPath(norm);
        if (parent.isNotEmpty &&
            _isWithinOrEqualRoot(parent, normalizedRoot) &&
            !checker.isProtected(parent, operation: ProtectedOperation.scan)) {
          dirsToInspect.add(parent);
        }
        if (Directory(norm).existsSync()) {
          dirsToInspect.add(norm);
        }
      }

      // Expand any newly created subdirectories not yet in the index so
      // `mkdir -p` or fast copies are fully captured.
      final expandedDirs = Queue<String>.from(dirsToInspect);
      final visitedInspectDirs = <String>{};
      final diskChildrenByDir = <String, List<_DiskChild>>{};

      while (expandedDirs.isNotEmpty) {
        final dirPath = expandedDirs.removeFirst();
        if (!visitedInspectDirs.add(dirPath)) {
          continue;
        }
        if (!Directory(dirPath).existsSync()) {
          continue;
        }

        final children = <_DiskChild>[];
        try {
          final entities = Directory(dirPath).listSync(followLinks: false);
          for (final entity in entities) {
            final childPath = _normalizePath(entity.path);
            if (checker.isProtected(
              childPath,
              operation: ProtectedOperation.scan,
            )) {
              continue;
            }
            final stat = lstat.lstat(childPath);
            if (stat == null) {
              continue;
            }
            if (stat.kind == EnumeratedEntryKind.symlink &&
                !request.includeSymlinks) {
              continue;
            }
            if (stat.kind == EnumeratedEntryKind.other) {
              continue;
            }
            children.add(_DiskChild(path: childPath, stat: stat));
            if (stat.kind == EnumeratedEntryKind.directory) {
              final existingDir = helper.selectEntryByPath(childPath);
              if (existingDir == null &&
                  !visitedInspectDirs.contains(childPath)) {
                expandedDirs.add(childPath);
              }
            }
          }
        } on FileSystemException {
          // Directory disappeared or became unreadable between event and stat.
        }
        diskChildrenByDir[dirPath] = children;
      }

      final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      final appeared = <_DiskChild>[];
      final missing = <_IndexedEntryRow>[];
      final movedHintPairs = <String, String>{
        for (final h in events.moveHints) h.fromPath: h.toPath,
      };

      _database.raw.execute('BEGIN IMMEDIATE');
      try {
        // Ensure inspected directories themselves exist in the index if on disk.
        for (final dirPath in visitedInspectDirs) {
          if (Directory(dirPath).existsSync()) {
            final dirStat = lstat.lstat(dirPath);
            if (dirStat != null &&
                dirStat.kind == EnumeratedEntryKind.directory) {
              final existingDir = helper.selectEntryByPath(dirPath);
              if (existingDir == null) {
                appeared.add(_DiskChild(path: dirPath, stat: dirStat));
              } else {
                final dirChanged = _hasMetadataChanged(existingDir, dirStat);
                if (dirChanged) {
                  helper.updateExistingEntry(
                    existing: existingDir,
                    stat: dirStat,
                    categoryKey: 'folder',
                    nowMs: nowMs,
                  );
                }
              }
            }
          } else {
            final existingDir = helper.selectEntryByPath(dirPath);
            if (existingDir != null) {
              missing.add(existingDir);
            }
          }
        }

        // Compare direct children of each inspected directory.
        for (final entry in diskChildrenByDir.entries) {
          final dirPath = entry.key;
          final diskChildren = entry.value;
          final dirRow = helper.selectEntryByPath(dirPath);
          final indexedChildren = dirRow != null
              ? helper.selectDirectChildren(dirRow.id)
              : const <_IndexedEntryRow>[];

          final indexedByPath = <String, _IndexedEntryRow>{
            for (final row in indexedChildren) row.path: row,
          };
          final seenPaths = <String>{};

          for (final diskChild in diskChildren) {
            seenPaths.add(diskChild.path);
            final existing = indexedByPath[diskChild.path];
            if (existing == null) {
              appeared.add(diskChild);
              continue;
            }
            if (!_hasMetadataChanged(existing, diskChild.stat)) {
              unchangedCount++;
              continue;
            }

            if (_hasContentOrIdentityChanged(existing, diskChild.stat)) {
              invalidatedAnalysisCount += helper.deleteAnalysis(existing.id);
            }
            final categoryKey =
                diskChild.stat.kind == EnumeratedEntryKind.directory
                ? 'folder'
                : FileCategorizer.categorize(diskChild.path).storageKey;
            helper.updateExistingEntry(
              existing: existing,
              stat: diskChild.stat,
              categoryKey: categoryKey,
              nowMs: nowMs,
            );
            changedCount++;
          }

          for (final indexedChild in indexedChildren) {
            if (!seenPaths.contains(indexedChild.path)) {
              missing.add(indexedChild);
            }
          }
        }

        // Resolve moves/renames with validated (dev, ino) & inode-reuse guard.
        final missingById = <int, _IndexedEntryRow>{
          for (final m in missing) m.id: m,
        };
        final resolvedMissingIds = <int>{};
        final resolvedAppearedPaths = <String>{};

        // Also check moveHints where the source or destination might not have
        // been in missing/appeared yet (e.g. moved out/in).
        for (final hint in events.moveHints) {
          if (resolvedAppearedPaths.contains(hint.toPath)) {
            continue;
          }
          final toStat = lstat.lstat(hint.toPath);
          final fromRow = helper.selectEntryByPath(hint.fromPath);
          if (toStat != null && fromRow != null) {
            if (!FileSystemEntity.isDirectorySync(hint.fromPath) &&
                !File(hint.fromPath).existsSync()) {
              if (_isValidMove(fromRow, toStat, lstat)) {
                helper.applyValidatedMove(
                  oldEntry: fromRow,
                  newPath: hint.toPath,
                  newStat: toStat,
                  nowMs: nowMs,
                );
                resolvedMissingIds.add(fromRow.id);
                resolvedAppearedPaths.add(hint.toPath);
                movedCount++;
              } else if (fromRow.deviceId == toStat.deviceId &&
                  fromRow.inode == toStat.inode) {
                inodeReuseCount++;
              }
            }
          }
        }

        // Match remaining appeared entries against missing entries or DB inode.
        for (final item in appeared) {
          if (resolvedAppearedPaths.contains(item.path)) {
            continue;
          }
          if (item.stat.deviceId == null || item.stat.inode == null) {
            continue;
          }

          _IndexedEntryRow? matchedOld;
          // 1. Check missing entries from inspected dirs first.
          for (final candidate in missingById.values) {
            if (resolvedMissingIds.contains(candidate.id)) {
              continue;
            }
            if (candidate.deviceId == item.stat.deviceId &&
                candidate.inode == item.stat.inode) {
              if (_isValidMove(candidate, item.stat, lstat)) {
                matchedOld = candidate;
                break;
              } else {
                inodeReuseCount++;
              }
            }
          }

          // 2. Fallback: look up by (volume_id, device_id, inode) in SQLite.
          if (matchedOld == null) {
            final dbCandidates = helper.selectByInode(
              item.stat.deviceId!,
              item.stat.inode!,
            );
            for (final candidate in dbCandidates) {
              if (resolvedMissingIds.contains(candidate.id)) {
                continue;
              }
              final oldStillExists = lstat.lstat(candidate.path) != null;
              if (oldStillExists) {
                continue;
              }
              if (_isValidMove(candidate, item.stat, lstat)) {
                matchedOld = candidate;
                break;
              } else {
                inodeReuseCount++;
              }
            }
          }

          // Silence unused variable warning if hint map wasn't needed directly.
          movedHintPairs.containsKey(item.path);

          if (matchedOld != null) {
            helper.applyValidatedMove(
              oldEntry: matchedOld,
              newPath: item.path,
              newStat: item.stat,
              nowMs: nowMs,
            );
            resolvedMissingIds.add(matchedOld.id);
            resolvedAppearedPaths.add(item.path);
            movedCount++;
          }
        }

        // Delete remaining unmatched missing entries (directories deepest-first
        // or checking existence so already-cascaded children are skipped).
        for (final m in missingById.values) {
          if (resolvedMissingIds.contains(m.id)) {
            continue;
          }
          // Re-check existence in case an ancestor dir deletion cascaded it.
          if (helper.selectEntryById(m.id) == null) {
            continue;
          }
          // Confirm it really does not exist on disk.
          if (lstat.lstat(m.path) != null) {
            continue;
          }
          invalidatedAnalysisCount += helper.countAnalysisForSubtreeOrEntry(m);
          helper.deleteEntryWithAggregates(m, nowMs: nowMs);
          deletedCount++;
        }

        // Insert remaining unmatched appeared entries (directories shallowest
        // first so parents exist before children).
        final remainingAppeared = appeared
            .where((a) => !resolvedAppearedPaths.contains(a.path))
            .toList(growable: false)
          ..sort((a, b) => a.path.length.compareTo(b.path.length));

        for (final a in remainingAppeared) {
          if (helper.selectEntryByPath(a.path) != null) {
            continue;
          }
          final categoryKey = a.stat.kind == EnumeratedEntryKind.directory
              ? 'folder'
              : FileCategorizer.categorize(a.path).storageKey;
          helper.insertNewEntry(
            path: a.path,
            stat: a.stat,
            categoryKey: categoryKey,
            nowMs: nowMs,
          );
          createdCount++;
        }

        _database.raw.execute('COMMIT');
      } catch (e) {
        _safeRollback();
        rethrow;
      }

      await _sessionRepository.finishSession(sessionId);
      await _markVolumeScanned(volume);

      stopwatch.stop();
      return IncrementalRefreshResult(
        sessionId: sessionId,
        volumeId: volumeId,
        generation: generation,
        mode: IncrementalRefreshMode.targetedWatcher,
        coverageStatus: EnumerationCoverageStatus.complete,
        isStale: false,
        isVolumeOffline: false,
        createdCount: createdCount,
        changedCount: changedCount,
        movedCount: movedCount,
        deletedCount: deletedCount,
        unchangedCount: unchangedCount,
        inodeReuseCount: inodeReuseCount,
        invalidatedAnalysisCount: invalidatedAnalysisCount,
        elapsedMs: stopwatch.elapsedMilliseconds,
      );
    } finally {
      helper.close();
      lstat.dispose();
    }
  }

  Future<IncrementalRefreshResult> _runFullReconciliation({
    required IncrementalRefreshRequest request,
    required String normalizedRoot,
    required IndexVolume volume,
    required String? reconciliationReason,
    required Stopwatch stopwatch,
  }) async {
    final volumeId = volume.id!;
    final session = await _sessionRepository.startSession(
      volumeId: volumeId,
      rootPath: normalizedRoot,
      kind: ScanKind.incremental,
    );
    final sessionId = session.id!;
    final generation = session.generation;

    final helper = _IncrementalDbHelper(
      db: _database.raw,
      volumeId: volumeId,
      sessionId: sessionId,
      generation: generation,
      rootPath: normalizedRoot,
    );
    final lstat = PosixLstat();

    var createdCount = 0;
    var changedCount = 0;
    var movedCount = 0;
    var deletedCount = 0;
    var unchangedCount = 0;
    var inodeReuseCount = 0;
    var invalidatedAnalysisCount = 0;

    final enumSession = _enumerator.enumerate(
      EnumerationRequest(
        rootPath: normalizedRoot,
        protectedPaths: request.protectedPaths,
        homeDirectoryPath: request.homeDirectoryPath,
        performanceProfile: request.performanceProfile,
        concurrencyOverride: request.concurrencyOverride,
        crossMountBoundaries: request.crossMountBoundaries,
        includeSymlinks: request.includeSymlinks,
        includeDirectories: true,
      ),
    );

    try {
      await for (final batch in enumSession.batches) {
        final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
        _database.raw.execute('BEGIN IMMEDIATE');
        try {
          for (final entry in batch.entries) {
            final existing = helper.selectEntryByPath(entry.path);
            if (existing == null) {
              helper.insertEnumeratedEntry(entry, nowMs: nowMs);
              createdCount++;
              continue;
            }

            if (!_hasEnumeratedMetadataChanged(existing, entry)) {
              helper.touchGeneration(existing.id, nowMs: nowMs);
              unchangedCount++;
              continue;
            }

            if (_hasEnumeratedContentOrIdentityChanged(existing, entry)) {
              invalidatedAnalysisCount += helper.deleteAnalysis(existing.id);
            }
            helper.updateExistingEnumeratedEntry(
              existing: existing,
              entry: entry,
              nowMs: nowMs,
            );
            changedCount++;
          }
          _database.raw.execute('COMMIT');
        } catch (_) {
          _safeRollback();
          rethrow;
        }
      }

      final enumResult = await enumSession.result;
      final isComplete =
          enumResult.coverageStatus == EnumerationCoverageStatus.complete;

      if (!isComplete) {
        await _indexRepository.markUnseenAsStale(
          volumeId: volumeId,
          currentGeneration: generation,
          rootPathPrefix: normalizedRoot,
        );
        await _sessionRepository.finishSession(
          sessionId,
          status: enumResult.coverageStatus == EnumerationCoverageStatus.cancelled
              ? ScanSessionStatus.cancelled
              : ScanSessionStatus.incomplete,
        );
        await _sessionRepository.markStale(sessionId);

        stopwatch.stop();
        return IncrementalRefreshResult(
          sessionId: sessionId,
          volumeId: volumeId,
          generation: generation,
          mode: IncrementalRefreshMode.fullReconciliation,
          coverageStatus: enumResult.coverageStatus,
          isStale: true,
          isVolumeOffline: false,
          createdCount: createdCount,
          changedCount: changedCount,
          movedCount: movedCount,
          deletedCount: deletedCount,
          unchangedCount: unchangedCount,
          inodeReuseCount: inodeReuseCount,
          invalidatedAnalysisCount: invalidatedAnalysisCount,
          reconciliationReason: reconciliationReason,
          elapsedMs: stopwatch.elapsedMilliseconds,
        );
      }

      // Complete coverage: reconcile unseen (missing) entries against newly
      // created entries in this generation for move/rename detection.
      final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      final missingEntries = helper.selectUnseenEntriesUnderRoot(
        normalizedRoot,
        generation,
      );

      if (missingEntries.isNotEmpty) {
        _database.raw.execute('BEGIN IMMEDIATE');
        try {
          for (final oldEntry in missingEntries) {
            if (helper.selectEntryById(oldEntry.id) == null) {
              continue;
            }
            var matchedMove = false;
            if (oldEntry.deviceId != null && oldEntry.inode != null) {
              final newCandidates = helper.selectCurrentGenByInode(
                oldEntry.deviceId!,
                oldEntry.inode!,
                generation,
              );
              for (final newCandidate in newCandidates) {
                if (_isValidMoveBetweenRows(oldEntry, newCandidate)) {
                  // Migrate analysis from oldEntry.id -> newCandidate.id!
                  helper.migrateAnalysis(
                    fromEntryId: oldEntry.id,
                    toEntryId: newCandidate.id,
                  );
                  helper.deleteEntryWithAggregates(oldEntry, nowMs: nowMs);
                  movedCount++;
                  if (createdCount > 0) {
                    createdCount--;
                  }
                  matchedMove = true;
                  break;
                } else {
                  inodeReuseCount++;
                }
              }
            }

            if (!matchedMove) {
              invalidatedAnalysisCount += helper.countAnalysisForSubtreeOrEntry(
                oldEntry,
              );
              helper.deleteEntryWithAggregates(oldEntry, nowMs: nowMs);
              deletedCount++;
            }
          }
          _database.raw.execute('COMMIT');
        } catch (_) {
          _safeRollback();
          rethrow;
        }
      }

      await _sessionRepository.finishSession(sessionId);
      await _markVolumeScanned(volume);

      stopwatch.stop();
      return IncrementalRefreshResult(
        sessionId: sessionId,
        volumeId: volumeId,
        generation: generation,
        mode: IncrementalRefreshMode.fullReconciliation,
        coverageStatus: EnumerationCoverageStatus.complete,
        isStale: false,
        isVolumeOffline: false,
        createdCount: createdCount,
        changedCount: changedCount,
        movedCount: movedCount,
        deletedCount: deletedCount,
        unchangedCount: unchangedCount,
        inodeReuseCount: inodeReuseCount,
        invalidatedAnalysisCount: invalidatedAnalysisCount,
        reconciliationReason: reconciliationReason,
        elapsedMs: stopwatch.elapsedMilliseconds,
      );
    } finally {
      helper.close();
      lstat.dispose();
    }
  }

  Future<void> _markVolumeScanned(IndexVolume volume) async {
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    await _volumeRepository.upsertVolume(
      volume.copyWith(
        isOnline: true,
        lastSeenAt: nowMs,
        lastScannedAt: nowMs,
        updatedAt: nowMs,
      ),
    );
  }

  Future<IndexVolume> _resolveOrCreateVolume(
    IncrementalRefreshRequest request,
    String normalizedRoot,
  ) async {
    final mountPath = _normalizePath(request.mountPath ?? normalizedRoot);
    final volumeKey = request.volumeKey ?? 'path:$mountPath';
    final existing = await _volumeRepository.getByKey(volumeKey);
    if (existing != null) {
      return existing;
    }
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    return _volumeRepository.upsertVolume(
      IndexVolume(
        volumeKey: volumeKey,
        mountPath: mountPath,
        label: request.volumeLabel,
        filesystemType: request.filesystemType,
        isRemovable: request.isRemovable,
        lastSeenAt: nowMs,
        createdAt: nowMs,
        updatedAt: nowMs,
      ),
    );
  }

  Future<int> _latestGeneration(int volumeId) async {
    final latest = await _sessionRepository.getLatestForVolume(volumeId);
    return latest?.generation ?? 0;
  }

  void _safeRollback() {
    try {
      _database.raw.execute('ROLLBACK');
    } catch (_) {
      // Ignore if SQLite already rolled back.
    }
  }

  static bool _hasMetadataChanged(
    _IndexedEntryRow existing,
    PosixStatResult stat,
  ) {
    return existing.entryKind != _toIndexKind(stat.kind).dbValue ||
        existing.deviceId != stat.deviceId ||
        existing.inode != stat.inode ||
        existing.linkCount != stat.linkCount ||
        existing.logicalSizeBytes != stat.logicalSizeBytes ||
        existing.modifiedAtMs != stat.modifiedAtMs ||
        existing.changedAtMs != stat.changedAtMs ||
        existing.permissions != stat.permissions;
  }

  static bool _hasContentOrIdentityChanged(
    _IndexedEntryRow existing,
    PosixStatResult stat,
  ) {
    return existing.entryKind != _toIndexKind(stat.kind).dbValue ||
        existing.deviceId != stat.deviceId ||
        existing.inode != stat.inode ||
        existing.logicalSizeBytes != stat.logicalSizeBytes ||
        existing.modifiedAtMs != stat.modifiedAtMs;
  }

  static bool _hasEnumeratedMetadataChanged(
    _IndexedEntryRow existing,
    EnumeratedEntry entry,
  ) {
    return existing.entryKind != _toIndexKind(entry.kind).dbValue ||
        existing.deviceId != entry.deviceId ||
        existing.inode != entry.inode ||
        existing.linkCount != entry.linkCount ||
        existing.logicalSizeBytes != entry.logicalSizeBytes ||
        existing.modifiedAtMs != entry.modifiedAtMs ||
        existing.changedAtMs != entry.changedAtMs ||
        existing.permissions != entry.permissions;
  }

  static bool _hasEnumeratedContentOrIdentityChanged(
    _IndexedEntryRow existing,
    EnumeratedEntry entry,
  ) {
    return existing.entryKind != _toIndexKind(entry.kind).dbValue ||
        existing.deviceId != entry.deviceId ||
        existing.inode != entry.inode ||
        existing.logicalSizeBytes != entry.logicalSizeBytes ||
        existing.modifiedAtMs != entry.modifiedAtMs;
  }

  /// Validates a move/rename using `(st_dev, st_ino)` while guarding against
  /// inode reuse (SCN-11).
  static bool _isValidMove(
    _IndexedEntryRow oldEntry,
    PosixStatResult newStat,
    PosixLstat lstat,
  ) {
    if (oldEntry.deviceId == null ||
        oldEntry.inode == null ||
        newStat.deviceId == null ||
        newStat.inode == null) {
      return false;
    }
    if (oldEntry.deviceId != newStat.deviceId ||
        oldEntry.inode != newStat.inode) {
      return false;
    }
    if (oldEntry.entryKind != _toIndexKind(newStat.kind).dbValue) {
      return false;
    }
    // Guard against hard-link creation: if oldPath still exists, not a move.
    if (lstat.lstat(oldEntry.path) != null) {
      return false;
    }
    if (oldEntry.entryKind == IndexEntryKind.file.dbValue) {
      // Genuine rename/move preserves size and mtime; inode reuse changes
      // size and/or mtime.
      if (oldEntry.logicalSizeBytes != newStat.logicalSizeBytes ||
          oldEntry.modifiedAtMs != newStat.modifiedAtMs) {
        return false;
      }
    }
    return true;
  }

  static bool _isValidMoveBetweenRows(
    _IndexedEntryRow oldEntry,
    _IndexedEntryRow newEntry,
  ) {
    if (oldEntry.deviceId == null ||
        oldEntry.inode == null ||
        newEntry.deviceId == null ||
        newEntry.inode == null) {
      return false;
    }
    if (oldEntry.deviceId != newEntry.deviceId ||
        oldEntry.inode != newEntry.inode) {
      return false;
    }
    if (oldEntry.entryKind != newEntry.entryKind) {
      return false;
    }
    if (oldEntry.entryKind == IndexEntryKind.file.dbValue) {
      if (oldEntry.logicalSizeBytes != newEntry.logicalSizeBytes ||
          oldEntry.modifiedAtMs != newEntry.modifiedAtMs) {
        return false;
      }
    }
    return true;
  }

  static IndexEntryKind _toIndexKind(EnumeratedEntryKind kind) {
    switch (kind) {
      case EnumeratedEntryKind.file:
        return IndexEntryKind.file;
      case EnumeratedEntryKind.directory:
        return IndexEntryKind.directory;
      case EnumeratedEntryKind.symlink:
        return IndexEntryKind.symlink;
      case EnumeratedEntryKind.other:
        return IndexEntryKind.other;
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

  static bool _isWithinOrEqualRoot(String candidate, String root) {
    if (root == '/') {
      return candidate.startsWith('/');
    }
    return candidate == root || candidate.startsWith('$root/');
  }
}

class _DiskChild {
  const _DiskChild({required this.path, required this.stat});

  final String path;
  final PosixStatResult stat;
}

class _IndexedEntryRow {
  const _IndexedEntryRow({
    required this.id,
    required this.parentId,
    required this.path,
    required this.name,
    required this.entryKind,
    required this.category,
    required this.deviceId,
    required this.inode,
    required this.linkCount,
    required this.logicalSizeBytes,
    required this.allocatedSizeBytes,
    required this.modifiedAtMs,
    required this.changedAtMs,
    required this.permissions,
  });

  factory _IndexedEntryRow.fromRow(Row row) {
    return _IndexedEntryRow(
      id: row.columnAt(0)! as int,
      parentId: row.columnAt(1) as int?,
      path: row.columnAt(2)! as String,
      name: row.columnAt(3)! as String,
      entryKind: row.columnAt(4)! as String,
      category: row.columnAt(5)! as String,
      deviceId: row.columnAt(6) as int?,
      inode: row.columnAt(7) as int?,
      linkCount: row.columnAt(8)! as int,
      logicalSizeBytes: row.columnAt(9)! as int,
      allocatedSizeBytes: row.columnAt(10)! as int,
      modifiedAtMs: row.columnAt(11)! as int,
      changedAtMs: row.columnAt(12) as int?,
      permissions: row.columnAt(13) as int?,
    );
  }

  final int id;
  final int? parentId;
  final String path;
  final String name;
  final String entryKind;
  final String category;
  final int? deviceId;
  final int? inode;
  final int linkCount;
  final int logicalSizeBytes;
  final int allocatedSizeBytes;
  final int modifiedAtMs;
  final int? changedAtMs;
  final int? permissions;
}

class _AggDelta {
  int directFiles = 0;
  int directDirs = 0;
  int recursiveFiles = 0;
  int recursiveDirs = 0;
  int logicalBytes = 0;
  int allocatedBytes = 0;
  int uniqueInodes = 0;
  final Map<String, int> categoryBytes = <String, int>{};

  void addCategory(String category, int bytes) {
    if (bytes == 0) {
      return;
    }
    categoryBytes[category] = (categoryBytes[category] ?? 0) + bytes;
  }
}

class _IncrementalDbHelper {
  _IncrementalDbHelper({
    required this._db,
    required this.volumeId,
    required this.sessionId,
    required this.generation,
    required this.rootPath,
  }) {
    const cols =
        'id, parent_id, path, name, entry_kind, category, device_id, inode, '
        'link_count, logical_size_bytes, allocated_size_bytes, modified_at, '
        'changed_at, permissions';
    _selectByPathStmt = _db.prepare(
      'SELECT $cols FROM ${AppDatabaseSchema.indexEntriesTable} WHERE path = ?',
    );
    _selectByIdStmt = _db.prepare(
      'SELECT $cols FROM ${AppDatabaseSchema.indexEntriesTable} WHERE id = ?',
    );
    _selectDirectChildrenStmt = _db.prepare(
      'SELECT $cols FROM ${AppDatabaseSchema.indexEntriesTable} '
      'WHERE parent_id = ?',
    );
    _selectByInodeStmt = _db.prepare(
      'SELECT $cols FROM ${AppDatabaseSchema.indexEntriesTable} '
      'WHERE volume_id = ? AND device_id = ? AND inode = ?',
    );
    _selectCurrentGenByInodeStmt = _db.prepare(
      'SELECT $cols FROM ${AppDatabaseSchema.indexEntriesTable} '
      'WHERE volume_id = ? AND device_id = ? AND inode = ? '
      'AND scan_generation = ?',
    );
    _touchGenStmt = _db.prepare(
      'UPDATE ${AppDatabaseSchema.indexEntriesTable} '
      'SET scan_generation = ?, last_seen_session_id = ?, '
      "freshness_state = 'fresh', indexed_at = ? WHERE id = ?",
    );
    _insertStmt = _db.prepare(
      'INSERT INTO ${AppDatabaseSchema.indexEntriesTable} '
      '(volume_id, parent_id, path, name, entry_kind, category, device_id, '
      'inode, link_count, is_hard_linked, logical_size_bytes, '
      'allocated_size_bytes, modified_at, changed_at, permissions, is_hidden, '
      'scan_generation, last_seen_session_id, freshness_state, indexed_at) '
      "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'fresh', ?)",
    );
    _updateStmt = _db.prepare(
      'UPDATE ${AppDatabaseSchema.indexEntriesTable} '
      'SET parent_id = ?, name = ?, entry_kind = ?, category = ?, '
      'device_id = ?, inode = ?, link_count = ?, is_hard_linked = ?, '
      'logical_size_bytes = ?, allocated_size_bytes = ?, modified_at = ?, '
      'changed_at = ?, permissions = ?, is_hidden = ?, scan_generation = ?, '
      "last_seen_session_id = ?, freshness_state = 'fresh', indexed_at = ? "
      'WHERE id = ?',
    );
    _moveRowStmt = _db.prepare(
      'UPDATE ${AppDatabaseSchema.indexEntriesTable} '
      'SET parent_id = ?, path = ?, name = ?, changed_at = ?, '
      'scan_generation = ?, last_seen_session_id = ?, '
      "freshness_state = 'fresh', indexed_at = ? WHERE id = ?",
    );
    _deleteByIdStmt = _db.prepare(
      'DELETE FROM ${AppDatabaseSchema.indexEntriesTable} WHERE id = ?',
    );
    _deleteAnalysisStmt = _db.prepare(
      'DELETE FROM ${AppDatabaseSchema.indexEntryAnalysisTable} '
      'WHERE entry_id = ?',
    );
    _migrateAnalysisStmt = _db.prepare(
      'UPDATE OR IGNORE ${AppDatabaseSchema.indexEntryAnalysisTable} '
      'SET entry_id = ? WHERE entry_id = ?',
    );
    _selectParentIdStmt = _db.prepare(
      'SELECT parent_id FROM ${AppDatabaseSchema.indexEntriesTable} '
      'WHERE id = ?',
    );
    _selectAggregateStmt = _db.prepare(
      'SELECT direct_file_count, direct_dir_count, recursive_file_count, '
      'recursive_dir_count, logical_size_bytes, allocated_size_bytes, '
      'unique_inode_count, category_breakdown_json '
      'FROM ${AppDatabaseSchema.indexDirectoryAggregatesTable} '
      'WHERE directory_id = ?',
    );
    _upsertAggregateStmt = _db.prepare(
      'INSERT INTO ${AppDatabaseSchema.indexDirectoryAggregatesTable} '
      '(directory_id, volume_id, direct_file_count, direct_dir_count, '
      'recursive_file_count, recursive_dir_count, logical_size_bytes, '
      'allocated_size_bytes, unique_inode_count, category_breakdown_json, '
      'scan_generation, computed_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(directory_id) DO UPDATE SET '
      'direct_file_count = excluded.direct_file_count, '
      'direct_dir_count = excluded.direct_dir_count, '
      'recursive_file_count = excluded.recursive_file_count, '
      'recursive_dir_count = excluded.recursive_dir_count, '
      'logical_size_bytes = excluded.logical_size_bytes, '
      'allocated_size_bytes = excluded.allocated_size_bytes, '
      'unique_inode_count = excluded.unique_inode_count, '
      'category_breakdown_json = excluded.category_breakdown_json, '
      'scan_generation = excluded.scan_generation, '
      'computed_at = excluded.computed_at',
    );
    _selectInodeExistsStmt = _db.prepare(
      'SELECT 1 FROM ${AppDatabaseSchema.indexEntriesTable} '
      'WHERE volume_id = ? AND device_id = ? AND inode = ? LIMIT 1',
    );
  }

  final Database _db;
  final int volumeId;
  final int sessionId;
  final int generation;
  final String rootPath;

  late final PreparedStatement _selectByPathStmt;
  late final PreparedStatement _selectByIdStmt;
  late final PreparedStatement _selectDirectChildrenStmt;
  late final PreparedStatement _selectByInodeStmt;
  late final PreparedStatement _selectCurrentGenByInodeStmt;
  late final PreparedStatement _touchGenStmt;
  late final PreparedStatement _insertStmt;
  late final PreparedStatement _updateStmt;
  late final PreparedStatement _moveRowStmt;
  late final PreparedStatement _deleteByIdStmt;
  late final PreparedStatement _deleteAnalysisStmt;
  late final PreparedStatement _migrateAnalysisStmt;
  late final PreparedStatement _selectParentIdStmt;
  late final PreparedStatement _selectAggregateStmt;
  late final PreparedStatement _upsertAggregateStmt;
  late final PreparedStatement _selectInodeExistsStmt;

  _IndexedEntryRow? selectEntryByPath(String path) {
    final rows = _selectByPathStmt.select(<Object?>[path]);
    return rows.isEmpty ? null : _IndexedEntryRow.fromRow(rows.first);
  }

  _IndexedEntryRow? selectEntryById(int id) {
    final rows = _selectByIdStmt.select(<Object?>[id]);
    return rows.isEmpty ? null : _IndexedEntryRow.fromRow(rows.first);
  }

  List<_IndexedEntryRow> selectDirectChildren(int parentId) {
    final rows = _selectDirectChildrenStmt.select(<Object?>[parentId]);
    return rows.map(_IndexedEntryRow.fromRow).toList(growable: false);
  }

  List<_IndexedEntryRow> selectByInode(int deviceId, int inode) {
    final rows = _selectByInodeStmt.select(<Object?>[volumeId, deviceId, inode]);
    return rows.map(_IndexedEntryRow.fromRow).toList(growable: false);
  }

  List<_IndexedEntryRow> selectCurrentGenByInode(
    int deviceId,
    int inode,
    int gen,
  ) {
    final rows = _selectCurrentGenByInodeStmt.select(<Object?>[
      volumeId,
      deviceId,
      inode,
      gen,
    ]);
    return rows.map(_IndexedEntryRow.fromRow).toList(growable: false);
  }

  List<_IndexedEntryRow> selectUnseenEntriesUnderRoot(String root, int gen) {
    final prefix = root == '/' ? '/%' : '$root/%';
    final rows = _db.select(
      'SELECT id, parent_id, path, name, entry_kind, category, device_id, '
      'inode, link_count, logical_size_bytes, allocated_size_bytes, '
      'modified_at, changed_at, permissions '
      'FROM ${AppDatabaseSchema.indexEntriesTable} '
      'WHERE volume_id = ? AND scan_generation < ? '
      'AND (path = ? OR path LIKE ?) '
      'ORDER BY LENGTH(path) DESC',
      <Object?>[volumeId, gen, root, prefix],
    );
    return rows.map(_IndexedEntryRow.fromRow).toList(growable: false);
  }

  void touchGeneration(int entryId, {required int nowMs}) {
    _touchGenStmt.execute(<Object?>[generation, sessionId, nowMs, entryId]);
  }

  int deleteAnalysis(int entryId) {
    _deleteAnalysisStmt.execute(<Object?>[entryId]);
    return _db.updatedRows;
  }

  void migrateAnalysis({required int fromEntryId, required int toEntryId}) {
    _migrateAnalysisStmt.execute(<Object?>[toEntryId, fromEntryId]);
  }

  int countAnalysisForSubtreeOrEntry(_IndexedEntryRow entry) {
    if (entry.entryKind != IndexEntryKind.directory.dbValue) {
      final rows = _db.select(
        'SELECT 1 FROM ${AppDatabaseSchema.indexEntryAnalysisTable} '
        'WHERE entry_id = ?',
        <Object?>[entry.id],
      );
      return rows.length;
    }
    final prefix = entry.path == '/' ? '/%' : '${entry.path}/%';
    final rows = _db.select(
      'SELECT COUNT(*) FROM ${AppDatabaseSchema.indexEntryAnalysisTable} a '
      'INNER JOIN ${AppDatabaseSchema.indexEntriesTable} e '
      'ON e.id = a.entry_id '
      'WHERE e.volume_id = ? AND (e.id = ? OR e.path LIKE ?)',
      <Object?>[volumeId, entry.id, prefix],
    );
    return (rows.first.columnAt(0) as int?) ?? 0;
  }

  void insertNewEntry({
    required String path,
    required PosixStatResult stat,
    required String categoryKey,
    required int nowMs,
  }) {
    final parentPath = DefaultIncrementalScanService._parentPath(path);
    final parentId = _ensureParentChain(parentPath, nowMs: nowMs);
    final name = _basename(path);
    final kind = DefaultIncrementalScanService._toIndexKind(stat.kind);
    final isFile = kind == IndexEntryKind.file;
    final isHardLinked = stat.linkCount > 1;
    var effectiveAllocated = stat.allocatedSizeBytes;
    var uniqueInodeDelta = isFile ? 1 : 0;

    if (isFile &&
        isHardLinked &&
        stat.deviceId != null &&
        stat.inode != null) {
      final seen = _selectInodeExistsStmt.select(<Object?>[
        volumeId,
        stat.deviceId,
        stat.inode,
      ]);
      if (seen.isNotEmpty) {
        effectiveAllocated = 0;
        uniqueInodeDelta = 0;
      }
    }

    _insertStmt.execute(<Object?>[
      volumeId,
      parentId,
      path,
      name,
      kind.dbValue,
      categoryKey,
      stat.deviceId,
      stat.inode,
      stat.linkCount,
      isHardLinked ? 1 : 0,
      stat.logicalSizeBytes,
      effectiveAllocated,
      stat.modifiedAtMs,
      stat.changedAtMs,
      stat.permissions,
      name.startsWith('.') ? 1 : 0,
      generation,
      sessionId,
      nowMs,
    ]);

    if (parentId != null) {
      final d = _AggDelta();
      if (isFile) {
        d.directFiles = 1;
        d.recursiveFiles = 1;
        d.logicalBytes = stat.logicalSizeBytes;
        d.allocatedBytes = effectiveAllocated;
        d.uniqueInodes = uniqueInodeDelta;
        d.addCategory(categoryKey, stat.logicalSizeBytes);
      } else if (kind == IndexEntryKind.directory) {
        d.directDirs = 1;
        d.recursiveDirs = 1;
      }
      _propagateDelta(parentId, d, nowMs: nowMs);
    }
  }

  void insertEnumeratedEntry(EnumeratedEntry entry, {required int nowMs}) {
    final parentId = _ensureParentChain(entry.parentPath, nowMs: nowMs);
    final kind = DefaultIncrementalScanService._toIndexKind(entry.kind);
    final isFile = kind == IndexEntryKind.file;
    final isHardLinked = entry.linkCount > 1;
    var effectiveAllocated = entry.allocatedSizeBytes;
    var uniqueInodeDelta = isFile ? 1 : 0;

    if (isFile &&
        isHardLinked &&
        entry.deviceId != null &&
        entry.inode != null) {
      final seen = _selectInodeExistsStmt.select(<Object?>[
        volumeId,
        entry.deviceId,
        entry.inode,
      ]);
      if (seen.isNotEmpty) {
        effectiveAllocated = 0;
        uniqueInodeDelta = 0;
      }
    }

    _insertStmt.execute(<Object?>[
      volumeId,
      parentId,
      entry.path,
      entry.name,
      kind.dbValue,
      entry.categoryKey,
      entry.deviceId,
      entry.inode,
      entry.linkCount,
      isHardLinked ? 1 : 0,
      entry.logicalSizeBytes,
      effectiveAllocated,
      entry.modifiedAtMs,
      entry.changedAtMs,
      entry.permissions,
      entry.isHidden ? 1 : 0,
      generation,
      sessionId,
      nowMs,
    ]);

    if (parentId != null) {
      final d = _AggDelta();
      if (isFile) {
        d.directFiles = 1;
        d.recursiveFiles = 1;
        d.logicalBytes = entry.logicalSizeBytes;
        d.allocatedBytes = effectiveAllocated;
        d.uniqueInodes = uniqueInodeDelta;
        d.addCategory(entry.categoryKey, entry.logicalSizeBytes);
      } else if (kind == IndexEntryKind.directory) {
        d.directDirs = 1;
        d.recursiveDirs = 1;
      }
      _propagateDelta(parentId, d, nowMs: nowMs);
    }
  }

  void updateExistingEntry({
    required _IndexedEntryRow existing,
    required PosixStatResult stat,
    required String categoryKey,
    required int nowMs,
  }) {
    final kind = DefaultIncrementalScanService._toIndexKind(stat.kind);
    final isHardLinked = stat.linkCount > 1;
    final effectiveAllocated = isHardLinked
        ? existing.allocatedSizeBytes
        : stat.allocatedSizeBytes;
    final name = _basename(existing.path);

    _updateStmt.execute(<Object?>[
      existing.parentId,
      name,
      kind.dbValue,
      categoryKey,
      stat.deviceId,
      stat.inode,
      stat.linkCount,
      isHardLinked ? 1 : 0,
      stat.logicalSizeBytes,
      effectiveAllocated,
      stat.modifiedAtMs,
      stat.changedAtMs,
      stat.permissions,
      name.startsWith('.') ? 1 : 0,
      generation,
      sessionId,
      nowMs,
      existing.id,
    ]);

    _applyUpdateDelta(
      existing: existing,
      newKind: kind,
      newCategory: categoryKey,
      newLogical: stat.logicalSizeBytes,
      newAllocated: effectiveAllocated,
      nowMs: nowMs,
    );
  }

  void updateExistingEnumeratedEntry({
    required _IndexedEntryRow existing,
    required EnumeratedEntry entry,
    required int nowMs,
  }) {
    final kind = DefaultIncrementalScanService._toIndexKind(entry.kind);
    final isHardLinked = entry.linkCount > 1;
    final effectiveAllocated = isHardLinked
        ? existing.allocatedSizeBytes
        : entry.allocatedSizeBytes;

    _updateStmt.execute(<Object?>[
      existing.parentId,
      entry.name,
      kind.dbValue,
      entry.categoryKey,
      entry.deviceId,
      entry.inode,
      entry.linkCount,
      isHardLinked ? 1 : 0,
      entry.logicalSizeBytes,
      effectiveAllocated,
      entry.modifiedAtMs,
      entry.changedAtMs,
      entry.permissions,
      entry.isHidden ? 1 : 0,
      generation,
      sessionId,
      nowMs,
      existing.id,
    ]);

    _applyUpdateDelta(
      existing: existing,
      newKind: kind,
      newCategory: entry.categoryKey,
      newLogical: entry.logicalSizeBytes,
      newAllocated: effectiveAllocated,
      nowMs: nowMs,
    );
  }

  void _applyUpdateDelta({
    required _IndexedEntryRow existing,
    required IndexEntryKind newKind,
    required String newCategory,
    required int newLogical,
    required int newAllocated,
    required int nowMs,
  }) {
    final parentId = existing.parentId;
    if (parentId == null) {
      return;
    }
    if (existing.entryKind == IndexEntryKind.file.dbValue &&
        newKind == IndexEntryKind.file) {
      final logicalDiff = newLogical - existing.logicalSizeBytes;
      final allocatedDiff = newAllocated - existing.allocatedSizeBytes;
      final catChanged = existing.category != newCategory;
      if (logicalDiff == 0 && allocatedDiff == 0 && !catChanged) {
        return;
      }
      final d = _AggDelta()
        ..logicalBytes = logicalDiff
        ..allocatedBytes = allocatedDiff;
      if (catChanged) {
        d.addCategory(existing.category, -existing.logicalSizeBytes);
        d.addCategory(newCategory, newLogical);
      } else {
        d.addCategory(newCategory, logicalDiff);
      }
      _propagateDelta(parentId, d, nowMs: nowMs);
    }
  }

  void applyValidatedMove({
    required _IndexedEntryRow oldEntry,
    required String newPath,
    required PosixStatResult newStat,
    required int nowMs,
  }) {
    final newParentPath = DefaultIncrementalScanService._parentPath(newPath);
    final newParentId = _ensureParentChain(newParentPath, nowMs: nowMs);
    final newName = _basename(newPath);
    final isDir = oldEntry.entryKind == IndexEntryKind.directory.dbValue;

    // If moving a directory, capture its subtree aggregate before reparenting.
    _AggDelta? subtreeDelta;
    if (isDir && oldEntry.parentId != newParentId) {
      subtreeDelta = _readSubtreeDeltaForDir(oldEntry.id);
    }

    _moveRowStmt.execute(<Object?>[
      newParentId,
      newPath,
      newName,
      newStat.changedAtMs,
      generation,
      sessionId,
      nowMs,
      oldEntry.id,
    ]);

    if (isDir) {
      final oldPrefix = oldEntry.path == '/' ? '/' : '${oldEntry.path}/';
      final newPrefix = newPath == '/' ? '/' : '$newPath/';
      _db.execute(
        'UPDATE ${AppDatabaseSchema.indexEntriesTable} '
        'SET path = ? || SUBSTR(path, ?), '
        'scan_generation = ?, last_seen_session_id = ?, '
        "freshness_state = 'fresh', indexed_at = ? "
        'WHERE volume_id = ? AND path LIKE ?',
        <Object?>[
          newPrefix,
          oldPrefix.length + 1,
          generation,
          sessionId,
          nowMs,
          volumeId,
          '$oldPrefix%',
        ],
      );
    }

    if (oldEntry.parentId != newParentId) {
      if (isDir && subtreeDelta != null) {
        if (oldEntry.parentId != null) {
          _propagateDelta(
            oldEntry.parentId!,
            _negateDelta(subtreeDelta),
            nowMs: nowMs,
          );
        }
        if (newParentId != null) {
          _propagateDelta(newParentId, subtreeDelta, nowMs: nowMs);
        }
      } else if (oldEntry.entryKind == IndexEntryKind.file.dbValue) {
        final d = _AggDelta()
          ..directFiles = 1
          ..recursiveFiles = 1
          ..logicalBytes = oldEntry.logicalSizeBytes
          ..allocatedBytes = oldEntry.allocatedSizeBytes
          ..uniqueInodes = oldEntry.allocatedSizeBytes > 0 ? 1 : 0;
        d.addCategory(oldEntry.category, oldEntry.logicalSizeBytes);
        if (oldEntry.parentId != null) {
          _propagateDelta(oldEntry.parentId!, _negateDelta(d), nowMs: nowMs);
        }
        if (newParentId != null) {
          _propagateDelta(newParentId, d, nowMs: nowMs);
        }
      }
    }
  }

  void deleteEntryWithAggregates(
    _IndexedEntryRow entry, {
    required int nowMs,
  }) {
    if (entry.parentId != null) {
      if (entry.entryKind == IndexEntryKind.directory.dbValue) {
        final d = _readSubtreeDeltaForDir(entry.id);
        _propagateDelta(entry.parentId!, _negateDelta(d), nowMs: nowMs);
      } else if (entry.entryKind == IndexEntryKind.file.dbValue) {
        final d = _AggDelta()
          ..directFiles = -1
          ..recursiveFiles = -1
          ..logicalBytes = -entry.logicalSizeBytes
          ..allocatedBytes = -entry.allocatedSizeBytes
          ..uniqueInodes = entry.allocatedSizeBytes > 0 ? -1 : 0;
        d.addCategory(entry.category, -entry.logicalSizeBytes);
        _propagateDelta(entry.parentId!, d, nowMs: nowMs);
      }
    }
    _deleteByIdStmt.execute(<Object?>[entry.id]);
  }

  _AggDelta _readSubtreeDeltaForDir(int dirId) {
    final d = _AggDelta()
      ..directDirs = 1
      ..recursiveDirs = 1;
    final rows = _selectAggregateStmt.select(<Object?>[dirId]);
    if (rows.isNotEmpty) {
      final r = rows.first;
      d.recursiveFiles = r.columnAt(2)! as int;
      d.recursiveDirs += r.columnAt(3)! as int;
      d.logicalBytes = r.columnAt(4)! as int;
      d.allocatedBytes = r.columnAt(5)! as int;
      d.uniqueInodes = r.columnAt(6)! as int;
      final cats = _decodeCategories(r.columnAt(7)! as String);
      cats.forEach(d.addCategory);
    }
    return d;
  }

  int? _ensureParentChain(String parentPath, {required int nowMs}) {
    if (parentPath.isEmpty) {
      return null;
    }
    final existing = selectEntryByPath(parentPath);
    if (existing != null) {
      return existing.id;
    }
    if (!DefaultIncrementalScanService._isWithinOrEqualRoot(
      parentPath,
      rootPath,
    )) {
      return null;
    }
    final grandParent = DefaultIncrementalScanService._parentPath(parentPath);
    final grandParentId = _ensureParentChain(grandParent, nowMs: nowMs);
    final name = _basename(parentPath);
    _insertStmt.execute(<Object?>[
      volumeId,
      grandParentId,
      parentPath,
      name,
      IndexEntryKind.directory.dbValue,
      'folder',
      null,
      null,
      1,
      0,
      0,
      0,
      nowMs,
      null,
      null,
      name.startsWith('.') ? 1 : 0,
      generation,
      sessionId,
      nowMs,
    ]);
    final inserted = selectEntryByPath(parentPath);
    if (grandParentId != null) {
      final d = _AggDelta()
        ..directDirs = 1
        ..recursiveDirs = 1;
      _propagateDelta(grandParentId, d, nowMs: nowMs);
    }
    return inserted?.id;
  }

  void _propagateDelta(
    int startDirId,
    _AggDelta delta, {
    required int nowMs,
  }) {
    int? currentId = startDirId;
    var isDirect = true;
    while (currentId != null) {
      final rows = _selectAggregateStmt.select(<Object?>[currentId]);
      var directFiles = 0;
      var directDirs = 0;
      var recursiveFiles = 0;
      var recursiveDirs = 0;
      var logicalBytes = 0;
      var allocatedBytes = 0;
      var uniqueInodes = 0;
      var categories = <String, int>{};

      if (rows.isNotEmpty) {
        final r = rows.first;
        directFiles = r.columnAt(0)! as int;
        directDirs = r.columnAt(1)! as int;
        recursiveFiles = r.columnAt(2)! as int;
        recursiveDirs = r.columnAt(3)! as int;
        logicalBytes = r.columnAt(4)! as int;
        allocatedBytes = r.columnAt(5)! as int;
        uniqueInodes = r.columnAt(6)! as int;
        categories = _decodeCategories(r.columnAt(7)! as String);
      }

      if (isDirect) {
        directFiles += delta.directFiles;
        directDirs += delta.directDirs;
      }
      recursiveFiles += delta.recursiveFiles;
      recursiveDirs += delta.recursiveDirs;
      logicalBytes += delta.logicalBytes;
      allocatedBytes += delta.allocatedBytes;
      uniqueInodes += delta.uniqueInodes;

      for (final entry in delta.categoryBytes.entries) {
        final next = (categories[entry.key] ?? 0) + entry.value;
        if (next <= 0) {
          categories.remove(entry.key);
        } else {
          categories[entry.key] = next;
        }
      }

      _upsertAggregateStmt.execute(<Object?>[
        currentId,
        volumeId,
        directFiles < 0 ? 0 : directFiles,
        directDirs < 0 ? 0 : directDirs,
        recursiveFiles < 0 ? 0 : recursiveFiles,
        recursiveDirs < 0 ? 0 : recursiveDirs,
        logicalBytes < 0 ? 0 : logicalBytes,
        allocatedBytes < 0 ? 0 : allocatedBytes,
        uniqueInodes < 0 ? 0 : uniqueInodes,
        categories.isEmpty ? '{}' : jsonEncode(categories),
        generation,
        nowMs,
      ]);

      final parentRows = _selectParentIdStmt.select(<Object?>[currentId]);
      currentId = parentRows.isEmpty
          ? null
          : parentRows.first.columnAt(0) as int?;
      isDirect = false;
    }
  }

  void close() {
    _selectByPathStmt.close();
    _selectByIdStmt.close();
    _selectDirectChildrenStmt.close();
    _selectByInodeStmt.close();
    _selectCurrentGenByInodeStmt.close();
    _touchGenStmt.close();
    _insertStmt.close();
    _updateStmt.close();
    _moveRowStmt.close();
    _deleteByIdStmt.close();
    _deleteAnalysisStmt.close();
    _migrateAnalysisStmt.close();
    _selectParentIdStmt.close();
    _selectAggregateStmt.close();
    _upsertAggregateStmt.close();
    _selectInodeExistsStmt.close();
  }

  static _AggDelta _negateDelta(_AggDelta src) {
    final d = _AggDelta()
      ..directFiles = -src.directFiles
      ..directDirs = -src.directDirs
      ..recursiveFiles = -src.recursiveFiles
      ..recursiveDirs = -src.recursiveDirs
      ..logicalBytes = -src.logicalBytes
      ..allocatedBytes = -src.allocatedBytes
      ..uniqueInodes = -src.uniqueInodes;
    src.categoryBytes.forEach((k, v) => d.addCategory(k, -v));
    return d;
  }

  static Map<String, int> _decodeCategories(String json) {
    if (json.isEmpty || json == '{}') {
      return <String, int>{};
    }
    try {
      final decoded = jsonDecode(json);
      if (decoded is! Map) {
        return <String, int>{};
      }
      final result = <String, int>{};
      decoded.forEach((key, value) {
        if (key is String && value is int && value > 0) {
          result[key] = value;
        }
      });
      return result;
    } catch (_) {
      return <String, int>{};
    }
  }

  static String _basename(String path) {
    if (path == '/') {
      return '/';
    }
    final idx = path.lastIndexOf('/');
    return idx < 0 ? path : path.substring(idx + 1);
  }
}
