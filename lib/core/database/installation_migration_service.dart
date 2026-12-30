import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import 'app_data_path_resolver.dart';
import 'app_database.dart';
import 'app_database_schema.dart';
import 'database_backup_manager.dart';
import 'database_migration_exception.dart';

/// Detected Storium / Storage Keeper installation generation.
enum LegacyInstallGeneration {
  /// No prior database or legacy artifacts exist.
  fresh,

  /// Legacy V1 (`v1.0-final`, `user_version = 1` or `holding/` artifacts).
  v1,

  /// Intermediate V1.x (`user_version = 2` with `media_index`).
  v1Media,

  /// Legacy V2 (`v2.0.0`, `user_version = 3`).
  v2,

  /// Intermediate V3 schema (`user_version` between `4` and `currentVersion - 1`).
  v3Intermediate,

  /// Already at [AppDatabaseSchema.currentVersion].
  current,
}

/// Summary of detected legacy/current installation artifacts before migration.
class InstallDetectionReport {
  /// Creates an [InstallDetectionReport].
  const InstallDetectionReport({
    required this.generation,
    required this.databasePath,
    required this.databaseExists,
    required this.schemaVersionBefore,
    required this.hasWalSidecar,
    required this.hasLegacyHoldingDir,
    required this.legacyHoldingFileCount,
    required this.hasXdgTrash,
    required this.hasLegacySystemdUnits,
    required this.legacySystemdUnitNames,
    required this.hasDerivedMediaCache,
    required this.hasInterruptedMigration,
    required this.baselineCounts,
    this.interruptedState,
  });

  /// Detected installation generation.
  final LegacyInstallGeneration generation;

  /// Resolved path to `storage_keeper.db`.
  final String databasePath;

  /// Whether `storage_keeper.db` already exists on disk.
  final bool databaseExists;

  /// `PRAGMA user_version` observed before migration (`0` if fresh/absent).
  final int schemaVersionBefore;

  /// Whether a `storage_keeper.db-wal` sidecar was present before migration.
  final bool hasWalSidecar;

  /// Whether a legacy V1 `holding/` directory exists.
  final bool hasLegacyHoldingDir;

  /// Number of files inside the legacy V1 `holding/` directory.
  final int legacyHoldingFileCount;

  /// Whether FreeDesktop XDG `Trash/files` contains any entries.
  final bool hasXdgTrash;

  /// Whether legacy `storage-keeper-*.{service,timer}` units exist.
  final bool hasLegacySystemdUnits;

  /// File names of detected legacy systemd user unit files.
  final List<String> legacySystemdUnitNames;

  /// Whether legacy derived cache files exist under `media_thumbs/` or
  /// `media_previews/`.
  final bool hasDerivedMediaCache;

  /// Whether a previous V3 multi-step migration was interrupted mid-flight.
  final bool hasInterruptedMigration;

  /// Row counts of critical tables captured before migration.
  final Map<String, int> baselineCounts;

  /// Existing migration state if a previous run was interrupted.
  final InstallMigrationState? interruptedState;
}

/// Durable multi-step migration state persisted in `settings` (`MIG-08`).
class InstallMigrationState {
  /// Creates an [InstallMigrationState].
  const InstallMigrationState({
    required this.status,
    required this.sourceVersion,
    required this.targetVersion,
    required this.steps,
    required this.baselineCounts,
    required this.startedAtMs,
    required this.updatedAtMs,
    this.backupPath,
    this.completedAtMs,
  });

  /// Settings key storing the JSON-encoded migration state.
  static const String settingsKey = 'v3_install_migration_state';

  /// `'in_progress'` or `'verified'`.
  final String status;

  /// Source `PRAGMA user_version` before upgrade.
  final int sourceVersion;

  /// Target `PRAGMA user_version` (`AppDatabaseSchema.currentVersion`).
  final int targetVersion;

  /// Pre-migration backup file path if one was created.
  final String? backupPath;

  /// Baseline row counts captured prior to migration.
  final Map<String, int> baselineCounts;

  /// Completion flags per migration step.
  final Map<String, bool> steps;

  /// Epoch milliseconds when migration started.
  final int startedAtMs;

  /// Epoch milliseconds when state was last updated.
  final int updatedAtMs;

  /// Epoch milliseconds when verification completed, or `null`.
  final int? completedAtMs;

  /// Whether this migration has been verified complete.
  bool get isVerified =>
      status == 'verified' &&
      targetVersion == AppDatabaseSchema.currentVersion &&
      (steps['verified'] ?? false);

  /// Serializes this state to a JSON-compatible map.
  Map<String, Object?> toJson() => <String, Object?>{
        'status': status,
        'sourceVersion': sourceVersion,
        'targetVersion': targetVersion,
        'backupPath': backupPath,
        'baselineCounts': baselineCounts,
        'steps': steps,
        'startedAtMs': startedAtMs,
        'updatedAtMs': updatedAtMs,
        'completedAtMs': completedAtMs,
      };

  /// Deserializes an [InstallMigrationState] from JSON, returning `null` if
  /// malformed.
  static InstallMigrationState? fromJson(Object? raw) {
    if (raw is! Map) {
      return null;
    }
    final status = raw['status'];
    final sourceVersion = raw['sourceVersion'];
    final targetVersion = raw['targetVersion'];
    final startedAtMs = raw['startedAtMs'];
    final updatedAtMs = raw['updatedAtMs'];
    if (status is! String ||
        sourceVersion is! int ||
        targetVersion is! int ||
        startedAtMs is! int ||
        updatedAtMs is! int) {
      return null;
    }

    final rawSteps = raw['steps'];
    final steps = <String, bool>{};
    if (rawSteps is Map) {
      for (final entry in rawSteps.entries) {
        if (entry.key is String && entry.value is bool) {
          steps[entry.key as String] = entry.value as bool;
        }
      }
    }

    final rawCounts = raw['baselineCounts'];
    final baselineCounts = <String, int>{};
    if (rawCounts is Map) {
      for (final entry in rawCounts.entries) {
        if (entry.key is String && entry.value is int) {
          baselineCounts[entry.key as String] = entry.value as int;
        }
      }
    }

    return InstallMigrationState(
      status: status,
      sourceVersion: sourceVersion,
      targetVersion: targetVersion,
      backupPath: raw['backupPath'] as String?,
      baselineCounts: baselineCounts,
      steps: steps,
      startedAtMs: startedAtMs,
      updatedAtMs: updatedAtMs,
      completedAtMs: raw['completedAtMs'] as int?,
    );
  }
}

/// Result returned by [InstallationMigrationService.migrateIfNeeded].
class InstallMigrationResult {
  /// Creates an [InstallMigrationResult].
  const InstallMigrationResult({
    required this.detection,
    required this.wasAlreadyVerified,
    required this.resumedFromInterruption,
    required this.migratedIndexEntries,
    required this.migratedAnalysisEntries,
    required this.clearedCacheFiles,
    required this.migratedHoldingItems,
    required this.verificationPassed,
    required this.verificationErrors,
    this.backupPath,
  });

  /// Detection report captured before migration.
  final InstallDetectionReport detection;

  /// Whether migration was already verified for the current schema version.
  final bool wasAlreadyVerified;

  /// Whether this run resumed an interrupted migration.
  final bool resumedFromInterruption;

  /// Path to the pre-migration backup file, if created or found.
  final String? backupPath;

  /// Number of compatible `scan_cache` / `media_index` rows imported into
  /// `index_entries`.
  final int migratedIndexEntries;

  /// Number of `index_entry_analysis` rows populated from legacy metadata.
  final int migratedAnalysisEntries;

  /// Number of stale derived cache files removed for rebuild.
  final int clearedCacheFiles;

  /// Number of legacy V1 `holding/` items moved into XDG Trash.
  final int migratedHoldingItems;

  /// Whether post-migration verification succeeded.
  final bool verificationPassed;

  /// Any verification error descriptions (empty when [verificationPassed]).
  final List<String> verificationErrors;
}

/// Callback invoked before a migration step executes, used in tests to simulate
/// mid-migration interruptions.
typedef MigrationStepHook = Future<void> Function(String stepName);

/// Callback invoked to migrate legacy V1/V2 Recovery `holding/` items.
typedef HoldingMigrationCallback = Future<int> Function();

/// Callback invoked to reconcile automation schedules during migration.
typedef AutomationMigrationCallback = Future<void> Function();

/// Coordinates V1/V2 detection, WAL-safe backup, compatible index reuse,
/// derived-cache rebuild, resumable multi-step migration, and verification
/// (`MIG-01` to `MIG-09`).
class InstallationMigrationService {
  /// Creates an [InstallationMigrationService].
  const InstallationMigrationService({
    this.pathResolver = const AppDataPathResolver(),
    this.backupManager = const DatabaseBackupManager(),
  });

  /// Resolves XDG data, cache, and config paths.
  final AppDataPathResolver pathResolver;

  /// Manages WAL-safe pre-migration backups and restoration.
  final DatabaseBackupManager backupManager;

  static const int _cacheFormatVersion = 3;
  static const String _cacheMarkerFileName = '.v3_cache_version';

  static const List<String> _preservedTables = <String>[
    AppDatabaseSchema.settingsTable,
    AppDatabaseSchema.protectedLocationsTable,
    AppDatabaseSchema.favouriteFoldersTable,
    AppDatabaseSchema.rulesTable,
    AppDatabaseSchema.filingPreferencesTable,
    AppDatabaseSchema.autoCareSettingsTable,
    AppDatabaseSchema.actionLogTable,
    AppDatabaseSchema.trashIndexTable,
    AppDatabaseSchema.scanSnapshotsTable,
    AppDatabaseSchema.mediaIndexTable,
    AppDatabaseSchema.scanCacheTable,
  ];

  static const List<String> _requiredV3Tables = <String>[
    AppDatabaseSchema.actionLogTable,
    AppDatabaseSchema.trashIndexTable,
    AppDatabaseSchema.rulesTable,
    AppDatabaseSchema.settingsTable,
    AppDatabaseSchema.protectedLocationsTable,
    AppDatabaseSchema.favouriteFoldersTable,
    AppDatabaseSchema.filingPreferencesTable,
    AppDatabaseSchema.autoCareSettingsTable,
    AppDatabaseSchema.scanSnapshotsTable,
    AppDatabaseSchema.indexVolumesTable,
    AppDatabaseSchema.indexEntriesTable,
    AppDatabaseSchema.indexEntriesFtsTable,
    AppDatabaseSchema.indexDirectoryAggregatesTable,
    AppDatabaseSchema.indexEntryAnalysisTable,
    AppDatabaseSchema.operationJournalsTable,
    AppDatabaseSchema.operationJournalStepsTable,
    AppDatabaseSchema.storageSnapshotsTable,
    AppDatabaseSchema.storageSnapshotFilesTable,
    AppDatabaseSchema.driveProfilesTable,
  ];

  /// Inspects the local installation before running schema upgrades (`MIG-01`).
  InstallDetectionReport detectInstallation() {
    final newDbPath = pathResolver.resolveDatabasePath(
      ensureDirectoryExists: false,
    );
    final legacyDbPath = pathResolver.resolveLegacyDatabasePath();
    final newDbExists = File(newDbPath).existsSync();
    final legacyDbExists =
        legacyDbPath != newDbPath && File(legacyDbPath).existsSync();
    final dbPath = newDbExists
        ? newDbPath
        : (legacyDbExists ? legacyDbPath : newDbPath);
    final dbExists = newDbExists || legacyDbExists;
    final hasWal = File('$dbPath-wal').existsSync();

    final holdingDirs = <Directory>[
      Directory('${pathResolver.resolveAppDataDirectory().path}/holding'),
      if (pathResolver.resolveLegacyAppDataDirectory().path !=
          pathResolver.resolveAppDataDirectory().path)
        Directory(
          '${pathResolver.resolveLegacyAppDataDirectory().path}/holding',
        ),
    ];
    final hasLegacyHoldingDir = holdingDirs.any((d) => d.existsSync());
    var holdingFiles = 0;
    for (final dir in holdingDirs) {
      if (dir.existsSync()) {
        holdingFiles += dir
            .listSync(recursive: true, followLinks: false)
            .whereType<File>()
            .length;
      }
    }

    final trashFilesDir = Directory(
      '${pathResolver.resolveUserTrashDirectory().path}/files',
    );
    final hasXdgTrash = trashFilesDir.existsSync() &&
        trashFilesDir.listSync(followLinks: false).isNotEmpty;

    final systemdDir = Directory('${_resolveConfigHome()}/systemd/user');
    final legacyUnits = <String>[];
    if (systemdDir.existsSync()) {
      for (final entity in systemdDir.listSync(followLinks: false)) {
        if (entity is File) {
          final name = entity.uri.pathSegments.last;
          if (name.startsWith('storage-keeper-') &&
              (name.endsWith('.service') || name.endsWith('.timer'))) {
            legacyUnits.add(name);
          }
        }
      }
      legacyUnits.sort();
    }

    final cacheRoot = _resolveCacheRoot();
    final legacyCacheRoot = _resolveLegacyCacheRoot();
    final hasDerivedCache = _hasFilesInDir(
          Directory('${cacheRoot.path}/media_thumbs'),
        ) ||
        _hasFilesInDir(Directory('${cacheRoot.path}/media_previews')) ||
        (legacyCacheRoot.path != cacheRoot.path &&
            (_hasFilesInDir(
                  Directory('${legacyCacheRoot.path}/media_thumbs'),
                ) ||
                _hasFilesInDir(
                  Directory('${legacyCacheRoot.path}/media_previews'),
                )));

    var schemaVersionBefore = 0;
    final baselineCounts = <String, int>{};
    InstallMigrationState? interruptedState;

    if (dbExists) {
      final roDb = sqlite3.open(dbPath, mode: OpenMode.readOnly);
      try {
        final versionRows = roDb.select('PRAGMA user_version');
        schemaVersionBefore = versionRows.first.values.first! as int;
        final existingTables = _readExistingTables(roDb);

        for (final table in _preservedTables) {
          if (existingTables.contains(table)) {
            final countRow = roDb.select(
              'SELECT COUNT(*) AS cnt FROM $table',
            );
            baselineCounts[table] = countRow.first['cnt'] as int;
          }
        }

        if (existingTables.contains(AppDatabaseSchema.settingsTable)) {
          final stateRows = roDb.select(
            'SELECT value FROM ${AppDatabaseSchema.settingsTable} '
            'WHERE key = ?',
            <Object?>[InstallMigrationState.settingsKey],
          );
          if (stateRows.isNotEmpty) {
            try {
              final decoded = jsonDecode(stateRows.first['value'] as String);
              final parsed = InstallMigrationState.fromJson(decoded);
              if (parsed != null && !parsed.isVerified) {
                interruptedState = parsed;
              }
            } catch (_) {
              // Ignore malformed marker; migration will reconstruct it.
            }
          }
        }
      } finally {
        roDb.close();
      }
    }

    final generation = _classifyGeneration(
      dbExists: dbExists,
      schemaVersion: schemaVersionBefore,
      hasLegacyHolding: holdingFiles > 0,
    );

    return InstallDetectionReport(
      generation: generation,
      databasePath: dbPath,
      databaseExists: dbExists,
      schemaVersionBefore: schemaVersionBefore,
      hasWalSidecar: hasWal,
      hasLegacyHoldingDir: hasLegacyHoldingDir,
      legacyHoldingFileCount: holdingFiles,
      hasXdgTrash: hasXdgTrash,
      hasLegacySystemdUnits: legacyUnits.isNotEmpty,
      legacySystemdUnitNames: legacyUnits,
      hasDerivedMediaCache: hasDerivedCache,
      hasInterruptedMigration: interruptedState != null,
      baselineCounts: baselineCounts,
      interruptedState: interruptedState,
    );
  }

  /// Migrates legacy `storage_keeper/storage_keeper.db` (and its WAL state and
  /// backups) into `storium/storium.db` before opening [AppDatabase] (`CON-09`).
  ///
  /// Returns the path to the pre-migration backup if created, or `null`.
  String? migrateLegacyDataDirectoryIfNeeded() {
    final newDbPath = pathResolver.resolveDatabasePath(
      ensureDirectoryExists: false,
    );
    final legacyDbPath = pathResolver.resolveLegacyDatabasePath();
    if (legacyDbPath == newDbPath) {
      return null;
    }
    final newDbFile = File(newDbPath);
    final legacyDbFile = File(legacyDbPath);
    if (newDbFile.existsSync() || !legacyDbFile.existsSync()) {
      return null;
    }

    final newAppDir = pathResolver.resolveAppDataDirectory();
    if (!newAppDir.existsSync()) {
      newAppDir.createSync(recursive: true);
    }

    // Copy any existing backups from legacy storage_keeper/backups to storium/backups.
    final legacyBackupsDir = Directory(
      '${pathResolver.resolveLegacyAppDataDirectory().path}/backups',
    );
    final newBackupsDir = Directory('${newAppDir.path}/backups');
    if (legacyBackupsDir.existsSync()) {
      if (!newBackupsDir.existsSync()) {
        newBackupsDir.createSync(recursive: true);
      }
      for (final entity in legacyBackupsDir.listSync(followLinks: false)) {
        if (entity is File) {
          final target = File('${newBackupsDir.path}/${_baseName(entity.path)}');
          if (!target.existsSync()) {
            entity.copySync(target.path);
          }
        }
      }
    }

    // Create a WAL-safe backup of the legacy database before copying, then
    // export a self-contained SQLite snapshot into storium.db.migrating.
    final stagingPath = '$newDbPath.migrating';
    final stagingFile = File(stagingPath);
    if (stagingFile.existsSync()) {
      stagingFile.deleteSync();
    }
    var fromVersion = 0;
    final legacyDb = sqlite3.open(legacyDbPath);
    try {
      final versionRows = legacyDb.select('PRAGMA user_version');
      if (versionRows.isNotEmpty) {
        fromVersion = versionRows.first.values.first! as int;
      }
      try {
        legacyDb.execute('PRAGMA wal_checkpoint(TRUNCATE)');
      } catch (_) {}
      final escaped = stagingPath.replaceAll("'", "''");
      legacyDb.execute("VACUUM INTO '$escaped'");
    } finally {
      legacyDb.close();
    }
    final backupPath = backupManager.createPreMigrationBackup(
      legacyDbPath,
      fromVersion: fromVersion,
    );
    if (!newBackupsDir.existsSync()) {
      newBackupsDir.createSync(recursive: true);
    }
    final copiedBackup = File(
      '${newBackupsDir.path}/${_baseName(backupPath)}',
    );
    if (!copiedBackup.existsSync()) {
      File(backupPath).copySync(copiedBackup.path);
    }
    stagingFile.renameSync(newDbPath);
    return backupPath;
  }

  /// Opens (and schema-migrates) the database, then completes post-schema
  /// installation migration steps idempotently (`MIG-01` to `MIG-09`).
  ///
  /// When [onBeforeStep] is provided, it is awaited before each step executes
  /// (useful for simulating mid-migration interruptions in tests).
  Future<({AppDatabase database, InstallMigrationResult migration})>
      openAndMigrate({
    MigrationHook? onBeforeFinalizeSchema,
    MigrationStepHook? onBeforeStep,
    HoldingMigrationCallback? onMigrateHolding,
    AutomationMigrationCallback? onMigrateAutomation,
    bool verifyRecoveryFilesOnDisk = true,
  }) async {
    final detection = detectInstallation();
    migrateLegacyDataDirectoryIfNeeded();
    final db = AppDatabase.open(
      pathResolver: pathResolver,
      backupManager: backupManager,
      onBeforeFinalizeMigration: onBeforeFinalizeSchema,
    );
    try {
      final result = await completePostSchemaMigration(
        db,
        detection: detection,
        onBeforeStep: onBeforeStep,
        onMigrateHolding: onMigrateHolding,
        onMigrateAutomation: onMigrateAutomation,
        verifyRecoveryFilesOnDisk: verifyRecoveryFilesOnDisk,
      );
      return (database: db, migration: result);
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  /// Completes post-schema installation migration steps on an already-opened
  /// [database], resuming safely if a previous run was interrupted (`MIG-08`).
  Future<InstallMigrationResult> completePostSchemaMigration(
    AppDatabase database, {
    InstallDetectionReport? detection,
    MigrationStepHook? onBeforeStep,
    HoldingMigrationCallback? onMigrateHolding,
    AutomationMigrationCallback? onMigrateAutomation,
    bool verifyRecoveryFilesOnDisk = true,
  }) async {
    final report = detection ?? detectInstallation();
    final raw = database.raw;

    final existingState = _readState(raw);
    if (existingState != null && existingState.isVerified) {
      return InstallMigrationResult(
        detection: report,
        wasAlreadyVerified: true,
        resumedFromInterruption: false,
        backupPath: existingState.backupPath ??
            backupManager.findLatestBackup(report.databasePath),
        migratedIndexEntries: 0,
        migratedAnalysisEntries: 0,
        clearedCacheFiles: 0,
        migratedHoldingItems: 0,
        verificationPassed: true,
        verificationErrors: const <String>[],
      );
    }

    final resumed = existingState != null && !existingState.isVerified;
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final backupPath = existingState?.backupPath ??
        backupManager.findLatestBackup(report.databasePath);

    var state = existingState ??
        InstallMigrationState(
          status: 'in_progress',
          sourceVersion: report.schemaVersionBefore,
          targetVersion: AppDatabaseSchema.currentVersion,
          backupPath: backupPath,
          baselineCounts: report.baselineCounts,
          steps: <String, bool>{
            'schema': true,
            'indexMetadata': false,
            'derivedCaches': false,
            'recoveryHolding': false,
            'automationSchedules': false,
            'verified': false,
          },
          startedAtMs: nowMs,
          updatedAtMs: nowMs,
        );
    _writeState(raw, state);

    var migratedIndexEntries = 0;
    var migratedAnalysisEntries = 0;
    var clearedCacheFiles = 0;
    var migratedHoldingItems = 0;

    if (!(state.steps['indexMetadata'] ?? false)) {
      await onBeforeStep?.call('indexMetadata');
      final indexStats = _migrateCompatibleIndexMetadata(raw);
      migratedIndexEntries = indexStats.entries;
      migratedAnalysisEntries = indexStats.analyses;
      state = _markStepDone(state, 'indexMetadata');
      _writeState(raw, state);
    }

    if (!(state.steps['derivedCaches'] ?? false)) {
      await onBeforeStep?.call('derivedCaches');
      clearedCacheFiles = _rebuildIncompatibleDerivedCaches(
        sourceVersion: state.sourceVersion,
      );
      state = _markStepDone(state, 'derivedCaches');
      _writeState(raw, state);
    }

    if (!(state.steps['recoveryHolding'] ?? false)) {
      await onBeforeStep?.call('recoveryHolding');
      if (onMigrateHolding != null) {
        migratedHoldingItems = await onMigrateHolding();
      }
      state = _markStepDone(state, 'recoveryHolding');
      _writeState(raw, state);
    }

    if (!(state.steps['automationSchedules'] ?? false)) {
      await onBeforeStep?.call('automationSchedules');
      if (onMigrateAutomation != null) {
        await onMigrateAutomation();
      }
      state = _markStepDone(state, 'automationSchedules');
      _writeState(raw, state);
    }

    await onBeforeStep?.call('verified');
    final verificationErrors = _verifyMigratedDatabase(
      raw,
      baselineCounts: state.baselineCounts,
      verifyRecoveryFilesOnDisk: verifyRecoveryFilesOnDisk,
    );
    if (verificationErrors.isNotEmpty) {
      throw DatabaseMigrationException(
        message:
            'Database migration verification failed: '
            '${verificationErrors.join('; ')}',
        fromVersion: state.sourceVersion,
        toVersion: AppDatabaseSchema.currentVersion,
        databasePath: report.databasePath,
        backupPath: backupPath,
      );
    }

    final completedMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    state = InstallMigrationState(
      status: 'verified',
      sourceVersion: state.sourceVersion,
      targetVersion: AppDatabaseSchema.currentVersion,
      backupPath: state.backupPath,
      baselineCounts: state.baselineCounts,
      steps: <String, bool>{...state.steps, 'verified': true},
      startedAtMs: state.startedAtMs,
      updatedAtMs: completedMs,
      completedAtMs: completedMs,
    );
    _writeState(raw, state);
    _cleanupLegacyDataDirectoryIfMigrated();

    return InstallMigrationResult(
      detection: report,
      wasAlreadyVerified: false,
      resumedFromInterruption: resumed,
      backupPath: backupPath,
      migratedIndexEntries: migratedIndexEntries,
      migratedAnalysisEntries: migratedAnalysisEntries,
      clearedCacheFiles: clearedCacheFiles,
      migratedHoldingItems: migratedHoldingItems,
      verificationPassed: true,
      verificationErrors: const <String>[],
    );
  }

  ({int entries, int analyses}) _migrateCompatibleIndexMetadata(Database db) {
    final existingTables = _readExistingTables(db);
    final hasScanCache = existingTables.contains(
      AppDatabaseSchema.scanCacheTable,
    );
    final hasMediaIndex = existingTables.contains(
      AppDatabaseSchema.mediaIndexTable,
    );
    if (!hasScanCache && !hasMediaIndex) {
      return (entries: 0, analyses: 0);
    }

    final scanRows = hasScanCache
        ? db.select(
            'SELECT path, size_bytes, modified_at, category, sha256, scanned_at '
            'FROM ${AppDatabaseSchema.scanCacheTable}',
          )
        : const <Row>[];
    final mediaRows = hasMediaIndex
        ? db.select(
            'SELECT path, name, media_type, size_bytes, modified_at, '
            'duration_ms, width, height, indexed_at '
            'FROM ${AppDatabaseSchema.mediaIndexTable}',
          )
        : const <Row>[];

    if (scanRows.isEmpty && mediaRows.isEmpty) {
      return (entries: 0, analyses: 0);
    }

    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    var insertedEntries = 0;
    var insertedAnalyses = 0;

    db.execute('BEGIN TRANSACTION');
    try {
      final volumeId = _ensureDefaultVolume(db, nowMs);

      final insertEntryStmt = db.prepare('''
        INSERT OR IGNORE INTO ${AppDatabaseSchema.indexEntriesTable} (
          volume_id, parent_id, path, name, entry_kind, category,
          logical_size_bytes, allocated_size_bytes, modified_at,
          is_hidden, scan_generation, freshness_state, indexed_at
        ) VALUES (?, NULL, ?, ?, 'file', ?, ?, ?, ?, ?, 0, 'stale', ?)
      ''');

      final selectEntryIdStmt = db.prepare(
        'SELECT id FROM ${AppDatabaseSchema.indexEntriesTable} WHERE path = ?',
      );

      final insertAnalysisStmt = db.prepare('''
        INSERT OR IGNORE INTO ${AppDatabaseSchema.indexEntryAnalysisTable} (
          entry_id, sha256, media_width, media_height, media_duration_ms,
          validated_mtime, validated_size_bytes, analyzed_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
      ''');

      try {
        for (final row in scanRows) {
          final path = row['path'] as String;
          final sizeBytes = row['size_bytes'] as int;
          final modifiedAt = row['modified_at'] as int;
          final category = row['category'] as String;
          final sha256 = row['sha256'] as String?;
          final scannedAt = row['scanned_at'] as int;
          final name = _baseName(path);
          final isHidden = name.startsWith('.') ? 1 : 0;

          insertEntryStmt.execute(<Object?>[
            volumeId,
            path,
            name,
            category,
            sizeBytes,
            sizeBytes,
            modifiedAt,
            isHidden,
            scannedAt,
          ]);
          if (db.updatedRows > 0) {
            insertedEntries++;
          }

          if (sha256 != null && sha256.isNotEmpty) {
            final idRows = selectEntryIdStmt.select(<Object?>[path]);
            if (idRows.isNotEmpty) {
              final entryId = idRows.first['id'] as int;
              insertAnalysisStmt.execute(<Object?>[
                entryId,
                sha256,
                null,
                null,
                null,
                modifiedAt,
                sizeBytes,
                scannedAt,
              ]);
              if (db.updatedRows > 0) {
                insertedAnalyses++;
              }
            }
          }
        }

        for (final row in mediaRows) {
          final path = row['path'] as String;
          final name = row['name'] as String;
          final mediaType = row['media_type'] as String;
          final sizeBytes = row['size_bytes'] as int;
          final modifiedAt = row['modified_at'] as int;
          final durationMs = row['duration_ms'] as int?;
          final width = row['width'] as int?;
          final height = row['height'] as int?;
          final indexedAt = row['indexed_at'] as int;
          final category = mediaType == 'video' ? 'videos' : 'photos';
          final isHidden = name.startsWith('.') ? 1 : 0;

          insertEntryStmt.execute(<Object?>[
            volumeId,
            path,
            name,
            category,
            sizeBytes,
            sizeBytes,
            modifiedAt,
            isHidden,
            indexedAt,
          ]);
          if (db.updatedRows > 0) {
            insertedEntries++;
          }

          if (width != null || height != null || durationMs != null) {
            final idRows = selectEntryIdStmt.select(<Object?>[path]);
            if (idRows.isNotEmpty) {
              final entryId = idRows.first['id'] as int;
              insertAnalysisStmt.execute(<Object?>[
                entryId,
                null,
                width,
                height,
                durationMs,
                modifiedAt,
                sizeBytes,
                indexedAt,
              ]);
              if (db.updatedRows > 0) {
                insertedAnalyses++;
              }
            }
          }
        }
      } finally {
        insertEntryStmt.close();
        selectEntryIdStmt.close();
        insertAnalysisStmt.close();
      }

      db.execute('COMMIT');
    } catch (_) {
      try {
        db.execute('ROLLBACK');
      } catch (_) {}
      rethrow;
    }

    return (entries: insertedEntries, analyses: insertedAnalyses);
  }

  int _ensureDefaultVolume(Database db, int nowMs) {
    final existing = db.select(
      'SELECT id FROM ${AppDatabaseSchema.indexVolumesTable} '
      'ORDER BY id ASC LIMIT 1',
    );
    if (existing.isNotEmpty) {
      return existing.first['id'] as int;
    }

    final mountPath = _resolveHomeDir();
    db.execute(
      '''
      INSERT INTO ${AppDatabaseSchema.indexVolumesTable} (
        volume_key, mount_path, label, filesystem_type,
        is_removable, is_online, last_seen_at, created_at, updated_at
      ) VALUES (?, ?, ?, '', 0, 1, ?, ?, ?)
      ''',
      <Object?>[
        'local:migrated',
        mountPath,
        'Home',
        nowMs,
        nowMs,
        nowMs,
      ],
    );
    return db.lastInsertRowId;
  }

  int _rebuildIncompatibleDerivedCaches({required int sourceVersion}) {
    final cacheRoot = _resolveCacheRoot();
    final markerFile = File('${cacheRoot.path}/$_cacheMarkerFileName');
    final existingMarker = markerFile.existsSync()
        ? int.tryParse(markerFile.readAsStringSync().trim()) ?? 0
        : 0;

    var removedCount = 0;
    if (sourceVersion > 0 &&
        sourceVersion < 4 &&
        existingMarker < _cacheFormatVersion) {
      for (final subDirName in const <String>[
        'media_thumbs',
        'media_previews',
      ]) {
        final dir = Directory('${cacheRoot.path}/$subDirName');
        if (!dir.existsSync()) {
          continue;
        }
        for (final entity in dir.listSync(recursive: true, followLinks: false)) {
          if (entity is File) {
            entity.deleteSync();
            removedCount++;
          }
        }
      }
    }

    if (!cacheRoot.existsSync()) {
      cacheRoot.createSync(recursive: true);
    }
    markerFile.writeAsStringSync('$_cacheFormatVersion');

    final legacyCacheRoot = _resolveLegacyCacheRoot();
    if (legacyCacheRoot.path != cacheRoot.path && legacyCacheRoot.existsSync()) {
      for (final subDirName in const <String>[
        'media_thumbs',
        'media_previews',
      ]) {
        final legacySub = Directory('${legacyCacheRoot.path}/$subDirName');
        if (!legacySub.existsSync()) {
          continue;
        }
        for (final entity
            in legacySub.listSync(recursive: true, followLinks: false)) {
          if (entity is File) {
            entity.deleteSync();
            removedCount++;
          }
        }
        try {
          legacySub.deleteSync(recursive: true);
        } catch (_) {}
      }
      try {
        if (legacyCacheRoot.listSync(followLinks: false).isEmpty) {
          legacyCacheRoot.deleteSync();
        }
      } catch (_) {}
    }

    return removedCount;
  }

  void _cleanupLegacyDataDirectoryIfMigrated() {
    final newDbPath = pathResolver.resolveDatabasePath(
      ensureDirectoryExists: false,
    );
    final legacyDbPath = pathResolver.resolveLegacyDatabasePath();
    if (legacyDbPath == newDbPath || !File(newDbPath).existsSync()) {
      return;
    }
    for (final sidecar in <String>[
      legacyDbPath,
      '$legacyDbPath-wal',
      '$legacyDbPath-shm',
    ]) {
      final f = File(sidecar);
      if (f.existsSync()) {
        try {
          f.deleteSync();
        } catch (_) {}
      }
    }
    final legacyAppDir = pathResolver.resolveLegacyAppDataDirectory();
    final legacyHolding = Directory('${legacyAppDir.path}/holding');
    if (legacyHolding.existsSync()) {
      try {
        if (legacyHolding.listSync(followLinks: false).isEmpty) {
          legacyHolding.deleteSync();
        }
      } catch (_) {}
    }
    final legacyBackups = Directory('${legacyAppDir.path}/backups');
    if (legacyBackups.existsSync()) {
      try {
        legacyBackups.deleteSync(recursive: true);
      } catch (_) {}
    }
    if (legacyAppDir.existsSync()) {
      try {
        if (legacyAppDir.listSync(followLinks: false).isEmpty) {
          legacyAppDir.deleteSync();
        }
      } catch (_) {}
    }
  }

  List<String> _verifyMigratedDatabase(
    Database db, {
    required Map<String, int> baselineCounts,
    required bool verifyRecoveryFilesOnDisk,
  }) {
    final errors = <String>[];

    final version = db.select('PRAGMA user_version').first.values.first! as int;
    if (version != AppDatabaseSchema.currentVersion) {
      errors.add(
        'Expected schema version ${AppDatabaseSchema.currentVersion}, '
        'found $version.',
      );
    }

    final tables = _readExistingTables(db);
    for (final requiredTable in _requiredV3Tables) {
      if (!tables.contains(requiredTable)) {
        errors.add('Missing required table: $requiredTable');
      }
    }

    final fkViolations = db.select('PRAGMA foreign_key_check');
    if (fkViolations.isNotEmpty) {
      errors.add(
        'Foreign key check failed with ${fkViolations.length} violation(s).',
      );
    }

    final integrity = db.select('PRAGMA quick_check');
    final integrityValue = integrity.isEmpty
        ? null
        : integrity.first.values.first as String?;
    if (integrityValue != 'ok') {
      errors.add('SQLite quick_check returned: $integrityValue');
    }

    for (final entry in baselineCounts.entries) {
      if (!tables.contains(entry.key)) {
        errors.add('Preserved table ${entry.key} is missing.');
        continue;
      }
      final currentCount = db
          .select('SELECT COUNT(*) AS cnt FROM ${entry.key}')
          .first['cnt'] as int;
      if (currentCount < entry.value) {
        errors.add(
          'Row count regression in ${entry.key}: '
          'expected >= ${entry.value}, found $currentCount.',
        );
      }
    }

    if (verifyRecoveryFilesOnDisk &&
        tables.contains(AppDatabaseSchema.trashIndexTable)) {
      final activeRecovery = db.select(
        'SELECT id, original_path, holding_path '
        'FROM ${AppDatabaseSchema.trashIndexTable} '
        'WHERE restored_at IS NULL',
      );
      for (final row in activeRecovery) {
        final originalPath = row['original_path'] as String?;
        final holdingPath = row['holding_path'] as String?;
        if (originalPath == null || originalPath.isEmpty) {
          errors.add('Recovery item ${row['id']} has empty original_path.');
        }
        if (holdingPath == null || !File(holdingPath).existsSync()) {
          errors.add(
            'Recovery item ${row['id']} missing on disk at $holdingPath.',
          );
        }
      }
    }

    if (tables.contains(AppDatabaseSchema.settingsTable)) {
      final journalRows = db.select(
        'SELECT value FROM ${AppDatabaseSchema.settingsTable} WHERE key = ?',
        <Object?>['v2_long_operations_journal'],
      );
      if (journalRows.isNotEmpty) {
        try {
          jsonDecode(journalRows.first['value'] as String);
        } catch (error) {
          errors.add('Unfinished V2 operation journal is corrupted: $error');
        }
      }
    }

    return errors;
  }

  InstallMigrationState? _readState(Database db) {
    final rows = db.select(
      'SELECT value FROM ${AppDatabaseSchema.settingsTable} WHERE key = ?',
      <Object?>[InstallMigrationState.settingsKey],
    );
    if (rows.isEmpty) {
      return null;
    }
    try {
      return InstallMigrationState.fromJson(
        jsonDecode(rows.first['value'] as String),
      );
    } catch (_) {
      return null;
    }
  }

  void _writeState(Database db, InstallMigrationState state) {
    db.execute(
      '''
      INSERT INTO ${AppDatabaseSchema.settingsTable}
        (key, value, value_type, updated_at)
      VALUES (?, ?, 'string', ?)
      ON CONFLICT(key) DO UPDATE SET
        value = excluded.value,
        value_type = excluded.value_type,
        updated_at = excluded.updated_at
      ''',
      <Object?>[
        InstallMigrationState.settingsKey,
        jsonEncode(state.toJson()),
        state.updatedAtMs,
      ],
    );
  }

  InstallMigrationState _markStepDone(
    InstallMigrationState state,
    String stepName,
  ) {
    return InstallMigrationState(
      status: state.status,
      sourceVersion: state.sourceVersion,
      targetVersion: state.targetVersion,
      backupPath: state.backupPath,
      baselineCounts: state.baselineCounts,
      steps: <String, bool>{...state.steps, stepName: true},
      startedAtMs: state.startedAtMs,
      updatedAtMs: DateTime.now().toUtc().millisecondsSinceEpoch,
      completedAtMs: state.completedAtMs,
    );
  }

  static LegacyInstallGeneration _classifyGeneration({
    required bool dbExists,
    required int schemaVersion,
    required bool hasLegacyHolding,
  }) {
    if (!dbExists && !hasLegacyHolding) {
      return LegacyInstallGeneration.fresh;
    }
    if (schemaVersion == 1 || (!dbExists && hasLegacyHolding)) {
      return LegacyInstallGeneration.v1;
    }
    if (schemaVersion == 2) {
      return LegacyInstallGeneration.v1Media;
    }
    if (schemaVersion == 3) {
      return LegacyInstallGeneration.v2;
    }
    if (schemaVersion >= 4 && schemaVersion < AppDatabaseSchema.currentVersion) {
      return LegacyInstallGeneration.v3Intermediate;
    }
    if (schemaVersion >= AppDatabaseSchema.currentVersion) {
      return LegacyInstallGeneration.current;
    }
    return LegacyInstallGeneration.fresh;
  }

  static Set<String> _readExistingTables(Database db) {
    final rows = db.select(
      "SELECT name FROM sqlite_master WHERE type = 'table'",
    );
    return rows.map((r) => r['name'] as String).toSet();
  }

  Directory _resolveCacheRoot() =>
      _resolveCacheRootForName(pathResolver.appDirectoryName);

  Directory _resolveLegacyCacheRoot() =>
      _resolveCacheRootForName(AppDataPathResolver.legacyAppDirectoryName);

  Directory _resolveCacheRootForName(String dirName) {
    final env = pathResolver.environment ?? Platform.environment;
    final xdgCacheHome = env['XDG_CACHE_HOME']?.trim();
    if (xdgCacheHome != null && xdgCacheHome.isNotEmpty) {
      return Directory('$xdgCacheHome/$dirName');
    }
    final home = _resolveHomeDir();
    return Directory('$home/.cache/$dirName');
  }

  String _resolveConfigHome() {
    final env = pathResolver.environment ?? Platform.environment;
    final xdgConfigHome = env['XDG_CONFIG_HOME']?.trim();
    if (xdgConfigHome != null && xdgConfigHome.isNotEmpty) {
      return xdgConfigHome;
    }
    return '${_resolveHomeDir()}/.config';
  }

  String _resolveHomeDir() {
    final env = pathResolver.environment ?? Platform.environment;
    final home = env['HOME']?.trim();
    if (home != null && home.isNotEmpty) {
      return home;
    }
    return Directory.current.path;
  }

  static bool _hasFilesInDir(Directory dir) {
    if (!dir.existsSync()) {
      return false;
    }
    return dir
        .listSync(recursive: true, followLinks: false)
        .any((e) => e is File);
  }

  static String _baseName(String path) {
    final sep = Platform.pathSeparator;
    final idx = path.lastIndexOf(sep);
    return idx >= 0 ? path.substring(idx + 1) : path;
  }
}
