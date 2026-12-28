import 'dart:convert';
import 'dart:io';

import '../database/app_data_path_resolver.dart';
import '../database/models/action_log_entry.dart';
import '../database/models/trash_index_entry.dart';
import '../database/repositories/action_log_repository.dart';
import '../database/repositories/protected_locations_repository.dart';
import '../database/repositories/trash_index_repository.dart';
import '../safety/posix_metadata_preserver.dart';
import '../safety/safety_models.dart';
import '../safety/safety_policy.dart';
import 'safe_trash_file_system.dart';
import 'safe_trash_models.dart';
import 'settings_service.dart';

/// Contract for Storium's recoverable holding/trash system.
///
/// All deletions move files to a local holding area with database metadata and
/// persistent action-log entries so every operation can be inspected, restored,
/// or undone.
abstract interface class SafeTrashService {
  /// Settings key storing the configurable retention period in days.
  static const String retentionDaysSettingKey = 'trash_retention_days';

  /// Default number of days items remain in holding before expiry.
  static const int defaultRetentionDays = 30;

  /// Settings key storing the shorter retention period in days for developer
  /// regenerable artifacts.
  static const String devArtifactRetentionDaysSettingKey =
      'dev_artifact_trash_retention_days';

  /// Default number of days developer artifacts remain in holding before expiry.
  static const int defaultDevArtifactRetentionDays = 7;

  /// Absolute path to the app's recoverable holding directory.
  Future<String> get holdingDirectoryPath;

  /// Returns the configured retention period in days (defaults to 30).
  Future<int> getRetentionDays();

  /// Updates the retention period in days (must be at least 1).
  Future<void> setRetentionDays(int days);

  /// Returns the configured retention period in days for developer artifacts
  /// (defaults to 7).
  Future<int> getDevArtifactRetentionDays();

  /// Updates the retention period in days for developer artifacts (must be >= 1).
  Future<void> setDevArtifactRetentionDays(int days);

  /// Moves [filePath] (regular file or directory) into the app's holding area,
  /// records its original location and expiry in `trash_index`, and logs a
  /// `trash` entry in `action_log`.
  ///
  /// When [retentionDays] is provided, overrides the default retention period.
  Future<TrashIndexEntry> moveToHolding(String filePath, {int? retentionDays});

  /// Restores [item] from holding back to its original path, or to
  /// [destinationPath] if provided.
  ///
  /// If the target path is already occupied, never overwrites it: invokes
  /// [onDestinationTaken] (if provided) to ask for an alternate path, or
  /// returns [TrashRestoreResult.destinationTaken].
  Future<TrashRestoreResult> restore(
    TrashIndexEntry item, {
    String? destinationPath,
    RestoreDestinationPrompt? onDestinationTaken,
  });

  /// Permanently removes items whose `expiresAt` is at or before [asOf]
  /// (defaults to UTC now), logging each removal in `action_log`.
  Future<TrashPurgeResult> purgeExpired({DateTime? asOf});

  /// Reverses the most recent `applied` action in `action_log`.
  Future<TrashUndoResult> undoLast({
    RestoreDestinationPrompt? onDestinationTaken,
  });

  /// Returns all currently trashed (unrestored) items, newest-first.
  Future<List<TrashIndexEntry>> listActive();

  /// Restores multiple [items] from Recovery.
  ///
  /// When an item's original path is already taken, [conflictStrategy] decides
  /// whether to auto-rename (`file (restored).ext`), skip, or prompt.
  Future<TrashBatchRestoreResult> restoreBatch(
    List<TrashIndexEntry> items, {
    RestoreConflictStrategy conflictStrategy =
        RestoreConflictStrategy.autoRename,
    RestoreDestinationPrompt? onDestinationTaken,
  });

  /// Permanently removes [items] from Recovery and frees their disk space.
  ///
  /// [userConfirmed] must be `true`; otherwise throws
  /// [SafeTrashException] with [SafeTrashErrorCode.confirmationRequired].
  Future<TrashPurgeResult> purgeSelected(
    List<TrashIndexEntry> items, {
    required bool userConfirmed,
  });

  /// Permanently removes all active items from Recovery.
  ///
  /// [userConfirmed] must be `true`; otherwise throws
  /// [SafeTrashException] with [SafeTrashErrorCode.confirmationRequired].
  Future<TrashPurgeResult> emptyRecovery({required bool userConfirmed});

  /// Migrates any active V1 holding-area items into the standard Recovery
  /// location (Linux Trash + index).
  Future<RecoveryMigrationResult> migrateV1HoldingItems();

  /// Returns the three honest space numbers for Recovery accounting.
  Future<RecoverySpaceSummary> getRecoveryStats({
    int potentialSavingsBytes = 0,
  });

  /// Returns searchable Recovery history combining active items and past
  /// `action_log` events (`trash`, `restore`, `purge`, `migrate_recovery`).
  Future<List<RecoveryHistoryItem>> getRecoveryHistory({
    String query = '',
    int limit = 200,
  });

  /// Returns total bytes actually freed on disk via permanent clearing.
  Future<int> getActuallyRecoveredBytes();
}

/// Default implementation of [SafeTrashService] backed by SQLite repositories,
/// [SettingsService], and [SafeTrashFileSystem].
class DefaultSafeTrashService implements SafeTrashService {
  /// Creates a [DefaultSafeTrashService].
  DefaultSafeTrashService({
    required this.trashIndexRepository,
    required this.actionLogRepository,
    required this.settingsService,
    SafeTrashFileSystem? fileSystem,
    String? holdingDirectoryPath,
    AppDataPathResolver? pathResolver,
    DateTime Function()? clock,
    SafetyPolicy? safetyPolicy,
    ProtectedLocationsRepository? protectedLocationsRepository,
    PosixMetadataPreserver? metadataPreserver,
  })  : _fileSystem = fileSystem ?? const LocalSafeTrashFileSystem(),
        _explicitHoldingDirectoryPath = holdingDirectoryPath,
        _pathResolver = pathResolver ?? const AppDataPathResolver(),
        _clock = clock ?? _defaultUtcClock,
        _safetyPolicy = safetyPolicy ??
            DefaultSafetyPolicy(
              settingsService: settingsService,
              protectedLocationsRepository: protectedLocationsRepository,
            ),
        _metadataPreserver = metadataPreserver ?? PosixMetadataPreserver();

  static const int _exdevErrno = 18;
  static const int _eaccesErrno = 13;
  static const int _epermErrno = 1;
  static const int _enospcErrno = 28;

  /// Repository for `trash_index` persistence.
  final TrashIndexRepository trashIndexRepository;

  /// Repository for `action_log` persistence.
  final ActionLogRepository actionLogRepository;

  /// Settings service for reading and storing retention configuration.
  final SettingsService settingsService;
  final SafeTrashFileSystem _fileSystem;
  final String? _explicitHoldingDirectoryPath;
  final AppDataPathResolver _pathResolver;
  final DateTime Function() _clock;
  final SafetyPolicy _safetyPolicy;
  final PosixMetadataPreserver _metadataPreserver;
  int _collisionCounter = 0;
  bool _v1MigrationChecked = false;

  static DateTime _defaultUtcClock() => DateTime.now().toUtc();

  bool get _usesStandardLinuxTrash =>
      _explicitHoldingDirectoryPath == null ||
      _explicitHoldingDirectoryPath.trim().isEmpty;

  @override
  Future<String> get holdingDirectoryPath async {
    final explicit = _explicitHoldingDirectoryPath;
    if (explicit != null && explicit.trim().isNotEmpty) {
      return explicit;
    }
    final trashDir = _pathResolver.resolveUserTrashDirectory();
    return _joinPaths(trashDir.path, 'files');
  }

  Future<String?> get _trashInfoDirectoryPath async {
    if (!_usesStandardLinuxTrash) {
      return null;
    }
    final trashDir = _pathResolver.resolveUserTrashDirectory();
    return _joinPaths(trashDir.path, 'info');
  }

  String get _legacyV1HoldingDirectoryPath {
    final appDataDir = _pathResolver.resolveAppDataDirectory();
    return _joinPaths(appDataDir.path, 'holding');
  }

  @override
  Future<int> getRetentionDays() async {
    final stored = await settingsService.getInt(
      SafeTrashService.retentionDaysSettingKey,
    );
    if (stored == null || stored < 1) {
      return SafeTrashService.defaultRetentionDays;
    }
    return stored;
  }

  @override
  Future<void> setRetentionDays(int days) async {
    await _safetyPolicy.ensureWritable(
      entryPoint: SafetyEntryPoint.ui,
      operation: SafetyOperationKind.settingsMutation,
    );
    if (days < 1) {
      throw SafeTrashException(
        SafeTrashErrorCode.invalidArgument,
        'Retention period must be at least 1 day (got $days).',
      );
    }
    return settingsService.setInt(
      SafeTrashService.retentionDaysSettingKey,
      days,
    );
  }

  @override
  Future<int> getDevArtifactRetentionDays() async {
    final stored = await settingsService.getInt(
      SafeTrashService.devArtifactRetentionDaysSettingKey,
    );
    if (stored == null || stored < 1) {
      return SafeTrashService.defaultDevArtifactRetentionDays;
    }
    return stored;
  }

  @override
  Future<void> setDevArtifactRetentionDays(int days) async {
    await _safetyPolicy.ensureWritable(
      entryPoint: SafetyEntryPoint.ui,
      operation: SafetyOperationKind.settingsMutation,
    );
    if (days < 1) {
      throw SafeTrashException(
        SafeTrashErrorCode.invalidArgument,
        'Developer artifact retention period must be at least 1 day (got $days).',
      );
    }
    return settingsService.setInt(
      SafeTrashService.devArtifactRetentionDaysSettingKey,
      days,
    );
  }

  @override
  Future<List<TrashIndexEntry>> listActive() async {
    await _ensureV1MigratedOnce();
    return trashIndexRepository.getActive();
  }

  @override
  Future<TrashIndexEntry> moveToHolding(
    String filePath, {
    int? retentionDays,
    SafetyEntryPoint entryPoint = SafetyEntryPoint.ui,
    SafetyApproval approval = SafetyApproval.confirmed,
    FileIdentitySnapshot? expectedIdentity,
  }) async {
    final trimmedPath = filePath.trim();
    if (trimmedPath.isEmpty) {
      throw const SafeTrashException(
        SafeTrashErrorCode.invalidArgument,
        'File path must not be empty.',
      );
    }
    if (retentionDays != null && retentionDays < 1) {
      throw SafeTrashException(
        SafeTrashErrorCode.invalidArgument,
        'Retention period must be at least 1 day (got $retentionDays).',
      );
    }

    await _safetyPolicy.validateOperation(
      SafetyCheckRequest(
        entryPoint: entryPoint,
        operation: SafetyOperationKind.trash,
        sourcePath: trimmedPath,
        expectedIdentity: expectedIdentity,
        approval: approval,
      ),
    );

    final entityType = await _fileSystem.entityType(trimmedPath);
    if (entityType == FileSystemEntityType.notFound) {
      throw SafeTrashException(
        SafeTrashErrorCode.fileNotFound,
        'Cannot move missing file to holding.',
        path: trimmedPath,
      );
    }
    final isDirectory = entityType == FileSystemEntityType.directory;
    if (entityType != FileSystemEntityType.file && !isDirectory) {
      throw SafeTrashException(
        SafeTrashErrorCode.unsupportedEntity,
        'Only regular files or directories can be moved to holding (found ${entityType.toString()}).',
        path: trimmedPath,
      );
    }

    final int sizeBytes;
    try {
      sizeBytes = isDirectory
          ? await _fileSystem.directorySize(trimmedPath)
          : await _fileSystem.fileSize(trimmedPath);
    } on FileSystemException catch (error) {
      throw _mapFileSystemException(
        error,
        fallbackMessage: 'Failed to read size before moving to holding.',
        path: trimmedPath,
      );
    }

    final holdingDir = await holdingDirectoryPath;
    try {
      await _fileSystem.ensureDirectory(holdingDir);
    } on FileSystemException catch (error) {
      throw _mapFileSystemException(
        error,
        fallbackMessage: 'Failed to prepare holding directory.',
        path: holdingDir,
      );
    }

    final now = _clock().toUtc();
    final holdingPath = await _allocateUniqueHoldingPath(
      holdingDir,
      _baseName(trimmedPath),
      now,
    );

    final pendingLog = await actionLogRepository.insert(
      ActionLogEntry(
        actionType: 'trash',
        targetPath: trimmedPath,
        destinationPath: holdingPath,
        undoData: jsonEncode(<String, Object?>{
          'originalPath': trimmedPath,
          'holdingPath': holdingPath,
          'sizeBytes': sizeBytes,
        }),
        status: ActionLogStatus.pending,
        createdAt: now,
      ),
    );

    var fileMoved = false;
    int? insertedTrashId;
    try {
      await _moveFileSafely(
        sourcePath: trimmedPath,
        destinationPath: holdingPath,
        destinationDir: holdingDir,
        expectedBytes: sizeBytes,
        isDirectory: isDirectory,
      );
      fileMoved = true;

      await _writeTrashInfoIfNeeded(
        holdingPath: holdingPath,
        originalPath: trimmedPath,
        deletedAt: now,
      );

      final effectiveRetentionDays = retentionDays ?? await getRetentionDays();
      final expiresAt = now.add(Duration(days: effectiveRetentionDays));

      final insertedTrash = await trashIndexRepository.insert(
        TrashIndexEntry(
          originalPath: trimmedPath,
          holdingPath: holdingPath,
          sizeBytes: sizeBytes,
          deletedAt: now,
          expiresAt: expiresAt,
          actionLogId: pendingLog.id,
        ),
      );
      insertedTrashId = insertedTrash.id;

      await actionLogRepository.updateStatus(
        pendingLog.id!,
        ActionLogStatus.applied,
      );

      return insertedTrash;
    } catch (error) {
      if (insertedTrashId != null) {
        try {
          await trashIndexRepository.deleteById(insertedTrashId);
        } catch (_) {
          // Best-effort DB rollback; original error takes precedence.
        }
      }
      if (fileMoved) {
        await _bestEffortDeleteTrashInfo(holdingPath);
        await _bestEffortRollbackMove(
          fromPath: holdingPath,
          toPath: trimmedPath,
          destinationDir: _parentDirectory(trimmedPath),
          expectedBytes: sizeBytes,
          isDirectory: isDirectory,
        );
      }
      await actionLogRepository.updateStatus(
        pendingLog.id!,
        ActionLogStatus.failed,
      );
      if (error is SafeTrashException) {
        rethrow;
      }
      if (error is FileSystemException) {
        throw _mapFileSystemException(
          error,
          fallbackMessage: 'Failed to move file to holding.',
          path: trimmedPath,
        );
      }
      rethrow;
    }
  }

  @override
  Future<TrashRestoreResult> restore(
    TrashIndexEntry item, {
    String? destinationPath,
    RestoreDestinationPrompt? onDestinationTaken,
    SafetyEntryPoint entryPoint = SafetyEntryPoint.ui,
  }) async {
    await _safetyPolicy.ensureWritable(
      entryPoint: entryPoint,
      operation: SafetyOperationKind.restore,
      targetPath: destinationPath ?? item.originalPath,
    );
    if (item.id == null) {
      throw const SafeTrashException(
        SafeTrashErrorCode.invalidArgument,
        'Cannot restore a TrashIndexEntry without a database id.',
      );
    }
    if (item.restoredAt != null) {
      throw SafeTrashException(
        SafeTrashErrorCode.alreadyRestored,
        'Trash item has already been restored.',
        path: item.originalPath,
      );
    }
    final holdingEntityType = await _fileSystem.entityType(item.holdingPath);
    if (holdingEntityType == FileSystemEntityType.notFound) {
      throw SafeTrashException(
        SafeTrashErrorCode.holdingFileMissing,
        'Holding file is missing on disk and cannot be restored.',
        path: item.holdingPath,
      );
    }
    final isDirectory = holdingEntityType == FileSystemEntityType.directory;

    var targetPath = destinationPath?.trim().isNotEmpty == true
        ? destinationPath!.trim()
        : item.originalPath;

    if (await _fileSystem.exists(targetPath)) {
      if (destinationPath == null && onDestinationTaken != null) {
        final alternate = await onDestinationTaken(item, targetPath);
        if (alternate == null || alternate.trim().isEmpty) {
          return TrashRestoreResult.destinationTaken(
            entry: item,
            occupiedPath: targetPath,
          );
        }
        targetPath = alternate.trim();
        if (await _fileSystem.exists(targetPath)) {
          return TrashRestoreResult.destinationTaken(
            entry: item,
            occupiedPath: targetPath,
          );
        }
      } else {
        return TrashRestoreResult.destinationTaken(
          entry: item,
          occupiedPath: targetPath,
        );
      }
    }

    final targetParent = _parentDirectory(targetPath);
    try {
      await _fileSystem.ensureDirectory(targetParent);
    } on FileSystemException catch (error) {
      throw _mapFileSystemException(
        error,
        fallbackMessage: 'Failed to prepare restore destination directory.',
        path: targetParent,
      );
    }

    final now = _clock().toUtc();
    final pendingLog = await actionLogRepository.insert(
      ActionLogEntry(
        actionType: 'restore',
        targetPath: item.holdingPath,
        destinationPath: targetPath,
        undoData: jsonEncode(<String, Object?>{
          'trashIndexId': item.id,
          'originalPath': item.originalPath,
          'holdingPath': item.holdingPath,
          'restoredPath': targetPath,
        }),
        status: ActionLogStatus.pending,
        createdAt: now,
      ),
    );

    var fileMoved = false;
    try {
      await _moveFileSafely(
        sourcePath: item.holdingPath,
        destinationPath: targetPath,
        destinationDir: targetParent,
        expectedBytes: item.sizeBytes,
        isDirectory: isDirectory,
      );
      fileMoved = true;

      await trashIndexRepository.markRestored(item.id!, restoredAt: now);
      await _bestEffortDeleteTrashInfo(item.holdingPath);
      await actionLogRepository.updateStatus(
        pendingLog.id!,
        ActionLogStatus.applied,
      );

      return TrashRestoreResult.restored(
        entry: item.copyWith(restoredAt: now),
        restoredPath: targetPath,
      );
    } catch (error) {
      if (fileMoved) {
        await _bestEffortRollbackMove(
          fromPath: targetPath,
          toPath: item.holdingPath,
          destinationDir: _parentDirectory(item.holdingPath),
          expectedBytes: item.sizeBytes,
          isDirectory: isDirectory,
        );
      }
      await actionLogRepository.updateStatus(
        pendingLog.id!,
        ActionLogStatus.failed,
      );
      if (error is SafeTrashException) {
        rethrow;
      }
      if (error is FileSystemException) {
        throw _mapFileSystemException(
          error,
          fallbackMessage: 'Failed to restore file from holding.',
          path: targetPath,
        );
      }
      rethrow;
    }
  }

  @override
  Future<TrashPurgeResult> purgeExpired({
    DateTime? asOf,
    SafetyEntryPoint entryPoint = SafetyEntryPoint.ui,
  }) async {
    await _safetyPolicy.ensureWritable(
      entryPoint: entryPoint,
      operation: SafetyOperationKind.purge,
    );
    final cutoff = (asOf ?? _clock()).toUtc();
    final expired = await trashIndexRepository.getExpired(cutoff);
    // SAF-12: Never automatically purge recoverable personal files.
    final eligible = expired
        .where((entry) => !_isPersonalPath(entry.originalPath))
        .toList(growable: false);
    return _purgeEntries(eligible, timestamp: cutoff);
  }

  static bool _isPersonalPath(String path) {
    final lower = path.toLowerCase();
    const personalSegments = <String>[
      '/documents/',
      '/pictures/',
      '/videos/',
      '/music/',
      '/desktop/',
      '/downloads/',
    ];
    for (final seg in personalSegments) {
      if (lower.contains(seg)) {
        return true;
      }
    }
    return false;
  }

  @override
  Future<TrashPurgeResult> purgeSelected(
    List<TrashIndexEntry> items, {
    required bool userConfirmed,
    SafetyEntryPoint entryPoint = SafetyEntryPoint.ui,
  }) async {
    await _safetyPolicy.ensureWritable(
      entryPoint: entryPoint,
      operation: SafetyOperationKind.purge,
    );
    if (!userConfirmed) {
      throw const SafeTrashException(
        SafeTrashErrorCode.confirmationRequired,
        'Permanent clearing requires explicit user approval.',
      );
    }
    return _purgeEntries(items, timestamp: _clock().toUtc());
  }

  @override
  Future<TrashPurgeResult> emptyRecovery({
    required bool userConfirmed,
    SafetyEntryPoint entryPoint = SafetyEntryPoint.ui,
  }) async {
    await _safetyPolicy.ensureWritable(
      entryPoint: entryPoint,
      operation: SafetyOperationKind.purge,
    );
    if (!userConfirmed) {
      throw const SafeTrashException(
        SafeTrashErrorCode.confirmationRequired,
        'Emptying Recovery permanently requires explicit user approval.',
      );
    }
    final active = await listActive();
    return _purgeEntries(active, timestamp: _clock().toUtc());
  }

  Future<TrashPurgeResult> _purgeEntries(
    List<TrashIndexEntry> entries, {
    required DateTime timestamp,
  }) async {
    final purgedEntries = <TrashIndexEntry>[];
    final failures = <TrashPurgeFailure>[];
    var freedBytes = 0;

    for (final entry in entries) {
      if (entry.restoredAt != null) {
        continue;
      }
      final pendingLog = await actionLogRepository.insert(
        ActionLogEntry(
          actionType: 'purge',
          targetPath: entry.holdingPath,
          undoData: jsonEncode(<String, Object?>{
            'trashIndexId': entry.id,
            'originalPath': entry.originalPath,
            'sizeBytes': entry.sizeBytes,
            'expiredAt': entry.expiresAt.toUtc().toIso8601String(),
          }),
          status: ActionLogStatus.pending,
          createdAt: timestamp,
        ),
      );

      try {
        final holdingType = await _fileSystem.entityType(entry.holdingPath);
        if (holdingType == FileSystemEntityType.directory) {
          await _fileSystem.deleteDirectory(entry.holdingPath);
        } else if (holdingType != FileSystemEntityType.notFound) {
          await _fileSystem.deleteFile(entry.holdingPath);
        }
        await _bestEffortDeleteTrashInfo(entry.holdingPath);

        if (entry.id != null) {
          await trashIndexRepository.deleteById(entry.id!);
        }

        await actionLogRepository.updateStatus(
          pendingLog.id!,
          ActionLogStatus.applied,
        );

        purgedEntries.add(entry);
        freedBytes += entry.sizeBytes;
      } on FileSystemException catch (error) {
        await actionLogRepository.updateStatus(
          pendingLog.id!,
          ActionLogStatus.failed,
        );
        failures.add(
          TrashPurgeFailure(
            entry: entry,
            error: _mapFileSystemException(
              error,
              fallbackMessage: 'Failed to permanently clear item from Recovery.',
              path: entry.holdingPath,
            ),
          ),
        );
      } on SafeTrashException catch (error) {
        await actionLogRepository.updateStatus(
          pendingLog.id!,
          ActionLogStatus.failed,
        );
        failures.add(TrashPurgeFailure(entry: entry, error: error));
      }
    }

    return TrashPurgeResult(
      purgedEntries: purgedEntries,
      failures: failures,
      freedBytes: freedBytes,
    );
  }

  @override
  Future<TrashUndoResult> undoLast({
    RestoreDestinationPrompt? onDestinationTaken,
    SafetyEntryPoint entryPoint = SafetyEntryPoint.ui,
  }) async {
    await _safetyPolicy.ensureWritable(
      entryPoint: entryPoint,
      operation: SafetyOperationKind.restore,
    );
    final recentApplied = await actionLogRepository.getRecent(
      limit: 1,
      status: ActionLogStatus.applied,
    );
    if (recentApplied.isEmpty) {
      return const TrashUndoResult.nothingToUndo();
    }

    final latest = recentApplied.first;
    final now = _clock().toUtc();

    switch (latest.actionType) {
      case 'trash':
        final holdingPath = latest.destinationPath;
        if (holdingPath == null) {
          return TrashUndoResult.notUndoable(
            actionLogEntry: latest,
            message: 'Trash log entry is missing its holding path.',
          );
        }
        final trashEntry = await trashIndexRepository.getByHoldingPath(
          holdingPath,
        );
        if (trashEntry == null) {
          return TrashUndoResult.notUndoable(
            actionLogEntry: latest,
            message: 'Trash index entry no longer exists (possibly purged).',
          );
        }

        final restoreResult = await restore(
          trashEntry,
          onDestinationTaken: onDestinationTaken,
        );
        if (restoreResult.status == RestoreStatus.destinationTaken) {
          return TrashUndoResult.destinationTaken(
            actionLogEntry: latest,
            occupiedPath: restoreResult.occupiedPath!,
          );
        }

        await actionLogRepository.markUndone(latest.id!, undoneAt: now);
        return TrashUndoResult.undone(
          actionLogEntry: latest.copyWith(
            status: ActionLogStatus.undone,
            undoneAt: now,
          ),
          restoredPath: restoreResult.restoredPath,
        );

      case 'restore':
        final restoredPath = latest.destinationPath;
        if (restoredPath == null) {
          return TrashUndoResult.notUndoable(
            actionLogEntry: latest,
            message: 'Restore log entry is missing its destination path.',
          );
        }
        final reTrashed = await moveToHolding(restoredPath);
        await actionLogRepository.markUndone(latest.id!, undoneAt: now);
        return TrashUndoResult.undone(
          actionLogEntry: latest.copyWith(
            status: ActionLogStatus.undone,
            undoneAt: now,
          ),
          restoredPath: reTrashed.holdingPath,
        );

      case 'purge':
        return TrashUndoResult.notUndoable(
          actionLogEntry: latest,
          message: 'Permanently purged items cannot be undone.',
        );

      default:
        return TrashUndoResult.notUndoable(
          actionLogEntry: latest,
          message: 'Action type "${latest.actionType}" cannot be undone.',
        );
    }
  }

  @override
  Future<TrashBatchRestoreResult> restoreBatch(
    List<TrashIndexEntry> items, {
    RestoreConflictStrategy conflictStrategy =
        RestoreConflictStrategy.autoRename,
    RestoreDestinationPrompt? onDestinationTaken,
  }) async {
    final restored = <TrashRestoreResult>[];
    final skipped = <TrashIndexEntry>[];
    final failures = <TrashBatchRestoreFailure>[];
    var restoredBytes = 0;

    for (final item in items) {
      try {
        String? targetOverride;
        if (await _fileSystem.exists(item.originalPath)) {
          switch (conflictStrategy) {
            case RestoreConflictStrategy.autoRename:
              targetOverride = await _allocateSafeRestorePath(item.originalPath);
            case RestoreConflictStrategy.skip:
              skipped.add(item);
              continue;
            case RestoreConflictStrategy.promptOrCancel:
              break;
          }
        }

        final result = await restore(
          item,
          destinationPath: targetOverride,
          onDestinationTaken: onDestinationTaken,
        );
        if (result.status == RestoreStatus.restored) {
          restored.add(result);
          restoredBytes += item.sizeBytes;
        } else {
          skipped.add(item);
        }
      } on SafeTrashException catch (error) {
        failures.add(
          TrashBatchRestoreFailure(entry: item, error: error.message),
        );
      } catch (error) {
        failures.add(
          TrashBatchRestoreFailure(entry: item, error: error.toString()),
        );
      }
    }

    return TrashBatchRestoreResult(
      restored: restored,
      skipped: skipped,
      failures: failures,
      restoredBytes: restoredBytes,
    );
  }

  @override
  Future<RecoveryMigrationResult> migrateV1HoldingItems() async {
    final legacyDir = _legacyV1HoldingDirectoryPath;
    final targetDir = await holdingDirectoryPath;
    if (legacyDir == targetDir) {
      _v1MigrationChecked = true;
      return const RecoveryMigrationResult(
        migratedCount: 0,
        skippedCount: 0,
        failedCount: 0,
        migratedBytes: 0,
      );
    }

    final activeEntries = await trashIndexRepository.getActive();
    final legacyPrefix = legacyDir.endsWith(Platform.pathSeparator)
        ? legacyDir
        : '$legacyDir${Platform.pathSeparator}';
    final v1Items = activeEntries
        .where((e) => e.holdingPath.startsWith(legacyPrefix))
        .toList(growable: false);

    if (v1Items.isEmpty) {
      _v1MigrationChecked = true;
      return const RecoveryMigrationResult(
        migratedCount: 0,
        skippedCount: 0,
        failedCount: 0,
        migratedBytes: 0,
      );
    }

    try {
      await _fileSystem.ensureDirectory(targetDir);
    } on FileSystemException {
      return RecoveryMigrationResult(
        migratedCount: 0,
        skippedCount: 0,
        failedCount: v1Items.length,
        migratedBytes: 0,
      );
    }

    var migratedCount = 0;
    var skippedCount = 0;
    var failedCount = 0;
    var migratedBytes = 0;

    for (final entry in v1Items) {
      if (entry.id == null) {
        skippedCount++;
        continue;
      }
      final entityType = await _fileSystem.entityType(entry.holdingPath);
      if (entityType == FileSystemEntityType.notFound) {
        skippedCount++;
        continue;
      }
      final isDirectory = entityType == FileSystemEntityType.directory;
      final now = _clock().toUtc();
      final newHoldingPath = await _allocateUniqueHoldingPath(
        targetDir,
        _baseName(entry.originalPath),
        now,
      );

      final pendingLog = await actionLogRepository.insert(
        ActionLogEntry(
          actionType: 'migrate_recovery',
          targetPath: entry.holdingPath,
          destinationPath: newHoldingPath,
          undoData: jsonEncode(<String, Object?>{
            'trashIndexId': entry.id,
            'originalPath': entry.originalPath,
            'legacyHoldingPath': entry.holdingPath,
            'newHoldingPath': newHoldingPath,
            'sizeBytes': entry.sizeBytes,
          }),
          status: ActionLogStatus.pending,
          createdAt: now,
        ),
      );

      var moved = false;
      try {
        await _moveFileSafely(
          sourcePath: entry.holdingPath,
          destinationPath: newHoldingPath,
          destinationDir: targetDir,
          expectedBytes: entry.sizeBytes,
          isDirectory: isDirectory,
        );
        moved = true;
        await _writeTrashInfoIfNeeded(
          holdingPath: newHoldingPath,
          originalPath: entry.originalPath,
          deletedAt: entry.deletedAt,
        );
        await trashIndexRepository.updateHoldingPath(entry.id!, newHoldingPath);
        await actionLogRepository.updateStatus(
          pendingLog.id!,
          ActionLogStatus.applied,
        );
        migratedCount++;
        migratedBytes += entry.sizeBytes;
      } catch (_) {
        if (moved) {
          await _bestEffortDeleteTrashInfo(newHoldingPath);
          await _bestEffortRollbackMove(
            fromPath: newHoldingPath,
            toPath: entry.holdingPath,
            destinationDir: _parentDirectory(entry.holdingPath),
            expectedBytes: entry.sizeBytes,
            isDirectory: isDirectory,
          );
        }
        await actionLogRepository.updateStatus(
          pendingLog.id!,
          ActionLogStatus.failed,
        );
        failedCount++;
      }
    }

    _v1MigrationChecked = true;
    return RecoveryMigrationResult(
      migratedCount: migratedCount,
      skippedCount: skippedCount,
      failedCount: failedCount,
      migratedBytes: migratedBytes,
    );
  }

  @override
  Future<RecoverySpaceSummary> getRecoveryStats({
    int potentialSavingsBytes = 0,
  }) async {
    final active = await listActive();
    var heldBytes = 0;
    for (final entry in active) {
      heldBytes += entry.sizeBytes;
    }
    final freedBytes = await getActuallyRecoveredBytes();
    return RecoverySpaceSummary(
      potentialSavingsBytes: potentialSavingsBytes,
      heldInRecoveryBytes: heldBytes,
      actuallyRecoveredBytes: freedBytes,
      activeItemCount: active.length,
    );
  }

  @override
  Future<int> getActuallyRecoveredBytes() async {
    final entries = await actionLogRepository.getRecent(
      limit: 1000000,
      status: ActionLogStatus.applied,
    );
    var freedBytes = 0;
    for (final entry in entries) {
      if (!_permanentFreedActionTypes.contains(entry.actionType)) {
        continue;
      }
      final data = _decodeUndoData(entry.undoData);
      final bytes = _intField(
        data,
        'bytesReclaimed',
        fallback: _intField(data, 'sizeBytes'),
      );
      freedBytes += bytes;
    }
    return freedBytes;
  }

  @override
  Future<List<RecoveryHistoryItem>> getRecoveryHistory({
    String query = '',
    int limit = 200,
  }) async {
    await _ensureV1MigratedOnce();
    final active = await trashIndexRepository.getActive();
    final activeByHolding = <String, TrashIndexEntry>{
      for (final entry in active) entry.holdingPath: entry,
    };
    final activeByLogId = <int, TrashIndexEntry>{
      for (final entry in active)
        if (entry.actionLogId != null) entry.actionLogId!: entry,
    };

    final logs = await actionLogRepository.getRecent(limit: limit * 2);
    final normalizedQuery = query.trim().toLowerCase();
    final items = <RecoveryHistoryItem>[];

    for (final log in logs) {
      if (!_recoveryHistoryActionTypes.contains(log.actionType)) {
        continue;
      }
      final data = _decodeUndoData(log.undoData);
      final originalPath = (data['originalPath'] as String?) ??
          (log.actionType == 'restore' ? log.destinationPath : log.targetPath) ??
          log.targetPath;
      final sizeBytes = _intField(
        data,
        'sizeBytes',
        fallback: _intField(data, 'bytesReclaimed'),
      );

      final activeMatch = (log.id != null ? activeByLogId[log.id!] : null) ??
          (log.destinationPath != null
              ? activeByHolding[log.destinationPath!]
              : null);

      final displayAction = switch (log.actionType) {
        'trash' => 'Moved to Recovery',
        'restore' => 'Restored',
        'purge' => 'Permanently cleared',
        'migrate_recovery' => 'Migrated from V1 holding',
        'automation_purge-expired-trash' => 'Auto-cleared expired Recovery',
        _ => log.actionType,
      };

      if (normalizedQuery.isNotEmpty) {
        final haystack =
            '$originalPath ${log.destinationPath ?? ''} $displayAction ${log.status.storageValue}'
                .toLowerCase();
        if (!haystack.contains(normalizedQuery)) {
          continue;
        }
      }

      items.add(
        RecoveryHistoryItem(
          id: log.id ?? 0,
          actionType: log.actionType,
          displayAction: displayAction,
          originalPath: originalPath,
          destinationPath: log.destinationPath,
          sizeBytes: sizeBytes,
          timestamp: log.createdAt,
          status: log.status.storageValue,
          isRestorable:
              activeMatch != null && log.status == ActionLogStatus.applied,
          trashEntry: activeMatch,
        ),
      );
      if (items.length >= limit) {
        break;
      }
    }

    return items;
  }

  static const Set<String> _permanentFreedActionTypes = <String>{
    'purge',
    'automation_purge-expired-trash',
    'docker_clean',
    'post_update_cleanup',
  };

  static const Set<String> _recoveryHistoryActionTypes = <String>{
    'trash',
    'restore',
    'purge',
    'migrate_recovery',
    'automation_purge-expired-trash',
  };

  Future<void> _ensureV1MigratedOnce() async {
    if (_v1MigrationChecked) {
      return;
    }
    _v1MigrationChecked = true;
    await migrateV1HoldingItems();
  }

  Future<String> _allocateSafeRestorePath(String originalPath) async {
    final parent = _parentDirectory(originalPath);
    final base = _baseName(originalPath);
    final dotIndex = base.lastIndexOf('.');
    final hasExtension = dotIndex > 0;
    final stem = hasExtension ? base.substring(0, dotIndex) : base;
    final ext = hasExtension ? base.substring(dotIndex) : '';

    var attempt = 1;
    while (true) {
      final suffix = attempt == 1 ? ' (restored)' : ' (restored $attempt)';
      final candidate = _joinPaths(parent, '$stem$suffix$ext');
      if (!await _fileSystem.exists(candidate)) {
        return candidate;
      }
      attempt++;
    }
  }

  Future<void> _writeTrashInfoIfNeeded({
    required String holdingPath,
    required String originalPath,
    required DateTime deletedAt,
  }) async {
    final infoDir = await _trashInfoDirectoryPath;
    if (infoDir == null) {
      return;
    }
    try {
      await _fileSystem.ensureDirectory(infoDir);
      final fileName = _baseName(holdingPath);
      final infoPath = _joinPaths(infoDir, '$fileName.trashinfo');
      final encodedPath = _encodeTrashInfoPath(originalPath);
      final formattedDate = _formatTrashInfoDate(deletedAt);
      final content =
          '[Trash Info]\nPath=$encodedPath\nDeletionDate=$formattedDate\n';
      await _fileSystem.writeString(infoPath, content);
    } catch (_) {
      // Never fail a safe move because of auxiliary .trashinfo metadata.
    }
  }

  Future<void> _bestEffortDeleteTrashInfo(String holdingPath) async {
    final infoDir = await _trashInfoDirectoryPath;
    if (infoDir == null) {
      return;
    }
    try {
      final fileName = _baseName(holdingPath);
      final infoPath = _joinPaths(infoDir, '$fileName.trashinfo');
      if (await _fileSystem.exists(infoPath)) {
        await _fileSystem.deleteFile(infoPath);
      }
    } catch (_) {
      // Best-effort cleanup only.
    }
  }

  String _encodeTrashInfoPath(String path) {
    final segments = path.split('/');
    return segments.map(Uri.encodeComponent).join('/');
  }

  String _formatTrashInfoDate(DateTime dt) {
    final utc = dt.toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${utc.year.toString().padLeft(4, '0')}-'
        '${two(utc.month)}-${two(utc.day)}'
        'T${two(utc.hour)}:${two(utc.minute)}:${two(utc.second)}';
  }

  Map<String, Object?> _decodeUndoData(String raw) {
    if (raw.trim().isEmpty) {
      return const <String, Object?>{};
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, Object?>) {
        return decoded;
      }
      if (decoded is Map) {
        return decoded.cast<String, Object?>();
      }
    } catch (_) {
      // Ignore malformed JSON.
    }
    return const <String, Object?>{};
  }

  int _intField(Map<String, Object?> map, String key, {int fallback = 0}) {
    final value = map[key];
    if (value is int) {
      return value;
    }
    if (value is num) {
      return value.toInt();
    }
    return fallback;
  }

  Future<void> _moveFileSafely({
    required String sourcePath,
    required String destinationPath,
    required String destinationDir,
    required int expectedBytes,
    bool isDirectory = false,
  }) async {
    try {
      await _fileSystem.rename(sourcePath, destinationPath);
      return;
    } on FileSystemException catch (error) {
      if (!_isCrossDeviceError(error)) {
        throw _mapFileSystemException(
          error,
          fallbackMessage:
              isDirectory ? 'Failed to move directory.' : 'Failed to move file.',
          path: sourcePath,
        );
      }
    }

    // Cross-device fallback: pre-flight space check -> copy to staging ->
    // verify byte-for-byte -> promote -> delete source only after verification.
    final availableBytes = await _fileSystem.availableSpaceBytes(destinationDir);
    if (availableBytes != null && availableBytes < expectedBytes) {
      throw SafeTrashException(
        SafeTrashErrorCode.insufficientDiskSpace,
        'Insufficient disk space on destination drive '
        '(need $expectedBytes bytes, available $availableBytes bytes).',
        path: destinationDir,
      );
    }

    final preservedMetadata =
        isDirectory ? null : await _metadataPreserver.capture(sourcePath);
    final stagingPath = await _allocateUniqueStagingPath(destinationPath);
    var stagingCreated = false;
    try {
      if (isDirectory) {
        await _fileSystem.copyDirectory(sourcePath, stagingPath);
      } else {
        await _fileSystem.copyFile(sourcePath, stagingPath);
        await _metadataPreserver.apply(stagingPath, preservedMetadata);
      }
      stagingCreated = true;

      final identical = isDirectory
          ? await _fileSystem.verifyDirectoryIdentical(sourcePath, stagingPath)
          : await _fileSystem.verifyIdentical(sourcePath, stagingPath);
      if (!identical) {
        await _bestEffortDelete(stagingPath, isDirectory: isDirectory);
        throw SafeTrashException(
          SafeTrashErrorCode.verificationFailed,
          'Copied ${isDirectory ? 'directory' : 'file'} failed verification; source left untouched.',
          path: sourcePath,
        );
      }

      await _fileSystem.rename(stagingPath, destinationPath);
      stagingCreated = false;
    } on FileSystemException catch (error) {
      if (stagingCreated) {
        await _bestEffortDelete(stagingPath, isDirectory: isDirectory);
      }
      throw _mapFileSystemException(
        error,
        fallbackMessage: 'Cross-device copy failed; source left untouched.',
        path: destinationPath,
      );
    }

    // Source deletion happens ONLY after verified copy is at destinationPath.
    try {
      if (isDirectory) {
        await _fileSystem.deleteDirectory(sourcePath);
      } else {
        await _fileSystem.deleteFile(sourcePath);
      }
    } on FileSystemException catch (error) {
      // Roll back destination copy so we never leave duplicate orphaned files.
      await _bestEffortDelete(destinationPath, isDirectory: isDirectory);
      throw _mapFileSystemException(
        error,
        fallbackMessage:
            'Could not remove source after copy; rolled back destination.',
        path: sourcePath,
      );
    }
  }

  Future<void> _bestEffortRollbackMove({
    required String fromPath,
    required String toPath,
    required String destinationDir,
    required int expectedBytes,
    bool isDirectory = false,
  }) async {
    try {
      if (await _fileSystem.exists(fromPath) &&
          !await _fileSystem.exists(toPath)) {
        await _moveFileSafely(
          sourcePath: fromPath,
          destinationPath: toPath,
          destinationDir: destinationDir,
          expectedBytes: expectedBytes,
          isDirectory: isDirectory,
        );
      }
    } catch (_) {
      // Best-effort rollback only; original exception takes precedence.
    }
  }

  Future<void> _bestEffortDelete(String path, {bool isDirectory = false}) async {
    try {
      if (await _fileSystem.exists(path)) {
        if (isDirectory) {
          await _fileSystem.deleteDirectory(path);
        } else {
          await _fileSystem.deleteFile(path);
        }
      }
    } catch (_) {
      // Ignore cleanup failures during rollback.
    }
  }

  Future<String> _allocateUniqueStagingPath(String destinationPath) async {
    while (true) {
      _collisionCounter += 1;
      final candidate = '$destinationPath.staging.$_collisionCounter';
      if (!await _fileSystem.exists(candidate)) {
        return candidate;
      }
    }
  }

  Future<String> _allocateUniqueHoldingPath(
    String holdingDir,
    String baseName,
    DateTime timestamp,
  ) async {
    final sanitized = _sanitizeFileName(baseName);
    while (true) {
      _collisionCounter += 1;
      final candidateName =
          '${timestamp.millisecondsSinceEpoch}_${_collisionCounter}_$sanitized';
      final candidatePath = _joinPaths(holdingDir, candidateName);
      if (!await _fileSystem.exists(candidatePath) &&
          !await _fileSystem.exists('$candidatePath.staging')) {
        return candidatePath;
      }
    }
  }

  bool _isCrossDeviceError(FileSystemException error) {
    final errno = error.osError?.errorCode;
    if (errno == _exdevErrno) {
      return true;
    }
    final osMessage = error.osError?.message.toLowerCase() ?? '';
    final message = error.message.toLowerCase();
    return osMessage.contains('cross-device') ||
        message.contains('cross-device');
  }

  SafeTrashException _mapFileSystemException(
    FileSystemException error, {
    required String fallbackMessage,
    String? path,
  }) {
    final errno = error.osError?.errorCode;
    final osMessage = error.osError?.message.toLowerCase() ?? '';
    if (errno == _eaccesErrno ||
        errno == _epermErrno ||
        osMessage.contains('permission denied') ||
        osMessage.contains('operation not permitted')) {
      return SafeTrashException(
        SafeTrashErrorCode.permissionDenied,
        '$fallbackMessage (permission denied).',
        path: path ?? error.path,
        cause: error,
      );
    }
    if (errno == _enospcErrno || osMessage.contains('no space left')) {
      return SafeTrashException(
        SafeTrashErrorCode.insufficientDiskSpace,
        '$fallbackMessage (no space left on device).',
        path: path ?? error.path,
        cause: error,
      );
    }
    return SafeTrashException(
      SafeTrashErrorCode.ioError,
      '$fallbackMessage (${error.message}).',
      path: path ?? error.path,
      cause: error,
    );
  }

  String _sanitizeFileName(String name) {
    return name.replaceAll(RegExp(r'[/\\]'), '_');
  }

  String _baseName(String path) {
    final sep = Platform.pathSeparator;
    final normalized =
        path.endsWith(sep) ? path.substring(0, path.length - 1) : path;
    final idx = normalized.lastIndexOf(sep);
    return idx == -1 ? normalized : normalized.substring(idx + 1);
  }

  String _parentDirectory(String path) {
    final sep = Platform.pathSeparator;
    final normalized =
        path.endsWith(sep) ? path.substring(0, path.length - 1) : path;
    final idx = normalized.lastIndexOf(sep);
    if (idx <= 0) {
      return sep;
    }
    return normalized.substring(0, idx);
  }

  String _joinPaths(String base, String child) {
    final sep = Platform.pathSeparator;
    final normalizedBase =
        base.endsWith(sep) ? base.substring(0, base.length - 1) : base;
    return '$normalizedBase$sep$child';
  }
}
