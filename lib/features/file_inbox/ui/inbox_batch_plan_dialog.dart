import 'package:material_ui/material_ui.dart';

import '../../../core/database/models/favourite_folder_entry.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../domain/inbox_batch_plan_models.dart';
import 'file_inbox_controller.dart';

/// Reviewable batch organisation plan dialog (`INB-04`, `INB-05`, `INB-08`,
/// `INB-09`, `INB-10`).
///
/// Returns the approved [InboxBatchPlan] when the user clicks `Apply plan`,
/// or `null` if cancelled.
class InboxBatchPlanDialog extends StatefulWidget {
  /// Creates an [InboxBatchPlanDialog].
  const InboxBatchPlanDialog({
    required this.initialPlan,
    required this.controller,
    super.key,
  });

  /// Initial generated batch plan.
  final InboxBatchPlan initialPlan;

  /// Controller providing conflict refresh, folder targets, and folder picker.
  final FileInboxController controller;

  @override
  State<InboxBatchPlanDialog> createState() => _InboxBatchPlanDialogState();
}

class _InboxBatchPlanDialogState extends State<InboxBatchPlanDialog> {
  late InboxBatchPlan _plan;
  bool _isRefreshing = false;

  @override
  void initState() {
    super.initState();
    _plan = widget.initialPlan;
  }

  Future<void> _updateItem(
    int index,
    InboxBatchPlanItem Function(InboxBatchPlanItem current) transform,
  ) async {
    final items = List<InboxBatchPlanItem>.from(_plan.items);
    items[index] = transform(items[index]);
    setState(() => _isRefreshing = true);
    try {
      final refreshed = await widget.controller.refreshBatchPlan(
        _plan.copyWith(items: items),
      );
      if (mounted) {
        setState(() => _plan = refreshed);
      }
    } finally {
      if (mounted) {
        setState(() => _isRefreshing = false);
      }
    }
  }

  Future<void> _browseDestination(int index, String? initialPath) async {
    final picked = await widget.controller.batchService?.pickFolder(
      initialPath: initialPath,
    );
    if (picked == null || picked.trim().isEmpty || !mounted) {
      return;
    }
    await _updateItem(
      index,
      (item) => item.copyWith(
        action: InboxPlanAction.move,
        destinationDir: picked,
        confidence: InboxSuggestionConfidence.manual,
        reason: 'Chosen manually',
        isRejected: false,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final targets = widget.controller.folderTargets;
    final foldersToCreate = _plan.foldersToCreate;
    final unresolved = _plan.unresolvedConflictCount;

    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.playlist_add_check_rounded, color: colorScheme.primary),
          const SizedBox(width: AppSpacing.sm),
          const Expanded(child: Text('Review Batch Organisation Plan')),
        ],
      ),
      content: SizedBox(
        width: 820,
        height: 540,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _PlanSummaryStrip(
              plan: _plan,
              foldersToCreate: foldersToCreate,
              unresolvedConflicts: unresolved,
            ),
            if (foldersToCreate.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              Container(
                padding: const EdgeInsets.all(AppSpacing.sm),
                decoration: BoxDecoration(
                  color: colorScheme.secondaryContainer.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Folders to create (${foldersToCreate.length}):',
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      foldersToCreate.join(' · '),
                      style: theme.textTheme.bodySmall,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.sm),
            const Divider(height: 1),
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                itemCount: _plan.items.length,
                separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.xs),
                itemBuilder: (context, index) {
                  final item = _plan.items[index];
                  return _PlanItemCard(
                    key: ValueKey<String>(item.id),
                    item: item,
                    targets: targets,
                    isBusy: _isRefreshing,
                    onToggleReject: () => _updateItem(
                      index,
                      (cur) => cur.copyWith(isRejected: !cur.isRejected),
                    ),
                    onActionChanged: (action) => _updateItem(
                      index,
                      (cur) => cur.copyWith(
                        action: action,
                        isRejected: false,
                      ),
                    ),
                    onSelectTarget: (target) => _updateItem(
                      index,
                      (cur) => cur.copyWith(
                        action: InboxPlanAction.move,
                        destinationDir: target.path,
                        confidence: InboxSuggestionConfidence.manual,
                        reason: 'Folder Target "${target.label}"',
                        isRejected: false,
                      ),
                    ),
                    onBrowseDestination: () =>
                        _browseDestination(index, item.destinationDir),
                    onConflictResolutionChanged: (res) => _updateItem(
                      index,
                      (cur) => cur.copyWith(conflictResolution: res),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isRefreshing ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: !_isRefreshing && _plan.isReadyToExecute
              ? () => Navigator.of(context).pop(_plan)
              : null,
          icon: const Icon(Icons.check_rounded, size: 18),
          label: Text(
            'Apply plan (${_plan.activeItems.length})',
          ),
        ),
      ],
    );
  }
}

class _PlanSummaryStrip extends StatelessWidget {
  const _PlanSummaryStrip({
    required this.plan,
    required this.foldersToCreate,
    required this.unresolvedConflicts,
  });

  final InboxBatchPlan plan;
  final List<String> foldersToCreate;
  final int unresolvedConflicts;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final active = plan.activeItems;
    final sidecarCount = plan.totalFileCount - active.length;

    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.xs,
      children: [
        Chip(
          avatar: const Icon(Icons.insert_drive_file_outlined, size: 16),
          label: Text(
            '${active.length} planned (${ByteFormatter.format(plan.totalBytes)})',
          ),
        ),
        if (sidecarCount > 0)
          Chip(
            avatar: const Icon(Icons.link_rounded, size: 16),
            label: Text('+$sidecarCount paired/sidecars kept together'),
          ),
        if (foldersToCreate.isNotEmpty)
          Chip(
            avatar: const Icon(Icons.create_new_folder_outlined, size: 16),
            label: Text('${foldersToCreate.length} new folders'),
          ),
        if (unresolvedConflicts > 0)
          Chip(
            backgroundColor: colorScheme.errorContainer,
            label: Text(
              '$unresolvedConflicts unresolved conflict(s)',
              style: TextStyle(color: colorScheme.onErrorContainer),
            ),
          ),
      ],
    );
  }
}

class _PlanItemCard extends StatelessWidget {
  const _PlanItemCard({
    required this.item,
    required this.targets,
    required this.isBusy,
    required this.onToggleReject,
    required this.onActionChanged,
    required this.onSelectTarget,
    required this.onBrowseDestination,
    required this.onConflictResolutionChanged,
    super.key,
  });

  final InboxBatchPlanItem item;
  final List<FavouriteFolderEntry> targets;
  final bool isBusy;
  final VoidCallback onToggleReject;
  final ValueChanged<InboxPlanAction> onActionChanged;
  final ValueChanged<FavouriteFolderEntry> onSelectTarget;
  final VoidCallback onBrowseDestination;
  final ValueChanged<InboxConflictResolution> onConflictResolutionChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final primary = item.primaryItem;
    final isRejected = item.isRejected;

    return Container(
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: isRejected
            ? colorScheme.surfaceContainerLowest
            : colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
        border: Border.all(
          color: item.hasUnresolvedConflicts
              ? colorScheme.error
              : colorScheme.outlineVariant,
        ),
      ),
      child: Opacity(
        opacity: isRejected ? 0.55 : 1.0,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        primary.name,
                        style: theme.textTheme.titleSmall?.copyWith(
                          decoration: isRejected
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${primary.sourceFolderLabel} · '
                        '${ByteFormatter.format(primary.totalGroupBytes)} · '
                        '${item.reason}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                _ConfidenceChip(confidence: item.confidence),
                const SizedBox(width: AppSpacing.xs),
                DropdownButton<InboxPlanAction>(
                  value: item.action,
                  isDense: true,
                  underline: const SizedBox.shrink(),
                  onChanged: isBusy || isRejected
                      ? null
                      : (value) {
                          if (value != null) {
                            onActionChanged(value);
                          }
                        },
                  items: InboxPlanAction.values
                      .map(
                        (action) => DropdownMenuItem<InboxPlanAction>(
                          value: action,
                          child: Text(action.label),
                        ),
                      )
                      .toList(growable: false),
                ),
                const SizedBox(width: AppSpacing.xs),
                TextButton.icon(
                  onPressed: isBusy ? null : onToggleReject,
                  icon: Icon(
                    isRejected ? Icons.undo_rounded : Icons.close_rounded,
                    size: 16,
                  ),
                  label: Text(isRejected ? 'Restore' : 'Reject'),
                ),
              ],
            ),
            if (item.associatedItems.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                'Paired together: '
                '${item.associatedItems.map((e) => e.name).join(', ')}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colorScheme.primary,
                ),
              ),
            ],
            if (!isRejected && item.action == InboxPlanAction.move) ...[
              const SizedBox(height: AppSpacing.xs),
              Row(
                children: [
                  Icon(
                    Icons.subdirectory_arrow_right_rounded,
                    size: 16,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      item.destinationDir ?? 'No destination selected',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (item.foldersToCreate.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(right: AppSpacing.xs),
                      child: Tooltip(
                        message:
                            'Creates: ${item.foldersToCreate.join(', ')}',
                        child: const Chip(
                          visualDensity: VisualDensity.compact,
                          label: Text('Creates folder'),
                        ),
                      ),
                    ),
                  if (targets.isNotEmpty)
                    PopupMenuButton<FavouriteFolderEntry>(
                      tooltip: 'Choose Folder Target',
                      onSelected: onSelectTarget,
                      itemBuilder: (_) => targets
                          .map(
                            (t) => PopupMenuItem<FavouriteFolderEntry>(
                              value: t,
                              child: Text(t.label),
                            ),
                          )
                          .toList(growable: false),
                      child: const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        child: Text('Targets ▾'),
                      ),
                    ),
                  TextButton(
                    onPressed: isBusy ? null : onBrowseDestination,
                    child: const Text('Browse…'),
                  ),
                ],
              ),
            ],
            if (!isRejected && item.conflicts.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.xs),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: item.hasUnresolvedConflicts
                      ? colorScheme.errorContainer.withValues(alpha: 0.65)
                      : colorScheme.tertiaryContainer.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
                ),
                child: Row(
                  children: [
                    Icon(
                      item.hasUnresolvedConflicts
                          ? Icons.warning_amber_rounded
                          : Icons.info_outline_rounded,
                      size: 16,
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Expanded(
                      child: Text(
                        item.conflicts.map((c) => c.description).join(' '),
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    DropdownButton<InboxConflictResolution>(
                      value: item.conflictResolution,
                      isDense: true,
                      underline: const SizedBox.shrink(),
                      onChanged: isBusy
                          ? null
                          : (value) {
                              if (value != null) {
                                onConflictResolutionChanged(value);
                              }
                            },
                      items: InboxConflictResolution.values
                          .map(
                            (res) => DropdownMenuItem<InboxConflictResolution>(
                              value: res,
                              child: Text(res.label),
                            ),
                          )
                          .toList(growable: false),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ConfidenceChip extends StatelessWidget {
  const _ConfidenceChip({required this.confidence});

  final InboxSuggestionConfidence confidence;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final bg = switch (confidence) {
      InboxSuggestionConfidence.learned => colorScheme.primaryContainer,
      InboxSuggestionConfidence.targetMatch => colorScheme.secondaryContainer,
      InboxSuggestionConfidence.heuristic => colorScheme.surfaceContainerHighest,
      InboxSuggestionConfidence.manual => colorScheme.tertiaryContainer,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        confidence.label,
        style: Theme.of(context).textTheme.labelSmall,
      ),
    );
  }
}
