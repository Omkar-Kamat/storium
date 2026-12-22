import 'dart:io';

import '../domain/storage_scan_models.dart';

/// Contract for querying total, used, and free space for a filesystem path.
abstract interface class DiskSpaceProvider {
  /// Returns [DiskVolumeStats] for the volume containing [path].
  Future<DiskVolumeStats> getVolumeStats(String path);
}

/// Linux implementation of [DiskSpaceProvider] backed by `df -B1 -P`.
class LinuxDiskSpaceProvider implements DiskSpaceProvider {
  /// Creates a [LinuxDiskSpaceProvider].
  const LinuxDiskSpaceProvider();

  @override
  Future<DiskVolumeStats> getVolumeStats(String path) async {
    try {
      final result = await Process.run(
        'df',
        <String>['-B1', '-P', '--', path],
      );
      if (result.exitCode != 0) {
        return DiskVolumeStats(
          totalBytes: 0,
          usedBytes: 0,
          freeBytes: 0,
          mountPath: path,
        );
      }

      final lines = (result.stdout as String)
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty)
          .toList(growable: false);
      if (lines.length < 2) {
        return DiskVolumeStats(
          totalBytes: 0,
          usedBytes: 0,
          freeBytes: 0,
          mountPath: path,
        );
      }

      final parts = lines[1].split(RegExp(r'\s+'));
      if (parts.length < 6) {
        return DiskVolumeStats(
          totalBytes: 0,
          usedBytes: 0,
          freeBytes: 0,
          mountPath: path,
        );
      }

      final totalBytes = int.tryParse(parts[1]) ?? 0;
      final usedBytes = int.tryParse(parts[2]) ?? 0;
      final freeBytes = int.tryParse(parts[3]) ?? 0;
      final mountPath = parts.sublist(5).join(' ');

      return DiskVolumeStats(
        totalBytes: totalBytes,
        usedBytes: usedBytes,
        freeBytes: freeBytes,
        mountPath: mountPath.isEmpty ? path : mountPath,
      );
    } on ProcessException {
      return DiskVolumeStats(
        totalBytes: 0,
        usedBytes: 0,
        freeBytes: 0,
        mountPath: path,
      );
    }
  }
}
