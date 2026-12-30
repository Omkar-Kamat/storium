import '../../../core/database/models/storage_snapshot_record.dart';
import '../../../core/database/repositories/storage_snapshots_repository.dart';
import '../../../core/services/settings_service.dart';
import '../domain/snapshot_retention_policy.dart';

/// Pure-Dart implementation of [SnapshotRetentionService] backed by
/// [SettingsService] and [StorageSnapshotsRepository].
class LocalSnapshotRetentionService implements SnapshotRetentionService {
  /// Creates a [LocalSnapshotRetentionService].
  LocalSnapshotRetentionService({
    required this._settingsService,
    required this._snapshotsRepository,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  static const String _keyDetailedDays = 'snapshot_detailed_retention_days';
  static const String _keyMaxDays = 'snapshot_max_retention_days';
  static const String _keyAutoCompact = 'snapshot_auto_compact';

  final SettingsService _settingsService;
  final StorageSnapshotsRepository _snapshotsRepository;
  final DateTime Function() _clock;

  @override
  Future<SnapshotRetentionPolicy> getPolicy() async {
    final detailedDays = await _settingsService.getInt(_keyDetailedDays);
    final maxDays = await _settingsService.getInt(_keyMaxDays);
    final autoCompact = await _settingsService.getBool(_keyAutoCompact);
    return SnapshotRetentionPolicy(
      detailedRetentionDays: (detailedDays != null && detailedDays >= 1)
          ? detailedDays
          : SnapshotRetentionPolicy.defaultDetailedRetentionDays,
      maxRetentionDays: (maxDays != null && maxDays >= 0)
          ? maxDays
          : SnapshotRetentionPolicy.defaultMaxRetentionDays,
      autoCompact: autoCompact ?? true,
    );
  }

  @override
  Future<void> setPolicy(SnapshotRetentionPolicy policy) async {
    final clampedDetailed = policy.detailedRetentionDays < 1
        ? 1
        : policy.detailedRetentionDays;
    final clampedMax = policy.maxRetentionDays < 0
        ? 0
        : policy.maxRetentionDays;
    await _settingsService.setInt(_keyDetailedDays, clampedDetailed);
    await _settingsService.setInt(_keyMaxDays, clampedMax);
    await _settingsService.setBool(_keyAutoCompact, value: policy.autoCompact);
  }

  @override
  Future<SnapshotRetentionResult> applyRetention({DateTime? asOfUtc}) async {
    final policy = await getPolicy();
    final now = (asOfUtc ?? _clock()).toUtc();
    final compactCutoff = now.subtract(
      Duration(days: policy.detailedRetentionDays),
    );
    final compactedCount = await _snapshotsRepository
        .compactSnapshotsOlderThan(compactCutoff);

    var prunedCount = 0;
    if (policy.maxRetentionDays > 0) {
      final pruneCutoff = now.subtract(Duration(days: policy.maxRetentionDays));
      prunedCount = await _snapshotsRepository.pruneSnapshotsOlderThan(
        pruneCutoff,
      );
    }

    return SnapshotRetentionResult(
      compactedCount: compactedCount,
      prunedCount: prunedCount,
    );
  }
}
