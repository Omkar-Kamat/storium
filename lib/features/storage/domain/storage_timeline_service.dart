import '../../../core/database/models/storage_snapshot_record.dart';
import 'snapshot_retention_policy.dart';
import 'storage_timeline_models.dart';

/// Contract for loading historical storage comparisons and managing snapshot
/// retention (SNP-01 to SNP-06).
abstract interface class StorageTimelineService {
  /// Builds a [StorageTimelineReport] for [period], optionally targeting a
  /// specific [volumeKey] and/or comparing any two explicit snapshots
  /// ([baselineSnapshotKey] and [currentSnapshotKey]).
  Future<StorageTimelineReport> loadReport(
    TimelinePeriod period, {
    String? volumeKey,
    String? baselineSnapshotKey,
    String? currentSnapshotKey,
  });

  /// Loads the current snapshot retention and aggregation policy (SNP-06).
  Future<SnapshotRetentionPolicy> getRetentionPolicy();

  /// Updates the snapshot retention and aggregation policy (SNP-06).
  Future<void> updateRetentionPolicy(SnapshotRetentionPolicy policy);

  /// Immediately compacts expired detailed snapshots and prunes expired
  /// aggregate snapshots according to the active policy (SNP-06).
  Future<SnapshotRetentionResult> applyRetentionNow();
}
