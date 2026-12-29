import '../../../core/database/models/storage_snapshot_record.dart';

/// User-configurable retention and aggregation policy for storage snapshots
/// (SNP-06).
class SnapshotRetentionPolicy {
  /// Creates a [SnapshotRetentionPolicy].
  const SnapshotRetentionPolicy({
    this.detailedRetentionDays = defaultDetailedRetentionDays,
    this.maxRetentionDays = defaultMaxRetentionDays,
    this.autoCompact = true,
  });

  /// Default number of days to keep file-level detail before compacting to
  /// aggregate-only summaries.
  static const int defaultDetailedRetentionDays = 30;

  /// Default total retention period in days (`0` means keep aggregates
  /// indefinitely).
  static const int defaultMaxRetentionDays = 365;

  /// Days to retain file-level detail (`storage_snapshot_files`) before
  /// compacting old snapshots into aggregate-only summaries.
  final int detailedRetentionDays;

  /// Total days to retain historical snapshots (`0` = keep aggregate
  /// snapshots forever).
  final int maxRetentionDays;

  /// Whether compaction and expiration pruning run automatically when new
  /// snapshots are recorded.
  final bool autoCompact;

  /// Returns a copy with the given fields replaced.
  SnapshotRetentionPolicy copyWith({
    int? detailedRetentionDays,
    int? maxRetentionDays,
    bool? autoCompact,
  }) {
    return SnapshotRetentionPolicy(
      detailedRetentionDays:
          detailedRetentionDays ?? this.detailedRetentionDays,
      maxRetentionDays: maxRetentionDays ?? this.maxRetentionDays,
      autoCompact: autoCompact ?? this.autoCompact,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is SnapshotRetentionPolicy &&
        other.detailedRetentionDays == detailedRetentionDays &&
        other.maxRetentionDays == maxRetentionDays &&
        other.autoCompact == autoCompact;
  }

  @override
  int get hashCode =>
      Object.hash(detailedRetentionDays, maxRetentionDays, autoCompact);
}

/// Contract for reading, updating, and applying snapshot retention &
/// aggregation settings (SNP-06).
abstract interface class SnapshotRetentionService {
  /// Loads the persisted [SnapshotRetentionPolicy].
  Future<SnapshotRetentionPolicy> getPolicy();

  /// Persists [policy].
  Future<void> setPolicy(SnapshotRetentionPolicy policy);

  /// Compacts detailed snapshots older than `detailedRetentionDays` into
  /// aggregate-only summaries and prunes snapshots older than
  /// `maxRetentionDays` (when `maxRetentionDays > 0`).
  Future<SnapshotRetentionResult> applyRetention({DateTime? asOfUtc});
}
