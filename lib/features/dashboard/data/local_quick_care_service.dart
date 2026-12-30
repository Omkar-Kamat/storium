import '../../../core/utils/byte_formatter.dart';
import '../../cleanup/domain/duplicate_models.dart';
import '../../media_review/domain/downloads_inbox_service.dart';
import '../../storage/domain/smart_cleanup_models.dart';
import '../../storage/domain/smart_cleanup_service.dart';
import '../../updates/domain/update_service.dart';
import '../domain/home_models.dart';
import '../domain/quick_care_service.dart';
import '../domain/recommendation_models.dart';

/// Pure-Dart [QuickCareService] that composes existing feature engines
/// ([SmartCleanupService], [UpdateService], [DownloadsInboxService]) without
/// creating a separate scanner or cleanup engine (`HOM-04`).
class LocalQuickCareService implements QuickCareService {
  /// Creates a [LocalQuickCareService].
  LocalQuickCareService({
    required this._smartCleanupService,
    this._updateService,
    this._downloadsInboxService,
    DateTime Function()? clock,
  }) : _clock = clock ?? _defaultUtcClock;

  final SmartCleanupService _smartCleanupService;
  final UpdateService? _updateService;
  final DownloadsInboxService? _downloadsInboxService;
  final DateTime Function() _clock;

  static DateTime _defaultUtcClock() => DateTime.now().toUtc();

  @override
  Future<QuickCarePlan> buildPlan(
    List<RecommendationItem> recommendations,
  ) async {
    final now = _clock().toUtc();
    final activeKeys = recommendations.map((r) => r.key).toSet();
    final hasDupRecommendation =
        recommendations.any((r) => r.source == RecommendationSource.duplicates);
    final hasCleanupRecommendation = activeKeys.contains('smart_cleanup:regenerable') ||
        recommendations.any((r) => r.source == RecommendationSource.cleanup);

    final steps = <QuickCareStep>[];
    final warnings = <String>[];

    SmartCleanupScanResult? scanResult;
    if (hasCleanupRecommendation || hasDupRecommendation) {
      scanResult = await _smartCleanupService.scan(
        includeDuplicates: hasDupRecommendation,
      );
    }

    if (scanResult != null) {
      final regenerableItems = scanResult
          .itemsForGroup(SmartCleanupGroup.regenerable)
          .where((item) => !item.isProtectedByActiveProcess)
          .toList(growable: false);

      if (regenerableItems.isNotEmpty) {
        final regenPlan = _smartCleanupService.buildCleanupPlan(regenerableItems);
        if (regenPlan.entries.isNotEmpty) {
          steps.add(
            QuickCareStep(
              id: 'quick_care:regenerable',
              kind: QuickCareStepKind.regenerableCleanup,
              title:
                  'Move ${regenPlan.entries.length} regenerable cache '
                  '${regenPlan.entries.length == 1 ? 'item' : 'items'} to Recovery',
              explanation:
                  'Verified app caches, thumbnails, and build folders that can '
                  'be rebuilt automatically when needed.',
              consequence:
                  '${ByteFormatter.format(regenPlan.recoverableBytes)} moves to Recovery '
                  '(still on disk until you empty Recovery).',
              itemCount: regenPlan.entries.length,
              estimatedBytes: regenPlan.potentialSavingsBytes,
              canExecuteInQuickCare: true,
              cleanupItems: regenerableItems,
            ),
          );
        }
      }

      if (hasDupRecommendation && scanResult.duplicateGroups.isNotEmpty) {
        final exactGroups = scanResult.duplicateGroups
            .where((g) => g.kind == DuplicateKind.exact)
            .toList(growable: false);
        final similarCount = scanResult.duplicateGroups
            .where((g) => g.kind == DuplicateKind.similarPhoto)
            .length;

        if (similarCount > 0) {
          warnings.add(
            '$similarCount similar photo '
            '${similarCount == 1 ? 'group requires' : 'groups require'} '
            'manual side-by-side review and are excluded from Quick Care.',
          );
        }

        if (exactGroups.isNotEmpty) {
          final exactExtraIds = <String>{};
          for (final group in exactGroups) {
            for (final item in group.items) {
              if (item.path != group.suggestedKeepPath &&
                  !item.isProtectedCopy) {
                exactExtraIds.add(item.path);
              }
            }
          }
          final exactDupItems = scanResult
              .itemsForGroup(SmartCleanupGroup.needsReview)
              .where(
                (item) =>
                    item.filters.contains(SmartCleanupFilter.duplicates) &&
                    exactExtraIds.contains(item.path) &&
                    !item.isProtectedByActiveProcess &&
                    !item.isSuggestedKeep,
              )
              .toList(growable: false);

          if (exactDupItems.isNotEmpty) {
            final dupPlan = _smartCleanupService.buildCleanupPlan(exactDupItems);
            if (dupPlan.entries.isNotEmpty) {
              steps.add(
                QuickCareStep(
                  id: 'quick_care:exact_duplicates',
                  kind: QuickCareStepKind.exactDuplicates,
                  title:
                      'Move ${dupPlan.entries.length} verified exact duplicate '
                      '${dupPlan.entries.length == 1 ? 'copy' : 'copies'} to Recovery',
                  explanation:
                      'Byte-verified duplicate files where a better or preferred '
                      'copy is kept safe.',
                  consequence:
                      '${ByteFormatter.format(dupPlan.recoverableBytes)} moves to '
                      'Recovery; kept and protected copies stay untouched.',
                  itemCount: dupPlan.entries.length,
                  estimatedBytes: dupPlan.potentialSavingsBytes,
                  canExecuteInQuickCare: true,
                  isSelected: false,
                  cleanupItems: exactDupItems,
                ),
              );
            }
          }
        }
      }
    }

    final downloadsRec = recommendations
        .where((r) => r.source == RecommendationSource.downloads)
        .firstOrNull;
    if (downloadsRec != null && _downloadsInboxService != null) {
      final inboxItems = await _downloadsInboxService.loadInboxItems();
      if (inboxItems.isNotEmpty) {
        final totalBytes = inboxItems.fold<int>(
          0,
          (sum, item) => sum + item.sizeBytes,
        );
        steps.add(
          QuickCareStep(
            id: 'quick_care:downloads',
            kind: QuickCareStepKind.reviewDownloads,
            title: 'Review ${inboxItems.length} files in Downloads',
            explanation:
                'Personal downloads need your choice to file into folders or '
                'move to Recovery.',
            consequence: 'Opens Organise so you can review them safely.',
            itemCount: inboxItems.length,
            estimatedBytes: totalBytes,
            canExecuteInQuickCare: false,
            isSelected: false,
            followUpAction: downloadsRec.action,
          ),
        );
      }
    }

    final updateRec = recommendations
        .where((r) => r.source == RecommendationSource.updates)
        .firstOrNull;
    if (updateRec != null && _updateService != null) {
      final updateSnapshot = await _updateService.loadCachedSnapshot();
      if (updateSnapshot != null &&
          (updateSnapshot.totalCount > 0 ||
              updateSnapshot.systemRebootRequired)) {
        steps.add(
          QuickCareStep(
            id: 'quick_care:updates',
            kind: QuickCareStepKind.reviewUpdates,
            title: updateSnapshot.systemRebootRequired
                ? 'Restart needed to finish updates'
                : 'Review ${updateSnapshot.totalCount} pending '
                    '${updateSnapshot.totalCount == 1 ? 'update' : 'updates'}',
            explanation:
                'System and app updates run in Maintain with your '
                'administrator confirmation.',
            consequence: 'Opens Maintain to review and install updates.',
            itemCount: updateSnapshot.totalCount > 0
                ? updateSnapshot.totalCount
                : 1,
            estimatedBytes: 0,
            canExecuteInQuickCare: false,
            isSelected: false,
            followUpAction: updateRec.action,
          ),
        );
      }
    }

    return _rebuildWithDeduplicatedCleanup(
      QuickCarePlan(
        planId: 'quick_care_${now.millisecondsSinceEpoch}',
        createdAt: now,
        steps: List<QuickCareStep>.unmodifiable(steps),
        warnings: List<String>.unmodifiable(warnings),
      ),
    );
  }

  @override
  QuickCarePlan toggleStep(
    QuickCarePlan plan, {
    required String stepId,
    required bool isSelected,
  }) {
    final updatedSteps = plan.steps
        .map(
          (step) => step.id == stepId && step.canExecuteInQuickCare
              ? step.copyWith(isSelected: isSelected)
              : step,
        )
        .toList(growable: false);

    return _rebuildWithDeduplicatedCleanup(
      QuickCarePlan(
        planId: plan.planId,
        createdAt: plan.createdAt,
        steps: List<QuickCareStep>.unmodifiable(updatedSteps),
        warnings: plan.warnings,
      ),
    );
  }

  @override
  Future<QuickCareExecutionResult> executePlan(
    QuickCarePlan plan, {
    required bool userApproved,
  }) async {
    if (!userApproved) {
      throw ArgumentError.value(
        userApproved,
        'userApproved',
        'Quick Care execution requires explicit user confirmation.',
      );
    }

    final cleanupPlan = plan.deduplicatedCleanupPlan;
    if (cleanupPlan == null || cleanupPlan.entries.isEmpty) {
      return const QuickCareExecutionResult(
        movedCount: 0,
        packageCleanupsCompleted: 0,
        heldInRecoveryBytes: 0,
        actuallyReclaimedBytes: 0,
        reconciliationNote: 'No cleanup steps were selected.',
      );
    }

    final result = await _smartCleanupService.executeCleanupPlan(
      cleanupPlan,
      userApproved: true,
    );

    return QuickCareExecutionResult(
      movedCount: result.movedCount,
      packageCleanupsCompleted: result.packageCleanupsCompleted,
      heldInRecoveryBytes: result.heldInRecoveryBytes,
      actuallyReclaimedBytes: result.actuallyReclaimedBytes,
      reconciliationNote: result.reconciliationNote,
      failedPaths: result.failedPaths,
      adminAuthCancelled: result.adminAuthCancelled,
      errorMessage: result.errorMessage,
    );
  }

  QuickCarePlan _rebuildWithDeduplicatedCleanup(QuickCarePlan plan) {
    final selectedItems = <SmartCleanupItem>[];
    for (final step in plan.steps) {
      if (step.canExecuteInQuickCare && step.isSelected) {
        selectedItems.addAll(step.cleanupItems);
      }
    }

    if (selectedItems.isEmpty) {
      return QuickCarePlan(
        planId: plan.planId,
        createdAt: plan.createdAt,
        steps: plan.steps,
        warnings: plan.warnings,
      );
    }

    final cleanupPlan = _smartCleanupService.buildCleanupPlan(selectedItems);
    return QuickCarePlan(
      planId: plan.planId,
      createdAt: plan.createdAt,
      steps: plan.steps,
      deduplicatedCleanupPlan: cleanupPlan,
      estimatedRecoveryBytes: cleanupPlan.recoverableBytes,
      estimatedImmediateReclaimBytes: cleanupPlan.immediateReclaimCandidateBytes,
      deduplicatedOverlapCount: cleanupPlan.deduplicatedOverlapCount,
      warnings: <String>[
        ...plan.warnings,
        ...cleanupPlan.warnings,
      ],
    );
  }
}
