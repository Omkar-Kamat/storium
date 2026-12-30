import 'enumeration_models.dart';

/// Active handle for an ongoing background directory enumeration run.
abstract interface class DirectoryEnumerationSession {
  /// Stream of batched entries discovered by background workers.
  Stream<EnumerationBatch> get batches;

  /// Stream of live progress snapshots.
  Stream<EnumerationProgress> get progress;

  /// Completes with the final [EnumerationResult] when finished or cancelled.
  Future<EnumerationResult> get result;

  /// Cooperatively pauses background enumeration workers.
  Future<void> pause();

  /// Resumes a paused enumeration session.
  Future<void> resume();

  /// Requests cooperative cancellation and cleans up background isolates.
  Future<void> cancel();
}

/// Abstract interface for V3 directory enumeration off the UI isolate (SCN-03..06,
/// SCN-19, SCN-20, SCN-23, SCN-26).
abstract interface class DirectoryEnumerator {
  /// Starts an asynchronous enumeration for [request] off the caller/UI isolate.
  DirectoryEnumerationSession enumerate(EnumerationRequest request);
}
