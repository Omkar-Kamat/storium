import 'dart:convert';
import 'dart:io';

import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/models/unified_index_models.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/index_scan_session_repository.dart';
import 'package:storage_keeper/core/database/repositories/index_volume_repository.dart';
import 'package:storage_keeper/core/database/repositories/protected_locations_repository.dart';
import 'package:storage_keeper/core/database/repositories/scan_snapshots_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/database/repositories/unified_index_repository.dart';
import 'package:storage_keeper/core/scanner/filesystem_watcher.dart';
import 'package:storage_keeper/core/scanner/incremental_scan_service.dart';
import 'package:storage_keeper/core/scanner/index_scan_coordinator.dart';
import 'package:storage_keeper/core/scanner/persistent_scan_service.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/features/dashboard/data/disk_space_provider.dart';
import 'package:storage_keeper/features/dashboard/data/shared_index_storage_scanner.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_scan_models.dart';
import 'package:storage_keeper/features/fast_navigation/data/local_fast_navigation_service.dart';
import 'package:storage_keeper/features/storage/data/local_storage_explorer_service.dart';

import 'bench_stats.dart';
import 'fixture_generator.dart';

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

SharedIndexStorageScanner _createV3Scanner(
  AppDatabase db,
  String rootPath, {
  FilesystemWatcher? watcher,
}) {
  final volumeRepo = SqliteIndexVolumeRepository(db);
  final sessionRepo = SqliteIndexScanSessionRepository(db);
  final indexRepo = SqliteUnifiedIndexRepository(db);
  final settingsService = DefaultSettingsService(SqliteSettingsRepository(db));
  final persistentScan = DefaultPersistentScanService(
    database: db,
    volumeRepository: volumeRepo,
    sessionRepository: sessionRepo,
    indexRepository: indexRepo,
  );
  final incrementalScan = DefaultIncrementalScanService(
    database: db,
    volumeRepository: volumeRepo,
    sessionRepository: sessionRepo,
    indexRepository: indexRepo,
  );
  final coordinator = DefaultIndexScanCoordinator(
    database: db,
    volumeRepository: volumeRepo,
    sessionRepository: sessionRepo,
    indexRepository: indexRepo,
    persistentScanService: persistentScan,
    incrementalScanService: incrementalScan,
    settingsService: settingsService,
  );

  return SharedIndexStorageScanner(
    unifiedIndexRepository: indexRepo,
    indexVolumeRepository: volumeRepo,
    indexScanSessionRepository: sessionRepo,
    coordinator: coordinator,
    settingsService: settingsService,
    scanSnapshotsRepository: SqliteScanSnapshotsRepository(db),
    protectedLocationsRepository: SqliteProtectedLocationsRepository(db),
    diskSpaceProvider: _StubDiskSpaceProvider(rootPath),
    watcher: watcher,
  );
}

/// Release-mode V3 scanner, startup, search, and memory benchmark harness
/// matching V2 baseline coverage and conditions (PRF-01 through PRF-06).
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

  final workDir = Directory('/var/tmp/storium_v3_bench_${scale.label}_$pid');
  final fixtureRoot = customRoot ?? '${workDir.path}/fixture';
  final dbDir = Directory('${workDir.path}/db')..createSync(recursive: true);

  try {
    stderr.writeln(
      '[v3-bench] Generating ${scale.label} (${scale.fileCount} files) at $fixtureRoot...',
    );
    final manifest = await const FixtureGenerator().generate(
      rootPath: fixtureRoot,
      totalFiles: scale.fileCount,
    );
    stderr.writeln(
      '[v3-bench] Generated ${manifest.totalOnDiskFiles} files '
      '(${manifest.expectedScannedFiles} scannable, '
      '${manifest.expectedScannedBytes} bytes) in '
      '${manifest.generationElapsedMs} ms.',
    );

    final memBefore = ProcessMemoryStats.read();
    final coldScanSamplesMs = <double>[];
    var correctnessVerified = true;
    String? correctnessNote;

    // 1. Cold full scan (fresh DB per run).
    for (var i = 0; i < runs; i++) {
      final dbPath = '${dbDir.path}/cold_$i.db';
      final db = AppDatabase.openAtPath(dbPath);
      try {
        final scanner = _createV3Scanner(db, fixtureRoot);
        final sw = Stopwatch()..start();
        final snapshot = await scanner
            .startScan(rootPath: fixtureRoot, forceFullRescan: true)
            .result;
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
      } finally {
        db.raw.close();
      }
      _deleteDbFiles(dbPath);
    }

    // 2. Persistent DB for Warm, Watcher Fast Path, Startup, Search, Incremental.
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
      final noWatchScanner = _createV3Scanner(mainDb, fixtureRoot);
      await noWatchScanner
          .startScan(rootPath: fixtureRoot, forceFullRescan: true)
          .result;

      // 2a. Warm full reconciliation (no watcher).
      for (var i = 0; i < runs; i++) {
        final sw = Stopwatch()..start();
        final snapshot = await noWatchScanner
            .startScan(rootPath: fixtureRoot)
            .result;
        sw.stop();
        warmNoWatchSamplesMs.add(sw.elapsedMicroseconds / 1000.0);
        if (snapshot.totalFiles != manifest.expectedScannedFiles) {
          correctnessVerified = false;
          correctnessNote ??=
              'Warm scan mismatch: ${snapshot.totalFiles} vs ${manifest.expectedScannedFiles}';
        }
      }

      // 2b. Warm watcher fast path (0 dirty dirs).
      final watcher = InotifyFilesystemWatcher();
      await watcher.startWatching(fixtureRoot);
      final watchScanner = _createV3Scanner(
        mainDb,
        fixtureRoot,
        watcher: watcher,
      );
      // Warm up watcher baseline.
      await watchScanner.startScan(rootPath: fixtureRoot).result;
      for (var i = 0; i < runs; i++) {
        final sw = Stopwatch()..start();
        await watchScanner.startScan(rootPath: fixtureRoot).result;
        sw.stop();
        warmWatchFastPathSamplesMs.add(sw.elapsedMicroseconds / 1000.0);
      }

      // 3. Startup benchmarks (PRF-06): loadCachedSnapshot & Explorer browse.
      for (var i = 0; i < runs; i++) {
        final sw = Stopwatch()..start();
        final cached = await watchScanner.loadCachedSnapshot();
        sw.stop();
        if (cached == null) {
          throw StateError('Expected cached snapshot to be non-null.');
        }
        startupCachedSnapshotSamplesMs.add(sw.elapsedMicroseconds / 1000.0);
      }

      final indexRepo = SqliteUnifiedIndexRepository(mainDb);
      final protectedRepo = SqliteProtectedLocationsRepository(mainDb);
      final settingsService = DefaultSettingsService(
        SqliteSettingsRepository(mainDb),
      );
      for (var i = 0; i < runs; i++) {
        final explorer = LocalStorageExplorerService(
          unifiedIndexRepository: indexRepo,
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
        unifiedIndexRepository: indexRepo,
      );
      for (var r = 0; r < runs; r++) {
        for (final query in queries) {
          final swRepo = Stopwatch()..start();
          await indexRepo.queryEntriesKeyset(
            IndexEntryQuery(nameContains: query),
            limit: 28,
          );
          swRepo.stop();
          searchRepoSamplesMs.add(swRepo.elapsedMicroseconds / 1000.0);

          final swNav = Stopwatch()..start();
          await fastNav.search(query);
          swNav.stop();
          searchFastNavSamplesMs.add(swNav.elapsedMicroseconds / 1000.0);
        }
      }

      // 5. Incremental scans (1% mutation per run with watcher active).
      var currentManifest = manifest;
      for (var i = 0; i < runs; i++) {
        currentManifest = await const FixtureGenerator()
            .applyIncrementalMutation(
          rootPath: fixtureRoot,
          manifest: currentManifest,
        );
        // Allow inotify kernel events to settle into watcher buffer.
        await Future<void>.delayed(const Duration(milliseconds: 50));
        final sw = Stopwatch()..start();
        final snapshot = await watchScanner
            .startScan(rootPath: fixtureRoot)
            .result;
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

      await watcher.stop();
    } finally {
      mainDb.raw.close();
    }
    _deleteDbFiles(mainDbPath);

    final memAfter = ProcessMemoryStats.read();
    final report = <String, dynamic>{
      'engine': 'V3 SharedIndexStorageScanner',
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
        'sqliteQueryEntries':
            MetricSummary.fromSamples(searchRepoSamplesMs).toJson(),
        'fastNavigationSearch':
            MetricSummary.fromSamples(searchFastNavSamplesMs).toJson(),
      },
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

void _deleteDbFiles(String dbPath) {
  for (final suffix in const <String>['', '-wal', '-shm']) {
    final file = File('$dbPath$suffix');
    if (file.existsSync()) {
      file.deleteSync();
    }
  }
}

double _round2(double v) => (v * 100).roundToDouble() / 100;
