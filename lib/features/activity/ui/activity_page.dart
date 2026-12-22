import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/database/models/action_log_entry.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';

import '../domain/activity_models.dart';
import 'activity_controller.dart';
import 'developer_weekly_report_card.dart';
import 'weekly_report_card.dart';

/// Activity screen showing everything the app has done, filterable by date and
/// type, with Undo wherever possible and a 7-day Weekly Report Card.
class ActivityPage extends StatefulWidget {
  /// Creates an [ActivityPage].
  const ActivityPage({
    this.controller,
    super.key,
  });

  /// Controller backing the Activity screen.
  final ActivityController? controller;

  @override
  State<ActivityPage> createState() => _ActivityPageState();
}

class _ActivityPageState extends State<ActivityPage> {
  @override
  void initState() {
    super.initState();
    widget.controller?.initialize();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    if (controller == null) {
      return const Padding(
        padding: EdgeInsets.all(AppSpacing.xl),
        child: EmptyState(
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
        final report = controller.weeklyReport;

        return Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Activity', style: theme.textTheme.headlineMedium),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          'Everything Storage Keeper has done, with Undo wherever possible.',
                          style: theme.textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: controller.isLoading ? null : controller.refresh,
                    icon: const Icon(Icons.refresh, size: 18),
                    label: const Text('Refresh'),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.lg),
              if (report != null) ...[
                WeeklyReportCard(report: report),
                const SizedBox(height: AppSpacing.md),
                DeveloperWeeklyReportCard(report: report.developerReport),
                const SizedBox(height: AppSpacing.lg),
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
                typeFilter: controller.typeFilter,
                dateFilter: controller.dateFilter,
                onTypeChanged: controller.setTypeFilter,
                onDateChanged: controller.setDateFilter,
              ),
              const SizedBox(height: AppSpacing.md),
              Expanded(
                child: _buildList(context, controller),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildList(BuildContext context, ActivityController controller) {
    if (controller.isLoading && !controller.hasLoaded) {
      return const Center(child: CircularProgressIndicator());
    }

    if (controller.items.isEmpty) {
      return const EmptyState(
        icon: Icons.history_toggle_off,
        title: 'No matching activity',
        description:
            'Actions from cleanup, sorting, updates, and automation will appear here.',
      );
    }

    return Card(
      margin: EdgeInsets.zero,
      child: ListView.separated(
        itemCount: controller.items.length,
        separatorBuilder: (_, _) => const Divider(height: 1),
        itemBuilder: (context, index) {
          final item = controller.items[index];
          return _ActivityRow(
            item: item,
            isUndoing: controller.undoingId == item.id,
            onUndo: item.canUndo ? () => controller.undo(item) : null,
          );
        },
      ),
    );
  }
}

class _FilterBar extends StatelessWidget {
  const _FilterBar({
    required this.typeFilter,
    required this.dateFilter,
    required this.onTypeChanged,
    required this.onDateChanged,
  });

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
    required this.isUndoing,
    required this.onUndo,
  });

  final ActivityItem item;
  final bool isUndoing;
  final VoidCallback? onUndo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
      leading: CircleAvatar(
        backgroundColor: theme.colorScheme.surfaceContainerHighest,
        child: Icon(icon, size: 20),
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
      subtitle: Text(
        '${item.subtitle} · $timeLabel',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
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
