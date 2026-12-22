import 'package:sqlite3/sqlite3.dart';

import '../app_database.dart';
import '../app_database_schema.dart';
import '../models/favourite_folder_entry.dart';

/// Contract for persisting and querying favourite filing folders.
abstract interface class FavouriteFoldersRepository {
  /// Inserts or updates a favourite [folder].
  Future<void> upsert(FavouriteFolderEntry folder);

  /// Returns all favourite folders ordered by `sort_order` ascending.
  Future<List<FavouriteFolderEntry>> getAll();

  /// Removes a favourite folder by [path].
  Future<void> remove(String path);
}

/// SQLite-backed implementation of [FavouriteFoldersRepository].
class SqliteFavouriteFoldersRepository implements FavouriteFoldersRepository {
  /// Creates a repository backed by [database].
  const SqliteFavouriteFoldersRepository(this._database);

  final AppDatabase _database;

  @override
  Future<void> upsert(FavouriteFolderEntry folder) async {
    final statement = _database.raw.prepare(
      'INSERT INTO ${AppDatabaseSchema.favouriteFoldersTable} '
      '(path, label, sort_order, date_subfolder_mode, created_at) '
      'VALUES (?, ?, ?, ?, ?) '
      'ON CONFLICT(path) DO UPDATE SET '
      'label = excluded.label, '
      'sort_order = excluded.sort_order, '
      'date_subfolder_mode = excluded.date_subfolder_mode',
    );
    try {
      statement.execute(<Object?>[
        folder.path,
        folder.label,
        folder.sortOrder,
        folder.dateSubfolderMode,
        folder.createdAt.toUtc().millisecondsSinceEpoch,
      ]);
    } finally {
      statement.close();
    }
  }

  @override
  Future<List<FavouriteFolderEntry>> getAll() async {
    final rows = _database.raw.select(
      'SELECT path, label, sort_order, date_subfolder_mode, created_at '
      'FROM ${AppDatabaseSchema.favouriteFoldersTable} '
      'ORDER BY sort_order ASC, label ASC',
    );
    return rows.map(_mapRow).toList(growable: false);
  }

  @override
  Future<void> remove(String path) async {
    final statement = _database.raw.prepare(
      'DELETE FROM ${AppDatabaseSchema.favouriteFoldersTable} WHERE path = ?',
    );
    try {
      statement.execute(<Object?>[path]);
    } finally {
      statement.close();
    }
  }

  FavouriteFolderEntry _mapRow(Row row) {
    return FavouriteFolderEntry(
      path: row['path'] as String,
      label: row['label'] as String,
      sortOrder: row['sort_order'] as int,
      dateSubfolderMode: row['date_subfolder_mode'] as String,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        row['created_at'] as int,
        isUtc: true,
      ),
    );
  }
}
