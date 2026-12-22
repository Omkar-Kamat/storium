import 'dart:convert';

/// Lightweight mid-scan checkpoint persisted so interrupted scans can resume.
class ScanCheckpoint {
  /// Creates a [ScanCheckpoint].
  const ScanCheckpoint({
    required this.rootPath,
    required this.pendingDirs,
    required this.scannedFiles,
    required this.scannedBytes,
    required this.changedFilesCount,
    required this.isFullRescan,
    required this.startedAtUtc,
  });

  /// Root directory being scanned.
  final String rootPath;

  /// Unvisited directory paths remaining in the scan queue.
  final List<String> pendingDirs;

  /// Files visited prior to this checkpoint.
  final int scannedFiles;

  /// Bytes accumulated prior to this checkpoint.
  final int scannedBytes;

  /// Number of changed/new files processed prior to this checkpoint.
  final int changedFilesCount;

  /// Whether the interrupted scan was a full rescan.
  final bool isFullRescan;

  /// UTC timestamp when the scan started.
  final DateTime startedAtUtc;

  /// Serializes this checkpoint to a JSON string.
  String toJsonString() {
    return jsonEncode(<String, Object?>{
      'rootPath': rootPath,
      'pendingDirs': pendingDirs,
      'scannedFiles': scannedFiles,
      'scannedBytes': scannedBytes,
      'changedFilesCount': changedFilesCount,
      'isFullRescan': isFullRescan,
      'startedAtUtc': startedAtUtc.toUtc().millisecondsSinceEpoch,
    });
  }

  /// Parses a [ScanCheckpoint] from a JSON string, or returns `null` if invalid.
  static ScanCheckpoint? tryParse(String? raw) {
    if (raw == null || raw.isEmpty) {
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return null;
      }
      final rootPath = decoded['rootPath'] as String?;
      final pendingRaw = decoded['pendingDirs'] as List<dynamic>?;
      final scannedFiles = decoded['scannedFiles'] as int?;
      final scannedBytes = decoded['scannedBytes'] as int?;
      final changedFilesCount = decoded['changedFilesCount'] as int? ?? 0;
      final isFullRescan = decoded['isFullRescan'] as bool? ?? false;
      final startedAtMs = decoded['startedAtUtc'] as int?;
      if (rootPath == null ||
          pendingRaw == null ||
          scannedFiles == null ||
          scannedBytes == null ||
          startedAtMs == null) {
        return null;
      }
      return ScanCheckpoint(
        rootPath: rootPath,
        pendingDirs: pendingRaw.whereType<String>().toList(growable: false),
        scannedFiles: scannedFiles,
        scannedBytes: scannedBytes,
        changedFilesCount: changedFilesCount,
        isFullRescan: isFullRescan,
        startedAtUtc: DateTime.fromMillisecondsSinceEpoch(
          startedAtMs,
          isUtc: true,
        ),
      );
    } catch (_) {
      return null;
    }
  }
}
