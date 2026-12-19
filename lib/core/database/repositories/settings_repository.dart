import 'package:sqlite3/sqlite3.dart';

import '../app_database.dart';
import '../app_database_schema.dart';
import '../models/setting_entry.dart';

/// Contract for persisting raw key-value application settings.
abstract interface class SettingsRepository {
  /// Fetches a setting by [key], or `null` if not present.
  Future<SettingEntry?> getByKey(String key);

  /// Returns all stored settings ordered by key.
  Future<List<SettingEntry>> getAll();

  /// Inserts or replaces [entry].
  Future<void> upsert(SettingEntry entry);

  /// Removes the setting with [key].
  Future<void> deleteByKey(String key);
}

/// SQLite-backed implementation of [SettingsRepository].
class SqliteSettingsRepository implements SettingsRepository {
  /// Creates a repository backed by [database].
  const SqliteSettingsRepository(this._database);

  final AppDatabase _database;

  @override
  Future<SettingEntry?> getByKey(String key) async {
    final rows = _database.raw.select(
      'SELECT key, value, value_type, updated_at '
      'FROM ${AppDatabaseSchema.settingsTable} WHERE key = ?',
      <Object?>[key],
    );
    if (rows.isEmpty) {
      return null;
    }
    return _mapRow(rows.first);
  }

  @override
  Future<List<SettingEntry>> getAll() async {
    final rows = _database.raw.select(
      'SELECT key, value, value_type, updated_at '
      'FROM ${AppDatabaseSchema.settingsTable} ORDER BY key ASC',
    );
    return rows.map(_mapRow).toList(growable: false);
  }

  @override
  Future<void> upsert(SettingEntry entry) async {
    final statement = _database.raw.prepare(
      'INSERT INTO ${AppDatabaseSchema.settingsTable} '
      '(key, value, value_type, updated_at) '
      'VALUES (?, ?, ?, ?) '
      'ON CONFLICT(key) DO UPDATE SET '
      'value = excluded.value, '
      'value_type = excluded.value_type, '
      'updated_at = excluded.updated_at',
    );
    try {
      statement.execute(<Object?>[
        entry.key,
        entry.value,
        entry.valueType.storageValue,
        entry.updatedAt.toUtc().millisecondsSinceEpoch,
      ]);
    } finally {
      statement.close();
    }
  }

  @override
  Future<void> deleteByKey(String key) async {
    final statement = _database.raw.prepare(
      'DELETE FROM ${AppDatabaseSchema.settingsTable} WHERE key = ?',
    );
    try {
      statement.execute(<Object?>[key]);
    } finally {
      statement.close();
    }
  }

  SettingEntry _mapRow(Row row) {
    return SettingEntry(
      key: row['key'] as String,
      value: row['value'] as String,
      valueType: SettingValueType.fromStorage(row['value_type'] as String),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        row['updated_at'] as int,
        isUtc: true,
      ),
    );
  }
}
