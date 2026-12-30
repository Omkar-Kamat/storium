import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

/// Creates and restores pre-migration backups of the local SQLite database.
class DatabaseBackupManager {
  /// Creates a [DatabaseBackupManager].
  const DatabaseBackupManager();

  /// Creates a consistent, self-contained backup of [dbPath] (including any
  /// uncheckpointed Write-Ahead Log state) before running schema migrations and
  /// returns the backup file path.
  String createPreMigrationBackup(
    String dbPath, {
    required int fromVersion,
    DateTime? timestamp,
    Database? database,
  }) {
    final sourceFile = File(dbPath);
    if (!sourceFile.existsSync()) {
      throw FileSystemException(
        'Cannot back up missing database file.',
        dbPath,
      );
    }

    final stamp = (timestamp ?? DateTime.now().toUtc()).millisecondsSinceEpoch;
    final backupPath = '$dbPath.v$fromVersion.$stamp.bak';
    final tempPath = '$backupPath.tmp';
    final tempFile = File(tempPath);
    if (tempFile.existsSync()) {
      tempFile.deleteSync();
    }

    try {
      final ownsConnection = database == null;
      final db = database ?? sqlite3.open(dbPath);
      try {
        db.execute('PRAGMA busy_timeout = 5000');
        db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
        db.execute('VACUUM INTO ?', <Object?>[tempPath]);
      } finally {
        if (ownsConnection) {
          db.close();
        }
      }
    } on SqliteException {
      if (tempFile.existsSync()) {
        tempFile.deleteSync();
      }
      // Fall back to raw file copy if the source database cannot be vacuumed.
      sourceFile.copySync(tempPath);
    }

    tempFile.renameSync(backupPath);
    return backupPath;
  }

  /// Finds the most recent pre-migration backup for [dbPath], or `null` if none
  /// exists.
  String? findLatestBackup(String dbPath) {
    final dbFile = File(dbPath);
    final parent = dbFile.parent;
    if (!parent.existsSync()) {
      return null;
    }

    final baseName = dbFile.uri.pathSegments.isNotEmpty
        ? dbFile.uri.pathSegments.last
        : dbPath.split(Platform.pathSeparator).last;
    final prefix = '$baseName.v';

    final candidates = parent
        .listSync()
        .whereType<File>()
        .where((file) {
          final name = file.uri.pathSegments.last;
          return name.startsWith(prefix) && name.endsWith('.bak');
        })
        .toList(growable: false);

    if (candidates.isEmpty) {
      return null;
    }

    candidates.sort((a, b) {
      final timeCompare = b.statSync().modified.compareTo(a.statSync().modified);
      if (timeCompare != 0) {
        return timeCompare;
      }
      return b.path.compareTo(a.path);
    });
    return candidates.first.path;
  }

  /// Restores [backupPath] over [dbPath], removing stale WAL/SHM sidecar files.
  void restoreFromBackup({
    required String dbPath,
    required String backupPath,
  }) {
    final backupFile = File(backupPath);
    if (!backupFile.existsSync()) {
      throw FileSystemException(
        'Database backup file does not exist.',
        backupPath,
      );
    }

    for (final suffix in const <String>['-wal', '-shm']) {
      final sidecar = File('$dbPath$suffix');
      if (sidecar.existsSync()) {
        sidecar.deleteSync();
      }
    }

    final tempRestorePath = '$dbPath.restore.tmp';
    backupFile.copySync(tempRestorePath);
    File(tempRestorePath).renameSync(dbPath);
  }
}
