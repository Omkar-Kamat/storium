import 'dart:convert';
import 'dart:io';

import '../../../core/database/models/action_log_entry.dart';
import '../../../core/database/models/media_index_entry.dart';
import '../../../core/database/models/trash_index_entry.dart';
import '../../../core/database/repositories/action_log_repository.dart';
import '../../../core/database/repositories/media_index_repository.dart';
import '../../../core/database/repositories/operation_journal_repository.dart';
import '../../../core/database/repositories/protected_locations_repository.dart';
import '../../../core/database/repositories/trash_index_repository.dart';
import '../../../core/operations/operation_models.dart';
import '../../../core/operations/operation_pipeline.dart';
import '../../../core/operations/operation_scheduler.dart';
import '../../../core/safety/safety_models.dart';
import '../../../core/safety/safety_policy.dart';
import '../../../core/services/protected_location_checker.dart';
import '../../../core/services/safe_trash_file_system.dart';
import '../../../core/services/safe_trash_service.dart';
import '../../../core/services/settings_service.dart';
import '../domain/folder_target_models.dart';
import '../domain/folder_target_service.dart';
import '../domain/media_index_service.dart';
import '../domain/media_models.dart';

/// Local implementation of [FolderTargetService] supporting atomic same-drive
/// moves, verified cross-device (`EXDEV`) moves, read-only/low-space error
/// reporting, name-clash resolution, optional date subfolders, and SQLite undo.
class LocalFolderTargetService implements FolderTargetService {
  /// Creates a [LocalFolderTargetService].
  LocalFolderTargetService({
    required this.settingsService,
    required this.actionLogRepository,
    required this.mediaIndexRepository,
    this.protectedLocationsRepository,
    this.mediaIndexService,
    this.folderPicker,
    SafeTrashFileSystem? fileSystem,
    DateTime Function()? clock,
    OperationPipeline? operationPipeline,
    OperationScheduler? operationScheduler,
  })  : _fileSystem = fileSystem ?? const LocalSafeTrashFileSystem(),
        _clock = clock ?? _defaultUtcClock {
    final safetyPolicy = DefaultSafetyPolicy(
      settingsService: settingsService,
      protectedLocationsRepository: protectedLocationsRepository,
    );
    final pipeline = operationPipeline ??
        DefaultOperationPipeline(
          safetyPolicy: safetyPolicy,
          fileSystem: SafeTrashOperationFileSystem(fileSystem: _fileSystem),
          journalRepository: InMemoryOperationJournalRepository(),
          actionLogRepository: _NoopFolderActionLogRepository(),
          trashIndexRepository: _NoopFolderTrashIndexRepository(),
          holdingDirectoryPath: Directory.systemTemp.path,
          clock: _clock,
        );
    _operationPipeline = pipeline;
    _operationScheduler =
        operationScheduler ??
        DefaultOperationScheduler(pipeline: pipeline, clock: _clock);
  }

  static const int _eaccesErrno = 13;
  static const int _epermErrno = 1;
  static const int _enospcErrno = 28;
  static const int _erofsErrno = 30;

  /// Settings service persisting configured folder targets.
  final SettingsService settingsService;

  /// Action log repository recording every move and undo.
  final ActionLogRepository actionLogRepository;

  /// Media index repository kept in sync when files move.
  final MediaIndexRepository mediaIndexRepository;

  /// Optional repository of user-protected locations.
  final ProtectedLocationsRepository? protectedLocationsRepository;

  /// Optional media index service used for native folder picking.
  final MediaIndexService? mediaIndexService;

  /// Optional override folder picker for testing.
  final Future<String?> Function({String? initialPath})? folderPicker;
  final SafeTrashFileSystem _fileSystem;
  final DateTime Function() _clock;
  late final OperationPipeline _operationPipeline;
  late final OperationScheduler _operationScheduler;

  static DateTime _defaultUtcClock() => DateTime.now().toUtc();

  @override
  Future<List<FolderTarget>> loadTargets() async {
    final raw = await settingsService.getString(
      FolderTargetService.targetsSettingKey,
    );
    if (raw == null || raw.trim().isEmpty) {
      return const <FolderTarget>[];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List<Object?>) {
        return const <FolderTarget>[];
      }
      final targets = <FolderTarget>[];
      for (final item in decoded) {
        if (item is Map<Object?, Object?>) {
          final map = <String, Object?>{
            for (final entry in item.entries)
              if (entry.key is String) entry.key! as String: entry.value,
          };
          final parsed = FolderTarget.fromJson(map);
          if (parsed.path.trim().isNotEmpty && parsed.id.trim().isNotEmpty) {
            targets.add(parsed);
          }
        }
      }
      return _sortTargets(targets);
    } catch (_) {
      return const <FolderTarget>[];
    }
  }

  @override
  Future<void> saveTargets(List<FolderTarget> targets) async {
    final sorted = _sortTargets(targets);
    final payload = jsonEncode(
      sorted.map((target) => target.toJson()).toList(growable: false),
    );
    await settingsService.setString(
      FolderTargetService.targetsSettingKey,
      payload,
    );
  }

  @override
  Future<String?> pickFolder({String? initialPath}) async {
    final picker = folderPicker;
    if (picker != null) {
      return picker(initialPath: initialPath);
    }
    final mediaService = mediaIndexService;
    if (mediaService != null) {
      return mediaService.pickFolder(initialPath: initialPath);
    }
    return null;
  }

  @override
  Future<FolderMoveResult> moveItems(
    List<MediaItem> items, {
    required FolderTarget target,
    NameClashPrompt? onNameClash,
  }) async {
    if (items.isEmpty) {
      return FolderMoveResult(
        target: target,
        movedItems: const <MovedItemRecord>[],
        skippedPaths: const <String>[],
        failures: const <FolderMoveFailure>[],
      );
    }

    final movedItems = <MovedItemRecord>[];
    final skippedPaths = <String>[];
    final failures = <FolderMoveFailure>[];
    NameClashAction? stickyClashAction;

    for (final item in items) {
      final sourceExists = await _fileSystem.exists(item.path);
      if (!sourceExists) {
        failures.add(
          FolderMoveFailure(
            item: item,
            reason: FolderMoveFailureReason.sourceMissing,
            message: 'Source file no longer exists: ${item.name}',
          ),
        );
        continue;
      }

      final sourceType = await _fileSystem.entityType(item.path);
      if (sourceType != FileSystemEntityType.file) {
        failures.add(
          FolderMoveFailure(
            item: item,
            reason: FolderMoveFailureReason.failed,
            message: '${item.name} is not a regular file and cannot be moved.',
          ),
        );
        continue;
      }

      final checker = await ProtectedLocationChecker.load(
        protectedLocationsRepository,
        settingsService: settingsService,
      );
      final protectedMatch = checker.check(
        item.path,
        operation: ProtectedOperation.filing,
      );
      if (protectedMatch != null) {
        failures.add(
          FolderMoveFailure(
            item: item,
            reason: FolderMoveFailureReason.failed,
            message: '${item.name}: ${protectedMatch.reason}',
          ),
        );
        continue;
      }

      final destDir = _resolveDestinationDirectory(target, item);
      try {
        await _fileSystem.ensureDirectory(destDir);
      } on FileSystemException catch (error) {
        failures.add(_mapFileSystemFailure(item, destDir, error));
        continue;
      } catch (error) {
        failures.add(
          FolderMoveFailure(
            item: item,
            reason: FolderMoveFailureReason.failed,
            message: 'Could not prepare destination folder $destDir: $error',
          ),
        );
        continue;
      }

      var finalDestPath = _joinPaths(destDir, item.name);
      if (finalDestPath == item.path) {
        skippedPaths.add(item.path);
        continue;
      }

      if (await _fileSystem.exists(finalDestPath)) {
        final action = stickyClashAction ??
            (onNameClash != null
                ? await onNameClash(item.path, finalDestPath)
                : NameClashAction.rename);

        if (action == null || action == NameClashAction.skip) {
          skippedPaths.add(item.path);
          continue;
        }
        if (action == NameClashAction.skipAll) {
          stickyClashAction = NameClashAction.skipAll;
          skippedPaths.add(item.path);
          continue;
        }
        if (action == NameClashAction.renameAll) {
          stickyClashAction = NameClashAction.renameAll;
        }

        finalDestPath = await _nextAvailablePath(destDir, item.name);
      }

      final moveError = await _moveFileSafely(
        item: item,
        sourcePath: item.path,
        destinationPath: finalDestPath,
        destinationDir: destDir,
      );
      if (moveError != null) {
        failures.add(moveError);
        continue;
      }

      final logEntry = await actionLogRepository.insert(
        ActionLogEntry(
          actionType: 'move_to_folder',
          targetPath: item.path,
          destinationPath: finalDestPath,
          undoData: jsonEncode(<String, Object?>{
            'originalPath': item.path,
            'destinationPath': finalDestPath,
            'originalFolder': item.folder,
            'targetId': target.id,
            'targetName': target.name,
            'sizeBytes': item.sizeBytes,
          }),
          createdAt: _clock(),
        ),
      );

      await _updateMediaIndexAfterMove(
        item: item,
        oldPath: item.path,
        newPath: finalDestPath,
        newFolder: destDir,
      );

      movedItems.add(
        MovedItemRecord(
          item: item,
          originalPath: item.path,
          destinationPath: finalDestPath,
          actionLogId: logEntry.id ?? 0,
        ),
      );
    }

    return FolderMoveResult(
      target: target,
      movedItems: movedItems,
      skippedPaths: skippedPaths,
      failures: failures,
    );
  }

  @override
  Future<FolderUndoResult> undoMoves(List<MovedItemRecord> records) async {
    if (records.isEmpty) {
      return const FolderUndoResult(
        restoredItems: <MovedItemRecord>[],
        failedMessages: <String>[],
      );
    }

    final restored = <MovedItemRecord>[];
    final failedMessages = <String>[];

    for (final record in records.reversed) {
      final destExists = await _fileSystem.exists(record.destinationPath);
      if (!destExists) {
        failedMessages.add(
          'Cannot undo ${record.item.name}: file is no longer at '
          '${record.destinationPath}.',
        );
        continue;
      }

      if (await _fileSystem.exists(record.originalPath)) {
        failedMessages.add(
          'Cannot restore ${record.item.name}: a file already exists at '
          '${record.originalPath}.',
        );
        continue;
      }

      try {
        await _fileSystem.ensureDirectory(record.item.folder);
      } catch (error) {
        failedMessages.add(
          'Cannot prepare original folder ${record.item.folder}: $error',
        );
        continue;
      }

      final moveError = await _moveFileSafely(
        item: record.item,
        sourcePath: record.destinationPath,
        destinationPath: record.originalPath,
        destinationDir: record.item.folder,
      );
      if (moveError != null) {
        failedMessages.add(moveError.message);
        continue;
      }

      await _updateMediaIndexAfterMove(
        item: record.item,
        oldPath: record.destinationPath,
        newPath: record.originalPath,
        newFolder: record.item.folder,
      );

      if (record.actionLogId > 0) {
        await actionLogRepository.markUndone(
          record.actionLogId,
          undoneAt: _clock(),
        );
      }
      restored.add(record);
    }

    return FolderUndoResult(
      restoredItems: restored,
      failedMessages: failedMessages,
    );
  }

  Future<FolderMoveFailure?> _moveFileSafely({
    required MediaItem item,
    required String sourcePath,
    required String destinationPath,
    required String destinationDir,
  }) async {
    try {
      final plan = await _operationPipeline.preparePlan(
        OperationRequest(
          kind: PipelineOperationKind.move,
          entryPoint: SafetyEntryPoint.ui,
          items: <OperationRequestItem>[
            OperationRequestItem(
              sourcePath: sourcePath,
              destinationPath: destinationPath,
              allowedDestinationRoot: destinationDir,
            ),
          ],
        ),
      );
      final checks = await _operationPipeline.runChecks(plan);
      if (!checks.passed) {
        final issue = checks.blockingIssues.first;
        return _mapOperationFailure(item, issue.code, issue.message);
      }
      final handle = _operationScheduler.submitPlan(
        plan,
        approval: const OperationApproval(userApproved: true),
        priority: OperationPriority.userImmediate,
      );
      final result = await handle.result;
      final outcome = result.stepOutcomes.isEmpty
          ? null
          : result.stepOutcomes.first;
      if (outcome != null && outcome.status == OperationStepStatus.committed) {
        return null;
      }
      return _mapOperationFailure(
        item,
        outcome?.failureCode ?? OperationFailureCode.other,
        outcome?.errorMessage ??
            result.errorMessage ??
            'Could not move ${item.name}.',
      );
    } catch (error) {
      return FolderMoveFailure(
        item: item,
        reason: FolderMoveFailureReason.failed,
        message: 'Could not move ${item.name}: $error',
      );
    }
  }

  FolderMoveFailure _mapOperationFailure(
    MediaItem item,
    OperationFailureCode code,
    String message,
  ) {
    final reason = switch (code) {
      OperationFailureCode.diskFull => FolderMoveFailureReason.insufficientSpace,
      OperationFailureCode.permissionDenied =>
        FolderMoveFailureReason.readOnlyDestination,
      OperationFailureCode.verificationFailed =>
        FolderMoveFailureReason.crossDeviceFailed,
      _ => FolderMoveFailureReason.failed,
    };
    return FolderMoveFailure(item: item, reason: reason, message: message);
  }

  Future<void> _updateMediaIndexAfterMove({
    required MediaItem item,
    required String oldPath,
    required String newPath,
    required String newFolder,
  }) async {
    final existing = await mediaIndexRepository.getByPath(oldPath);
    await mediaIndexRepository.deleteByPaths(<String>[oldPath]);
    final newName = _basename(newPath);
    final entry = existing == null
        ? MediaIndexEntry(
            path: newPath,
            name: newName,
            folder: newFolder,
            mediaType: item.type.storageValue,
            sizeBytes: item.sizeBytes,
            modifiedAt: item.modifiedAt,
            dateTaken: item.dateTaken,
            durationMs: item.durationMs,
            width: item.width,
            height: item.height,
            thumbnailPath: item.thumbnailPath,
            previewClipPath: item.previewClipPath,
            indexedAt: _clock(),
          )
        : MediaIndexEntry(
            path: newPath,
            name: newName,
            folder: newFolder,
            mediaType: existing.mediaType,
            sizeBytes: existing.sizeBytes,
            modifiedAt: existing.modifiedAt,
            dateTaken: existing.dateTaken,
            durationMs: existing.durationMs,
            width: existing.width,
            height: existing.height,
            thumbnailPath: existing.thumbnailPath,
            previewClipPath: existing.previewClipPath,
            indexedAt: _clock(),
          );
    await mediaIndexRepository.upsert(entry);
  }

  FolderMoveFailure _mapFileSystemFailure(
    MediaItem item,
    String destinationDir,
    FileSystemException error,
  ) {
    final errno = error.osError?.errorCode;
    final lowerMsg = error.message.toLowerCase();
    if (errno == _eaccesErrno ||
        errno == _epermErrno ||
        errno == _erofsErrno ||
        lowerMsg.contains('read-only') ||
        lowerMsg.contains('permission denied')) {
      return FolderMoveFailure(
        item: item,
        reason: FolderMoveFailureReason.readOnlyDestination,
        message:
            'Destination folder is read-only or permission was denied: $destinationDir',
      );
    }
    if (errno == _enospcErrno || lowerMsg.contains('no space')) {
      return FolderMoveFailure(
        item: item,
        reason: FolderMoveFailureReason.insufficientSpace,
        message:
            'Not enough free space on the destination drive to move ${item.name}.',
      );
    }
    return FolderMoveFailure(
      item: item,
      reason: FolderMoveFailureReason.failed,
      message: 'Could not move ${item.name}: ${error.message}',
    );
  }

  String _resolveDestinationDirectory(FolderTarget target, MediaItem item) {
    final date = item.dateTaken.toLocal();
    final year = date.year.toString().padLeft(4, '0');
    final month = date.month.toString().padLeft(2, '0');

    return switch (target.dateSubfolderMode) {
      DateSubfolderMode.none => target.path,
      DateSubfolderMode.year => _joinPaths(target.path, year),
      DateSubfolderMode.yearMonth => _joinPaths(
          _joinPaths(target.path, year),
          '$year-$month',
        ),
    };
  }

  Future<String> _nextAvailablePath(String directory, String fileName) async {
    final dotIndex = fileName.lastIndexOf('.');
    final hasExtension = dotIndex > 0 && dotIndex < fileName.length - 1;
    final stem = hasExtension ? fileName.substring(0, dotIndex) : fileName;
    final ext = hasExtension ? fileName.substring(dotIndex) : '';

    var suffix = 1;
    while (true) {
      final candidateName = '$stem ($suffix)$ext';
      final candidatePath = _joinPaths(directory, candidateName);
      if (!await _fileSystem.exists(candidatePath)) {
        return candidatePath;
      }
      suffix++;
    }
  }

  List<FolderTarget> _sortTargets(List<FolderTarget> input) {
    final copy = List<FolderTarget>.from(input);
    copy.sort((a, b) {
      if (a.isPinned != b.isPinned) {
        return a.isPinned ? -1 : 1;
      }
      return a.sortOrder.compareTo(b.sortOrder);
    });
    return <FolderTarget>[
      for (var i = 0; i < copy.length; i++) copy[i].copyWith(sortOrder: i),
    ];
  }

  static String _joinPaths(String left, String right) {
    final trimmedLeft = left.endsWith('/') ? left.substring(0, left.length - 1) : left;
    final trimmedRight =
        right.startsWith('/') ? right.substring(1) : right;
    return '$trimmedLeft/$trimmedRight';
  }

  static String _basename(String path) {
    final index = path.lastIndexOf('/');
    if (index == -1 || index == path.length - 1) {
      return path;
    }
    return path.substring(index + 1);
  }
}

class _NoopFolderTrashIndexRepository implements TrashIndexRepository {
  @override
  Future<void> deleteById(int id) async {}

  @override
  Future<List<TrashIndexEntry>> getActive() async => const <TrashIndexEntry>[];

  @override
  Future<TrashIndexEntry?> getByHoldingPath(String holdingPath) async => null;

  @override
  Future<TrashIndexEntry?> getById(int id) async => null;

  @override
  Future<List<TrashIndexEntry>> getExpired(DateTime asOf) async =>
      const <TrashIndexEntry>[];

  @override
  Future<int> getTotalActiveBytes() async => 0;

  @override
  Future<TrashIndexEntry> insert(TrashIndexEntry entry) async => entry;

  @override
  Future<void> markRestored(int id, {DateTime? restoredAt}) async {}

  @override
  Future<void> updateHoldingPath(int id, String newHoldingPath) async {}
}

class _NoopFolderActionLogRepository implements ActionLogRepository {
  int _nextId = 1;

  @override
  Future<ActionLogEntry?> getById(int id) async => null;

  @override
  Future<List<ActionLogEntry>> getByTargetPath(String targetPath) async =>
      const <ActionLogEntry>[];

  @override
  Future<List<ActionLogEntry>> getRecent({
    int limit = 50,
    ActionLogStatus? status,
  }) async =>
      const <ActionLogEntry>[];

  @override
  Future<ActionLogEntry> insert(ActionLogEntry entry) async =>
      entry.copyWith(id: _nextId++);

  @override
  Future<void> markUndone(int id, {DateTime? undoneAt}) async {}

  @override
  Future<void> updateStatus(
    int id,
    ActionLogStatus status, {
    DateTime? undoneAt,
  }) async {}
}
