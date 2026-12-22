import 'storage_timeline_models.dart';

/// Contract for loading historical storage growth and shrinkage reports.
abstract interface class StorageTimelineService {
  /// Builds a [StorageTimelineReport] for [period] using saved snapshots.
  Future<StorageTimelineReport> loadReport(TimelinePeriod period);
}
