import 'package:sqlite3/sqlite3.dart';

import '../app_database.dart';
import '../app_database_schema.dart';
import '../models/auto_care_setting_entry.dart';

/// Contract for persisting and querying V2 Auto Care settings.
abstract interface class AutoCareSettingsRepository {
  /// Inserts or updates an Auto Care [setting].
  Future<void> upsert(AutoCareSettingEntry setting);

  /// Fetches the Auto Care setting for [key], or `null` if not configured.
  Future<AutoCareSettingEntry?> getByKey(String key);

  /// Returns all Auto Care settings ordered by key ascending.
  Future<List<AutoCareSettingEntry>> getAll();

  /// Removes the Auto Care setting for [key].
  Future<void> remove(String key);
}

/// SQLite-backed implementation of [AutoCareSettingsRepository].
class SqliteAutoCareSettingsRepository implements AutoCareSettingsRepository {
  /// Creates a repository backed by [database].
  const SqliteAutoCareSettingsRepository(this._database);

  final AppDatabase _database;

  @override
  Future<void> upsert(AutoCareSettingEntry setting) async {
    final statement = _database.raw.prepare(
      'INSERT INTO ${AppDatabaseSchema.autoCareSettingsTable} '
      '(key, is_enabled, schedule, config_json, last_run_at, updated_at) '
      'VALUES (?, ?, ?, ?, ?, ?) '
      'ON CONFLICT(key) DO UPDATE SET '
      'is_enabled = excluded.is_enabled, '
      'schedule = excluded.schedule, '
      'config_json = excluded.config_json, '
      'last_run_at = excluded.last_run_at, '
      'updated_at = excluded.updated_at',
    );
    try {
      statement.execute(<Object?>[
        setting.key,
        setting.isEnabled ? 1 : 0,
        setting.schedule,
        setting.configJson,
        setting.lastRunAt?.toUtc().millisecondsSinceEpoch,
        setting.updatedAt.toUtc().millisecondsSinceEpoch,
      ]);
    } finally {
      statement.close();
    }
  }

  @override
  Future<AutoCareSettingEntry?> getByKey(String key) async {
    final rows = _database.raw.select(
      'SELECT key, is_enabled, schedule, config_json, last_run_at, updated_at '
      'FROM ${AppDatabaseSchema.autoCareSettingsTable} WHERE key = ?',
      <Object?>[key],
    );
    if (rows.isEmpty) {
      return null;
    }
    return _mapRow(rows.first);
  }

  @override
  Future<List<AutoCareSettingEntry>> getAll() async {
    final rows = _database.raw.select(
      'SELECT key, is_enabled, schedule, config_json, last_run_at, updated_at '
      'FROM ${AppDatabaseSchema.autoCareSettingsTable} '
      'ORDER BY key ASC',
    );
    return rows.map(_mapRow).toList(growable: false);
  }

  @override
  Future<void> remove(String key) async {
    final statement = _database.raw.prepare(
      'DELETE FROM ${AppDatabaseSchema.autoCareSettingsTable} WHERE key = ?',
    );
    try {
      statement.execute(<Object?>[key]);
    } finally {
      statement.close();
    }
  }

  AutoCareSettingEntry _mapRow(Row row) {
    final lastRunRaw = row['last_run_at'] as int?;
    return AutoCareSettingEntry(
      key: row['key'] as String,
      isEnabled: (row['is_enabled'] as int) == 1,
      schedule: row['schedule'] as String,
      configJson: row['config_json'] as String,
      lastRunAt: lastRunRaw == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(lastRunRaw, isUtc: true),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        row['updated_at'] as int,
        isUtc: true,
      ),
    );
  }
}
