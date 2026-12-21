import 'dart:io';

import '../../../core/database/repositories/action_log_repository.dart';
import '../../../core/services/safe_file_mover.dart';
import '../../../core/services/safe_trash_service.dart';
import '../../../core/services/settings_service.dart';
import '../../automation/data/local_sorting_rule_service.dart';
import '../../automation/domain/sorting_rule_models.dart';
import '../../automation/domain/sorting_rule_service.dart';
import '../domain/downloads_inbox_models.dart';
import '../domain/downloads_inbox_service.dart';

/// Local filesystem implementation of [DownloadsInboxService].
class LocalDownloadsInboxService implements DownloadsInboxService {
  /// Creates a [LocalDownloadsInboxService].
  LocalDownloadsInboxService({
    required this.safeTrashService,
    required this.settingsService,
    required ActionLogRepository actionLogRepository,
    required this.sortingRuleService,
    SafeFileMover? fileMover,
  }) : _fileMover =
            fileMover ?? SafeFileMover(actionLogRepository: actionLogRepository);

  /// Safe Trash service for confirmed deletions.
  final SafeTrashService safeTrashService;

  /// Settings service persisting custom Downloads folder path.
  final SettingsService settingsService;

  /// Sorting rule service used to suggest destinations.
  final SortingRuleService sortingRuleService;
  final SafeFileMover _fileMover;

  @override
  Future<String> getDownloadsFolderPath() async {
    final saved = await settingsService.getString(
      DownloadsInboxService.downloadsPathKey,
    );
    if (saved != null && saved.trim().isNotEmpty) {
      return saved.trim();
    }
    final home = Platform.environment['HOME'];
    if (home != null && home.isNotEmpty) {
      return '$home${Platform.pathSeparator}Downloads';
    }
    return 'Downloads';
  }

  @override
  Future<void> setDownloadsFolderPath(String path) {
    return settingsService.setString(
      DownloadsInboxService.downloadsPathKey,
      path.trim(),
    );
  }

  @override
  Future<List<DownloadsInboxItem>> loadInboxItems({String? folderPath}) async {
    final targetPath = folderPath ?? await getDownloadsFolderPath();
    final dir = Directory(targetPath);
    if (!await dir.exists()) {
      return const <DownloadsInboxItem>[];
    }

    final rules = await sortingRuleService.loadRules(onlyEnabled: true);
    final items = <DownloadsInboxItem>[];

    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) {
        continue;
      }
      final name = _basename(entity.path);
      if (name.startsWith('.')) {
        continue;
      }
      final stat = await entity.stat();
      if (stat.type != FileSystemEntityType.file) {
        continue;
      }
      final dot = name.lastIndexOf('.');
      final ext = (dot >= 0 && dot < name.length - 1)
          ? name.substring(dot + 1).toLowerCase()
          : '';

      final matchedRule = await sortingRuleService.matchFile(
        fileName: name,
        modifiedAt: stat.modified,
        rules: rules,
      );

      final suggestedDest = _resolveSuggestedDestination(
        ext: ext,
        matchedRule: matchedRule,
        downloadsPath: targetPath,
      );

      items.add(
        DownloadsInboxItem(
          path: entity.path,
          name: name,
          extension: ext,
          sizeBytes: stat.size,
          modifiedAt: stat.modified,
          categoryLabel: _classifyLabel(ext),
          matchedRule: matchedRule,
          suggestedDestination: suggestedDest,
        ),
      );
    }

    // Newest arrivals first.
    items.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
    return items;
  }

  String? _resolveSuggestedDestination({
    required String ext,
    required SortingRule? matchedRule,
    required String downloadsPath,
  }) {
    if (matchedRule != null &&
        matchedRule.actionType == RuleActionType.moveToFolder) {
      return LocalSortingRuleService.resolveDestinationPath(
        matchedRule.destination,
        baseFolder: downloadsPath,
      );
    }
    final parent = Directory(downloadsPath).parent.path;
    switch (_classifyLabel(ext)) {
      case 'PDF':
      case 'Document':
      case 'Spreadsheet':
      case 'Text':
        return '$parent${Platform.pathSeparator}Documents';
      case 'Photo':
        return '$parent${Platform.pathSeparator}Pictures';
      case 'Audio':
        return '$parent${Platform.pathSeparator}Music';
      case 'Video':
        return '$parent${Platform.pathSeparator}Videos';
      default:
        return null;
    }
  }

  static String _classifyLabel(String ext) {
    if (ext == 'pdf') return 'PDF';
    if (const {'png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp', 'heic'}.contains(ext)) {
      return 'Photo';
    }
    if (const {'mp3', 'wav', 'flac', 'aac', 'ogg', 'm4a', 'opus'}.contains(ext)) {
      return 'Audio';
    }
    if (const {'mp4', 'mkv', 'avi', 'mov', 'webm'}.contains(ext)) {
      return 'Video';
    }
    if (const {'csv', 'tsv', 'xlsx', 'xls', 'ods'}.contains(ext)) {
      return 'Spreadsheet';
    }
    if (const {'txt', 'md', 'log', 'rtf'}.contains(ext)) {
      return 'Text';
    }
    if (const {'doc', 'docx', 'odt', 'ppt', 'pptx', 'odp'}.contains(ext)) {
      return 'Document';
    }
    if (const {'zip', 'tar', 'gz', 'xz', '7z', 'rar'}.contains(ext)) {
      return 'Archive';
    }
    if (const {'deb', 'rpm', 'appimage', 'iso'}.contains(ext)) {
      return 'Installer';
    }
    return 'File';
  }

  @override
  Future<DownloadsInboxUndoRecord> fileItem(
    DownloadsInboxItem item, {
    required String destinationDir,
  }) async {
    final record = await _fileMover.moveFile(
      sourcePath: item.path,
      destinationDir: destinationDir,
      actionType: 'downloads_inbox_file',
    );
    return DownloadsInboxUndoRecord(
      item: item,
      decision: DownloadsInboxDecision.file,
      moveRecord: record,
    );
  }

  @override
  Future<DownloadsInboxUndoRecord> deleteItem(DownloadsInboxItem item) async {
    final entry = await safeTrashService.moveToHolding(item.path);
    return DownloadsInboxUndoRecord(
      item: item,
      decision: DownloadsInboxDecision.delete,
      trashEntry: entry,
    );
  }

  @override
  Future<void> undoAction(DownloadsInboxUndoRecord record) async {
    switch (record.decision) {
      case DownloadsInboxDecision.keep:
        return;
      case DownloadsInboxDecision.file:
        final moveRecord = record.moveRecord;
        if (moveRecord != null) {
          await _fileMover.undoMove(moveRecord);
        }
      case DownloadsInboxDecision.delete:
        final trashEntry = record.trashEntry;
        if (trashEntry != null) {
          await safeTrashService.restore(trashEntry);
        }
    }
  }

  @override
  Future<String?> pickFolder({String? initialPath}) {
    return sortingRuleService.pickDestinationFolder(initialPath: initialPath);
  }

  static String _basename(String path) {
    final idx = path.lastIndexOf(Platform.pathSeparator);
    return idx < 0 ? path : path.substring(idx + 1);
  }
}
