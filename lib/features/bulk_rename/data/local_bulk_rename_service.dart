import 'dart:io';

import '../../../core/database/repositories/unified_index_repository.dart';
import '../../../core/operations/operation_models.dart';
import '../../../core/operations/operation_pipeline.dart';
import '../../../core/operations/operation_scheduler.dart';
import '../../../core/safety/safety_models.dart';
import '../../../core/safety/safety_policy.dart';
import '../../../core/services/protected_location_checker.dart';
import '../../media_review/data/media_metadata_extractor.dart';
import '../domain/bulk_rename_models.dart';
import '../domain/bulk_rename_service.dart';
import 'rename_cycle_planner.dart';
import 'rename_rule_engine.dart';

/// Signature for probing whether [directoryPath] resides on a case-insensitive
/// filesystem.
typedef CaseInsensitiveDirectoryProbe = Future<bool> Function(
  String directoryPath,
);

/// Pure-Dart local implementation of [BulkRenameService] (`REN-01` to `REN-08`).
class LocalBulkRenameService implements BulkRenameService {
  /// Creates a [LocalBulkRenameService].
  LocalBulkRenameService({
    required this.operationPipeline,
    required this.safetyPolicy,
    this.operationScheduler,
    this.indexRepository,
    this.metadataExtractor,
    CaseInsensitiveDirectoryProbe? caseInsensitiveProbe,
    DateTime Function()? clock,
  }) : _caseInsensitiveProbe =
           caseInsensitiveProbe ?? _defaultCaseInsensitiveProbe,
       _clock = clock ?? DateTime.now,
       _ruleEngine = RenameRuleEngine(clock: clock);

  /// Central operation pipeline for renames and batch undo.
  final OperationPipeline operationPipeline;

  /// Optional global operation scheduler for queuing & progress visibility.
  final OperationScheduler? operationScheduler;

  /// Central safety policy for protected path checks.
  final SafetyPolicy safetyPolicy;

  /// Optional unified index repository for fast metadata lookup.
  final UnifiedIndexRepository? indexRepository;

  /// Optional local media metadata extractor for EXIF / video / audio tags.
  final MediaMetadataExtractor? metadataExtractor;

  final CaseInsensitiveDirectoryProbe _caseInsensitiveProbe;
  final DateTime Function() _clock;
  final RenameRuleEngine _ruleEngine;
  final RenameCyclePlanner _cyclePlanner = const RenameCyclePlanner();

  @override
  Future<List<BulkRenameItemInput>> loadItems(List<String> paths) async {
    final seen = <String>{};
    final result = <BulkRenameItemInput>[];

    for (final rawPath in paths) {
      final normalized = ProtectedLocationChecker.normalizePath(rawPath);
      if (normalized.isEmpty || !seen.add(normalized)) {
        continue;
      }

      final stat = await FileStat.stat(normalized);
      if (stat.type == FileSystemEntityType.notFound) {
        continue;
      }
      final isDir = stat.type == FileSystemEntityType.directory;
      final indexed = await indexRepository?.getByPath(normalized);
      final analysis = indexed?.id == null
          ? null
          : await indexRepository?.getAnalysis(indexed!.id!);

      var isProtected = false;
      try {
        await safetyPolicy.validateOperation(
          SafetyCheckRequest(
            entryPoint: SafetyEntryPoint.ui,
            operation: SafetyOperationKind.rename,
            sourcePath: normalized,
            approval: SafetyApproval.confirmed,
          ),
        );
      } on SafetyPolicyException {
        isProtected = true;
      }

      DateTime? dateTaken;
      var width = analysis?.mediaWidth;
      var height = analysis?.mediaHeight;
      var durationMs = analysis?.mediaDurationMs;
      final mediaType = isDir
          ? null
          : MediaMetadataExtractor.classifyPath(normalized);
      if (!isDir && mediaType != null && metadataExtractor != null) {
        try {
          final extracted = await metadataExtractor!.extract(
            path: normalized,
            type: mediaType,
            modifiedAt: stat.modified,
          );
          dateTaken = extracted.dateTaken;
          width ??= extracted.width;
          height ??= extracted.height;
          durationMs ??= extracted.durationMs;
        } catch (_) {
          // Best-effort local metadata extraction; fall back to file stat.
        }
      }

      result.add(
        BulkRenameItemInput(
          path: normalized,
          isDirectory: isDir,
          sizeBytes: indexed?.logicalSizeBytes ?? stat.size,
          modifiedAt: stat.modified,
          dateTaken: dateTaken ?? stat.modified,
          width: width,
          height: height,
          durationMs: durationMs,
          category: indexed?.category,
          isProtected: isProtected,
        ),
      );
    }
    return result;
  }

  @override
  Future<BulkRenamePreview> preview(
    List<BulkRenameItemInput> items,
    BulkRenameRuleConfig config,
  ) async {
    final context = await _inspectDirectories(items);
    return _ruleEngine.buildPreview(
      items: items,
      config: config,
      existingSiblingsByDir: context.siblingsByDir,
      caseInsensitiveDirs: context.caseInsensitiveDirs,
    );
  }

  @override
  Future<BulkRenameExecutionResult> apply({
    required List<BulkRenameItemInput> items,
    required BulkRenameRuleConfig config,
    required OperationApproval approval,
    SafetyEntryPoint entryPoint = SafetyEntryPoint.ui,
  }) async {
    if (!approval.userApproved) {
      return const BulkRenameExecutionResult(
        succeeded: false,
        renamedCount: 0,
        errorMessage: 'Explicit user confirmation is required before renaming.',
      );
    }

    final context = await _inspectDirectories(items);
    final currentPreview = _ruleEngine.buildPreview(
      items: items,
      config: config,
      existingSiblingsByDir: context.siblingsByDir,
      caseInsensitiveDirs: context.caseInsensitiveDirs,
    );

    if (currentPreview.hasBlockingIssues) {
      return const BulkRenameExecutionResult(
        succeeded: false,
        renamedCount: 0,
        errorMessage:
            'Resolve invalid names or filename conflicts before renaming.',
      );
    }

    final changedItems = currentPreview.items
        .where((i) => i.isChanged && !i.isBlocking)
        .toList(growable: false);
    if (changedItems.isEmpty) {
      return const BulkRenameExecutionResult(
        succeeded: true,
        renamedCount: 0,
      );
    }

    final batchId = _clock().toUtc().microsecondsSinceEpoch.toString();
    final plannedSteps = _cyclePlanner.planSteps(
      items: changedItems,
      batchId: batchId,
      caseInsensitiveDirs: context.caseInsensitiveDirs,
      existingSiblingsByDir: context.siblingsByDir,
    );

    final request = OperationRequest(
      kind: PipelineOperationKind.rename,
      entryPoint: entryPoint,
      items: [
        for (final step in plannedSteps)
          OperationRequestItem(
            sourcePath: step.sourcePath,
            destinationPath: step.destinationPath,
            actionType: 'bulk_rename',
            extraUndoData: step.vacatedSourcePath == null
                ? null
                : <String, Object?>{
                    'vacated_source': step.vacatedSourcePath,
                  },
          ),
      ],
    );

    final plan = await operationPipeline.preparePlan(request);
    final checks = await operationPipeline.runChecks(plan);
    if (!checks.passed) {
      return BulkRenameExecutionResult(
        succeeded: false,
        renamedCount: 0,
        operationId: plan.operationId,
        errorMessage: checks.blockingIssues.isNotEmpty
            ? checks.blockingIssues.first.message
            : 'Pre-flight safety check failed.',
      );
    }

    final OperationExecutionResult execResult;
    if (operationScheduler != null) {
      final scheduled = operationScheduler!.submitPlan(
        plan,
        approval: approval,
      );
      execResult = await scheduled.result;
    } else {
      execResult = await operationPipeline.executePlan(
        plan,
        approval: approval,
      );
    }

    final succeeded =
        execResult.status == OperationJournalStatus.completed &&
        execResult.failedCount == 0;
    return BulkRenameExecutionResult(
      succeeded: succeeded,
      renamedCount: succeeded ? changedItems.length : 0,
      operationId: execResult.operationId,
      supportsUndo: execResult.supportsUndo && execResult.completedCount > 0,
      operationResult: execResult,
      errorMessage: execResult.errorMessage,
    );
  }

  @override
  Future<OperationUndoResult> undoBatch(String operationId) {
    return operationPipeline.undoBatch(operationId);
  }

  Future<_DirectoryContext> _inspectDirectories(
    List<BulkRenameItemInput> items,
  ) async {
    final parentDirs = <String>{
      for (final item in items) _parentDirectory(item.path),
    };
    final siblingsByDir = <String, Set<String>>{};
    final caseInsensitiveDirs = <String>{};

    for (final dirPath in parentDirs) {
      final siblings = <String>{};
      final dir = Directory(dirPath);
      if (await dir.exists()) {
        await for (final entity in dir.list(followLinks: false)) {
          siblings.add(_basename(entity.path));
        }
        if (await _caseInsensitiveProbe(dirPath)) {
          caseInsensitiveDirs.add(dirPath);
        }
      }
      siblingsByDir[dirPath] = siblings;
    }

    return _DirectoryContext(
      siblingsByDir: siblingsByDir,
      caseInsensitiveDirs: caseInsensitiveDirs,
    );
  }

  /// Read-only probe that checks if an existing entry in [dirPath] resolves
  /// under a case-swapped name without creating or modifying any file.
  static Future<bool> _defaultCaseInsensitiveProbe(String dirPath) async {
    final dir = Directory(dirPath);
    if (!await dir.exists()) {
      return false;
    }
    final exactNames = <String>{};
    await for (final entity in dir.list(followLinks: false)) {
      exactNames.add(_basename(entity.path));
    }
    for (final name in exactNames) {
      final swapped = _swapFirstAsciiLetter(name);
      if (swapped == null || exactNames.contains(swapped)) {
        continue;
      }
      final probePath = dirPath == '/' ? '/$swapped' : '$dirPath/$swapped';
      final stat = await FileStat.stat(probePath);
      if (stat.type != FileSystemEntityType.notFound) {
        return true;
      }
    }
    return false;
  }

  static String? _swapFirstAsciiLetter(String name) {
    for (var i = 0; i < name.length; i++) {
      final code = name.codeUnitAt(i);
      if (code >= 0x41 && code <= 0x5A) {
        return name.substring(0, i) +
            String.fromCharCode(code + 32) +
            name.substring(i + 1);
      }
      if (code >= 0x61 && code <= 0x7A) {
        return name.substring(0, i) +
            String.fromCharCode(code - 32) +
            name.substring(i + 1);
      }
    }
    return null;
  }

  static String _parentDirectory(String path) {
    final idx = path.lastIndexOf('/');
    if (idx <= 0) {
      return '/';
    }
    return path.substring(0, idx);
  }

  static String _basename(String path) {
    final idx = path.lastIndexOf('/');
    if (idx < 0 || idx == path.length - 1) {
      return path;
    }
    return path.substring(idx + 1);
  }
}

class _DirectoryContext {
  const _DirectoryContext({
    required this.siblingsByDir,
    required this.caseInsensitiveDirs,
  });

  final Map<String, Set<String>> siblingsByDir;
  final Set<String> caseInsensitiveDirs;
}
