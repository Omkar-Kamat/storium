import 'dart:convert';

import '../../../core/database/models/scan_snapshot_entry.dart';
import '../../../core/database/repositories/scan_snapshots_repository.dart';
import '../../dashboard/domain/storage_category.dart';
import '../domain/storage_timeline_models.dart';
import '../domain/storage_timeline_service.dart';

/// Pure-Dart implementation of [StorageTimelineService] backed by
/// [ScanSnapshotsRepository].
class LocalStorageTimelineService implements StorageTimelineService {
  /// Creates a [LocalStorageTimelineService].
  const LocalStorageTimelineService({
    required this._snapshotsRepository,
  });

  final ScanSnapshotsRepository _snapshotsRepository;

  @override
  Future<StorageTimelineReport> loadReport(TimelinePeriod period) async {
    final dates = await _snapshotsRepository.getDistinctDates(limit: 180);
    if (dates.isEmpty) {
      return StorageTimelineReport.empty(period);
    }

    if (dates.length == 1) {
      final onlyDate = dates.first;
      final rows = await _snapshotsRepository.getByDate(onlyDate);
      final rootPath = _inferRootPath(rows);
      final rootEntry = _findRootEntry(rows, rootPath);
      final totalBytes =
          rootEntry?.totalBytes ??
          rows.fold<int>(0, (sum, entry) => sum + entry.totalBytes);
      final fileCount =
          rootEntry?.fileCount ??
          rows.fold<int>(0, (sum, entry) => sum + entry.fileCount);

      return StorageTimelineReport(
        period: period,
        historyStatus: TimelineHistoryStatus.singleSnapshot,
        rootPath: rootPath,
        baselineDate: null,
        currentDate: onlyDate,
        baselineBytes: totalBytes,
        currentBytes: totalBytes,
        netDeltaBytes: 0,
        dailyPoints: <TimelineDailyPoint>[
          TimelineDailyPoint(
            date: onlyDate,
            totalBytes: totalBytes,
            fileCount: fileCount,
          ),
        ],
        categoryChanges: const <TimelineCategoryChange>[],
        folderChanges: const <TimelineFolderChange>[],
        isPartialWindow: true,
        recordedDaysCount: 1,
      );
    }

    final currentDate = dates.first;
    final selection = _selectBaselineDate(dates, currentDate, period.days);
    final baselineDate = selection.baselineDate;
    final isPartialWindow = selection.isPartialWindow;

    final rows = await _snapshotsRepository.getInDateRange(
      baselineDate,
      currentDate,
    );
    final rootPath = _inferRootPath(rows);

    final byDate = <String, List<ScanSnapshotEntry>>{};
    for (final row in rows) {
      byDate.putIfAbsent(row.snapshotDate, () => <ScanSnapshotEntry>[]).add(row);
    }

    final sortedDates = byDate.keys.toList()..sort();
    final dailyPoints = <TimelineDailyPoint>[
      for (final date in sortedDates)
        _buildDailyPoint(date, byDate[date]!, rootPath),
    ];

    final baselineRows = byDate[baselineDate] ?? const <ScanSnapshotEntry>[];
    final currentRows = byDate[currentDate] ?? const <ScanSnapshotEntry>[];

    final baselineRoot = _findRootEntry(baselineRows, rootPath);
    final currentRoot = _findRootEntry(currentRows, rootPath);

    final baselineTotal =
        baselineRoot?.totalBytes ??
        baselineRows
            .where((r) => r.folderPath != rootPath)
            .fold<int>(0, (sum, r) => sum + r.totalBytes);
    final currentTotal =
        currentRoot?.totalBytes ??
        currentRows
            .where((r) => r.folderPath != rootPath)
            .fold<int>(0, (sum, r) => sum + r.totalBytes);

    final baselineCats = _extractCategoryTotals(
      baselineRoot,
      baselineRows,
      rootPath,
    );
    final currentCats = _extractCategoryTotals(
      currentRoot,
      currentRows,
      rootPath,
    );

    final categoryChanges = <TimelineCategoryChange>[];
    for (final category in StorageCategory.values) {
      final before = baselineCats[category] ?? 0;
      final after = currentCats[category] ?? 0;
      if (before == 0 && after == 0) {
        continue;
      }
      categoryChanges.add(
        TimelineCategoryChange(
          category: category,
          baselineBytes: before,
          currentBytes: after,
          deltaBytes: after - before,
        ),
      );
    }
    categoryChanges.sort((a, b) {
      final deltaCmp = b.deltaBytes.abs().compareTo(a.deltaBytes.abs());
      if (deltaCmp != 0) {
        return deltaCmp;
      }
      return b.currentBytes.compareTo(a.currentBytes);
    });

    final baselineFolders = <String, ScanSnapshotEntry>{
      for (final row in baselineRows)
        if (row.folderPath != rootPath) row.folderPath: row,
    };
    final currentFolders = <String, ScanSnapshotEntry>{
      for (final row in currentRows)
        if (row.folderPath != rootPath) row.folderPath: row,
    };
    final allFolderPaths = <String>{
      ...baselineFolders.keys,
      ...currentFolders.keys,
    };

    final folderChanges = <TimelineFolderChange>[];
    for (final path in allFolderPaths) {
      final beforeEntry = baselineFolders[path];
      final afterEntry = currentFolders[path];
      final beforeBytes = beforeEntry?.totalBytes ?? 0;
      final afterBytes = afterEntry?.totalBytes ?? 0;
      final folderName = _folderDisplayName(path);
      final dominantCategory = _dominantCategoryForFolder(
        afterEntry ?? beforeEntry,
      );
      final groupLabel = _classifyFolderGroup(
        folderName: folderName,
        folderPath: path,
        dominantCategory: dominantCategory,
      );

      folderChanges.add(
        TimelineFolderChange(
          folderPath: path,
          folderName: folderName,
          groupLabel: groupLabel,
          baselineBytes: beforeBytes,
          currentBytes: afterBytes,
          deltaBytes: afterBytes - beforeBytes,
          dominantCategory: dominantCategory,
        ),
      );
    }
    folderChanges.sort((a, b) {
      final deltaCmp = b.deltaBytes.abs().compareTo(a.deltaBytes.abs());
      if (deltaCmp != 0) {
        return deltaCmp;
      }
      return b.currentBytes.compareTo(a.currentBytes);
    });

    return StorageTimelineReport(
      period: period,
      historyStatus: TimelineHistoryStatus.ready,
      rootPath: rootPath,
      baselineDate: baselineDate,
      currentDate: currentDate,
      baselineBytes: baselineTotal,
      currentBytes: currentTotal,
      netDeltaBytes: currentTotal - baselineTotal,
      dailyPoints: dailyPoints,
      categoryChanges: categoryChanges,
      folderChanges: folderChanges,
      isPartialWindow: isPartialWindow,
      recordedDaysCount: dates.length,
    );
  }

  static ({String baselineDate, bool isPartialWindow}) _selectBaselineDate(
    List<String> datesNewestFirst,
    String currentDate,
    int windowDays,
  ) {
    final currentDt = _parseDate(currentDate);
    if (currentDt == null) {
      return (baselineDate: datesNewestFirst.last, isPartialWindow: true);
    }

    final targetDt = currentDt.subtract(Duration(days: windowDays));
    final targetStr = _formatDate(targetDt);

    // Prefer the most recent snapshot on or before the target date.
    for (final date in datesNewestFirst) {
      if (date == currentDate) {
        continue;
      }
      if (date.compareTo(targetStr) <= 0) {
        return (baselineDate: date, isPartialWindow: false);
      }
    }

    // History is shorter than the requested window; use the oldest snapshot.
    return (baselineDate: datesNewestFirst.last, isPartialWindow: true);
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

  static TimelineDailyPoint _buildDailyPoint(
    String date,
    List<ScanSnapshotEntry> rows,
    String? rootPath,
  ) {
    final root = _findRootEntry(rows, rootPath);
    if (root != null) {
      return TimelineDailyPoint(
        date: date,
        totalBytes: root.totalBytes,
        fileCount: root.fileCount,
      );
    }
    var bytes = 0;
    var files = 0;
    for (final row in rows) {
      bytes += row.totalBytes;
      files += row.fileCount;
    }
    return TimelineDailyPoint(date: date, totalBytes: bytes, fileCount: files);
  }

  static Map<StorageCategory, int> _extractCategoryTotals(
    ScanSnapshotEntry? rootEntry,
    List<ScanSnapshotEntry> rows,
    String? rootPath,
  ) {
    if (rootEntry != null && rootEntry.categoryBreakdownJson != null) {
      return _decodeCategoryBreakdown(rootEntry.categoryBreakdownJson);
    }
    final totals = <StorageCategory, int>{};
    for (final row in rows) {
      if (row.folderPath == rootPath) {
        continue;
      }
      final parsed = _decodeCategoryBreakdown(row.categoryBreakdownJson);
      for (final entry in parsed.entries) {
        totals[entry.key] = (totals[entry.key] ?? 0) + entry.value;
      }
    }
    return totals;
  }

  static Map<StorageCategory, int> _decodeCategoryBreakdown(String? rawJson) {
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
        }
      }
      return result;
    } catch (_) {
      return const <StorageCategory, int>{};
    }
  }

  static StorageCategory _dominantCategoryForFolder(ScanSnapshotEntry? entry) {
    if (entry == null) {
      return StorageCategory.other;
    }
    final breakdown = _decodeCategoryBreakdown(entry.categoryBreakdownJson);
    if (breakdown.isEmpty) {
      return StorageCategory.other;
    }
    var bestCategory = StorageCategory.other;
    var bestBytes = -1;
    for (final pair in breakdown.entries) {
      if (pair.value > bestBytes) {
        bestBytes = pair.value;
        bestCategory = pair.key;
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
