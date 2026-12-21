import 'package:storage_keeper/features/updates/domain/update_models.dart';

/// Read-only service for checking pending system, Snap, and Flatpak updates.
abstract interface class UpdateService {
  /// Returns the most recently cached update check snapshot, if available.
  Future<UpdateCheckSnapshot?> loadCachedSnapshot();

  /// Checks all supported package managers for pending updates and caches the result.
  Future<UpdateCheckSnapshot> checkForUpdates();

  /// Returns the timestamp of the last completed update check, if any.
  Future<DateTime?> getLastCheckedAt();
}
