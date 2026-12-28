import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:storage_keeper/core/database/models/unified_index_models.dart';
import 'package:storage_keeper/core/database/repositories/index_volume_repository.dart';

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
}

/// Pure-Dart Linux implementation of [ExternalDriveService].
class LinuxExternalDriveService implements ExternalDriveService {
  /// Creates a [LinuxExternalDriveService].
  LinuxExternalDriveService({
    this.pollInterval = const Duration(seconds: 3),
    this.indexVolumeRepository,
    Future<String> Function()? readProcMounts,
    Future<String?> Function()? runLsblk,
    Future<({int totalBytes, int freeBytes})?> Function(String mountPath)?
        statVolumeSpace,
    bool Function(String path)? directoryExists,
  })  : _readProcMounts = readProcMounts ?? _defaultReadProcMounts,
        _runLsblk = runLsblk ?? _defaultRunLsblk,
        _statVolumeSpace = statVolumeSpace ?? _defaultStatVolumeSpace,
        _directoryExists = directoryExists ?? _defaultDirectoryExists;

  /// Polling interval for [watchDrives].
  final Duration pollInterval;

  /// Optional shared V3 volume repository for online/offline reconciliation.
  final IndexVolumeRepository? indexVolumeRepository;

  final Future<String> Function() _readProcMounts;
  final Future<String?> Function() _runLsblk;
  final Future<({int totalBytes, int freeBytes})?> Function(String mountPath)
      _statVolumeSpace;
  final bool Function(String path) _directoryExists;

  StreamController<List<ExternalDrive>>? _watchController;
  Timer? _pollTimer;
  List<ExternalDrive>? _lastEmitted;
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

    final drives = <ExternalDrive>[];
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

      final label = _resolveLabel(mount.mountPath, info?.label);
      drives.add(
        ExternalDrive(
          devicePath: mount.devicePath,
          mountPath: mount.mountPath,
          label: label,
          fileSystemType: (info?.fileSystemType?.isNotEmpty ?? false)
              ? info!.fileSystemType!
              : mount.fileSystemType,
          totalBytes: totalBytes,
          freeBytes: freeBytes,
          isRemovable: info?.isRemovable ?? true,
          isReadOnly: mount.isReadOnly || (info?.isReadOnly ?? false),
          transport: info?.transport,
        ),
      );
    }

    drives.sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    await _reconcileIndexVolumes(drives);
    return drives;
  }

  Future<void> _reconcileIndexVolumes(List<ExternalDrive> mountedDrives) async {
    final repo = indexVolumeRepository;
    if (repo == null) {
      return;
    }
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final mountedKeys = <String>{};
    for (final drive in mountedDrives) {
      final key = 'path:${drive.mountPath}';
      mountedKeys.add(key);
      final existing = await repo.getByKey(key);
      if (existing != null && existing.id != null) {
        await repo.setOnlineState(
          existing.id!,
          isOnline: true,
          seenAt: nowMs,
          mountPath: drive.mountPath,
        );
      } else {
        await repo.upsertVolume(
          IndexVolume(
            volumeKey: key,
            label: drive.label,
            mountPath: drive.mountPath,
            filesystemType: drive.fileSystemType,
            isRemovable: drive.isRemovable,
            lastSeenAt: nowMs,
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
      }
    }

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
      }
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
    final normalized = _normalizePath(mountPath);
    if (normalized.isEmpty) {
      return const DriveAvailabilityCheck.unavailable(
        'No drive path was provided.',
      );
    }

    try {
      final mountsRaw = await _readProcMounts();
      final mounts = parseProcMounts(mountsRaw);
      final isMounted = mounts.any(
        (m) =>
            normalized == m.mountPath ||
            normalized.startsWith('${m.mountPath}/'),
      );
      if (!isMounted) {
        return const DriveAvailabilityCheck.unavailable(
          'This drive is no longer mounted.',
        );
      }
      if (!_directoryExists(normalized)) {
        return const DriveAvailabilityCheck.unavailable(
          'This drive folder is no longer accessible.',
        );
      }
      return const DriveAvailabilityCheck.available();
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
        _collectLsblkNode(node, result, parentTransport: null, parentRm: false);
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
        mountpoint != null && mountpoint.isNotEmpty ? _normalizePath(mountpoint) : null;
    final transport = (rawNode['tran'] as String?) ?? parentTransport;
    final isRemovable = _parseBool(rawNode['rm']) ||
        parentRm ||
        transport == 'usb' ||
        transport == 'mmc' ||
        transport == 'ieee1394';
    final isReadOnly = _parseBool(rawNode['ro']);
    final totalBytes = _parseInt(rawNode['size']);
    final freeBytes = _parseInt(rawNode['fsavail']);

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

    // Standard Linux removable media mount points.
    if (mount.mountPath.startsWith('/media/') ||
        mount.mountPath.startsWith('/mnt/') ||
        mount.mountPath.startsWith('/run/media/')) {
      return true;
    }

    // Also include removable / USB devices mounted elsewhere (non-system).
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
        'NAME,PATH,MOUNTPOINT,LABEL,FSTYPE,SIZE,FSAVAIL,RM,RO,TRAN',
      ]);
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
      final result = await Process.run('df', <String>['-B1', '--', mountPath]);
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

  static bool _defaultDirectoryExists(String path) {
    try {
      final dir = Directory(path);
      if (!dir.existsSync()) {
        return false;
      }
      // Touch a lightweight stat to catch stale FUSE/disconnected mounts.
      dir.statSync();
      return true;
    } catch (_) {
      return false;
    }
  }
}
