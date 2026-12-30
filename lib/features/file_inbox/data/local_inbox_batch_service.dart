import 'dart:io';

import '../../../core/database/models/favourite_folder_entry.dart';
import '../../../core/database/repositories/favourite_folders_repository.dart';
import '../../../core/database/repositories/inbox_items_repository.dart';
import '../../../core/database/repositories/protected_locations_repository.dart';
import '../../../core/database/repositories/reviewed_markers_repository.dart';
import '../../../core/operations/operation_models.dart';
import '../../../core/operations/operation_pipeline.dart';
import '../../../core/operations/operation_scheduler.dart';
import '../../../core/safety/safety_models.dart';
import '../../../core/services/learned_filing_preferences_models.dart';
import '../../../core/services/learned_filing_preferences_service.dart';
import '../../../core/services/protected_location_checker.dart';
import '../../../core/services/settings_service.dart';
import '../../media_review/domain/folder_target_models.dart';
import '../domain/file_inbox_models.dart';
import '../domain/file_inbox_service.dart';
import '../domain/inbox_batch_plan_models.dart';
import '../domain/inbox_batch_service.dart';

/// Pure-Dart [InboxBatchService] backed by [OperationPipeline],
/// [OperationScheduler], [LearnedFilingPreferencesService], and
/// [FavouriteFoldersRepository] (`INB-03` to `INB-11`).
class LocalInboxBatchService implements InboxBatchService {
  /// Creates a [LocalInboxBatchService].
  LocalInboxBatchService({
    required this.fileInboxService,
    required this.favouriteFoldersRepository,
    required this.inboxItemsRepository,
    required this.reviewedMarkersRepository,
    required this.operationPipeline,
    required this.operationScheduler,
    required this.settingsService,
    this.protectedLocationsRepository,
    this.learnedFilingPreferencesService,
    this.defaultHomeDirectory,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// Base File Inbox service for keep, Recovery, and folder picking.
  final FileInboxService fileInboxService;

  /// Repository storing configured Folder Targets.
  final FavouriteFoldersRepository favouriteFoldersRepository;

  /// Repository storing inbox item states.
  final InboxItemsRepository inboxItemsRepository;

  /// Repository storing keep-in-place reviewed markers.
  final ReviewedMarkersRepository reviewedMarkersRepository;

  /// Shared V3 transactional operation pipeline (`INB-11`).
  final OperationPipeline operationPipeline;

  /// Global operation scheduler (`INB-11`).
  final OperationScheduler operationScheduler;

  /// Settings service for safety/sync-folder checks.
  final SettingsService settingsService;

  /// Optional protected locations repository.
  final ProtectedLocationsRepository? protectedLocationsRepository;

  /// Optional local learned filing preferences service (`INB-03`).
  final LearnedFilingPreferencesService? learnedFilingPreferencesService;

  /// Optional home directory override for deterministic testing.
  final String? defaultHomeDirectory;

  final DateTime Function() _clock;
  int _planSeq = 0;

  @override
  Future<List<FavouriteFolderEntry>> getFolderTargets() {
    return favouriteFoldersRepository.getAll();
  }

  @override
  Future<FavouriteFolderEntry> addFolderTarget({
    required String path,
    String? label,
  }) async {
    final normalized = _normalizeDirPath(path);
    if (normalized.isEmpty) {
      throw ArgumentError('Folder path cannot be empty.');
    }
    final dir = Directory(normalized);
    if (!await dir.exists()) {
      throw FileSystemException('Folder does not exist', normalized);
    }
    final existing = await favouriteFoldersRepository.getAll();
    for (final entry in existing) {
      if (entry.path == normalized) {
        return entry;
      }
    }
    final nextOrder = existing.isEmpty
        ? 0
        : existing.map((e) => e.sortOrder).reduce((a, b) => a > b ? a : b) + 1;
    final resolvedLabel = (label?.trim().isNotEmpty ?? false)
        ? label!.trim()
        : _basename(normalized);
    final entry = FavouriteFolderEntry(
      path: normalized,
      label: resolvedLabel,
      sortOrder: nextOrder,
      createdAt: _clock().toUtc(),
    );
    await favouriteFoldersRepository.upsert(entry);
    return entry;
  }

  @override
  Future<FavouriteFolderEntry> createFolderTarget({
    required String parentPath,
    required String folderName,
  }) async {
    final trimmedName = folderName.trim();
    if (trimmedName.isEmpty ||
        trimmedName.contains('/') ||
        trimmedName.contains('\\') ||
        trimmedName == '.' ||
        trimmedName == '..') {
      throw ArgumentError('Please enter a valid folder name.');
    }
    final normalizedParent = _normalizeDirPath(parentPath);
    if (normalizedParent.isEmpty) {
      throw ArgumentError('Parent folder cannot be empty.');
    }
    final newPath = normalizedParent == '/'
        ? '/$trimmedName'
        : '$normalizedParent/$trimmedName';
    final dir = Directory(newPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return addFolderTarget(path: newPath, label: trimmedName);
  }

  @override
  Future<void> removeFolderTarget(String path) {
    return favouriteFoldersRepository.remove(_normalizeDirPath(path));
  }

  @override
  Future<String?> pickFolder({String? initialPath}) {
    return fileInboxService.pickFolder(initialPath: initialPath);
  }

  @override
  Future<void> acceptPreferenceOffer(FilingPreferenceOffer offer) async {
    await learnedFilingPreferencesService?.acceptOffer(offer);
  }

  @override
  Future<void> dismissPreferenceOffer(FilingPreferenceOffer offer) async {
    await learnedFilingPreferencesService?.dismissOffer(offer);
  }

  @override
  Future<InboxBatchPlan> buildBatchPlan(
    List<FileInboxItem> items, {
    FavouriteFolderEntry? forcedTarget,
  }) async {
    final targets = await favouriteFoldersRepository.getAll();
    final now = _clock().toUtc();
    final planId = 'inbox_plan_${now.millisecondsSinceEpoch}_${++_planSeq}';
    final planItems = <InboxBatchPlanItem>[];

    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final suggestion = forcedTarget != null
          ? _ForcedSuggestion(
              destinationDir: _applyDateSubfolder(
                forcedTarget.path,
                DateSubfolderMode.fromStorageValue(
                  forcedTarget.dateSubfolderMode,
                ),
                item.modifiedAt,
              ),
              reason: 'Target "${forcedTarget.label}"',
              confidence: InboxSuggestionConfidence.manual,
            )
          : await _suggestForItem(item, targets);

      planItems.add(
        InboxBatchPlanItem(
          id: 'step_${i}_${item.path.hashCode}',
          primaryItem: item,
          associatedItems: item.associatedItems,
          action: suggestion.destinationDir != null
              ? InboxPlanAction.move
              : InboxPlanAction.keep,
          suggestedDestinationDir: suggestion.destinationDir,
          destinationDir: suggestion.destinationDir,
          reason: suggestion.reason,
          confidence: suggestion.confidence,
        ),
      );
    }

    return refreshPlanConflicts(
      InboxBatchPlan(planId: planId, createdAt: now, items: planItems),
    );
  }

  @override
  Future<InboxBatchPlan> refreshPlanConflicts(InboxBatchPlan plan) async {
    final checker = await ProtectedLocationChecker.load(
      protectedLocationsRepository,
      settingsService: settingsService,
    );

    final claimedDestinations = <String>{};
    final updatedItems = <InboxBatchPlanItem>[];

    for (final item in plan.items) {
      if (!item.isActive || item.action != InboxPlanAction.move) {
        updatedItems.add(
          item.copyWith(
            foldersToCreate: const <String>[],
            conflicts: const <InboxPlanConflict>[],
            resolvedDestinationPaths: const <String, String>{},
          ),
        );
        continue;
      }

      final destDir = _normalizeDirPath(item.destinationDir ?? '');
      if (destDir.isEmpty) {
        updatedItems.add(
          item.copyWith(
            foldersToCreate: const <String>[],
            conflicts: <InboxPlanConflict>[
              InboxPlanConflict(
                sourcePath: item.primaryItem.path,
                intendedDestinationPath: '',
                kind: InboxConflictKind.protectedDestination,
                description: 'Choose a destination folder before running.',
              ),
            ],
            resolvedDestinationPaths: const <String, String>{},
          ),
        );
        continue;
      }

      final missingFolders = await _missingDirectories(destDir);
      final conflicts = <InboxPlanConflict>[];
      final resolvedMap = <String, String>{};

      final isDestProtected = checker.isProtected(
        destDir,
        operation: ProtectedOperation.filing,
      );

      if (isDestProtected) {
        conflicts.add(
          InboxPlanConflict(
            sourcePath: item.primaryItem.path,
            intendedDestinationPath: destDir,
            kind: InboxConflictKind.protectedDestination,
            description:
                'Destination "$destDir" is protected and cannot be modified.',
          ),
        );
        updatedItems.add(
          item.copyWith(
            foldersToCreate: missingFolders,
            conflicts: conflicts,
            resolvedDestinationPaths: resolvedMap,
          ),
        );
        continue;
      }

      // Resolve primary first, then keep associated sidecars aligned if primary
      // was renamed.
      String? primaryStemOverride;
      final files = item.allFiles;
      for (var idx = 0; idx < files.length; idx++) {
        final file = files[idx];
        var targetName = file.name;
        if (idx > 0 && primaryStemOverride != null) {
          targetName = _alignSidecarName(
            originalPrimaryName: item.primaryItem.name,
            renamedPrimaryName: primaryStemOverride,
            sidecarName: file.name,
          );
        }

        final intendedPath = _joinPaths(destDir, targetName);
        if (intendedPath == file.path) {
          conflicts.add(
            InboxPlanConflict(
              sourcePath: file.path,
              intendedDestinationPath: intendedPath,
              kind: InboxConflictKind.sameAsSource,
              description: '"${file.name}" is already in this folder.',
              isResolved: item.conflictResolution == InboxConflictResolution.skip,
            ),
          );
          continue;
        }

        final existsOnDisk =
            await FileSystemEntity.type(intendedPath, followLinks: false) !=
            FileSystemEntityType.notFound;
        final intraBatch = claimedDestinations.contains(intendedPath);

        if (!existsOnDisk && !intraBatch) {
          claimedDestinations.add(intendedPath);
          resolvedMap[file.path] = intendedPath;
          continue;
        }

        final kind = intraBatch
            ? InboxConflictKind.intraBatchCollision
            : InboxConflictKind.existingOnDisk;
        final desc = intraBatch
            ? 'Another file in this plan also targets "$targetName".'
            : '"$targetName" already exists in destination.';

        switch (item.conflictResolution) {
          case InboxConflictResolution.rename:
            final uniquePath = await _nextAvailablePath(
              destDir,
              targetName,
              claimedDestinations,
            );
            claimedDestinations.add(uniquePath);
            resolvedMap[file.path] = uniquePath;
            if (idx == 0) {
              primaryStemOverride = _basename(uniquePath);
            }
            conflicts.add(
              InboxPlanConflict(
                sourcePath: file.path,
                intendedDestinationPath: intendedPath,
                resolvedDestinationPath: uniquePath,
                kind: kind,
                description:
                    '$desc Will save as "${_basename(uniquePath)}".',
                isResolved: true,
              ),
            );
          case InboxConflictResolution.skip:
            conflicts.add(
              InboxPlanConflict(
                sourcePath: file.path,
                intendedDestinationPath: intendedPath,
                kind: kind,
                description: '$desc Will be skipped.',
                isResolved: true,
              ),
            );
          case InboxConflictResolution.fail:
            conflicts.add(
              InboxPlanConflict(
                sourcePath: file.path,
                intendedDestinationPath: intendedPath,
                kind: kind,
                description: desc,
              ),
            );
        }
      }

      updatedItems.add(
        item.copyWith(
          foldersToCreate: missingFolders,
          conflicts: conflicts,
          resolvedDestinationPaths: resolvedMap,
        ),
      );
    }

    return plan.copyWith(items: updatedItems);
  }

  @override
  Future<InboxBatchExecutionResult> executeBatchPlan(
    InboxBatchPlan plan, {
    bool acknowledgeSyncFolders = false,
  }) async {
    final refreshed = await refreshPlanConflicts(plan);
    if (!refreshed.isReadyToExecute) {
      throw StateError(
        'Resolve all destination conflicts before applying this batch plan.',
      );
    }

    final moveRequests = <OperationRequestItem>[];
    final movePlanItems = <InboxBatchPlanItem>[];
    final keepItems = <InboxBatchPlanItem>[];
    final trashItems = <InboxBatchPlanItem>[];
    var skippedCount =
        refreshed.items.where((item) => !item.isActive).length;

    for (final item in refreshed.activeItems) {
      switch (item.action) {
        case InboxPlanAction.move:
          var addedAny = false;
          for (final file in item.allFiles) {
            final destPath = item.resolvedDestinationPaths[file.path];
            if (destPath == null || destPath.isEmpty) {
              continue;
            }
            addedAny = true;
            moveRequests.add(
              OperationRequestItem(
                sourcePath: file.path,
                destinationPath: destPath,
                allowedDestinationRoot: _normalizeDirPath(
                  item.destinationDir ?? '',
                ),
                actionType: 'inbox_batch_move',
                extraUndoData: <String, Object?>{
                  'inboxSourceLabel': file.sourceFolderLabel,
                  'inboxKind': file.kind.storageValue,
                },
              ),
            );
          }
          if (addedAny) {
            movePlanItems.add(item);
          } else {
            skippedCount++;
          }
        case InboxPlanAction.keep:
          keepItems.add(item);
        case InboxPlanAction.trash:
          trashItems.add(item);
        case InboxPlanAction.skip:
          skippedCount++;
      }
    }

    String? operationId;
    var movedCount = 0;
    var supportsBatchUndo = false;
    final createdFolders = <String>[];
    final failedItems = <String>[];
    final offers = <FilingPreferenceOffer>[];

    if (moveRequests.isNotEmpty) {
      final expectedFolders = refreshed.foldersToCreate;
      final opPlan = await operationPipeline.preparePlan(
        OperationRequest(
          kind: PipelineOperationKind.move,
          entryPoint: SafetyEntryPoint.ui,
          items: moveRequests,
        ),
      );
      final checks = await operationPipeline.runChecks(opPlan);
      if (!checks.passed) {
        final msg = checks.blockingIssues.map((e) => e.message).join(' ');
        throw StateError(
          msg.isNotEmpty ? msg : 'Batch safety checks failed.',
        );
      }

      final handle = operationScheduler.submitPlan(
        opPlan,
        approval: OperationApproval(
          userApproved: true,
          acknowledgeSyncFolders: acknowledgeSyncFolders,
        ),
        priority: OperationPriority.userImmediate,
      );
      final execResult = await handle.result;
      operationId = execResult.operationId;
      supportsBatchUndo = execResult.supportsUndo;

      for (final folder in expectedFolders) {
        if (await Directory(folder).exists()) {
          createdFolders.add(folder);
        }
      }

      final committedSources = <String>{};
      for (final step in execResult.stepOutcomes) {
        if (step.status == OperationStepStatus.committed) {
          committedSources.add(step.sourcePath);
          movedCount++;
          await inboxItemsRepository.deleteByPath(step.sourcePath);
          await reviewedMarkersRepository.remove(step.sourcePath);
        } else {
          failedItems.add(
            step.errorMessage ?? 'Failed to move ${_basename(step.sourcePath)}',
          );
        }
      }

      if (learnedFilingPreferencesService != null) {
        final byDest = <String, List<FilingItemMetadata>>{};
        for (final planItem in movePlanItems) {
          if (!committedSources.contains(planItem.primaryItem.path)) {
            continue;
          }
          final destDir = _normalizeDirPath(planItem.destinationDir ?? '');
          if (destDir.isEmpty) {
            continue;
          }
          (byDest[destDir] ??= <FilingItemMetadata>[]).add(
            FilingItemMetadata(
              filePath: planItem.primaryItem.path,
              fileName: planItem.primaryItem.name,
              fileType: planItem.primaryItem.kind.storageValue,
              sourceFolderLabel: planItem.primaryItem.sourceFolderLabel,
            ),
          );
        }
        for (final entry in byDest.entries) {
          final offer = await learnedFilingPreferencesService!
              .recordFilingDecisions(
                entry.value,
                destinationPath: entry.key,
              );
          if (offer != null) {
            offers.add(offer);
          }
        }
      }
    }

    var keptCount = 0;
    for (final item in keepItems) {
      await fileInboxService.keepInPlace(item.primaryItem);
      keptCount++;
    }

    var trashedCount = 0;
    for (final item in trashItems) {
      for (final file in item.allFiles) {
        await fileInboxService.moveToRecovery(file);
        trashedCount++;
      }
    }

    return InboxBatchExecutionResult(
      operationId: operationId,
      movedCount: movedCount,
      keptCount: keptCount,
      trashedCount: trashedCount,
      skippedCount: skippedCount,
      createdFolders: createdFolders,
      failedItems: failedItems,
      preferenceOffers: offers,
      supportsBatchUndo: supportsBatchUndo,
    );
  }

  @override
  Future<bool> undoBatchExecution(String operationId) async {
    final result = await operationPipeline.undoBatch(
      operationId,
      conflictStrategy: OperationConflictStrategy.skip,
    );
    await fileInboxService.scanInbox();
    return result.revertedCount > 0;
  }

  Future<_ForcedSuggestion> _suggestForItem(
    FileInboxItem item,
    List<FavouriteFolderEntry> targets,
  ) async {
    // 1. Check learned local preferences + recent decision history.
    if (learnedFilingPreferencesService != null) {
      final learned = await learnedFilingPreferencesService!.suggestDestination(
        FilingItemMetadata(
          filePath: item.path,
          fileName: item.name,
          fileType: item.kind.storageValue,
          sourceFolderLabel: item.sourceFolderLabel,
        ),
      );
      if (learned != null) {
        final matchingTarget = targets
            .where((t) => _normalizeDirPath(t.path) == _normalizeDirPath(learned.destinationPath))
            .firstOrNull;
        final dest = matchingTarget != null
            ? _applyDateSubfolder(
                matchingTarget.path,
                DateSubfolderMode.fromStorageValue(
                  matchingTarget.dateSubfolderMode,
                ),
                item.modifiedAt,
              )
            : learned.destinationPath;
        return _ForcedSuggestion(
          destinationDir: dest,
          reason: learned.reasonLabel,
          confidence: InboxSuggestionConfidence.learned,
        );
      }
    }

    // 2. Match configured Folder Targets by metadata/type keywords.
    final targetMatch = _matchFolderTarget(item, targets);
    if (targetMatch != null) {
      final dest = _applyDateSubfolder(
        targetMatch.path,
        DateSubfolderMode.fromStorageValue(targetMatch.dateSubfolderMode),
        item.modifiedAt,
      );
      return _ForcedSuggestion(
        destinationDir: dest,
        reason: 'Matches Folder Target "${targetMatch.label}"',
        confidence: InboxSuggestionConfidence.targetMatch,
      );
    }

    // 3. Deterministic local heuristic based on type, metadata, and date.
    final home = defaultHomeDirectory ?? Platform.environment['HOME'];
    if (home == null || home.trim().isEmpty) {
      return const _ForcedSuggestion(
        destinationDir: null,
        reason: 'No destination suggested yet',
        confidence: InboxSuggestionConfidence.heuristic,
      );
    }
    final normalizedHome = _normalizeDirPath(home);
    final lowerName = item.name.toLowerCase();
    final year = item.modifiedAt.year.toString().padLeft(4, '0');
    final month = item.modifiedAt.month.toString().padLeft(2, '0');

    if (lowerName.contains('screenshot') ||
        lowerName.contains('screen shot') ||
        lowerName.contains('screencast')) {
      return _ForcedSuggestion(
        destinationDir: '$normalizedHome/Pictures/Screenshots',
        reason: 'Detected screenshot by filename',
        confidence: InboxSuggestionConfidence.heuristic,
      );
    }
    if (lowerName.contains('receipt') ||
        lowerName.contains('invoice') ||
        lowerName.contains('tax') ||
        lowerName.contains('statement')) {
      return _ForcedSuggestion(
        destinationDir: '$normalizedHome/Documents/Receipts/$year',
        reason: 'Detected finance/receipt document ($year)',
        confidence: InboxSuggestionConfidence.heuristic,
      );
    }

    return switch (item.kind) {
      FileInboxKind.photo => _ForcedSuggestion(
        destinationDir: '$normalizedHome/Pictures/$year/$year-$month',
        reason: 'Photo organised by date ($year-$month)',
        confidence: InboxSuggestionConfidence.heuristic,
      ),
      FileInboxKind.video => _ForcedSuggestion(
        destinationDir: '$normalizedHome/Videos/$year',
        reason: 'Video organised by year ($year)',
        confidence: InboxSuggestionConfidence.heuristic,
      ),
      FileInboxKind.audio => _ForcedSuggestion(
        destinationDir: '$normalizedHome/Music',
        reason: 'Audio file routed to Music',
        confidence: InboxSuggestionConfidence.heuristic,
      ),
      FileInboxKind.document => _ForcedSuggestion(
        destinationDir: item.extension == 'pdf'
            ? '$normalizedHome/Documents/PDFs'
            : '$normalizedHome/Documents',
        reason: item.extension == 'pdf'
            ? 'PDF document routed to Documents/PDFs'
            : 'Document routed to Documents',
        confidence: InboxSuggestionConfidence.heuristic,
      ),
      FileInboxKind.archive => _ForcedSuggestion(
        destinationDir: '$normalizedHome/Archives',
        reason: 'Archive routed to Archives',
        confidence: InboxSuggestionConfidence.heuristic,
      ),
      FileInboxKind.other => const _ForcedSuggestion(
        destinationDir: null,
        reason: 'Review manually or choose a Folder Target',
        confidence: InboxSuggestionConfidence.heuristic,
      ),
    };
  }

  FavouriteFolderEntry? _matchFolderTarget(
    FileInboxItem item,
    List<FavouriteFolderEntry> targets,
  ) {
    if (targets.isEmpty) {
      return null;
    }
    final lowerName = item.name.toLowerCase();
    final meta = (item.metadataLabel ?? '').toLowerCase();

    for (final target in targets) {
      final label = target.label.toLowerCase();
      if (lowerName.contains('screenshot') && label.contains('screenshot')) {
        return target;
      }
      if ((lowerName.contains('receipt') || lowerName.contains('invoice')) &&
          (label.contains('receipt') || label.contains('finance'))) {
        return target;
      }
      if (meta.contains('pdf') && label.contains('pdf')) {
        return target;
      }
    }

    for (final target in targets) {
      final label = target.label.toLowerCase();
      final matches = switch (item.kind) {
        FileInboxKind.photo =>
          label.contains('photo') ||
              label.contains('picture') ||
              label.contains('image'),
        FileInboxKind.video =>
          label.contains('video') || label.contains('clip'),
        FileInboxKind.audio =>
          label.contains('audio') || label.contains('music'),
        FileInboxKind.document =>
          label.contains('doc') || label.contains('paper'),
        FileInboxKind.archive => label.contains('archive'),
        FileInboxKind.other => false,
      };
      if (matches) {
        return target;
      }
    }
    return null;
  }

  String _applyDateSubfolder(
    String basePath,
    DateSubfolderMode mode,
    DateTime modifiedAt,
  ) {
    final normalized = _normalizeDirPath(basePath);
    if (normalized.isEmpty || mode == DateSubfolderMode.none) {
      return normalized;
    }
    final year = modifiedAt.year.toString().padLeft(4, '0');
    final month = modifiedAt.month.toString().padLeft(2, '0');
    return switch (mode) {
      DateSubfolderMode.none => normalized,
      DateSubfolderMode.year => '$normalized/$year',
      DateSubfolderMode.yearMonth => '$normalized/$year/$year-$month',
    };
  }

  Future<List<String>> _missingDirectories(String targetDir) async {
    final missing = <String>[];
    var current = _normalizeDirPath(targetDir);
    while (current.isNotEmpty && current != '/') {
      final dir = Directory(current);
      if (await dir.exists()) {
        break;
      }
      missing.add(current);
      final parent = dir.parent.path;
      if (parent == current) {
        break;
      }
      current = parent;
    }
    return missing.reversed.toList(growable: false);
  }

  Future<String> _nextAvailablePath(
    String destDir,
    String fileName,
    Set<String> claimed,
  ) async {
    final dot = fileName.lastIndexOf('.');
    final hasExt = dot > 0 && dot < fileName.length - 1;
    final stem = hasExt ? fileName.substring(0, dot) : fileName;
    final ext = hasExt ? fileName.substring(dot) : '';

    var counter = 1;
    while (true) {
      final candidate = _joinPaths(destDir, '$stem ($counter)$ext');
      final exists =
          await FileSystemEntity.type(candidate, followLinks: false) !=
          FileSystemEntityType.notFound;
      if (!exists && !claimed.contains(candidate)) {
        return candidate;
      }
      counter++;
    }
  }

  String _alignSidecarName({
    required String originalPrimaryName,
    required String renamedPrimaryName,
    required String sidecarName,
  }) {
    final origDot = originalPrimaryName.lastIndexOf('.');
    final origStem = origDot > 0
        ? originalPrimaryName.substring(0, origDot)
        : originalPrimaryName;
    final renDot = renamedPrimaryName.lastIndexOf('.');
    final renStem = renDot > 0
        ? renamedPrimaryName.substring(0, renDot)
        : renamedPrimaryName;

    if (sidecarName.toLowerCase().startsWith(originalPrimaryName.toLowerCase())) {
      final suffix = sidecarName.substring(originalPrimaryName.length);
      return '$renamedPrimaryName$suffix';
    }
    if (sidecarName.toLowerCase().startsWith(origStem.toLowerCase())) {
      final suffix = sidecarName.substring(origStem.length);
      return '$renStem$suffix';
    }
    return sidecarName;
  }

  static String _normalizeDirPath(String path) {
    final trimmed = path.trim();
    if (trimmed.isEmpty || trimmed == '/') {
      return trimmed;
    }
    return trimmed.replaceAll(RegExp(r'/+$'), '');
  }

  static String _basename(String path) {
    final normalized = _normalizeDirPath(path);
    if (normalized.isEmpty || normalized == '/') {
      return normalized;
    }
    final idx = normalized.lastIndexOf('/');
    return idx >= 0 ? normalized.substring(idx + 1) : normalized;
  }

  static String _joinPaths(String dir, String name) {
    return dir == '/' ? '/$name' : '$dir/$name';
  }
}

class _ForcedSuggestion {
  const _ForcedSuggestion({
    required this.destinationDir,
    required this.reason,
    required this.confidence,
  });

  final String? destinationDir;
  final String reason;
  final InboxSuggestionConfidence confidence;
}
