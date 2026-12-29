import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/auth/admin_session_models.dart';
import 'package:storage_keeper/core/services/notification_service.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';

import '../domain/activity_models.dart';

/// Compact status pill and `Lock now` control for the administrator session.
class AdminSessionStatusStrip extends StatelessWidget {
  /// Creates an [AdminSessionStatusStrip].
  const AdminSessionStatusStrip({
    required this.status,
    required this.onLockNow,
    super.key,
  });

  /// Current administrator session status.
  final AdminSessionStatus status;

  /// Callback invoked when the user clicks `Lock now`.
  final VoidCallback onLockNow;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isUnlocked = status.state == AdminSessionState.active;
    final remaining = status.expiresAt?.difference(DateTime.now().toUtc());

    final icon = isUnlocked ? Icons.lock_open_outlined : Icons.lock_outline;
    final label = switch (status.state) {
      AdminSessionState.active =>
        remaining != null && !remaining.isNegative
            ? 'Admin session active (${remaining.inMinutes.clamp(1, 999)}m left)'
            : 'Admin session active',
      AdminSessionState.unlocking => 'Admin unlocking…',
      AdminSessionState.locked => 'Admin locked',
      AdminSessionState.expired => 'Admin session expired',
      AdminSessionState.revoked => 'Admin session locked',
      AdminSessionState.unavailable => 'Admin unavailable',
    };

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: isUnlocked
            ? colorScheme.primaryContainer.withValues(alpha: 0.65)
            : colorScheme.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
        border: Border.all(
          color: isUnlocked ? colorScheme.primary : colorScheme.outlineVariant,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 16,
            color: isUnlocked
                ? colorScheme.onPrimaryContainer
                : colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: AppSpacing.xs),
          Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: isUnlocked
                  ? colorScheme.onPrimaryContainer
                  : colorScheme.onSurfaceVariant,
              fontWeight: isUnlocked ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
          if (isUnlocked) ...[
            const SizedBox(width: AppSpacing.sm),
            TextButton(
              onPressed: onLockNow,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
              ),
              child: const Text('Lock now'),
            ),
          ],
        ],
      ),
    );
  }
}

/// Consolidated, actionable notifications card inside Activity (`OPS-09`).
class ConsolidatedNotificationsCard extends StatelessWidget {
  /// Creates a [ConsolidatedNotificationsCard].
  const ConsolidatedNotificationsCard({
    required this.notifications,
    required this.onAction,
    required this.onDismiss,
    required this.onClearAll,
    super.key,
  });

  /// Active consolidated notifications.
  final List<ConsolidatedNotification> notifications;

  /// Invoked when the user triggers an actionable notification button.
  final ValueChanged<ConsolidatedNotification> onAction;

  /// Invoked when the user dismisses a single notification.
  final ValueChanged<String> onDismiss;

  /// Invoked when the user clears all notifications.
  final VoidCallback onClearAll;

  @override
  Widget build(BuildContext context) {
    if (notifications.isEmpty) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.notifications_active_outlined,
                size: 18,
                color: colorScheme.primary,
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                'Actionable notifications (${notifications.length})',
                style: theme.textTheme.titleSmall,
              ),
              const Spacer(),
              TextButton(
                onPressed: onClearAll,
                child: const Text('Clear all'),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          for (var i = 0; i < notifications.length; i++) ...[
            if (i > 0) const Divider(height: AppSpacing.md),
            _NotificationRow(
              notification: notifications[i],
              onAction: () => onAction(notifications[i]),
              onDismiss: () => onDismiss(notifications[i].id),
            ),
          ],
        ],
      ),
    );
  }
}

class _NotificationRow extends StatelessWidget {
  const _NotificationRow({
    required this.notification,
    required this.onAction,
    required this.onDismiss,
  });

  final ConsolidatedNotification notification;
  final VoidCallback onAction;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      notification.title,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (notification.occurrenceCount > 1) ...[
                    const SizedBox(width: AppSpacing.xs),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: colorScheme.secondaryContainer,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '×${notification.occurrenceCount}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colorScheme.onSecondaryContainer,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 2),
              Text(
                notification.body,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        OutlinedButton(
          onPressed: onAction,
          child: Text(notification.actionLabel),
        ),
        const SizedBox(width: AppSpacing.xs),
        IconButton(
          onPressed: onDismiss,
          tooltip: 'Dismiss',
          icon: const Icon(Icons.close, size: 16),
        ),
      ],
    );
  }
}

/// Global Operation Centre panel showing active/queued operations across
/// scans, cleanup, organisation, and maintenance, plus recent outcomes
/// (`OPS-01`, `OPS-02`, `OPS-07`).
class LiveOperationsCard extends StatelessWidget {
  /// Creates a [LiveOperationsCard].
  const LiveOperationsCard({
    required this.liveOperations,
    required this.recentOutcomes,
    required this.onPause,
    required this.onResume,
    required this.onCancel,
    super.key,
  });

  /// Active and queued operations.
  final List<ActivityOperationItem> liveOperations;

  /// Recent terminal operation outcomes and errors.
  final List<ActivityOperationItem> recentOutcomes;

  /// Pauses a supported operation.
  final ValueChanged<ActivityOperationItem> onPause;

  /// Resumes a paused operation.
  final ValueChanged<ActivityOperationItem> onResume;

  /// Cancels a supported operation.
  final ValueChanged<ActivityOperationItem> onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (liveOperations.isEmpty && recentOutcomes.isEmpty) {
      return AppCard(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        child: Row(
          children: [
            Icon(
              Icons.tune_outlined,
              size: 18,
              color: colorScheme.primary,
            ),
            const SizedBox(width: AppSpacing.sm),
            Text(
              'Global Operation Centre',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                'All tasks idle — scans, cleanup, organisation, and maintenance appear here.',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.tune_outlined,
                size: 18,
                color: colorScheme.primary,
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                'Global Operation Centre',
                style: theme.textTheme.titleSmall,
              ),
              const Spacer(),
              Text(
                liveOperations.isEmpty
                    ? 'All tasks idle'
                    : '${liveOperations.length} active or queued',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          if (liveOperations.isEmpty && recentOutcomes.isEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Scans, cleanup, organisation, and maintenance progress, queues, errors, and outcomes appear here.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          for (final op in liveOperations) ...[
            const SizedBox(height: AppSpacing.md),
            _LiveOperationTile(
              operation: op,
              onPause: () => onPause(op),
              onResume: () => onResume(op),
              onCancel: () => onCancel(op),
            ),
          ],
          if (recentOutcomes.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            DisclosureSection(
              title: 'Recent operation outcomes (${recentOutcomes.length})',
              initiallyExpanded: liveOperations.isEmpty,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final outcome in recentOutcomes) ...[
                    _OutcomeRow(operation: outcome),
                    const SizedBox(height: AppSpacing.xs),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _LiveOperationTile extends StatelessWidget {
  const _LiveOperationTile({
    required this.operation,
    required this.onPause,
    required this.onResume,
    required this.onCancel,
  });

  final ActivityOperationItem operation;
  final VoidCallback onPause;
  final VoidCallback onResume;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isPaused = operation.state == ActivityOperationState.paused;
    final isQueued = operation.state == ActivityOperationState.queued;
    final isCancelling = operation.state == ActivityOperationState.cancelling;

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _Badge(
                label: operation.category.label,
                background: colorScheme.secondaryContainer,
                foreground: colorScheme.onSecondaryContainer,
              ),
              const SizedBox(width: AppSpacing.xs),
              _Badge(
                label: operation.state.label,
                background: isQueued
                    ? colorScheme.tertiaryContainer
                    : isPaused
                        ? colorScheme.surfaceContainerHighest
                        : colorScheme.primaryContainer,
                foreground: isQueued
                    ? colorScheme.onTertiaryContainer
                    : isPaused
                        ? colorScheme.onSurfaceVariant
                        : colorScheme.onPrimaryContainer,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  operation.title,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (operation.supportsPause && !isQueued && !isCancelling)
                TextButton.icon(
                  onPressed: isPaused ? onResume : onPause,
                  icon: Icon(
                    isPaused ? Icons.play_arrow : Icons.pause,
                    size: 16,
                  ),
                  label: Text(isPaused ? 'Resume' : 'Pause'),
                ),
              if (operation.supportsCancel && !isCancelling)
                TextButton.icon(
                  onPressed: onCancel,
                  icon: const Icon(Icons.close, size: 16),
                  label: const Text('Cancel'),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            operation.subtitle,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: isQueued || isPaused ? operation.progress : operation.progress,
              minHeight: 5,
            ),
          ),
          if (operation.affectedPaths.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              operation.affectedPaths.length == 1
                  ? 'Affected: ${operation.affectedPaths.first}'
                  : 'Affected: ${operation.affectedPaths.length} path(s) — ${operation.affectedPaths.first}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          if (operation.errorMessage != null) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              operation.errorMessage!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.error,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _OutcomeRow extends StatelessWidget {
  const _OutcomeRow({required this.operation});

  final ActivityOperationItem operation;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isError = operation.state == ActivityOperationState.failed;
    final isCancelled = operation.state == ActivityOperationState.cancelled;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          isError
              ? Icons.error_outline
              : isCancelled
                  ? Icons.cancel_outlined
                  : Icons.check_circle_outline,
          size: 16,
          color: isError
              ? colorScheme.error
              : isCancelled
                  ? colorScheme.onSurfaceVariant
                  : colorScheme.primary,
        ),
        const SizedBox(width: AppSpacing.xs),
        Expanded(
          child: Text(
            '${operation.category.label} · ${operation.title}: '
            '${operation.outcomeSummary ?? operation.subtitle}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: isError ? colorScheme.error : colorScheme.onSurface,
            ),
          ),
        ),
      ],
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({
    required this.label,
    required this.background,
    required this.foreground,
  });

  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: foreground,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
