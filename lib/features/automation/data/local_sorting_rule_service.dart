import 'dart:io';

import '../../../core/database/models/trash_index_entry.dart';
import '../../../core/database/repositories/action_log_repository.dart';
import '../../../core/database/repositories/protected_locations_repository.dart';
import '../../../core/database/repositories/rules_repository.dart';
import '../../../core/safety/safety.dart';
import '../../../core/services/safe_file_mover.dart';
import '../../../core/services/safe_trash_service.dart';
import '../../../core/services/settings_service.dart';
import '../domain/sorting_rule_models.dart';
import '../domain/sorting_rule_service.dart';

/// Local filesystem + SQLite implementation of [SortingRuleService].
class LocalSortingRuleService implements SortingRuleService {
  /// Creates a [LocalSortingRuleService].
  LocalSortingRuleService({
    required this.rulesRepository,
    required ActionLogRepository actionLogRepository,
    required this.safeTrashService,
    this.protectedLocationsRepository,
    this.settingsService,
    SafeFileMover? fileMover,
    DateTime Function()? clock,
    SafetyPolicy? safetyPolicy,
  })  : _fileMover = fileMover ??
            SafeFileMover(
              actionLogRepository: actionLogRepository,
              safetyPolicy: safetyPolicy,
              settingsService: settingsService,
              protectedLocationsRepository: protectedLocationsRepository,
            ),
        _clock = clock ?? DateTime.now,
        _safetyPolicy = safetyPolicy ??
            DefaultSafetyPolicy(
              settingsService: settingsService,
              protectedLocationsRepository: protectedLocationsRepository,
            );

  /// Repository persisting rules in SQLite.
  final RulesRepository rulesRepository;

  /// Safe Trash service for confirmed delete actions.
  final SafeTrashService safeTrashService;

  /// Optional repository of user-protected locations.
  final ProtectedLocationsRepository? protectedLocationsRepository;

  /// Optional settings service used to read legacy `never_touch_folders`.
  final SettingsService? settingsService;
  final SafeFileMover _fileMover;
  final DateTime Function() _clock;
  final SafetyPolicy _safetyPolicy;

  @override
  Future<List<SortingRule>> loadRules({bool onlyEnabled = false}) async {
    final entries = await rulesRepository.getAll(onlyEnabled: onlyEnabled);
    return entries.map(SortingRule.fromEntry).toList(growable: false);
  }

  @override
  Future<SortingRule> saveRule(SortingRule rule) async {
    final now = _clock().toUtc();
    if (rule.id == null) {
      final inserted = await rulesRepository.insert(
        rule.copyWith(createdAt: now, updatedAt: now).toEntry(),
      );
      return SortingRule.fromEntry(inserted);
    }
    final updated = rule.copyWith(updatedAt: now);
    await rulesRepository.update(updated.toEntry());
    return updated;
  }

  @override
  Future<void> setRuleEnabled(int id, {required bool isEnabled}) {
    return rulesRepository.setEnabled(
      id,
      isEnabled: isEnabled,
      updatedAt: _clock().toUtc(),
    );
  }

  @override
  Future<void> deleteRule(int id) {
    return rulesRepository.deleteById(id);
  }

  @override
  Future<SortingRule?> matchFile({
    required String fileName,
    required DateTime modifiedAt,
    List<SortingRule>? rules,
  }) async {
    final activeRules = rules ?? await loadRules(onlyEnabled: true);
    final now = _clock();
    for (final rule in activeRules) {
      if (rule.matches(fileName: fileName, modifiedAt: modifiedAt, now: now)) {
        return rule;
      }
    }
    return null;
  }

  @override
  Future<List<RuleMatchCandidate>> previewMatches({
    required String folderPath,
    List<SortingRule>? rules,
  }) async {
    final dir = Directory(folderPath);
    if (!await dir.exists()) {
      return const <RuleMatchCandidate>[];
    }

    final checker = await ProtectedLocationChecker.load(
      protectedLocationsRepository,
      settingsService: settingsService,
    );
    if (checker.isProtected(
      folderPath,
      operation: ProtectedOperation.automation,
    )) {
      return const <RuleMatchCandidate>[];
    }

    final activeRules =
        (rules ?? await loadRules(onlyEnabled: true))
            .where((r) => r.isEnabled)
            .toList(growable: false);
    if (activeRules.isEmpty) {
      return const <RuleMatchCandidate>[];
    }

    final now = _clock();
    final candidates = <RuleMatchCandidate>[];
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) {
        continue;
      }
      if (checker.isProtected(
        entity.path,
        operation: ProtectedOperation.automation,
      )) {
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

      for (final rule in activeRules) {
        if (rule.matches(fileName: name, modifiedAt: stat.modified, now: now)) {
          final dest = rule.actionType == RuleActionType.moveToFolder
              ? resolveDestinationPath(
                  rule.destination,
                  baseFolder: folderPath,
                )
              : null;
          candidates.add(
            RuleMatchCandidate(
              path: entity.path,
              name: name,
              sizeBytes: stat.size,
              modifiedAt: stat.modified,
              rule: rule,
              resolvedDestination: dest,
            ),
          );
          break;
        }
      }
    }

    candidates.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return candidates;
  }

  @override
  Future<RuleApplyResult> applyMatches(List<RuleMatchCandidate> candidates) async {
    await _safetyPolicy.ensureWritable(
      entryPoint: SafetyEntryPoint.automation,
      operation: SafetyOperationKind.automation,
    );
    final movedRecords = <SafeMoveRecord>[];
    final trashedEntries = <TrashIndexEntry>[];
    final failures = <String>[];
    final checker = await ProtectedLocationChecker.load(
      protectedLocationsRepository,
      settingsService: settingsService,
    );

    for (final candidate in candidates) {
      final protectedMatch = checker.check(
        candidate.path,
        operation: ProtectedOperation.automation,
      );
      if (protectedMatch != null) {
        failures.add('${candidate.name}: ${protectedMatch.reason}');
        continue;
      }
      try {
        switch (candidate.rule.actionType) {
          case RuleActionType.moveToFolder:
            final dest = candidate.resolvedDestination ??
                resolveDestinationPath(candidate.rule.destination);
            if (dest == null || dest.isEmpty) {
              failures.add('No destination configured for "${candidate.rule.name}".');
              continue;
            }
            final record = await _fileMover.moveFile(
              sourcePath: candidate.path,
              destinationDir: dest,
              actionType: 'rule_move',
              extraUndoData: <String, Object?>{
                'ruleId': candidate.rule.id,
                'ruleName': candidate.rule.name,
              },
            );
            movedRecords.add(record);
          case RuleActionType.stageToTrash:
            final entry = await safeTrashService.moveToHolding(candidate.path);
            trashedEntries.add(entry);
        }
      } catch (error) {
        failures.add('${candidate.name}: $error');
      }
    }

    return RuleApplyResult(
      movedRecords: movedRecords,
      trashedEntries: trashedEntries,
      failures: failures,
    );
  }

  @override
  Future<void> undoApply(RuleApplyResult result) async {
    for (final record in result.movedRecords.reversed) {
      await _fileMover.undoMove(record);
    }
    for (final entry in result.trashedEntries.reversed) {
      await safeTrashService.restore(entry);
    }
  }

  @override
  Future<String?> pickDestinationFolder({String? initialPath}) async {
    final startDir = initialPath ?? Platform.environment['HOME'] ?? '/';
    try {
      final zenity = await Process.run('zenity', <String>[
        '--file-selection',
        '--directory',
        '--title=Select Rule Destination Folder',
        '--filename=$startDir/',
      ]);
      if (zenity.exitCode == 0) {
        final out = (zenity.stdout as String).trim();
        if (out.isNotEmpty) {
          return out;
        }
      }
    } catch (_) {
      // Fall back to kdialog if zenity is unavailable.
    }

    try {
      final kdialog = await Process.run('kdialog', <String>[
        '--getexistingdirectory',
        startDir,
        '--title',
        'Select Rule Destination Folder',
      ]);
      if (kdialog.exitCode == 0) {
        final out = (kdialog.stdout as String).trim();
        if (out.isNotEmpty) {
          return out;
        }
      }
    } catch (_) {
      // Ignore if neither dialog tool is installed.
    }
    return null;
  }

  /// Resolves a rule destination (absolute path or friendly folder name like
  /// `Finance`) into a concrete directory path.
  static String? resolveDestinationPath(
    String? destination, {
    String? baseFolder,
  }) {
    final trimmed = destination?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return null;
    }
    if (trimmed.startsWith(Platform.pathSeparator)) {
      return trimmed;
    }
    if (trimmed.startsWith('~/')) {
      final home = Platform.environment['HOME'] ?? '';
      return home.isEmpty ? trimmed : '$home/${trimmed.substring(2)}';
    }
    if (baseFolder != null && baseFolder.isNotEmpty) {
      final parent = Directory(baseFolder).parent.path;
      final docsCandidate = '$parent${Platform.pathSeparator}Documents';
      if (Directory(docsCandidate).existsSync()) {
        return '$docsCandidate${Platform.pathSeparator}$trimmed';
      }
      return '$parent${Platform.pathSeparator}$trimmed';
    }
    final home = Platform.environment['HOME'];
    if (home != null && home.isNotEmpty) {
      return '$home${Platform.pathSeparator}Documents${Platform.pathSeparator}$trimmed';
    }
    return trimmed;
  }

  static String _basename(String path) {
    final idx = path.lastIndexOf(Platform.pathSeparator);
    return idx < 0 ? path : path.substring(idx + 1);
  }
}
