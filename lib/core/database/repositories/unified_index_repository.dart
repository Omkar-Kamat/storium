import 'package:sqlite3/sqlite3.dart';

import '../app_database.dart';
import '../app_database_schema.dart';
import '../models/unified_index_models.dart';

/// Repository interface for the unified persistent file/directory index,
/// directory aggregates, and entry analysis (IDX-01 to IDX-07, IDX-09, IDX-10).
abstract interface class UnifiedIndexRepository {
  /// Inserts or updates a single [entry] keyed by [IndexEntry.path] and
  /// returns the persisted record with its assigned `id`.
  Future<IndexEntry> upsertEntry(IndexEntry entry);

  /// Inserts or updates [entries] in a single SQLite transaction using a
  /// prepared statement.
  Future<void> upsertBatch(List<IndexEntry> entries);

  /// Fetches an entry by surrogate [id], or `null` if not found.
  Future<IndexEntry?> getById(int id);

  /// Fetches an entry by exact [path], or `null` if not found.
  Future<IndexEntry?> getByPath(String path);

  /// Fetches all entries sharing `(volumeId, deviceId, inode)` for hard-link
  /// and rename/move identity resolution (IDX-02, IDX-04).
  Future<List<IndexEntry>> getByInode({
    required int volumeId,
    required int deviceId,
    required int inode,
  });

  /// Lists direct children of [parentId] (or root entries when `parentId` is
  /// `null`) using keyset pagination (IDX-07).
  Future<IndexPage<IndexEntry>> listChildrenKeyset({
    required int? parentId,
    int? volumeId,
    bool? onlineOnly,
    IndexSortField sortBy = IndexSortField.nameAsc,
    IndexKeysetCursor? after,
    int limit = 100,
  });

  /// Queries indexed entries with filters and keyset pagination (IDX-07,
  /// IDX-10).
  Future<IndexPage<IndexEntry>> queryEntriesKeyset(
    IndexEntryQuery query, {
    IndexKeysetCursor? after,
    int limit = 100,
  });

  /// Searches indexed entries using SQLite FTS5 across filenames, paths, and
  /// categories (`IDX-08`), combined with structured [filters] and pagination.
  ///
  /// Never indexes or searches document text contents.
  Future<IndexPage<IndexEntry>> searchFts(
    String query, {
    IndexEntryQuery filters = const IndexEntryQuery(),
    int offset = 0,
    int limit = 100,
  });

  /// Computes hard-link-aware logical and physical storage totals for
  /// [volumeId] (IDX-03, IDX-04).
  Future<StorageAccountingSummary> computeVolumeAccounting(int volumeId);

  /// Computes hard-link-aware logical and physical storage totals for the
  /// directory subtree rooted at [directoryId] (IDX-03, IDX-04, IDX-06).
  Future<StorageAccountingSummary> computeSubtreeAccounting(int directoryId);

  /// Marks entries on [volumeId] with `scan_generation < currentGeneration` as
  /// [IndexFreshnessState.stale] instead of deleting them (IDX-09).
  Future<int> markUnseenAsStale({
    required int volumeId,
    required int currentGeneration,
    String? rootPathPrefix,
  });

  /// Deletes entries on [volumeId] with `scan_generation < completedGeneration`
  /// after a completed scan. Never touches other volumes or offline volumes
  /// (IDX-09, IDX-10).
  Future<int> pruneDeletedInGeneration({
    required int volumeId,
    required int completedGeneration,
    String? rootPathPrefix,
  });

  /// Inserts or updates a directory aggregate record (IDX-06).
  Future<void> upsertDirectoryAggregate(IndexDirectoryAggregate aggregate);

  /// Inserts or updates directory aggregates in a single transaction (IDX-06).
  Future<void> upsertDirectoryAggregatesBatch(
    List<IndexDirectoryAggregate> aggregates,
  );

  /// Fetches the pre-computed aggregate for [directoryId], or `null`.
  Future<IndexDirectoryAggregate?> getDirectoryAggregate(int directoryId);

  /// Lists pre-computed aggregates for direct child directories of
  /// [parentDirectoryId], ordered by `logical_size_bytes DESC` (IDX-06).
  Future<List<IndexDirectoryAggregate>> listChildAggregates(
    int parentDirectoryId, {
    int limit = 100,
  });

  /// Inserts or updates feature-specific fingerprint/media analysis for an
  /// indexed entry (IDX-05).
  Future<void> upsertAnalysis(IndexEntryAnalysis analysis);

  /// Fetches analysis metadata for [entryId], or `null`.
  Future<IndexEntryAnalysis?> getAnalysis(int entryId);

  /// Finds indexed entries matching exact [sha256] digest (IDX-05).
  Future<List<IndexEntry>> findBySha256(String sha256);

  /// Finds indexed entries matching [partialHash] fingerprint (IDX-05).
  Future<List<IndexEntry>> findByPartialHash(String partialHash);

  /// Remaps cached entry and scan-session paths for [volumeId] when a drive
  /// reconnects at [newMountPath] instead of [oldMountPath] (`DRV-03`).
  Future<int> remapMountPath(
    int volumeId, {
    required String oldMountPath,
    required String newMountPath,
  });
}

/// SQLite-backed implementation of [UnifiedIndexRepository].
class SqliteUnifiedIndexRepository implements UnifiedIndexRepository {
  /// Creates a repository backed by [database].
  const SqliteUnifiedIndexRepository(this._database);

  final AppDatabase _database;

  static const String _entrySelectColumns =
      'e.id, e.volume_id, e.parent_id, e.path, e.name, e.entry_kind, '
      'e.category, e.device_id, e.inode, e.link_count, e.is_hard_linked, '
      'e.logical_size_bytes, e.allocated_size_bytes, e.modified_at, '
      'e.accessed_at, e.changed_at, e.created_at_fs, e.permissions, '
      'e.is_hidden, e.scan_generation, e.last_seen_session_id, '
      'e.freshness_state, e.indexed_at, v.is_online';

  static const String _entryUpsertSql =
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
      'accessed_at = excluded.accessed_at, '
      'changed_at = excluded.changed_at, '
      'created_at_fs = excluded.created_at_fs, '
      'permissions = excluded.permissions, '
      'is_hidden = excluded.is_hidden, '
      'scan_generation = excluded.scan_generation, '
      'last_seen_session_id = excluded.last_seen_session_id, '
      'freshness_state = excluded.freshness_state, '
      'indexed_at = excluded.indexed_at';

  static const String _aggregateUpsertSql =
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
      'computed_at = excluded.computed_at';

  @override
  Future<IndexEntry> upsertEntry(IndexEntry entry) async {
    final statement = _database.raw.prepare(_entryUpsertSql);
    try {
      statement.execute(_entryArgs(entry));
    } finally {
      statement.close();
    }
    return (await getByPath(entry.path))!;
  }

  @override
  Future<void> upsertBatch(List<IndexEntry> entries) async {
    if (entries.isEmpty) {
      return;
    }
    final db = _database.raw;
    final statement = db.prepare(_entryUpsertSql);
    db.execute('BEGIN TRANSACTION');
    try {
      for (final entry in entries) {
        statement.execute(_entryArgs(entry));
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    } finally {
      statement.close();
    }
  }

  @override
  Future<IndexEntry?> getById(int id) async {
    final rows = _database.raw.select(
      'SELECT $_entrySelectColumns '
      'FROM ${AppDatabaseSchema.indexEntriesTable} e '
      'JOIN ${AppDatabaseSchema.indexVolumesTable} v ON e.volume_id = v.id '
      'WHERE e.id = ?',
      <Object?>[id],
    );
    if (rows.isEmpty) {
      return null;
    }
    return _mapEntryRow(rows.first);
  }

  @override
  Future<IndexEntry?> getByPath(String path) async {
    final rows = _database.raw.select(
      'SELECT $_entrySelectColumns '
      'FROM ${AppDatabaseSchema.indexEntriesTable} e '
      'JOIN ${AppDatabaseSchema.indexVolumesTable} v ON e.volume_id = v.id '
      'WHERE e.path = ?',
      <Object?>[path],
    );
    if (rows.isEmpty) {
      return null;
    }
    return _mapEntryRow(rows.first);
  }

  @override
  Future<List<IndexEntry>> getByInode({
    required int volumeId,
    required int deviceId,
    required int inode,
  }) async {
    final rows = _database.raw.select(
      'SELECT $_entrySelectColumns '
      'FROM ${AppDatabaseSchema.indexEntriesTable} e '
      'JOIN ${AppDatabaseSchema.indexVolumesTable} v ON e.volume_id = v.id '
      'WHERE e.volume_id = ? AND e.device_id = ? AND e.inode = ? '
      'ORDER BY e.path ASC',
      <Object?>[volumeId, deviceId, inode],
    );
    return rows.map(_mapEntryRow).toList(growable: false);
  }

  @override
  Future<IndexPage<IndexEntry>> listChildrenKeyset({
    required int? parentId,
    int? volumeId,
    bool? onlineOnly,
    IndexSortField sortBy = IndexSortField.nameAsc,
    IndexKeysetCursor? after,
    int limit = 100,
  }) {
    return _executeKeysetQuery(
      parentIdSpecified: true,
      parentId: parentId,
      volumeId: volumeId,
      onlineOnly: onlineOnly,
      sortBy: sortBy,
      after: after,
      limit: limit,
    );
  }

  @override
  Future<IndexPage<IndexEntry>> queryEntriesKeyset(
    IndexEntryQuery query, {
    IndexKeysetCursor? after,
    int limit = 100,
  }) {
    return _executeKeysetQuery(
      parentIdSpecified: query.parentId != null,
      parentId: query.parentId,
      volumeId: query.volumeId,
      onlineOnly: query.onlineOnly,
      category: query.category,
      entryKind: query.entryKind,
      minLogicalSizeBytes: query.minLogicalSizeBytes,
      maxLogicalSizeBytes: query.maxLogicalSizeBytes,
      minModifiedAt: query.minModifiedAt,
      maxModifiedAt: query.maxModifiedAt,
      pathPrefix: query.pathPrefix,
      nameContains: query.nameContains,
      nameSuffix: query.nameSuffix,
      freshnessState: query.freshnessState,
      sortBy: query.sortBy,
      after: after,
      limit: limit,
    );
  }

  @override
  Future<IndexPage<IndexEntry>> searchFts(
    String query, {
    IndexEntryQuery filters = const IndexEntryQuery(),
    int offset = 0,
    int limit = 100,
  }) async {
    final safeLimit = limit < 1 ? 1 : limit;
    final safeOffset = offset < 0 ? 0 : offset;
    final ftsMatch = _buildFtsMatchExpression(query);

    final conditions = <String>[];
    final args = <Object?>[];

    if (ftsMatch != null) {
      conditions.add('${AppDatabaseSchema.indexEntriesFtsTable} MATCH ?');
      args.add(ftsMatch);
    }

    _appendFilterConditions(
      conditions: conditions,
      args: args,
      parentIdSpecified: filters.parentId != null,
      parentId: filters.parentId,
      volumeId: filters.volumeId,
      onlineOnly: filters.onlineOnly,
      category: filters.category,
      entryKind: filters.entryKind,
      minLogicalSizeBytes: filters.minLogicalSizeBytes,
      maxLogicalSizeBytes: filters.maxLogicalSizeBytes,
      minModifiedAt: filters.minModifiedAt,
      maxModifiedAt: filters.maxModifiedAt,
      pathPrefix: filters.pathPrefix,
      nameContains: filters.nameContains,
      nameSuffix: filters.nameSuffix,
      freshnessState: filters.freshnessState,
    );

    final whereClause = conditions.isEmpty
        ? ''
        : 'WHERE ${conditions.join(' AND ')} ';
    final orderClause = ftsMatch != null
        ? 'bm25(${AppDatabaseSchema.indexEntriesFtsTable}, 10.0, 4.0, 1.0), '
            '${_orderByClause(filters.sortBy)}'
        : _orderByClause(filters.sortBy);
    final ftsJoin = ftsMatch != null
        ? 'JOIN ${AppDatabaseSchema.indexEntriesFtsTable} ON '
            '${AppDatabaseSchema.indexEntriesFtsTable}.rowid = e.id '
        : '';

    args.add(safeLimit + 1);
    args.add(safeOffset);

    final rows = _database.raw.select(
      'SELECT $_entrySelectColumns '
      'FROM ${AppDatabaseSchema.indexEntriesTable} e '
      'JOIN ${AppDatabaseSchema.indexVolumesTable} v ON e.volume_id = v.id '
      '$ftsJoin'
      '$whereClause'
      'ORDER BY $orderClause '
      'LIMIT ? OFFSET ?',
      args,
    );

    final hasMore = rows.length > safeLimit;
    final pageRows = hasMore ? rows.take(safeLimit) : rows;
    final items = pageRows.map(_mapEntryRow).toList(growable: false);
    return IndexPage<IndexEntry>(
      items: items,
      hasMore: hasMore,
    );
  }

  static String? _buildFtsMatchExpression(String rawQuery) {
    final trimmed = rawQuery.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    final tokens = trimmed
        .split(RegExp(r'[\s/\\]+'))
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toList(growable: false);
    if (tokens.isEmpty) {
      return null;
    }
    final escapedTokens = tokens.map((token) {
      final safe = token.replaceAll('"', '""');
      return '"$safe"*';
    });
    return escapedTokens.join(' ');
  }

  Future<IndexPage<IndexEntry>> _executeKeysetQuery({
    required bool parentIdSpecified,
    required int? parentId,
    required IndexSortField sortBy,
    required int limit,
    int? volumeId,
    bool? onlineOnly,
    String? category,
    IndexEntryKind? entryKind,
    int? minLogicalSizeBytes,
    int? maxLogicalSizeBytes,
    int? minModifiedAt,
    int? maxModifiedAt,
    String? pathPrefix,
    String? nameContains,
    String? nameSuffix,
    IndexFreshnessState? freshnessState,
    IndexKeysetCursor? after,
  }) async {
    final safeLimit = limit < 1 ? 1 : limit;
    final conditions = <String>[];
    final args = <Object?>[];

    _appendFilterConditions(
      conditions: conditions,
      args: args,
      parentIdSpecified: parentIdSpecified,
      parentId: parentId,
      volumeId: volumeId,
      onlineOnly: onlineOnly,
      category: category,
      entryKind: entryKind,
      minLogicalSizeBytes: minLogicalSizeBytes,
      maxLogicalSizeBytes: maxLogicalSizeBytes,
      minModifiedAt: minModifiedAt,
      maxModifiedAt: maxModifiedAt,
      pathPrefix: pathPrefix,
      nameContains: nameContains,
      nameSuffix: nameSuffix,
      freshnessState: freshnessState,
    );

    if (after != null) {
      final sortCol = _sortColumn(sortBy);
      final comparator = sortBy == IndexSortField.nameAsc ? '>' : '<';
      conditions.add(
        '($sortCol $comparator ? OR ($sortCol = ? AND e.id > ?))',
      );
      args.add(after.lastSortValue);
      args.add(after.lastSortValue);
      args.add(after.lastId);
    }

    final whereClause = conditions.isEmpty
        ? ''
        : 'WHERE ${conditions.join(' AND ')} ';
    final orderClause = _orderByClause(sortBy);

    args.add(safeLimit + 1);
    final rows = _database.raw.select(
      'SELECT $_entrySelectColumns '
      'FROM ${AppDatabaseSchema.indexEntriesTable} e '
      'JOIN ${AppDatabaseSchema.indexVolumesTable} v ON e.volume_id = v.id '
      '$whereClause'
      'ORDER BY $orderClause '
      'LIMIT ?',
      args,
    );

    final hasMore = rows.length > safeLimit;
    final pageRows = hasMore ? rows.take(safeLimit) : rows;
    final items = pageRows.map(_mapEntryRow).toList(growable: false);
    final nextCursor = hasMore && items.isNotEmpty
        ? IndexKeysetCursor(
            lastId: items.last.id!,
            lastSortValue: _sortValueFor(items.last, sortBy),
          )
        : null;

    return IndexPage<IndexEntry>(
      items: items,
      hasMore: hasMore,
      nextCursor: nextCursor,
    );
  }

  void _appendFilterConditions({
    required List<String> conditions,
    required List<Object?> args,
    required bool parentIdSpecified,
    required int? parentId,
    int? volumeId,
    bool? onlineOnly,
    String? category,
    IndexEntryKind? entryKind,
    int? minLogicalSizeBytes,
    int? maxLogicalSizeBytes,
    int? minModifiedAt,
    int? maxModifiedAt,
    String? pathPrefix,
    String? nameContains,
    String? nameSuffix,
    IndexFreshnessState? freshnessState,
  }) {
    if (parentIdSpecified) {
      if (parentId == null) {
        conditions.add('e.parent_id IS NULL');
      } else {
        conditions.add('e.parent_id = ?');
        args.add(parentId);
      }
    }
    if (volumeId != null) {
      conditions.add('e.volume_id = ?');
      args.add(volumeId);
    }
    if (onlineOnly != null) {
      conditions.add('v.is_online = ?');
      args.add(onlineOnly ? 1 : 0);
    }
    if (category != null) {
      conditions.add('e.category = ?');
      args.add(category);
    }
    if (entryKind != null) {
      conditions.add('e.entry_kind = ?');
      args.add(entryKind.dbValue);
    }
    if (minLogicalSizeBytes != null) {
      conditions.add('e.logical_size_bytes >= ?');
      args.add(minLogicalSizeBytes);
    }
    if (maxLogicalSizeBytes != null) {
      conditions.add('e.logical_size_bytes <= ?');
      args.add(maxLogicalSizeBytes);
    }
    if (minModifiedAt != null) {
      conditions.add('e.modified_at >= ?');
      args.add(minModifiedAt);
    }
    if (maxModifiedAt != null) {
      conditions.add('e.modified_at <= ?');
      args.add(maxModifiedAt);
    }
    if (pathPrefix != null && pathPrefix.trim().isNotEmpty) {
      final normalized = pathPrefix.trim();
      if (normalized == '/') {
        conditions.add("e.path LIKE '/%'");
      } else {
        final escaped = _escapeLikePattern(normalized);
        conditions.add("(e.path = ? OR e.path LIKE ? ESCAPE '\\')");
        args.add(normalized);
        args.add('$escaped/%');
      }
    }
    if (nameContains != null && nameContains.trim().isNotEmpty) {
      final escaped = _escapeLikePattern(nameContains.trim());
      conditions.add("e.name LIKE ? ESCAPE '\\'");
      args.add('%$escaped%');
    }
    if (nameSuffix != null && nameSuffix.trim().isNotEmpty) {
      final escaped = _escapeLikePattern(nameSuffix.trim().toLowerCase());
      conditions.add("LOWER(e.name) LIKE ? ESCAPE '\\'");
      args.add('%$escaped');
    }
    if (freshnessState != null) {
      conditions.add('e.freshness_state = ?');
      args.add(freshnessState.dbValue);
    }
  }

  @override
  Future<StorageAccountingSummary> computeVolumeAccounting(int volumeId) async {
    final totalsRows = _database.raw.select(
      'SELECT COUNT(*), COALESCE(SUM(logical_size_bytes), 0) '
      'FROM ${AppDatabaseSchema.indexEntriesTable} '
      "WHERE volume_id = ? AND entry_kind = 'file'",
      <Object?>[volumeId],
    );
    final entryCount = totalsRows.first.columnAt(0)! as int;
    final logicalBytes = totalsRows.first.columnAt(1)! as int;

    final inodedRows = _database.raw.select(
      'SELECT COUNT(*), COALESCE(SUM(allocated_bytes), 0) FROM ('
      '  SELECT MAX(allocated_size_bytes) AS allocated_bytes '
      '  FROM ${AppDatabaseSchema.indexEntriesTable} '
      "  WHERE volume_id = ? AND entry_kind = 'file' AND inode IS NOT NULL "
      '  GROUP BY COALESCE(device_id, -1), inode'
      ')',
      <Object?>[volumeId],
    );
    final uninodedRows = _database.raw.select(
      'SELECT COUNT(*), COALESCE(SUM(allocated_size_bytes), 0) '
      'FROM ${AppDatabaseSchema.indexEntriesTable} '
      "WHERE volume_id = ? AND entry_kind = 'file' AND inode IS NULL",
      <Object?>[volumeId],
    );

    final uniqueInodes =
        (inodedRows.first.columnAt(0)! as int) +
        (uninodedRows.first.columnAt(0)! as int);
    final allocatedBytes =
        (inodedRows.first.columnAt(1)! as int) +
        (uninodedRows.first.columnAt(1)! as int);

    return StorageAccountingSummary(
      entryCount: entryCount,
      uniqueInodeCount: uniqueInodes,
      logicalSizeBytes: logicalBytes,
      allocatedSizeBytes: allocatedBytes,
    );
  }

  @override
  Future<StorageAccountingSummary> computeSubtreeAccounting(
    int directoryId,
  ) async {
    final totalsRows = _database.raw.select(
      'WITH RECURSIVE subtree(id) AS ('
      '  SELECT ? '
      '  UNION ALL '
      '  SELECT e.id FROM ${AppDatabaseSchema.indexEntriesTable} e '
      '  JOIN subtree s ON e.parent_id = s.id'
      ') '
      'SELECT COUNT(*), COALESCE(SUM(e.logical_size_bytes), 0) '
      'FROM ${AppDatabaseSchema.indexEntriesTable} e '
      'JOIN subtree s ON e.id = s.id '
      "WHERE e.entry_kind = 'file'",
      <Object?>[directoryId],
    );
    final entryCount = totalsRows.first.columnAt(0)! as int;
    final logicalBytes = totalsRows.first.columnAt(1)! as int;

    final inodedRows = _database.raw.select(
      'WITH RECURSIVE subtree(id) AS ('
      '  SELECT ? '
      '  UNION ALL '
      '  SELECT e.id FROM ${AppDatabaseSchema.indexEntriesTable} e '
      '  JOIN subtree s ON e.parent_id = s.id'
      ') '
      'SELECT COUNT(*), COALESCE(SUM(allocated_bytes), 0) FROM ('
      '  SELECT MAX(e.allocated_size_bytes) AS allocated_bytes '
      '  FROM ${AppDatabaseSchema.indexEntriesTable} e '
      '  JOIN subtree s ON e.id = s.id '
      "  WHERE e.entry_kind = 'file' AND e.inode IS NOT NULL "
      '  GROUP BY COALESCE(e.device_id, -1), e.inode'
      ')',
      <Object?>[directoryId],
    );
    final uninodedRows = _database.raw.select(
      'WITH RECURSIVE subtree(id) AS ('
      '  SELECT ? '
      '  UNION ALL '
      '  SELECT e.id FROM ${AppDatabaseSchema.indexEntriesTable} e '
      '  JOIN subtree s ON e.parent_id = s.id'
      ') '
      'SELECT COUNT(*), COALESCE(SUM(e.allocated_size_bytes), 0) '
      'FROM ${AppDatabaseSchema.indexEntriesTable} e '
      'JOIN subtree s ON e.id = s.id '
      "WHERE e.entry_kind = 'file' AND e.inode IS NULL",
      <Object?>[directoryId],
    );

    final uniqueInodes =
        (inodedRows.first.columnAt(0)! as int) +
        (uninodedRows.first.columnAt(0)! as int);
    final allocatedBytes =
        (inodedRows.first.columnAt(1)! as int) +
        (uninodedRows.first.columnAt(1)! as int);

    return StorageAccountingSummary(
      entryCount: entryCount,
      uniqueInodeCount: uniqueInodes,
      logicalSizeBytes: logicalBytes,
      allocatedSizeBytes: allocatedBytes,
    );
  }

  @override
  Future<int> markUnseenAsStale({
    required int volumeId,
    required int currentGeneration,
    String? rootPathPrefix,
  }) async {
    final args = <Object?>[
      IndexFreshnessState.stale.dbValue,
      volumeId,
      currentGeneration,
    ];
    final prefixCondition = _buildPrefixCondition(rootPathPrefix, args);
    _database.raw.execute(
      'UPDATE ${AppDatabaseSchema.indexEntriesTable} '
      'SET freshness_state = ? '
      'WHERE volume_id = ? AND scan_generation < ?$prefixCondition',
      args,
    );
    return _database.raw.updatedRows;
  }

  @override
  Future<int> pruneDeletedInGeneration({
    required int volumeId,
    required int completedGeneration,
    String? rootPathPrefix,
  }) async {
    final args = <Object?>[volumeId, completedGeneration];
    final prefixCondition = _buildPrefixCondition(rootPathPrefix, args);
    _database.raw.execute(
      'DELETE FROM ${AppDatabaseSchema.indexEntriesTable} '
      'WHERE volume_id = ? '
      'AND EXISTS ('
      '  SELECT 1 FROM ${AppDatabaseSchema.indexVolumesTable} v '
      '  WHERE v.id = ${AppDatabaseSchema.indexEntriesTable}.volume_id '
      '  AND v.is_online = 1'
      ') '
      'AND scan_generation < ?$prefixCondition',
      args,
    );
    return _database.raw.updatedRows;
  }

  @override
  Future<void> upsertDirectoryAggregate(
    IndexDirectoryAggregate aggregate,
  ) async {
    final statement = _database.raw.prepare(_aggregateUpsertSql);
    try {
      statement.execute(_aggregateArgs(aggregate));
    } finally {
      statement.close();
    }
  }

  @override
  Future<void> upsertDirectoryAggregatesBatch(
    List<IndexDirectoryAggregate> aggregates,
  ) async {
    if (aggregates.isEmpty) {
      return;
    }
    final db = _database.raw;
    final statement = db.prepare(_aggregateUpsertSql);
    db.execute('BEGIN TRANSACTION');
    try {
      for (final aggregate in aggregates) {
        statement.execute(_aggregateArgs(aggregate));
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    } finally {
      statement.close();
    }
  }

  @override
  Future<IndexDirectoryAggregate?> getDirectoryAggregate(
    int directoryId,
  ) async {
    final rows = _database.raw.select(
      'SELECT directory_id, volume_id, direct_file_count, direct_dir_count, '
      'recursive_file_count, recursive_dir_count, logical_size_bytes, '
      'allocated_size_bytes, unique_inode_count, category_breakdown_json, '
      'scan_generation, computed_at '
      'FROM ${AppDatabaseSchema.indexDirectoryAggregatesTable} '
      'WHERE directory_id = ?',
      <Object?>[directoryId],
    );
    if (rows.isEmpty) {
      return null;
    }
    return _mapAggregateRow(rows.first);
  }

  @override
  Future<List<IndexDirectoryAggregate>> listChildAggregates(
    int parentDirectoryId, {
    int limit = 100,
  }) async {
    final rows = _database.raw.select(
      'SELECT a.directory_id, a.volume_id, a.direct_file_count, '
      'a.direct_dir_count, a.recursive_file_count, a.recursive_dir_count, '
      'a.logical_size_bytes, a.allocated_size_bytes, a.unique_inode_count, '
      'a.category_breakdown_json, a.scan_generation, a.computed_at '
      'FROM ${AppDatabaseSchema.indexDirectoryAggregatesTable} a '
      'JOIN ${AppDatabaseSchema.indexEntriesTable} e '
      'ON a.directory_id = e.id '
      'WHERE e.parent_id = ? '
      'ORDER BY a.logical_size_bytes DESC, a.directory_id ASC '
      'LIMIT ?',
      <Object?>[parentDirectoryId, limit],
    );
    return rows.map(_mapAggregateRow).toList(growable: false);
  }

  @override
  Future<void> upsertAnalysis(IndexEntryAnalysis analysis) async {
    final statement = _database.raw.prepare(
      'INSERT INTO ${AppDatabaseSchema.indexEntryAnalysisTable} '
      '(entry_id, partial_hash, sha256, perceptual_hash, media_width, '
      'media_height, media_duration_ms, validated_mtime, '
      'validated_size_bytes, validated_inode, analyzed_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(entry_id) DO UPDATE SET '
      'partial_hash = excluded.partial_hash, '
      'sha256 = excluded.sha256, '
      'perceptual_hash = excluded.perceptual_hash, '
      'media_width = excluded.media_width, '
      'media_height = excluded.media_height, '
      'media_duration_ms = excluded.media_duration_ms, '
      'validated_mtime = excluded.validated_mtime, '
      'validated_size_bytes = excluded.validated_size_bytes, '
      'validated_inode = excluded.validated_inode, '
      'analyzed_at = excluded.analyzed_at',
    );
    try {
      statement.execute(<Object?>[
        analysis.entryId,
        analysis.partialHash,
        analysis.sha256,
        analysis.perceptualHash,
        analysis.mediaWidth,
        analysis.mediaHeight,
        analysis.mediaDurationMs,
        analysis.validatedMtime,
        analysis.validatedSizeBytes,
        analysis.validatedInode,
        analysis.analyzedAt,
      ]);
    } finally {
      statement.close();
    }
  }

  @override
  Future<IndexEntryAnalysis?> getAnalysis(int entryId) async {
    final rows = _database.raw.select(
      'SELECT entry_id, partial_hash, sha256, perceptual_hash, media_width, '
      'media_height, media_duration_ms, validated_mtime, '
      'validated_size_bytes, validated_inode, analyzed_at '
      'FROM ${AppDatabaseSchema.indexEntryAnalysisTable} '
      'WHERE entry_id = ?',
      <Object?>[entryId],
    );
    if (rows.isEmpty) {
      return null;
    }
    final row = rows.first;
    return IndexEntryAnalysis(
      entryId: row.columnAt(0)! as int,
      partialHash: row.columnAt(1) as String?,
      sha256: row.columnAt(2) as String?,
      perceptualHash: row.columnAt(3) as String?,
      mediaWidth: row.columnAt(4) as int?,
      mediaHeight: row.columnAt(5) as int?,
      mediaDurationMs: row.columnAt(6) as int?,
      validatedMtime: row.columnAt(7)! as int,
      validatedSizeBytes: row.columnAt(8)! as int,
      validatedInode: row.columnAt(9) as int?,
      analyzedAt: row.columnAt(10)! as int,
    );
  }

  @override
  Future<List<IndexEntry>> findBySha256(String sha256) async {
    final rows = _database.raw.select(
      'SELECT $_entrySelectColumns '
      'FROM ${AppDatabaseSchema.indexEntriesTable} e '
      'JOIN ${AppDatabaseSchema.indexVolumesTable} v ON e.volume_id = v.id '
      'JOIN ${AppDatabaseSchema.indexEntryAnalysisTable} a '
      'ON a.entry_id = e.id '
      'WHERE a.sha256 = ? '
      'ORDER BY e.path ASC',
      <Object?>[sha256],
    );
    return rows.map(_mapEntryRow).toList(growable: false);
  }

  @override
  Future<List<IndexEntry>> findByPartialHash(String partialHash) async {
    final rows = _database.raw.select(
      'SELECT $_entrySelectColumns '
      'FROM ${AppDatabaseSchema.indexEntriesTable} e '
      'JOIN ${AppDatabaseSchema.indexVolumesTable} v ON e.volume_id = v.id '
      'JOIN ${AppDatabaseSchema.indexEntryAnalysisTable} a '
      'ON a.entry_id = e.id '
      'WHERE a.partial_hash = ? '
      'ORDER BY e.path ASC',
      <Object?>[partialHash],
    );
    return rows.map(_mapEntryRow).toList(growable: false);
  }

  List<Object?> _entryArgs(IndexEntry entry) {
    final isHardLinked = entry.linkCount > 1 || entry.isHardLinked;
    return <Object?>[
      entry.volumeId,
      entry.parentId,
      entry.path,
      entry.name,
      entry.entryKind.dbValue,
      entry.category,
      entry.deviceId,
      entry.inode,
      entry.linkCount,
      isHardLinked ? 1 : 0,
      entry.logicalSizeBytes,
      entry.allocatedSizeBytes,
      entry.modifiedAt,
      entry.accessedAt,
      entry.changedAt,
      entry.createdAtFs,
      entry.permissions,
      entry.isHidden ? 1 : 0,
      entry.scanGeneration,
      entry.lastSeenSessionId,
      entry.freshnessState.dbValue,
      entry.indexedAt,
    ];
  }

  List<Object?> _aggregateArgs(IndexDirectoryAggregate aggregate) {
    return <Object?>[
      aggregate.directoryId,
      aggregate.volumeId,
      aggregate.directFileCount,
      aggregate.directDirCount,
      aggregate.recursiveFileCount,
      aggregate.recursiveDirCount,
      aggregate.logicalSizeBytes,
      aggregate.allocatedSizeBytes,
      aggregate.uniqueInodeCount,
      aggregate.categoryBreakdownJson,
      aggregate.scanGeneration,
      aggregate.computedAt,
    ];
  }

  String _buildPrefixCondition(String? rootPathPrefix, List<Object?> args) {
    if (rootPathPrefix == null || rootPathPrefix.isEmpty) {
      return '';
    }
    final normalized = rootPathPrefix.endsWith('/') && rootPathPrefix.length > 1
        ? rootPathPrefix.substring(0, rootPathPrefix.length - 1)
        : rootPathPrefix;
    final slashPrefix = normalized == '/' ? '/' : '$normalized/';
    final escapedSlash = _escapeLikePattern(slashPrefix);
    args.add(normalized);
    args.add('$escapedSlash%');
    return " AND (path = ? OR path LIKE ? ESCAPE '\\')";
  }

  String _escapeLikePattern(String value) {
    return value
        .replaceAll('\\', '\\\\')
        .replaceAll('%', '\\%')
        .replaceAll('_', '\\_');
  }

  String _sortColumn(IndexSortField sortBy) {
    switch (sortBy) {
      case IndexSortField.nameAsc:
        return 'e.name';
      case IndexSortField.logicalSizeDesc:
        return 'e.logical_size_bytes';
      case IndexSortField.allocatedSizeDesc:
        return 'e.allocated_size_bytes';
      case IndexSortField.modifiedAtDesc:
        return 'e.modified_at';
    }
  }

  String _orderByClause(IndexSortField sortBy) {
    switch (sortBy) {
      case IndexSortField.nameAsc:
        return 'e.name ASC, e.id ASC';
      case IndexSortField.logicalSizeDesc:
        return 'e.logical_size_bytes DESC, e.id ASC';
      case IndexSortField.allocatedSizeDesc:
        return 'e.allocated_size_bytes DESC, e.id ASC';
      case IndexSortField.modifiedAtDesc:
        return 'e.modified_at DESC, e.id ASC';
    }
  }

  Object _sortValueFor(IndexEntry entry, IndexSortField sortBy) {
    switch (sortBy) {
      case IndexSortField.nameAsc:
        return entry.name;
      case IndexSortField.logicalSizeDesc:
        return entry.logicalSizeBytes;
      case IndexSortField.allocatedSizeDesc:
        return entry.allocatedSizeBytes;
      case IndexSortField.modifiedAtDesc:
        return entry.modifiedAt;
    }
  }

  IndexEntry _mapEntryRow(Row row) {
    return IndexEntry(
      id: row.columnAt(0)! as int,
      volumeId: row.columnAt(1)! as int,
      parentId: row.columnAt(2) as int?,
      path: row.columnAt(3)! as String,
      name: row.columnAt(4)! as String,
      entryKind: IndexEntryKind.fromDbValue(row.columnAt(5)! as String),
      category: row.columnAt(6)! as String,
      deviceId: row.columnAt(7) as int?,
      inode: row.columnAt(8) as int?,
      linkCount: row.columnAt(9)! as int,
      isHardLinked: (row.columnAt(10)! as int) != 0,
      logicalSizeBytes: row.columnAt(11)! as int,
      allocatedSizeBytes: row.columnAt(12)! as int,
      modifiedAt: row.columnAt(13)! as int,
      accessedAt: row.columnAt(14) as int?,
      changedAt: row.columnAt(15) as int?,
      createdAtFs: row.columnAt(16) as int?,
      permissions: row.columnAt(17) as int?,
      isHidden: (row.columnAt(18)! as int) != 0,
      scanGeneration: row.columnAt(19)! as int,
      lastSeenSessionId: row.columnAt(20) as int?,
      freshnessState: IndexFreshnessState.fromDbValue(
        row.columnAt(21)! as String,
      ),
      indexedAt: row.columnAt(22)! as int,
      isVolumeOnline: (row.columnAt(23)! as int) != 0,
    );
  }

  IndexDirectoryAggregate _mapAggregateRow(Row row) {
    return IndexDirectoryAggregate(
      directoryId: row.columnAt(0)! as int,
      volumeId: row.columnAt(1)! as int,
      directFileCount: row.columnAt(2)! as int,
      directDirCount: row.columnAt(3)! as int,
      recursiveFileCount: row.columnAt(4)! as int,
      recursiveDirCount: row.columnAt(5)! as int,
      logicalSizeBytes: row.columnAt(6)! as int,
      allocatedSizeBytes: row.columnAt(7)! as int,
      uniqueInodeCount: row.columnAt(8)! as int,
      categoryBreakdownJson: row.columnAt(9)! as String,
      scanGeneration: row.columnAt(10)! as int,
      computedAt: row.columnAt(11)! as int,
    );
  }

  @override
  Future<int> remapMountPath(
    int volumeId, {
    required String oldMountPath,
    required String newMountPath,
  }) async {
    final oldRoot = _trimTrailingSlashes(oldMountPath);
    final newRoot = _trimTrailingSlashes(newMountPath);
    if (oldRoot.isEmpty || newRoot.isEmpty || oldRoot == newRoot) {
      return 0;
    }
    final oldPrefixLike = '${_escapeLikePrefix(oldRoot)}/%';
    final prefixLen = oldRoot.length + 1;
    final db = _database.raw;
    db.execute('BEGIN TRANSACTION');
    try {
      db.execute(
        'UPDATE ${AppDatabaseSchema.indexEntriesTable} '
        'SET path = ? || substr(path, ?) '
        "WHERE volume_id = ? AND (path = ? OR path LIKE ? ESCAPE '\\')",
        <Object?>[newRoot, prefixLen, volumeId, oldRoot, oldPrefixLike],
      );
      final updatedCount = db.updatedRows;
      db.execute(
        'UPDATE ${AppDatabaseSchema.indexScanSessionsTable} '
        'SET root_path = ? || substr(root_path, ?) '
        "WHERE volume_id = ? AND (root_path = ? OR root_path LIKE ? ESCAPE '\\')",
        <Object?>[newRoot, prefixLen, volumeId, oldRoot, oldPrefixLike],
      );
      db.execute('COMMIT');
      return updatedCount;
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  static String _trimTrailingSlashes(String path) {
    var result = path.trim();
    while (result.length > 1 && result.endsWith('/')) {
      result = result.substring(0, result.length - 1);
    }
    return result;
  }

  static String _escapeLikePrefix(String input) {
    return input
        .replaceAll(r'\', r'\\')
        .replaceAll('%', r'\%')
        .replaceAll('_', r'\_');
  }
}
