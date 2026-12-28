import '../database/app_database.dart';
import '../database/app_database_schema.dart';
import '../database/models/unified_index_models.dart';
import '../database/repositories/unified_index_repository.dart';
import '../scanner/enumeration_models.dart';
import '../scanner/posix_lstat.dart';
import 'operation_models.dart';

/// Updates affected unified index records (`index_entries` and
/// `index_directory_aggregates`) after successful file operations or batch undo
/// (`IDX-11`).
abstract interface class IndexOperationUpdater {
  /// Updates the unified index for a committed [step] of [kind].
  Future<void> applyStep({
    required PipelineOperationKind kind,
    required String sourcePath,
    String? destinationPath,
    int? sizeBytes,
  });

  /// Reverts the unified index for an undone [step] of [originalKind].
  Future<void> revertStep({
    required PipelineOperationKind originalKind,
    required String originalSourcePath,
    String? actualDestinationPath,
    int? sizeBytes,
  });
}

/// SQLite-backed implementation of [IndexOperationUpdater].
class SqliteIndexOperationUpdater implements IndexOperationUpdater {
  /// Creates a [SqliteIndexOperationUpdater].
  SqliteIndexOperationUpdater({
    required this.database,
    required this.indexRepository,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final AppDatabase database;
  final UnifiedIndexRepository indexRepository;
  final DateTime Function() _clock;

  @override
  Future<void> applyStep({
    required PipelineOperationKind kind,
    required String sourcePath,
    String? destinationPath,
    int? sizeBytes,
  }) async {
    switch (kind) {
      case PipelineOperationKind.move:
      case PipelineOperationKind.rename:
        if (destinationPath != null) {
          await _handleMoveOrRename(sourcePath, destinationPath);
        }
      case PipelineOperationKind.trash:
      case PipelineOperationKind.purge:
        await _handleRemoval(sourcePath);
      case PipelineOperationKind.restore:
        if (destinationPath != null) {
          await _handleRestoreOrInsert(destinationPath, sizeBytes: sizeBytes);
        }
      case PipelineOperationKind.packageMaintenance:
        // Package maintenance does not mutate indexed personal entries.
        break;
    }
  }

  @override
  Future<void> revertStep({
    required PipelineOperationKind originalKind,
    required String originalSourcePath,
    String? actualDestinationPath,
    int? sizeBytes,
  }) async {
    switch (originalKind) {
      case PipelineOperationKind.move:
      case PipelineOperationKind.rename:
        if (actualDestinationPath != null) {
          await _handleMoveOrRename(actualDestinationPath, originalSourcePath);
        }
      case PipelineOperationKind.trash:
        await _handleRestoreOrInsert(originalSourcePath, sizeBytes: sizeBytes);
      case PipelineOperationKind.restore:
      case PipelineOperationKind.purge:
      case PipelineOperationKind.packageMaintenance:
        break;
    }
  }

  Future<void> _handleMoveOrRename(
    String fromPath,
    String toPath,
  ) async {
    final existing = await indexRepository.getByPath(fromPath);
    final destParentPath = _parentDir(toPath);
    final destParent = destParentPath == null
        ? null
        : await indexRepository.getByPath(destParentPath);

    if (existing == null) {
      if (destParent != null) {
        await _handleRestoreOrInsert(toPath);
      }
      return;
    }

    final nowMs = _clock().toUtc().millisecondsSinceEpoch;
    final newName = _baseName(toPath);
    final newParentId = destParent?.id ?? existing.parentId;
    final isDir = existing.entryKind == IndexEntryKind.directory;

    final lstat = PosixLstat();
    PosixStatResult? stat;
    try {
      stat = lstat.lstat(toPath);
    } finally {
      lstat.dispose();
    }

    final db = database.raw;
    db.execute('BEGIN IMMEDIATE');
    try {
      // Subtract from old parent chain if parent changed.
      if (existing.parentId != null && existing.parentId != newParentId) {
        await _adjustAncestors(
          existing.parentId!,
          logicalDelta: -existing.logicalSizeBytes,
          allocatedDelta: -existing.allocatedSizeBytes,
          directFileDelta: isDir ? 0 : -1,
          directDirDelta: isDir ? -1 : 0,
          recursiveFileDelta: isDir ? 0 : -1,
          recursiveDirDelta: isDir ? -1 : 0,
          nowMs: nowMs,
        );
      }

      db.execute(
        '''
        UPDATE ${AppDatabaseSchema.indexEntriesTable}
        SET path = ?,
            name = ?,
            parent_id = ?,
            device_id = COALESCE(?, device_id),
            inode = COALESCE(?, inode),
            modified_at = COALESCE(?, modified_at),
            changed_at = COALESCE(?, changed_at),
            is_hidden = ?,
            freshness_state = 'fresh',
            indexed_at = ?
        WHERE id = ?
        ''',
        <Object?>[
          toPath,
          newName,
          newParentId,
          stat?.deviceId,
          stat?.inode,
          stat?.modifiedAtMs,
          stat?.changedAtMs,
          newName.startsWith('.') ? 1 : 0,
          nowMs,
          existing.id,
        ],
      );

      // Update descendant paths if a directory was moved/renamed.
      if (isDir) {
        final oldPrefix = fromPath.endsWith('/') ? fromPath : '$fromPath/';
        final newPrefix = toPath.endsWith('/') ? toPath : '$toPath/';
        final descendants = db.select(
          'SELECT id, path FROM ${AppDatabaseSchema.indexEntriesTable} '
          'WHERE path LIKE ?',
          <Object?>['$oldPrefix%'],
        );
        for (final row in descendants) {
          final descId = row['id']! as int;
          final descPath = row['path']! as String;
          if (descPath.startsWith(oldPrefix)) {
            final updatedPath =
                '$newPrefix${descPath.substring(oldPrefix.length)}';
            db.execute(
              'UPDATE ${AppDatabaseSchema.indexEntriesTable} '
              'SET path = ?, indexed_at = ? WHERE id = ?',
              <Object?>[updatedPath, nowMs, descId],
            );
          }
        }
      }

      // Add to new parent chain if parent changed and is indexed.
      if (destParent?.id != null && existing.parentId != destParent!.id) {
        await _adjustAncestors(
          destParent.id!,
          logicalDelta: existing.logicalSizeBytes,
          allocatedDelta: existing.allocatedSizeBytes,
          directFileDelta: isDir ? 0 : 1,
          directDirDelta: isDir ? 1 : 0,
          recursiveFileDelta: isDir ? 0 : 1,
          recursiveDirDelta: isDir ? 1 : 0,
          nowMs: nowMs,
        );
      }

      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  Future<void> _handleRemoval(String sourcePath) async {
    final existing = await indexRepository.getByPath(sourcePath);
    if (existing == null || existing.id == null) {
      return;
    }
    final nowMs = _clock().toUtc().millisecondsSinceEpoch;
    final isDir = existing.entryKind == IndexEntryKind.directory;

    var logicalToSubtract = existing.logicalSizeBytes;
    var allocatedToSubtract = existing.allocatedSizeBytes;
    var recFilesToSubtract = isDir ? 0 : 1;
    var recDirsToSubtract = isDir ? 1 : 0;

    if (isDir) {
      final agg = await indexRepository.getDirectoryAggregate(existing.id!);
      if (agg != null) {
        logicalToSubtract = agg.logicalSizeBytes;
        allocatedToSubtract = agg.allocatedSizeBytes;
        recFilesToSubtract = agg.recursiveFileCount;
        recDirsToSubtract = agg.recursiveDirCount + 1;
      }
    }

    final db = database.raw;
    db.execute('BEGIN IMMEDIATE');
    try {
      if (existing.parentId != null) {
        await _adjustAncestors(
          existing.parentId!,
          logicalDelta: -logicalToSubtract,
          allocatedDelta: -allocatedToSubtract,
          directFileDelta: isDir ? 0 : -1,
          directDirDelta: isDir ? -1 : 0,
          recursiveFileDelta: -recFilesToSubtract,
          recursiveDirDelta: -recDirsToSubtract,
          nowMs: nowMs,
        );
      }

      // CASCADE deletes child index_entries, aggregates, and analysis rows.
      db.execute(
        'DELETE FROM ${AppDatabaseSchema.indexEntriesTable} WHERE id = ?',
        <Object?>[existing.id],
      );
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  Future<void> _handleRestoreOrInsert(
    String destinationPath, {
    int? sizeBytes,
  }) async {
    final parentPath = _parentDir(destinationPath);
    if (parentPath == null) {
      return;
    }
    final parentEntry = await indexRepository.getByPath(parentPath);
    if (parentEntry == null || parentEntry.id == null) {
      return;
    }

    final lstat = PosixLstat();
    PosixStatResult? stat;
    try {
      stat = lstat.lstat(destinationPath);
    } finally {
      lstat.dispose();
    }
    if (stat == null) {
      return;
    }

    final nowMs = _clock().toUtc().millisecondsSinceEpoch;
    final name = _baseName(destinationPath);
    final entryKind = switch (stat.kind) {
      EnumeratedEntryKind.directory => IndexEntryKind.directory,
      EnumeratedEntryKind.symlink => IndexEntryKind.symlink,
      EnumeratedEntryKind.other => IndexEntryKind.other,
      EnumeratedEntryKind.file => IndexEntryKind.file,
    };
    final isDir = entryKind == IndexEntryKind.directory;
    final logicalBytes = isDir ? 0 : (sizeBytes ?? stat.logicalSizeBytes);
    final allocatedBytes = isDir ? 0 : stat.allocatedSizeBytes;

    final inserted = await indexRepository.upsertEntry(
      IndexEntry(
        volumeId: parentEntry.volumeId,
        parentId: parentEntry.id,
        path: destinationPath,
        name: name,
        entryKind: entryKind,
        category: isDir ? 'folder' : _inferCategory(name),
        deviceId: stat.deviceId,
        inode: stat.inode,
        linkCount: stat.linkCount,
        isHardLinked: stat.linkCount > 1,
        logicalSizeBytes: logicalBytes,
        allocatedSizeBytes: allocatedBytes,
        modifiedAt: stat.modifiedAtMs,
        changedAt: stat.changedAtMs,
        permissions: stat.permissions,
        isHidden: name.startsWith('.'),
        scanGeneration: parentEntry.scanGeneration,
        indexedAt: nowMs,
      ),
    );

    if (inserted.id != null) {
      await _adjustAncestors(
        parentEntry.id!,
        logicalDelta: logicalBytes,
        allocatedDelta: allocatedBytes,
        directFileDelta: isDir ? 0 : 1,
        directDirDelta: isDir ? 1 : 0,
        recursiveFileDelta: isDir ? 0 : 1,
        recursiveDirDelta: isDir ? 1 : 0,
        nowMs: nowMs,
      );
    }
  }

  Future<void> _adjustAncestors(
    int startParentId, {
    required int logicalDelta,
    required int allocatedDelta,
    required int directFileDelta,
    required int directDirDelta,
    required int recursiveFileDelta,
    required int recursiveDirDelta,
    required int nowMs,
  }) async {
    final db = database.raw;
    int? currentId = startParentId;
    var isDirectParent = true;
    final visited = <int>{};

    while (currentId != null && visited.add(currentId)) {
      db.execute(
        '''
        UPDATE ${AppDatabaseSchema.indexDirectoryAggregatesTable}
        SET direct_file_count = MAX(0, direct_file_count + ?),
            direct_dir_count = MAX(0, direct_dir_count + ?),
            recursive_file_count = MAX(0, recursive_file_count + ?),
            recursive_dir_count = MAX(0, recursive_dir_count + ?),
            logical_size_bytes = MAX(0, logical_size_bytes + ?),
            allocated_size_bytes = MAX(0, allocated_size_bytes + ?),
            computed_at = ?
        WHERE directory_id = ?
        ''',
        <Object?>[
          isDirectParent ? directFileDelta : 0,
          isDirectParent ? directDirDelta : 0,
          recursiveFileDelta,
          recursiveDirDelta,
          logicalDelta,
          allocatedDelta,
          nowMs,
          currentId,
        ],
      );

      final parentRows = db.select(
        'SELECT parent_id FROM ${AppDatabaseSchema.indexEntriesTable} WHERE id = ?',
        <Object?>[currentId],
      );
      if (parentRows.isEmpty) {
        break;
      }
      currentId = parentRows.first['parent_id'] as int?;
      isDirectParent = false;
    }
  }

  String? _parentDir(String path) {
    final normalized = path.endsWith('/') && path.length > 1
        ? path.substring(0, path.length - 1)
        : path;
    final idx = normalized.lastIndexOf('/');
    if (idx <= 0) {
      return idx == 0 ? '/' : null;
    }
    return normalized.substring(0, idx);
  }

  String _baseName(String path) {
    final normalized = path.endsWith('/') && path.length > 1
        ? path.substring(0, path.length - 1)
        : path;
    final idx = normalized.lastIndexOf('/');
    return idx < 0 ? normalized : normalized.substring(idx + 1);
  }

  String _inferCategory(String name) {
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) {
      return 'other';
    }
    final ext = name.substring(dot + 1).toLowerCase();
    return switch (ext) {
      'png' || 'jpg' || 'jpeg' || 'webp' || 'gif' || 'bmp' => 'photos',
      'mp4' || 'mkv' || 'avi' || 'mov' || 'webm' => 'videos',
      'mp3' || 'wav' || 'flac' || 'ogg' || 'm4a' => 'audio',
      'pdf' || 'doc' || 'docx' || 'txt' || 'md' || 'csv' => 'documents',
      _ => 'other',
    };
  }
}
