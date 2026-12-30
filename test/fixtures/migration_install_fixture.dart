import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';
import 'package:storage_keeper/core/database/app_data_path_resolver.dart';
import 'package:storage_keeper/core/database/app_database_schema.dart';

/// Isolated XDG directory layout representing a seeded V1 or V2 installation
/// for migration testing.
class SeededInstallFixture {
  /// Creates a [SeededInstallFixture].
  const SeededInstallFixture({
    required this.rootDir,
    required this.homeDir,
    required this.xdgDataHome,
    required this.xdgCacheHome,
    required this.xdgConfigHome,
    required this.dbPath,
    required this.holdingDir,
    required this.trashFilesDir,
    required this.trashInfoDir,
    required this.mediaThumbsDir,
    required this.systemdUserDir,
    required this.nautilusScriptPath,
    required this.folderDesktopEntryPath,
    required this.settingsBundlePath,
  });

  /// Root temporary directory containing the isolated fixture.
  final String rootDir;

  /// Simulated `$HOME` directory.
  final String homeDir;

  /// Simulated `$XDG_DATA_HOME` directory.
  final String xdgDataHome;

  /// Simulated `$XDG_CACHE_HOME` directory.
  final String xdgCacheHome;

  /// Simulated `$XDG_CONFIG_HOME` directory.
  final String xdgConfigHome;

  /// Path to `storage_keeper/storage_keeper.db`.
  final String dbPath;

  /// Path to legacy V1 `storage_keeper/holding/` directory.
  final String holdingDir;

  /// Path to FreeDesktop `Trash/files/` directory.
  final String trashFilesDir;

  /// Path to FreeDesktop `Trash/info/` directory.
  final String trashInfoDir;

  /// Path to `storage_keeper/media_thumbs/` cache directory.
  final String mediaThumbsDir;

  /// Path to `systemd/user/` unit directory.
  final String systemdUserDir;

  /// Path to Nautilus user script `Open in Storage Keeper`.
  final String nautilusScriptPath;

  /// Path to user desktop entry `storage-keeper-folder.desktop`.
  final String folderDesktopEntryPath;

  /// Path to exported `storage-keeper-settings.json` bundle.
  final String settingsBundlePath;

  /// Environment map suitable for [AppDataPathResolver].
  Map<String, String> get environment => <String, String>{
        'HOME': homeDir,
        'XDG_DATA_HOME': xdgDataHome,
        'XDG_CACHE_HOME': xdgCacheHome,
        'XDG_CONFIG_HOME': xdgConfigHome,
      };

  /// Deletes the temporary fixture directory recursively.
  void dispose() {
    final dir = Directory(rootDir);
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  }
}

/// Builds seeded V1 (`user_version = 1`) and V2 (`user_version = 3`) Storium /
/// Storage Keeper installation fixtures inside temporary directories.
abstract final class MigrationInstallFixtureBuilder {
  /// Creates a seeded V1 (`v1.0-final`, schema `user_version = 1`) installation
  /// with legacy `holding/` files, systemd automation units, Nautilus
  /// integration, media thumbnail cache, and a settings export bundle.
  static SeededInstallFixture createV1Fixture({Directory? parentDir}) {
    final fixture = _prepareLayout(
      prefix: 'storium_v1_fixture_',
      parentDir: parentDir,
    );

    final heldFilePath = '${fixture.holdingDir}/1_old_report.pdf';
    File(heldFilePath)
      ..createSync(recursive: true)
      ..writeAsStringSync('V1 held PDF payload');

    final thumbPath = '${fixture.mediaThumbsDir}/legacy_thumb.jpg';
    File(thumbPath)
      ..createSync(recursive: true)
      ..writeAsBytesSync(const <int>[0xFF, 0xD8, 0xFF, 0xD9]);

    _writeSystemdUnitPair(
      systemdUserDir: fixture.systemdUserDir,
      baseName: 'storage-keeper-safe-junk-cleanup',
      description: 'Storage Keeper Safe Junk Cleanup',
      execArgs: '--headless --task=safe-junk-cleanup',
    );
    _writeNautilusIntegration(fixture);
    _writeSettingsBundle(fixture, includeV2Sections: false);

    final db = sqlite3.open(fixture.dbPath);
    try {
      db.execute('PRAGMA foreign_keys = ON');
      for (final stmt in AppDatabaseSchema.createV1Statements) {
        db.execute(stmt);
      }

      const deletedAt = 1766100000000;
      const expiresAt = 1768692000000;
      final originalDoc = '${fixture.homeDir}/Documents/old_report.pdf';

      db.execute(
        'INSERT INTO action_log '
        '(id, action_type, target_path, destination_path, undo_data, status, '
        'created_at, undone_at) VALUES (?, ?, ?, ?, ?, ?, ?, NULL)',
        <Object?>[
          1,
          'trash',
          originalDoc,
          heldFilePath,
          jsonEncode(<String, Object?>{
            'originalPath': originalDoc,
            'holdingPath': heldFilePath,
          }),
          'applied',
          deletedAt,
        ],
      );
      db.execute(
        'INSERT INTO trash_index '
        '(id, original_path, holding_path, size_bytes, deleted_at, expires_at, '
        'restored_at, action_log_id) VALUES (?, ?, ?, ?, ?, ?, NULL, ?)',
        <Object?>[1, originalDoc, heldFilePath, 19, deletedAt, expiresAt, 1],
      );
      db.execute(
        'INSERT INTO rules '
        '(id, name, rule_type, pattern, action, destination, is_enabled, '
        'priority, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, 1, 10, ?, ?)',
        <Object?>[
          1,
          'Invoices to Finance',
          'keyword',
          'invoice',
          'move',
          '${fixture.homeDir}/Documents/Finance',
          deletedAt,
          deletedAt,
        ],
      );
      db.execute(
        'INSERT INTO settings (key, value, value_type, updated_at) '
        'VALUES (?, ?, ?, ?)',
        <Object?>['trash_retention_days', '45', 'int', deletedAt],
      );
      db.execute(
        'INSERT INTO settings (key, value, value_type, updated_at) '
        'VALUES (?, ?, ?, ?)',
        <Object?>[
          'automation_jobs_v1',
          jsonEncode(<String, Object?>{
            'safe-junk-cleanup': <String, Object?>{
              'isEnabled': true,
              'schedule': 'daily',
            },
          }),
          'string',
          deletedAt,
        ],
      );
      db.execute(
        'INSERT INTO scan_cache '
        '(path, size_bytes, modified_at, category, sha256, scanned_at) '
        'VALUES (?, ?, ?, ?, ?, ?)',
        <Object?>[
          '${fixture.homeDir}/Pictures/vacation.jpg',
          512000,
          deletedAt - 10000,
          'photos',
          'deadbeef01',
          deletedAt,
        ],
      );

      db.execute('PRAGMA user_version = 1');
    } finally {
      db.close();
    }

    return fixture;
  }

  /// Creates a seeded V2 (`v2.0.0`, schema `user_version = 3`) installation
  /// with XDG Trash recovery files, WAL-mode SQLite DB across V2 tables,
  /// Auto Care systemd unit, Nautilus integration, media cache, and settings
  /// export bundle.
  static SeededInstallFixture createV2Fixture({Directory? parentDir}) {
    final fixture = _prepareLayout(
      prefix: 'storium_v2_fixture_',
      parentDir: parentDir,
    );

    final trashedFilePath = '${fixture.trashFilesDir}/draft_notes.txt';
    File(trashedFilePath)
      ..createSync(recursive: true)
      ..writeAsStringSync('V2 trashed notes payload');

    final originalNotesPath = '${fixture.homeDir}/Downloads/draft_notes.txt';
    File('${fixture.trashInfoDir}/draft_notes.txt.trashinfo')
      ..createSync(recursive: true)
      ..writeAsStringSync(
        '[Trash Info]\n'
        'Path=$originalNotesPath\n'
        'DeletionDate=2026-12-20T10:00:00\n',
      );

    final thumbPath = '${fixture.mediaThumbsDir}/v2_thumb.jpg';
    File(thumbPath)
      ..createSync(recursive: true)
      ..writeAsBytesSync(const <int>[0xFF, 0xD8, 0xFF, 0xD9]);

    _writeSystemdUnitPair(
      systemdUserDir: fixture.systemdUserDir,
      baseName: 'storage-keeper-auto-care',
      description: 'Storage Keeper Auto Care',
      execArgs: '--task=auto-care',
    );
    _writeNautilusIntegration(fixture);
    _writeSettingsBundle(fixture, includeV2Sections: true);

    final db = sqlite3.open(fixture.dbPath);
    try {
      db.execute('PRAGMA journal_mode = WAL');
      db.execute('PRAGMA foreign_keys = ON');
      for (final stmt in AppDatabaseSchema.createV1Statements) {
        db.execute(stmt);
      }
      for (final stmt in AppDatabaseSchema.createV2Statements) {
        db.execute(stmt);
      }
      for (final stmt in AppDatabaseSchema.createV3Statements) {
        db.execute(stmt);
      }

      const nowMs = 1766500000000;
      const expiresMs = 1769092000000;

      db.execute(
        'INSERT INTO action_log '
        '(id, action_type, target_path, destination_path, undo_data, status, '
        'created_at, undone_at) VALUES (?, ?, ?, ?, ?, ?, ?, NULL)',
        <Object?>[
          1,
          'trash',
          originalNotesPath,
          trashedFilePath,
          jsonEncode(<String, Object?>{
            'originalPath': originalNotesPath,
            'holdingPath': trashedFilePath,
          }),
          'applied',
          nowMs,
        ],
      );
      db.execute(
        'INSERT INTO trash_index '
        '(id, original_path, holding_path, size_bytes, deleted_at, expires_at, '
        'restored_at, action_log_id) VALUES (?, ?, ?, ?, ?, ?, NULL, ?)',
        <Object?>[1, originalNotesPath, trashedFilePath, 24, nowMs, expiresMs, 1],
      );
      db.execute(
        'INSERT INTO protected_locations '
        '(path, label, reason, is_system_default, created_at) '
        'VALUES (?, ?, ?, 0, ?)',
        <Object?>[
          '${fixture.homeDir}/Work/Clients',
          'Client Work',
          'User protected folder',
          nowMs,
        ],
      );
      db.execute(
        'INSERT INTO favourite_folders '
        '(path, label, sort_order, date_subfolder_mode, created_at) '
        'VALUES (?, ?, 1, ?, ?)',
        <Object?>[
          '${fixture.homeDir}/Documents/Receipts',
          'Receipts',
          'year_month',
          nowMs,
        ],
      );
      db.execute(
        'INSERT INTO filing_preferences '
        '(pattern, pattern_type, destination_path, usage_count, last_used_at, '
        'created_at) VALUES (?, ?, ?, 5, ?, ?)',
        <Object?>[
          'receipt',
          'keyword',
          '${fixture.homeDir}/Documents/Receipts',
          nowMs,
          nowMs,
        ],
      );
      db.execute(
        'INSERT INTO scan_snapshots '
        '(folder_path, snapshot_date, total_bytes, file_count, '
        'category_breakdown_json, created_at) VALUES (?, ?, ?, ?, ?, ?)',
        <Object?>[
          fixture.homeDir,
          '2026-12-20',
          1048576,
          42,
          jsonEncode(<String, int>{'documents': 524288, 'photos': 524288}),
          nowMs,
        ],
      );
      db.execute(
        'INSERT INTO auto_care_settings '
        '(key, is_enabled, schedule, config_json, last_run_at, updated_at) '
        'VALUES (?, 1, ?, ?, ?, ?)',
        <Object?>[
          'auto_care_profile',
          'daily',
          jsonEncode(<String, Object?>{'cleanCaches': true}),
          nowMs - 86400000,
          nowMs,
        ],
      );
      db.execute(
        'INSERT INTO settings (key, value, value_type, updated_at) '
        'VALUES (?, ?, ?, ?)',
        <Object?>['trash_retention_days', '30', 'int', nowMs],
      );
      db.execute(
        'INSERT INTO settings (key, value, value_type, updated_at) '
        'VALUES (?, ?, ?, ?)',
        <Object?>[
          'v2_long_operations_journal',
          jsonEncode(<Object?>[
            <String, Object?>{
              'id': 'op-1',
              'kind': 'batch_move',
              'status': 'paused',
              'completedCount': 2,
              'totalCount': 5,
            },
          ]),
          'string',
          nowMs,
        ],
      );

      db.execute('PRAGMA user_version = 3');
    } finally {
      db.close();
    }

    return fixture;
  }

  static SeededInstallFixture _prepareLayout({
    required String prefix,
    Directory? parentDir,
  }) {
    final root = (parentDir ?? Directory.systemTemp).createTempSync(prefix);
    final homeDir = '${root.path}/home';
    final xdgDataHome = '$homeDir/.local/share';
    final xdgCacheHome = '$homeDir/.cache';
    final xdgConfigHome = '$homeDir/.config';
    final appDataDir = '$xdgDataHome/storage_keeper';
    final holdingDir = '$appDataDir/holding';
    final trashFilesDir = '$xdgDataHome/Trash/files';
    final trashInfoDir = '$xdgDataHome/Trash/info';
    final mediaThumbsDir = '$xdgCacheHome/storage_keeper/media_thumbs';
    final systemdUserDir = '$xdgConfigHome/systemd/user';

    for (final dirPath in <String>[
      homeDir,
      '$homeDir/Documents',
      '$homeDir/Downloads',
      '$homeDir/Pictures',
      appDataDir,
      holdingDir,
      trashFilesDir,
      trashInfoDir,
      mediaThumbsDir,
      systemdUserDir,
      '$xdgDataHome/nautilus/scripts',
      '$xdgDataHome/applications',
    ]) {
      Directory(dirPath).createSync(recursive: true);
    }

    return SeededInstallFixture(
      rootDir: root.path,
      homeDir: homeDir,
      xdgDataHome: xdgDataHome,
      xdgCacheHome: xdgCacheHome,
      xdgConfigHome: xdgConfigHome,
      dbPath: '$appDataDir/storage_keeper.db',
      holdingDir: holdingDir,
      trashFilesDir: trashFilesDir,
      trashInfoDir: trashInfoDir,
      mediaThumbsDir: mediaThumbsDir,
      systemdUserDir: systemdUserDir,
      nautilusScriptPath:
          '$xdgDataHome/nautilus/scripts/Open in Storage Keeper',
      folderDesktopEntryPath:
          '$xdgDataHome/applications/storage-keeper-folder.desktop',
      settingsBundlePath: '$homeDir/storage-keeper-settings.json',
    );
  }

  static void _writeSystemdUnitPair({
    required String systemdUserDir,
    required String baseName,
    required String description,
    required String execArgs,
  }) {
    File('$systemdUserDir/$baseName.service').writeAsStringSync(
      '[Unit]\n'
      'Description=$description\n\n'
      '[Service]\n'
      'Type=oneshot\n'
      'ExecStart="/usr/bin/storage_keeper" $execArgs\n',
    );
    File('$systemdUserDir/$baseName.timer').writeAsStringSync(
      '[Unit]\n'
      'Description=$description Timer\n\n'
      '[Timer]\n'
      'OnUnitActiveSec=1d\n'
      'Persistent=true\n\n'
      '[Install]\n'
      'WantedBy=timers.target\n',
    );
  }

  static void _writeNautilusIntegration(SeededInstallFixture fixture) {
    File(fixture.nautilusScriptPath).writeAsStringSync(
      '#!/usr/bin/env bash\n'
      'nohup "/usr/bin/storage_keeper" --open-folder="\$1" >/dev/null 2>&1 &\n',
    );
    File(fixture.folderDesktopEntryPath).writeAsStringSync(
      '[Desktop Entry]\n'
      'Type=Application\n'
      'Name=Open in Storage Keeper\n'
      'Exec="/usr/bin/storage_keeper" --open-folder=%f\n'
      'MimeType=inode/directory;\n',
    );
  }

  static void _writeSettingsBundle(
    SeededInstallFixture fixture, {
    required bool includeV2Sections,
  }) {
    final payload = <String, Object?>{
      'schemaVersion': 1,
      'app': 'storage_keeper',
      'exportedAt': '2026-12-20T12:00:00.000Z',
      'protectedLocations': includeV2Sections
          ? <Object?>[
              <String, Object?>{
                'path': '${fixture.homeDir}/Work/Clients',
                'label': 'Client Work',
              },
            ]
          : const <Object?>[],
      'favouriteFolders': includeV2Sections
          ? <Object?>[
              <String, Object?>{
                'path': '${fixture.homeDir}/Documents/Receipts',
                'label': 'Receipts',
              },
            ]
          : const <Object?>[],
      'learnedPreferences': const <Object?>[],
      'autoCareSettings': const <Object?>[],
    };
    File(fixture.settingsBundlePath).writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert(payload),
    );
  }
}
