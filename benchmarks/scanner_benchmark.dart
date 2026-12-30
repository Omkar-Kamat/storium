import 'dart:convert';
import 'dart:io';

import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/models/scan_cache_entry.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/protected_locations_repository.dart';
import 'package:storage_keeper/core/database/repositories/scan_cache_repository.dart';
import 'package:storage_keeper/core/database/repositories/scan_snapshots_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/dashboard/data/disk_space_provider.dart';
import 'package:storage_keeper/features/dashboard/data/folder_watcher.dart';
import 'package:storage_keeper/features/dashboard/data/isolate_storage_scanner.dart';
import 'package:storage_keeper/features/dashboard/data/protected_location_filter.dart';
import 'package:storage_keeper/features/dashboard/data/scan_checkpoint.dart';
import 'package:storage_keeper/features/dashboard/data/scan_snapshot_aggregator.dart';
import 'package:storage_keeper/features/dashboard/domain/file_categorizer.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_scan_models.dart';
import 'package:storage_keeper/features/fast_navigation/data/local_fast_navigation_service.dart';
import 'package:storage_keeper/features/storage/data/local_storage_explorer_service.dart';

import 'bench_stats.dart';
import 'fixture_generator.dart';

class _NoopFolderWatcher implements FolderWatcher {
  @override
  bool get isWatching => false;

  @override
  String? get watchedRootPath => null;

  @override
  Future<void> startWatching(
    String rootPath, {
    ProtectedLocationFilter? protectedFilter,
  }) async {}

  @override
  Future<void> stop() async {}

  @override
  Set<String>? takeDirtyDirectories() => null;
}

class _StubDiskSpaceProvider implements DiskSpaceProvider {
  const _StubDiskSpaceProvider(this.rootPath);

  final String rootPath;

  @override
  Future<DiskVolumeStats> getVolumeStats(String path) async {
    return DiskVolumeStats(
      totalBytes: 250 * 1024 * 1024 * 1024,
      usedBytes: 120 * 1024 * 1024 * 1024,
      freeBytes: 130 * 1024 * 1024 * 1024,
      mountPath: rootPath,
    );
  }
}

SafeTrashService _createSafeTrashService(
  AppDatabase db,
  SettingsService settingsService,
) {
  return DefaultSafeTrashService(
    trashIndexRepository: SqliteTrashIndexRepository(db),
    actionLogRepository: SqliteActionLogRepository(db),
    settingsService: settingsService,
    holdingDirectoryPath: '/var/tmp/storium_bench_noop_holding',
  );
}

/// Release-mode V2 scanner, stage-breakdown, startup, search, and memory
/// benchmark harness (PRF-01 through PRF-06).
Future<void> main(List<String> args) async {
  var scale = FixtureScale.k10;
  var runs = 5;
  var keep = false;
  String? customRoot;
  String? outPath;

  for (final arg in args) {
    if (arg.startsWith('--scale=')) {
      scale = FixtureScale.parse(arg.substring('--scale='.length));
    } else if (arg.startsWith('--runs=')) {
      runs = int.parse(arg.substring('--runs='.length)).clamp(1, 50);
    } else if (arg == '--keep') {
      keep = true;
    } else if (arg.startsWith('--root=')) {
      customRoot = arg.substring('--root='.length);
    } else if (arg.startsWith('--out=')) {
      outPath = arg.substring('--out='.length);
    }
  }

  final workDir = Directory('/var/tmp/storium_bench_${scale.label}_$pid');
  final fixtureRoot = customRoot ?? '${workDir.path}/fixture';
  final dbDir = Directory('${workDir.path}/db')..createSync(recursive: true);

  try {
    stderr.writeln(
      '[bench] Generating ${scale.label} (${scale.fileCount} files) at $fixtureRoot...',
    );
    final manifest = await const FixtureGenerator().generate(
      rootPath: fixtureRoot,
      totalFiles: scale.fileCount,
    );
    stderr.writeln(
      '[bench] Generated ${manifest.totalOnDiskFiles} files '
      '(${manifest.expectedScannedFiles} scannable, '
      '${manifest.expectedScannedBytes} bytes) in '
      '${manifest.generationElapsedMs} ms.',
    );

    final memBefore = ProcessMemoryStats.read();

    // 1. Cold full scan (fresh DB per run, forceFullRescan: true).
    final coldScanSamplesMs = <double>[];
    var correctnessVerified = true;
    String? correctnessNote;

    for (var i = 0; i < runs; i++) {
      final dbPath = '${dbDir.path}/cold_$i.db';
      final db = AppDatabase.openAtPath(dbPath);
      try {
        final scanner = _createScanner(db, fixtureRoot);
        final sw = Stopwatch()..start();
        final session = scanner.startScan(
          rootPath: fixtureRoot,
          forceFullRescan: true,
        );
        final snapshot = await session.result;
        sw.stop();
        coldScanSamplesMs.add(sw.elapsedMicroseconds / 1000.0);

        if (snapshot.totalFiles != manifest.expectedScannedFiles ||
            snapshot.totalScannedBytes != manifest.expectedScannedBytes) {
          correctnessVerified = false;
          correctnessNote =
              'Mismatch on cold run $i: got ${snapshot.totalFiles} files / '
              '${snapshot.totalScannedBytes} bytes, expected '
              '${manifest.expectedScannedFiles} / ${manifest.expectedScannedBytes}';
        }
        await scanner.dispose();
      } finally {
        db.raw.close();
      }
      _deleteDbFiles(dbPath);
    }

    // 2. Populate a persistent DB for Warm, Incremental, Startup, and Search.
    final mainDbPath = '${dbDir.path}/main.db';
    final mainDb = AppDatabase.openAtPath(mainDbPath);
    final warmNoWatchSamplesMs = <double>[];
    final warmWatchFastPathSamplesMs = <double>[];
    final incrementalSamplesMs = <double>[];
    final startupCachedSnapshotSamplesMs = <double>[];
    final startupExplorerIndexSamplesMs = <double>[];
    final searchRepoSamplesMs = <double>[];
    final searchFastNavSamplesMs = <double>[];

    try {
      final scanner = _createScanner(mainDb, fixtureRoot);
      final initialSession = scanner.startScan(
        rootPath: fixtureRoot,
        forceFullRescan: true,
      );
      await initialSession.result;

      // 2a. Warm scans (no watcher: full metadata comparison walk).
      for (var i = 0; i < runs; i++) {
        final sw = Stopwatch()..start();
        final session = scanner.startScan(
          rootPath: fixtureRoot,
        );
        final snapshot = await session.result;
        sw.stop();
        warmNoWatchSamplesMs.add(sw.elapsedMicroseconds / 1000.0);
        if (snapshot.totalFiles != manifest.expectedScannedFiles) {
          correctnessVerified = false;
          correctnessNote ??=
              'Warm scan mismatch: ${snapshot.totalFiles} vs ${manifest.expectedScannedFiles}';
        }
      }

      // 2b. Warm scans with FolderWatcher active (0-dirty fast path).
      final watchScanner = IsolateStorageScanner(
        scanCacheRepository: SqliteScanCacheRepository(mainDb),
        settingsService: DefaultSettingsService(
          SqliteSettingsRepository(mainDb),
        ),
        scanSnapshotsRepository: SqliteScanSnapshotsRepository(mainDb),
        protectedLocationsRepository: SqliteProtectedLocationsRepository(
          mainDb,
        ),
        diskSpaceProvider: _StubDiskSpaceProvider(fixtureRoot),
        defaultRootPath: fixtureRoot,
      );
      // First call starts the watcher.
      await watchScanner.startScan(rootPath: fixtureRoot).result;
      for (var i = 0; i < runs; i++) {
        final sw = Stopwatch()..start();
        await watchScanner.startScan(rootPath: fixtureRoot).result;
        sw.stop();
        warmWatchFastPathSamplesMs.add(sw.elapsedMicroseconds / 1000.0);
      }
      await watchScanner.dispose();

      // 3. Startup benchmarks (PRF-06): loadCachedSnapshot & Explorer index.
      for (var i = 0; i < runs; i++) {
        final sw = Stopwatch()..start();
        final cached = await scanner.loadCachedSnapshot();
        sw.stop();
        if (cached == null) {
          throw StateError('Expected cached snapshot to be non-null.');
        }
        startupCachedSnapshotSamplesMs.add(sw.elapsedMicroseconds / 1000.0);
      }

      final cacheRepo = SqliteScanCacheRepository(mainDb);
      final protectedRepo = SqliteProtectedLocationsRepository(mainDb);
      final settingsService = DefaultSettingsService(
        SqliteSettingsRepository(mainDb),
      );
      for (var i = 0; i < runs; i++) {
        final explorer = LocalStorageExplorerService(
          scanCacheRepository: cacheRepo,
          protectedLocationsRepository: protectedRepo,
          safeTrashService: _createSafeTrashService(mainDb, settingsService),
          settingsService: settingsService,
          diskSpaceProvider: _StubDiskSpaceProvider(fixtureRoot),
        );
        final sw = Stopwatch()..start();
        await explorer.browse(
          rootPath: fixtureRoot,
          forceReloadIndex: true,
        );
        sw.stop();
        startupExplorerIndexSamplesMs.add(sw.elapsedMicroseconds / 1000.0);
      }

      // 4. Search latency benchmarks (PRF-06).
      final queries = <String>[
        ...manifest.searchTargets.take(4),
        'nonexistent_xyz_99999',
      ];
      final fastNav = LocalFastNavigationService(
        scanCacheRepository: cacheRepo,
      );
      for (var r = 0; r < runs; r++) {
        for (final query in queries) {
          final swRepo = Stopwatch()..start();
          await cacheRepo.searchByPath(query);
          swRepo.stop();
          searchRepoSamplesMs.add(swRepo.elapsedMicroseconds / 1000.0);

          final swNav = Stopwatch()..start();
          await fastNav.search(query);
          swNav.stop();
          searchFastNavSamplesMs.add(swNav.elapsedMicroseconds / 1000.0);
        }
      }

      // 5. Incremental scans (1% mutation per run).
      var currentManifest = manifest;
      for (var i = 0; i < runs; i++) {
        currentManifest = await const FixtureGenerator()
            .applyIncrementalMutation(
          rootPath: fixtureRoot,
          manifest: currentManifest,
        );
        final sw = Stopwatch()..start();
        final snapshot = await scanner.startScan(rootPath: fixtureRoot).result;
        sw.stop();
        incrementalSamplesMs.add(sw.elapsedMicroseconds / 1000.0);
        if (snapshot.totalFiles != currentManifest.expectedScannedFiles ||
            snapshot.totalScannedBytes !=
                currentManifest.expectedScannedBytes) {
          correctnessVerified = false;
          correctnessNote ??=
              'Incremental mismatch run $i: got ${snapshot.totalFiles}/'
              '${snapshot.totalScannedBytes}, expected '
              '${currentManifest.expectedScannedFiles}/'
              '${currentManifest.expectedScannedBytes}';
        }
      }

      await scanner.dispose();
    } finally {
      mainDb.raw.close();
    }
    _deleteDbFiles(mainDbPath);

    // 6. Stage breakdown profiling (PRF-05): isolate enumeration, metadata,
    // DB writing, and aggregation on the current fixture.
    final stageBreakdown = await _profileStages(
      fixtureRoot: fixtureRoot,
      dbDir: dbDir,
      runs: runs.clamp(1, 3),
    );

    final memAfter = ProcessMemoryStats.read();

    final report = <String, dynamic>{
      'scale': scale.label,
      'runs': runs,
      'fixture': manifest.toJson(),
      'correctnessVerified': correctnessVerified,
      'correctnessNote': ?correctnessNote,
      'endToEndMs': <String, dynamic>{
        'coldFullScan': MetricSummary.fromSamples(coldScanSamplesMs).toJson(),
        'warmFullWalkNoWatcher':
            MetricSummary.fromSamples(warmNoWatchSamplesMs).toJson(),
        'warmWatcherZeroDirtyFastPath':
            MetricSummary.fromSamples(warmWatchFastPathSamplesMs).toJson(),
        'incrementalOnePercentMutation':
            MetricSummary.fromSamples(incrementalSamplesMs).toJson(),
      },
      'startupMs': <String, dynamic>{
        'loadCachedSnapshot':
            MetricSummary.fromSamples(startupCachedSnapshotSamplesMs).toJson(),
        'explorerBuildRootIndex':
            MetricSummary.fromSamples(startupExplorerIndexSamplesMs).toJson(),
      },
      'searchLatencyMs': <String, dynamic>{
        'sqliteSearchByPath':
            MetricSummary.fromSamples(searchRepoSamplesMs).toJson(),
        'fastNavigationSearch':
            MetricSummary.fromSamples(searchFastNavSamplesMs).toJson(),
      },
      'stageBreakdownMs': stageBreakdown,
      'memoryMiB': <String, dynamic>{
        'beforeVmHwmMib': _round2(memBefore.vmHwmMib),
        'afterVmHwmMib': _round2(memAfter.vmHwmMib),
        'afterVmRssMib': _round2(memAfter.vmRssMib),
      },
    };

    final encoded = const JsonEncoder.withIndent('  ').convert(report);
    stdout.writeln(encoded);
    if (outPath != null) {
      final outFile = File(outPath);
      await outFile.parent.create(recursive: true);
      await outFile.writeAsString(encoded);
    }
  } finally {
    if (!keep && await workDir.exists()) {
      await workDir.delete(recursive: true);
    }
  }
}

IsolateStorageScanner _createScanner(AppDatabase db, String rootPath) {
  return IsolateStorageScanner(
    scanCacheRepository: SqliteScanCacheRepository(db),
    settingsService: DefaultSettingsService(SqliteSettingsRepository(db)),
    scanSnapshotsRepository: SqliteScanSnapshotsRepository(db),
    protectedLocationsRepository: SqliteProtectedLocationsRepository(db),
    folderWatcher: _NoopFolderWatcher(),
    diskSpaceProvider: _StubDiskSpaceProvider(rootPath),
    defaultRootPath: rootPath,
  );
}

Future<Map<String, dynamic>> _profileStages({
  required String fixtureRoot,
  required Directory dbDir,
  required int runs,
}) async {
  final enumSamplesMs = <double>[];
  final enumPlusStatSamplesMs = <double>[];
  final dbUpsertSamplesMs = <double>[];
  final checkpointWriteSamplesMs = <double>[];
  final aggregationSamplesMs = <double>[];

  final protectedFilter = ProtectedLocationFilter(const <String>[]);
  final collectedEntries = <ScanCacheEntry>[];

  for (var r = 0; r < runs; r++) {
    // Stage A: Enumeration only (Directory.list + protected filter + exists).
    final swEnum = Stopwatch()..start();
    final queueA = <String>[fixtureRoot];
    var enumFiles = 0;
    while (queueA.isNotEmpty) {
      final dirPath = queueA.removeLast();
      if (protectedFilter.isProtected(dirPath)) {
        continue;
      }
      final dir = Directory(dirPath);
      if (!await dir.exists()) {
        continue;
      }
      await for (final entity in dir.list(followLinks: false)) {
        final path = entity.path;
        if (protectedFilter.isProtected(path)) {
          continue;
        }
        if (entity is Directory) {
          queueA.add(path);
        } else if (entity is File) {
          enumFiles++;
        }
      }
    }
    swEnum.stop();
    enumSamplesMs.add(swEnum.elapsedMicroseconds / 1000.0);

    // Stage B: Enumeration + statSync + FileCategorizer.
    final nowUtc = DateTime.now().toUtc();
    if (r == 0) {
      collectedEntries.clear();
    }
    final swStat = Stopwatch()..start();
    final queueB = <String>[fixtureRoot];
    while (queueB.isNotEmpty) {
      final dirPath = queueB.removeLast();
      if (protectedFilter.isProtected(dirPath)) {
        continue;
      }
      final dir = Directory(dirPath);
      if (!await dir.exists()) {
        continue;
      }
      await for (final entity in dir.list(followLinks: false)) {
        final path = entity.path;
        if (protectedFilter.isProtected(path)) {
          continue;
        }
        if (entity is Directory) {
          queueB.add(path);
        } else if (entity is File) {
          final stat = entity.statSync();
          if (stat.type != FileSystemEntityType.file) {
            continue;
          }
          final category = FileCategorizer.categorize(path);
          if (r == 0) {
            collectedEntries.add(
              ScanCacheEntry(
                path: path,
                sizeBytes: stat.size,
                modifiedAt: stat.modified.toUtc(),
                category: category.storageKey,
                scannedAt: nowUtc,
              ),
            );
          }
        }
      }
    }
    swStat.stop();
    enumPlusStatSamplesMs.add(swStat.elapsedMicroseconds / 1000.0);

    // Stage C: DB batch upserts (1,000-row batches) + checkpoint writes.
    final stageDbPath = '${dbDir.path}/stage_$r.db';
    final stageDb = AppDatabase.openAtPath(stageDbPath);
    try {
      final repo = SqliteScanCacheRepository(stageDb);
      final settings = DefaultSettingsService(SqliteSettingsRepository(stageDb));

      final swUpsert = Stopwatch()..start();
      for (var i = 0; i < collectedEntries.length; i += 1000) {
        final end = (i + 1000).clamp(0, collectedEntries.length);
        await repo.upsertBatch(collectedEntries.sublist(i, end));
      }
      swUpsert.stop();
      dbUpsertSamplesMs.add(swUpsert.elapsedMicroseconds / 1000.0);

      final batchCount = (collectedEntries.length / 1000).ceil();
      final samplePending = List<String>.generate(
        64,
        (i) => '$fixtureRoot/deep_trees/tree_$i',
      );
      final swCheckpoint = Stopwatch()..start();
      for (var b = 0; b < batchCount; b++) {
        final cp = ScanCheckpoint(
          rootPath: fixtureRoot,
          pendingDirs: samplePending,
          scannedFiles: (b + 1) * 1000,
          scannedBytes: (b + 1) * 128000,
          changedFilesCount: (b + 1) * 1000,
          isFullRescan: true,
          startedAtUtc: nowUtc,
        );
        await settings.setString(
          'dashboard_scan_checkpoint',
          cp.toJsonString(),
        );
      }
      swCheckpoint.stop();
      checkpointWriteSamplesMs.add(swCheckpoint.elapsedMicroseconds / 1000.0);

      // Stage D: Streaming aggregation from DB (paged getPageAfter).
      final swAgg = Stopwatch()..start();
      final accumulator = StreamingSnapshotAccumulator(rootPath: fixtureRoot);
      String? afterPath;
      while (true) {
        final page = await repo.getPageAfter(
          limit: 5000,
          afterPath: afterPath,
        );
        if (page.isEmpty) {
          break;
        }
        for (final entry in page) {
          accumulator.addEntry(entry);
        }
        if (page.length < 5000) {
          break;
        }
        afterPath = page.last.path;
      }
      accumulator.build(
        volumeStats: DiskVolumeStats(
          totalBytes: 250 * 1024 * 1024 * 1024,
          usedBytes: 120 * 1024 * 1024 * 1024,
          freeBytes: 130 * 1024 * 1024 * 1024,
          mountPath: fixtureRoot,
        ),
        scannedAt: nowUtc,
        isFromCache: false,
      );
      swAgg.stop();
      aggregationSamplesMs.add(swAgg.elapsedMicroseconds / 1000.0);
    } finally {
      stageDb.raw.close();
    }
    _deleteDbFiles(stageDbPath);

    if (enumFiles == 0) {
      throw StateError('Enumerated 0 files in stage profiler.');
    }
  }

  final enumSummary = MetricSummary.fromSamples(enumSamplesMs);
  final enumPlusStatSummary = MetricSummary.fromSamples(enumPlusStatSamplesMs);
  final metadataOnlySamples = <double>[
    for (var i = 0; i < enumSamplesMs.length; i++)
      (enumPlusStatSamplesMs[i] - enumSamplesMs[i]).clamp(0, double.infinity),
  ];

  return <String, dynamic>{
    'enumerationOnly': enumSummary.toJson(),
    'enumerationPlusMetadata': enumPlusStatSummary.toJson(),
    'metadataOnlyDerived':
        MetricSummary.fromSamples(metadataOnlySamples).toJson(),
    'dbUpsertBatch1000': MetricSummary.fromSamples(dbUpsertSamplesMs).toJson(),
    'checkpointWrites':
        MetricSummary.fromSamples(checkpointWriteSamplesMs).toJson(),
    'aggregationFromDbPaged':
        MetricSummary.fromSamples(aggregationSamplesMs).toJson(),
  };
}

void _deleteDbFiles(String dbPath) {
  for (final suffix in const <String>['', '-wal', '-shm']) {
    final file = File('$dbPath$suffix');
    if (file.existsSync()) {
      file.deleteSync();
    }
  }
}

double _round2(double value) => (value * 100).roundToDouble() / 100.0;
