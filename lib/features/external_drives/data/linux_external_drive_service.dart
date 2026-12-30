import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:storage_keeper/core/database/models/unified_index_models.dart';
import 'package:storage_keeper/core/database/repositories/drive_profile_repository.dart';
import 'package:storage_keeper/core/database/repositories/index_volume_repository.dart';
import 'package:storage_keeper/core/database/repositories/unified_index_repository.dart';
import 'package:storage_keeper/core/scanner/posix_lstat.dart';

import '../domain/external_drive_models.dart';
import '../domain/external_drive_service.dart';

/// Parsed entry from `/proc/mounts`.
class ProcMountEntry {
  /// Creates a [ProcMountEntry].
  const ProcMountEntry({
    required this.devicePath,
    required this.mountPath,
    required this.fileSystemType,
    required this.options,
  });

  /// Block device or source name.
  final String devicePath;

  /// Unescaped mount point path.
  final String mountPath;

  /// Filesystem type (e.g. `ext4`, `exfat`).
  final String fileSystemType;

  /// Comma-separated mount options.
  final String options;

  /// Whether `ro` is present in [options].
  bool get isReadOnly => options.split(',').contains('ro');
}

/// Metadata parsed from `lsblk -J`.
class LsblkDeviceInfo {
  /// Creates an [LsblkDeviceInfo].
  const LsblkDeviceInfo({
    required this.devicePath,
    required this.mountPath,
    this.label,
    this.fileSystemType,
    this.totalBytes = 0,
    this.freeBytes = 0,
    this.isRemovable = false,
    this.isReadOnly = false,
    this.transport,
    this.uuid,
    this.partUuid,
    this.serial,
    this.wwn,
    this.model,
    this.vendor,
  });

  /// Full `/dev/...` path.
  final String devicePath;

  /// Mount point path if mounted.
  final String? mountPath;

  /// Volume label if available.
  final String? label;

  /// Filesystem type if reported.
  final String? fileSystemType;

  /// Total capacity in bytes.
  final int totalBytes;

  /// Free space in bytes.
  final int freeBytes;

  /// Whether `rm` is true.
  final bool isRemovable;

  /// Whether `ro` is true.
  final bool isReadOnly;

  /// Bus transport (`usb`, `nvme`, `sata`, etc.).
  final String? transport;

  /// Filesystem UUID (`UUID`).
  final String? uuid;

  /// Partition UUID (`PARTUUID`).
  final String? partUuid;

  /// Hardware device serial (`SERIAL`).
  final String? serial;

  /// Hardware World Wide Name (`WWN`).
  final String? wwn;

  /// Hardware model (`MODEL`).
  final String? model;

  /// Hardware vendor (`VENDOR`).
  final String? vendor;
}

/// Callback invoked to reconcile indexed entries for a drive on reconnect
/// (`DRV-08`).
typedef DriveReconcileCallback = Future<DriveReconcileResult> Function(
  ExternalDrive drive,
  DriveProfile profile,
);

/// Callback checking whether any active scan or file operation is running on
/// [mountPath] or [volumeKey].
typedef DriveBusyChecker = bool Function(String mountPath, String volumeKey);

/// Callback executing unprivileged safe eject/unmount for [devicePath] /
/// [mountPath].
typedef DriveEjectRunner = Future<({bool succeeded, String message})> Function(
  String devicePath,
  String mountPath,
);

/// Pure-Dart Linux implementation of [ExternalDriveService].
class LinuxExternalDriveService implements ExternalDriveService {
  /// Creates a [LinuxExternalDriveService].
  LinuxExternalDriveService({
    this.pollInterval = const Duration(seconds: 3),
    this.indexVolumeRepository,
    this.driveProfileRepository,
    this.unifiedIndexRepository,
    this.onReconcileDrive,
    this.isDriveBusy,
    Future<String> Function()? readProcMounts,
    Future<String?> Function()? runLsblk,
    Future<({int totalBytes, int freeBytes})?> Function(String mountPath)?
        statVolumeSpace,
    bool Function(String path)? directoryExists,
    int? Function(String path)? statDeviceId,
    DriveEjectRunner? ejectRunner,
  })  : _readProcMounts = readProcMounts ?? _defaultReadProcMounts,
        _runLsblk = runLsblk ?? _defaultRunLsblk,
        _statVolumeSpace = statVolumeSpace ?? _defaultStatVolumeSpace,
        _directoryExists = directoryExists ?? _defaultDirectoryExists,
        _statDeviceId = statDeviceId ?? _defaultStatDeviceId,
        _ejectRunner = ejectRunner ?? _defaultEjectRunner;

  /// Polling interval for [watchDrives].
  final Duration pollInterval;

  /// Optional shared V3 volume repository for online/offline reconciliation.
  final IndexVolumeRepository? indexVolumeRepository;

  /// Optional persistent drive profile repository (`DRV-01`, `DRV-02`).
  final DriveProfileRepository? driveProfileRepository;

  /// Optional unified index repository for mount-path remapping (`DRV-03`).
  final UnifiedIndexRepository? unifiedIndexRepository;

  /// Optional callback to reconcile filesystem changes on reconnect (`DRV-08`).
  final DriveReconcileCallback? onReconcileDrive;

  /// Optional callback returning `true` when an operation/scan is active on
  /// a drive, blocking safe eject and forget (`DRV-09`, `DRV-10`).
  final DriveBusyChecker? isDriveBusy;

  final Future<String> Function() _readProcMounts;
  final Future<String?> Function() _runLsblk;
  final Future<({int totalBytes, int freeBytes})?> Function(String mountPath)
      _statVolumeSpace;
  final bool Function(String path) _directoryExists;
  final int? Function(String path) _statDeviceId;
  final DriveEjectRunner _ejectRunner;

  StreamController<List<ExternalDrive>>? _watchController;
  Timer? _pollTimer;
  List<ExternalDrive>? _lastEmitted;
  final Set<String> _reconciledThisSession = <String>{};
  bool _isDisposed = false;

  static const Set<String> _ignoredFsTypes = <String>{
    'squashfs',
    'tmpfs',
    'devtmpfs',
    'proc',
    'sysfs',
    'cgroup',
    'cgroup2',
    'overlay',
    'fuse.portal',
    'fuse.gvfsd-fuse',
    'fuse.snapfuse',
    'fusectl',
    'efivarfs',
    'pstore',
    'securityfs',
    'debugfs',
    'tracefs',
    'configfs',
    'hugetlbfs',
    'mqueue',
    'devpts',
    'autofs',
    'rpc_pipefs',
    'binfmt_misc',
    'nsfs',
    'bpf',
    'ramfs',
  };

  static const Set<String> _systemMountPrefixes = <String>{
    '/boot',
    '/proc',
    '/sys',
    '/dev',
    '/snap',
    '/usr',
    '/var',
    '/etc',
    '/opt',
    '/srv',
    '/tmp',
    '/home',
    '/root',
    '/lost+found',
  };

  @override
  Future<List<ExternalDrive>> listConnectedDrives() async {
    final mountsRaw = await _readProcMounts();
    final mounts = parseProcMounts(mountsRaw);
    if (mounts.isEmpty) {
      await _reconcileIndexVolumes(const <ExternalDrive>[]);
      return const <ExternalDrive>[];
    }

    final lsblkRaw = await _runLsblk();
    final lsblkMap = lsblkRaw == null
        ? const <String, LsblkDeviceInfo>{}
        : parseLsblkJson(lsblkRaw);

    final rawCandidates = <ExternalDrive>[];
    final seenMounts = <String>{};

    for (final mount in mounts) {
      if (!seenMounts.add(mount.mountPath)) {
        continue;
      }
      if (!_isCandidateExternalMount(mount, lsblkMap)) {
        continue;
      }
      if (!_directoryExists(mount.mountPath)) {
        continue;
      }

      final info = lsblkMap[mount.mountPath] ?? lsblkMap[mount.devicePath];
      var totalBytes = info?.totalBytes ?? 0;
      var freeBytes = info?.freeBytes ?? 0;
      if (totalBytes <= 0) {
        final stats = await _statVolumeSpace(mount.mountPath);
        if (stats != null) {
          totalBytes = stats.totalBytes;
          freeBytes = stats.freeBytes;
        }
      }

      final fsType = (info?.fileSystemType?.isNotEmpty ?? false)
          ? info!.fileSystemType!
          : mount.fileSystemType;
      final isReadOnly = mount.isReadOnly || (info?.isReadOnly ?? false);
      final capabilities = FilesystemCapabilities.forFilesystem(
        fsType,
        isReadOnly: isReadOnly,
      );
      final label = _resolveLabel(mount.mountPath, info?.label);
      final baseKey = buildStableVolumeKey(
        fsUuid: info?.uuid,
        partUuid: info?.partUuid,
        hardwareSerial: info?.serial ?? info?.wwn,
        fileSystemType: fsType,
        totalBytes: totalBytes,
        mountPath: mount.mountPath,
      );

      rawCandidates.add(
        ExternalDrive(
          devicePath: mount.devicePath,
          mountPath: mount.mountPath,
          label: label,
          fileSystemType: fsType,
          totalBytes: totalBytes,
          freeBytes: freeBytes,
          isRemovable: info?.isRemovable ?? true,
          isReadOnly: capabilities.isReadOnly,
          transport: info?.transport,
          volumeKey: baseKey,
          fsUuid: info?.uuid,
          partUuid: info?.partUuid,
          hardwareSerial: info?.serial,
          wwn: info?.wwn,
          model: info?.model,
          vendor: info?.vendor,
          capabilities: capabilities,
        ),
      );
    }

    // Disambiguate identical identifiers across simultaneously connected drives
    // (DRV-01) and check stored profiles for hardware/filesystem mismatch
    // (DRV-06).
    final drives = await _resolveCollisionsAndMismatches(rawCandidates);

    drives.sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    final reconciled = await _reconcileIndexVolumes(drives);
    return reconciled;
  }

  /// Builds a stable persistent identity key (`DRV-01`) combining filesystem
  /// and hardware identifiers when available.
  static String buildStableVolumeKey({
    required String fileSystemType,
    required int totalBytes,
    required String mountPath,
    String? fsUuid,
    String? partUuid,
    String? hardwareSerial,
  }) {
    final cleanFs = _cleanId(fsUuid);
    final cleanPart = _cleanId(partUuid);
    final cleanHw = _cleanId(hardwareSerial);
    final cleanFsType = fileSystemType.trim().toLowerCase();

    if (cleanFs != null) {
      if (cleanHw != null) {
        return 'fs:$cleanFs|hw:$cleanHw';
      }
      if (cleanPart != null) {
        return 'fs:$cleanFs|part:$cleanPart';
      }
      return 'fs:$cleanFs';
    }
    if (cleanPart != null) {
      return 'part:$cleanPart';
    }
    if (cleanHw != null) {
      return 'hw:$cleanHw|type:$cleanFsType|bytes:$totalBytes';
    }
    return 'mount:${_normalizePath(mountPath)}|type:$cleanFsType|bytes:$totalBytes';
  }

  static String? _cleanId(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return null;
    }
    return trimmed;
  }

  Future<List<ExternalDrive>> _resolveCollisionsAndMismatches(
    List<ExternalDrive> candidates,
  ) async {
    final keyCounts = <String, int>{};
    for (final c in candidates) {
      final k = c.volumeKey ?? c.mountPath;
      keyCounts[k] = (keyCounts[k] ?? 0) + 1;
    }

    final seenPerKey = <String, int>{};
    final resolved = <ExternalDrive>[];

    for (final candidate in candidates) {
      final baseKey = candidate.volumeKey ?? candidate.mountPath;
      final totalWithKey = keyCounts[baseKey] ?? 1;
      final occurrence = (seenPerKey[baseKey] ?? 0) + 1;
      seenPerKey[baseKey] = occurrence;

      var effectiveKey = baseKey;
      var hasCollision = false;
      if (totalWithKey > 1) {
        hasCollision = true;
        if (occurrence > 1) {
          effectiveKey = '$baseKey#col$occurrence|dev:${candidate.devicePath}';
        }
      }

      var hasMismatch = false;
      String? mismatchReason;
      final profileRepo = driveProfileRepository;
      if (profileRepo != null) {
        final stored = await profileRepo.getByVolumeKey(effectiveKey);
        if (stored != null) {
          mismatchReason = _detectIdentityMismatch(stored, candidate);
          hasMismatch = mismatchReason != null;
        }
      }

      resolved.add(
        candidate.copyWith(
          volumeKey: effectiveKey,
          hasIdentityCollision: hasCollision,
          hasIdentityMismatch: hasMismatch,
          mismatchReason: mismatchReason,
        ),
      );
    }

    return resolved;
  }

  static String? _detectIdentityMismatch(
    DriveProfile stored,
    ExternalDrive live,
  ) {
    final storedSerial = _cleanId(stored.hardwareSerial);
    final liveSerial = _cleanId(live.hardwareSerial);
    if (storedSerial != null &&
        liveSerial != null &&
        storedSerial != liveSerial) {
      return 'Hardware serial mismatch for ${stored.displayName}: '
          'expected $storedSerial, found $liveSerial. '
          'Changes are blocked to protect the wrong drive.';
    }
    if (stored.totalBytes > 0 &&
        live.totalBytes > 0 &&
        stored.totalBytes != live.totalBytes) {
      return 'Drive capacity mismatch for ${stored.displayName}: '
          'expected ${stored.totalBytes} bytes, found ${live.totalBytes} bytes. '
          'Changes are blocked.';
    }
    if (stored.filesystemType.isNotEmpty &&
        live.fileSystemType.isNotEmpty &&
        stored.filesystemType.toLowerCase() !=
            live.fileSystemType.toLowerCase()) {
      return 'Filesystem mismatch for ${stored.displayName}: '
          'expected ${stored.filesystemType}, found ${live.fileSystemType}. '
          'Changes are blocked.';
    }
    return null;
  }

  Future<List<ExternalDrive>> _reconcileIndexVolumes(
    List<ExternalDrive> mountedDrives,
  ) async {
    final repo = indexVolumeRepository;
    final profileRepo = driveProfileRepository;
    if (repo == null && profileRepo == null) {
      return mountedDrives;
    }
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final mountedKeys = <String>{};
    final updatedDrives = <ExternalDrive>[];

    for (final drive in mountedDrives) {
      final key = drive.volumeKey ?? 'path:${drive.mountPath}';
      mountedKeys.add(key);

      if (drive.hasIdentityMismatch) {
        // Do not overwrite stored profile or volume record on mismatch (DRV-06).
        updatedDrives.add(drive);
        continue;
      }

      final caps = drive.effectiveCapabilities;
      final deviceId = _statDeviceId(drive.mountPath);
      var resolvedVolumeId = drive.volumeId;

      if (repo != null) {
        final existing = await repo.getByKey(key);
        if (existing != null && existing.id != null) {
          resolvedVolumeId = existing.id;
          final wasOffline = !existing.isOnline;
          final mountChanged =
              _normalizePath(existing.mountPath) !=
                  _normalizePath(drive.mountPath);
          if (mountChanged && unifiedIndexRepository != null) {
            await unifiedIndexRepository!.remapMountPath(
              existing.id!,
              oldMountPath: existing.mountPath,
              newMountPath: drive.mountPath,
            );
          }
          await repo.upsertVolume(
            existing.copyWith(
              deviceId: deviceId,
              mountPath: drive.mountPath,
              label: drive.label,
              filesystemType: drive.fileSystemType,
              isRemovable: drive.isRemovable,
              isOnline: true,
              totalBytes: drive.totalBytes > 0 ? drive.totalBytes : null,
              availableBytes: drive.freeBytes >= 0 ? drive.freeBytes : null,
              supportsHardLinks: caps.supportsHardLinks,
              supportsAllocatedSize: caps.supportsAllocatedSize,
              lastSeenAt: nowMs,
              updatedAt: nowMs,
            ),
          );
          if (wasOffline) {
            _reconciledThisSession.remove(key);
          }
        } else {
          final created = await repo.upsertVolume(
            IndexVolume(
              volumeKey: key,
              deviceId: deviceId,
              mountPath: drive.mountPath,
              label: drive.label,
              filesystemType: drive.fileSystemType,
              isRemovable: drive.isRemovable,
              totalBytes: drive.totalBytes > 0 ? drive.totalBytes : null,
              availableBytes: drive.freeBytes >= 0 ? drive.freeBytes : null,
              supportsHardLinks: caps.supportsHardLinks,
              supportsAllocatedSize: caps.supportsAllocatedSize,
              lastSeenAt: nowMs,
              createdAt: nowMs,
              updatedAt: nowMs,
            ),
          );
          resolvedVolumeId = created.id;
        }
      }

      if (profileRepo != null) {
        final existingProfile = await profileRepo.getByVolumeKey(key);
        final savedProfile = await profileRepo.upsertProfile(
          DriveProfile(
            volumeKey: key,
            volumeId: resolvedVolumeId ?? existingProfile?.volumeId,
            fsUuid: drive.fsUuid,
            partUuid: drive.partUuid,
            hardwareSerial: drive.hardwareSerial,
            wwn: drive.wwn,
            model: drive.model,
            vendor: drive.vendor,
            displayName: drive.label,
            filesystemType: drive.fileSystemType,
            totalBytes: drive.totalBytes,
            scanPreferences:
                existingProfile?.scanPreferences ?? const DriveScanPreferences(),
            lastMountPath: drive.mountPath,
            lastReconciledAt: existingProfile?.lastReconciledAt,
            createdAt: existingProfile?.createdAt ?? nowMs,
            updatedAt: nowMs,
          ),
        );

        if (savedProfile.scanPreferences.autoScanOnConnect &&
            onReconcileDrive != null &&
            _reconciledThisSession.add(key)) {
          unawaited(_triggerReconnectReconcile(drive, savedProfile));
        }
      }

      updatedDrives.add(drive.copyWith(volumeId: resolvedVolumeId));
    }

    if (repo != null) {
      final knownVolumes = await repo.listAll();
      for (final vol in knownVolumes) {
        if (!vol.isRemovable || vol.id == null) {
          continue;
        }
        if (!mountedKeys.contains(vol.volumeKey) && vol.isOnline) {
          await repo.setOnlineState(
            vol.id!,
            isOnline: false,
          );
          _reconciledThisSession.remove(vol.volumeKey);
        }
      }
    }

    return updatedDrives;
  }

  Future<void> _triggerReconnectReconcile(
    ExternalDrive drive,
    DriveProfile profile,
  ) async {
    try {
      final result = await onReconcileDrive!(drive, profile);
      if (result.succeeded && driveProfileRepository != null) {
        await driveProfileRepository!.markReconciled(
          profile.volumeKey,
          reconciledAt: DateTime.now().toUtc().millisecondsSinceEpoch,
          mountPath: drive.mountPath,
        );
      }
    } catch (_) {
      // Non-fatal background reconciliation failure.
    }
  }

  @override
  Stream<List<ExternalDrive>> watchDrives() {
    _watchController ??= StreamController<List<ExternalDrive>>.broadcast(
      onListen: _startPolling,
      onCancel: _stopPollingIfUnused,
    );
    return _watchController!.stream;
  }

  @override
  Future<DriveAvailabilityCheck> checkMountAvailable(String mountPath) async {
    return verifyDriveForPath(mountPath);
  }

  @override
  Future<DriveAvailabilityCheck> verifyDriveForPath(
    String path, {
    String? expectedVolumeKey,
    int? expectedDeviceId,
    bool requireWritable = false,
  }) async {
    final normalized = _normalizePath(path);
    if (normalized.isEmpty) {
      return const DriveAvailabilityCheck.unavailable(
        'No drive path was provided.',
      );
    }

    try {
      final mountsRaw = await _readProcMounts();
      final mounts = parseProcMounts(mountsRaw);
      ProcMountEntry? matchingMount;
      for (final m in mounts) {
        if (normalized == m.mountPath ||
            normalized.startsWith('${m.mountPath}/')) {
          if (matchingMount == null ||
              m.mountPath.length > matchingMount.mountPath.length) {
            matchingMount = m;
          }
        }
      }

      if (matchingMount == null) {
        return const DriveAvailabilityCheck.unavailable(
          'This drive is no longer mounted.',
        );
      }
      if (!_directoryExists(normalized)) {
        return const DriveAvailabilityCheck.unavailable(
          'This drive folder is no longer accessible.',
        );
      }

      if (expectedDeviceId != null) {
        final actualDeviceId = _statDeviceId(normalized);
        if (actualDeviceId != null && actualDeviceId != expectedDeviceId) {
          return const DriveAvailabilityCheck.unavailable(
            'A different storage device is mounted at this path. '
            'Changes are blocked to protect your data.',
            identityMismatch: true,
          );
        }
      }

      final connected = await listConnectedDrives();
      ExternalDrive? matchedDrive;
      for (final drive in connected) {
        if (normalized == drive.mountPath ||
            normalized.startsWith('${drive.mountPath}/')) {
          matchedDrive = drive;
          break;
        }
      }

      if (matchedDrive != null) {
        if (matchedDrive.hasIdentityMismatch) {
          return DriveAvailabilityCheck.unavailable(
            matchedDrive.mismatchReason ??
                'Connected drive identity does not match its saved profile.',
            identityMismatch: true,
            isReadOnly: matchedDrive.isReadOnly,
          );
        }
        if (expectedVolumeKey != null &&
            matchedDrive.volumeKey != expectedVolumeKey) {
          return DriveAvailabilityCheck.unavailable(
            'Expected drive ($expectedVolumeKey) is not the drive mounted at '
            '${matchedDrive.mountPath}. Changes are blocked.',
            identityMismatch: true,
            isReadOnly: matchedDrive.isReadOnly,
          );
        }
        if (requireWritable && matchedDrive.isReadOnly) {
          return DriveAvailabilityCheck.unavailable(
            '${matchedDrive.label} is mounted read-only and cannot be modified.',
            isReadOnly: true,
          );
        }
        return DriveAvailabilityCheck.available(
          isReadOnly: matchedDrive.isReadOnly,
        );
      }

      if (expectedVolumeKey != null) {
        return const DriveAvailabilityCheck.unavailable(
          'The expected external drive is disconnected.',
        );
      }

      final isRo = matchingMount.isReadOnly;
      if (requireWritable && isRo) {
        return const DriveAvailabilityCheck.unavailable(
          'This filesystem is mounted read-only and cannot be modified.',
          isReadOnly: true,
        );
      }
      return DriveAvailabilityCheck.available(isReadOnly: isRo);
    } on FileSystemException {
      return const DriveAvailabilityCheck.unavailable(
        'This drive disconnected and cannot be read.',
      );
    } catch (_) {
      return const DriveAvailabilityCheck.unavailable(
        'Could not verify that the drive is still connected.',
      );
    }
  }

  @override
  Future<List<DriveProfile>> listDriveProfiles() async {
    final connected = await listConnectedDrives();
    final connectedByKey = <String, ExternalDrive>{
      for (final d in connected)
        if (d.volumeKey != null) d.volumeKey!: d,
    };

    final profileRepo = driveProfileRepository;
    if (profileRepo == null) {
      final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      return connected
          .map(
            (d) => DriveProfile(
              volumeKey: d.volumeKey ?? d.mountPath,
              volumeId: d.volumeId,
              fsUuid: d.fsUuid,
              partUuid: d.partUuid,
              hardwareSerial: d.hardwareSerial,
              wwn: d.wwn,
              model: d.model,
              vendor: d.vendor,
              displayName: d.label,
              filesystemType: d.fileSystemType,
              totalBytes: d.totalBytes,
              lastMountPath: d.mountPath,
              lastSeenAt: nowMs,
              createdAt: nowMs,
              updatedAt: nowMs,
              isOnline: true,
              connectedDrive: d,
            ),
          )
          .toList(growable: false);
    }

    final stored = await profileRepo.listAll();
    return stored
        .map((p) {
          final live = connectedByKey[p.volumeKey];
          return p.copyWith(
            isOnline: live != null,
            connectedDrive: live,
          );
        })
        .toList(growable: false);
  }

  @override
  Future<DriveProfile?> getDriveProfile(String volumeKey) async {
    final profiles = await listDriveProfiles();
    for (final p in profiles) {
      if (p.volumeKey == volumeKey) {
        return p;
      }
    }
    return null;
  }

  @override
  Future<DriveProfile?> updateScanPreferences(
    String volumeKey,
    DriveScanPreferences preferences,
  ) async {
    final profileRepo = driveProfileRepository;
    if (profileRepo == null) {
      return null;
    }
    return profileRepo.updateScanPreferences(volumeKey, preferences);
  }

  @override
  Future<DriveReconcileResult> reconcileDrive(String volumeKey) async {
    final profiles = await listDriveProfiles();
    DriveProfile? target;
    for (final p in profiles) {
      if (p.volumeKey == volumeKey) {
        target = p;
        break;
      }
    }
    if (target == null) {
      return const DriveReconcileResult(
        succeeded: false,
        message: 'Drive profile not found.',
      );
    }
    final live = target.connectedDrive;
    if (live == null) {
      return DriveReconcileResult(
        succeeded: false,
        message: '${target.displayName} is offline. Reconnect it to reconcile changes.',
      );
    }
    if (live.hasIdentityMismatch) {
      return DriveReconcileResult(
        succeeded: false,
        message: live.mismatchReason ?? 'Drive identity mismatch.',
      );
    }
    if (onReconcileDrive == null) {
      return const DriveReconcileResult(
        succeeded: true,
        message: 'Drive online state restored.',
      );
    }
    final result = await onReconcileDrive!(live, target);
    if (result.succeeded && driveProfileRepository != null) {
      await driveProfileRepository!.markReconciled(
        volumeKey,
        reconciledAt: DateTime.now().toUtc().millisecondsSinceEpoch,
        mountPath: live.mountPath,
      );
    }
    return result;
  }

  @override
  Future<DriveEjectResult> safeEjectDrive(String volumeKey) async {
    final connected = await listConnectedDrives();
    ExternalDrive? target;
    for (final d in connected) {
      if (d.volumeKey == volumeKey) {
        target = d;
        break;
      }
    }
    if (target == null) {
      return const DriveEjectResult(
        succeeded: false,
        message: 'This drive is already disconnected.',
      );
    }

    if (isDriveBusy?.call(target.mountPath, volumeKey) ?? false) {
      return DriveEjectResult(
        succeeded: false,
        blockedByActiveOperation: true,
        message:
            'Pause or finish active operations on ${target.label} before ejecting.',
      );
    }

    final ejectOutcome = await _ejectRunner(target.devicePath, target.mountPath);
    if (!ejectOutcome.succeeded) {
      return DriveEjectResult(
        succeeded: false,
        message: ejectOutcome.message,
      );
    }

    if (indexVolumeRepository != null && target.volumeId != null) {
      await indexVolumeRepository!.setOnlineState(
        target.volumeId!,
        isOnline: false,
      );
    }
    _reconciledThisSession.remove(volumeKey);
    await _pollOnce();

    return DriveEjectResult(
      succeeded: true,
      message: '${target.label} is safe to remove.',
    );
  }

  @override
  Future<DriveForgetResult> forgetDrive(String volumeKey) async {
    final profile = await getDriveProfile(volumeKey);
    final mountPath = profile?.connectedDrive?.mountPath ??
        profile?.lastMountPath ??
        '';
    if (mountPath.isNotEmpty &&
        (isDriveBusy?.call(mountPath, volumeKey) ?? false)) {
      return DriveForgetResult(
        succeeded: false,
        blockedByActiveOperation: true,
        message:
            'Cannot forget ${profile?.displayName ?? volumeKey} while an operation or scan is active.',
      );
    }

    if (indexVolumeRepository != null) {
      final vol = await indexVolumeRepository!.getByKey(volumeKey);
      if (vol?.id != null) {
        await indexVolumeRepository!.deleteVolume(vol!.id!);
      }
    }
    if (driveProfileRepository != null) {
      await driveProfileRepository!.deleteByVolumeKey(volumeKey);
    }
    _reconciledThisSession.remove(volumeKey);
    return DriveForgetResult(
      succeeded: true,
      message:
          'Removed profile and offline catalogue for ${profile?.displayName ?? volumeKey}. Files on the drive were not touched.',
    );
  }

  @override
  Future<void> dispose() async {
    _isDisposed = true;
    _pollTimer?.cancel();
    _pollTimer = null;
    await _watchController?.close();
    _watchController = null;
  }

  void _startPolling() {
    if (_isDisposed || _pollTimer != null) {
      return;
    }
    unawaited(_pollOnce());
    _pollTimer = Timer.periodic(pollInterval, (_) {
      unawaited(_pollOnce());
    });
  }

  void _stopPollingIfUnused() {
    if (!(_watchController?.hasListener ?? false)) {
      _pollTimer?.cancel();
      _pollTimer = null;
    }
  }

  Future<void> _pollOnce() async {
    if (_isDisposed) {
      return;
    }
    try {
      final current = await listConnectedDrives();
      if (_isDisposed) {
        return;
      }
      if (!_listEquals(_lastEmitted, current)) {
        _lastEmitted = current;
        _watchController?.add(current);
      }
    } catch (_) {
      // Ignore transient polling errors so watching never crashes.
    }
  }

  static bool _listEquals(List<ExternalDrive>? a, List<ExternalDrive> b) {
    if (a == null || a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }

  /// Parses `/proc/mounts` lines and unescapes octal `\040` sequences.
  static List<ProcMountEntry> parseProcMounts(String raw) {
    final entries = <ProcMountEntry>[];
    for (final line in raw.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || trimmed.startsWith('#')) {
        continue;
      }
      final parts = trimmed.split(RegExp(r'\s+'));
      if (parts.length < 4) {
        continue;
      }
      entries.add(
        ProcMountEntry(
          devicePath: _unescapeMountField(parts[0]),
          mountPath: _normalizePath(_unescapeMountField(parts[1])),
          fileSystemType: parts[2],
          options: parts[3],
        ),
      );
    }
    return entries;
  }

  /// Parses `lsblk -J -b -o ...` output keyed by both mountpoint and device path.
  static Map<String, LsblkDeviceInfo> parseLsblkJson(String raw) {
    final result = <String, LsblkDeviceInfo>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return result;
      }
      final devices = decoded['blockdevices'];
      if (devices is! List) {
        return result;
      }
      for (final node in devices) {
        _collectLsblkNode(
          node,
          result,
          parentTransport: null,
          parentRm: false,
          parentSerial: null,
          parentWwn: null,
          parentModel: null,
          parentVendor: null,
        );
      }
    } catch (_) {
      return const <String, LsblkDeviceInfo>{};
    }
    return result;
  }

  static void _collectLsblkNode(
    Object? rawNode,
    Map<String, LsblkDeviceInfo> out, {
    required String? parentTransport,
    required bool parentRm,
    required String? parentSerial,
    required String? parentWwn,
    required String? parentModel,
    required String? parentVendor,
  }) {
    if (rawNode is! Map<String, dynamic>) {
      return;
    }
    final name = rawNode['name'] as String?;
    final path = (rawNode['path'] as String?) ??
        (name != null ? '/dev/$name' : '');
    final mountpointRaw = rawNode['mountpoint'] as String?;
    final mountpointsRaw = rawNode['mountpoints'];
    var mountpoint = mountpointRaw;
    if ((mountpoint == null || mountpoint.isEmpty) && mountpointsRaw is List) {
      for (final item in mountpointsRaw) {
        if (item is String && item.isNotEmpty) {
          mountpoint = item;
          break;
        }
      }
    }
    final normalizedMount =
        mountpoint != null && mountpoint.isNotEmpty
            ? _normalizePath(mountpoint)
            : null;
    final transport =
        _cleanId(rawNode['tran'] as String?) ?? parentTransport;
    final isRemovable = _parseBool(rawNode['rm']) ||
        parentRm ||
        transport == 'usb' ||
        transport == 'mmc' ||
        transport == 'ieee1394';
    final isReadOnly = _parseBool(rawNode['ro']);
    final totalBytes = _parseInt(rawNode['size']);
    final freeBytes = _parseInt(rawNode['fsavail']);
    final uuid = _cleanId(rawNode['uuid'] as String?);
    final partUuid = _cleanId(rawNode['partuuid'] as String?);
    final serial =
        _cleanId(rawNode['serial'] as String?) ?? parentSerial;
    final wwn = _cleanId(rawNode['wwn'] as String?) ?? parentWwn;
    final model = _cleanId(rawNode['model'] as String?) ?? parentModel;
    final vendor = _cleanId(rawNode['vendor'] as String?) ?? parentVendor;

    if (path.isNotEmpty || normalizedMount != null) {
      final info = LsblkDeviceInfo(
        devicePath: path,
        mountPath: normalizedMount,
        label: (rawNode['label'] as String?)?.trim(),
        fileSystemType: (rawNode['fstype'] as String?)?.trim(),
        totalBytes: totalBytes,
        freeBytes: freeBytes,
        isRemovable: isRemovable,
        isReadOnly: isReadOnly,
        transport: transport,
        uuid: uuid,
        partUuid: partUuid,
        serial: serial,
        wwn: wwn,
        model: model,
        vendor: vendor,
      );
      if (path.isNotEmpty) {
        out[path] = info;
      }
      if (normalizedMount != null) {
        out[normalizedMount] = info;
      }
    }

    final children = rawNode['children'];
    if (children is List) {
      for (final child in children) {
        _collectLsblkNode(
          child,
          out,
          parentTransport: transport,
          parentRm: isRemovable,
          parentSerial: serial,
          parentWwn: wwn,
          parentModel: model,
          parentVendor: vendor,
        );
      }
    }
  }

  static bool _isCandidateExternalMount(
    ProcMountEntry mount,
    Map<String, LsblkDeviceInfo> lsblkMap,
  ) {
    if (mount.mountPath == '/' || mount.mountPath.isEmpty) {
      return false;
    }
    if (_ignoredFsTypes.contains(mount.fileSystemType)) {
      return false;
    }
    if (!mount.devicePath.startsWith('/dev/')) {
      return false;
    }
    for (final prefix in _systemMountPrefixes) {
      if (mount.mountPath == prefix || mount.mountPath.startsWith('$prefix/')) {
        return false;
      }
    }

    if (mount.mountPath.startsWith('/media/') ||
        mount.mountPath.startsWith('/mnt/') ||
        mount.mountPath.startsWith('/run/media/')) {
      return true;
    }

    final info = lsblkMap[mount.mountPath] ?? lsblkMap[mount.devicePath];
    if (info != null && info.isRemovable) {
      return true;
    }

    return false;
  }

  static String _resolveLabel(String mountPath, String? lsblkLabel) {
    if (lsblkLabel != null && lsblkLabel.trim().isNotEmpty) {
      return lsblkLabel.trim();
    }
    final segments = mountPath
        .split('/')
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    if (segments.isNotEmpty) {
      return segments.last;
    }
    return mountPath;
  }

  static String _unescapeMountField(String input) {
    return input.replaceAllMapped(RegExp(r'\\([0-7]{3})'), (match) {
      final code = int.tryParse(match.group(1)!, radix: 8);
      return code == null ? match.group(0)! : String.fromCharCode(code);
    });
  }

  static String _normalizePath(String path) {
    var normalized = path.trim();
    while (normalized.length > 1 && normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  }

  static bool _parseBool(Object? value) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) {
      final lower = value.trim().toLowerCase();
      return lower == '1' || lower == 'true';
    }
    return false;
  }

  static int _parseInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim()) ?? 0;
    return 0;
  }

  static Future<String> _defaultReadProcMounts() async {
    final file = File('/proc/mounts');
    if (!file.existsSync()) {
      return '';
    }
    return file.readAsString();
  }

  static Future<String?> _defaultRunLsblk() async {
    try {
      final result = await Process.run('lsblk', const <String>[
        '-J',
        '-b',
        '-o',
        'NAME,PATH,MOUNTPOINT,LABEL,FSTYPE,SIZE,FSAVAIL,RM,RO,TRAN,UUID,PARTUUID,SERIAL,WWN,MODEL,VENDOR',
      ]).timeout(const Duration(seconds: 5));
      if (result.exitCode == 0) {
        return result.stdout as String;
      }
    } catch (_) {
      // Fallback to /proc/mounts + df.
    }
    return null;
  }

  static Future<({int totalBytes, int freeBytes})?> _defaultStatVolumeSpace(
    String mountPath,
  ) async {
    try {
      final result = await Process.run(
        'df',
        <String>['-B1', '--', mountPath],
      ).timeout(const Duration(seconds: 5));
      if (result.exitCode != 0) {
        return null;
      }
      final lines = (result.stdout as String)
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList(growable: false);
      if (lines.length < 2) {
        return null;
      }
      final cols = lines.last.split(RegExp(r'\s+'));
      if (cols.length < 4) {
        return null;
      }
      final total = int.tryParse(cols[1]) ?? 0;
      final avail = int.tryParse(cols[3]) ?? 0;
      return (totalBytes: total, freeBytes: avail);
    } catch (_) {
      return null;
    }
  }

  static bool _defaultDirectoryExists(String path) =>
      Directory(path).existsSync();

  static int? _defaultStatDeviceId(String path) {
    final lstat = PosixLstat();
    try {
      return lstat.lstat(path)?.deviceId;
    } finally {
      lstat.dispose();
    }
  }

  static Future<({bool succeeded, String message})> _defaultEjectRunner(
    String devicePath,
    String mountPath,
  ) async {
    try {
      final udisks = await Process.run(
        'udisksctl',
        <String>['unmount', '-b', devicePath],
      ).timeout(const Duration(seconds: 15));
      if (udisks.exitCode == 0) {
        return (succeeded: true, message: 'Drive unmounted safely.');
      }
      final stderr = (udisks.stderr as String? ?? '').trim();
      final gio = await Process.run(
        'gio',
        <String>['mount', '-u', mountPath],
      ).timeout(const Duration(seconds: 15));
      if (gio.exitCode == 0) {
        return (succeeded: true, message: 'Drive unmounted safely.');
      }
      final gioErr = (gio.stderr as String? ?? '').trim();
      return (
        succeeded: false,
        message: stderr.isNotEmpty
            ? stderr
            : (gioErr.isNotEmpty
                ? gioErr
                : 'Could not unmount drive; it may still be in use.'),
      );
    } catch (e) {
      return (
        succeeded: false,
        message: 'Safe eject failed: $e',
      );
    }
  }
}
