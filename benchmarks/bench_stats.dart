import 'dart:io';

/// Summary statistics for a list of numeric measurements.
class MetricSummary {
  /// Creates a [MetricSummary].
  const MetricSummary({
    required this.runs,
    required this.min,
    required this.median,
    required this.p95,
    required this.max,
    required this.mean,
  });

  /// Computes [MetricSummary] from non-empty [samples].
  factory MetricSummary.fromSamples(List<double> samples) {
    if (samples.isEmpty) {
      return const MetricSummary(
        runs: 0,
        min: 0,
        median: 0,
        p95: 0,
        max: 0,
        mean: 0,
      );
    }
    final sorted = List<double>.from(samples)..sort();
    final n = sorted.length;
    final median = n.isOdd
        ? sorted[n ~/ 2]
        : (sorted[n ~/ 2 - 1] + sorted[n ~/ 2]) / 2.0;
    final p95Index = ((n - 1) * 0.95).ceil().clamp(0, n - 1);
    final sum = sorted.fold<double>(0, (acc, v) => acc + v);
    return MetricSummary(
      runs: n,
      min: sorted.first,
      median: median,
      p95: sorted[p95Index],
      max: sorted.last,
      mean: sum / n,
    );
  }

  /// Number of recorded samples.
  final int runs;

  /// Minimum observed value.
  final double min;

  /// Median (p50) value.
  final double median;

  /// 95th-percentile tail value.
  final double p95;

  /// Maximum observed tail value.
  final double max;

  /// Arithmetic mean.
  final double mean;

  /// Serializes this summary to JSON.
  Map<String, dynamic> toJson() => <String, dynamic>{
        'runs': runs,
        'min': _round2(min),
        'median': _round2(median),
        'p95': _round2(p95),
        'max': _round2(max),
        'mean': _round2(mean),
      };

  static double _round2(double value) => (value * 100).roundToDouble() / 100.0;
}

/// Reads Linux `/proc/self/status` memory metrics (`VmHWM` and `VmRSS`).
class ProcessMemoryStats {
  /// Creates a [ProcessMemoryStats].
  const ProcessMemoryStats({
    required this.vmHwmKib,
    required this.vmRssKib,
  });

  /// Reads current process memory stats from `/proc/self/status`.
  factory ProcessMemoryStats.read() {
    var hwm = 0;
    var rss = 0;
    try {
      final lines = File('/proc/self/status').readAsLinesSync();
      for (final line in lines) {
        if (line.startsWith('VmHWM:')) {
          hwm = _parseKib(line);
        } else if (line.startsWith('VmRSS:')) {
          rss = _parseKib(line);
        }
      }
    } on FileSystemException {
      // Fallback if /proc is unavailable.
    }
    return ProcessMemoryStats(vmHwmKib: hwm, vmRssKib: rss);
  }

  /// Peak resident set size (high-water mark) in KiB.
  final int vmHwmKib;

  /// Current resident set size in KiB.
  final int vmRssKib;

  /// Peak RSS in MiB.
  double get vmHwmMib => vmHwmKib / 1024.0;

  /// Current RSS in MiB.
  double get vmRssMib => vmRssKib / 1024.0;

  static int _parseKib(String line) {
    final match = RegExp(r'(\d+)\s+kB').firstMatch(line);
    if (match == null) {
      return 0;
    }
    return int.tryParse(match.group(1)!) ?? 0;
  }
}
