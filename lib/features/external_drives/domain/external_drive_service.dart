import 'external_drive_models.dart';

/// Pure-Dart service for detecting connected external drives, maintaining
/// persistent drive profiles (`DRV-01`, `DRV-02`), restoring/reconciling
/// catalogues (`DRV-03`, `DRV-08`), guarding against disconnects and identity
/// mismatches (`DRV-06`), and performing safe eject / forget (`DRV-09`, `DRV-10`).
abstract interface class ExternalDriveService {
  /// Lists currently mounted external/removable drives.
  Future<List<ExternalDrive>> listConnectedDrives();

  /// Broadcast stream emitting updated drive lists when drives connect or
  /// disconnect.
  Stream<List<ExternalDrive>> watchDrives();

  /// Verifies whether [mountPath] (or a path inside it) is still mounted and
  /// accessible on disk.
  Future<DriveAvailabilityCheck> checkMountAvailable(String mountPath);

  /// Verifies that [path] is on a connected, non-mismatched drive (and
  /// optionally matches [expectedVolumeKey] / [expectedDeviceId] and is
  /// writable when [requireWritable] is `true`) (`DRV-06`, `DRV-07`).
  Future<DriveAvailabilityCheck> verifyDriveForPath(
    String path, {
    String? expectedVolumeKey,
    int? expectedDeviceId,
    bool requireWritable = false,
  });

  /// Lists all known drive profiles (both connected and offline) (`DRV-01`–`DRV-05`).
  Future<List<DriveProfile>> listDriveProfiles();

  /// Fetches the profile for [volumeKey], or `null` if unknown.
  Future<DriveProfile?> getDriveProfile(String volumeKey);

  /// Updates per-drive scanning preferences and exclusions (`DRV-02`).
  Future<DriveProfile?> updateScanPreferences(
    String volumeKey,
    DriveScanPreferences preferences,
  );

  /// Reconciles changes for [volumeKey] after reconnect (`DRV-03`, `DRV-08`).
  Future<DriveReconcileResult> reconcileDrive(String volumeKey);

  /// Safely unmounts and ejects the drive identified by [volumeKey] (`DRV-09`).
  Future<DriveEjectResult> safeEjectDrive(String volumeKey);

  /// Removes the profile and all indexed catalogue data for [volumeKey]
  /// (`DRV-10`), never deleting files on the physical drive.
  Future<DriveForgetResult> forgetDrive(String volumeKey);

  /// Releases any polling timers or stream controllers.
  Future<void> dispose();
}
