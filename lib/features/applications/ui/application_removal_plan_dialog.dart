import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/features/applications/domain/application_models.dart';
import 'package:storage_keeper/features/applications/ui/applications_controller.dart';

/// Confirmation dialog showing prerequisite checks, affected dependencies,
/// consequences, and honest rollback limits before removing applications
/// (`APP-04`, `APP-05`, `APP-07`, `APP-08`).
class ApplicationRemovalPlanDialog extends StatelessWidget {
  /// Creates an [ApplicationRemovalPlanDialog].
  const ApplicationRemovalPlanDialog({
    required this.plan,
    super.key,
  });

  /// Prepared removal plan to review.
  final PreparedRemovalPlan plan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final prereq = plan.prerequisites;

    return AlertDialog(
      title: Text(
        plan.apps.length == 1
            ? 'Review removal: ${plan.apps.first.name}'
            : 'Review removal plan (${plan.apps.length} applications)',
      ),
      content: SizedBox(
        width: 580,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _PrerequisitesCard(prerequisites: prereq),
              const SizedBox(height: AppSpacing.md),
              if (plan.requiresAdmin) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.admin_panel_settings_outlined,
                        size: 18,
                        color: colorScheme.primary,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          'Privileged removals in this plan are grouped into one administrator session.',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
              ],
              for (final preview in plan.previews) ...[
                _PreviewCard(preview: preview),
                const SizedBox(height: AppSpacing.sm),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed:
              plan.isBlocked ? null : () => Navigator.of(context).pop(true),
          icon: Icon(
            plan.requiresAdmin
                ? Icons.verified_user_outlined
                : Icons.delete_outline,
          ),
          label: Text(
            plan.requiresAdmin
                ? 'Authenticate & remove'
                : 'Approve & remove',
          ),
        ),
      ],
    );
  }
}

class _PrerequisitesCard extends StatelessWidget {
  const _PrerequisitesCard({required this.prerequisites});

  final MaintenancePrerequisiteStatus prerequisites;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final hasBlocker = !prerequisites.canProceed;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: hasBlocker
            ? colorScheme.errorContainer.withValues(alpha: 0.35)
            : colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: hasBlocker
              ? colorScheme.error.withValues(alpha: 0.5)
              : colorScheme.outlineVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                hasBlocker ? Icons.block_outlined : Icons.fact_check_outlined,
                size: 18,
                color: hasBlocker ? colorScheme.error : colorScheme.primary,
              ),
              const SizedBox(width: AppSpacing.xs),
              Text(
                'Prerequisite checks',
                style: theme.textTheme.titleSmall,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Free space on /: ${prerequisites.freeRootBytes != null ? ByteFormatter.format(prerequisites.freeRootBytes!) : 'Unknown'} · '
            'Package locks: ${prerequisites.isPackageSystemLocked ? 'Locked' : 'Clear'}',
            style: theme.textTheme.bodySmall,
          ),
          for (final blocker in prerequisites.blockingReasons) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Blocked: $blocker',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.error,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          for (final warning in prerequisites.warnings) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Note: $warning',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PreviewCard extends StatelessWidget {
  const _PreviewCard({required this.preview});

  final ApplicationRemovalPreview preview;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final app = preview.app;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${app.name} (${app.version})',
                  style: theme.textTheme.titleSmall,
                ),
              ),
              Text(
                app.sourceDetail,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colorScheme.primary,
                ),
              ),
            ],
          ),
          if (preview.estimatedFreedBytes != null) ...[
            const SizedBox(height: 2),
            Text(
              app.source == AppPackageSource.appimage
                  ? 'Size moved to Recovery: ${ByteFormatter.format(preview.estimatedFreedBytes!)}'
                  : 'Estimated space freed: ${ByteFormatter.format(preview.estimatedFreedBytes!)}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          if (preview.affectedPackages.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Affected packages (${preview.affectedPackages.length}): '
              '${preview.affectedPackages.take(8).join(', ')}'
              '${preview.affectedPackages.length > 8 ? '…' : ''}',
              style: theme.textTheme.bodySmall,
            ),
          ],
          for (final consequence in preview.consequences) ...[
            const SizedBox(height: 2),
            Text('• $consequence', style: theme.textTheme.bodySmall),
          ],
          const SizedBox(height: AppSpacing.xs),
          Text(
            preview.rollbackNotice,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
              fontStyle: FontStyle.italic,
            ),
          ),
          if (preview.isBlocked && preview.blockReason != null) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Blocked: ${preview.blockReason}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.error,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
