import 'external_drive_models.dart';

/// Pure-Dart service for detecting connected external drives and guarding
/// against mid-operation disconnects.
abstract interface class ExternalDriveService {
  /// Lists currently mounted external/removable drives.
  Future<List<ExternalDrive>> listConnectedDrives();

  /// Broadcast stream emitting updated drive lists when drives connect or
  /// disconnect.
  Stream<List<ExternalDrive>> watchDrives();

  /// Verifies whether [mountPath] (or a path inside it) is still mounted and
  /// accessible on disk.
  Future<DriveAvailabilityCheck> checkMountAvailable(String mountPath);

  /// Releases any polling timers or stream controllers.
  Future<void> dispose();
}
