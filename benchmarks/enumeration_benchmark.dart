import 'dart:convert';
import 'dart:io';

import 'package:storage_keeper/core/scanner/enumeration_models.dart';
import 'package:storage_keeper/core/scanner/parallel_directory_enumerator.dart';

import 'bench_stats.dart';
import 'fixture_generator.dart';

/// Release-mode benchmark for V3 bounded parallel directory enumeration
/// (SCN-03..06, SCN-19, SCN-20, SCN-23, SCN-26).
Future<void> main(List<String> args) async {
  var scale = FixtureScale.k10;
  var runs = 5;
  var keep = false;
  int? concurrencyOverride;
  String? outPath;

  for (final arg in args) {
    if (arg.startsWith('--scale=')) {
      scale = FixtureScale.parse(arg.substring('--scale='.length));
    } else if (arg.startsWith('--runs=')) {
      runs = int.parse(arg.substring('--runs='.length)).clamp(1, 50);
    } else if (arg == '--keep') {
      keep = true;
    } else if (arg.startsWith('--workers=')) {
      concurrencyOverride = int.parse(arg.substring('--workers='.length));
    } else if (arg.startsWith('--out=')) {
      outPath = arg.substring('--out='.length);
    }
  }

  final workDir = Directory('/var/tmp/storium_enum_bench_${scale.label}_$pid');
  final fixtureRoot = '${workDir.path}/fixture';

  try {
    stderr.writeln(
      '[enum-bench] Generating ${scale.label} (${scale.fileCount} files) at $fixtureRoot...',
    );
    final manifest = await const FixtureGenerator().generate(
      rootPath: fixtureRoot,
      totalFiles: scale.fileCount,
    );
    stderr.writeln(
      '[enum-bench] Generated ${manifest.totalOnDiskFiles} files '
      '(${manifest.expectedScannedFiles} scannable, '
      '${manifest.expectedScannedBytes} bytes) in '
      '${manifest.generationElapsedMs} ms.',
    );

    const enumerator = ParallelDirectoryEnumerator();
    final discoverySamplesMs = <double>[];
    final basicMetaSamplesMs = <double>[];
    var correctnessVerified = true;
    String? correctnessNote;
    StorageMediaClass? detectedMediaClass;
    int? usedWorkerCount;

    // 1. Discovery-only stage (SCN-05, SCN-06).
    for (var i = 0; i < runs; i++) {
      final sw = Stopwatch()..start();
      final session = enumerator.enumerate(
        EnumerationRequest(
          rootPath: fixtureRoot,
          metadataStage: EnumerationMetadataStage.discoveryOnly,
          concurrencyOverride: concurrencyOverride,
        ),
      );
      final res = await session.result;
      sw.stop();
      discoverySamplesMs.add(sw.elapsedMicroseconds / 1000.0);
      detectedMediaClass ??= res.mediaClass;
      usedWorkerCount ??= res.workerCount;

      if (res.filesDiscovered != manifest.expectedScannedFiles ||
          res.coverageStatus != EnumerationCoverageStatus.complete ||
          res.errorCount != 0) {
        correctnessVerified = false;
        correctnessNote ??=
            'Discovery mismatch run $i: files=${res.filesDiscovered} '
            '(expected ${manifest.expectedScannedFiles}), '
            'status=${res.coverageStatus}, errors=${res.errorCount}';
      }
    }

    // 2. Basic metadata stage (lstat + FileCategorizer).
    for (var i = 0; i < runs; i++) {
      final sw = Stopwatch()..start();
      final session = enumerator.enumerate(
        EnumerationRequest(
          rootPath: fixtureRoot,
          concurrencyOverride: concurrencyOverride,
        ),
      );
      final res = await session.result;
      sw.stop();
      basicMetaSamplesMs.add(sw.elapsedMicroseconds / 1000.0);

      if (res.filesDiscovered != manifest.expectedScannedFiles ||
          res.logicalBytes != manifest.expectedScannedBytes ||
          res.coverageStatus != EnumerationCoverageStatus.complete ||
          res.errorCount != 0) {
        correctnessVerified = false;
        correctnessNote ??=
            'BasicMetadata mismatch run $i: files=${res.filesDiscovered}/'
            '${res.logicalBytes} (expected ${manifest.expectedScannedFiles}/'
            '${manifest.expectedScannedBytes}), status=${res.coverageStatus}, '
            'errors=${res.errorCount}';
      }
    }

    final memAfter = ProcessMemoryStats.read();
    final report = <String, dynamic>{
      'scale': scale.label,
      'runs': runs,
      'detectedMediaClass': detectedMediaClass?.name,
      'workerCount': usedWorkerCount,
      'correctnessVerified': correctnessVerified,
      'correctnessNote': ?correctnessNote,
      'fixture': manifest.toJson(),
      'discoveryOnlyMs': MetricSummary.fromSamples(discoverySamplesMs).toJson(),
      'basicMetadataMs': MetricSummary.fromSamples(basicMetaSamplesMs).toJson(),
      'memoryMiB': <String, dynamic>{
        'afterVmHwmMib': (memAfter.vmHwmMib * 100).roundToDouble() / 100,
        'afterVmRssMib': (memAfter.vmRssMib * 100).roundToDouble() / 100,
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
