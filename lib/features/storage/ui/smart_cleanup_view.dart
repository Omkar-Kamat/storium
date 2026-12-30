import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/preview/domain/quick_look_models.dart';
import '../../../core/preview/ui/quick_look_dialog.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/app_toast.dart';
import '../../../core/widgets/empty_state.dart';
import '../../cleanup/domain/duplicate_models.dart';
import '../../cleanup/ui/best_copy_compare_dialog.dart';
import '../../cleanup/ui/best_copy_group_card.dart';
import '../domain/smart_cleanup_models.dart';
import 'smart_cleanup_controller.dart';

/// Unified V2 Smart Cleanup view inside Storage, replacing separate cleanup,
/// large files, old files, and duplicates tools with three safety groups and
/// inline filters.
class SmartCleanupView extends StatefulWidget {
  /// Creates a [SmartCleanupView].
  const SmartCleanupView({
    required this.controller,
    super.key,
  });

  /// Controller managing Smart Cleanup scan, filters, selection, and Recovery.
  final SmartCleanupController controller;

  @override
  State<SmartCleanupView> createState() => _SmartCleanupViewState();
}

class _SmartCleanupViewState extends State<SmartCleanupView> {
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    unawaited(widget.controller.load());
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _previewAndCleanRegenerable(
    SmartCleanupController controller,
  ) async {
    final plan = controller.buildPlanForRegenerable();
    if (plan == null || plan.isEmpty) {
      return;
    }
    await _reviewAndExecutePlan(controller, plan);
  }

  Future<void> _protectCopy(
    SmartCleanupController controller,
    DuplicateGroup group,
    String path,
  ) async {
    await controller.protectAsPreferredCopy(group, path);
    if (!mounted) {
      return;
    }
    showAppToast(
      context: context,
      message: 'Protected as preferred copy and kept out of Recovery.',
    );
  }

  Future<void> _openBestCopyCompare(
    BuildContext context,
    SmartCleanupController controller,
    DuplicateGroup group, {
    String? candidatePath,
  }) {
    return showDialog<void>(
      context: context,
      builder: (_) => BestCopyCompareDialog(
        group: group,
        initialKeepPath: controller.keepPathForGroup(group),
        initialRightPath: candidatePath,
        isSelectedForRemoval: controller.isSelectedForRemoval,
        isCopyProtected: controller.isCopyProtected,
        thumbnailFor: controller.thumbnailFor,
        onSetKeepPath: (path) => controller.setKeepPathForGroup(group, path),
        onToggleRemoval: (path, selected) =>
            controller.toggleDuplicateRemoval(group, path, selected),
        onProtectCopy: (path) => _protectCopy(controller, group, path),
        onShowInFolder: (path) =>
            unawaited(controller.openContainingFolderPath(path)),
      ),
    );
  }

  Future<void> _confirmMoveSelected(
    SmartCleanupController controller,
  ) async {
    final plan = controller.buildPlanForSelection();
    if (plan == null || plan.isEmpty) {
      return;
    }
    await _reviewAndExecutePlan(controller, plan);
  }

  Future<void> _reviewAndExecutePlan(
    SmartCleanupController controller,
    SmartCleanupPlan plan,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => _CleanupPlanApprovalDialog(plan: plan),
    );
    if (confirmed != true || !mounted) {
      return;
    }

    final execResult = await controller.executeApprovedPlan(plan);
    if (!mounted || execResult == null || execResult.totalCompletedCount == 0) {
      return;
    }
    _showExecutionToast(controller, execResult);
  }

  void _showExecutionToast(
    SmartCleanupController controller,
    SmartCleanupExecutionResult result,
  ) {
    showAppToast(
      context: context,
      message: result.reconciliationNote,
      icon: result.heldInRecoveryBytes > 0
          ? Icons.restore_from_trash_outlined
          : Icons.check_circle_outline,
      onUndo: result.trashEntryIds.isNotEmpty
          ? () => unawaited(controller.undoLastMove())
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final controller = widget.controller;
        if (controller.isLoading && controller.scanResult == null) {
          return const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(),
                SizedBox(height: AppSpacing.md),
                Text('Scanning caches, duplicates, and large or older files...'),
              ],
            ),
          );
        }

        final visibleItems = controller.visibleItems;
        final regenSummary = controller.summaryFor(SmartCleanupGroup.regenerable);
        final reviewSummary = controller.summaryFor(SmartCleanupGroup.needsReview);
        final protectedSummary = controller.summaryFor(SmartCleanupGroup.protected);

        return Focus(
          onKeyEvent: (node, event) =>
              _handleKeyEvent(event, controller, visibleItems),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
            _buildGroupCards(
              context,
              controller,
              regenSummary,
              reviewSummary,
              protectedSummary,
            ),
            const SizedBox(height: AppSpacing.md),
            _buildFilterAndSearchBar(context, controller),
            if (controller.errorMessage != null) ...[
              const SizedBox(height: AppSpacing.sm),
              _ErrorNotice(message: controller.errorMessage!),
            ],
            if (controller.lastExecutionResult != null) ...[
              const SizedBox(height: AppSpacing.sm),
              _ExecutionResultBanner(
                result: controller.lastExecutionResult!,
                onUndo: controller.lastExecutionResult!.trashEntryIds.isNotEmpty
                    ? () => unawaited(controller.undoLastMove())
                    : null,
              ),
            ],
            if (controller.selectedPaths.isNotEmpty ||
                controller.activeFilter == SmartCleanupFilter.duplicates) ...[
              const SizedBox(height: AppSpacing.sm),
              _buildSelectionBar(context, controller),
            ],
            const SizedBox(height: AppSpacing.sm),
            Expanded(
              child: controller.activeFilter == SmartCleanupFilter.duplicates &&
                      controller.duplicateGroups.isNotEmpty
                  ? ListView.separated(
                      itemCount: controller.duplicateGroups.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(height: AppSpacing.md),
                      itemBuilder: (context, index) {
                        final group = controller.duplicateGroups[index];
                        return BestCopyGroupCard(
                          group: group,
                          keepPath: controller.keepPathForGroup(group),
                          isSelectedForRemoval: controller.isSelectedForRemoval,
                          isCopyProtected: controller.isCopyProtected,
                          thumbnailFor: controller.thumbnailFor,
                          onSetKeepPath: (path) =>
                              controller.setKeepPathForGroup(group, path),
                          onToggleRemoval: (path, selected) =>
                              controller.toggleDuplicateRemoval(
                                group,
                                path,
                                selected,
                              ),
                          onShowInFolder: (path) => unawaited(
                            controller.openContainingFolderPath(path),
                          ),
                          onSelectSuggestedExact: () =>
                              controller.selectSuggestedExactForGroup(group),
                          onCompareSideBySide: ([candidatePath]) => unawaited(
                            _openBestCopyCompare(
                              context,
                              controller,
                              group,
                              candidatePath: candidatePath,
                            ),
                          ),
                          onProtectCopy: (path) => unawaited(
                            _protectCopy(controller, group, path),
                          ),
                        );
                      },
                    )
                  : visibleItems.isEmpty
                  ? EmptyState(
                      icon: Icons.check_circle_outline,
                      title: 'Nothing in this view',
                      description: controller.activeGroup == null &&
                              controller.activeFilter == SmartCleanupFilter.all
                          ? 'No caches, duplicates, or large/older files need attention.'
                          : 'Try switching groups or clearing the active filter.',
                      actionLabel: controller.activeFilter != SmartCleanupFilter.all ||
                              controller.activeGroup != null
                          ? 'Show all actionable items'
                          : null,
                      onAction: controller.activeFilter != SmartCleanupFilter.all ||
                              controller.activeGroup != null
                          ? () => controller.setGroupAndFilter(
                                filter: SmartCleanupFilter.all,
                              )
                          : null,
                    )
                  : Card(
                      margin: EdgeInsets.zero,
                      clipBehavior: Clip.antiAlias,
                      child: ListView.separated(
                        itemCount: visibleItems.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (context, index) {
                          final item = visibleItems[index];
                          return _SmartCleanupRow(
                            item: item,
                            isSelected: controller.selectedPaths.contains(item.path),
                            onToggleSelect: item.isSelectable
                                ? () => controller.toggleSelected(item)
                                : null,
                            onOpenFolder: () =>
                                unawaited(controller.openContainingFolder(item)),
                            onQuickLook: () {
                              final source = controller.selectedPaths.isNotEmpty
                                  ? visibleItems
                                      .where((entry) => controller.selectedPaths
                                          .contains(entry.path))
                                      .toList(growable: false)
                                  : visibleItems;
                              final list = source.isNotEmpty ? source : visibleItems;
                              final idx = list
                                  .indexWhere((entry) => entry.path == item.path)
                                  .clamp(0, list.isEmpty ? 0 : list.length - 1);
                              unawaited(
                                _openQuickLookForItems(
                                  items: list,
                                  initialIndex: idx,
                                ),
                              );
                            },
                          );
                        },
                      ),
                    ),
            ),
          ],
          ),
        );
      },
    );
  }

  KeyEventResult _handleKeyEvent(
    KeyEvent event,
    SmartCleanupController controller,
    List<SmartCleanupItem> visibleItems,
  ) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.space) {
      return KeyEventResult.ignored;
    }
    final primaryWidget = FocusManager.instance.primaryFocus?.context?.widget;
    if (primaryWidget is EditableText) {
      return KeyEventResult.ignored;
    }
    final selected = visibleItems
        .where((item) => controller.selectedPaths.contains(item.path))
        .toList(growable: false);
    final target = selected.isNotEmpty ? selected : visibleItems;
    if (target.isEmpty) {
      return KeyEventResult.ignored;
    }
    unawaited(_openQuickLookForItems(items: target, initialIndex: 0));
    return KeyEventResult.handled;
  }

  Future<void> _openQuickLookForItems({
    required List<SmartCleanupItem> items,
    required int initialIndex,
  }) async {
    if (items.isEmpty || !mounted) {
      return;
    }
    await showQuickLookDialog(
      context: context,
      items: items
          .map(
            (item) => QuickLookItem(
              path: item.path,
              displayName: item.name,
              sizeBytes: item.sizeBytes,
              categoryLabel: item.group.label,
              isFolder: item.isFolder,
              isProtected: item.group == SmartCleanupGroup.protected,
              extraMetadata: <String, String>{'Reason': item.reason},
            ),
          )
          .toList(growable: false),
      initialIndex: initialIndex,
    );
  }

  Widget _buildGroupCards(
    BuildContext context,
    SmartCleanupController controller,
    SmartCleanupGroupSummary regen,
    SmartCleanupGroupSummary review,
    SmartCleanupGroupSummary protected,
  ) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: _GroupCard(
            title: 'Regenerable',
            subtitle: 'Verified caches and build output',
            countLabel:
                '${regen.itemCount} items · ${ByteFormatter.format(regen.totalBytes)}',
            icon: Icons.cleaning_services_outlined,
            isActive: controller.activeGroup == SmartCleanupGroup.regenerable,
            onTap: () => controller.setGroup(
              controller.activeGroup == SmartCleanupGroup.regenerable
                  ? null
                  : SmartCleanupGroup.regenerable,
            ),
            trailing: regen.itemCount > 0
                ? FilledButton.tonal(
                    onPressed: controller.isCleaning
                        ? null
                        : () => unawaited(
                              _previewAndCleanRegenerable(controller),
                            ),
                    child: const Text('Preview & Clean'),
                  )
                : null,
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: _GroupCard(
            title: 'Needs review',
            subtitle: 'Duplicates, old downloads, large files',
            countLabel:
                '${review.itemCount} items · ${ByteFormatter.format(review.totalBytes)}',
            icon: Icons.fact_check_outlined,
            isActive: controller.activeGroup == SmartCleanupGroup.needsReview,
            onTap: () => controller.setGroup(
              controller.activeGroup == SmartCleanupGroup.needsReview
                  ? null
                  : SmartCleanupGroup.needsReview,
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: _GroupCard(
            title: 'Protected',
            subtitle: 'Source code, important folders, system files',
            countLabel: '${protected.itemCount} excluded by default',
            icon: Icons.shield_outlined,
            isActive: controller.activeGroup == SmartCleanupGroup.protected,
            onTap: () => controller.setGroup(
              controller.activeGroup == SmartCleanupGroup.protected
                  ? null
                  : SmartCleanupGroup.protected,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFilterAndSearchBar(
    BuildContext context,
    SmartCleanupController controller,
  ) {
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final filter in SmartCleanupFilter.values)
          FilterChip(
            label: Text(filter.label),
            selected: controller.activeFilter == filter,
            onSelected: (_) => controller.setFilter(filter),
          ),
        SizedBox(
          width: 220,
          child: TextField(
            controller: _searchController,
            onChanged: controller.setSearchQuery,
            decoration: const InputDecoration(
              hintText: 'Search items...',
              prefixIcon: Icon(Icons.search, size: 18),
              isDense: true,
            ),
          ),
        ),
        PopupMenuButton<SmartCleanupSortField>(
          tooltip: 'Sort by',
          onSelected: controller.setSort,
          itemBuilder: (context) => [
            for (final field in SmartCleanupSortField.values)
              PopupMenuItem<SmartCleanupSortField>(
                value: field,
                child: Row(
                  children: [
                    if (controller.sortField == field)
                      Icon(
                        controller.sortAscending
                            ? Icons.arrow_upward
                            : Icons.arrow_downward,
                        size: 16,
                      )
                    else
                      const SizedBox(width: 16),
                    const SizedBox(width: AppSpacing.xs),
                    Text(field.label),
                  ],
                ),
              ),
          ],
          child: Chip(
            avatar: const Icon(Icons.sort, size: 16),
            label: Text('Sort: ${controller.sortField.label}'),
          ),
        ),
      ],
    );
  }

  Widget _buildSelectionBar(
    BuildContext context,
    SmartCleanupController controller,
  ) {
    final selectedCount = controller.selectedPaths.length;
    final selectedSize = ByteFormatter.format(controller.selectedBytes);
    return AppCard(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      child: Row(
        children: [
          Text(
            selectedCount > 0
                ? '$selectedCount selected ($selectedSize)'
                : 'Select items to review',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const Spacer(),
          if (controller.activeFilter == SmartCleanupFilter.duplicates) ...[
            TextButton(
              onPressed: controller.selectExtraDuplicates,
              child: const Text('Select extra exact copies'),
            ),
            const SizedBox(width: AppSpacing.xs),
          ],
          TextButton(
            onPressed: controller.selectAllVisible,
            child: const Text('Select all'),
          ),
          if (selectedCount > 0) ...[
            TextButton(
              onPressed: controller.clearSelection,
              child: const Text('Clear'),
            ),
            const SizedBox(width: AppSpacing.sm),
            FilledButton.icon(
              onPressed: controller.isCleaning
                  ? null
                  : () => unawaited(_confirmMoveSelected(controller)),
              icon: const Icon(Icons.fact_check_outlined, size: 16),
              label: const Text('Review Cleanup Plan'),
            ),
          ],
        ],
      ),
    );
  }
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({
    required this.title,
    required this.subtitle,
    required this.countLabel,
    required this.icon,
    required this.isActive,
    required this.onTap,
    this.trailing,
  });

  final String title;
  final String subtitle;
  final String countLabel;
  final IconData icon;
  final bool isActive;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    const borderRadius = BorderRadius.all(Radius.circular(10));
    return InkWell(
      borderRadius: borderRadius,
      onTap: onTap,
      child: DecoratedBox(
        decoration: isActive
            ? BoxDecoration(
                border: Border.all(color: colorScheme.primary, width: 1.5),
                borderRadius: borderRadius,
              )
            : const BoxDecoration(),
        child: AppCard(
          child: Row(
            children: [
              Icon(
                icon,
                color: isActive ? colorScheme.primary : colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.titleSmall),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(countLabel, style: theme.textTheme.labelMedium),
                  ],
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: AppSpacing.sm),
                trailing!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SmartCleanupRow extends StatelessWidget {
  const _SmartCleanupRow({
    required this.item,
    required this.isSelected,
    required this.onToggleSelect,
    required this.onOpenFolder,
    this.onQuickLook,
  });

  final SmartCleanupItem item;
  final bool isSelected;
  final VoidCallback? onToggleSelect;
  final VoidCallback onOpenFolder;
  final VoidCallback? onQuickLook;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final showUncertainBadge = item.group == SmartCleanupGroup.needsReview &&
        item.filters.contains(SmartCleanupFilter.oldFiles) &&
        item.lastOpenedStatus == LastOpenedStatus.uncertain;

    return InkWell(
      onTap: onToggleSelect,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        child: Row(
          children: [
            Checkbox(
              value: item.isSelectable && isSelected,
              onChanged: onToggleSelect == null ? null : (_) => onToggleSelect!(),
            ),
            const SizedBox(width: AppSpacing.xs),
            Icon(_iconForItem(item), size: 20, color: colorScheme.onSurfaceVariant),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          item.name,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w500,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      _InlineBadge(label: item.group.label),
                      if (item.isProtectedByActiveProcess) ...[
                        const SizedBox(width: AppSpacing.xs),
                        const _InlineBadge(label: 'Active process'),
                      ],
                      if (item.requiresAdmin) ...[
                        const SizedBox(width: AppSpacing.xs),
                        const _InlineBadge(label: 'Admin required'),
                      ],
                      if (item.isSuggestedKeep) ...[
                        const SizedBox(width: AppSpacing.xs),
                        const _InlineBadge(label: 'Suggested keep'),
                      ],
                      if (showUncertainBadge) ...[
                        const SizedBox(width: AppSpacing.xs),
                        const _InlineBadge(label: 'Unsure when last opened'),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${item.reason} · ${item.group == SmartCleanupGroup.needsReview ? item.usageSummary : item.path}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (item.consequence != null || item.detailNote != null)
                    Text(
                      item.consequence ?? item.detailNote!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Text(
              item.sizeBytes > 0 ? ByteFormatter.format(item.sizeBytes) : 'Protected',
              style: theme.textTheme.bodyMedium,
            ),
            if (onQuickLook != null)
              IconButton(
                tooltip: 'Quick Look (Space)',
                onPressed: onQuickLook,
                icon: const Icon(Icons.visibility_outlined, size: 18),
              ),
            IconButton(
              tooltip: 'Show in folder',
              onPressed: onOpenFolder,
              icon: const Icon(Icons.folder_open_outlined, size: 18),
            ),
          ],
        ),
      ),
    );
  }

  static IconData _iconForItem(SmartCleanupItem item) {
    if (item.group == SmartCleanupGroup.protected) {
      return Icons.shield_outlined;
    }
    if (item.group == SmartCleanupGroup.regenerable) {
      return item.isFolder ? Icons.build_circle_outlined : Icons.cached_outlined;
    }
    if (item.filters.contains(SmartCleanupFilter.duplicates)) {
      return Icons.content_copy_outlined;
    }
    return Icons.insert_drive_file_outlined;
  }
}

class _InlineBadge extends StatelessWidget {
  const _InlineBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          color: colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _CleanupPlanApprovalDialog extends StatelessWidget {
  const _CleanupPlanApprovalDialog({required this.plan});

  final SmartCleanupPlan plan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final previewEntries = plan.entries.take(12).toList(growable: false);
    return AlertDialog(
      title: const Text('Review deduplicated cleanup plan'),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${plan.entries.length} unique item(s) · '
              'Potential saving: ${ByteFormatter.format(plan.potentialSavingsBytes)}',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: AppSpacing.xs),
            if (plan.recoverableBytes > 0)
              Text(
                '• Moving to Recovery: ${ByteFormatter.format(plan.recoverableBytes)} '
                '(still on disk until Recovery is emptied)',
                style: theme.textTheme.bodySmall,
              ),
            if (plan.immediateReclaimCandidateBytes > 0)
              Text(
                '• Native package cleanup: ${ByteFormatter.format(plan.immediateReclaimCandidateBytes)} '
                '(freed immediately; bypasses Recovery)',
                style: theme.textTheme.bodySmall,
              ),
            if (plan.requiresAdminAuth)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(
                  'Requires administrator authorisation once for this privileged batch.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            if (plan.deduplicatedOverlapCount > 0)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(
                  'Collapsed ${plan.deduplicatedOverlapCount} overlapping selection(s).',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            const SizedBox(height: AppSpacing.md),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: previewEntries.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final entry = previewEntries[index];
                  return ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      entry.item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      '${entry.consequence} · ${entry.regenerationRequirement}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Text(
                      ByteFormatter.format(entry.potentialSavingsBytes),
                    ),
                  );
                },
              ),
            ),
            if (plan.entries.length > previewEntries.length)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.xs),
                child: Text(
                  '...and ${plan.entries.length - previewEntries.length} more items.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(
            plan.hasIrreversibleItems
                ? 'Approve & Run Cleanup'
                : 'Approve & Move to Recovery',
          ),
        ),
      ],
    );
  }
}

class _ExecutionResultBanner extends StatelessWidget {
  const _ExecutionResultBanner({
    required this.result,
    this.onUndo,
  });

  final SmartCleanupExecutionResult result;
  final VoidCallback? onUndo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.sm),
      child: Row(
        children: [
          const Icon(Icons.space_dashboard_outlined, size: 18),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Held in Recovery: ${ByteFormatter.format(result.heldInRecoveryBytes)} · '
                  'Actually reclaimed on disk: ${ByteFormatter.format(result.actuallyReclaimedBytes)}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  result.reconciliationNote,
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          if (onUndo != null)
            TextButton(
              onPressed: onUndo,
              child: const Text('Undo'),
            ),
        ],
      ),
    );
  }
}

class _ErrorNotice extends StatelessWidget {
  const _ErrorNotice({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.sm),
      child: Row(
        children: [
          Icon(Icons.error_outline, color: colorScheme.error, size: 18),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: colorScheme.error),
            ),
          ),
        ],
      ),
    );
  }
}
