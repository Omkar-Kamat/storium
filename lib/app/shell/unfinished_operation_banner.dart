import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/services/operation_recovery_models.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';

/// Calm startup banner surfacing any unfinished scan, batch move, or review
/// session detected on launch, with **Resume** and **Roll back** / **Discard**
/// actions.
class UnfinishedOperationBanner extends StatelessWidget {
  /// Creates an [UnfinishedOperationBanner].
  const UnfinishedOperationBanner({
    required this.operations,
    required this.onResume,
    required this.onRollback,
    required this.onDiscard,
    required this.onDismiss,
    this.isBusy = false,
    this.statusMessage,
    super.key,
  });

  /// Unfinished operations detected at startup.
  final List<UnfinishedOperationSummary> operations;

  /// Called when the user chooses to resume [operation].
  final Future<void> Function(UnfinishedOperationSummary operation) onResume;

  /// Called when the user chooses to roll back [operation] via `action_log`.
  final Future<void> Function(UnfinishedOperationSummary operation) onRollback;

  /// Called when the user chooses to discard [operation] without reverting.
  final Future<void> Function(UnfinishedOperationSummary operation) onDiscard;

  /// Called when the user dismisses the banner for now.
  final VoidCallback onDismiss;

  /// Whether a resume or rollback operation is currently running.
  final bool isBusy;

  /// Optional status/result message from the latest recovery action.
  final String? statusMessage;

  @override
  Widget build(BuildContext context) {
    if (operations.isEmpty && statusMessage == null) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer.withValues(alpha: 0.45),
        border: Border(
          bottom: BorderSide(color: colorScheme.outlineVariant),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (statusMessage != null)
            Row(
              children: [
                Icon(
                  Icons.check_circle_outline_rounded,
                  size: 18,
                  color: colorScheme.primary,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    statusMessage!,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Dismiss',
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: onDismiss,
                ),
              ],
            ),
          for (var i = 0; i < operations.length; i++) ...[
            if (i > 0 || statusMessage != null)
              const SizedBox(height: AppSpacing.sm),
            _OperationRow(
              summary: operations[i],
              isBusy: isBusy,
              onResume: () => onResume(operations[i]),
              onRollback: () => onRollback(operations[i]),
              onDiscard: () => onDiscard(operations[i]),
              onDismiss: i == 0 && statusMessage == null ? onDismiss : null,
            ),
          ],
        ],
      ),
    );
  }
}

class _OperationRow extends StatelessWidget {
  const _OperationRow({
    required this.summary,
    required this.isBusy,
    required this.onResume,
    required this.onRollback,
    required this.onDiscard,
    this.onDismiss,
  });

  final UnfinishedOperationSummary summary;
  final bool isBusy;
  final VoidCallback onResume;
  final VoidCallback onRollback;
  final VoidCallback onDiscard;
  final VoidCallback? onDismiss;

  IconData _iconForKind(LongOperationKind kind) {
    return switch (kind) {
      LongOperationKind.storageScan => Icons.radar_rounded,
      LongOperationKind.batchMove => Icons.drive_file_move_rounded,
      LongOperationKind.batchRecovery => Icons.delete_sweep_rounded,
      LongOperationKind.batchRestore => Icons.restore_from_trash_rounded,
      LongOperationKind.reviewSession => Icons.swipe_rounded,
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Row(
      children: [
        Icon(
          _iconForKind(summary.kind),
          size: 20,
          color: colorScheme.primary,
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                summary.title,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                summary.description,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        if (summary.canResume) ...[
          FilledButton(
            onPressed: isBusy ? null : onResume,
            child: const Text('Resume'),
          ),
          const SizedBox(width: AppSpacing.xs),
        ],
        if (summary.canRollBack) ...[
          OutlinedButton(
            onPressed: isBusy ? null : onRollback,
            child: const Text('Roll back'),
          ),
        ] else ...[
          TextButton(
            onPressed: isBusy ? null : onDiscard,
            child: const Text('Discard'),
          ),
        ],
        if (onDismiss != null) ...[
          const SizedBox(width: AppSpacing.xs),
          IconButton(
            tooltip: 'Decide later',
            icon: const Icon(Icons.close_rounded, size: 18),
            onPressed: isBusy ? null : onDismiss,
          ),
        ],
      ],
    );
  }
}
