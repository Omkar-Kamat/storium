import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../domain/file_inbox_models.dart';
import 'inbox_swipe_review_controller.dart';

/// Final affected-file summary dialog shown before committing staged review
/// decisions (`REV-09`).
class ReviewCommitSummaryDialog extends StatelessWidget {
  /// Creates a [ReviewCommitSummaryDialog].
  const ReviewCommitSummaryDialog({
    required this.controller,
    super.key,
  });

  /// Controller holding all staged decisions and unstage actions.
  final InboxSwipeReviewController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 620),
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final summary = controller.buildCommitSummary();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.lg,
                    AppSpacing.md,
                    AppSpacing.sm,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.fact_check_outlined,
                        color: colorScheme.primary,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Review changes before commit',
                              style: theme.textTheme.titleLarge,
                            ),
                            Text(
                              '${summary.totalAffectedCount} affected '
                              '${summary.totalAffectedCount == 1 ? 'file' : 'files'}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(context).pop(false),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: !summary.hasChanges
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(AppSpacing.xl),
                            child: Text(
                              'No staged changes remain to commit.',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        )
                      : ListView(
                          padding: const EdgeInsets.all(AppSpacing.md),
                          children: [
                            if (summary.removals.isNotEmpty) ...[
                              _SectionHeader(
                                icon: Icons.restore_from_trash_outlined,
                                color: colorScheme.error,
                                title:
                                    'Move to Recovery (${summary.removals.length} · ${ByteFormatter.format(summary.totalRemovalBytes)})',
                              ),
                              const SizedBox(height: AppSpacing.xs),
                              for (final item in summary.removals)
                                _AffectedFileRow(
                                  item: item,
                                  subtitle: item.path,
                                  badge: 'Recovery',
                                  badgeColor: colorScheme.error,
                                  onUnstage: () =>
                                      controller.unstageItem(item.path),
                                ),
                              const SizedBox(height: AppSpacing.md),
                            ],
                            if (summary.filings.isNotEmpty) ...[
                              _SectionHeader(
                                icon: Icons.drive_file_move_outlined,
                                color: colorScheme.primary,
                                title:
                                    'File to folders (${summary.filings.length} · ${ByteFormatter.format(summary.totalFilingBytes)})',
                              ),
                              const SizedBox(height: AppSpacing.xs),
                              for (final decision in summary.filings)
                                _AffectedFileRow(
                                  item: decision.item,
                                  subtitle:
                                      '${decision.item.path} → ${decision.target.path}',
                                  badge: decision.target.label,
                                  badgeColor: colorScheme.primary,
                                  onUnstage: () => controller.unstageItem(
                                    decision.item.path,
                                  ),
                                ),
                              const SizedBox(height: AppSpacing.md),
                            ],
                            if (summary.keeps.isNotEmpty) ...[
                              _SectionHeader(
                                icon: Icons.check_circle_outline_rounded,
                                color: colorScheme.tertiary,
                                title:
                                    'Keep in place (${summary.keeps.length})',
                              ),
                              const SizedBox(height: AppSpacing.xs),
                              for (final item in summary.keeps)
                                _AffectedFileRow(
                                  item: item,
                                  subtitle: item.path,
                                  badge: 'Keep',
                                  badgeColor: colorScheme.tertiary,
                                  onUnstage: () =>
                                      controller.unstageItem(item.path),
                                ),
                            ],
                          ],
                        ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Files moved to Recovery can be restored anytime from Activity → Recovery. Nothing is permanently deleted.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton(
                            onPressed: () => Navigator.of(context).pop(false),
                            child: const Text('Keep reviewing'),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          FilledButton.icon(
                            onPressed: !summary.hasChanges || controller.isBusy
                                ? null
                                : () => Navigator.of(context).pop(true),
                            icon: const Icon(Icons.check_rounded, size: 18),
                            label: Text(
                              'Commit ${summary.totalAffectedCount} '
                              '${summary.totalAffectedCount == 1 ? 'change' : 'changes'}',
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.icon,
    required this.color,
    required this.title,
  });

  final IconData icon;
  final Color color;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: AppSpacing.xs),
        Text(
          title,
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      ],
    );
  }
}

class _AffectedFileRow extends StatelessWidget {
  const _AffectedFileRow({
    required this.item,
    required this.subtitle,
    required this.badge,
    required this.badgeColor,
    required this.onUnstage,
  });

  final FileInboxItem item;
  final String subtitle;
  final String badge;
  final Color badgeColor;
  final VoidCallback onUnstage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.xs),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  '$subtitle · ${ByteFormatter.format(item.sizeBytes)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: badgeColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              badge,
              style: theme.textTheme.labelSmall?.copyWith(
                color: badgeColor,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Put back in queue',
            onPressed: onUnstage,
            icon: const Icon(Icons.undo_rounded, size: 16),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}
