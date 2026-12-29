import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/database/models/action_log_entry.dart';
import 'package:storage_keeper/core/services/notification_service.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';
import 'package:storage_keeper/features/storage/ui/recovery_view.dart';

import '../domain/activity_models.dart';
import 'activity_controller.dart';
import 'developer_weekly_report_card.dart';
import 'operation_centre_panel.dart';
import 'weekly_report_card.dart';

/// Activity screen serving as the Global Operation Centre: active/queued
/// operations across scans, cleanup, organisation, and maintenance; searchable
/// and grouped operation history with batch undo; integrated Recovery;
/// consolidated actionable notifications; and admin session lock controls.
class ActivityPage extends StatefulWidget {
  /// Creates an [ActivityPage].
  const ActivityPage({
    this.controller,
    this.initialTab,
    this.onNotificationAction,
    super.key,
  });

  /// Controller backing the Activity screen.
  final ActivityController? controller;

  /// Optional initial tab when navigated from a shortcut or notification.
  final ActivityTab? initialTab;

  /// Optional callback when the user activates a consolidated notification.
  final ValueChanged<NotificationActionTarget>? onNotificationAction;

  @override
  State<ActivityPage> createState() => _ActivityPageState();
}

class _ActivityPageState extends State<ActivityPage> {
  final TextEditingController _searchController = TextEditingController();
  Timer? _searchDebounce;

  @override
  void initState() {
    super.initState();
    final ctrl = widget.controller;
    if (ctrl != null) {
      _searchController.text = ctrl.searchQuery;
      if (widget.initialTab != null) {
        ctrl.setActiveTab(widget.initialTab!);
      }
      ctrl.initialize();
    }
  }

  @override
  void didUpdateWidget(covariant ActivityPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialTab != null &&
        widget.initialTab != oldWidget.initialTab &&
        widget.controller != null) {
      widget.controller!.setActiveTab(widget.initialTab!);
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 120), () {
      if (mounted) {
        widget.controller?.setSearchQuery(value);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    if (controller == null) {
      return const Padding(
        padding: EdgeInsets.all(AppSpacing.xl),
        child: EmptyState.disconnected(
          icon: Icons.history,
          title: 'Activity log unavailable',
          description: 'No activity service is connected.',
        ),
      );
    }

    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final theme = Theme.of(context);
        final recoveryCount =
            controller.recoveryController?.spaceSummary.activeItemCount ?? 0;

        return Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: AppSpacing.md,
                runSpacing: AppSpacing.sm,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 260, maxWidth: 460),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Activity', style: theme.textTheme.headlineMedium),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          'Live operations, searchable history, batch undo, and Recovery.',
                          style: theme.textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.sm,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (controller.hasAdminSessionService)
                        AdminSessionStatusStrip(
                          status: controller.adminSessionStatus,
                          onLockNow: () =>
                              unawaited(controller.lockAdminSessionNow()),
                        ),
                      if (controller.recoveryController != null)
                        SegmentedButton<ActivityTab>(
                          segments: <ButtonSegment<ActivityTab>>[
                            const ButtonSegment<ActivityTab>(
                              value: ActivityTab.operationsAndHistory,
                              icon: Icon(Icons.tune_outlined, size: 16),
                              label: Text('Operations & History'),
                            ),
                            ButtonSegment<ActivityTab>(
                              value: ActivityTab.recovery,
                              icon: const Icon(
                                Icons.restore_from_trash_outlined,
                                size: 16,
                              ),
                              label: Text(
                                recoveryCount > 0
                                    ? 'Recovery ($recoveryCount)'
                                    : 'Recovery',
                              ),
                            ),
                          ],
                          selected: <ActivityTab>{controller.activeTab},
                          onSelectionChanged: (selection) {
                            if (selection.isNotEmpty) {
                              controller.setActiveTab(selection.first);
                            }
                          },
                        ),
                      OutlinedButton.icon(
                        onPressed:
                            controller.isLoading ? null : controller.refresh,
                        icon: const Icon(Icons.refresh, size: 18),
                        label: const Text('Refresh'),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.lg),
              Expanded(
                child: controller.activeTab == ActivityTab.recovery &&
                        controller.recoveryController != null
                    ? RecoveryView(controller: controller.recoveryController!)
                    : _buildOperationsAndHistory(context, controller),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildOperationsAndHistory(
    BuildContext context,
    ActivityController controller,
  ) {
    final report = controller.weeklyReport;
    final liveOps = controller.liveOperations;
    final recentOutcomes = controller.recentOperationOutcomes;
    final notifications = controller.consolidatedNotifications;
    final groups = controller.groupedItems;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
        if (notifications.isNotEmpty) ...[
          ConsolidatedNotificationsCard(
            notifications: notifications,
            onAction: (notif) {
              if (notif.actionTarget == NotificationActionTarget.openRecovery) {
                controller.setActiveTab(ActivityTab.recovery);
              } else {
                widget.onNotificationAction?.call(notif.actionTarget);
              }
            },
            onDismiss: controller.dismissNotification,
            onClearAll: controller.clearNotifications,
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        LiveOperationsCard(
          liveOperations: liveOps,
          recentOutcomes: recentOutcomes,
          onPause: (op) => unawaited(controller.pauseOperation(op)),
          onResume: (op) => unawaited(controller.resumeOperation(op)),
          onCancel: (op) => unawaited(controller.cancelOperation(op)),
        ),
        const SizedBox(height: AppSpacing.md),
        if (report != null) ...[
          WeeklyReportCard(report: report),
          const SizedBox(height: AppSpacing.md),
        ],
        if (controller.autoCareHistory.isNotEmpty) ...[
          _AutoCareHistoryCard(items: controller.autoCareHistory),
          const SizedBox(height: AppSpacing.md),
        ],
        if (controller.statusMessage != null) ...[
          _FeedbackBanner(
            message: controller.statusMessage!,
            isError: false,
            onDismiss: controller.clearMessages,
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        if (controller.errorMessage != null) ...[
          _FeedbackBanner(
            message: controller.errorMessage!,
            isError: true,
            onDismiss: controller.clearMessages,
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        _FilterBar(
          searchController: _searchController,
          onSearchChanged: _onSearchChanged,
          onClearSearch: () {
            _searchController.clear();
            controller.setSearchQuery('');
          },
          typeFilter: controller.typeFilter,
          dateFilter: controller.dateFilter,
          onTypeChanged: controller.setTypeFilter,
          onDateChanged: controller.setDateFilter,
        ),
        if (controller.undoableCount > 0) ...[
          const SizedBox(height: AppSpacing.sm),
          _BatchUndoBar(controller: controller),
        ],
        const SizedBox(height: AppSpacing.md),
        _buildGroupedHistory(context, controller, groups),
        if (report != null) ...[
          const SizedBox(height: AppSpacing.md),
          DisclosureSection(
            title: 'Developer weekly summary',
            child: DeveloperWeeklyReportCard(report: report.developerReport),
          ),
        ],
        ],
      ),
    );
  }

  Widget _buildGroupedHistory(
    BuildContext context,
    ActivityController controller,
    List<ActivityHistoryGroup> groups,
  ) {
    if (controller.isLoading && !controller.hasLoaded) {
      return const EmptyState.loading(
        title: 'Loading activity…',
        description:
            'Gathering active operations, history, and Recovery records.',
      );
    }

    if (!controller.hasLoaded && controller.errorMessage != null) {
      return EmptyState.error(
        title: 'Could not load activity',
        description: controller.errorMessage!,
        onAction: controller.refresh,
      );
    }

    if (groups.isEmpty) {
      return EmptyState(
        icon: Icons.history_toggle_off,
        title: 'No matching activity',
        description: controller.searchQuery.trim().isNotEmpty
            ? 'No history items match "${controller.searchQuery}".'
            : 'Actions from cleanup, sorting, updates, and automation will appear here.',
      );
    }

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var g = 0; g < groups.length; g++) ...[
            Container(
              color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.xs,
              ),
              child: Text(
                '${groups[g].label} (${groups[g].items.length})',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            for (var i = 0; i < groups[g].items.length; i++) ...[
              if (i > 0) const Divider(height: 1),
              _ActivityRow(
                item: groups[g].items[i],
                isSelected: controller.selectedHistoryIds.contains(
                  groups[g].items[i].id,
                ),
                onToggleSelected: groups[g].items[i].canUndo
                    ? () => controller.toggleHistorySelection(
                          groups[g].items[i].id,
                        )
                    : null,
                isUndoing:
                    controller.undoingId == groups[g].items[i].id ||
                    controller.isBatchUndoing,
                onUndo: groups[g].items[i].canUndo
                    ? () => controller.undo(groups[g].items[i])
                    : null,
              ),
            ],
            if (g < groups.length - 1) const Divider(height: 1),
          ],
        ],
      ),
    );
  }
}

class _BatchUndoBar extends StatelessWidget {
  const _BatchUndoBar({required this.controller});

  final ActivityController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final selectedCount = controller.selectedUndoableItems.length;

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.sm,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            selectedCount == 0
                ? '${controller.undoableCount} undoable action(s)'
                : '$selectedCount selected for batch undo',
            style: theme.textTheme.labelLarge,
          ),
          TextButton(
            onPressed: controller.isBatchUndoing
                ? null
                : controller.selectAllUndoable,
            child: const Text('Select undoable'),
          ),
          if (selectedCount > 0) ...[
            TextButton(
              onPressed: controller.isBatchUndoing
                  ? null
                  : controller.clearHistorySelection,
              child: const Text('Clear'),
            ),
            FilledButton.icon(
              onPressed: controller.isBatchUndoing
                  ? null
                  : () => unawaited(controller.batchUndoSelected()),
              icon: const Icon(Icons.undo, size: 16),
              label: Text('Undo selected ($selectedCount)'),
            ),
          ],
        ],
      ),
    );
  }
}

class _FilterBar extends StatelessWidget {
  const _FilterBar({
    required this.searchController,
    required this.onSearchChanged,
    required this.onClearSearch,
    required this.typeFilter,
    required this.dateFilter,
    required this.onTypeChanged,
    required this.onDateChanged,
  });

  final TextEditingController searchController;
  final ValueChanged<String> onSearchChanged;
  final VoidCallback onClearSearch;
  final ActivityTypeFilter typeFilter;
  final ActivityDateFilter dateFilter;
  final ValueChanged<ActivityTypeFilter> onTypeChanged;
  final ValueChanged<ActivityDateFilter> onDateChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: 240,
          child: TextField(
            controller: searchController,
            onChanged: onSearchChanged,
            decoration: InputDecoration(
              hintText: 'Search actions, files, or outcomes...',
              prefixIcon: const Icon(Icons.search, size: 18),
              isDense: true,
              suffixIcon: searchController.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close, size: 16),
                      tooltip: 'Clear search',
                      onPressed: onClearSearch,
                    ),
            ),
          ),
        ),
        for (final filter in ActivityTypeFilter.values)
          FilterChip(
            label: Text(filter.label),
            selected: typeFilter == filter,
            onSelected: (_) => onTypeChanged(filter),
          ),
        const SizedBox(width: AppSpacing.sm),
        DropdownButton<ActivityDateFilter>(
          value: dateFilter,
          onChanged: (value) {
            if (value != null) {
              onDateChanged(value);
            }
          },
          items: [
            for (final filter in ActivityDateFilter.values)
              DropdownMenuItem<ActivityDateFilter>(
                value: filter,
                child: Text(filter.label),
              ),
          ],
        ),
      ],
    );
  }
}

class _ActivityRow extends StatelessWidget {
  const _ActivityRow({
    required this.item,
    required this.isSelected,
    required this.onToggleSelected,
    required this.isUndoing,
    required this.onUndo,
  });

  final ActivityItem item;
  final bool isSelected;
  final VoidCallback? onToggleSelected;
  final bool isUndoing;
  final VoidCallback? onUndo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final localTime = item.createdAt.toLocal();
    final timeLabel =
        '${localTime.year}-${_two(localTime.month)}-${_two(localTime.day)} '
        '${_two(localTime.hour)}:${_two(localTime.minute)}';

    final icon = switch (item.category) {
      ActivityCategory.cleanupAndTrash => Icons.delete_outline,
      ActivityCategory.mediaAndSorting => Icons.drive_file_move_outlined,
      ActivityCategory.updates => Icons.system_update_alt_outlined,
      ActivityCategory.automation => Icons.auto_awesome_outlined,
    };

    return ListTile(
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onToggleSelected != null)
            Checkbox(
              value: isSelected,
              onChanged: (_) => onToggleSelected?.call(),
            ),
          CircleAvatar(
            backgroundColor: colorScheme.surfaceContainerHighest,
            child: Icon(icon, size: 20),
          ),
        ],
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(
              item.title,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          _StatusChip(status: item.status),
        ],
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${item.subtitle} · $timeLabel',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          if (item.outcomeSummary.isNotEmpty)
            Text(
              item.outcomeSummary,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: item.errorMessage != null
                    ? colorScheme.error
                    : colorScheme.onSurfaceVariant,
              ),
            ),
          if (item.affectedFiles.isNotEmpty)
            Text(
              item.affectedFiles.length == 1
                  ? 'File: ${item.affectedFiles.first}'
                  : 'Files (${item.affectedFiles.length}): ${item.affectedFiles.first}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
      trailing: onUndo != null
          ? TextButton.icon(
              onPressed: isUndoing ? null : onUndo,
              icon: isUndoing
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.undo, size: 18),
              label: const Text('Undo'),
            )
          : null,
    );
  }

  static String _two(int n) => n.toString().padLeft(2, '0');
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});

  final ActionLogStatus status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (label, color) = switch (status) {
      ActionLogStatus.applied => ('Applied', theme.colorScheme.primary),
      ActionLogStatus.undone => ('Undone', theme.colorScheme.outline),
      ActionLogStatus.failed => ('Failed', theme.colorScheme.error),
      ActionLogStatus.pending => ('Pending', theme.colorScheme.secondary),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(color: color),
      ),
    );
  }
}

class _FeedbackBanner extends StatelessWidget {
  const _FeedbackBanner({
    required this.message,
    required this.isError,
    required this.onDismiss,
  });

  final String message;
  final bool isError;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color =
        isError ? theme.colorScheme.error : theme.colorScheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Icon(
            isError ? Icons.error_outline : Icons.check_circle_outline,
            color: color,
            size: 18,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: Text(message)),
          IconButton(
            onPressed: onDismiss,
            icon: const Icon(Icons.close, size: 18),
            tooltip: 'Dismiss',
          ),
        ],
      ),
    );
  }
}

class _AutoCareHistoryCard extends StatelessWidget {
  const _AutoCareHistoryCard({required this.items});

  final List<ActivityItem> items;

  String _formatDate(DateTime utc) {
    final local = utc.toLocal();
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '${local.year}-$month-$day $hour:$minute';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppCard(
      title: 'Auto Care history',
      subtitle: 'Recent background checks and safe maintenance runs.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final item in items)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.xs),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.auto_awesome_outlined,
                    size: 16,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: Text(
                      item.subtitle,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Text(
                    _formatDate(item.createdAt),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
