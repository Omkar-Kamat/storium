import 'package:sqlite3/sqlite3.dart';

import '../app_database.dart';
import '../app_database_schema.dart';
import '../models/rule_entry.dart';

/// Contract for persisting and querying automation/sorting rules.
abstract interface class RulesRepository {
  /// Inserts a new [rule] and returns it with its assigned database ID.
  Future<RuleEntry> insert(RuleEntry rule);

  /// Fetches a rule by [id], or `null` if not found.
  Future<RuleEntry?> getById(int id);

  /// Returns all rules ordered by priority ascending, optionally only enabled.
  Future<List<RuleEntry>> getAll({bool onlyEnabled = false});

  /// Updates an existing [rule] (requires non-null [RuleEntry.id]).
  Future<void> update(RuleEntry rule);

  /// Enables or disables the rule with [id].
  Future<void> setEnabled(
    int id, {
    required bool isEnabled,
    DateTime? updatedAt,
  });

  /// Deletes the rule with [id].
  Future<void> deleteById(int id);
}

/// SQLite-backed implementation of [RulesRepository].
class SqliteRulesRepository implements RulesRepository {
  /// Creates a repository backed by [database].
  const SqliteRulesRepository(this._database);

  final AppDatabase _database;

  @override
  Future<RuleEntry> insert(RuleEntry rule) async {
    final db = _database.raw;
    final statement = db.prepare(
      'INSERT INTO ${AppDatabaseSchema.rulesTable} '
      '(name, rule_type, pattern, action, destination, is_enabled, priority, '
      'created_at, updated_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
    );
    try {
      statement.execute(<Object?>[
        rule.name,
        rule.ruleType,
        rule.pattern,
        rule.action,
        rule.destination,
        rule.isEnabled ? 1 : 0,
        rule.priority,
        rule.createdAt.toUtc().millisecondsSinceEpoch,
        rule.updatedAt.toUtc().millisecondsSinceEpoch,
      ]);
      return rule.copyWith(id: db.lastInsertRowId);
    } finally {
      statement.close();
    }
  }

  @override
  Future<RuleEntry?> getById(int id) async {
    final rows = _database.raw.select(
      'SELECT id, name, rule_type, pattern, action, destination, is_enabled, '
      'priority, created_at, updated_at '
      'FROM ${AppDatabaseSchema.rulesTable} WHERE id = ?',
      <Object?>[id],
    );
    if (rows.isEmpty) {
      return null;
    }
    return _mapRow(rows.first);
  }

  @override
  Future<List<RuleEntry>> getAll({bool onlyEnabled = false}) async {
    final whereClause = onlyEnabled ? 'WHERE is_enabled = 1 ' : '';
    final rows = _database.raw.select(
      'SELECT id, name, rule_type, pattern, action, destination, is_enabled, '
      'priority, created_at, updated_at '
      'FROM ${AppDatabaseSchema.rulesTable} '
      '$whereClause'
      'ORDER BY priority ASC, id ASC',
    );
    return rows.map(_mapRow).toList(growable: false);
  }

  @override
  Future<void> update(RuleEntry rule) async {
    final id = rule.id;
    if (id == null) {
      throw ArgumentError.notNull('rule.id');
    }
    final statement = _database.raw.prepare(
      'UPDATE ${AppDatabaseSchema.rulesTable} '
      'SET name = ?, rule_type = ?, pattern = ?, action = ?, destination = ?, '
      'is_enabled = ?, priority = ?, updated_at = ? '
      'WHERE id = ?',
    );
    try {
      statement.execute(<Object?>[
        rule.name,
        rule.ruleType,
        rule.pattern,
        rule.action,
        rule.destination,
        rule.isEnabled ? 1 : 0,
        rule.priority,
        rule.updatedAt.toUtc().millisecondsSinceEpoch,
        id,
      ]);
    } finally {
      statement.close();
    }
  }

  @override
  Future<void> setEnabled(
    int id, {
    required bool isEnabled,
    DateTime? updatedAt,
  }) async {
    final timestamp = (updatedAt ?? DateTime.now().toUtc())
        .toUtc()
        .millisecondsSinceEpoch;
    final statement = _database.raw.prepare(
      'UPDATE ${AppDatabaseSchema.rulesTable} '
      'SET is_enabled = ?, updated_at = ? WHERE id = ?',
    );
    try {
      statement.execute(<Object?>[isEnabled ? 1 : 0, timestamp, id]);
    } finally {
      statement.close();
    }
  }

  @override
  Future<void> deleteById(int id) async {
    final statement = _database.raw.prepare(
      'DELETE FROM ${AppDatabaseSchema.rulesTable} WHERE id = ?',
    );
    try {
      statement.execute(<Object?>[id]);
    } finally {
      statement.close();
    }
  }

  RuleEntry _mapRow(Row row) {
    return RuleEntry(
      id: row['id'] as int,
      name: row['name'] as String,
      ruleType: row['rule_type'] as String,
      pattern: row['pattern'] as String,
      action: row['action'] as String,
      destination: row['destination'] as String?,
      isEnabled: (row['is_enabled'] as int) != 0,
      priority: row['priority'] as int,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        row['created_at'] as int,
        isUtc: true,
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        row['updated_at'] as int,
        isUtc: true,
      ),
    );
  }
}
