import 'dart:convert';
import 'dart:io';

/// Result of evaluating a single metric against its empirical regression gate.
class GateCheckResult {
  const GateCheckResult({
    required this.scale,
    required this.metric,
    required this.measured,
    required this.limit,
    required this.passed,
    required this.unit,
    this.note,
  });

  final String scale;
  final String metric;
  final double measured;
  final double limit;
  final bool passed;
  final String unit;
  final String? note;
}

/// Summary of evaluating one or more benchmark result JSON reports against
/// [regression_baselines.json] (`PRF-08`, `PRF-10`).
class RegressionGateReport {
  const RegressionGateReport({
    required this.checks,
    required this.correctnessFailures,
  });

  final List<GateCheckResult> checks;
  final List<String> correctnessFailures;

  bool get passed =>
      correctnessFailures.isEmpty && checks.every((c) => c.passed);
}

/// Evaluates V3 scanner and frame benchmark outputs against empirically derived
/// tolerances (`PRF-08`) and strict ground-truth correctness (`PRF-10`).
class PerformanceRegressionGate {
  const PerformanceRegressionGate();

  /// Evaluates [resultReports] against [baselineConfig].
  RegressionGateReport evaluate({
    required Map<String, dynamic> baselineConfig,
    required List<Map<String, dynamic>> resultReports,
  }) {
    final tolerances =
        baselineConfig['empiricalTolerances'] as Map<String, dynamic>;
    final scanPct = (tolerances['scanPct'] as num).toDouble();
    final scanFloorMs = (tolerances['scanFloorMs'] as num).toDouble();
    final startupPct = (tolerances['startupPct'] as num).toDouble();
    final startupFloorMs = (tolerances['startupFloorMs'] as num).toDouble();
    final searchPct = (tolerances['searchPct'] as num).toDouble();
    final searchFloorMs = (tolerances['searchFloorMs'] as num).toDouble();
    final memoryPct = (tolerances['memoryPct'] as num).toDouble();
    final memoryFloorMib = (tolerances['memoryFloorMib'] as num).toDouble();

    final scales = baselineConfig['scales'] as Map<String, dynamic>;
    final checks = <GateCheckResult>[];
    final correctnessFailures = <String>[];

    for (final report in resultReports) {
      final scale = report['scale'] as String? ?? 'unknown';

      if (report.containsKey('totalSpanMs')) {
        final frameBaseline =
            baselineConfig['frame100k'] as Map<String, dynamic>?;
        if (frameBaseline == null) {
          continue;
        }
        _checkMetric(
          checks: checks,
          scale: 'frame_$scale',
          metric: 'buildDurationMs.median',
          measured: _readMedian(report['buildDurationMs']),
          baseline: (frameBaseline['buildDurationMedianMs'] as num).toDouble(),
          pct: startupPct,
          floor: startupFloorMs,
          unit: 'ms',
        );
        _checkMetric(
          checks: checks,
          scale: 'frame_$scale',
          metric: 'totalSpanMs.median',
          measured: _readMedian(report['totalSpanMs']),
          baseline: (frameBaseline['totalSpanMedianMs'] as num).toDouble(),
          pct: scanPct,
          floor: scanFloorMs,
          unit: 'ms',
        );
        final mem = report['memoryMiB'] as Map<String, dynamic>;
        _checkMetric(
          checks: checks,
          scale: 'frame_$scale',
          metric: 'memoryMiB.vmHwmMib',
          measured: (mem['vmHwmMib'] as num).toDouble(),
          baseline: (frameBaseline['vmHwmMib'] as num).toDouble(),
          pct: memoryPct,
          floor: memoryFloorMib,
          unit: 'MiB',
        );
        continue;
      }

      // PRF-10: Never relax correctness.
      final correctness = report['correctnessVerified'] as bool? ?? false;
      if (!correctness) {
        final note = report['correctnessNote'] as String? ?? 'unknown mismatch';
        correctnessFailures.add('$scale: $note');
      }

      final scaleBaseline = scales[scale] as Map<String, dynamic>?;
      if (scaleBaseline == null) {
        correctnessFailures.add('$scale: missing baseline entry');
        continue;
      }

      final fixture = report['fixture'] as Map<String, dynamic>?;
      final expectedFiles = scaleBaseline['expectedScannedFiles'] as int?;
      final expectedBytes = scaleBaseline['expectedScannedBytes'] as int?;
      if (fixture != null && expectedFiles != null && expectedBytes != null) {
        if (fixture['expectedScannedFiles'] != expectedFiles ||
            fixture['expectedScannedBytes'] != expectedBytes) {
          correctnessFailures.add(
            '$scale: fixture ground truth mismatch '
            '(${fixture['expectedScannedFiles']}/${fixture['expectedScannedBytes']} '
            'vs $expectedFiles/$expectedBytes)',
          );
        }
      }

      _checkGroup(
        checks: checks,
        scale: scale,
        groupName: 'endToEndMs',
        measuredGroup: report['endToEndMs'] as Map<String, dynamic>,
        baselineGroup:
            scaleBaseline['endToEndMedianMs'] as Map<String, dynamic>,
        pct: scanPct,
        floor: scanFloorMs,
        unit: 'ms',
      );
      _checkGroup(
        checks: checks,
        scale: scale,
        groupName: 'startupMs',
        measuredGroup: report['startupMs'] as Map<String, dynamic>,
        baselineGroup: scaleBaseline['startupMedianMs'] as Map<String, dynamic>,
        pct: startupPct,
        floor: startupFloorMs,
        unit: 'ms',
      );
      _checkGroup(
        checks: checks,
        scale: scale,
        groupName: 'searchLatencyMs',
        measuredGroup: report['searchLatencyMs'] as Map<String, dynamic>,
        baselineGroup: scaleBaseline['searchMedianMs'] as Map<String, dynamic>,
        pct: searchPct,
        floor: searchFloorMs,
        unit: 'ms',
      );

      final mem = report['memoryMiB'] as Map<String, dynamic>;
      final memBaseline =
          scaleBaseline['memoryMaxMib'] as Map<String, dynamic>;
      _checkMetric(
        checks: checks,
        scale: scale,
        metric: 'memoryMiB.afterVmHwmMib',
        measured: (mem['afterVmHwmMib'] as num).toDouble(),
        baseline: (memBaseline['afterVmHwmMib'] as num).toDouble(),
        pct: memoryPct,
        floor: memoryFloorMib,
        unit: 'MiB',
      );
    }

    return RegressionGateReport(
      checks: checks,
      correctnessFailures: correctnessFailures,
    );
  }

  void _checkGroup({
    required List<GateCheckResult> checks,
    required String scale,
    required String groupName,
    required Map<String, dynamic> measuredGroup,
    required Map<String, dynamic> baselineGroup,
    required double pct,
    required double floor,
    required String unit,
  }) {
    for (final entry in baselineGroup.entries) {
      final measuredMetric = measuredGroup[entry.key];
      if (measuredMetric == null) {
        continue;
      }
      _checkMetric(
        checks: checks,
        scale: scale,
        metric: '$groupName.${entry.key}',
        measured: _readMedian(measuredMetric),
        baseline: (entry.value as num).toDouble(),
        pct: pct,
        floor: floor,
        unit: unit,
      );
    }
  }

  void _checkMetric({
    required List<GateCheckResult> checks,
    required String scale,
    required String metric,
    required double measured,
    required double baseline,
    required double pct,
    required double floor,
    required String unit,
  }) {
    final limit = baseline * (1.0 + pct) + floor;
    checks.add(
      GateCheckResult(
        scale: scale,
        metric: metric,
        measured: measured,
        limit: limit,
        passed: measured <= limit,
        unit: unit,
      ),
    );
  }

  double _readMedian(dynamic metricJson) {
    final map = metricJson as Map<String, dynamic>;
    return (map['median'] as num).toDouble();
  }
}

Future<void> main(List<String> args) async {
  var baselinePath = 'benchmarks/regression_baselines.json';
  final resultPaths = <String>[];

  for (final arg in args) {
    if (arg.startsWith('--baseline=')) {
      baselinePath = arg.substring('--baseline='.length);
    } else if (arg.startsWith('--results=')) {
      resultPaths.addAll(
        arg
            .substring('--results='.length)
            .split(',')
            .where((p) => p.trim().isNotEmpty),
      );
    } else if (arg.startsWith('--result=')) {
      resultPaths.add(arg.substring('--result='.length));
    }
  }

  if (resultPaths.isEmpty) {
    stderr.writeln(
      'Usage: dart run benchmarks/regression_gate.dart '
      '--baseline=benchmarks/regression_baselines.json '
      '--results=path1.json,path2.json',
    );
    exitCode = 2;
    return;
  }

  final baselineJson =
      jsonDecode(await File(baselinePath).readAsString())
          as Map<String, dynamic>;
  final reports = <Map<String, dynamic>>[];
  for (final path in resultPaths) {
    reports.add(
      jsonDecode(await File(path).readAsString()) as Map<String, dynamic>,
    );
  }

  final report = const PerformanceRegressionGate().evaluate(
    baselineConfig: baselineJson,
    resultReports: reports,
  );

  for (final failure in report.correctnessFailures) {
    stderr.writeln('[FAIL][PRF-10] $failure');
  }
  for (final check in report.checks) {
    final tag = check.passed ? 'PASS' : 'FAIL';
    stdout.writeln(
      '[$tag] ${check.scale} ${check.metric}: '
      '${check.measured.toStringAsFixed(2)} ${check.unit} '
      '(limit <= ${check.limit.toStringAsFixed(2)} ${check.unit})',
    );
  }

  if (!report.passed) {
    stderr.writeln('Performance regression gate FAILED.');
    exitCode = 1;
  } else {
    stdout.writeln('Performance regression gate PASSED (${report.checks.length} checks).');
  }
}
