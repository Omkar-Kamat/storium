/// Capabilities and constraints of a filesystem on an external drive (`DRV-07`).
class FilesystemCapabilities {
  /// Creates a [FilesystemCapabilities] descriptor.
  const FilesystemCapabilities({
    required this.filesystemType,
    required this.isReadOnly,
    required this.isCaseSensitive,
    required this.supportsPosixPermissions,
    required this.supportsHardLinks,
    required this.supportsAllocatedSize,
    required this.supportsSymlinks,
    this.maxFileSizeBytes,
    this.maxFilenameBytes = 255,
    this.forbiddenFilenameChars = const <String>['/', '\x00'],
    this.forbidsTrailingDotOrSpace = false,
  });

  /// Derives capabilities from a Linux filesystem type string and mount mode.
  factory FilesystemCapabilities.forFilesystem(
    String fsType, {
    bool isReadOnly = false,
  }) {
    final normalized = fsType.trim().toLowerCase();
    final inherentReadOnly =
        isReadOnly ||
        normalized == 'iso9660' ||
        normalized == 'udf' ||
        normalized == 'squashfs';

    switch (normalized) {
      case 'vfat':
      case 'fat':
      case 'fat16':
      case 'fat32':
      case 'msdos':
        return FilesystemCapabilities(
          filesystemType: normalized,
          isReadOnly: inherentReadOnly,
          isCaseSensitive: false,
          supportsPosixPermissions: false,
          supportsHardLinks: false,
          supportsAllocatedSize: false,
          supportsSymlinks: false,
          // FAT32 maximum file size is 4 GiB - 1 byte (4,294,967,295 bytes).
          maxFileSizeBytes: 4294967295,
          forbiddenFilenameChars: const <String>[
            '/',
            '\\',
            ':',
            '*',
            '?',
            '"',
            '<',
            '>',
            '|',
            '\x00',
          ],
          forbidsTrailingDotOrSpace: true,
        );
      case 'exfat':
        return FilesystemCapabilities(
          filesystemType: normalized,
          isReadOnly: inherentReadOnly,
          isCaseSensitive: false,
          supportsPosixPermissions: false,
          supportsHardLinks: false,
          supportsAllocatedSize: false,
          supportsSymlinks: false,
          forbiddenFilenameChars: const <String>[
            '/',
            '\\',
            ':',
            '*',
            '?',
            '"',
            '<',
            '>',
            '|',
            '\x00',
          ],
          forbidsTrailingDotOrSpace: true,
        );
      case 'ntfs':
      case 'ntfs3':
      case 'fuseblk':
        return FilesystemCapabilities(
          filesystemType: normalized,
          isReadOnly: inherentReadOnly,
          isCaseSensitive: false,
          supportsPosixPermissions: false,
          supportsHardLinks: true,
          supportsAllocatedSize: true,
          supportsSymlinks: true,
          forbiddenFilenameChars: const <String>[
            '/',
            '\\',
            ':',
            '*',
            '?',
            '"',
            '<',
            '>',
            '|',
            '\x00',
          ],
          forbidsTrailingDotOrSpace: true,
        );
      default:
        // POSIX filesystems (ext4, ext3, ext2, btrfs, xfs, f2fs, zfs, etc.).
        return FilesystemCapabilities(
          filesystemType: normalized.isEmpty ? 'unknown' : normalized,
          isReadOnly: inherentReadOnly,
          isCaseSensitive: true,
          supportsPosixPermissions: true,
          supportsHardLinks: true,
          supportsAllocatedSize: true,
          supportsSymlinks: true,
        );
    }
  }

  /// Normalized filesystem type (e.g. `ext4`, `exfat`, `vfat`, `ntfs`).
  final String filesystemType;

  /// Whether writes/deletes/renames are blocked by mount or filesystem type.
  final bool isReadOnly;

  /// Whether filenames differing only in case represent distinct files.
  final bool isCaseSensitive;

  /// Whether POSIX mode bits (`chmod`) are natively stored.
  final bool supportsPosixPermissions;

  /// Whether POSIX hard links are supported.
  final bool supportsHardLinks;

  /// Whether `st_blocks` allocated size reporting is meaningful.
  final bool supportsAllocatedSize;

  /// Whether symbolic links are supported.
  final bool supportsSymlinks;

  /// Maximum single-file size in bytes (e.g. 4 GiB - 1 for FAT32), or `null`.
  final int? maxFileSizeBytes;

  /// Maximum filename length in UTF-8 bytes.
  final int maxFilenameBytes;

  /// Characters disallowed in filenames on this filesystem.
  final List<String> forbiddenFilenameChars;

  /// Whether trailing dots or spaces in filenames are disallowed (FAT/NTFS).
  final bool forbidsTrailingDotOrSpace;

  /// Short human-readable capability notes for UI badges/tooltips.
  List<String> get summaryNotes {
    final notes = <String>[];
    if (isReadOnly) {
      notes.add('Read-only');
    }
    if (!isCaseSensitive) {
      notes.add('Case-insensitive names');
    }
    if (maxFileSizeBytes != null) {
      notes.add('4 GB max file size');
    }
    if (!supportsSymlinks) {
      notes.add('No symlinks');
    }
    return notes;
  }

  /// Validates whether [fileName] and optional [fileSizeBytes] can be written to
  /// this filesystem, returning a plain-language error or `null` if valid.
  String? validateWrite({
    required String fileName,
    int? fileSizeBytes,
  }) {
    if (isReadOnly) {
      return 'This drive is mounted read-only (${filesystemType.toUpperCase()}) '
          'and cannot be modified.';
    }
    if (fileSizeBytes != null &&
        maxFileSizeBytes != null &&
        fileSizeBytes > maxFileSizeBytes!) {
      return '"$fileName" is larger than the ${filesystemType.toUpperCase()} '
          '4 GB file size limit.';
    }
    for (final ch in forbiddenFilenameChars) {
      if (ch == '/') {
        continue;
      }
      if (fileName.contains(ch)) {
        return 'Filename "$fileName" contains "$ch", which is not supported '
            'on ${filesystemType.toUpperCase()}.';
      }
    }
    if (forbidsTrailingDotOrSpace &&
        (fileName.endsWith('.') || fileName.endsWith(' '))) {
      return 'Filename "$fileName" ends with a dot or space, which is not '
          'supported on ${filesystemType.toUpperCase()}.';
    }
    if (fileName.codeUnits.length > maxFilenameBytes) {
      return 'Filename "$fileName" exceeds the $maxFilenameBytes-byte limit '
          'on ${filesystemType.toUpperCase()}.';
    }
    return null;
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is FilesystemCapabilities &&
            runtimeType == other.runtimeType &&
            filesystemType == other.filesystemType &&
            isReadOnly == other.isReadOnly &&
            isCaseSensitive == other.isCaseSensitive &&
            supportsPosixPermissions == other.supportsPosixPermissions &&
            supportsHardLinks == other.supportsHardLinks &&
            supportsAllocatedSize == other.supportsAllocatedSize &&
            supportsSymlinks == other.supportsSymlinks &&
            maxFileSizeBytes == other.maxFileSizeBytes &&
            maxFilenameBytes == other.maxFilenameBytes &&
            forbidsTrailingDotOrSpace == other.forbidsTrailingDotOrSpace;
  }

  @override
  int get hashCode => Object.hash(
        filesystemType,
        isReadOnly,
        isCaseSensitive,
        supportsPosixPermissions,
        supportsHardLinks,
        supportsAllocatedSize,
        supportsSymlinks,
        maxFileSizeBytes,
        maxFilenameBytes,
        forbidsTrailingDotOrSpace,
      );
}

/// Per-drive scanning preferences and exclusions (`DRV-02`).
class DriveScanPreferences {
  /// Creates a [DriveScanPreferences].
  const DriveScanPreferences({
    this.autoScanOnConnect = true,
    this.includeHidden = false,
    this.maxDepth,
    this.excludedPaths = const <String>[],
    this.resourceProfile = 'balanced',
  });

  /// Whether to automatically restore & reconcile index when this drive connects.
  final bool autoScanOnConnect;

  /// Whether hidden files and directories (`.` prefix) are scanned.
  final bool includeHidden;

  /// Optional maximum directory depth to scan (`null` = unlimited).
  final int? maxDepth;

  /// Drive-relative folder paths or folder names excluded from scanning.
  final List<String> excludedPaths;

  /// Resource profile name (`background`, `balanced`, `fast`).
  final String resourceProfile;

  /// Returns a copy with the specified fields updated.
  DriveScanPreferences copyWith({
    bool? autoScanOnConnect,
    bool? includeHidden,
    int? maxDepth,
    bool clearMaxDepth = false,
    List<String>? excludedPaths,
    String? resourceProfile,
  }) {
    return DriveScanPreferences(
      autoScanOnConnect: autoScanOnConnect ?? this.autoScanOnConnect,
      includeHidden: includeHidden ?? this.includeHidden,
      maxDepth: clearMaxDepth ? null : (maxDepth ?? this.maxDepth),
      excludedPaths: excludedPaths ?? this.excludedPaths,
      resourceProfile: resourceProfile ?? this.resourceProfile,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! DriveScanPreferences ||
        other.autoScanOnConnect != autoScanOnConnect ||
        other.includeHidden != includeHidden ||
        other.maxDepth != maxDepth ||
        other.resourceProfile != resourceProfile ||
        other.excludedPaths.length != excludedPaths.length) {
      return false;
    }
    for (var i = 0; i < excludedPaths.length; i++) {
      if (other.excludedPaths[i] != excludedPaths[i]) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
        autoScanOnConnect,
        includeHidden,
        maxDepth,
        resourceProfile,
        Object.hashAll(excludedPaths),
      );
}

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
    this.volumeKey,
    this.volumeId,
    this.fsUuid,
    this.partUuid,
    this.hardwareSerial,
    this.wwn,
    this.model,
    this.vendor,
    this.hasIdentityCollision = false,
    this.hasIdentityMismatch = false,
    this.mismatchReason,
    this.capabilities,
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

  /// Stable persistent volume identity key (`DRV-01`).
  final String? volumeKey;

  /// Surrogate `index_volumes.id` when reconciled in SQLite.
  final int? volumeId;

  /// Filesystem UUID reported by `lsblk` / `blkid`.
  final String? fsUuid;

  /// Partition UUID reported by `lsblk`.
  final String? partUuid;

  /// Hardware device serial number reported by `lsblk`.
  final String? hardwareSerial;

  /// World Wide Name identifier reported by `lsblk`.
  final String? wwn;

  /// Hardware model name.
  final String? model;

  /// Hardware vendor name.
  final String? vendor;

  /// Whether multiple connected devices shared an identical raw identifier
  /// and required collision disambiguation (`DRV-01`).
  final bool hasIdentityCollision;

  /// Whether the connected hardware/filesystem does not match the stored
  /// profile previously associated with this identifier (`DRV-06`).
  final bool hasIdentityMismatch;

  /// Plain-language explanation when [hasIdentityMismatch] is `true`.
  final String? mismatchReason;

  /// Explicit filesystem capabilities, or derived from [fileSystemType].
  final FilesystemCapabilities? capabilities;

  /// Effective filesystem capabilities for this drive (`DRV-07`).
  FilesystemCapabilities get effectiveCapabilities =>
      capabilities ??
      FilesystemCapabilities.forFilesystem(
        fileSystemType,
        isReadOnly: isReadOnly,
      );

  /// Whether modifications on this drive must be blocked (`DRV-06`, `DRV-07`).
  bool get isModificationBlocked =>
      effectiveCapabilities.isReadOnly || hasIdentityMismatch;

  /// Bytes currently used on this volume.
  int get usedBytes => totalBytes > freeBytes ? totalBytes - freeBytes : 0;

  /// Used fraction in `[0.0, 1.0]`.
  double get usedFraction =>
      totalBytes <= 0 ? 0.0 : (usedBytes / totalBytes).clamp(0.0, 1.0);

  /// Returns a copy of this drive with updated fields.
  ExternalDrive copyWith({
    String? devicePath,
    String? mountPath,
    String? label,
    String? fileSystemType,
    int? totalBytes,
    int? freeBytes,
    bool? isRemovable,
    bool? isReadOnly,
    String? transport,
    String? volumeKey,
    int? volumeId,
    String? fsUuid,
    String? partUuid,
    String? hardwareSerial,
    String? wwn,
    String? model,
    String? vendor,
    bool? hasIdentityCollision,
    bool? hasIdentityMismatch,
    String? mismatchReason,
    FilesystemCapabilities? capabilities,
  }) {
    return ExternalDrive(
      devicePath: devicePath ?? this.devicePath,
      mountPath: mountPath ?? this.mountPath,
      label: label ?? this.label,
      fileSystemType: fileSystemType ?? this.fileSystemType,
      totalBytes: totalBytes ?? this.totalBytes,
      freeBytes: freeBytes ?? this.freeBytes,
      isRemovable: isRemovable ?? this.isRemovable,
      isReadOnly: isReadOnly ?? this.isReadOnly,
      transport: transport ?? this.transport,
      volumeKey: volumeKey ?? this.volumeKey,
      volumeId: volumeId ?? this.volumeId,
      fsUuid: fsUuid ?? this.fsUuid,
      partUuid: partUuid ?? this.partUuid,
      hardwareSerial: hardwareSerial ?? this.hardwareSerial,
      wwn: wwn ?? this.wwn,
      model: model ?? this.model,
      vendor: vendor ?? this.vendor,
      hasIdentityCollision: hasIdentityCollision ?? this.hasIdentityCollision,
      hasIdentityMismatch: hasIdentityMismatch ?? this.hasIdentityMismatch,
      mismatchReason: mismatchReason ?? this.mismatchReason,
      capabilities: capabilities ?? this.capabilities,
    );
  }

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
            transport == other.transport &&
            volumeKey == other.volumeKey &&
            volumeId == other.volumeId &&
            fsUuid == other.fsUuid &&
            partUuid == other.partUuid &&
            hardwareSerial == other.hardwareSerial &&
            wwn == other.wwn &&
            hasIdentityCollision == other.hasIdentityCollision &&
            hasIdentityMismatch == other.hasIdentityMismatch &&
            mismatchReason == other.mismatchReason;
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
        volumeKey,
        volumeId,
        fsUuid,
        partUuid,
        hardwareSerial,
        wwn,
        hasIdentityCollision,
        hasIdentityMismatch,
        mismatchReason,
      );
}

/// Persistent profile for a known external drive (online or offline).
class DriveProfile {
  /// Creates a [DriveProfile].
  const DriveProfile({
    required this.volumeKey,
    required this.displayName,
    required this.filesystemType,
    required this.createdAt,
    required this.updatedAt,
    this.volumeId,
    this.fsUuid,
    this.partUuid,
    this.hardwareSerial,
    this.wwn,
    this.model,
    this.vendor,
    this.totalBytes = 0,
    this.scanPreferences = const DriveScanPreferences(),
    this.lastMountPath,
    this.lastSeenAt,
    this.lastScannedAt,
    this.lastReconciledAt,
    this.isOnline = false,
    this.connectedDrive,
    this.indexedEntryCount = 0,
    this.indexedBytes = 0,
  });

  /// Stable persistent identity key (`DRV-01`).
  final String volumeKey;

  /// Associated `index_volumes.id` if present.
  final int? volumeId;

  /// Filesystem UUID.
  final String? fsUuid;

  /// Partition UUID.
  final String? partUuid;

  /// Hardware device serial number.
  final String? hardwareSerial;

  /// World Wide Name identifier.
  final String? wwn;

  /// Hardware model name.
  final String? model;

  /// Hardware vendor name.
  final String? vendor;

  /// Human-friendly drive name.
  final String displayName;

  /// Filesystem type (e.g. `ext4`, `exfat`, `vfat`).
  final String filesystemType;

  /// Total capacity in bytes.
  final int totalBytes;

  /// Per-drive scan preferences and exclusions (`DRV-02`).
  final DriveScanPreferences scanPreferences;

  /// Most recent mount path where this drive was seen.
  final String? lastMountPath;

  /// Epoch milliseconds when this drive was last observed online.
  final int? lastSeenAt;

  /// Epoch milliseconds when this drive was last scanned.
  final int? lastScannedAt;

  /// Epoch milliseconds when this drive was last reconciled after reconnect.
  final int? lastReconciledAt;

  /// Epoch milliseconds when this profile was created.
  final int createdAt;

  /// Epoch milliseconds when this profile was last updated.
  final int updatedAt;

  /// Whether this drive is currently mounted and online.
  final bool isOnline;

  /// Live [ExternalDrive] when [isOnline] is `true`.
  final ExternalDrive? connectedDrive;

  /// Number of indexed entries currently stored in the offline/online catalogue.
  final int indexedEntryCount;

  /// Total logical bytes currently catalogued for this drive.
  final int indexedBytes;

  /// Derived filesystem capabilities (`DRV-07`).
  FilesystemCapabilities get capabilities =>
      connectedDrive?.effectiveCapabilities ??
      FilesystemCapabilities.forFilesystem(filesystemType);

  /// Returns a copy with updated fields.
  DriveProfile copyWith({
    String? volumeKey,
    int? volumeId,
    String? fsUuid,
    String? partUuid,
    String? hardwareSerial,
    String? wwn,
    String? model,
    String? vendor,
    String? displayName,
    String? filesystemType,
    int? totalBytes,
    DriveScanPreferences? scanPreferences,
    String? lastMountPath,
    int? lastSeenAt,
    int? lastScannedAt,
    int? lastReconciledAt,
    int? createdAt,
    int? updatedAt,
    bool? isOnline,
    ExternalDrive? connectedDrive,
    int? indexedEntryCount,
    int? indexedBytes,
  }) {
    return DriveProfile(
      volumeKey: volumeKey ?? this.volumeKey,
      volumeId: volumeId ?? this.volumeId,
      fsUuid: fsUuid ?? this.fsUuid,
      partUuid: partUuid ?? this.partUuid,
      hardwareSerial: hardwareSerial ?? this.hardwareSerial,
      wwn: wwn ?? this.wwn,
      model: model ?? this.model,
      vendor: vendor ?? this.vendor,
      displayName: displayName ?? this.displayName,
      filesystemType: filesystemType ?? this.filesystemType,
      totalBytes: totalBytes ?? this.totalBytes,
      scanPreferences: scanPreferences ?? this.scanPreferences,
      lastMountPath: lastMountPath ?? this.lastMountPath,
      lastSeenAt: lastSeenAt ?? this.lastSeenAt,
      lastScannedAt: lastScannedAt ?? this.lastScannedAt,
      lastReconciledAt: lastReconciledAt ?? this.lastReconciledAt,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      isOnline: isOnline ?? this.isOnline,
      connectedDrive: connectedDrive ?? this.connectedDrive,
      indexedEntryCount: indexedEntryCount ?? this.indexedEntryCount,
      indexedBytes: indexedBytes ?? this.indexedBytes,
    );
  }
}

/// Result of verifying whether an external drive path is still safely accessible
/// and matches its expected identity (`DRV-06`).
class DriveAvailabilityCheck {
  /// Creates a [DriveAvailabilityCheck].
  const DriveAvailabilityCheck({
    required this.isAvailable,
    this.reason,
    this.identityMismatch = false,
    this.isReadOnly = false,
  });

  /// The drive is mounted, verified, and accessible.
  const DriveAvailabilityCheck.available({this.isReadOnly = false})
      : isAvailable = true,
        reason = null,
        identityMismatch = false;

  /// The drive is no longer mounted, unreachable, or mismatched.
  const DriveAvailabilityCheck.unavailable(
    String message, {
    this.identityMismatch = false,
    this.isReadOnly = false,
  })  : isAvailable = false,
        reason = message;

  /// Whether the target drive/path is currently mounted and verified.
  final bool isAvailable;

  /// Plain-language reason when unavailable.
  final String? reason;

  /// Whether the path resolved to a different drive than expected (`DRV-06`).
  final bool identityMismatch;

  /// Whether the drive is currently read-only (`DRV-07`).
  final bool isReadOnly;
}

/// Result of safely ejecting an external drive (`DRV-09`).
class DriveEjectResult {
  /// Creates a [DriveEjectResult].
  const DriveEjectResult({
    required this.succeeded,
    required this.message,
    this.blockedByActiveOperation = false,
  });

  /// Whether the drive was safely unmounted/ejected.
  final bool succeeded;

  /// Plain-language status or error message.
  final String message;

  /// Whether eject was refused because a scan or file operation is active.
  final bool blockedByActiveOperation;
}

/// Result of forgetting a drive profile and its catalogue (`DRV-10`).
class DriveForgetResult {
  /// Creates a [DriveForgetResult].
  const DriveForgetResult({
    required this.succeeded,
    required this.message,
    this.blockedByActiveOperation = false,
  });

  /// Whether the profile and catalogue entries were removed.
  final bool succeeded;

  /// Plain-language status or error message.
  final String message;

  /// Whether forgetting was refused because a scan or file operation is active.
  final bool blockedByActiveOperation;
}

/// Result of restoring/reconciling a drive's index on reconnect (`DRV-03`, `DRV-08`).
class DriveReconcileResult {
  /// Creates a [DriveReconcileResult].
  const DriveReconcileResult({
    required this.succeeded,
    required this.message,
    this.remappedPathsCount = 0,
    this.addedCount = 0,
    this.updatedCount = 0,
    this.removedCount = 0,
  });

  /// Whether reconciliation completed without error.
  final bool succeeded;

  /// Plain-language summary.
  final String message;

  /// Number of cached paths remapped when the mount point changed.
  final int remappedPathsCount;

  /// Files/folders added during reconciliation.
  final int addedCount;

  /// Files/folders updated during reconciliation.
  final int updatedCount;

  /// Files/folders pruned as deleted since last connection.
  final int removedCount;
}
