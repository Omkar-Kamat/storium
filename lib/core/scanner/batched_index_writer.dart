import 'dart:collection';
import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import '../database/app_database.dart';
import '../database/app_database_schema.dart';
import '../database/models/unified_index_models.dart';
import 'enumeration_models.dart';

/// Callback invoked when the bounded writer queue crosses its high/low water
/// marks so upstream enumeration can apply cooperative backpressure.
typedef WriterBackpressureCallback = void Function();

/// Configuration for [BatchedIndexWriter] (SCN-12..16).
class BatchedIndexWriterConfig {
  /// Creates a [BatchedIndexWriterConfig].
  const BatchedIndexWriterConfig({
    this.batchSize = 2500,
    this.maxQueuedEntries = 16384,
    this.lowWaterEntries = 4096,
    this.directoryCacheCapacity = 32768,
    this.checkpointIntervalEntries = 10000,
  });

  /// Target number of entries committed per SQLite transaction.
  final int batchSize;

  /// Maximum queued entries before triggering [onHighWater] backpressure.
  final int maxQueuedEntries;

  /// Queue depth at or below which [onLowWater] releases backpressure.
  final int lowWaterEntries;

  /// Maximum cached `path -> id` and `id -> parentId` entries (SCN-16).
  final int directoryCacheCapacity;

  /// Minimum entries written between automatic durable checkpoint updates.
  final int checkpointIntervalEntries;
}

/// Durable checkpoint payload serialized into `index_scansessions.checkpoint_cursor`.
class ScanCheckpointCursor {
  /// Creates a [ScanCheckpointCursor].
  const ScanCheckpointCursor({
    required this.pendingDirs,
    required this.rootPath,
    this.lastCommittedPath,
  });

  /// Decodes a JSON cursor string, or returns `null` if invalid/empty.
  static ScanCheckpointCursor? tryDecode(String? raw) {
    if (raw == null || raw.isEmpty) {
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return null;
      }
      final root = decoded['rootPath'];
      final dirs = decoded['pendingDirs'];
      if (root is! String || dirs is! List) {
        return null;
      }
      return ScanCheckpointCursor(
        rootPath: root,
        pendingDirs: dirs.whereType<String>().toList(growable: false),
        lastCommittedPath: decoded['lastCommittedPath'] as String?,
      );
    } catch (_) {
      return null;
    }
  }

  /// Unvisited/in-flight directories remaining to be enumerated.
  final List<String> pendingDirs;

  /// Normalized root path of the scan session.
  final String rootPath;

  /// Last directory or file path committed before this checkpoint.
  final String? lastCommittedPath;

  /// Serializes this cursor to JSON.
  String encode() {
    return jsonEncode(<String, dynamic>{
      'rootPath': rootPath,
      'pendingDirs': pendingDirs,
      if (lastCommittedPath != null) 'lastCommittedPath': lastCommittedPath,
    });
  }
}

/// Bounded-memory, prepared-statement batched SQLite writer for unified index
/// entries, incremental directory-size aggregates, and durable scan checkpoints
/// (SCN-12 to SCN-16, IDX-09).
class BatchedIndexWriter {
  /// Creates a [BatchedIndexWriter] for [session] on [database].
  BatchedIndexWriter({
    required AppDatabase database,
    required this.session,
    this.config = const BatchedIndexWriterConfig(),
    this.onHighWater,
    this.onLowWater,
  }) : _db = database.raw,
       _dirIdCache = _BoundedLruMap<String, int>(config.directoryCacheCapacity),
       _parentIdCache = _BoundedLruMap<int, int?>(
         config.directoryCacheCapacity,
       ) {
    _prepareStatements();
  }

  final Database _db;

  /// Target scan session for this writer.
  final IndexScanSession session;

  /// Writer tuning configuration.
  final BatchedIndexWriterConfig config;

  /// Invoked when queued entries reach [BatchedIndexWriterConfig.maxQueuedEntries].
  final WriterBackpressureCallback? onHighWater;

  /// Invoked when queued entries drain to [BatchedIndexWriterConfig.lowWaterEntries].
  final WriterBackpressureCallback? onLowWater;

  final Queue<EnumeratedEntry> _queue = Queue<EnumeratedEntry>();
  final _BoundedLruMap<String, int> _dirIdCache;
  final _BoundedLruMap<int, int?> _parentIdCache;

  bool _isHighWater = false;
  bool _isClosed = false;
  int _entriesSinceCheckpoint = 0;
  int _totalWrittenEntries = 0;
  int _totalTransactions = 0;

  late final PreparedStatement _selectEntryStmt;
  late final PreparedStatement _insertStubDirStmt;
  late final PreparedStatement _upsertEntryStmt;
  late final PreparedStatement _selectParentIdStmt;
  late final PreparedStatement _selectAggregateStmt;
  late final PreparedStatement _upsertAggregateStmt;
  late final PreparedStatement _selectInodeExistsStmt;
  late final PreparedStatement _updateCheckpointStmt;
  late final PreparedStatement _deleteEntryByIdStmt;

  /// Number of entries currently buffered in the bounded queue.
  int get queuedCount => _queue.length;

  /// Total entries written across all committed transactions.
  int get totalWrittenEntries => _totalWrittenEntries;

  /// Total batched transactions committed.
  int get totalTransactions => _totalTransactions;

  void _prepareStatements() {
    _selectEntryStmt = _db.prepare(
      'SELECT id, parent_id, entry_kind, category, logical_size_bytes, '
      'allocated_size_bytes, scan_generation '
      'FROM ${AppDatabaseSchema.indexEntriesTable} '
      'WHERE path = ?',
    );
    _insertStubDirStmt = _db.prepare(
      'INSERT OR IGNORE INTO ${AppDatabaseSchema.indexEntriesTable} '
      '(volume_id, parent_id, path, name, entry_kind, category, '
      'logical_size_bytes, allocated_size_bytes, modified_at, '
      'scan_generation, last_seen_session_id, freshness_state, indexed_at) '
      "VALUES (?, ?, ?, ?, 'directory', 'folder', 0, 0, ?, ?, ?, 'fresh', ?)",
    );
    _upsertEntryStmt = _db.prepare(
      'INSERT INTO ${AppDatabaseSchema.indexEntriesTable} '
      '(volume_id, parent_id, path, name, entry_kind, category, device_id, '
      'inode, link_count, is_hard_linked, logical_size_bytes, '
      'allocated_size_bytes, modified_at, accessed_at, changed_at, '
      'created_at_fs, permissions, is_hidden, scan_generation, '
      'last_seen_session_id, freshness_state, indexed_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(path) DO UPDATE SET '
      'volume_id = excluded.volume_id, '
      'parent_id = excluded.parent_id, '
      'name = excluded.name, '
      'entry_kind = excluded.entry_kind, '
      'category = excluded.category, '
      'device_id = excluded.device_id, '
      'inode = excluded.inode, '
      'link_count = excluded.link_count, '
      'is_hard_linked = excluded.is_hard_linked, '
      'logical_size_bytes = excluded.logical_size_bytes, '
      'allocated_size_bytes = excluded.allocated_size_bytes, '
      'modified_at = excluded.modified_at, '
      'permissions = excluded.permissions, '
      'is_hidden = excluded.is_hidden, '
      'scan_generation = excluded.scan_generation, '
      'last_seen_session_id = excluded.last_seen_session_id, '
      'freshness_state = excluded.freshness_state, '
      'indexed_at = excluded.indexed_at',
    );
    _selectParentIdStmt = _db.prepare(
      'SELECT parent_id FROM ${AppDatabaseSchema.indexEntriesTable} WHERE id = ?',
    );
    _selectAggregateStmt = _db.prepare(
      'SELECT direct_file_count, direct_dir_count, recursive_file_count, '
      'recursive_dir_count, logical_size_bytes, allocated_size_bytes, '
      'unique_inode_count, category_breakdown_json '
      'FROM ${AppDatabaseSchema.indexDirectoryAggregatesTable} '
      'WHERE directory_id = ?',
    );
    _upsertAggregateStmt = _db.prepare(
      'INSERT INTO ${AppDatabaseSchema.indexDirectoryAggregatesTable} '
      '(directory_id, volume_id, direct_file_count, direct_dir_count, '
      'recursive_file_count, recursive_dir_count, logical_size_bytes, '
      'allocated_size_bytes, unique_inode_count, category_breakdown_json, '
      'scan_generation, computed_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(directory_id) DO UPDATE SET '
      'volume_id = excluded.volume_id, '
      'direct_file_count = excluded.direct_file_count, '
      'direct_dir_count = excluded.direct_dir_count, '
      'recursive_file_count = excluded.recursive_file_count, '
      'recursive_dir_count = excluded.recursive_dir_count, '
      'logical_size_bytes = excluded.logical_size_bytes, '
      'allocated_size_bytes = excluded.allocated_size_bytes, '
      'unique_inode_count = excluded.unique_inode_count, '
      'category_breakdown_json = excluded.category_breakdown_json, '
      'scan_generation = excluded.scan_generation, '
      'computed_at = excluded.computed_at',
    );
    _selectInodeExistsStmt = _db.prepare(
      'SELECT 1 FROM ${AppDatabaseSchema.indexEntriesTable} '
      'WHERE volume_id = ? AND device_id = ? AND inode = ? LIMIT 1',
    );
    _updateCheckpointStmt = _db.prepare(
      'UPDATE ${AppDatabaseSchema.indexScanSessionsTable} '
      'SET last_checkpoint_at = ?, '
      'checkpoint_cursor = COALESCE(?, checkpoint_cursor), '
      'files_discovered = COALESCE(?, files_discovered), '
      'dirs_discovered = COALESCE(?, dirs_discovered), '
      'logical_bytes = COALESCE(?, logical_bytes), '
      'allocated_bytes = COALESCE(?, allocated_bytes), '
      'error_count = COALESCE(?, error_count), '
      'skipped_count = COALESCE(?, skipped_count) '
      'WHERE id = ?',
    );
    _deleteEntryByIdStmt = _db.prepare(
      'DELETE FROM ${AppDatabaseSchema.indexEntriesTable} WHERE id = ?',
    );
  }

  /// Enqueues [entries] into the bounded buffer and drains full batches.
  ///
  /// When [checkpoint] or [progress] is supplied and the checkpoint interval
  /// is reached, persists the durable checkpoint atomically inside the batch
  /// transaction.
  void enqueue(
    List<EnumeratedEntry> entries, {
    ScanCheckpointCursor? checkpoint,
    EnumerationProgress? progress,
  }) {
    _ensureOpen();
    for (final entry in entries) {
      _queue.addLast(entry);
    }

    if (!_isHighWater && _queue.length >= config.maxQueuedEntries) {
      _isHighWater = true;
      onHighWater?.call();
    }

    while (_queue.length >= config.batchSize) {
      final shouldCheckpoint =
          checkpoint != null &&
          _entriesSinceCheckpoint + config.batchSize >=
              config.checkpointIntervalEntries;
      _flushOneBatch(
        maxCount: config.batchSize,
        checkpoint: shouldCheckpoint ? checkpoint : null,
        progress: shouldCheckpoint ? progress : null,
      );
      if (shouldCheckpoint) {
        _entriesSinceCheckpoint = 0;
      }
    }

    if (_isHighWater && _queue.length <= config.lowWaterEntries) {
      _isHighWater = false;
      onLowWater?.call();
    }
  }

  /// Flushes all remaining buffered entries in batched transactions and
  /// optionally persists a final [checkpoint] and [progress] atomically.
  void flush({
    ScanCheckpointCursor? checkpoint,
    EnumerationProgress? progress,
  }) {
    _ensureOpen();
    if (_queue.isEmpty) {
      if (checkpoint != null || progress != null) {
        _db.execute('BEGIN IMMEDIATE');
        try {
          _writeCheckpoint(
            checkpoint: checkpoint,
            progress: progress,
            nowMs: DateTime.now().millisecondsSinceEpoch,
          );
          _db.execute('COMMIT');
        } catch (_) {
          _safeRollback();
          rethrow;
        }
      }
      return;
    }

    while (_queue.isNotEmpty) {
      final isLastBatch = _queue.length <= config.batchSize;
      _flushOneBatch(
        maxCount: config.batchSize,
        checkpoint: isLastBatch ? checkpoint : null,
        progress: isLastBatch ? progress : null,
      );
    }
    _entriesSinceCheckpoint = 0;

    if (_isHighWater) {
      _isHighWater = false;
      onLowWater?.call();
    }
  }

  /// Prunes entries on this volume under [rootPathPrefix] with
  /// `scan_generation < completedGeneration`, subtracting their deltas from
  /// `index_directory_aggregates` in the same transaction (SCN-12, IDX-09).
  ///
  /// Refuses to prune if the volume is offline.
  int pruneStaleEntriesWithAggregates({
    required int completedGeneration,
    String? rootPathPrefix,
  }) {
    _ensureOpen();
    final onlineRows = _db.select(
      'SELECT is_online FROM ${AppDatabaseSchema.indexVolumesTable} '
      'WHERE id = ?',
      <Object?>[session.volumeId],
    );
    if (onlineRows.isEmpty || (onlineRows.first.columnAt(0)! as int) == 0) {
      return 0;
    }

    final args = <Object?>[session.volumeId, completedGeneration];
    final prefixClause = _buildPrefixClause(rootPathPrefix, args);
    final staleRows = _db.select(
      'SELECT id, parent_id, entry_kind, category, logical_size_bytes, '
      'allocated_size_bytes '
      'FROM ${AppDatabaseSchema.indexEntriesTable} '
      'WHERE volume_id = ? AND scan_generation < ?$prefixClause',
      args,
    );
    if (staleRows.isEmpty) {
      return 0;
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final directDeltas = <int, _DirDelta>{};
    final idsToDelete = <int>[];

    for (final row in staleRows) {
      final id = row.columnAt(0)! as int;
      final parentId = row.columnAt(1) as int?;
      final kind = row.columnAt(2)! as String;
      final category = row.columnAt(3)! as String;
      final logical = row.columnAt(4)! as int;
      final allocated = row.columnAt(5)! as int;

      idsToDelete.add(id);
      if (parentId != null) {
        final delta = directDeltas.putIfAbsent(parentId, _DirDelta.new);
        if (kind == IndexEntryKind.file.dbValue) {
          delta.directFiles -= 1;
          delta.recursiveFiles -= 1;
          delta.logicalBytes -= logical;
          delta.allocatedBytes -= allocated;
          delta.uniqueInodes -= 1;
          delta.addCategoryBytes(category, -logical);
        } else if (kind == IndexEntryKind.directory.dbValue) {
          delta.directDirs -= 1;
          delta.recursiveDirs -= 1;
        }
      }
    }

    _db.execute('BEGIN IMMEDIATE');
    try {
      _applyAncestorAggregates(directDeltas, nowMs: nowMs);
      for (final id in idsToDelete) {
        _deleteEntryByIdStmt.execute(<Object?>[id]);
      }
      _db.execute('COMMIT');
    } catch (_) {
      _safeRollback();
      rethrow;
    }
    return idsToDelete.length;
  }

  void _flushOneBatch({
    required int maxCount,
    ScanCheckpointCursor? checkpoint,
    EnumerationProgress? progress,
  }) {
    final batchCount = _queue.length < maxCount ? _queue.length : maxCount;
    if (batchCount == 0) {
      return;
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final directDeltas = <int, _DirDelta>{};

    _db.execute('BEGIN IMMEDIATE');
    try {
      for (var i = 0; i < batchCount; i++) {
        final entry = _queue.removeFirst();
        _writeEntryAndAccumulateDelta(
          entry,
          nowMs: nowMs,
          directDeltas: directDeltas,
        );
      }

      if (directDeltas.isNotEmpty) {
        _applyAncestorAggregates(directDeltas, nowMs: nowMs);
      }

      if (checkpoint != null || progress != null) {
        _writeCheckpoint(
          checkpoint: checkpoint,
          progress: progress,
          nowMs: nowMs,
        );
      }

      _db.execute('COMMIT');
      _totalWrittenEntries += batchCount;
      _entriesSinceCheckpoint += batchCount;
      _totalTransactions += 1;
    } catch (_) {
      _safeRollback();
      rethrow;
    }
  }

  void _writeEntryAndAccumulateDelta(
    EnumeratedEntry entry, {
    required int nowMs,
    required Map<int, _DirDelta> directDeltas,
  }) {
    final parentId = _resolveParentId(entry.parentPath, nowMs: nowMs);
    final existing = _selectEntryStmt.select(<Object?>[entry.path]);
    final entryKind = _toIndexKind(entry.kind);
    final isFile = entryKind == IndexEntryKind.file;
    final isDir = entryKind == IndexEntryKind.directory;
    final isHardLinked = entry.linkCount > 1;

    int? oldParentId;
    String? oldKind;
    String? oldCategory;
    var oldLogical = 0;
    var oldAllocated = 0;
    var hadExisting = false;

    if (existing.isNotEmpty) {
      hadExisting = true;
      final row = existing.first;
      oldParentId = row.columnAt(1) as int?;
      oldKind = row.columnAt(2)! as String;
      oldCategory = row.columnAt(3)! as String;
      oldLogical = row.columnAt(4)! as int;
      oldAllocated = row.columnAt(5)! as int;
    }

    var effectiveAllocated = entry.allocatedSizeBytes;
    var uniqueInodeDelta = 0;
    if (!hadExisting && isFile) {
      if (isHardLinked && entry.deviceId != null && entry.inode != null) {
        final seen = _selectInodeExistsStmt.select(<Object?>[
          session.volumeId,
          entry.deviceId,
          entry.inode,
        ]);
        if (seen.isNotEmpty) {
          effectiveAllocated = 0;
          uniqueInodeDelta = 0;
        } else {
          uniqueInodeDelta = 1;
        }
      } else {
        uniqueInodeDelta = 1;
      }
    }

    _upsertEntryStmt.execute(<Object?>[
      session.volumeId,
      parentId,
      entry.path,
      entry.name,
      entryKind.dbValue,
      entry.categoryKey,
      entry.deviceId,
      entry.inode,
      entry.linkCount,
      isHardLinked ? 1 : 0,
      entry.logicalSizeBytes,
      effectiveAllocated,
      entry.modifiedAtMs,
      null,
      entry.changedAtMs,
      null,
      entry.permissions,
      entry.isHidden ? 1 : 0,
      session.generation,
      session.id,
      IndexFreshnessState.fresh.dbValue,
      nowMs,
    ]);

    if (isDir) {
      final dirRow = _selectEntryStmt.select(<Object?>[entry.path]);
      if (dirRow.isNotEmpty) {
        final dirId = dirRow.first.columnAt(0)! as int;
        _dirIdCache[entry.path] = dirId;
        _parentIdCache[dirId] = parentId;
      }
    }

    if (parentId == null) {
      return;
    }

    if (!hadExisting) {
      final delta = directDeltas.putIfAbsent(parentId, _DirDelta.new);
      if (isFile) {
        delta.directFiles += 1;
        delta.recursiveFiles += 1;
        delta.logicalBytes += entry.logicalSizeBytes;
        delta.allocatedBytes += effectiveAllocated;
        delta.uniqueInodes += uniqueInodeDelta;
        delta.addCategoryBytes(entry.categoryKey, entry.logicalSizeBytes);
      } else if (isDir) {
        delta.directDirs += 1;
        delta.recursiveDirs += 1;
      }
    } else {
      // Idempotent delta: if unchanged (e.g. re-scanned on resume), delta is 0.
      final logicalDiff = entry.logicalSizeBytes - oldLogical;
      final allocatedDiff = isHardLinked
          ? 0
          : (entry.allocatedSizeBytes - oldAllocated);
      final categoryChanged = oldCategory != entry.categoryKey;
      final parentChanged = oldParentId != parentId;

      if (!parentChanged &&
          oldKind == entryKind.dbValue &&
          logicalDiff == 0 &&
          allocatedDiff == 0 &&
          !categoryChanged) {
        return;
      }

      if (parentChanged && oldParentId != null) {
        final oldDelta = directDeltas.putIfAbsent(oldParentId, _DirDelta.new);
        if (oldKind == IndexEntryKind.file.dbValue) {
          oldDelta.directFiles -= 1;
          oldDelta.recursiveFiles -= 1;
          oldDelta.logicalBytes -= oldLogical;
          oldDelta.allocatedBytes -= oldAllocated;
          oldDelta.uniqueInodes -= 1;
          if (oldCategory != null) {
            oldDelta.addCategoryBytes(oldCategory, -oldLogical);
          }
        } else if (oldKind == IndexEntryKind.directory.dbValue) {
          oldDelta.directDirs -= 1;
          oldDelta.recursiveDirs -= 1;
        }

        final newDelta = directDeltas.putIfAbsent(parentId, _DirDelta.new);
        if (isFile) {
          newDelta.directFiles += 1;
          newDelta.recursiveFiles += 1;
          newDelta.logicalBytes += entry.logicalSizeBytes;
          newDelta.allocatedBytes += effectiveAllocated;
          newDelta.uniqueInodes += 1;
          newDelta.addCategoryBytes(entry.categoryKey, entry.logicalSizeBytes);
        } else if (isDir) {
          newDelta.directDirs += 1;
          newDelta.recursiveDirs += 1;
        }
      } else if (isFile) {
        final delta = directDeltas.putIfAbsent(parentId, _DirDelta.new);
        delta.logicalBytes += logicalDiff;
        delta.allocatedBytes += allocatedDiff;
        if (categoryChanged) {
          if (oldCategory != null) {
            delta.addCategoryBytes(oldCategory, -oldLogical);
          }
          delta.addCategoryBytes(entry.categoryKey, entry.logicalSizeBytes);
        } else if (logicalDiff != 0) {
          delta.addCategoryBytes(entry.categoryKey, logicalDiff);
        }
      }
    }
  }

  int? _resolveParentId(String parentPath, {required int nowMs}) {
    if (parentPath.isEmpty) {
      return null;
    }
    final cached = _dirIdCache[parentPath];
    if (cached != null) {
      return cached;
    }

    final rows = _selectEntryStmt.select(<Object?>[parentPath]);
    if (rows.isNotEmpty) {
      final id = rows.first.columnAt(0)! as int;
      final grandParentId = rows.first.columnAt(1) as int?;
      _dirIdCache[parentPath] = id;
      _parentIdCache[id] = grandParentId;
      return id;
    }

    // Only create stub directory rows up to the scan root if missing.
    if (!_isWithinOrEqualRoot(parentPath, session.rootPath)) {
      return null;
    }

    final grandParentPath = _parentPathOf(parentPath);
    final grandParentId = _resolveParentId(grandParentPath, nowMs: nowMs);
    final name = _basenameOf(parentPath);
    _insertStubDirStmt.execute(<Object?>[
      session.volumeId,
      grandParentId,
      parentPath,
      name,
      nowMs,
      session.generation,
      session.id,
      nowMs,
    ]);

    final created = _selectEntryStmt.select(<Object?>[parentPath]);
    if (created.isEmpty) {
      return null;
    }
    final id = created.first.columnAt(0)! as int;
    _dirIdCache[parentPath] = id;
    _parentIdCache[id] = grandParentId;
    return id;
  }

  void _applyAncestorAggregates(
    Map<int, _DirDelta> directDeltas, {
    required int nowMs,
  }) {
    final totalDeltas = <int, _DirDelta>{};

    for (final entry in directDeltas.entries) {
      final directDirId = entry.key;
      final d = entry.value;
      if (d.isZero) {
        continue;
      }

      // Direct directory receives direct + recursive deltas.
      final selfTarget = totalDeltas.putIfAbsent(directDirId, _DirDelta.new);
      selfTarget.addAll(d, includeDirect: true);

      // Ancestors receive recursive deltas only.
      var ancestorId = _getParentId(directDirId);
      var hopGuard = 0;
      while (ancestorId != null && hopGuard < 512) {
        final ancTarget = totalDeltas.putIfAbsent(ancestorId, _DirDelta.new);
        ancTarget.addAll(d, includeDirect: false);
        ancestorId = _getParentId(ancestorId);
        hopGuard += 1;
      }
    }

    for (final entry in totalDeltas.entries) {
      final dirId = entry.key;
      final d = entry.value;
      if (d.isZero) {
        continue;
      }

      final existing = _selectAggregateStmt.select(<Object?>[dirId]);
      var directFiles = 0;
      var directDirs = 0;
      var recursiveFiles = 0;
      var recursiveDirs = 0;
      var logicalBytes = 0;
      var allocatedBytes = 0;
      var uniqueInodes = 0;
      var categories = <String, int>{};

      if (existing.isNotEmpty) {
        final row = existing.first;
        directFiles = row.columnAt(0)! as int;
        directDirs = row.columnAt(1)! as int;
        recursiveFiles = row.columnAt(2)! as int;
        recursiveDirs = row.columnAt(3)! as int;
        logicalBytes = row.columnAt(4)! as int;
        allocatedBytes = row.columnAt(5)! as int;
        uniqueInodes = row.columnAt(6)! as int;
        if (d.categoryBytes.isNotEmpty) {
          categories = _decodeCategories(row.columnAt(7)! as String);
        } else {
          final existingJson = row.columnAt(7)! as String;
          _upsertAggregateRow(
            directoryId: dirId,
            directFiles: _clampZero(directFiles + d.directFiles),
            directDirs: _clampZero(directDirs + d.directDirs),
            recursiveFiles: _clampZero(recursiveFiles + d.recursiveFiles),
            recursiveDirs: _clampZero(recursiveDirs + d.recursiveDirs),
            logicalBytes: _clampZero(logicalBytes + d.logicalBytes),
            allocatedBytes: _clampZero(allocatedBytes + d.allocatedBytes),
            uniqueInodes: _clampZero(uniqueInodes + d.uniqueInodes),
            categoryJson: existingJson,
            nowMs: nowMs,
          );
          continue;
        }
      }

      for (final catEntry in d.categoryBytes.entries) {
        final nextVal = (categories[catEntry.key] ?? 0) + catEntry.value;
        if (nextVal <= 0) {
          categories.remove(catEntry.key);
        } else {
          categories[catEntry.key] = nextVal;
        }
      }

      _upsertAggregateRow(
        directoryId: dirId,
        directFiles: _clampZero(directFiles + d.directFiles),
        directDirs: _clampZero(directDirs + d.directDirs),
        recursiveFiles: _clampZero(recursiveFiles + d.recursiveFiles),
        recursiveDirs: _clampZero(recursiveDirs + d.recursiveDirs),
        logicalBytes: _clampZero(logicalBytes + d.logicalBytes),
        allocatedBytes: _clampZero(allocatedBytes + d.allocatedBytes),
        uniqueInodes: _clampZero(uniqueInodes + d.uniqueInodes),
        categoryJson: categories.isEmpty ? '{}' : jsonEncode(categories),
        nowMs: nowMs,
      );
    }
  }

  void _upsertAggregateRow({
    required int directoryId,
    required int directFiles,
    required int directDirs,
    required int recursiveFiles,
    required int recursiveDirs,
    required int logicalBytes,
    required int allocatedBytes,
    required int uniqueInodes,
    required String categoryJson,
    required int nowMs,
  }) {
    _upsertAggregateStmt.execute(<Object?>[
      directoryId,
      session.volumeId,
      directFiles,
      directDirs,
      recursiveFiles,
      recursiveDirs,
      logicalBytes,
      allocatedBytes,
      uniqueInodes,
      categoryJson,
      session.generation,
      nowMs,
    ]);
  }

  int? _getParentId(int dirId) {
    if (_parentIdCache.containsKey(dirId)) {
      return _parentIdCache[dirId];
    }
    final rows = _selectParentIdStmt.select(<Object?>[dirId]);
    if (rows.isEmpty) {
      return null;
    }
    final parentId = rows.first.columnAt(0) as int?;
    _parentIdCache[dirId] = parentId;
    return parentId;
  }

  void _writeCheckpoint({
    required int nowMs,
    ScanCheckpointCursor? checkpoint,
    EnumerationProgress? progress,
  }) {
    final sessionId = session.id;
    if (sessionId == null) {
      return;
    }
    _updateCheckpointStmt.execute(<Object?>[
      nowMs,
      checkpoint?.encode(),
      progress?.filesDiscovered,
      progress?.dirsDiscovered,
      progress?.logicalBytes,
      progress?.allocatedBytes,
      progress?.errorCount,
      progress?.skippedCount,
      sessionId,
    ]);
  }

  void _safeRollback() {
    try {
      _db.execute('ROLLBACK');
    } catch (_) {
      // Ignore if SQLite already rolled back.
    }
  }

  /// Disposes all prepared SQLite statements.
  void close() {
    if (_isClosed) {
      return;
    }
    _isClosed = true;
    _selectEntryStmt.close();
    _insertStubDirStmt.close();
    _upsertEntryStmt.close();
    _selectParentIdStmt.close();
    _selectAggregateStmt.close();
    _upsertAggregateStmt.close();
    _selectInodeExistsStmt.close();
    _updateCheckpointStmt.close();
    _deleteEntryByIdStmt.close();
  }

  void _ensureOpen() {
    if (_isClosed) {
      throw StateError('BatchedIndexWriter has been closed.');
    }
  }

  static int _clampZero(int value) => value < 0 ? 0 : value;

  static Map<String, int> _decodeCategories(String json) {
    if (json.isEmpty || json == '{}') {
      return <String, int>{};
    }
    try {
      final decoded = jsonDecode(json);
      if (decoded is! Map) {
        return <String, int>{};
      }
      final result = <String, int>{};
      decoded.forEach((key, value) {
        if (key is String && value is int && value > 0) {
          result[key] = value;
        }
      });
      return result;
    } catch (_) {
      return <String, int>{};
    }
  }

  static IndexEntryKind _toIndexKind(EnumeratedEntryKind kind) {
    switch (kind) {
      case EnumeratedEntryKind.file:
        return IndexEntryKind.file;
      case EnumeratedEntryKind.directory:
        return IndexEntryKind.directory;
      case EnumeratedEntryKind.symlink:
        return IndexEntryKind.symlink;
      case EnumeratedEntryKind.other:
        return IndexEntryKind.other;
    }
  }

  static bool _isWithinOrEqualRoot(String candidate, String root) {
    if (root == '/') {
      return candidate.startsWith('/');
    }
    return candidate == root || candidate.startsWith('$root/');
  }

  static String _parentPathOf(String path) {
    if (path == '/' || path.isEmpty) {
      return '';
    }
    final idx = path.lastIndexOf('/');
    if (idx < 0) {
      return '';
    }
    if (idx == 0) {
      return '/';
    }
    return path.substring(0, idx);
  }

  static String _basenameOf(String path) {
    if (path == '/') {
      return '/';
    }
    final idx = path.lastIndexOf('/');
    return idx < 0 ? path : path.substring(idx + 1);
  }

  static String _buildPrefixClause(String? rootPathPrefix, List<Object?> args) {
    if (rootPathPrefix == null || rootPathPrefix.isEmpty) {
      return '';
    }
    final normalized = rootPathPrefix.endsWith('/') && rootPathPrefix.length > 1
        ? rootPathPrefix.substring(0, rootPathPrefix.length - 1)
        : rootPathPrefix;
    final slashPrefix = normalized == '/' ? '/' : '$normalized/';
    final escaped = slashPrefix
        .replaceAll('\\', '\\\\')
        .replaceAll('%', '\\%')
        .replaceAll('_', '\\_');
    args.add(normalized);
    args.add('$escaped%');
    return " AND (path = ? OR path LIKE ? ESCAPE '\\')";
  }
}

class _DirDelta {
  int directFiles = 0;
  int directDirs = 0;
  int recursiveFiles = 0;
  int recursiveDirs = 0;
  int logicalBytes = 0;
  int allocatedBytes = 0;
  int uniqueInodes = 0;
  final Map<String, int> categoryBytes = <String, int>{};

  bool get isZero =>
      directFiles == 0 &&
      directDirs == 0 &&
      recursiveFiles == 0 &&
      recursiveDirs == 0 &&
      logicalBytes == 0 &&
      allocatedBytes == 0 &&
      uniqueInodes == 0 &&
      categoryBytes.isEmpty;

  void addCategoryBytes(String category, int delta) {
    if (delta == 0) {
      return;
    }
    final next = (categoryBytes[category] ?? 0) + delta;
    if (next == 0) {
      categoryBytes.remove(category);
    } else {
      categoryBytes[category] = next;
    }
  }

  void addAll(_DirDelta other, {required bool includeDirect}) {
    if (includeDirect) {
      directFiles += other.directFiles;
      directDirs += other.directDirs;
    }
    recursiveFiles += other.recursiveFiles;
    recursiveDirs += other.recursiveDirs;
    logicalBytes += other.logicalBytes;
    allocatedBytes += other.allocatedBytes;
    uniqueInodes += other.uniqueInodes;
    for (final entry in other.categoryBytes.entries) {
      addCategoryBytes(entry.key, entry.value);
    }
  }
}

/// Strictly bounded LRU map to keep per-million-file memory constant (SCN-16).
class _BoundedLruMap<K, V> {
  _BoundedLruMap(this.capacity);

  final int capacity;
  final LinkedHashMap<K, V> _map = LinkedHashMap<K, V>();

  bool containsKey(K key) => _map.containsKey(key);

  V? operator [](K key) {
    final value = _map.remove(key);
    if (value != null || _map.containsKey(key)) {
      _map[key] = value as V;
    }
    return value;
  }

  void operator []=(K key, V value) {
    if (capacity <= 0) {
      return;
    }
    _map.remove(key);
    _map[key] = value;
    while (_map.length > capacity) {
      _map.remove(_map.keys.first);
    }
  }
}
