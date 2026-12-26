import 'package:sqlite3/sqlite3.dart';

import '../app_database.dart';
import '../app_database_schema.dart';
import '../models/unified_index_models.dart';

/// Repository interface for scan sessions, generations, and durable
/// checkpoints (IDX-09).
abstract interface class IndexScanSessionRepository {
  /// Starts a new scan session for [volumeId] and [rootPath], automatically
  /// allocating the next monotonic generation number.
  Future<IndexScanSession> startSession({
    required int volumeId,
    required String rootPath,
    ScanKind kind = ScanKind.full,
    int? startedAt,
  });

  /// Persists a durable checkpoint and progress counters for [sessionId].
  Future<void> updateCheckpoint(
    int sessionId, {
    String? checkpointCursor,
    int? filesDiscovered,
    int? dirsDiscovered,
    int? logicalBytes,
    int? allocatedBytes,
    int? errorCount,
    int? skippedCount,
    int? checkpointedAt,
  });

  /// Transitions [sessionId] to a terminal or paused [status].
  Future<void> finishSession(
    int sessionId, {
    ScanSessionStatus status = ScanSessionStatus.completed,
    String? errorMessage,
    int? completedAt,
  });

  /// Marks [sessionId] as stale (e.g. after external changes or watcher loss).
  Future<void> markStale(int sessionId);

  /// Fetches a session by [sessionId], or `null`.
  Future<IndexScanSession?> getById(int sessionId);

  /// Returns the latest session for [volumeId], optionally filtered by
  /// [rootPath] and [status].
  Future<IndexScanSession?> getLatestForVolume(
    int volumeId, {
    String? rootPath,
    ScanSessionStatus? status,
  });

  /// Lists all sessions that did not reach [ScanSessionStatus.completed].
  Future<List<IndexScanSession>> listIncompleteSessions();
}

/// SQLite-backed implementation of [IndexScanSessionRepository].
class SqliteIndexScanSessionRepository implements IndexScanSessionRepository {
  /// Creates a repository backed by [database].
  const SqliteIndexScanSessionRepository(this._database);

  final AppDatabase _database;

  static const String _selectColumns =
      'id, volume_id, root_path, generation, scan_kind, status, started_at, '
      'completed_at, last_checkpoint_at, checkpoint_cursor, files_discovered, '
      'dirs_discovered, logical_bytes, allocated_bytes, error_count, '
      'skipped_count, is_stale, error_message';

  @override
  Future<IndexScanSession> startSession({
    required int volumeId,
    required String rootPath,
    ScanKind kind = ScanKind.full,
    int? startedAt,
  }) async {
    final now = startedAt ?? DateTime.now().millisecondsSinceEpoch;
    final db = _database.raw;
    db.execute('BEGIN IMMEDIATE');
    late final int insertedId;
    try {
      final maxRows = db.select(
        'SELECT COALESCE(MAX(generation), 0) '
        'FROM ${AppDatabaseSchema.indexScanSessionsTable} '
        'WHERE volume_id = ?',
        <Object?>[volumeId],
      );
      final nextGeneration = (maxRows.first.columnAt(0)! as int) + 1;
      final statement = db.prepare(
        'INSERT INTO ${AppDatabaseSchema.indexScanSessionsTable} '
        '(volume_id, root_path, generation, scan_kind, status, started_at) '
        'VALUES (?, ?, ?, ?, ?, ?)',
      );
      try {
        statement.execute(<Object?>[
          volumeId,
          rootPath,
          nextGeneration,
          kind.dbValue,
          ScanSessionStatus.running.dbValue,
          now,
        ]);
        insertedId = db.lastInsertRowId;
      } finally {
        statement.close();
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
    return (await getById(insertedId))!;
  }

  @override
  Future<void> updateCheckpoint(
    int sessionId, {
    String? checkpointCursor,
    int? filesDiscovered,
    int? dirsDiscovered,
    int? logicalBytes,
    int? allocatedBytes,
    int? errorCount,
    int? skippedCount,
    int? checkpointedAt,
  }) async {
    final now = checkpointedAt ?? DateTime.now().millisecondsSinceEpoch;
    _database.raw.execute(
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
      <Object?>[
        now,
        checkpointCursor,
        filesDiscovered,
        dirsDiscovered,
        logicalBytes,
        allocatedBytes,
        errorCount,
        skippedCount,
        sessionId,
      ],
    );
  }

  @override
  Future<void> finishSession(
    int sessionId, {
    ScanSessionStatus status = ScanSessionStatus.completed,
    String? errorMessage,
    int? completedAt,
  }) async {
    final now = completedAt ?? DateTime.now().millisecondsSinceEpoch;
    _database.raw.execute(
      'UPDATE ${AppDatabaseSchema.indexScanSessionsTable} '
      'SET status = ?, completed_at = ?, error_message = ? '
      'WHERE id = ?',
      <Object?>[status.dbValue, now, errorMessage, sessionId],
    );
  }

  @override
  Future<void> markStale(int sessionId) async {
    _database.raw.execute(
      'UPDATE ${AppDatabaseSchema.indexScanSessionsTable} '
      'SET is_stale = 1 WHERE id = ?',
      <Object?>[sessionId],
    );
  }

  @override
  Future<IndexScanSession?> getById(int sessionId) async {
    final rows = _database.raw.select(
      'SELECT $_selectColumns '
      'FROM ${AppDatabaseSchema.indexScanSessionsTable} WHERE id = ?',
      <Object?>[sessionId],
    );
    if (rows.isEmpty) {
      return null;
    }
    return _mapRow(rows.first);
  }

  @override
  Future<IndexScanSession?> getLatestForVolume(
    int volumeId, {
    String? rootPath,
    ScanSessionStatus? status,
  }) async {
    final conditions = <String>['volume_id = ?'];
    final args = <Object?>[volumeId];
    if (rootPath != null) {
      conditions.add('root_path = ?');
      args.add(rootPath);
    }
    if (status != null) {
      conditions.add('status = ?');
      args.add(status.dbValue);
    }
    final rows = _database.raw.select(
      'SELECT $_selectColumns '
      'FROM ${AppDatabaseSchema.indexScanSessionsTable} '
      'WHERE ${conditions.join(' AND ')} '
      'ORDER BY generation DESC, id DESC LIMIT 1',
      args,
    );
    if (rows.isEmpty) {
      return null;
    }
    return _mapRow(rows.first);
  }

  @override
  Future<List<IndexScanSession>> listIncompleteSessions() async {
    final rows = _database.raw.select(
      'SELECT $_selectColumns '
      'FROM ${AppDatabaseSchema.indexScanSessionsTable} '
      'WHERE status != ? '
      'ORDER BY started_at DESC, id DESC',
      <Object?>[ScanSessionStatus.completed.dbValue],
    );
    return rows.map(_mapRow).toList(growable: false);
  }

  IndexScanSession _mapRow(Row row) {
    return IndexScanSession(
      id: row.columnAt(0)! as int,
      volumeId: row.columnAt(1)! as int,
      rootPath: row.columnAt(2)! as String,
      generation: row.columnAt(3)! as int,
      kind: ScanKind.fromDbValue(row.columnAt(4)! as String),
      status: ScanSessionStatus.fromDbValue(row.columnAt(5)! as String),
      startedAt: row.columnAt(6)! as int,
      completedAt: row.columnAt(7) as int?,
      lastCheckpointAt: row.columnAt(8) as int?,
      checkpointCursor: row.columnAt(9) as String?,
      filesDiscovered: row.columnAt(10)! as int,
      dirsDiscovered: row.columnAt(11)! as int,
      logicalBytes: row.columnAt(12)! as int,
      allocatedBytes: row.columnAt(13)! as int,
      errorCount: row.columnAt(14)! as int,
      skippedCount: row.columnAt(15)! as int,
      isStale: (row.columnAt(16)! as int) != 0,
      errorMessage: row.columnAt(17) as String?,
    );
  }
}
