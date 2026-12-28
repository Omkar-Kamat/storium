import '../services/settings_service.dart';
import 'batched_index_writer.dart';
import 'enumeration_models.dart';
import 'linux_storage_inspector.dart';

/// Resource pacing and concurrency parameters derived from a
/// [ScanPerformanceProfile] (SCN-24).
///
/// Profiles express relative concurrency, batching, and cooperative yield
/// behaviour without hardcoded CPU percentage promises.
class ScanResourceProfileConfig {
  /// Creates a [ScanResourceProfileConfig].
  const ScanResourceProfileConfig({
    required this.profile,
    required this.writerBatchSize,
    required this.writerQueueCapacity,
    required this.writerHighWaterMark,
    required this.writerLowWaterMark,
    required this.backgroundBatchDelay,
    required this.analysisConcurrency,
    required this.analysisItemDelay,
  });

  /// Resolves the [ScanResourceProfileConfig] for [profile] and optional
  /// [cpuCount].
  factory ScanResourceProfileConfig.forProfile(
    ScanPerformanceProfile profile, {
    int? cpuCount,
  }) {
    final cpus = (cpuCount ?? 4).clamp(1, 32);
    switch (profile) {
      case ScanPerformanceProfile.lowPower:
        return const ScanResourceProfileConfig(
          profile: ScanPerformanceProfile.lowPower,
          writerBatchSize: 1000,
          writerQueueCapacity: 4000,
          writerHighWaterMark: 3000,
          writerLowWaterMark: 1000,
          backgroundBatchDelay: Duration(milliseconds: 12),
          analysisConcurrency: 1,
          analysisItemDelay: Duration(milliseconds: 10),
        );
      case ScanPerformanceProfile.balanced:
        return ScanResourceProfileConfig(
          profile: ScanPerformanceProfile.balanced,
          writerBatchSize: 2500,
          writerQueueCapacity: 10000,
          writerHighWaterMark: 7500,
          writerLowWaterMark: 2500,
          backgroundBatchDelay: Duration.zero,
          analysisConcurrency: cpus >= 4 ? 2 : 1,
          analysisItemDelay: Duration.zero,
        );
      case ScanPerformanceProfile.maxSpeed:
        return ScanResourceProfileConfig(
          profile: ScanPerformanceProfile.maxSpeed,
          writerBatchSize: 4000,
          writerQueueCapacity: 16000,
          writerHighWaterMark: 12000,
          writerLowWaterMark: 4000,
          backgroundBatchDelay: Duration.zero,
          analysisConcurrency: cpus.clamp(2, 4),
          analysisItemDelay: Duration.zero,
        );
    }
  }

  /// Selected resource profile.
  final ScanPerformanceProfile profile;

  /// Number of entries per SQLite write transaction.
  final int writerBatchSize;

  /// Maximum entries buffered in the writer queue.
  final int writerQueueCapacity;

  /// Queue depth at which enumeration pauses for backpressure.
  final int writerHighWaterMark;

  /// Queue depth at which enumeration resumes after backpressure.
  final int writerLowWaterMark;

  /// Cooperative delay between background batches (`Duration.zero` for
  /// foreground/unthrottled profiles).
  final Duration backgroundBatchDelay;

  /// Maximum concurrent lazy-analysis workers for this profile.
  final int analysisConcurrency;

  /// Cooperative delay between background lazy-analysis items.
  final Duration analysisItemDelay;

  /// Computes the bounded enumeration worker count for [mediaClass].
  int workerCountFor(
    StorageMediaClass mediaClass, {
    int? cpuCount,
    int? override,
  }) {
    return AdaptiveConcurrencyPolicy.recommendConcurrency(
      mediaClass,
      profile: profile,
      cpuCount: cpuCount,
      override: override,
    );
  }

  /// Converts this profile's write settings into a [BatchedIndexWriterConfig].
  BatchedIndexWriterConfig toWriterConfig({
    int checkpointIntervalEntries = 10000,
    int directoryCacheCapacity = 32768,
  }) {
    return BatchedIndexWriterConfig(
      batchSize: writerBatchSize,
      maxQueuedEntries: writerQueueCapacity,
      lowWaterEntries: writerLowWaterMark,
      directoryCacheCapacity: directoryCacheCapacity,
      checkpointIntervalEntries: checkpointIntervalEntries,
    );
  }
}

/// Persists and retrieves the user's preferred [ScanPerformanceProfile]
/// using [SettingsService] (SCN-24).
class ScanProfilePreferenceStore {
  /// Creates a preference store backed by [settingsService].
  const ScanProfilePreferenceStore(this._settingsService);

  /// Settings key storing the active [ScanPerformanceProfile.name].
  static const String settingsKey = 'scanner_performance_profile';

  final SettingsService _settingsService;

  /// Loads the saved [ScanPerformanceProfile], defaulting to
  /// [ScanPerformanceProfile.balanced].
  Future<ScanPerformanceProfile> load() async {
    final raw = await _settingsService.getString(settingsKey);
    if (raw == null || raw.isEmpty) {
      return ScanPerformanceProfile.balanced;
    }
    for (final value in ScanPerformanceProfile.values) {
      if (value.name == raw) {
        return value;
      }
    }
    return ScanPerformanceProfile.balanced;
  }

  /// Persists [profile] as the active preference.
  Future<void> save(ScanPerformanceProfile profile) {
    return _settingsService.setString(settingsKey, profile.name);
  }
}
