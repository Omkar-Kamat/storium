import 'dart:io';
import 'dart:math' as math;

import 'enumeration_models.dart';

/// Parsed entry from Linux `/proc/self/mountinfo`.
class LinuxMountInfo {
  /// Creates a [LinuxMountInfo].
  const LinuxMountInfo({
    required this.mountId,
    required this.parentId,
    required this.major,
    required this.minor,
    required this.mountPoint,
    required this.fsType,
    required this.mountSource,
  });

  /// Kernel mount ID.
  final int mountId;

  /// Parent mount ID.
  final int parentId;

  /// Block device major number (`0` for virtual/nodev mounts).
  final int major;

  /// Block device minor number.
  final int minor;

  /// Normalized mount point path.
  final String mountPoint;

  /// Filesystem type (e.g. `ext4`, `btrfs`, `proc`, `sysfs`).
  final String fsType;

  /// Mount source device or identifier.
  final String mountSource;

  /// Whether this mount uses a virtual or pseudo kernel filesystem.
  bool get isVirtualFilesystem =>
      LinuxStorageInspector.virtualFilesystemTypes.contains(fsType);
}

/// Pure-Dart Linux `/proc/self/mountinfo` and `/sys/dev/block` inspector
/// for virtual filesystem filtering (SCN-19) and adaptive concurrency (SCN-04).
class LinuxStorageInspector {
  /// Creates a [LinuxStorageInspector].
  const LinuxStorageInspector({
    this.mountInfoPath = '/proc/self/mountinfo',
    this.sysDevBlockRoot = '/sys/dev/block',
  });

  /// Path to procfs mountinfo.
  final String mountInfoPath;

  /// Root path to sysfs block device nodes.
  final String sysDevBlockRoot;

  /// Kernel and pseudo filesystems that should never be enumerated.
  static const Set<String> virtualFilesystemTypes = <String>{
    'proc',
    'sysfs',
    'devtmpfs',
    'devpts',
    'cgroup',
    'cgroup2',
    'pstore',
    'securityfs',
    'debugfs',
    'tracefs',
    'configfs',
    'fusectl',
    'hugetlbfs',
    'mqueue',
    'binfmt_misc',
    'autofs',
    'efivarfs',
    'bpf',
    'nsfs',
    'rpc_pipefs',
    'nfsd',
    'fuse.gvfsd-fuse',
    'fuse.portal',
  };

  /// Reads and parses `/proc/self/mountinfo`. Returns an empty list on
  /// non-Linux platforms or unreadable procfs.
  List<LinuxMountInfo> readMounts() {
    if (!Platform.isLinux) {
      return const <LinuxMountInfo>[];
    }
    final file = File(mountInfoPath);
    if (!file.existsSync()) {
      return const <LinuxMountInfo>[];
    }
    try {
      return parseMountInfo(file.readAsStringSync());
    } on FileSystemException {
      return const <LinuxMountInfo>[];
    }
  }

  /// Parses raw `/proc/self/mountinfo` text.
  static List<LinuxMountInfo> parseMountInfo(String content) {
    final mounts = <LinuxMountInfo>[];
    for (final rawLine in content.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        continue;
      }
      final sepIdx = line.indexOf(' - ');
      if (sepIdx <= 0) {
        continue;
      }
      final left = line.substring(0, sepIdx).split(' ');
      final right = line.substring(sepIdx + 3).split(' ');
      if (left.length < 6 || right.length < 2) {
        continue;
      }
      final mountId = int.tryParse(left[0]);
      final parentId = int.tryParse(left[1]);
      final devParts = left[2].split(':');
      if (mountId == null || parentId == null || devParts.length != 2) {
        continue;
      }
      final major = int.tryParse(devParts[0]);
      final minor = int.tryParse(devParts[1]);
      if (major == null || minor == null) {
        continue;
      }
      final mountPoint = _normalizeMountPath(_unescapeMountField(left[4]));
      final fsType = right[0];
      final mountSource = _unescapeMountField(right[1]);
      mounts.add(
        LinuxMountInfo(
          mountId: mountId,
          parentId: parentId,
          major: major,
          minor: minor,
          mountPoint: mountPoint,
          fsType: fsType,
          mountSource: mountSource,
        ),
      );
    }
    return mounts;
  }

  /// Returns all virtual filesystem mount points from [mounts].
  static Set<String> virtualMountPoints(Iterable<LinuxMountInfo> mounts) {
    final result = <String>{};
    for (final m in mounts) {
      if (m.isVirtualFilesystem) {
        result.add(m.mountPoint);
      }
    }
    return result;
  }

  /// Finds the deepest mount point containing [path] from [mounts].
  static LinuxMountInfo? findMountForPath(
    String path,
    List<LinuxMountInfo> mounts,
  ) {
    final normalized = _normalizeMountPath(path);
    LinuxMountInfo? best;
    var bestLen = -1;
    for (final mount in mounts) {
      final mp = mount.mountPoint;
      final matches = mp == '/'
          ? normalized.startsWith('/')
          : normalized == mp || normalized.startsWith('$mp/');
      if (matches && mp.length > bestLen) {
        best = mount;
        bestLen = mp.length;
      }
    }
    return best;
  }

  /// Detects the [StorageMediaClass] for [targetPath] using mountinfo and sysfs.
  StorageMediaClass detectMediaClass(
    String targetPath, {
    List<LinuxMountInfo>? mounts,
  }) {
    if (!Platform.isLinux) {
      return StorageMediaClass.unknown;
    }
    final resolvedMounts = mounts ?? readMounts();
    final mount = findMountForPath(targetPath, resolvedMounts);
    if (mount == null) {
      return StorageMediaClass.unknown;
    }
    if (mount.isVirtualFilesystem) {
      return StorageMediaClass.virtual;
    }
    if (mount.major == 0) {
      if (mount.fsType.startsWith('fuse') ||
          mount.fsType == 'nfs' ||
          mount.fsType == 'nfs4' ||
          mount.fsType == 'cifs' ||
          mount.fsType == 'smb3') {
        return StorageMediaClass.externalDrive;
      }
      return StorageMediaClass.unknown;
    }
    return detectMediaClassForDevice(mount.major, mount.minor);
  }

  /// Detects [StorageMediaClass] from `/sys/dev/block/<major>:<minor>`.
  StorageMediaClass detectMediaClassForDevice(int major, int minor) {
    final devDir = Directory('$sysDevBlockRoot/$major:$minor');
    if (!devDir.existsSync()) {
      return StorageMediaClass.unknown;
    }

    String sysfsPath;
    try {
      sysfsPath = Link(devDir.path).resolveSymbolicLinksSync();
    } on FileSystemException {
      sysfsPath = devDir.path;
    }

    final baseDir = Directory(sysfsPath);
    final parentDir = baseDir.parent;

    final rotational = _readTrimmed('${baseDir.path}/queue/rotational') ??
        _readTrimmed('${parentDir.path}/queue/rotational');
    final removable = _readTrimmed('${baseDir.path}/removable') ??
        _readTrimmed('${parentDir.path}/removable');

    if (rotational == '1') {
      return StorageMediaClass.hdd;
    }

    final lowerSysfs = sysfsPath.toLowerCase();
    if (removable == '1' || lowerSysfs.contains('/usb')) {
      return StorageMediaClass.externalDrive;
    }

    if (lowerSysfs.contains('/nvme')) {
      return StorageMediaClass.nvme;
    }

    if (rotational == '0') {
      return StorageMediaClass.ssd;
    }

    return StorageMediaClass.unknown;
  }

  static String? _readTrimmed(String path) {
    try {
      final file = File(path);
      if (!file.existsSync()) {
        return null;
      }
      return file.readAsStringSync().trim();
    } on FileSystemException {
      return null;
    }
  }

  static String _unescapeMountField(String raw) {
    if (!raw.contains(r'\')) {
      return raw;
    }
    return raw
        .replaceAll(r'\040', ' ')
        .replaceAll(r'\011', '\t')
        .replaceAll(r'\012', '\n')
        .replaceAll(r'\134', r'\');
  }

  static String _normalizeMountPath(String path) {
    if (path.isEmpty || path == '/') {
      return '/';
    }
    var normalized = path;
    while (normalized.length > 1 && normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  }
}

/// Computes bounded worker concurrency for a [StorageMediaClass] (SCN-03, SCN-04).
abstract final class AdaptiveConcurrencyPolicy {
  /// Returns the recommended worker isolate count.
  static int recommendConcurrency(
    StorageMediaClass mediaClass, {
    ScanPerformanceProfile profile = ScanPerformanceProfile.balanced,
    int? cpuCount,
    int? override,
  }) {
    if (override != null) {
      return override.clamp(1, 16);
    }
    final cpus = math.max(1, cpuCount ?? Platform.numberOfProcessors);

    switch (mediaClass) {
      case StorageMediaClass.hdd:
        // Rotational media: strictly sequential to avoid seek thrashing.
        return 1;
      case StorageMediaClass.externalDrive:
        switch (profile) {
          case ScanPerformanceProfile.lowPower:
            return 1;
          case ScanPerformanceProfile.balanced:
            return math.min(2, cpus);
          case ScanPerformanceProfile.maxSpeed:
            return math.min(3, cpus);
        }
      case StorageMediaClass.ssd:
        switch (profile) {
          case ScanPerformanceProfile.lowPower:
            return math.min(2, cpus);
          case ScanPerformanceProfile.balanced:
            return math.min(4, math.max(2, cpus ~/ 2));
          case ScanPerformanceProfile.maxSpeed:
            return math.min(6, math.max(2, cpus));
        }
      case StorageMediaClass.nvme:
        switch (profile) {
          case ScanPerformanceProfile.lowPower:
            return math.min(2, cpus);
          case ScanPerformanceProfile.balanced:
            return math.min(6, math.max(2, cpus));
          case ScanPerformanceProfile.maxSpeed:
            return math.min(8, math.max(2, cpus));
        }
      case StorageMediaClass.virtual:
      case StorageMediaClass.unknown:
        switch (profile) {
          case ScanPerformanceProfile.lowPower:
            return 1;
          case ScanPerformanceProfile.balanced:
            return math.min(2, cpus);
          case ScanPerformanceProfile.maxSpeed:
            return math.min(4, cpus);
        }
    }
  }
}
