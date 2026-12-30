import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:storage_keeper/core/database/app_database.dart';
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

import '../../../benchmarks/regression_gate.dart';

class _StubDiskSpaceProvider implements DiskSpaceProvider {
  const _StubDiskSpaceProvider(this.rootPath);

  final String rootPath;

  @override
  Future<DiskVolumeStats> getVolumeStats(String path) async {
    return DiskVolumeStats(
      totalBytes: 100 * 1024 * 1024 * 1024,
      usedBytes: 40 * 1024 * 1024 * 1024,
      freeBytes: 60 * 1024 * 1024 * 1024,
      mountPath: rootPath,
    );
  }
}

Map<String, dynamic> _buildReportFromBaseline(
  Map<String, dynamic> baselineConfig,
  String scale, {
  double multiplier = 1.0,
  bool correctnessVerified = true,
}) {
  final scales = baselineConfig['scales'] as Map<String, dynamic>;
  final s = scales[scale] as Map<String, dynamic>;
  Map<String, dynamic> wrap(Map<String, dynamic> src) {
    return <String, dynamic>{
      for (final entry in src.entries)
        entry.key: <String, dynamic>{
          'median': (entry.value as num).toDouble() * multiplier,
        },
    };
  }

  final mem = s['memoryMaxMib'] as Map<String, dynamic>;
  return <String, dynamic>{
    'scale': scale,
    'correctnessVerified': correctnessVerified,
    if (!correctnessVerified) 'correctnessNote': 'simulated mismatch',
    'fixture': <String, dynamic>{
      'expectedScannedFiles': s['expectedScannedFiles'],
      'expectedScannedBytes': s['expectedScannedBytes'],
    },
    'endToEndMs': wrap(s['endToEndMedianMs'] as Map<String, dynamic>),
    'startupMs': wrap(s['startupMedianMs'] as Map<String, dynamic>),
    'searchLatencyMs': wrap(s['searchMedianMs'] as Map<String, dynamic>),
    'memoryMiB': <String, dynamic>{
      'afterVmHwmMib': (mem['afterVmHwmMib'] as num).toDouble() * multiplier,
    },
  };
}

void main() {
  group('PerformanceRegressionGate (PRF-08, PRF-10)', () {
    late Map<String, dynamic> baselineConfig;
    const gate = PerformanceRegressionGate();

    setUpAll(() {
      final raw = File('benchmarks/regression_baselines.json').readAsStringSync();
      baselineConfig = jsonDecode(raw) as Map<String, dynamic>;
    });

    test('passes when metrics are within empirically measured tolerances', () {
      final reports = <Map<String, dynamic>>[
        _buildReportFromBaseline(baselineConfig, '10k', multiplier: 1.10),
        _buildReportFromBaseline(baselineConfig, '100k', multiplier: 1.15),
        _buildReportFromBaseline(baselineConfig, '1m', multiplier: 1.18),
      ];

      final result = gate.evaluate(
        baselineConfig: baselineConfig,
        resultReports: reports,
      );

      expect(result.correctnessFailures, isEmpty);
      expect(result.passed, isTrue);
      expect(result.checks.length, 27);
    });

    test('fails when scan or memory metric regresses beyond tolerance', () {
      final reports = <Map<String, dynamic>>[
        _buildReportFromBaseline(baselineConfig, '100k', multiplier: 1.35),
      ];

      final result = gate.evaluate(
        baselineConfig: baselineConfig,
        resultReports: reports,
      );

      expect(result.passed, isFalse);
      expect(result.checks.where((c) => !c.passed), isNotEmpty);
    });

    test('fails when correctnessVerified is false even if timings improve (PRF-10)', () {
      final reports = <Map<String, dynamic>>[
        _buildReportFromBaseline(
          baselineConfig,
          '10k',
          multiplier: 0.50,
          correctnessVerified: false,
        ),
      ];

      final result = gate.evaluate(
        baselineConfig: baselineConfig,
        resultReports: reports,
      );

      expect(result.passed, isFalse);
      expect(result.correctnessFailures, hasLength(1));
    });

    test('CI smoke gate: 1K live scan, startup, browse, search & watcher fast path', () async {
      final tempDir = await Directory.systemTemp.createTemp('storium_prf_gate_');
      final rootDir = Directory('${tempDir.path}/tree')..createSync();
      final dbPath = '${tempDir.path}/index.db';
      final db = AppDatabase.openAtPath(dbPath);

      try {
        // Generate 1,000 deterministic files across 10 directories.
        var expectedBytes = 0;
        for (var d = 0; d < 10; d++) {
          final sub = Directory('${rootDir.path}/dir_$d')..createSync();
          for (var f = 0; f < 100; f++) {
            final file = File('${sub.path}/item_${d}_$f.txt');
            final content = 'storium_prf_gate_${d}_$f\n';
            file.writeAsStringSync(content);
            expectedBytes += content.length;
          }
        }

        final volumeRepo = SqliteIndexVolumeRepository(db);
        final sessionRepo = SqliteIndexScanSessionRepository(db);
        final indexRepo = SqliteUnifiedIndexRepository(db);
        final settingsService = DefaultSettingsService(
          SqliteSettingsRepository(db),
        );
        final protectedRepo = SqliteProtectedLocationsRepository(db);
        final snapshotsRepo = SqliteScanSnapshotsRepository(db);
        final watcher = InotifyFilesystemWatcher();
        await watcher.startWatching(rootDir.path);

        final coordinator = DefaultIndexScanCoordinator(
          database: db,
          volumeRepository: volumeRepo,
          sessionRepository: sessionRepo,
          indexRepository: indexRepo,
          persistentScanService: DefaultPersistentScanService(
            database: db,
            volumeRepository: volumeRepo,
            sessionRepository: sessionRepo,
            indexRepository: indexRepo,
          ),
          incrementalScanService: DefaultIncrementalScanService(
            database: db,
            volumeRepository: volumeRepo,
            sessionRepository: sessionRepo,
            indexRepository: indexRepo,
          ),
          settingsService: settingsService,
        );

        final scanner = SharedIndexStorageScanner(
          unifiedIndexRepository: indexRepo,
          indexVolumeRepository: volumeRepo,
          indexScanSessionRepository: sessionRepo,
          coordinator: coordinator,
          settingsService: settingsService,
          scanSnapshotsRepository: snapshotsRepo,
          protectedLocationsRepository: protectedRepo,
          diskSpaceProvider: _StubDiskSpaceProvider(rootDir.path),
          watcher: watcher,
        );

        final snapshot = await scanner
            .startScan(rootPath: rootDir.path, forceFullRescan: true)
            .result;
        expect(snapshot.totalFiles, 1000);
        expect(snapshot.totalScannedBytes, expectedBytes);

        // Cached startup gate (< 1000 ms target; < 100 ms in CI).
        final startupSw = Stopwatch()..start();
        final cached = await scanner.loadCachedSnapshot();
        startupSw.stop();
        expect(cached, isNotNull);
        expect(startupSw.elapsedMilliseconds, lessThan(100));

        // Cached Explorer root browse gate (< 100 ms target).
        final explorer = LocalStorageExplorerService(
          unifiedIndexRepository: indexRepo,
          protectedLocationsRepository: protectedRepo,
          safeTrashService: DefaultSafeTrashService(
            trashIndexRepository: SqliteTrashIndexRepository(db),
            actionLogRepository: SqliteActionLogRepository(db),
            settingsService: settingsService,
            holdingDirectoryPath: '${tempDir.path}/holding',
          ),
          settingsService: settingsService,
          diskSpaceProvider: _StubDiskSpaceProvider(rootDir.path),
        );
        final browseSw = Stopwatch()..start();
        final browseResult = await explorer.browse(
          rootPath: rootDir.path,
          forceReloadIndex: true,
        );
        browseSw.stop();
        expect(browseResult.entries, hasLength(10));
        expect(browseSw.elapsedMilliseconds, lessThan(100));

        // Search gate (< 200 ms target).
        final fastNav = LocalFastNavigationService(
          unifiedIndexRepository: indexRepo,
        );
        final searchSw = Stopwatch()..start();
        final searchHits = await fastNav.search('item_5_42.txt');
        searchSw.stop();
        expect(searchHits.items, isNotEmpty);
        expect(searchSw.elapsedMilliseconds, lessThan(200));

        // Watcher 0-dirty fast path gate (< 250 ms in VM test).
        final fastPathSw = Stopwatch()..start();
        final fastSnapshot = await scanner.startScan(rootPath: rootDir.path).result;
        fastPathSw.stop();
        expect(fastSnapshot.totalFiles, 1000);
        expect(fastPathSw.elapsedMilliseconds, lessThan(250));

        await watcher.stop();
      } finally {
        db.raw.close();
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });
  });
}
