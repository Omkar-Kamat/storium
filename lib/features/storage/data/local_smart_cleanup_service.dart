import 'dart:io';
import 'dart:isolate';

import '../../../core/database/models/unified_index_models.dart';
import '../../../core/database/repositories/protected_locations_repository.dart';
import '../../../core/database/repositories/scan_cache_repository.dart';
import '../../../core/database/repositories/unified_index_repository.dart';
import '../../../core/operations/operation_models.dart';
import '../../../core/operations/operation_pipeline.dart';
import '../../../core/operations/operation_scheduler.dart';
import '../../../core/safety/safety_models.dart';
import '../../../core/scanner/index_scan_coordinator.dart';
import '../../../core/services/protected_location_checker.dart';
import '../../../core/services/safe_trash_models.dart';
import '../../../core/services/safe_trash_service.dart';
import '../../../core/services/settings_service.dart';
import '../../../core/utils/byte_formatter.dart';
import '../../cleanup/domain/cleanup_service.dart';
import '../../cleanup/domain/duplicate_models.dart';
import '../../cleanup/domain/duplicate_service.dart';
import '../../dashboard/data/disk_space_provider.dart';
import '../../dashboard/data/protected_location_filter.dart';
import '../../developer/data/artifact_catalog.dart';
import '../../developer/domain/developer_models.dart';
import '../../updates/domain/update_models.dart';
import '../../updates/domain/update_service.dart';
import '../domain/smart_cleanup_models.dart';
import '../domain/smart_cleanup_service.dart';
import 'active_runtime_detector.dart';
import 'app_aware_cleanup_catalog.dart';

/// Pure-Dart implementation of [SmartCleanupService] unifying application-aware
/// caches, protected app state, installers/incomplete downloads/temp files,
/// native package artifacts, abandoned app data, active-process protection,
/// duplicates, and deduplicated plan execution (`CLN-01` to `CLN-10`).
class LocalSmartCleanupService implements SmartCleanupService {
  /// Creates a [LocalSmartCleanupService].
  LocalSmartCleanupService({
    required this.safeTrashService,
    this.cleanupService,
    this.duplicateService,
    this.updateService,
    this.operationPipeline,
    this.operationScheduler,
    this.scanCacheRepository,
    this.unifiedIndexRepository,
    this.indexScanCoordinator,
    this.protectedLocationsRepository,
    this.settingsService,
    this.openFolderHandler,
    ActiveRuntimeDetector? activeRuntimeDetector,
    InstalledAppDetector? installedAppDetector,
    DiskSpaceProvider? diskSpaceProvider,
    DateTime Function()? clock,
  })  : _activeRuntimeDetector =
            activeRuntimeDetector ?? const LinuxActiveRuntimeDetector(),
        _installedAppDetector =
            installedAppDetector ?? const LinuxInstalledAppDetector(),
        _diskSpaceProvider =
            diskSpaceProvider ?? const LinuxDiskSpaceProvider(),
        _clock = clock ?? _defaultUtcClock;

  /// Recoverable holding/trash service.
  final SafeTrashService safeTrashService;

  /// Optional category-based cache cleanup service.
  final CleanupService? cleanupService;

  /// Optional duplicate & similar photo detection service.
  final DuplicateService? duplicateService;

  /// Optional native package manager service for package artifacts (`CLN-04`, `CLN-10`).
  final UpdateService? updateService;

  /// Optional shared V3 transactional operation pipeline.
  final OperationPipeline? operationPipeline;

  /// Optional global operation scheduler.
  final OperationScheduler? operationScheduler;

  /// Optional legacy cached file metadata repository.
  final ScanCacheRepository? scanCacheRepository;

  /// Shared V3 unified index repository.
  final UnifiedIndexRepository? unifiedIndexRepository;

  /// Optional V3 scan coordinator used to populate the shared index if empty.
  final IndexScanCoordinator? indexScanCoordinator;

  /// Optional protected locations repository.
  final ProtectedLocationsRepository? protectedLocationsRepository;

  /// Optional settings service.
  final SettingsService? settingsService;

  /// Optional override for opening a folder in tests.
  final Future<void> Function(String path)? openFolderHandler;

  final ActiveRuntimeDetector _activeRuntimeDetector;
  final InstalledAppDetector _installedAppDetector;
  final DiskSpaceProvider _diskSpaceProvider;
  final DateTime Function() _clock;

  static DateTime _defaultUtcClock() => DateTime.now().toUtc();

  static const Set<String> _buildOutputDirNames = <String>{
    '.dart_tool',
    'node_modules',
    'dist',
    '.next',
    '.nuxt',
    '.output',
    '.turbo',
    '.parcel-cache',
    '.svelte-kit',
    '.angular',
    'coverage',
    'target',
    '.gradle',
    'build',
    '.venv',
    'venv',
    '__pycache__',
    '.pytest_cache',
    '.mypy_cache',
    '.ruff_cache',
  };

  static const Set<String> _sourceCodeExtensions = <String>{
    'dart',
    'py',
    'rs',
    'go',
    'ts',
    'tsx',
    'js',
    'jsx',
    'c',
    'cpp',
    'cc',
    'h',
    'hpp',
    'java',
    'kt',
    'swift',
    'rb',
    'php',
    'sh',
    'sql',
  };

  @override
  Future<SmartCleanupScanResult> scan({
    String? rootPath,
    bool includeDuplicates = true,
    int largeFileThresholdBytes = 100 * 1024 * 1024,
    int oldFileThresholdDays = 90,
  }) async {
    final resolvedRoot = await _resolveRootPath(rootPath);
    final holdingPath = ProtectedLocationFilter.normalizePath(
      await safeTrashService.holdingDirectoryPath,
    );
    final protectedFilter = await ProtectedLocationFilter.load(
      protectedLocationsRepository,
    );
    final userProtectedEntries =
        await protectedLocationsRepository?.getAll() ?? const [];

    final activeSnapshot = await _activeRuntimeDetector.detect();
    final installedAppTokens =
        await _installedAppDetector.detectInstalledAppTokens();

    final items = <SmartCleanupItem>[];
    final seenPaths = <String>{};
    final nowUtc = _clock().toUtc();

    // 1. Protected: user-protected folders + system locations (`CLN-06`).
    for (final entry in userProtectedEntries) {
      final normalized = ProtectedLocationFilter.normalizePath(entry.path);
      if (seenPaths.add(normalized)) {
        final stat = FileStat.statSync(normalized);
        items.add(
          SmartCleanupItem(
            path: normalized,
            name: _basename(normalized),
            sizeBytes: stat.type == FileSystemEntityType.file ? stat.size : 0,
            group: SmartCleanupGroup.protected,
            filters: const <SmartCleanupFilter>{SmartCleanupFilter.protected},
            reason: entry.label.isNotEmpty
                ? 'Protected folder · ${entry.label}'
                : 'Protected folder',
            detailNote: 'Excluded by default from all cleanup actions.',
            consequence: 'Protected location cannot be modified by cleanup.',
            regenerationRequirement: 'Excluded from cleanup.',
            isFolder: stat.type == FileSystemEntityType.directory,
            itemKind: SmartCleanupItemKind.protectedLocation,
          ),
        );
      }
    }

    // 2. Regenerable: verified user-level caches from CleanupService (`CLN-01`, `CLN-02`, `CLN-06`).
    if (cleanupService != null) {
      final cleanupScan = await cleanupService!.scanCategories();
      for (final category in cleanupScan.categories) {
        if (category.requiresAdmin) {
          continue;
        }
        for (final item in category.items) {
          final normalized = ProtectedLocationFilter.normalizePath(item.path);
          if (protectedFilter.isProtected(normalized) ||
              _isInside(normalized, holdingPath)) {
            continue;
          }
          if (!seenPaths.add(normalized)) {
            continue;
          }
          final activeReason = activeSnapshot.matchProtectedReason(normalized);
          final catalogMatch =
              AppAwareCleanupCatalog.classifyDirectory(normalized);
          if (activeReason != null) {
            items.add(
              SmartCleanupItem(
                path: normalized,
                name: item.name,
                sizeBytes: item.sizeBytes,
                group: SmartCleanupGroup.protected,
                filters: const <SmartCleanupFilter>{
                  SmartCleanupFilter.protected,
                },
                reason: activeReason,
                detailNote: 'Close the running app or process to clean safely.',
                consequence: 'Cleaning active caches can destabilise running apps.',
                regenerationRequirement: 'Protected while active.',
                modifiedAt: item.modifiedAt,
                isFolder: true,
                itemKind: SmartCleanupItemKind.activeProtected,
                appName: catalogMatch?.appName,
                isProtectedByActiveProcess: true,
              ),
            );
            continue;
          }
          if (catalogMatch?.category == AppCatalogCategory.importantState) {
            items.add(
              SmartCleanupItem(
                path: normalized,
                name: item.name,
                sizeBytes: item.sizeBytes,
                group: SmartCleanupGroup.protected,
                filters: const <SmartCleanupFilter>{
                  SmartCleanupFilter.protected,
                },
                reason: catalogMatch!.reason,
                detailNote: catalogMatch.detailNote,
                consequence: catalogMatch.consequence,
                regenerationRequirement: catalogMatch.regenerationRequirement,
                modifiedAt: item.modifiedAt,
                itemKind: SmartCleanupItemKind.applicationState,
                appName: catalogMatch.appName,
              ),
            );
            continue;
          }

          items.add(
            SmartCleanupItem(
              path: normalized,
              name: item.name,
              sizeBytes: item.sizeBytes,
              group: SmartCleanupGroup.regenerable,
              filters: const <SmartCleanupFilter>{
                SmartCleanupFilter.cachesAndBuildOutput,
              },
              reason: catalogMatch?.reason ?? category.title,
              detailNote: catalogMatch?.detailNote ?? category.explanation,
              consequence: catalogMatch?.consequence ??
                  'Apps may take slightly longer on next launch while caches rebuild.',
              regenerationRequirement: catalogMatch?.regenerationRequirement ??
                  'Rebuilt automatically by apps when needed.',
              modifiedAt: item.modifiedAt,
              rebuildNote: catalogMatch?.regenerationRequirement ??
                  'Rebuilt automatically by apps when needed.',
              itemKind: SmartCleanupItemKind.disposableCache,
              appName: catalogMatch?.appName,
            ),
          );
        }
      }
    }

    // 3. Native package manager artifacts via UpdateService (`CLN-04`, `CLN-10`).
    if (updateService != null) {
      try {
        final packageOptions = await updateService!.scanPostUpdateCleanup();
        for (final option in packageOptions) {
          final virtualPath = 'pkg://${option.id}';
          if (!seenPaths.add(virtualPath)) {
            continue;
          }
          items.add(
            SmartCleanupItem(
              path: virtualPath,
              name: option.title,
              sizeBytes: option.estimatedBytes,
              group: SmartCleanupGroup.needsReview,
              filters: const <SmartCleanupFilter>{
                SmartCleanupFilter.packageArtifacts,
              },
              reason: option.requiresAdmin
                  ? '${option.title} (administrator session)'
                  : option.title,
              detailNote: option.description,
              consequence: option.requiresAdmin
                  ? 'Frees disk space immediately via native package manager. Cannot be restored from Recovery.'
                  : 'Removes unused package runtimes immediately. Cannot be restored from Recovery.',
              regenerationRequirement:
                  'Re-download or reinstall via package manager if needed later.',
              itemKind: SmartCleanupItemKind.packageArtifact,
              appName: _packageManagerLabel(option.kind),
              requiresAdmin: option.requiresAdmin,
              isIrreversible: true,
              packageCleanupOption: option,
            ),
          );
        }
      } catch (_) {
        // Non-fatal if package manager probe fails on non-standard hosts.
      }
    }

    // 4. Needs review: duplicates & similar photos (Best Copy).
    final duplicateGroups = <DuplicateGroup>[];
    if (includeDuplicates && duplicateService != null) {
      final dupResult = await duplicateService!.scanDuplicates(
        rootPath: resolvedRoot,
      );
      _appendDuplicateItems(
        groups: dupResult.exactGroups,
        isSimilarPhoto: false,
        protectedFilter: protectedFilter,
        holdingPath: holdingPath,
        activeSnapshot: activeSnapshot,
        seenPaths: seenPaths,
        items: items,
        outGroups: duplicateGroups,
      );
      _appendDuplicateItems(
        groups: dupResult.similarPhotoGroups,
        isSimilarPhoto: true,
        protectedFilter: protectedFilter,
        holdingPath: holdingPath,
        activeSnapshot: activeSnapshot,
        seenPaths: seenPaths,
        items: items,
        outGroups: duplicateGroups,
      );
    }

    // 5. Query shared unified index (or legacy fallback) for app caches/state,
    //    build output dirs, abandoned app data, installers/temp, large/old files,
    //    and protected source code.
    if (unifiedIndexRepository != null) {
      await _appendFromUnifiedIndex(
        rootPath: resolvedRoot,
        protectedFilter: protectedFilter,
        holdingPath: holdingPath,
        activeSnapshot: activeSnapshot,
        installedAppTokens: installedAppTokens,
        largeFileThresholdBytes: largeFileThresholdBytes,
        oldFileThresholdDays: oldFileThresholdDays,
        nowUtc: nowUtc,
        seenPaths: seenPaths,
        items: items,
      );
    } else {
      final scanned = await Isolate.run(
        () => _scanRootInIsolate(
          rootPath: resolvedRoot,
          holdingPath: holdingPath,
          protectedPaths: protectedFilter.paths,
          activeSnapshot: activeSnapshot,
          installedAppTokens: installedAppTokens,
          largeFileThresholdBytes: largeFileThresholdBytes,
          oldFileThresholdDays: oldFileThresholdDays,
          nowUtc: nowUtc,
        ),
      );

      for (final item in scanned) {
        if (seenPaths.add(item.path)) {
          items.add(item);
        }
      }

      if (scanCacheRepository != null && items.isEmpty) {
        await _appendFromScanCache(
          protectedFilter: protectedFilter,
          holdingPath: holdingPath,
          activeSnapshot: activeSnapshot,
          largeFileThresholdBytes: largeFileThresholdBytes,
          oldFileThresholdDays: oldFileThresholdDays,
          nowUtc: nowUtc,
          seenPaths: seenPaths,
          items: items,
        );
      }
    }

    return SmartCleanupScanResult(
      items: items,
      scannedAt: nowUtc,
      rootPath: resolvedRoot,
      duplicateGroups: duplicateGroups,
    );
  }

  @override
  SmartCleanupPlan buildCleanupPlan(List<SmartCleanupItem> items) {
    final nowUtc = _clock().toUtc();
    final planId = 'cleanup_${nowUtc.microsecondsSinceEpoch}';

    final skippedProtected = <String>[];
    final actionable = <SmartCleanupItem>[];
    final seenExact = <String>{};
    var overlapCount = 0;

    for (final item in items) {
      if (!item.isSelectable) {
        skippedProtected.add(item.path);
        continue;
      }
      final key = item.itemKind == SmartCleanupItemKind.packageArtifact
          ? item.path
          : ProtectedLocationFilter.normalizePath(item.path);
      if (!seenExact.add(key)) {
        overlapCount++;
        continue;
      }
      actionable.add(item);
    }

    // Sort filesystem items shallowest-first so parent directories subsume any
    // selected child paths and prevent double-counting (`CLN-08`).
    final packageItems = actionable
        .where((i) => i.itemKind == SmartCleanupItemKind.packageArtifact)
        .toList(growable: false);
    final fileItems = actionable
        .where((i) => i.itemKind != SmartCleanupItemKind.packageArtifact)
        .toList()
      ..sort((a, b) => a.path.length.compareTo(b.path.length));

    final acceptedDirs = <String>[];
    final entries = <SmartCleanupPlanEntry>[];

    for (final item in fileItems) {
      final normalized = ProtectedLocationFilter.normalizePath(item.path);
      if (acceptedDirs.any((dir) => _isInside(normalized, dir))) {
        overlapCount++;
        continue;
      }
      if (item.isFolder) {
        acceptedDirs.add(normalized);
      }
      entries.add(
        SmartCleanupPlanEntry(
          item: item,
          potentialSavingsBytes: item.sizeBytes,
          consequence: item.consequence ??
              'Moves item to Recovery (still on disk until Recovery is emptied).',
          regenerationRequirement: item.regenerationRequirement ??
              item.rebuildNote ??
              'Restore from Recovery if needed.',
          isPackageArtifact: false,
        ),
      );
    }

    for (final item in packageItems) {
      entries.add(
        SmartCleanupPlanEntry(
          item: item,
          potentialSavingsBytes: item.sizeBytes,
          consequence: item.consequence ??
              'Frees disk space immediately via native package manager.',
          regenerationRequirement: item.regenerationRequirement ??
              'Reinstall or re-download via package manager if needed.',
          isPackageArtifact: true,
        ),
      );
    }

    var recoverableBytes = 0;
    var immediateBytes = 0;
    var requiresAdmin = false;
    var hasIrreversible = false;
    for (final entry in entries) {
      if (entry.isPackageArtifact) {
        immediateBytes += entry.potentialSavingsBytes;
        if (entry.item.requiresAdmin) {
          requiresAdmin = true;
        }
        if (entry.item.isIrreversible) {
          hasIrreversible = true;
        }
      } else {
        recoverableBytes += entry.potentialSavingsBytes;
      }
    }

    final warnings = <String>[
      if (recoverableBytes > 0)
        'Items moved to Recovery remain on disk until you empty Recovery.',
      if (hasIrreversible)
        'Native package cleanups bypass Recovery and free space immediately.',
      if (requiresAdmin)
        'Administrator authorisation is required once for the privileged package cleanup batch.',
      if (overlapCount > 0)
        'Collapsed $overlapCount overlapping or duplicate selection(s) to keep savings accurate.',
      if (skippedProtected.isNotEmpty)
        'Excluded ${skippedProtected.length} protected item(s) automatically.',
    ];

    return SmartCleanupPlan(
      planId: planId,
      createdAt: nowUtc,
      entries: List<SmartCleanupPlanEntry>.unmodifiable(entries),
      potentialSavingsBytes: recoverableBytes + immediateBytes,
      recoverableBytes: recoverableBytes,
      immediateReclaimCandidateBytes: immediateBytes,
      requiresAdminAuth: requiresAdmin,
      hasIrreversibleItems: hasIrreversible,
      deduplicatedOverlapCount: overlapCount,
      skippedProtectedPaths: List<String>.unmodifiable(skippedProtected),
      warnings: List<String>.unmodifiable(warnings),
    );
  }

  @override
  Future<SmartCleanupExecutionResult> executeCleanupPlan(
    SmartCleanupPlan plan, {
    required bool userApproved,
  }) async {
    if (!userApproved) {
      throw ArgumentError(
        'Explicit user approval is required before executing a cleanup plan.',
      );
    }
    if (plan.isEmpty) {
      return SmartCleanupExecutionResult(
        planId: plan.planId,
        movedCount: 0,
        packageCleanupsCompleted: 0,
        potentialSavingsBytes: 0,
        heldInRecoveryBytes: 0,
        actuallyReclaimedBytes: 0,
        reconciliationNote: 'No eligible items to clean.',
      );
    }

    final probePath = await _resolveRootPath(null);
    final freeBefore = await _probeFreeBytes(probePath);

    final recoverableItems =
        plan.recoverableEntries.map((e) => e.item).toList(growable: false);
    final packageEntries = plan.packageArtifactEntries;

    var movedCount = 0;
    var heldInRecoveryBytes = 0;
    final movedPaths = <String>[];
    final trashEntryIds = <int>[];
    final failedPaths = <String>[];
    String? pipelineOperationId;

    // 1. Execute recoverable removals via shared OperationPipeline / SafeTrashService.
    if (recoverableItems.isNotEmpty) {
      if (operationPipeline != null && operationScheduler != null) {
        final checker = await ProtectedLocationChecker.load(
          protectedLocationsRepository,
          settingsService: settingsService,
        );
        final requestItems = <OperationRequestItem>[];
        for (final item in recoverableItems) {
          if (checker.isProtected(item.path)) {
            failedPaths.add(item.path);
            continue;
          }
          requestItems.add(
            OperationRequestItem(
              sourcePath: item.path,
            ),
          );
        }
        if (requestItems.isNotEmpty) {
          final opPlan = await operationPipeline!.preparePlan(
            OperationRequest(
              kind: PipelineOperationKind.trash,
              items: requestItems,
              entryPoint: SafetyEntryPoint.ui,
            ),
          );
          final handle = operationScheduler!.submitPlan(
            opPlan,
            approval: OperationApproval(
              userApproved: true,
              approvedAtUtc: _clock().toUtc(),
              summary: 'Approved Smart Cleanup plan ${plan.planId}',
            ),
          );
          final result = await handle.result;
          pipelineOperationId = result.operationId;
          heldInRecoveryBytes = result.heldInRecoveryBytes;
          for (final outcome in result.stepOutcomes) {
            if (outcome.status == OperationStepStatus.committed) {
              movedCount++;
              movedPaths.add(outcome.sourcePath);
              if (outcome.trashIndexId != null) {
                trashEntryIds.add(outcome.trashIndexId!);
              }
            } else if (outcome.status == OperationStepStatus.failed) {
              failedPaths.add(outcome.sourcePath);
            }
          }
        }
      } else {
        final moveResult = await moveToRecovery(recoverableItems);
        movedCount = moveResult.movedCount;
        heldInRecoveryBytes = moveResult.movedBytes;
        movedPaths.addAll(moveResult.movedPaths);
        trashEntryIds.addAll(moveResult.trashEntryIds);
        failedPaths.addAll(moveResult.failedPaths);
      }
    }

    // 2. Execute native package manager cleanups via UpdateService -> AdminSessionService (`CLN-04`, `CLN-10`).
    var packageCleanupsCompleted = 0;
    var packageReclaimedBytes = 0;
    var adminAuthCancelled = false;
    String? packageError;

    if (packageEntries.isNotEmpty && updateService != null) {
      final options = packageEntries
          .map((e) => e.item.packageCleanupOption)
          .whereType<PostUpdateCleanupOption>()
          .toList(growable: false);
      if (options.isNotEmpty) {
        final pkgResult = await updateService!.runPostUpdateCleanup(options);
        packageCleanupsCompleted = pkgResult.completedKinds.length;
        if (pkgResult.outcome == UpdateHistoryOutcome.cancelled) {
          adminAuthCancelled = true;
        }
        packageError = pkgResult.errorMessage;
        for (final entry in packageEntries) {
          final kind = entry.item.packageCleanupOption?.kind;
          if (kind != null && pkgResult.completedKinds.contains(kind)) {
            packageReclaimedBytes += entry.potentialSavingsBytes;
          } else if (kind != null && pkgResult.failedKinds.contains(kind)) {
            failedPaths.add(entry.item.path);
          }
        }
      }
    }

    // 3. Measure actual disk free space after execution separately from Recovery (`CLN-09`).
    final freeAfter = await _probeFreeBytes(probePath);
    final measuredDelta = (freeBefore != null && freeAfter != null)
        ? (freeAfter - freeBefore)
        : null;

    // Never count Recovery moves as freed disk space (`CLN-09`).
    final int actuallyReclaimedBytes;
    if (packageCleanupsCompleted > 0 &&
        measuredDelta != null &&
        measuredDelta > 0) {
      actuallyReclaimedBytes = measuredDelta;
    } else if (packageCleanupsCompleted > 0) {
      actuallyReclaimedBytes = packageReclaimedBytes;
    } else {
      actuallyReclaimedBytes = 0;
    }

    final noteParts = <String>[
      if (movedCount > 0)
        'Moved $movedCount ${movedCount == 1 ? 'item' : 'items'} '
            '(${ByteFormatter.format(heldInRecoveryBytes)}) to Recovery '
            '(still on disk until Recovery is emptied).',
      if (packageCleanupsCompleted > 0)
        'Freed ${ByteFormatter.format(actuallyReclaimedBytes)} on disk via '
            'native package cleanup ($packageCleanupsCompleted task(s)).',
      if (adminAuthCancelled)
        'Administrator authentication was cancelled before package cleanup finished.',
      if (movedCount == 0 && packageCleanupsCompleted == 0 && !adminAuthCancelled)
        'No disk space was modified.',
    ];

    return SmartCleanupExecutionResult(
      planId: plan.planId,
      movedCount: movedCount,
      packageCleanupsCompleted: packageCleanupsCompleted,
      potentialSavingsBytes: plan.potentialSavingsBytes,
      heldInRecoveryBytes: heldInRecoveryBytes,
      actuallyReclaimedBytes: actuallyReclaimedBytes,
      measuredFreeSpaceBeforeBytes: freeBefore,
      measuredFreeSpaceAfterBytes: freeAfter,
      reconciliationNote: noteParts.join(' '),
      movedPaths: List<String>.unmodifiable(movedPaths),
      trashEntryIds: List<int>.unmodifiable(trashEntryIds),
      failedPaths: List<String>.unmodifiable(failedPaths),
      operationId: pipelineOperationId,
      adminAuthCancelled: adminAuthCancelled,
      errorMessage: packageError,
    );
  }

  @override
  Future<SmartCleanupMoveResult> moveToRecovery(
    List<SmartCleanupItem> items,
  ) async {
    final movedPaths = <String>[];
    final trashEntryIds = <int>[];
    final failedPaths = <String>[];
    var movedBytes = 0;

    final checker = await ProtectedLocationChecker.load(
      protectedLocationsRepository,
      settingsService: settingsService,
    );

    for (final item in items) {
      if (!item.isSelectable ||
          item.itemKind == SmartCleanupItemKind.packageArtifact) {
        continue;
      }
      if (checker.isProtected(item.path)) {
        failedPaths.add(item.path);
        continue;
      }
      try {
        final entry = await safeTrashService.moveToHolding(item.path);
        movedPaths.add(item.path);
        if (entry.id != null) {
          trashEntryIds.add(entry.id!);
        }
        movedBytes += entry.sizeBytes > 0 ? entry.sizeBytes : item.sizeBytes;
        if (scanCacheRepository != null) {
          if (item.isFolder) {
            await scanCacheRepository!.deleteByPrefix(item.path);
          } else {
            await scanCacheRepository!.deleteByPath(item.path);
          }
        }
      } catch (_) {
        failedPaths.add(item.path);
      }
    }

    return SmartCleanupMoveResult(
      movedCount: movedPaths.length,
      movedBytes: movedBytes,
      movedPaths: movedPaths,
      trashEntryIds: trashEntryIds,
      failedPaths: failedPaths,
    );
  }

  @override
  Future<int> undoMove(List<int> trashEntryIds) async {
    if (trashEntryIds.isEmpty) {
      return 0;
    }
    final active = await safeTrashService.listActive();
    final byId = {for (final entry in active) entry.id: entry};
    var restored = 0;
    for (final id in trashEntryIds) {
      final entry = byId[id];
      if (entry == null) {
        continue;
      }
      final result = await safeTrashService.restore(entry);
      if (result.status == RestoreStatus.restored) {
        restored++;
      }
    }
    return restored;
  }

  @override
  Future<void> openContainingFolder(String path) async {
    final parent = File(path).parent.path;
    if (openFolderHandler != null) {
      await openFolderHandler!(parent);
      return;
    }
    await Process.run('xdg-open', <String>['--', parent]);
  }

  Future<int?> _probeFreeBytes(String path) async {
    try {
      final stats = await _diskSpaceProvider.getVolumeStats(path);
      if (stats.totalBytes > 0 || stats.freeBytes > 0) {
        return stats.freeBytes;
      }
    } catch (_) {
      // Non-fatal if probe is unavailable.
    }
    return null;
  }

  Future<String> _resolveRootPath(String? overridePath) async {
    if (overridePath != null && overridePath.trim().isNotEmpty) {
      return ProtectedLocationFilter.normalizePath(overridePath.trim());
    }
    final configured = await settingsService?.getString('dashboard_last_root');
    if (configured != null && configured.trim().isNotEmpty) {
      return ProtectedLocationFilter.normalizePath(configured.trim());
    }
    return ProtectedLocationFilter.normalizePath(
      Platform.environment['HOME'] ?? Directory.current.path,
    );
  }

  void _appendDuplicateItems({
    required List<DuplicateGroup> groups,
    required bool isSimilarPhoto,
    required ProtectedLocationFilter protectedFilter,
    required String holdingPath,
    required ActiveRuntimeSnapshot activeSnapshot,
    required Set<String> seenPaths,
    required List<SmartCleanupItem> items,
    required List<DuplicateGroup> outGroups,
  }) {
    for (final group in groups) {
      final suggestedKeepPath = ProtectedLocationFilter.normalizePath(
        group.suggestedKeepPath,
      );
      final filteredGroupItems = <DuplicateItem>[];
      for (final file in group.items) {
        final normalized = ProtectedLocationFilter.normalizePath(file.path);
        final isRuntimeProtected =
            activeSnapshot.matchProtectedReason(normalized) != null;
        final isHardProtected =
            _isInside(normalized, holdingPath) ||
            (!file.isProtectedCopy && protectedFilter.isProtected(normalized));
        if (isHardProtected) {
          continue;
        }
        final isProtectedCopy = file.isProtectedCopy || isRuntimeProtected;
        final protectionReason = file.protectionReason.isNotEmpty
            ? file.protectionReason
            : (isRuntimeProtected
                  ? (activeSnapshot.matchProtectedReason(normalized) ??
                        'In use by an active process')
                  : '');
        filteredGroupItems.add(
          DuplicateItem(
            path: normalized,
            name: file.name,
            folderPath: file.folderPath,
            sizeBytes: file.sizeBytes,
            modifiedAt: file.modifiedAt,
            isImage: file.isImage,
            width: file.width,
            height: file.height,
            similarityToAnchor: file.similarityToAnchor,
            keepReason: file.keepReason,
            isEditedHint: file.isEditedHint,
            isPreferredLocation: file.isPreferredLocation,
            isProtectedCopy: isProtectedCopy,
            protectionReason: protectionReason,
            qualityLabel: file.qualityLabel,
            metadataSummary: file.metadataSummary,
          ),
        );
        if (!seenPaths.add(normalized)) {
          continue;
        }
        final isKeep = normalized == suggestedKeepPath;
        final label = isSimilarPhoto ? 'Similar photo' : 'Exact duplicate';
        items.add(
          SmartCleanupItem(
            path: normalized,
            name: file.name,
            sizeBytes: file.sizeBytes,
            group: isProtectedCopy
                ? SmartCleanupGroup.protected
                : SmartCleanupGroup.needsReview,
            filters: isProtectedCopy
                ? const <SmartCleanupFilter>{
                    SmartCleanupFilter.duplicates,
                    SmartCleanupFilter.protected,
                  }
                : const <SmartCleanupFilter>{SmartCleanupFilter.duplicates},
            reason: isProtectedCopy
                ? '$label (protected backup)'
                : (isKeep
                      ? '$label (suggested keep)'
                      : (isSimilarPhoto
                            ? '$label (needs your approval)'
                            : '$label (extra copy)')),
            detailNote: isProtectedCopy
                ? (protectionReason.isNotEmpty
                      ? protectionReason
                      : 'Protected intentional backup or preferred copy.')
                : (isSimilarPhoto
                      ? 'Part of a similar photo set. Review side by side before moving.'
                      : 'Identical file content found in another location.'),
            consequence: isProtectedCopy
                ? 'Protected copy; cannot be moved to Recovery.'
                : (isKeep
                      ? 'Recommended to keep as the primary copy.'
                      : 'Moves duplicate copy to Recovery; primary copy remains untouched.'),
            regenerationRequirement: isProtectedCopy
                ? 'Protected'
                : 'Restore from Recovery if needed.',
            modifiedAt: file.modifiedAt,
            duplicateGroupId: group.id,
            isSuggestedKeep: isKeep,
            itemKind: SmartCleanupItemKind.duplicate,
          ),
        );
      }
      if (filteredGroupItems.length >= 2) {
        final keep = filteredGroupItems.any((i) => i.path == suggestedKeepPath)
            ? suggestedKeepPath
            : filteredGroupItems.first.path;
        outGroups.add(
          DuplicateGroup(
            id: group.id,
            kind: group.kind,
            items: filteredGroupItems,
            suggestedKeepPath: keep,
            similarityPercent: group.similarityPercent,
            keepExplanation: group.keepExplanation,
            recommendationReasons: group.recommendationReasons,
          ),
        );
      }
    }
  }

  Future<void> _appendFromUnifiedIndex({
    required String rootPath,
    required ProtectedLocationFilter protectedFilter,
    required String holdingPath,
    required ActiveRuntimeSnapshot activeSnapshot,
    required Set<String> installedAppTokens,
    required int largeFileThresholdBytes,
    required int oldFileThresholdDays,
    required DateTime nowUtc,
    required Set<String> seenPaths,
    required List<SmartCleanupItem> items,
  }) async {
    final repo = unifiedIndexRepository!;
    var rootEntry = await repo.getByPath(rootPath);
    if (rootEntry == null && indexScanCoordinator != null) {
      await indexScanCoordinator!
          .openRoot(
            IndexScanCoordinatorRequest(
              rootPath: rootPath,
              protectedPaths: protectedFilter.paths,
            ),
          )
          .drain<void>();
      rootEntry = await repo.getByPath(rootPath);
    }
    if (rootEntry == null) {
      return;
    }

    // 1. Directories from shared index: build outputs, app caches, app state,
    //    and potentially abandoned app data (`CLN-01`, `CLN-02`, `CLN-05`, `CLN-06`).
    final coveredRegenerableDirs = <String>[];
    IndexKeysetCursor? dirCursor;
    while (true) {
      final page = await repo.queryEntriesKeyset(
        IndexEntryQuery(
          volumeId: rootEntry.volumeId,
          entryKind: IndexEntryKind.directory,
          sortBy: IndexSortField.nameAsc,
        ),
        after: dirCursor,
        limit: 1000,
      );
      if (page.items.isEmpty) {
        break;
      }
      for (final dir in page.items) {
        final dirPath = ProtectedLocationFilter.normalizePath(dir.path);
        if (!_isInside(dirPath, rootPath) && dirPath != rootPath) {
          continue;
        }
        if (_isInside(dirPath, holdingPath) ||
            protectedFilter.isProtected(dirPath)) {
          continue;
        }
        if (coveredRegenerableDirs.any((p) => _isInside(dirPath, p))) {
          continue;
        }

        final agg = dir.id == null
            ? null
            : await repo.getDirectoryAggregate(dir.id!);
        final dirSize = agg?.logicalSizeBytes ?? dir.logicalSizeBytes;

        final classifiedDir = _classifyDirectory(
          dirPath: dirPath,
          dirName: dir.name,
          dirSize: dirSize,
          activeSnapshot: activeSnapshot,
          installedAppTokens: installedAppTokens,
        );
        if (classifiedDir != null && seenPaths.add(dirPath)) {
          if (classifiedDir.group == SmartCleanupGroup.regenerable) {
            coveredRegenerableDirs.add(dirPath);
          }
          items.add(classifiedDir);
        }
      }
      if (!page.hasMore || page.nextCursor == null) {
        break;
      }
      dirCursor = page.nextCursor;
    }

    // 2. Files from shared index: installers/incomplete/temp, large files,
    //    old files, and protected source code / app state.
    final oldCutoffMs = nowUtc
        .subtract(Duration(days: oldFileThresholdDays))
        .millisecondsSinceEpoch;
    final candidateQueries = <IndexEntryQuery>[
      IndexEntryQuery(
        volumeId: rootEntry.volumeId,
        entryKind: IndexEntryKind.file,
        minLogicalSizeBytes: largeFileThresholdBytes,
      ),
      IndexEntryQuery(
        volumeId: rootEntry.volumeId,
        entryKind: IndexEntryKind.file,
        maxModifiedAt: oldCutoffMs,
        sortBy: IndexSortField.modifiedAtDesc,
      ),
      IndexEntryQuery(
        volumeId: rootEntry.volumeId,
        entryKind: IndexEntryKind.file,
        sortBy: IndexSortField.nameAsc,
      ),
    ];

    for (final query in candidateQueries) {
      IndexKeysetCursor? fileCursor;
      while (true) {
        final page = await repo.queryEntriesKeyset(
          query,
          after: fileCursor,
          limit: 1000,
        );
        if (page.items.isEmpty) {
          break;
        }
        for (final entry in page.items) {
          final normalized = ProtectedLocationFilter.normalizePath(entry.path);
          if (!_isInside(normalized, rootPath) ||
              protectedFilter.isProtected(normalized) ||
              _isInside(normalized, holdingPath) ||
              coveredRegenerableDirs.any((p) => _isInside(normalized, p)) ||
              seenPaths.contains(normalized)) {
            continue;
          }
          final item = _classifyFile(
            path: normalized,
            sizeBytes: entry.logicalSizeBytes,
            modifiedAt: DateTime.fromMillisecondsSinceEpoch(
              entry.modifiedAt,
              isUtc: true,
            ),
            accessedAt: entry.accessedAt == null
                ? null
                : DateTime.fromMillisecondsSinceEpoch(
                    entry.accessedAt!,
                    isUtc: true,
                  ),
            activeSnapshot: activeSnapshot,
            largeFileThresholdBytes: largeFileThresholdBytes,
            oldFileThresholdDays: oldFileThresholdDays,
            nowUtc: nowUtc,
          );
          if (item != null && seenPaths.add(normalized)) {
            items.add(item);
          }
        }
        if (!page.hasMore || page.nextCursor == null) {
          break;
        }
        fileCursor = page.nextCursor;
      }
    }
  }

  Future<void> _appendFromScanCache({
    required ProtectedLocationFilter protectedFilter,
    required String holdingPath,
    required ActiveRuntimeSnapshot activeSnapshot,
    required int largeFileThresholdBytes,
    required int oldFileThresholdDays,
    required DateTime nowUtc,
    required Set<String> seenPaths,
    required List<SmartCleanupItem> items,
  }) async {
    const pageSize = 5000;
    String? afterPath;
    while (true) {
      final page = await scanCacheRepository!.getPageAfter(
        limit: pageSize,
        afterPath: afterPath,
      );
      if (page.isEmpty) {
        break;
      }
      for (final row in page) {
        final normalized = ProtectedLocationFilter.normalizePath(row.path);
        if (protectedFilter.isProtected(normalized) ||
            _isInside(normalized, holdingPath) ||
            seenPaths.contains(normalized)) {
          continue;
        }
        final modifiedAt = row.modifiedAt.toUtc();
        final item = _classifyFile(
          path: normalized,
          sizeBytes: row.sizeBytes,
          modifiedAt: modifiedAt,
          accessedAt: null,
          activeSnapshot: activeSnapshot,
          largeFileThresholdBytes: largeFileThresholdBytes,
          oldFileThresholdDays: oldFileThresholdDays,
          nowUtc: nowUtc,
        );
        if (item != null && seenPaths.add(normalized)) {
          items.add(item);
        }
      }
      if (page.length < pageSize) {
        break;
      }
      afterPath = page.last.path;
    }
  }

  static List<SmartCleanupItem> _scanRootInIsolate({
    required String rootPath,
    required String holdingPath,
    required List<String> protectedPaths,
    required ActiveRuntimeSnapshot activeSnapshot,
    required Set<String> installedAppTokens,
    required int largeFileThresholdBytes,
    required int oldFileThresholdDays,
    required DateTime nowUtc,
  }) {
    final rootDir = Directory(rootPath);
    if (!rootDir.existsSync()) {
      return const <SmartCleanupItem>[];
    }

    final protectedFilter = ProtectedLocationFilter(protectedPaths);
    final results = <SmartCleanupItem>[];
    final queue = <Directory>[rootDir];

    while (queue.isNotEmpty) {
      final dir = queue.removeLast();
      final dirPath = ProtectedLocationFilter.normalizePath(dir.path);

      if (_isInside(dirPath, holdingPath)) {
        continue;
      }

      if (protectedFilter.isProtected(dirPath)) {
        results.add(
          SmartCleanupItem(
            path: dirPath,
            name: _basename(dirPath),
            sizeBytes: 0,
            group: SmartCleanupGroup.protected,
            filters: const <SmartCleanupFilter>{SmartCleanupFilter.protected},
            reason: 'System or protected folder',
            detailNote: 'Excluded by default from all cleanup actions.',
            consequence: 'Protected location cannot be modified by cleanup.',
            regenerationRequirement: 'Excluded from cleanup.',
            isFolder: true,
            itemKind: SmartCleanupItemKind.protectedLocation,
          ),
        );
        continue;
      }

      final dirName = _basename(dirPath);
      if (dirName == '.git') {
        results.add(
          SmartCleanupItem(
            path: dirPath,
            name: dirName,
            sizeBytes: 0,
            group: SmartCleanupGroup.protected,
            filters: const <SmartCleanupFilter>{SmartCleanupFilter.protected},
            reason: 'Git repository metadata',
            detailNote: 'Source control history is protected by default.',
            consequence: 'Removing .git would destroy repository commit history.',
            regenerationRequirement: 'Cannot be regenerated locally.',
            isFolder: true,
            itemKind: SmartCleanupItemKind.protectedLocation,
          ),
        );
        continue;
      }

      final classifiedDir = _classifyDirectory(
        dirPath: dirPath,
        dirName: dirName,
        dirSize: _buildOutputDirNames.contains(dirName) ||
                AppAwareCleanupCatalog.classifyDirectory(dirPath) != null
            ? _computeDirSize(dir)
            : 0,
        activeSnapshot: activeSnapshot,
        installedAppTokens: installedAppTokens,
      );
      if (classifiedDir != null) {
        results.add(classifiedDir);
        if (classifiedDir.group == SmartCleanupGroup.regenerable) {
          continue;
        }
      }

      List<FileSystemEntity> children;
      try {
        children = dir.listSync(followLinks: false);
      } catch (_) {
        continue;
      }

      for (final entity in children) {
        if (entity is Directory) {
          queue.add(entity);
        } else if (entity is File) {
          final path = ProtectedLocationFilter.normalizePath(entity.path);
          if (_isInside(path, holdingPath) ||
              protectedFilter.isProtected(path)) {
            continue;
          }
          FileStat stat;
          try {
            stat = entity.statSync();
          } catch (_) {
            continue;
          }
          if (stat.type != FileSystemEntityType.file) {
            continue;
          }
          final item = _classifyFile(
            path: path,
            sizeBytes: stat.size,
            modifiedAt: stat.modified.toUtc(),
            accessedAt: stat.accessed.toUtc(),
            activeSnapshot: activeSnapshot,
            largeFileThresholdBytes: largeFileThresholdBytes,
            oldFileThresholdDays: oldFileThresholdDays,
            nowUtc: nowUtc,
          );
          if (item != null) {
            results.add(item);
          }
        }
      }
    }

    return results;
  }

  static SmartCleanupItem? _classifyDirectory({
    required String dirPath,
    required String dirName,
    required int dirSize,
    required ActiveRuntimeSnapshot activeSnapshot,
    required Set<String> installedAppTokens,
  }) {
    if (dirName == '.git') {
      return SmartCleanupItem(
        path: dirPath,
        name: dirName,
        sizeBytes: 0,
        group: SmartCleanupGroup.protected,
        filters: const <SmartCleanupFilter>{SmartCleanupFilter.protected},
        reason: 'Git repository metadata',
        detailNote: 'Source control history is protected by default.',
        consequence: 'Removing .git would destroy repository commit history.',
        regenerationRequirement: 'Cannot be regenerated locally.',
        isFolder: true,
        itemKind: SmartCleanupItemKind.protectedLocation,
      );
    }

    final activeReason = activeSnapshot.matchProtectedReason(dirPath);

    // 1. Application-aware cache vs important application state (`CLN-01`, `CLN-02`).
    final appMatch = AppAwareCleanupCatalog.classifyDirectory(dirPath);
    if (appMatch != null) {
      if (appMatch.category == AppCatalogCategory.importantState) {
        return SmartCleanupItem(
          path: dirPath,
          name: dirName,
          sizeBytes: dirSize,
          group: SmartCleanupGroup.protected,
          filters: const <SmartCleanupFilter>{SmartCleanupFilter.protected},
          reason: appMatch.reason,
          detailNote: appMatch.detailNote,
          consequence: appMatch.consequence,
          regenerationRequirement: appMatch.regenerationRequirement,
          isFolder: true,
          itemKind: SmartCleanupItemKind.applicationState,
          appName: appMatch.appName,
        );
      }
      if (activeReason != null) {
        return SmartCleanupItem(
          path: dirPath,
          name: dirName,
          sizeBytes: dirSize,
          group: SmartCleanupGroup.protected,
          filters: const <SmartCleanupFilter>{SmartCleanupFilter.protected},
          reason: activeReason,
          detailNote: 'Close ${appMatch.appName} before cleaning this cache.',
          consequence: 'Cleaning active caches can destabilise running apps.',
          regenerationRequirement: 'Protected while active.',
          isFolder: true,
          itemKind: SmartCleanupItemKind.activeProtected,
          appName: appMatch.appName,
          isProtectedByActiveProcess: true,
        );
      }
      return SmartCleanupItem(
        path: dirPath,
        name: dirName,
        sizeBytes: dirSize,
        group: SmartCleanupGroup.regenerable,
        filters: const <SmartCleanupFilter>{
          SmartCleanupFilter.cachesAndBuildOutput,
        },
        reason: appMatch.reason,
        detailNote: appMatch.detailNote,
        consequence: appMatch.consequence,
        regenerationRequirement: appMatch.regenerationRequirement,
        isFolder: true,
        rebuildNote: appMatch.regenerationRequirement,
        itemKind: SmartCleanupItemKind.disposableCache,
        appName: appMatch.appName,
      );
    }

    // 2. Developer build output directories (`CLN-01`, `CLN-06`).
    if (_buildOutputDirNames.contains(dirName)) {
      if (activeReason != null) {
        return SmartCleanupItem(
          path: dirPath,
          name: dirName,
          sizeBytes: dirSize,
          group: SmartCleanupGroup.protected,
          filters: const <SmartCleanupFilter>{SmartCleanupFilter.protected},
          reason: activeReason,
          detailNote:
              'Stop active development processes in this project to clean safely.',
          consequence: 'Cleaning build output during an active build can break it.',
          regenerationRequirement: 'Protected while active.',
          isFolder: true,
          itemKind: SmartCleanupItemKind.activeProtected,
          isProtectedByActiveProcess: true,
        );
      }
      final spec = ArtifactCatalog.describeProjectDir(
        ProjectType.other,
        dirName,
      );
      return SmartCleanupItem(
        path: dirPath,
        name: dirName,
        sizeBytes: dirSize,
        group: SmartCleanupGroup.regenerable,
        filters: const <SmartCleanupFilter>{
          SmartCleanupFilter.cachesAndBuildOutput,
        },
        reason: 'Verified build output ($dirName)',
        detailNote: 'Rebuild anytime: ${spec.rebuildCommand}',
        consequence: 'Next build will need to recompile or reinstall packages.',
        regenerationRequirement: 'Run ${spec.rebuildCommand}',
        isFolder: true,
        rebuildNote: spec.rebuildCommand,
        itemKind: SmartCleanupItemKind.buildOutput,
      );
    }

    // 3. Potentially abandoned app data for manual review (`CLN-05`).
    final abandoned = AppAwareCleanupCatalog.checkPotentiallyAbandonedAppDir(
      normalizedPath: dirPath,
      installedAppTokens: installedAppTokens,
    );
    if (abandoned != null) {
      if (activeReason != null) {
        return SmartCleanupItem(
          path: dirPath,
          name: dirName,
          sizeBytes: dirSize,
          group: SmartCleanupGroup.protected,
          filters: const <SmartCleanupFilter>{SmartCleanupFilter.protected},
          reason: activeReason,
          detailNote: 'Protected while a matching app is running.',
          isFolder: true,
          itemKind: SmartCleanupItemKind.activeProtected,
          isProtectedByActiveProcess: true,
        );
      }
      return SmartCleanupItem(
        path: dirPath,
        name: dirName,
        sizeBytes: dirSize,
        group: SmartCleanupGroup.needsReview,
        filters: const <SmartCleanupFilter>{
          SmartCleanupFilter.abandonedAppData,
        },
        reason: abandoned.reason,
        detailNote: abandoned.detailNote,
        consequence: abandoned.consequence,
        regenerationRequirement: abandoned.regenerationRequirement,
        isFolder: true,
        itemKind: SmartCleanupItemKind.abandonedAppData,
        appName: abandoned.appName,
      );
    }

    return null;
  }

  static SmartCleanupItem? _classifyFile({
    required String path,
    required int sizeBytes,
    required DateTime modifiedAt,
    required DateTime? accessedAt,
    required ActiveRuntimeSnapshot activeSnapshot,
    required int largeFileThresholdBytes,
    required int oldFileThresholdDays,
    required DateTime nowUtc,
  }) {
    final name = _basename(path);
    final ext = _extension(name);

    // Protect source code files by default.
    if (_sourceCodeExtensions.contains(ext)) {
      return SmartCleanupItem(
        path: path,
        name: name,
        sizeBytes: sizeBytes,
        group: SmartCleanupGroup.protected,
        filters: const <SmartCleanupFilter>{SmartCleanupFilter.protected},
        reason: 'Source code file (.$ext)',
        detailNote: 'Source code is protected and excluded by default.',
        consequence: 'Source code cannot be regenerated automatically.',
        regenerationRequirement: 'Protected source file.',
        modifiedAt: modifiedAt,
        itemKind: SmartCleanupItemKind.protectedLocation,
      );
    }

    // Determine whether last-opened time (atime) is reliably distinct from
    // modified time (mtime). On Linux relatime/noatime mounts, atime == mtime
    // cannot confirm whether a file was opened recently or not.
    final hasReliableAccess = accessedAt != null &&
        accessedAt.difference(modifiedAt).abs() >= const Duration(minutes: 2);
    final lastOpenedStatus = hasReliableAccess
        ? LastOpenedStatus.known
        : LastOpenedStatus.uncertain;
    final reliableLastOpened = hasReliableAccess ? accessedAt : null;

    final isLarge = sizeBytes >= largeFileThresholdBytes;
    final isInDownloads = path.toLowerCase().contains('/downloads/');

    final ageReference = reliableLastOpened ?? modifiedAt;
    final ageDays = nowUtc.difference(ageReference).inDays;
    final isOldByThreshold = ageDays >= oldFileThresholdDays;

    // Never treat a file as unused if it was reliably opened recently.
    final recentlyOpened = reliableLastOpened != null &&
        nowUtc.difference(reliableLastOpened).inDays < 30;

    final isOldCandidate = !recentlyOpened &&
        isOldByThreshold &&
        (isInDownloads || isLarge || hasReliableAccess);

    // Check application state, incomplete downloads, temp files, and old installers (`CLN-02`, `CLN-03`).
    final catalogMatch = AppAwareCleanupCatalog.classifyFile(
      normalizedPath: path,
      modifiedAt: modifiedAt,
      nowUtc: nowUtc,
    );
    if (catalogMatch != null) {
      if (catalogMatch.category == AppCatalogCategory.importantState) {
        return SmartCleanupItem(
          path: path,
          name: name,
          sizeBytes: sizeBytes,
          group: SmartCleanupGroup.protected,
          filters: const <SmartCleanupFilter>{SmartCleanupFilter.protected},
          reason: catalogMatch.reason,
          detailNote: catalogMatch.detailNote,
          consequence: catalogMatch.consequence,
          regenerationRequirement: catalogMatch.regenerationRequirement,
          modifiedAt: modifiedAt,
          itemKind: SmartCleanupItemKind.applicationState,
          appName: catalogMatch.appName,
        );
      }

      final activeReason = activeSnapshot.matchProtectedReason(path);
      if (activeReason != null) {
        return SmartCleanupItem(
          path: path,
          name: name,
          sizeBytes: sizeBytes,
          group: SmartCleanupGroup.protected,
          filters: const <SmartCleanupFilter>{SmartCleanupFilter.protected},
          reason: activeReason,
          detailNote: 'Protected while the file or app is active.',
          modifiedAt: modifiedAt,
          itemKind: SmartCleanupItemKind.activeProtected,
          isProtectedByActiveProcess: true,
        );
      }

      final kind = switch (catalogMatch.category) {
        AppCatalogCategory.oldInstaller => SmartCleanupItemKind.oldInstaller,
        AppCatalogCategory.incompleteDownload =>
          SmartCleanupItemKind.incompleteDownload,
        AppCatalogCategory.temporaryFile => SmartCleanupItemKind.temporaryFile,
        _ => SmartCleanupItemKind.oldFile,
      };
      final detailNote = lastOpenedStatus == LastOpenedStatus.uncertain &&
              isOldCandidate
          ? 'Last opened time is uncertain on this drive — not confirmed unused.'
          : catalogMatch.detailNote;
      return SmartCleanupItem(
        path: path,
        name: name,
        sizeBytes: sizeBytes,
        group: SmartCleanupGroup.needsReview,
        filters: <SmartCleanupFilter>{
          SmartCleanupFilter.installersAndTemp,
          if (isLarge) SmartCleanupFilter.largeFiles,
          if (isOldCandidate) SmartCleanupFilter.oldFiles,
        },
        reason: catalogMatch.reason,
        detailNote: detailNote,
        consequence: catalogMatch.consequence,
        regenerationRequirement: catalogMatch.regenerationRequirement,
        modifiedAt: modifiedAt,
        lastOpenedAt: reliableLastOpened,
        lastOpenedStatus: lastOpenedStatus,
        itemKind: kind,
      );
    }

    if (!isLarge && !isOldCandidate) {
      return null;
    }

    final activeReason = activeSnapshot.matchProtectedReason(path);
    if (activeReason != null) {
      return SmartCleanupItem(
        path: path,
        name: name,
        sizeBytes: sizeBytes,
        group: SmartCleanupGroup.protected,
        filters: const <SmartCleanupFilter>{SmartCleanupFilter.protected},
        reason: activeReason,
        detailNote: 'Protected while the file or app is active.',
        modifiedAt: modifiedAt,
        itemKind: SmartCleanupItemKind.activeProtected,
        isProtectedByActiveProcess: true,
      );
    }

    final filters = <SmartCleanupFilter>{
      if (isLarge) SmartCleanupFilter.largeFiles,
      if (isOldCandidate) SmartCleanupFilter.oldFiles,
    };

    final reasonParts = <String>[];
    if (isOldCandidate && isInDownloads) {
      reasonParts.add('Old download');
    } else if (isOldCandidate) {
      reasonParts.add('Older file');
    }
    if (isLarge) {
      reasonParts.add('Large file');
    }

    final detailNote = lastOpenedStatus == LastOpenedStatus.uncertain &&
            isOldCandidate
        ? 'Last opened time is uncertain on this drive — not confirmed unused.'
        : recentlyOpened
            ? 'Recently opened — kept out of old-file suggestions.'
            : null;

    return SmartCleanupItem(
      path: path,
      name: name,
      sizeBytes: sizeBytes,
      group: SmartCleanupGroup.needsReview,
      filters: filters,
      reason: reasonParts.join(' · '),
      detailNote: detailNote,
      consequence: 'Moves file to Recovery (still on disk until Recovery is emptied).',
      regenerationRequirement: 'Restore from Recovery if needed.',
      modifiedAt: modifiedAt,
      lastOpenedAt: reliableLastOpened,
      lastOpenedStatus: lastOpenedStatus,
      itemKind:
          isLarge ? SmartCleanupItemKind.largeFile : SmartCleanupItemKind.oldFile,
    );
  }

  static String _packageManagerLabel(PostUpdateCleanupKind kind) {
    return switch (kind) {
      PostUpdateCleanupKind.autoremoveOldPackages ||
      PostUpdateCleanupKind.aptPackageCache =>
        'APT',
      PostUpdateCleanupKind.oldSnapRevisions => 'Snap',
      PostUpdateCleanupKind.unusedFlatpakRuntimes => 'Flatpak',
      PostUpdateCleanupKind.oldSystemLogs ||
      PostUpdateCleanupKind.systemCrashReports =>
        'System',
    };
  }

  static int _computeDirSize(Directory dir) {
    var total = 0;
    final stack = <Directory>[dir];
    while (stack.isNotEmpty) {
      final current = stack.removeLast();
      List<FileSystemEntity> entries;
      try {
        entries = current.listSync(followLinks: false);
      } catch (_) {
        continue;
      }
      for (final entry in entries) {
        if (entry is Directory) {
          stack.add(entry);
        } else if (entry is File) {
          try {
            total += entry.lengthSync();
          } catch (_) {
            // Skip unreadable entries.
          }
        }
      }
    }
    return total;
  }

  static bool _isInside(String path, String parent) {
    if (parent.isEmpty) {
      return false;
    }
    return path == parent || path.startsWith('$parent/');
  }

  static String _basename(String path) {
    final idx = path.lastIndexOf('/');
    if (idx < 0 || idx == path.length - 1) {
      return path;
    }
    return path.substring(idx + 1);
  }

  static String _extension(String name) {
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) {
      return '';
    }
    return name.substring(dot + 1).toLowerCase();
  }
}
