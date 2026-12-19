/// SQLite schema definitions and table/column constants for Storium.
abstract final class AppDatabaseSchema {
  /// Current SQLite schema version stored in `PRAGMA user_version`.
  static const int currentVersion = 2;

  /// Name of the action log table.
  static const String actionLogTable = 'action_log';

  /// Name of the recoverable trash index table.
  static const String trashIndexTable = 'trash_index';

  /// Name of the automation/sorting rules table.
  static const String rulesTable = 'rules';

  /// Name of the application settings key-value table.
  static const String settingsTable = 'settings';

  /// Name of the file scan cache table.
  static const String scanCacheTable = 'scan_cache';

  /// Name of the media review library index table.
  static const String mediaIndexTable = 'media_index';

  /// DDL statements executed when initializing schema version 1.
  static const List<String> createV1Statements = <String>[
    '''
    CREATE TABLE $actionLogTable (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      action_type TEXT NOT NULL,
      target_path TEXT NOT NULL,
      destination_path TEXT,
      undo_data TEXT NOT NULL,
      status TEXT NOT NULL DEFAULT 'applied',
      created_at INTEGER NOT NULL,
      undone_at INTEGER
    )
    ''',
    'CREATE INDEX idx_action_log_created_at ON $actionLogTable (created_at DESC)',
    'CREATE INDEX idx_action_log_status ON $actionLogTable (status)',
    'CREATE INDEX idx_action_log_target_path ON $actionLogTable (target_path)',
    '''
    CREATE TABLE $trashIndexTable (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      original_path TEXT NOT NULL,
      holding_path TEXT NOT NULL UNIQUE,
      size_bytes INTEGER NOT NULL DEFAULT 0,
      deleted_at INTEGER NOT NULL,
      expires_at INTEGER NOT NULL,
      restored_at INTEGER,
      action_log_id INTEGER REFERENCES $actionLogTable(id) ON DELETE SET NULL
    )
    ''',
    'CREATE INDEX idx_trash_index_expires_at ON $trashIndexTable (expires_at)',
    'CREATE INDEX idx_trash_index_original_path ON $trashIndexTable (original_path)',
    '''
    CREATE TABLE $rulesTable (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
      rule_type TEXT NOT NULL,
      pattern TEXT NOT NULL,
      action TEXT NOT NULL,
      destination TEXT,
      is_enabled INTEGER NOT NULL DEFAULT 1,
      priority INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    )
    ''',
    'CREATE INDEX idx_rules_enabled_priority ON $rulesTable (is_enabled, priority)',
    '''
    CREATE TABLE $settingsTable (
      key TEXT PRIMARY KEY,
      value TEXT NOT NULL,
      value_type TEXT NOT NULL,
      updated_at INTEGER NOT NULL
    )
    ''',
    '''
    CREATE TABLE $scanCacheTable (
      path TEXT PRIMARY KEY,
      size_bytes INTEGER NOT NULL,
      modified_at INTEGER NOT NULL,
      category TEXT NOT NULL,
      sha256 TEXT,
      scanned_at INTEGER NOT NULL
    )
    ''',
    'CREATE INDEX idx_scan_cache_category ON $scanCacheTable (category)',
    'CREATE INDEX idx_scan_cache_sha256 ON $scanCacheTable (sha256)',
    'CREATE INDEX idx_scan_cache_scanned_at ON $scanCacheTable (scanned_at DESC)',
  ];

  /// DDL statements executed when migrating to schema version 2.
  static const List<String> createV2Statements = <String>[
    '''
    CREATE TABLE $mediaIndexTable (
      path TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      folder TEXT NOT NULL,
      media_type TEXT NOT NULL,
      size_bytes INTEGER NOT NULL,
      modified_at INTEGER NOT NULL,
      date_taken INTEGER NOT NULL,
      duration_ms INTEGER,
      width INTEGER,
      height INTEGER,
      thumbnail_path TEXT,
      preview_clip_path TEXT,
      indexed_at INTEGER NOT NULL
    )
    ''',
    'CREATE INDEX idx_media_index_type ON $mediaIndexTable (media_type)',
    'CREATE INDEX idx_media_index_date_taken ON $mediaIndexTable (date_taken DESC)',
    'CREATE INDEX idx_media_index_folder ON $mediaIndexTable (folder)',
  ];
}
