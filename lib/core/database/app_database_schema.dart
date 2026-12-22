/// SQLite schema definitions and table/column constants for Storium.
abstract final class AppDatabaseSchema {
  /// Current SQLite schema version stored in `PRAGMA user_version`.
  static const int currentVersion = 3;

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

  /// Name of the V2 actionable recommendations table.
  static const String recommendationsTable = 'recommendations';

  /// Name of the V2 ignored items table.
  static const String ignoredItemsTable = 'ignored_items';

  /// Name of the V2 daily folder scan snapshots table.
  static const String scanSnapshotsTable = 'scan_snapshots';

  /// Name of the V2 unified file inbox items table.
  static const String inboxItemsTable = 'inbox_items';

  /// Name of the V2 reviewed markers table.
  static const String reviewedMarkersTable = 'reviewed_markers';

  /// Name of the V2 learned filing destination preferences table.
  static const String filingPreferencesTable = 'filing_preferences';

  /// Name of the V2 protected locations table.
  static const String protectedLocationsTable = 'protected_locations';

  /// Name of the V2 favourite folders table.
  static const String favouriteFoldersTable = 'favourite_folders';

  /// Name of the V2 Auto Care settings table.
  static const String autoCareSettingsTable = 'auto_care_settings';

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

  /// DDL statements executed when migrating to schema version 3 (V2 upgrade).
  static const List<String> createV3Statements = <String>[
    '''
    CREATE TABLE $recommendationsTable (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      type TEXT NOT NULL,
      title TEXT NOT NULL DEFAULT '',
      description TEXT NOT NULL DEFAULT '',
      target_path TEXT,
      size_bytes INTEGER NOT NULL DEFAULT 0,
      priority INTEGER NOT NULL DEFAULT 0,
      status TEXT NOT NULL DEFAULT 'active',
      snoozed_until INTEGER,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    )
    ''',
    'CREATE INDEX idx_recommendations_status_priority ON $recommendationsTable (status, priority DESC)',
    'CREATE INDEX idx_recommendations_type ON $recommendationsTable (type)',
    'CREATE INDEX idx_recommendations_snoozed_until ON $recommendationsTable (snoozed_until)',
    '''
    CREATE TABLE $ignoredItemsTable (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      path TEXT NOT NULL,
      item_type TEXT NOT NULL,
      reason TEXT,
      ignored_at INTEGER NOT NULL,
      UNIQUE(path, item_type)
    )
    ''',
    'CREATE INDEX idx_ignored_items_path ON $ignoredItemsTable (path)',
    '''
    CREATE TABLE $scanSnapshotsTable (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      folder_path TEXT NOT NULL,
      snapshot_date TEXT NOT NULL,
      total_bytes INTEGER NOT NULL DEFAULT 0,
      file_count INTEGER NOT NULL DEFAULT 0,
      category_breakdown_json TEXT,
      created_at INTEGER NOT NULL,
      UNIQUE(folder_path, snapshot_date)
    )
    ''',
    'CREATE INDEX idx_scan_snapshots_date ON $scanSnapshotsTable (snapshot_date DESC)',
    'CREATE INDEX idx_scan_snapshots_folder ON $scanSnapshotsTable (folder_path)',
    '''
    CREATE TABLE $inboxItemsTable (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      path TEXT NOT NULL UNIQUE,
      source TEXT NOT NULL,
      name TEXT NOT NULL,
      media_type TEXT NOT NULL,
      size_bytes INTEGER NOT NULL DEFAULT 0,
      modified_at INTEGER NOT NULL,
      detected_at INTEGER NOT NULL,
      review_status TEXT NOT NULL DEFAULT 'pending',
      reviewed_at INTEGER,
      review_action TEXT,
      suggested_destination TEXT
    )
    ''',
    'CREATE INDEX idx_inbox_items_status_detected ON $inboxItemsTable (review_status, detected_at DESC)',
    'CREATE INDEX idx_inbox_items_source ON $inboxItemsTable (source)',
    '''
    CREATE TABLE $reviewedMarkersTable (
      path TEXT PRIMARY KEY,
      marker_type TEXT NOT NULL,
      decision TEXT NOT NULL,
      reviewed_at INTEGER NOT NULL
    )
    ''',
    'CREATE INDEX idx_reviewed_markers_reviewed_at ON $reviewedMarkersTable (reviewed_at DESC)',
    '''
    CREATE TABLE $filingPreferencesTable (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      pattern TEXT NOT NULL,
      pattern_type TEXT NOT NULL DEFAULT 'keyword',
      destination_path TEXT NOT NULL,
      usage_count INTEGER NOT NULL DEFAULT 1,
      last_used_at INTEGER NOT NULL,
      created_at INTEGER NOT NULL,
      UNIQUE(pattern_type, pattern, destination_path)
    )
    ''',
    'CREATE INDEX idx_filing_preferences_lookup ON $filingPreferencesTable (pattern_type, pattern, usage_count DESC)',
    '''
    CREATE TABLE $protectedLocationsTable (
      path TEXT PRIMARY KEY,
      label TEXT NOT NULL DEFAULT '',
      reason TEXT,
      is_system_default INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL
    )
    ''',
    '''
    CREATE TABLE $favouriteFoldersTable (
      path TEXT PRIMARY KEY,
      label TEXT NOT NULL,
      sort_order INTEGER NOT NULL DEFAULT 0,
      date_subfolder_mode TEXT NOT NULL DEFAULT 'none',
      created_at INTEGER NOT NULL
    )
    ''',
    'CREATE INDEX idx_favourite_folders_order ON $favouriteFoldersTable (sort_order ASC)',
    '''
    CREATE TABLE $autoCareSettingsTable (
      key TEXT PRIMARY KEY,
      is_enabled INTEGER NOT NULL DEFAULT 0,
      schedule TEXT NOT NULL DEFAULT 'weekly',
      config_json TEXT NOT NULL DEFAULT '{}',
      last_run_at INTEGER,
      updated_at INTEGER NOT NULL
    )
    ''',
  ];
}
