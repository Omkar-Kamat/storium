import 'package:sqlite3/sqlite3.dart';

import '../app_database.dart';
import '../app_database_schema.dart';
import '../models/filing_preference_entry.dart';

/// Contract for persisting and querying learned filing destination preferences.
abstract interface class FilingPreferencesRepository {
  /// Records or reinforces a filing preference, incrementing `usage_count` when
  /// `(patternType, pattern, destinationPath)` already exists.
  Future<FilingPreferenceEntry> recordUsage(FilingPreferenceEntry preference);

  /// Returns learned destinations matching [pattern] (and optional
  /// [patternType]), ordered by highest `usage_count` first.
  Future<List<FilingPreferenceEntry>> findBestMatches(
    String pattern, {
    String? patternType,
  });

  /// Returns all learned filing preferences ordered by `usage_count` descending.
  Future<List<FilingPreferenceEntry>> getAll();

  /// Updates an existing preference's pattern, type, or destination path.
  Future<FilingPreferenceEntry> update(FilingPreferenceEntry preference);

  /// Deletes the preference with [id].
  Future<void> deleteById(int id);
}

/// SQLite-backed implementation of [FilingPreferencesRepository].
class SqliteFilingPreferencesRepository implements FilingPreferencesRepository {
  /// Creates a repository backed by [database].
  const SqliteFilingPreferencesRepository(this._database);

  final AppDatabase _database;

  @override
  Future<FilingPreferenceEntry> recordUsage(
    FilingPreferenceEntry preference,
  ) async {
    final db = _database.raw;
    final statement = db.prepare(
      'INSERT INTO ${AppDatabaseSchema.filingPreferencesTable} '
      '(pattern, pattern_type, destination_path, usage_count, last_used_at, '
      'created_at) '
      'VALUES (?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(pattern_type, pattern, destination_path) DO UPDATE SET '
      'usage_count = ${AppDatabaseSchema.filingPreferencesTable}.usage_count + excluded.usage_count, '
      'last_used_at = excluded.last_used_at',
    );
    try {
      statement.execute(<Object?>[
        preference.pattern,
        preference.patternType,
        preference.destinationPath,
        preference.usageCount,
        preference.lastUsedAt.toUtc().millisecondsSinceEpoch,
        preference.createdAt.toUtc().millisecondsSinceEpoch,
      ]);
      final rows = db.select(
        'SELECT id, pattern, pattern_type, destination_path, usage_count, '
        'last_used_at, created_at '
        'FROM ${AppDatabaseSchema.filingPreferencesTable} '
        'WHERE pattern_type = ? AND pattern = ? AND destination_path = ?',
        <Object?>[
          preference.patternType,
          preference.pattern,
          preference.destinationPath,
        ],
      );
      return _mapRow(rows.first);
    } finally {
      statement.close();
    }
  }

  @override
  Future<List<FilingPreferenceEntry>> findBestMatches(
    String pattern, {
    String? patternType,
  }) async {
    final rows = patternType == null
        ? _database.raw.select(
            'SELECT id, pattern, pattern_type, destination_path, usage_count, '
            'last_used_at, created_at '
            'FROM ${AppDatabaseSchema.filingPreferencesTable} '
            'WHERE pattern = ? '
            'ORDER BY usage_count DESC, last_used_at DESC',
            <Object?>[pattern],
          )
        : _database.raw.select(
            'SELECT id, pattern, pattern_type, destination_path, usage_count, '
            'last_used_at, created_at '
            'FROM ${AppDatabaseSchema.filingPreferencesTable} '
            'WHERE pattern_type = ? AND pattern = ? '
            'ORDER BY usage_count DESC, last_used_at DESC',
            <Object?>[patternType, pattern],
          );
    return rows.map(_mapRow).toList(growable: false);
  }

  @override
  Future<List<FilingPreferenceEntry>> getAll() async {
    final rows = _database.raw.select(
      'SELECT id, pattern, pattern_type, destination_path, usage_count, '
      'last_used_at, created_at '
      'FROM ${AppDatabaseSchema.filingPreferencesTable} '
      'ORDER BY usage_count DESC, last_used_at DESC',
    );
    return rows.map(_mapRow).toList(growable: false);
  }

  @override
  Future<FilingPreferenceEntry> update(
    FilingPreferenceEntry preference,
  ) async {
    final id = preference.id;
    if (id == null) {
      throw ArgumentError('Cannot update a FilingPreferenceEntry without an id.');
    }
    final statement = _database.raw.prepare(
      'UPDATE ${AppDatabaseSchema.filingPreferencesTable} '
      'SET pattern = ?, pattern_type = ?, destination_path = ?, '
      'usage_count = ?, last_used_at = ? '
      'WHERE id = ?',
    );
    try {
      statement.execute(<Object?>[
        preference.pattern,
        preference.patternType,
        preference.destinationPath,
        preference.usageCount,
        preference.lastUsedAt.toUtc().millisecondsSinceEpoch,
        id,
      ]);
      final rows = _database.raw.select(
        'SELECT id, pattern, pattern_type, destination_path, usage_count, '
        'last_used_at, created_at '
        'FROM ${AppDatabaseSchema.filingPreferencesTable} '
        'WHERE id = ?',
        <Object?>[id],
      );
      if (rows.isEmpty) {
        throw StateError('Filing preference $id was not found after update.');
      }
      return _mapRow(rows.first);
    } finally {
      statement.close();
    }
  }

  @override
  Future<void> deleteById(int id) async {
    final statement = _database.raw.prepare(
      'DELETE FROM ${AppDatabaseSchema.filingPreferencesTable} WHERE id = ?',
    );
    try {
      statement.execute(<Object?>[id]);
    } finally {
      statement.close();
    }
  }

  FilingPreferenceEntry _mapRow(Row row) {
    return FilingPreferenceEntry(
      id: row['id'] as int,
      pattern: row['pattern'] as String,
      patternType: row['pattern_type'] as String,
      destinationPath: row['destination_path'] as String,
      usageCount: row['usage_count'] as int,
      lastUsedAt: DateTime.fromMillisecondsSinceEpoch(
        row['last_used_at'] as int,
        isUtc: true,
      ),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        row['created_at'] as int,
        isUtc: true,
      ),
    );
  }
}
