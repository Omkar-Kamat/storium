/// SQLite schema definitions and table/column constants for Storium.
abstract final class AppDatabaseSchema {
  /// Current SQLite schema version stored in `PRAGMA user_version`.
  static const int currentVersion = 8;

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

  /// Name of the V3 unified index volumes table.
  static const String indexVolumesTable = 'index_volumes';

  /// Name of the V3 unified index scan sessions and generations table.
  static const String indexScanSessionsTable = 'index_scan_sessions';

  /// Name of the V3 unified index files and directories table.
  static const String indexEntriesTable = 'index_entries';

  /// Name of the V3 FTS5 full-text search virtual table for filenames and paths (IDX-08).
  static const String indexEntriesFtsTable = 'index_entries_fts';

  /// Name of the V3 unified index directory aggregates table.
  static const String indexDirectoryAggregatesTable =
      'index_directory_aggregates';

  /// Name of the V3 unified index entry fingerprints/analysis table.
  static const String indexEntryAnalysisTable = 'index_entry_analysis';

  /// Name of the V3 durable operation pipeline journal table.
  static const String operationJournalsTable = 'operation_journals';

  /// Name of the V3 durable operation pipeline step journal table.
  static const String operationJournalStepsTable = 'operation_journal_steps';

  /// Name of the V3 compact historical storage snapshots table.
  static const String storageSnapshotsTable = 'storage_snapshots';

  /// Name of the V3 compact snapshot file-level detail table.
  static const String storageSnapshotFilesTable = 'storage_snapshot_files';

  /// Name of the V3 persistent external-drive profiles table (DRV-01, DRV-02).
  static const String driveProfilesTable = 'drive_profiles';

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

  /// DDL statements executed when migrating to schema version 4 (V3 shared index).
  static const List<String> createV4Statements = <String>[
    '''
    CREATE TABLE $indexVolumesTable (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      volume_key TEXT NOT NULL UNIQUE,
      device_id INTEGER,
      mount_path TEXT NOT NULL,
      label TEXT NOT NULL DEFAULT '',
      filesystem_type TEXT NOT NULL DEFAULT '',
      is_removable INTEGER NOT NULL DEFAULT 0,
      is_online INTEGER NOT NULL DEFAULT 1,
      total_bytes INTEGER,
      available_bytes INTEGER,
      supports_hard_links INTEGER NOT NULL DEFAULT 1,
      supports_allocated_size INTEGER NOT NULL DEFAULT 1,
      last_seen_at INTEGER NOT NULL,
      last_scanned_at INTEGER,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    )
    ''',
    'CREATE INDEX idx_index_volumes_online ON $indexVolumesTable (is_online, mount_path)',
    'CREATE INDEX idx_index_volumes_mount_path ON $indexVolumesTable (mount_path)',
    '''
    CREATE TABLE $indexScanSessionsTable (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      volume_id INTEGER NOT NULL REFERENCES $indexVolumesTable(id) ON DELETE CASCADE,
      root_path TEXT NOT NULL,
      generation INTEGER NOT NULL,
      scan_kind TEXT NOT NULL DEFAULT 'full',
      status TEXT NOT NULL DEFAULT 'running',
      started_at INTEGER NOT NULL,
      completed_at INTEGER,
      last_checkpoint_at INTEGER,
      checkpoint_cursor TEXT,
      files_discovered INTEGER NOT NULL DEFAULT 0,
      dirs_discovered INTEGER NOT NULL DEFAULT 0,
      logical_bytes INTEGER NOT NULL DEFAULT 0,
      allocated_bytes INTEGER NOT NULL DEFAULT 0,
      error_count INTEGER NOT NULL DEFAULT 0,
      skipped_count INTEGER NOT NULL DEFAULT 0,
      is_stale INTEGER NOT NULL DEFAULT 0,
      error_message TEXT
    )
    ''',
    'CREATE INDEX idx_index_scan_sessions_volume_gen ON $indexScanSessionsTable (volume_id, generation DESC)',
    'CREATE INDEX idx_index_scan_sessions_status ON $indexScanSessionsTable (status, started_at DESC)',
    'CREATE INDEX idx_index_scan_sessions_root ON $indexScanSessionsTable (root_path, generation DESC)',
    '''
    CREATE TABLE $indexEntriesTable (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      volume_id INTEGER NOT NULL REFERENCES $indexVolumesTable(id) ON DELETE CASCADE,
      parent_id INTEGER REFERENCES $indexEntriesTable(id) ON DELETE CASCADE,
      path TEXT NOT NULL UNIQUE,
      name TEXT NOT NULL,
      entry_kind TEXT NOT NULL,
      category TEXT NOT NULL DEFAULT 'other',
      device_id INTEGER,
      inode INTEGER,
      link_count INTEGER NOT NULL DEFAULT 1,
      is_hard_linked INTEGER NOT NULL DEFAULT 0,
      logical_size_bytes INTEGER NOT NULL DEFAULT 0,
      allocated_size_bytes INTEGER NOT NULL DEFAULT 0,
      modified_at INTEGER NOT NULL,
      accessed_at INTEGER,
      changed_at INTEGER,
      created_at_fs INTEGER,
      permissions INTEGER,
      is_hidden INTEGER NOT NULL DEFAULT 0,
      scan_generation INTEGER NOT NULL DEFAULT 0,
      last_seen_session_id INTEGER REFERENCES $indexScanSessionsTable(id) ON DELETE SET NULL,
      freshness_state TEXT NOT NULL DEFAULT 'fresh',
      indexed_at INTEGER NOT NULL
    )
    ''',
    'CREATE INDEX idx_index_entries_parent_name ON $indexEntriesTable (parent_id, name ASC, id ASC)',
    'CREATE INDEX idx_index_entries_parent_size ON $indexEntriesTable (parent_id, logical_size_bytes DESC, id ASC)',
    'CREATE INDEX idx_index_entries_parent_alloc ON $indexEntriesTable (parent_id, allocated_size_bytes DESC, id ASC)',
    'CREATE INDEX idx_index_entries_parent_mtime ON $indexEntriesTable (parent_id, modified_at DESC, id ASC)',
    'CREATE INDEX idx_index_entries_volume_inode ON $indexEntriesTable (volume_id, device_id, inode)',
    'CREATE INDEX idx_index_entries_category_size ON $indexEntriesTable (category, logical_size_bytes DESC, id ASC)',
    'CREATE INDEX idx_index_entries_volume_gen ON $indexEntriesTable (volume_id, scan_generation)',
    'CREATE INDEX idx_index_entries_name ON $indexEntriesTable (name COLLATE NOCASE)',
    '''
    CREATE TABLE $indexDirectoryAggregatesTable (
      directory_id INTEGER PRIMARY KEY REFERENCES $indexEntriesTable(id) ON DELETE CASCADE,
      volume_id INTEGER NOT NULL REFERENCES $indexVolumesTable(id) ON DELETE CASCADE,
      direct_file_count INTEGER NOT NULL DEFAULT 0,
      direct_dir_count INTEGER NOT NULL DEFAULT 0,
      recursive_file_count INTEGER NOT NULL DEFAULT 0,
      recursive_dir_count INTEGER NOT NULL DEFAULT 0,
      logical_size_bytes INTEGER NOT NULL DEFAULT 0,
      allocated_size_bytes INTEGER NOT NULL DEFAULT 0,
      unique_inode_count INTEGER NOT NULL DEFAULT 0,
      category_breakdown_json TEXT NOT NULL DEFAULT '{}',
      scan_generation INTEGER NOT NULL DEFAULT 0,
      computed_at INTEGER NOT NULL
    )
    ''',
    'CREATE INDEX idx_index_dir_agg_volume_size ON $indexDirectoryAggregatesTable (volume_id, logical_size_bytes DESC)',
    '''
    CREATE TABLE $indexEntryAnalysisTable (
      entry_id INTEGER PRIMARY KEY REFERENCES $indexEntriesTable(id) ON DELETE CASCADE,
      partial_hash TEXT,
      sha256 TEXT,
      perceptual_hash TEXT,
      media_width INTEGER,
      media_height INTEGER,
      media_duration_ms INTEGER,
      validated_mtime INTEGER NOT NULL,
      validated_size_bytes INTEGER NOT NULL,
      validated_inode INTEGER,
      analyzed_at INTEGER NOT NULL
    )
    ''',
    'CREATE INDEX idx_index_analysis_sha256 ON $indexEntryAnalysisTable (sha256)',
    'CREATE INDEX idx_index_analysis_partial_hash ON $indexEntryAnalysisTable (partial_hash)',
    'CREATE INDEX idx_index_analysis_phash ON $indexEntryAnalysisTable (perceptual_hash)',
  ];

  /// DDL statements executed when upgrading to schema version 5.
  static const List<String> createV5Statements = <String>[
    '''
    CREATE TABLE $operationJournalsTable (
      id TEXT PRIMARY KEY,
      plan_version INTEGER NOT NULL DEFAULT 1,
      kind TEXT NOT NULL,
      entry_point TEXT NOT NULL,
      status TEXT NOT NULL,
      supports_undo INTEGER NOT NULL DEFAULT 1,
      undo_limitation_reason TEXT,
      approval_granted INTEGER NOT NULL DEFAULT 0,
      approval_summary TEXT,
      total_steps INTEGER NOT NULL DEFAULT 0,
      completed_steps INTEGER NOT NULL DEFAULT 0,
      failed_steps INTEGER NOT NULL DEFAULT 0,
      skipped_steps INTEGER NOT NULL DEFAULT 0,
      potential_savings_bytes INTEGER NOT NULL DEFAULT 0,
      held_in_recovery_bytes INTEGER NOT NULL DEFAULT 0,
      actually_reclaimed_bytes INTEGER NOT NULL DEFAULT 0,
      error_message TEXT,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      completed_at INTEGER
    )
    ''',
    'CREATE INDEX idx_op_journals_status ON $operationJournalsTable (status, updated_at DESC)',
    'CREATE INDEX idx_op_journals_created ON $operationJournalsTable (created_at DESC)',
    '''
    CREATE TABLE $operationJournalStepsTable (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      operation_id TEXT NOT NULL REFERENCES $operationJournalsTable(id) ON DELETE CASCADE,
      step_index INTEGER NOT NULL,
      step_kind TEXT NOT NULL,
      source_path TEXT NOT NULL,
      destination_path TEXT,
      staging_path TEXT,
      actual_destination_path TEXT,
      expected_size_bytes INTEGER,
      expected_modified_ms INTEGER,
      expected_device_id INTEGER,
      expected_inode INTEGER,
      expected_changed_ms INTEGER,
      verified_sha256 TEXT,
      bytes_processed INTEGER NOT NULL DEFAULT 0,
      is_cross_device INTEGER NOT NULL DEFAULT 0,
      is_reversible INTEGER NOT NULL DEFAULT 1,
      status TEXT NOT NULL,
      action_log_id INTEGER REFERENCES $actionLogTable(id) ON DELETE SET NULL,
      trash_index_id INTEGER REFERENCES $trashIndexTable(id) ON DELETE SET NULL,
      failure_code TEXT,
      error_message TEXT,
      updated_at INTEGER NOT NULL,
      UNIQUE(operation_id, step_index)
    )
    ''',
    'CREATE INDEX idx_op_steps_operation ON $operationJournalStepsTable (operation_id, step_index ASC)',
    'CREATE INDEX idx_op_steps_status ON $operationJournalStepsTable (operation_id, status)',
  ];

  /// DDL statements executed when upgrading to schema version 6 (SNP-01..06).
  static const List<String> createV6Statements = <String>[
    '''
    CREATE TABLE $storageSnapshotsTable (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      snapshot_key TEXT NOT NULL UNIQUE,
      volume_key TEXT NOT NULL,
      volume_label TEXT NOT NULL DEFAULT '',
      root_path TEXT NOT NULL,
      snapshot_date TEXT NOT NULL,
      captured_at INTEGER NOT NULL,
      total_bytes INTEGER NOT NULL DEFAULT 0,
      allocated_bytes INTEGER NOT NULL DEFAULT 0,
      file_count INTEGER NOT NULL DEFAULT 0,
      dir_count INTEGER NOT NULL DEFAULT 0,
      skipped_count INTEGER NOT NULL DEFAULT 0,
      is_stale INTEGER NOT NULL DEFAULT 0,
      detail_level TEXT NOT NULL DEFAULT 'detailed',
      category_breakdown_json TEXT NOT NULL DEFAULT '{}',
      folder_breakdown_json TEXT NOT NULL DEFAULT '[]'
    )
    ''',
    'CREATE INDEX idx_storage_snapshots_volume_time ON $storageSnapshotsTable (volume_key, captured_at DESC)',
    'CREATE INDEX idx_storage_snapshots_date ON $storageSnapshotsTable (snapshot_date DESC, captured_at DESC)',
    'CREATE INDEX idx_storage_snapshots_detail ON $storageSnapshotsTable (detail_level, captured_at)',
    '''
    CREATE TABLE $storageSnapshotFilesTable (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      snapshot_id INTEGER NOT NULL REFERENCES $storageSnapshotsTable(id) ON DELETE CASCADE,
      path TEXT NOT NULL,
      name TEXT NOT NULL,
      parent_path TEXT NOT NULL,
      category TEXT NOT NULL DEFAULT 'other',
      size_bytes INTEGER NOT NULL DEFAULT 0,
      modified_at INTEGER NOT NULL DEFAULT 0,
      UNIQUE(snapshot_id, path)
    )
    ''',
    'CREATE INDEX idx_storage_snapshot_files_snap_size ON $storageSnapshotFilesTable (snapshot_id, size_bytes DESC)',
    'CREATE INDEX idx_storage_snapshot_files_snap_path ON $storageSnapshotFilesTable (snapshot_id, path)',
  ];

  /// DDL statements executed when upgrading to schema version 7 (IDX-08).
  ///
  /// Indexes filenames, paths, and semantic categories only — never document
  /// text contents or embeddings.
  static const List<String> createV7Statements = <String>[
    '''
    CREATE VIRTUAL TABLE $indexEntriesFtsTable USING fts5(
      name,
      path,
      category,
      content='$indexEntriesTable',
      content_rowid='id',
      tokenize='unicode61 remove_diacritics 2'
    )
    ''',
    '''
    CREATE TRIGGER trg_index_entries_ai AFTER INSERT ON $indexEntriesTable BEGIN
      INSERT INTO $indexEntriesFtsTable(rowid, name, path, category)
      VALUES (new.id, new.name, new.path, new.category);
    END
    ''',
    '''
    CREATE TRIGGER trg_index_entries_ad AFTER DELETE ON $indexEntriesTable BEGIN
      INSERT INTO $indexEntriesFtsTable($indexEntriesFtsTable, rowid, name, path, category)
      VALUES ('delete', old.id, old.name, old.path, old.category);
    END
    ''',
    '''
    CREATE TRIGGER trg_index_entries_au AFTER UPDATE ON $indexEntriesTable BEGIN
      INSERT INTO $indexEntriesFtsTable($indexEntriesFtsTable, rowid, name, path, category)
      VALUES ('delete', old.id, old.name, old.path, old.category);
      INSERT INTO $indexEntriesFtsTable(rowid, name, path, category)
      VALUES (new.id, new.name, new.path, new.category);
    END
    ''',
    '''
    INSERT INTO $indexEntriesFtsTable(rowid, name, path, category)
    SELECT id, name, path, category FROM $indexEntriesTable
    ''',
  ];

  /// DDL statements executed when upgrading to schema version 8 (DRV-01, DRV-02).
  static const List<String> createV8Statements = <String>[
    '''
    CREATE TABLE $driveProfilesTable (
      volume_key TEXT PRIMARY KEY,
      volume_id INTEGER REFERENCES $indexVolumesTable(id) ON DELETE CASCADE,
      fs_uuid TEXT,
      part_uuid TEXT,
      hardware_serial TEXT,
      wwn TEXT,
      model TEXT,
      vendor TEXT,
      display_name TEXT NOT NULL DEFAULT '',
      filesystem_type TEXT NOT NULL DEFAULT '',
      total_bytes INTEGER NOT NULL DEFAULT 0,
      auto_scan_on_connect INTEGER NOT NULL DEFAULT 1,
      include_hidden INTEGER NOT NULL DEFAULT 0,
      max_depth INTEGER,
      excluded_paths_json TEXT NOT NULL DEFAULT '[]',
      resource_profile TEXT NOT NULL DEFAULT 'balanced',
      last_mount_path TEXT,
      last_reconciled_at INTEGER,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    )
    ''',
    'CREATE INDEX idx_drive_profiles_volume_id ON $driveProfilesTable (volume_id)',
    'CREATE INDEX idx_drive_profiles_fs_uuid ON $driveProfilesTable (fs_uuid)',
  ];
}
