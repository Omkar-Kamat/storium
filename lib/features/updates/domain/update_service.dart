import 'package:storage_keeper/features/updates/domain/update_models.dart';

/// Service for checking, installing, and cleaning up system, Snap, and Flatpak updates.
abstract interface class UpdateService {
  /// Returns the most recently cached update check snapshot, if available.
  Future<UpdateCheckSnapshot?> loadCachedSnapshot();

  /// Checks all supported package managers for pending updates and caches the result.
  Future<UpdateCheckSnapshot> checkForUpdates();

  /// Returns the timestamp of the last completed update check, if any.
  Future<DateTime?> getLastCheckedAt();

  /// Installs the given [updates] (or all pending updates when empty is not
  /// passed — callers pass the selected or all list), streaming live progress.
  Future<UpdateInstallResult> installUpdates(
    List<PendingUpdate> updates, {
    void Function(UpdateInstallProgress progress)? onProgress,
  });

  /// Scans for post-update leftovers (old packages, caches, unused runtimes)
  /// and the administrator-only cleanup categories deferred from Prompt 14.
  Future<List<PostUpdateCleanupOption>> scanPostUpdateCleanup();

  /// Executes the selected post-update / admin [options] with live progress.
  Future<PostUpdateCleanupResult> runPostUpdateCleanup(
    List<PostUpdateCleanupOption> options, {
    void Function(UpdateInstallProgress progress)? onProgress,
  });

  /// Returns persisted update and cleanup history ordered newest-first.
  Future<List<UpdateHistoryEntry>> loadHistory();

  /// Requests a system restart via the standard desktop power interface.
  Future<void> requestSystemRestart();
}
