import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/database/app_database.dart';
import 'package:storage_keeper/core/database/repositories/action_log_repository.dart';
import 'package:storage_keeper/core/database/repositories/protected_locations_repository.dart';
import 'package:storage_keeper/core/database/repositories/scan_cache_repository.dart';
import 'package:storage_keeper/core/database/repositories/scan_snapshots_repository.dart';
import 'package:storage_keeper/core/database/repositories/settings_repository.dart';
import 'package:storage_keeper/core/database/repositories/trash_index_repository.dart';
import 'package:storage_keeper/core/services/safe_trash_service.dart';
import 'package:storage_keeper/core/services/settings_service.dart';
import 'package:storage_keeper/core/theme/app_theme.dart';
import 'package:storage_keeper/features/dashboard/data/disk_space_provider.dart';
import 'package:storage_keeper/features/dashboard/data/folder_watcher.dart';
import 'package:storage_keeper/features/dashboard/data/isolate_storage_scanner.dart';
import 'package:storage_keeper/features/dashboard/data/protected_location_filter.dart';
import 'package:storage_keeper/features/dashboard/domain/storage_scan_models.dart';
import 'package:storage_keeper/features/storage/data/local_storage_explorer_service.dart';
import 'package:storage_keeper/features/storage/ui/storage_explorer_controller.dart';
import 'package:storage_keeper/features/storage/ui/storage_explorer_page.dart';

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

/// Flutter Linux release-build UI frame-time benchmark (PRF-06).
///
/// Measures build/raster/total frame timings while [IsolateStorageScanner] runs
/// a live scan in the background and [StorageExplorerPage] renders and updates.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final scaleEnv = Platform.environment['STORIUM_BENCH_SCALE'] ?? '100k';
  final scale = FixtureScale.parse(scaleEnv);
  final outPath = Platform.environment['STORIUM_FRAME_OUT'];

  final workDir = Directory('/var/tmp/storium_frame_bench_${scale.label}_$pid');
  final fixtureRoot = '${workDir.path}/fixture';
  final dbPath = '${workDir.path}/frame.db';
  await Directory(workDir.path).create(recursive: true);

  final manifest = await const FixtureGenerator().generate(
    rootPath: fixtureRoot,
    totalFiles: scale.fileCount,
  );

  final db = AppDatabase.openAtPath(dbPath);
  final cacheRepo = SqliteScanCacheRepository(db);
  final settingsService = DefaultSettingsService(SqliteSettingsRepository(db));
  final protectedRepo = SqliteProtectedLocationsRepository(db);
  final snapshotsRepo = SqliteScanSnapshotsRepository(db);

  final scanner = IsolateStorageScanner(
    scanCacheRepository: cacheRepo,
    settingsService: settingsService,
    scanSnapshotsRepository: snapshotsRepo,
    protectedLocationsRepository: protectedRepo,
    folderWatcher: _NoopFolderWatcher(),
    diskSpaceProvider: _StubDiskSpaceProvider(fixtureRoot),
    defaultRootPath: fixtureRoot,
  );

  final explorerService = LocalStorageExplorerService(
    scanCacheRepository: cacheRepo,
    protectedLocationsRepository: protectedRepo,
    safeTrashService: DefaultSafeTrashService(
      trashIndexRepository: SqliteTrashIndexRepository(db),
      actionLogRepository: SqliteActionLogRepository(db),
      settingsService: settingsService,
      holdingDirectoryPath: '/var/tmp/storium_bench_noop_holding',
    ),
    settingsService: settingsService,
    diskSpaceProvider: _StubDiskSpaceProvider(fixtureRoot),
  );

  final explorerController = StorageExplorerController(service: explorerService);

  final buildTimesMs = <double>[];
  final rasterTimesMs = <double>[];
  final totalTimesMs = <double>[];

  SchedulerBinding.instance.addTimingsCallback((List<FrameTiming> timings) {
    for (final timing in timings) {
      buildTimesMs.add(timing.buildDuration.inMicroseconds / 1000.0);
      rasterTimesMs.add(timing.rasterDuration.inMicroseconds / 1000.0);
      totalTimesMs.add(timing.totalSpan.inMicroseconds / 1000.0);
    }
  });

  runApp(
    _BenchmarkApp(
      controller: explorerController,
      scanner: scanner,
      fixtureRoot: fixtureRoot,
      manifest: manifest,
      onComplete: () async {
        // Give one final frame settle.
        await Future<void>.delayed(const Duration(milliseconds: 200));

        final jank16 = totalTimesMs.where((ms) => ms > 16.67).length;
        final jank33 = totalTimesMs.where((ms) => ms > 33.33).length;
        final mem = ProcessMemoryStats.read();

        final report = <String, dynamic>{
          'scale': scale.label,
          'totalFrames': totalTimesMs.length,
          'jankOver16_67ms': jank16,
          'severeJankOver33_33ms': jank33,
          'buildMs': MetricSummary.fromSamples(buildTimesMs).toJson(),
          'rasterMs': MetricSummary.fromSamples(rasterTimesMs).toJson(),
          'totalFrameMs': MetricSummary.fromSamples(totalTimesMs).toJson(),
          'vmHwmMib': (mem.vmHwmMib * 100).roundToDouble() / 100.0,
        };

        final encoded = const JsonEncoder.withIndent('  ').convert(report);
        stdout.writeln(encoded);
        if (outPath != null && outPath.isNotEmpty) {
          final outFile = File(outPath);
          await outFile.parent.create(recursive: true);
          await outFile.writeAsString(encoded);
        }

        await scanner.dispose();
        db.raw.close();
        if (await workDir.exists()) {
          await workDir.delete(recursive: true);
        }
        exit(0);
      },
    ),
  );
}

class _BenchmarkApp extends StatefulWidget {
  const _BenchmarkApp({
    required this.controller,
    required this.scanner,
    required this.fixtureRoot,
    required this.manifest,
    required this.onComplete,
  });

  final StorageExplorerController controller;
  final IsolateStorageScanner scanner;
  final String fixtureRoot;
  final FixtureManifest manifest;
  final Future<void> Function() onComplete;

  @override
  State<_BenchmarkApp> createState() => _BenchmarkAppState();
}

class _BenchmarkAppState extends State<_BenchmarkApp>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ticker;
  int _progressEvents = 0;

  @override
  void initState() {
    super.initState();
    // Drive continuous 60Hz animation frames during scan + explorer rebuilds
    // so frame-time callback captures UI responsiveness under load.
    _ticker = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 1),
    )..repeat();
    unawaited(_runScenario());
  }

  Future<void> _runScenario() async {
    final session = widget.scanner.startScan(
      rootPath: widget.fixtureRoot,
      forceFullRescan: true,
    );
    final sub = session.progress.listen((_) {
      if (mounted) {
        setState(() {
          _progressEvents++;
        });
      }
    });
    await session.result;
    await sub.cancel();

    // Load Explorer root index & drill into flat_dirs while rendering.
    await widget.controller.browseRoot(widget.fixtureRoot);
    await Future<void>.delayed(const Duration(milliseconds: 250));
    await widget.controller.navigateTo('${widget.fixtureRoot}/flat_dirs/flat_0');
    await Future<void>.delayed(const Duration(milliseconds: 250));

    await widget.onComplete();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      theme: AppTheme.light(),
      home: Scaffold(
        body: Column(
          children: <Widget>[
            AnimatedBuilder(
              animation: _ticker,
              builder: (context, _) => LinearProgressIndicator(
                value: _ticker.value,
              ),
            ),
            Text(
              'Scan progress events: $_progressEvents · '
              'Target: ${widget.manifest.expectedScannedFiles}',
            ),
            Expanded(
              child: StorageExplorerPage(
                controller: widget.controller,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
