import 'dart:convert';
import 'dart:io';

import '../../../core/database/models/scan_snapshot_entry.dart';
import '../../../core/database/models/storage_snapshot_record.dart';
import '../../../core/database/repositories/scan_snapshots_repository.dart';
import '../../../core/database/repositories/storage_snapshots_repository.dart';
import '../../dashboard/domain/storage_category.dart';
import '../domain/snapshot_retention_policy.dart';
import '../domain/storage_timeline_models.dart';
import '../domain/storage_timeline_service.dart';

/// Pure-Dart contract for checking whether a historical file or folder path
/// still exists in the current environment (SNP-05).
abstract interface class SnapshotPathExistenceChecker {
  /// Returns `true` if [path] currently exists as a file or directory.
  Future<bool> exists(String path);
}

/// Default [SnapshotPathExistenceChecker] using `dart:io` filesystem checks.
class LocalSnapshotPathExistenceChecker
    implements SnapshotPathExistenceChecker {
  /// Creates a [LocalSnapshotPathExistenceChecker].
  const LocalSnapshotPathExistenceChecker();

  @override
  Future<bool> exists(String path) async {
    if (path.isEmpty) {
      return false;
    }
    return FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.notFound;
  }
}

/// Pure-Dart implementation of [StorageTimelineService] supporting V3 compact
/// snapshots (`storage_snapshots` + `storage_snapshot_files`) and legacy V2
/// aggregate snapshots (`scan_snapshots`) (SNP-01 to SNP-06).
class LocalStorageTimelineService implements StorageTimelineService {
  /// Creates a [LocalStorageTimelineService].
  LocalStorageTimelineService({
    required ScanSnapshotsRepository snapshotsRepository,
    StorageSnapshotsRepository? storageSnapshotsRepository,
    SnapshotRetentionService? retentionService,
    SnapshotPathExistenceChecker pathExistenceChecker =
        const LocalSnapshotPathExistenceChecker(),
    DateTime Function()? clock,
  }) : this._internal(
         snapshotsRepository: snapshotsRepository,
         storageSnapshotsRepository: storageSnapshotsRepository,
         retentionService: retentionService,
         pathExistenceChecker: pathExistenceChecker,
         clock: clock,
       );

  LocalStorageTimelineService._internal({
    required this._snapshotsRepository,
    required this._pathExistenceChecker,
    this._storageSnapshotsRepository,
    this._retentionService,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  static const int _staleAgeDays = 7;
  static const int _maxFileChangesPerList = 50;
  static const int _maxLargestContributors = 8;

  final ScanSnapshotsRepository _snapshotsRepository;
  final StorageSnapshotsRepository? _storageSnapshotsRepository;
  final SnapshotRetentionService? _retentionService;
  final SnapshotPathExistenceChecker _pathExistenceChecker;
  final DateTime Function() _clock;

  @override
  Future<SnapshotRetentionPolicy> getRetentionPolicy() async {
    final service = _retentionService;
    if (service == null) {
      return const SnapshotRetentionPolicy();
    }
    return service.getPolicy();
  }

  @override
  Future<void> updateRetentionPolicy(SnapshotRetentionPolicy policy) async {
    await _retentionService?.setPolicy(policy);
  }

  @override
  Future<SnapshotRetentionResult> applyRetentionNow() async {
    final service = _retentionService;
    if (service == null) {
      return const SnapshotRetentionResult(compactedCount: 0, prunedCount: 0);
    }
    return service.applyRetention();
  }

  @override
  Future<StorageTimelineReport> loadReport(
    TimelinePeriod period, {
    String? volumeKey,
    String? baselineSnapshotKey,
    String? currentSnapshotKey,
  }) async {
    final allSnapshots = await _loadAllUnifiedSnapshots();
    if (allSnapshots.isEmpty) {
      return StorageTimelineReport.empty(period);
    }

    final volumes = _buildVolumeOptions(allSnapshots);
    final selectedVolumeKey =
        (volumeKey != null && volumes.any((v) => v.volumeKey == volumeKey))
        ? volumeKey
        : volumes.first.volumeKey;

    final volumeSnapshots =
        allSnapshots.where((s) => s.volumeKey == selectedVolumeKey).toList()
          ..sort((a, b) {
            final dateCmp = b.date.compareTo(a.date);
            if (dateCmp != 0) {
              return dateCmp;
            }
            return b.capturedAt.compareTo(a.capturedAt);
          });

    final snapshotOptions = volumeSnapshots
        .map((s) => s.toOption())
        .toList(growable: false);
    final rootPath = volumeSnapshots.first.rootPath;

    if (volumeSnapshots.length == 1) {
      final only = volumeSnapshots.first;
      final health = _buildDataHealth(baseline: null, current: only);
      return StorageTimelineReport(
        period: period,
        historyStatus: TimelineHistoryStatus.singleSnapshot,
        rootPath: rootPath,
        baselineDate: null,
        currentDate: only.date,
        baselineBytes: only.totalBytes,
        currentBytes: only.totalBytes,
        baselineAllocatedBytes: only.allocatedBytes,
        currentAllocatedBytes: only.allocatedBytes,
        netDeltaBytes: 0,
        dailyPoints: <TimelineDailyPoint>[
          TimelineDailyPoint(
            date: only.date,
            totalBytes: only.totalBytes,
            fileCount: only.fileCount,
          ),
        ],
        categoryChanges: const <TimelineCategoryChange>[],
        folderChanges: const <TimelineFolderChange>[],
        isPartialWindow: true,
        recordedDaysCount: 1,
        availableVolumes: volumes,
        selectedVolumeKey: selectedVolumeKey,
        availableSnapshots: snapshotOptions,
        currentSnapshot: only.toOption(),
        dataHealth: health,
      );
    }

    final currentSnap = _resolveCurrentSnapshot(
      volumeSnapshots,
      currentSnapshotKey,
    );
    final baselineSelection = _resolveBaselineSnapshot(
      volumeSnapshots,
      currentSnap,
      period.days,
      baselineSnapshotKey,
    );
    final baselineSnap = baselineSelection.baseline;
    final isPartialWindow = baselineSelection.isPartialWindow;

    final windowPoints = _buildDailyPointsForRange(
      volumeSnapshots,
      baselineSnap.date,
      currentSnap.date,
    );

    final categoryChanges = _buildCategoryChanges(
      baselineSnap.categoryBreakdown,
      currentSnap.categoryBreakdown,
    );

    final folderChanges = await _buildFolderChanges(
      baselineSnap.folderSummaries,
      currentSnap.folderSummaries,
    );

    final fileDiff = await _buildFileDiff(
      baseline: baselineSnap,
      current: currentSnap,
    );

    final netDelta = currentSnap.totalBytes - baselineSnap.totalBytes;
    final largestContributors = _buildLargestContributors(
      netDeltaBytes: netDelta,
      folderChanges: folderChanges,
      addedFiles: fileDiff.added,
      removedFiles: fileDiff.removed,
      grownFiles: fileDiff.grown,
      categoryChanges: categoryChanges,
    );

    final dataHealth = _buildDataHealth(
      baseline: baselineSnap,
      current: currentSnap,
    );

    return StorageTimelineReport(
      period: period,
      historyStatus: TimelineHistoryStatus.ready,
      rootPath: rootPath,
      baselineDate: baselineSnap.date,
      currentDate: currentSnap.date,
      baselineBytes: baselineSnap.totalBytes,
      currentBytes: currentSnap.totalBytes,
      baselineAllocatedBytes: baselineSnap.allocatedBytes,
      currentAllocatedBytes: currentSnap.allocatedBytes,
      netDeltaBytes: netDelta,
      dailyPoints: windowPoints,
      categoryChanges: categoryChanges,
      folderChanges: folderChanges,
      isPartialWindow: isPartialWindow,
      recordedDaysCount: volumeSnapshots.map((s) => s.date).toSet().length,
      availableVolumes: volumes,
      selectedVolumeKey: selectedVolumeKey,
      availableSnapshots: snapshotOptions,
      baselineSnapshot: baselineSnap.toOption(),
      currentSnapshot: currentSnap.toOption(),
      fileDetailStatus: fileDiff.status,
      fileDetailNotice: fileDiff.notice,
      addedFiles: fileDiff.added,
      removedFiles: fileDiff.removed,
      grownFiles: fileDiff.grown,
      largestContributors: largestContributors,
      dataHealth: dataHealth,
    );
  }

  Future<List<_UnifiedSnapshot>> _loadAllUnifiedSnapshots() async {
    final result = <_UnifiedSnapshot>[];
    final coveredVolumeDates = <String>{};

    final v3Repo = _storageSnapshotsRepository;
    if (v3Repo != null) {
      final v3Rows = await v3Repo.listSnapshots(limit: 400);
      for (final row in v3Rows) {
        coveredVolumeDates.add('${row.rootPath}::${row.snapshotDate}');
        result.add(_UnifiedSnapshot.fromV3(row));
      }
    }

    final legacyDates = await _snapshotsRepository.getDistinctDates(limit: 180);
    if (legacyDates.isNotEmpty) {
      final oldest = legacyDates.last;
      final newest = legacyDates.first;
      final legacyRows = await _snapshotsRepository.getInDateRange(
        oldest,
        newest,
      );
      final byDate = <String, List<ScanSnapshotEntry>>{};
      for (final row in legacyRows) {
        byDate
            .putIfAbsent(row.snapshotDate, () => <ScanSnapshotEntry>[])
            .add(row);
      }
      for (final entry in byDate.entries) {
        final date = entry.key;
        final rows = entry.value;
        final rootPath = _inferRootPath(rows);
        if (rootPath == null) {
          continue;
        }
        if (coveredVolumeDates.contains('$rootPath::$date')) {
          continue;
        }
        result.add(_UnifiedSnapshot.fromLegacyV2(date, rootPath, rows));
      }
    }

    return result;
  }

  static List<TimelineVolumeOption> _buildVolumeOptions(
    List<_UnifiedSnapshot> snapshots,
  ) {
    final grouped = <String, List<_UnifiedSnapshot>>{};
    for (final snap in snapshots) {
      grouped
          .putIfAbsent(snap.volumeKey, () => <_UnifiedSnapshot>[])
          .add(snap);
    }
    final options = <TimelineVolumeOption>[];
    for (final entry in grouped.entries) {
      final list = entry.value;
      list.sort((a, b) => b.capturedAt.compareTo(a.capturedAt));
      final latest = list.first;
      options.add(
        TimelineVolumeOption(
          volumeKey: entry.key,
          label: latest.volumeLabel.isNotEmpty
              ? latest.volumeLabel
              : latest.rootPath,
          rootPath: latest.rootPath,
          snapshotCount: list.length,
        ),
      );
    }
    options.sort((a, b) => b.snapshotCount.compareTo(a.snapshotCount));
    return options;
  }

  static _UnifiedSnapshot _resolveCurrentSnapshot(
    List<_UnifiedSnapshot> newestFirst,
    String? requestedKey,
  ) {
    if (requestedKey != null) {
      for (final snap in newestFirst) {
        if (snap.snapshotKey == requestedKey) {
          return snap;
        }
      }
    }
    return newestFirst.first;
  }

  static ({_UnifiedSnapshot baseline, bool isPartialWindow})
  _resolveBaselineSnapshot(
    List<_UnifiedSnapshot> newestFirst,
    _UnifiedSnapshot current,
    int windowDays,
    String? requestedKey,
  ) {
    if (requestedKey != null) {
      for (final snap in newestFirst) {
        if (snap.snapshotKey == requestedKey &&
            snap.snapshotKey != current.snapshotKey) {
          return (baseline: snap, isPartialWindow: false);
        }
      }
    }

    final currentDt = _parseDate(current.date);
    if (currentDt == null) {
      final fallback = newestFirst.firstWhere(
        (s) => s.snapshotKey != current.snapshotKey,
        orElse: () => newestFirst.last,
      );
      return (baseline: fallback, isPartialWindow: true);
    }

    final targetDt = currentDt.subtract(Duration(days: windowDays));
    final targetStr = _formatDate(targetDt);

    for (final snap in newestFirst) {
      if (snap.snapshotKey == current.snapshotKey) {
        continue;
      }
      if (snap.date.compareTo(targetStr) <= 0) {
        return (baseline: snap, isPartialWindow: false);
      }
    }

    final oldestOther = newestFirst.lastWhere(
      (s) => s.snapshotKey != current.snapshotKey,
      orElse: () => newestFirst.last,
    );
    return (baseline: oldestOther, isPartialWindow: true);
  }

  static List<TimelineDailyPoint> _buildDailyPointsForRange(
    List<_UnifiedSnapshot> snapshots,
    String dateA,
    String dateB,
  ) {
    final startDate = dateA.compareTo(dateB) <= 0 ? dateA : dateB;
    final endDate = dateA.compareTo(dateB) <= 0 ? dateB : dateA;
    final byDate = <String, _UnifiedSnapshot>{};
    for (final snap in snapshots) {
      if (snap.date.compareTo(startDate) >= 0 &&
          snap.date.compareTo(endDate) <= 0) {
        byDate.putIfAbsent(snap.date, () => snap);
      }
    }
    final dates = byDate.keys.toList()..sort();
    return dates
        .map(
          (d) => TimelineDailyPoint(
            date: d,
            totalBytes: byDate[d]!.totalBytes,
            fileCount: byDate[d]!.fileCount,
          ),
        )
        .toList(growable: false);
  }

  static List<TimelineCategoryChange> _buildCategoryChanges(
    Map<StorageCategory, int> baselineCats,
    Map<StorageCategory, int> currentCats,
  ) {
    final changes = <TimelineCategoryChange>[];
    for (final category in StorageCategory.values) {
      final before = baselineCats[category] ?? 0;
      final after = currentCats[category] ?? 0;
      if (before == 0 && after == 0) {
        continue;
      }
      changes.add(
        TimelineCategoryChange(
          category: category,
          baselineBytes: before,
          currentBytes: after,
          deltaBytes: after - before,
        ),
      );
    }
    changes.sort((a, b) {
      final deltaCmp = b.deltaBytes.abs().compareTo(a.deltaBytes.abs());
      if (deltaCmp != 0) {
        return deltaCmp;
      }
      return b.currentBytes.compareTo(a.currentBytes);
    });
    return changes;
  }

  Future<List<TimelineFolderChange>> _buildFolderChanges(
    List<StorageSnapshotFolderSummary> baselineFoldersList,
    List<StorageSnapshotFolderSummary> currentFoldersList,
  ) async {
    final baselineFolders = <String, StorageSnapshotFolderSummary>{
      for (final f in baselineFoldersList) f.folderPath: f,
    };
    final currentFolders = <String, StorageSnapshotFolderSummary>{
      for (final f in currentFoldersList) f.folderPath: f,
    };
    final allPaths = <String>{
      ...baselineFolders.keys,
      ...currentFolders.keys,
    };

    final changes = <TimelineFolderChange>[];
    for (final path in allPaths) {
      final before = baselineFolders[path];
      final after = currentFolders[path];
      final beforeBytes = before?.totalBytes ?? 0;
      final afterBytes = after?.totalBytes ?? 0;
      final folderName = _folderDisplayName(path);
      final dominantCategory = _dominantCategoryFromMap(
        after?.categoryBreakdown ?? before?.categoryBreakdown,
      );
      final groupLabel = _classifyFolderGroup(
        folderName: folderName,
        folderPath: path,
        dominantCategory: dominantCategory,
      );
      final exists = await _pathExistenceChecker.exists(path);

      changes.add(
        TimelineFolderChange(
          folderPath: path,
          folderName: folderName,
          groupLabel: groupLabel,
          baselineBytes: beforeBytes,
          currentBytes: afterBytes,
          deltaBytes: afterBytes - beforeBytes,
          dominantCategory: dominantCategory,
          existsCurrently: exists,
        ),
      );
    }

    changes.sort((a, b) {
      final deltaCmp = b.deltaBytes.abs().compareTo(a.deltaBytes.abs());
      if (deltaCmp != 0) {
        return deltaCmp;
      }
      return b.currentBytes.compareTo(a.currentBytes);
    });
    return changes;
  }

  Future<
    ({
      SnapshotFileDetailStatus status,
      String? notice,
      List<TimelineFileChange> added,
      List<TimelineFileChange> removed,
      List<TimelineFileChange> grown,
    })
  >
  _buildFileDiff({
    required _UnifiedSnapshot baseline,
    required _UnifiedSnapshot current,
  }) async {
    final v3Repo = _storageSnapshotsRepository;
    final bothDetailed =
        v3Repo != null &&
        baseline.detailLevel == SnapshotDetailLevel.detailed &&
        current.detailLevel == SnapshotDetailLevel.detailed &&
        baseline.v3Id != null &&
        current.v3Id != null;

    if (!bothDetailed) {
      final reason = (baseline.isLegacyAggregate || current.isLegacyAggregate)
          ? 'One or both selected snapshots come from older aggregate-only '
                'history. File-level details are not available for this pair; '
                'only volume, folder, and category changes are shown.'
          : 'One or both selected snapshots were compacted to aggregate-only '
                'summaries under your retention policy. File-level details are '
                'not available for this pair.';
      return (
        status: SnapshotFileDetailStatus.aggregateOnly,
        notice: reason,
        added: const <TimelineFileChange>[],
        removed: const <TimelineFileChange>[],
        grown: const <TimelineFileChange>[],
      );
    }

    final filesA = await v3Repo.getFilesForSnapshot(baseline.v3Id!);
    final filesB = await v3Repo.getFilesForSnapshot(current.v3Id!);

    final mapA = <String, StorageSnapshotFileRecord>{
      for (final f in filesA) f.path: f,
    };
    final mapB = <String, StorageSnapshotFileRecord>{
      for (final f in filesB) f.path: f,
    };

    final added = <TimelineFileChange>[];
    final removed = <TimelineFileChange>[];
    final grown = <TimelineFileChange>[];

    for (final b in filesB) {
      final a = mapA[b.path];
      if (a == null) {
        final exists = await _pathExistenceChecker.exists(b.path);
        added.add(
          TimelineFileChange(
            path: b.path,
            name: b.name,
            parentPath: b.parentPath,
            category: StorageCategory.fromStorageKey(b.category),
            baselineBytes: 0,
            currentBytes: b.sizeBytes,
            deltaBytes: b.sizeBytes,
            existsCurrently: exists,
            changeKind: TimelineFileChangeKind.added,
          ),
        );
      } else {
        final delta = b.sizeBytes - a.sizeBytes;
        if (_isSignificantGrowth(before: a.sizeBytes, delta: delta)) {
          final exists = await _pathExistenceChecker.exists(b.path);
          grown.add(
            TimelineFileChange(
              path: b.path,
              name: b.name,
              parentPath: b.parentPath,
              category: StorageCategory.fromStorageKey(b.category),
              baselineBytes: a.sizeBytes,
              currentBytes: b.sizeBytes,
              deltaBytes: delta,
              existsCurrently: exists,
              changeKind: TimelineFileChangeKind.grown,
            ),
          );
        }
      }
    }

    for (final a in filesA) {
      if (!mapB.containsKey(a.path)) {
        final exists = await _pathExistenceChecker.exists(a.path);
        removed.add(
          TimelineFileChange(
            path: a.path,
            name: a.name,
            parentPath: a.parentPath,
            category: StorageCategory.fromStorageKey(a.category),
            baselineBytes: a.sizeBytes,
            currentBytes: 0,
            deltaBytes: -a.sizeBytes,
            existsCurrently: exists,
            changeKind: TimelineFileChangeKind.removed,
          ),
        );
      }
    }

    added.sort((a, b) => b.currentBytes.compareTo(a.currentBytes));
    removed.sort((a, b) => b.baselineBytes.compareTo(a.baselineBytes));
    grown.sort((a, b) => b.deltaBytes.compareTo(a.deltaBytes));

    return (
      status: SnapshotFileDetailStatus.detailed,
      notice: null,
      added: added.take(_maxFileChangesPerList).toList(growable: false),
      removed: removed.take(_maxFileChangesPerList).toList(growable: false),
      grown: grown.take(_maxFileChangesPerList).toList(growable: false),
    );
  }

  static bool _isSignificantGrowth({required int before, required int delta}) {
    if (delta <= 0) {
      return false;
    }
    if (delta >= 512 * 1024) {
      return true;
    }
    if (before > 0 && delta / before >= 0.25 && delta >= 64 * 1024) {
      return true;
    }
    return false;
  }

  static List<TimelineContributor> _buildLargestContributors({
    required int netDeltaBytes,
    required List<TimelineFolderChange> folderChanges,
    required List<TimelineFileChange> addedFiles,
    required List<TimelineFileChange> removedFiles,
    required List<TimelineFileChange> grownFiles,
    required List<TimelineCategoryChange> categoryChanges,
  }) {
    final contributors = <TimelineContributor>[];
    final netAbs = netDeltaBytes.abs();
    double shareFor(int delta) =>
        netAbs == 0 ? 0.0 : (delta.abs() / netAbs).clamp(0.0, 1.0);

    for (final folder in folderChanges.where((f) => f.deltaBytes != 0)) {
      contributors.add(
        TimelineContributor(
          title: folder.folderName,
          path: folder.folderPath,
          parentPath: null,
          kind: TimelineContributorKind.folder,
          deltaBytes: folder.deltaBytes,
          baselineBytes: folder.baselineBytes,
          currentBytes: folder.currentBytes,
          shareOfNetDelta: shareFor(folder.deltaBytes),
          existsCurrently: folder.existsCurrently,
        ),
      );
    }

    for (final file in <TimelineFileChange>[
      ...addedFiles.take(5),
      ...grownFiles.take(5),
      ...removedFiles.take(5),
    ]) {
      contributors.add(
        TimelineContributor(
          title: file.name,
          path: file.path,
          parentPath: file.parentPath,
          kind: TimelineContributorKind.file,
          deltaBytes: file.deltaBytes,
          baselineBytes: file.baselineBytes,
          currentBytes: file.currentBytes,
          shareOfNetDelta: shareFor(file.deltaBytes),
          existsCurrently: file.existsCurrently,
        ),
      );
    }

    if (contributors.isEmpty) {
      for (final cat in categoryChanges.where((c) => c.deltaBytes != 0)) {
        contributors.add(
          TimelineContributor(
            title: cat.category.label,
            path: '',
            parentPath: null,
            kind: TimelineContributorKind.category,
            deltaBytes: cat.deltaBytes,
            baselineBytes: cat.baselineBytes,
            currentBytes: cat.currentBytes,
            shareOfNetDelta: shareFor(cat.deltaBytes),
            existsCurrently: false,
          ),
        );
      }
    }

    contributors.sort((a, b) => b.deltaBytes.abs().compareTo(a.deltaBytes.abs()));
    return contributors.take(_maxLargestContributors).toList(growable: false);
  }

  TimelineDataHealth _buildDataHealth({
    required _UnifiedSnapshot? baseline,
    required _UnifiedSnapshot current,
  }) {
    final nowUtc = _clock().toUtc();
    final ageDays = nowUtc.difference(current.capturedAt).inDays;
    final incompleteScan =
        (baseline?.isStale ?? false) || current.isStale;
    final oldSnapshot = ageDays > _staleAgeDays;
    final hasStale = incompleteScan || oldSnapshot;

    String? staleReason;
    if (incompleteScan) {
      staleReason =
          'One or both compared snapshots came from an incomplete or stale '
          'scan. Refresh the scan for exact totals.';
    } else if (oldSnapshot) {
      staleReason =
          'The newest snapshot is $ageDays days old. Record a fresh snapshot '
          'to include recent changes.';
    }

    final maxSkipped = (baseline?.skippedCount ?? 0) > current.skippedCount
        ? (baseline?.skippedCount ?? 0)
        : current.skippedCount;
    final hasInaccessible = maxSkipped > 0;
    final inaccessibleReason = hasInaccessible
        ? '$maxSkipped unreadable or permission-restricted location'
              '${maxSkipped == 1 ? '' : 's'} could not be scanned and are '
              'excluded from this comparison.'
        : null;

    return TimelineDataHealth(
      hasStaleData: hasStale,
      hasInaccessibleData: hasInaccessible,
      skippedCount: maxSkipped,
      staleReason: staleReason,
      inaccessibleReason: inaccessibleReason,
    );
  }

  static DateTime? _parseDate(String date) {
    final parts = date.split('-');
    if (parts.length != 3) {
      return null;
    }
    final year = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    final day = int.tryParse(parts[2]);
    if (year == null || month == null || day == null) {
      return null;
    }
    return DateTime.utc(year, month, day);
  }

  static String _formatDate(DateTime dt) {
    return '${dt.year.toString().padLeft(4, '0')}-'
        '${dt.month.toString().padLeft(2, '0')}-'
        '${dt.day.toString().padLeft(2, '0')}';
  }

  static String? _inferRootPath(List<ScanSnapshotEntry> rows) {
    if (rows.isEmpty) {
      return null;
    }
    final uniquePaths = rows.map((r) => r.folderPath).toSet().toList()
      ..sort((a, b) => a.length.compareTo(b.length));
    return uniquePaths.first;
  }

  static ScanSnapshotEntry? _findRootEntry(
    List<ScanSnapshotEntry> rows,
    String? rootPath,
  ) {
    if (rootPath == null) {
      return null;
    }
    for (final row in rows) {
      if (row.folderPath == rootPath) {
        return row;
      }
    }
    return null;
  }

  static Map<StorageCategory, int> _extractLegacyCategoryTotals(
    ScanSnapshotEntry? rootEntry,
    List<ScanSnapshotEntry> rows,
    String? rootPath,
  ) {
    if (rootEntry != null && rootEntry.categoryBreakdownJson != null) {
      return _decodeLegacyCategoryBreakdown(rootEntry.categoryBreakdownJson);
    }
    final totals = <StorageCategory, int>{};
    for (final row in rows) {
      if (row.folderPath == rootPath) {
        continue;
      }
      final parsed = _decodeLegacyCategoryBreakdown(row.categoryBreakdownJson);
      for (final entry in parsed.entries) {
        totals[entry.key] = (totals[entry.key] ?? 0) + entry.value;
      }
    }
    return totals;
  }

  static Map<StorageCategory, int> _decodeLegacyCategoryBreakdown(
    String? rawJson,
  ) {
    if (rawJson == null || rawJson.isEmpty) {
      return const <StorageCategory, int>{};
    }
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) {
        return const <StorageCategory, int>{};
      }
      final result = <StorageCategory, int>{};
      for (final entry in decoded.entries) {
        final category = StorageCategory.fromStorageKey(entry.key);
        final value = entry.value;
        if (value is Map<String, dynamic>) {
          final bytes = value['bytes'];
          if (bytes is num) {
            result[category] = (result[category] ?? 0) + bytes.toInt();
          }
        } else if (value is num) {
          result[category] = (result[category] ?? 0) + value.toInt();
        }
      }
      return result;
    } catch (_) {
      return const <StorageCategory, int>{};
    }
  }

  static StorageCategory _dominantCategoryFromMap(
    Map<String, int>? breakdown,
  ) {
    if (breakdown == null || breakdown.isEmpty) {
      return StorageCategory.other;
    }
    var bestCategory = StorageCategory.other;
    var bestBytes = -1;
    for (final pair in breakdown.entries) {
      if (pair.value > bestBytes) {
        bestBytes = pair.value;
        bestCategory = StorageCategory.fromStorageKey(pair.key);
      }
    }
    return bestCategory;
  }

  static String _folderDisplayName(String path) {
    if (path == '/' || path.isEmpty) {
      return '/';
    }
    final segments = path.split('/').where((s) => s.isNotEmpty).toList();
    return segments.isEmpty ? path : segments.last;
  }

  static String _classifyFolderGroup({
    required String folderName,
    required String folderPath,
    required StorageCategory dominantCategory,
  }) {
    final lower = folderName.toLowerCase();
    final lowerPath = folderPath.toLowerCase();
    if (_devFolderNames.contains(lower) ||
        lowerPath.contains('/projects/') ||
        lowerPath.contains('/workspace/')) {
      return 'Development projects';
    }
    if (lower == 'downloads') {
      return 'Downloads';
    }
    if (lower == 'videos' || lower == 'movies') {
      return 'Videos';
    }
    if (lower == 'pictures' || lower == 'photos' || lower == 'images') {
      return 'Photos & images';
    }
    if (lower == 'music' || lower == 'audio' || lower == 'podcasts') {
      return 'Audio & music';
    }
    if (lower == 'documents' || lower == 'desktop') {
      return 'Documents';
    }
    return switch (dominantCategory) {
      StorageCategory.videos => 'Videos',
      StorageCategory.images => 'Photos & images',
      StorageCategory.audio => 'Audio & music',
      StorageCategory.documents => 'Documents',
      StorageCategory.archives => 'Archives',
      StorageCategory.appsAndCaches => 'Apps & caches',
      StorageCategory.other => 'Other files',
    };
  }

  static const Set<String> _devFolderNames = <String>{
    'projects',
    'project',
    'dev',
    'development',
    'code',
    'src',
    'repos',
    'repositories',
    'workspace',
    'workspaces',
    'git',
    'github',
  };
}

class _UnifiedSnapshot {
  const _UnifiedSnapshot({
    required this.v3Id,
    required this.snapshotKey,
    required this.volumeKey,
    required this.volumeLabel,
    required this.rootPath,
    required this.date,
    required this.capturedAt,
    required this.totalBytes,
    required this.allocatedBytes,
    required this.fileCount,
    required this.skippedCount,
    required this.isStale,
    required this.detailLevel,
    required this.isLegacyAggregate,
    required this.categoryBreakdown,
    required this.folderSummaries,
  });

  factory _UnifiedSnapshot.fromV3(StorageSnapshotRecord record) {
    final cats = <StorageCategory, int>{};
    for (final entry in record.categoryBreakdown.entries) {
      final cat = StorageCategory.fromStorageKey(entry.key);
      cats[cat] = (cats[cat] ?? 0) + entry.value;
    }
    return _UnifiedSnapshot(
      v3Id: record.id,
      snapshotKey: record.snapshotKey,
      volumeKey: record.volumeKey,
      volumeLabel: record.volumeLabel,
      rootPath: record.rootPath,
      date: record.snapshotDate,
      capturedAt: record.capturedAt,
      totalBytes: record.totalBytes,
      allocatedBytes: record.allocatedBytes,
      fileCount: record.fileCount,
      skippedCount: record.skippedCount,
      isStale: record.isStale,
      detailLevel: record.detailLevel,
      isLegacyAggregate: false,
      categoryBreakdown: cats,
      folderSummaries: record.folderSummaries,
    );
  }

  factory _UnifiedSnapshot.fromLegacyV2(
    String date,
    String rootPath,
    List<ScanSnapshotEntry> rows,
  ) {
    final root = LocalStorageTimelineService._findRootEntry(rows, rootPath);
    final totalBytes =
        root?.totalBytes ??
        rows
            .where((r) => r.folderPath != rootPath)
            .fold<int>(0, (sum, r) => sum + r.totalBytes);
    final fileCount =
        root?.fileCount ??
        rows
            .where((r) => r.folderPath != rootPath)
            .fold<int>(0, (sum, r) => sum + r.fileCount);
    final cats = LocalStorageTimelineService._extractLegacyCategoryTotals(
      root,
      rows,
      rootPath,
    );
    final folders = <StorageSnapshotFolderSummary>[
      for (final row in rows)
        if (row.folderPath != rootPath)
          StorageSnapshotFolderSummary(
            folderPath: row.folderPath,
            totalBytes: row.totalBytes,
            fileCount: row.fileCount,
            categoryBreakdown: <String, int>{
              for (final e
                  in LocalStorageTimelineService._decodeLegacyCategoryBreakdown(
                    row.categoryBreakdownJson,
                  ).entries)
                e.key.storageKey: e.value,
            },
          ),
    ];
    final capturedAt =
        root?.createdAt ??
        (rows.isNotEmpty
            ? rows.first.createdAt
            : DateTime.parse('${date}T12:00:00Z'));

    return _UnifiedSnapshot(
      v3Id: null,
      snapshotKey: 'legacy::$rootPath::$date',
      volumeKey: rootPath,
      volumeLabel: rootPath,
      rootPath: rootPath,
      date: date,
      capturedAt: capturedAt,
      totalBytes: totalBytes,
      allocatedBytes: totalBytes,
      fileCount: fileCount,
      skippedCount: 0,
      isStale: false,
      detailLevel: SnapshotDetailLevel.aggregate,
      isLegacyAggregate: true,
      categoryBreakdown: cats,
      folderSummaries: folders,
    );
  }

  final int? v3Id;
  final String snapshotKey;
  final String volumeKey;
  final String volumeLabel;
  final String rootPath;
  final String date;
  final DateTime capturedAt;
  final int totalBytes;
  final int allocatedBytes;
  final int fileCount;
  final int skippedCount;
  final bool isStale;
  final SnapshotDetailLevel detailLevel;
  final bool isLegacyAggregate;
  final Map<StorageCategory, int> categoryBreakdown;
  final List<StorageSnapshotFolderSummary> folderSummaries;

  TimelineSnapshotOption toOption() {
    return TimelineSnapshotOption(
      snapshotKey: snapshotKey,
      volumeKey: volumeKey,
      volumeLabel: volumeLabel,
      rootPath: rootPath,
      date: date,
      capturedAt: capturedAt,
      totalBytes: totalBytes,
      allocatedBytes: allocatedBytes,
      fileCount: fileCount,
      detailLevel: detailLevel,
      skippedCount: skippedCount,
      isStale: isStale,
      isLegacyAggregate: isLegacyAggregate,
    );
  }
}
