import 'dart:convert';
import 'dart:io';

import '../../../core/database/models/action_log_entry.dart';
import '../../../core/database/models/media_index_entry.dart';
import '../../../core/database/models/trash_index_entry.dart';
import '../../../core/database/repositories/action_log_repository.dart';
import '../../../core/database/repositories/media_index_repository.dart';
import '../../../core/database/repositories/trash_index_repository.dart';
import '../../../core/services/safe_file_mover.dart';
import '../../../core/services/safe_trash_models.dart';
import '../../../core/services/safe_trash_service.dart';
import '../../../core/utils/byte_formatter.dart';
import '../domain/activity_models.dart';
import '../domain/activity_service.dart';

/// Pure-Dart [ActivityService] backed by SQLite repositories, [SafeTrashService],
/// and [SafeFileMover].
class LocalActivityService implements ActivityService {
  /// Creates a [LocalActivityService].
  LocalActivityService({
    required this._actionLogRepository,
    required this._trashIndexRepository,
    required this._safeTrashService,
    required this._fileMover,
    this._mediaIndexRepository,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final ActionLogRepository _actionLogRepository;
  final TrashIndexRepository _trashIndexRepository;
  final SafeTrashService _safeTrashService;
  final SafeFileMover _fileMover;
  final MediaIndexRepository? _mediaIndexRepository;
  final DateTime Function() _clock;

  static const Set<String> _moveActionTypes = <String>{
    'move_to_folder',
    'move_audio',
    'move_document',
    'downloads_inbox_file',
    'rule_move',
  };

  @override
  Future<List<ActivityItem>> loadActivities({
    ActivityTypeFilter typeFilter = ActivityTypeFilter.all,
    ActivityDateFilter dateFilter = ActivityDateFilter.allTime,
    int limit = 250,
  }) async {
    final entries = await _actionLogRepository.getRecent(limit: limit);
    final activeTrash = await _trashIndexRepository.getActive();
    final activeActionLogIds = <int>{
      for (final entry in activeTrash)
        if (entry.actionLogId != null) entry.actionLogId!,
    };
    final activeHoldingPaths = <String>{
      for (final entry in activeTrash) entry.holdingPath,
    };

    final nowLocal = _clock().toLocal();
    final cutoffUtc = _dateCutoffUtc(dateFilter, nowLocal);

    final items = <ActivityItem>[];
    for (final entry in entries) {
      if (cutoffUtc != null && entry.createdAt.isBefore(cutoffUtc)) {
        continue;
      }
      final mapped = _mapEntry(
        entry,
        activeActionLogIds: activeActionLogIds,
        activeHoldingPaths: activeHoldingPaths,
      );
      if (!typeFilter.matches(mapped.category)) {
        continue;
      }
      items.add(mapped);
    }
    return items;
  }

  @override
  Future<WeeklyReportSummary> getWeeklyReport({DateTime? asOf}) async {
    final periodEnd = (asOf ?? _clock()).toUtc();
    final periodStart = periodEnd.subtract(const Duration(days: 7));
    final entries = await _actionLogRepository.getRecent(limit: 1000);

    var spaceRecovered = 0;
    var itemsSorted = 0;
    var updatesInstalled = 0;
    var totalActions = 0;

    for (final entry in entries) {
      if (entry.createdAt.isBefore(periodStart) ||
          entry.createdAt.isAfter(periodEnd)) {
        continue;
      }
      if (entry.status != ActionLogStatus.applied) {
        continue;
      }
      totalActions++;

      final data = _decodeUndoData(entry.undoData);
      if (entry.actionType == 'trash') {
        spaceRecovered += _intField(data, 'sizeBytes');
      } else if (entry.actionType == 'post_update_cleanup' ||
          entry.actionType == 'automation_safe-junk-cleanup' ||
          entry.actionType == 'automation_purge-expired-trash') {
        spaceRecovered += _intField(
          data,
          'bytesReclaimed',
          fallback: _intField(data, 'sizeBytes'),
        );
      } else if (_moveActionTypes.contains(entry.actionType)) {
        itemsSorted++;
      } else if (entry.actionType == 'install_updates') {
        updatesInstalled += _intField(data, 'succeededCount', fallback: 1);
      } else if (entry.actionType == 'automation_install-updates') {
        updatesInstalled += _intField(data, 'itemsAffected');
      }
    }

    return WeeklyReportSummary(
      periodStart: periodStart,
      periodEnd: periodEnd,
      spaceRecoveredBytes: spaceRecovered,
      itemsSortedCount: itemsSorted,
      updatesInstalledCount: updatesInstalled,
      totalActionsCount: totalActions,
    );
  }

  @override
  Future<ActivityUndoResult> undoActivity(ActivityItem item) async {
    if (!item.canUndo) {
      return const ActivityUndoResult(
        success: false,
        message: 'This action cannot be undone.',
      );
    }

    if (item.actionType == 'trash') {
      return _undoTrash(item);
    }

    if (_moveActionTypes.contains(item.actionType)) {
      return _undoMove(item);
    }

    if (item.actionType == 'git_branch_delete') {
      return _undoBranchDelete(item);
    }

    return const ActivityUndoResult(
      success: false,
      message: 'Undo is not supported for this action type.',
    );
  }

  Future<ActivityUndoResult> _undoTrash(ActivityItem item) async {
    final active = await _trashIndexRepository.getActive();
    TrashIndexEntry? match;
    for (final entry in active) {
      if (entry.actionLogId == item.id ||
          (item.destinationPath != null &&
              entry.holdingPath == item.destinationPath)) {
        match = entry;
        break;
      }
    }

    if (match == null) {
      return const ActivityUndoResult(
        success: false,
        message: 'Trashed item is no longer in Safe Trash.',
      );
    }

    try {
      final result = await _safeTrashService.restore(match);
      if (result.status == RestoreStatus.restored) {
        await _actionLogRepository.markUndone(item.id, undoneAt: _clock().toUtc());
        return ActivityUndoResult(
          success: true,
          message: 'Restored ${_baseName(result.restoredPath ?? match.originalPath)}.',
        );
      }
      return ActivityUndoResult(
        success: false,
        message: result.occupiedPath != null
            ? 'Destination already occupied: ${result.occupiedPath}'
            : 'Could not restore trashed item.',
      );
    } catch (error) {
      return ActivityUndoResult(
        success: false,
        message: 'Restore failed: $error',
      );
    }
  }

  Future<ActivityUndoResult> _undoMove(ActivityItem item) async {
    final data = _decodeUndoData(item.undoData);
    final originalPath =
        (data['originalPath'] as String?) ?? item.targetPath;
    final destinationPath =
        (data['destinationPath'] as String?) ?? item.destinationPath;
    if (destinationPath == null || destinationPath.isEmpty) {
      return const ActivityUndoResult(
        success: false,
        message: 'Missing destination path for undo.',
      );
    }

    try {
      final restoredPath = await _fileMover.undoMove(
        SafeMoveRecord(
          originalPath: originalPath,
          destinationPath: destinationPath,
          sizeBytes: _intField(data, 'sizeBytes', fallback: item.bytesAffected),
          actionLogId: item.id,
        ),
      );
      final existingMedia = await _mediaIndexRepository?.getByPath(destinationPath);
      if (existingMedia != null) {
        await _mediaIndexRepository?.deleteByPaths(<String>[destinationPath]);
        await _mediaIndexRepository?.upsert(
          MediaIndexEntry(
            path: restoredPath,
            name: _baseName(restoredPath),
            folder: _parentFolderPath(restoredPath),
            mediaType: existingMedia.mediaType,
            sizeBytes: existingMedia.sizeBytes,
            modifiedAt: existingMedia.modifiedAt,
            dateTaken: existingMedia.dateTaken,
            indexedAt: _clock().toUtc(),
            durationMs: existingMedia.durationMs,
            width: existingMedia.width,
            height: existingMedia.height,
            thumbnailPath: existingMedia.thumbnailPath,
            previewClipPath: existingMedia.previewClipPath,
          ),
        );
      }
      await _actionLogRepository.markUndone(item.id, undoneAt: _clock().toUtc());
      return ActivityUndoResult(
        success: true,
        message: 'Moved ${_baseName(restoredPath)} back.',
      );
    } catch (error) {
      return ActivityUndoResult(
        success: false,
        message: 'Undo failed: $error',
      );
    }
  }

  Future<ActivityUndoResult> _undoBranchDelete(ActivityItem item) async {
    final data = _decodeUndoData(item.undoData);
    final repoPath = (data['repoPath'] as String?) ?? item.targetPath;
    final branchName =
        (data['branchName'] as String?) ?? item.destinationPath ?? '';
    final commitId = (data['commitId'] as String?) ?? '';

    if (repoPath.isEmpty || branchName.isEmpty || commitId.isEmpty) {
      return const ActivityUndoResult(
        success: false,
        message: 'Missing branch metadata for undo.',
      );
    }

    try {
      final result = await Process.run(
        'git',
        <String>['branch', branchName, commitId],
        workingDirectory: repoPath,
        environment: const <String, String>{'GIT_TERMINAL_PROMPT': '0'},
      );
      if (result.exitCode == 0) {
        await _actionLogRepository.markUndone(
          item.id,
          undoneAt: _clock().toUtc(),
        );
        return ActivityUndoResult(
          success: true,
          message: 'Recreated branch "$branchName".',
        );
      }
      final err = (result.stderr is String ? result.stderr as String : '').trim();
      return ActivityUndoResult(
        success: false,
        message: err.isEmpty ? 'Failed to recreate branch "$branchName".' : err,
      );
    } catch (error) {
      return ActivityUndoResult(
        success: false,
        message: 'Undo failed: $error',
      );
    }
  }

  DateTime? _dateCutoffUtc(ActivityDateFilter filter, DateTime nowLocal) {
    return switch (filter) {
      ActivityDateFilter.allTime => null,
      ActivityDateFilter.today => DateTime(
          nowLocal.year,
          nowLocal.month,
          nowLocal.day,
        ).toUtc(),
      ActivityDateFilter.last7Days =>
        nowLocal.subtract(const Duration(days: 7)).toUtc(),
      ActivityDateFilter.last30Days =>
        nowLocal.subtract(const Duration(days: 30)).toUtc(),
    };
  }

  ActivityItem _mapEntry(
    ActionLogEntry entry, {
    required Set<int> activeActionLogIds,
    required Set<String> activeHoldingPaths,
  }) {
    final data = _decodeUndoData(entry.undoData);
    final sizeBytes = _intField(
      data,
      'sizeBytes',
      fallback: _intField(data, 'bytesReclaimed'),
    );
    final id = entry.id ?? 0;

    final ActivityCategory category;
    final String title;
    final String subtitle;
    var canUndo = false;

    if (entry.actionType == 'trash') {
      category = ActivityCategory.cleanupAndTrash;
      title = 'Moved to Safe Trash';
      final sizeText =
          sizeBytes > 0 ? ' (${ByteFormatter.format(sizeBytes)})' : '';
      subtitle = '${_baseName(entry.targetPath)}$sizeText';
      canUndo = entry.status == ActionLogStatus.applied &&
          (activeActionLogIds.contains(id) ||
              (entry.destinationPath != null &&
                  activeHoldingPaths.contains(entry.destinationPath)));
    } else if (entry.actionType == 'restore') {
      category = ActivityCategory.cleanupAndTrash;
      title = 'Restored from Safe Trash';
      subtitle = _baseName(entry.destinationPath ?? entry.targetPath);
    } else if (entry.actionType == 'purge') {
      category = ActivityCategory.cleanupAndTrash;
      title = 'Purged expired trash';
      subtitle = _baseName(entry.targetPath);
    } else if (_moveActionTypes.contains(entry.actionType)) {
      category = ActivityCategory.mediaAndSorting;
      title = switch (entry.actionType) {
        'move_audio' => 'Filed audio track',
        'move_document' => 'Filed document',
        'downloads_inbox_file' => 'Triaged from Downloads',
        'rule_move' => 'Sorted by rule',
        _ => 'Filed to folder',
      };
      final dest = entry.destinationPath;
      subtitle = dest != null && dest.isNotEmpty
          ? '${_baseName(entry.targetPath)} → ${_parentFolderName(dest)}'
          : _baseName(entry.targetPath);
      canUndo = entry.status == ActionLogStatus.applied &&
          dest != null &&
          dest.isNotEmpty;
    } else if (entry.actionType == 'install_updates') {
      category = ActivityCategory.updates;
      final count = _intField(data, 'succeededCount');
      title = count > 0 ? 'Installed $count update(s)' : 'Update run';
      subtitle = entry.targetPath;
    } else if (entry.actionType == 'post_update_cleanup') {
      category = ActivityCategory.updates;
      title = 'Post-update system cleanup';
      subtitle = entry.targetPath;
    } else if (entry.actionType.startsWith('automation_')) {
      category = ActivityCategory.automation;
      final taskName = entry.actionType.substring('automation_'.length);
      title = 'Automatic run: $taskName';
      subtitle = (data['summary'] as String?) ?? entry.targetPath;
    } else if (entry.actionType == 'git_branch_delete') {
      category = ActivityCategory.cleanupAndTrash;
      final branchName =
          (data['branchName'] as String?) ?? entry.destinationPath ?? '';
      final commitId = (data['commitId'] as String?) ?? '';
      final shortCommit =
          commitId.length > 7 ? commitId.substring(0, 7) : commitId;
      title = 'Deleted Git branch';
      subtitle =
          '$branchName ($shortCommit) in ${_baseName(entry.targetPath)}';
      canUndo = entry.status == ActionLogStatus.applied &&
          branchName.isNotEmpty &&
          commitId.isNotEmpty;
    } else {
      category = ActivityCategory.cleanupAndTrash;
      title = entry.actionType;
      subtitle = entry.targetPath;
    }

    return ActivityItem(
      id: id,
      actionType: entry.actionType,
      category: category,
      title: title,
      subtitle: subtitle,
      targetPath: entry.targetPath,
      destinationPath: entry.destinationPath,
      bytesAffected: sizeBytes,
      status: entry.status,
      createdAt: entry.createdAt,
      undoneAt: entry.undoneAt,
      canUndo: canUndo,
      undoData: entry.undoData,
    );
  }

  static Map<String, Object?> _decodeUndoData(String raw) {
    if (raw.trim().isEmpty) {
      return const <String, Object?>{};
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, Object?>) {
        return decoded;
      }
      if (decoded is Map) {
        return decoded.map(
          (key, value) => MapEntry(key.toString(), value),
        );
      }
    } catch (_) {
      // Ignore malformed JSON.
    }
    return const <String, Object?>{};
  }

  static int _intField(
    Map<String, Object?> map,
    String key, {
    int fallback = 0,
  }) {
    final value = map[key];
    if (value is int) {
      return value;
    }
    if (value is num) {
      return value.toInt();
    }
    return fallback;
  }

  static String _baseName(String path) {
    final sep = Platform.pathSeparator;
    final idx = path.lastIndexOf(sep);
    if (idx < 0 || idx == path.length - 1) {
      return path;
    }
    return path.substring(idx + 1);
  }

  static String _parentFolderPath(String path) {
    final sep = Platform.pathSeparator;
    final fileIdx = path.lastIndexOf(sep);
    if (fileIdx <= 0) {
      return '';
    }
    return path.substring(0, fileIdx);
  }

  static String _parentFolderName(String path) {
    final sep = Platform.pathSeparator;
    final fileIdx = path.lastIndexOf(sep);
    if (fileIdx <= 0) {
      return path;
    }
    final parent = path.substring(0, fileIdx);
    final parentIdx = parent.lastIndexOf(sep);
    if (parentIdx < 0) {
      return parent;
    }
    return parent.substring(parentIdx + 1);
  }
}
