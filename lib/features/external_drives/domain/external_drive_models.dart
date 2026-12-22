/// Represents a connected external or removable storage drive on Linux.
class ExternalDrive {
  /// Creates an [ExternalDrive].
  const ExternalDrive({
    required this.devicePath,
    required this.mountPath,
    required this.label,
    required this.fileSystemType,
    required this.totalBytes,
    required this.freeBytes,
    this.isRemovable = true,
    this.isReadOnly = false,
    this.transport,
  });

  /// Block device path (e.g. `/dev/sdb1`).
  final String devicePath;

  /// Directory where the drive is currently mounted (e.g. `/media/user/USB`).
  final String mountPath;

  /// Human-friendly volume label or folder name fallback.
  final String label;

  /// Filesystem type (e.g. `ext4`, `exfat`, `vfat`, `ntfs`).
  final String fileSystemType;

  /// Total capacity in bytes, or `0` if unavailable.
  final int totalBytes;

  /// Available free space in bytes, or `0` if unavailable.
  final int freeBytes;

  /// Whether the underlying block device is removable or external.
  final bool isRemovable;

  /// Whether the filesystem is currently mounted read-only.
  final bool isReadOnly;

  /// Optional bus transport (e.g. `usb`, `nvme`, `mmc`).
  final String? transport;

  /// Bytes currently used on this volume.
  int get usedBytes => totalBytes > freeBytes ? totalBytes - freeBytes : 0;

  /// Used fraction in `[0.0, 1.0]`.
  double get usedFraction =>
      totalBytes <= 0 ? 0.0 : (usedBytes / totalBytes).clamp(0.0, 1.0);

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is ExternalDrive &&
            runtimeType == other.runtimeType &&
            devicePath == other.devicePath &&
            mountPath == other.mountPath &&
            label == other.label &&
            fileSystemType == other.fileSystemType &&
            totalBytes == other.totalBytes &&
            freeBytes == other.freeBytes &&
            isRemovable == other.isRemovable &&
            isReadOnly == other.isReadOnly &&
            transport == other.transport;
  }

  @override
  int get hashCode => Object.hash(
        devicePath,
        mountPath,
        label,
        fileSystemType,
        totalBytes,
        freeBytes,
        isRemovable,
        isReadOnly,
        transport,
      );
}

/// Result of verifying whether an external drive path is still safely accessible.
class DriveAvailabilityCheck {
  /// Creates a [DriveAvailabilityCheck].
  const DriveAvailabilityCheck({
    required this.isAvailable,
    this.reason,
  });

  /// The drive is mounted and accessible.
  const DriveAvailabilityCheck.available() : this(isAvailable: true);

  /// The drive is no longer mounted or accessible.
  const DriveAvailabilityCheck.unavailable(String message)
      : this(isAvailable: false, reason: message);

  /// Whether the target drive/path is currently mounted and readable.
  final bool isAvailable;

  /// Plain-language reason when unavailable.
  final String? reason;
}
