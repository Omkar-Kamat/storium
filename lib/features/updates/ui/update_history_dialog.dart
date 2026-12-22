import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';

/// Dialog displaying persisted update installation and admin cleanup history.
class UpdateHistoryDialog extends StatelessWidget {
  /// Creates an [UpdateHistoryDialog].
  const UpdateHistoryDialog({
    required this.entries,
    this.title = 'Update & Cleanup History',
    super.key,
  });

  /// History entries ordered newest-first.
  final List<UpdateHistoryEntry> entries;

  /// Dialog title.
  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 620,
        height: 440,
        child: entries.isEmpty
            ? Center(
                child: Text(
                  'No updates or system cleanups have been run yet.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            : ListView.separated(
                itemCount: entries.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final entry = entries[index];
                  final (label, tint, bg) = switch (entry.outcome) {
                    UpdateHistoryOutcome.success => (
                        'Success',
                        colorScheme.onPrimaryContainer,
                        colorScheme.primaryContainer,
                      ),
                    UpdateHistoryOutcome.partial => (
                        'Partial',
                        colorScheme.onTertiaryContainer,
                        colorScheme.tertiaryContainer,
                      ),
                    UpdateHistoryOutcome.cancelled => (
                        'Cancelled',
                        colorScheme.onSurfaceVariant,
                        colorScheme.surfaceContainerHighest,
                      ),
                    UpdateHistoryOutcome.failed => (
                        'Failed',
                        colorScheme.onErrorContainer,
                        colorScheme.errorContainer,
                      ),
                  };

                  return ExpansionTile(
                    tilePadding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.xs,
                      vertical: AppSpacing.xs,
                    ),
                    leading: Icon(
                      entry.kind == UpdateHistoryKind.install
                          ? Icons.system_update_alt_outlined
                          : Icons.cleaning_services_outlined,
                      size: 20,
                    ),
                    title: Row(
                      children: [
                        Expanded(
                          child: Text(
                            entry.summary,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: bg,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            label,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: tint,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    subtitle: Text(
                      _formatDate(entry.timestamp),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.md,
                          0,
                          AppSpacing.md,
                          AppSpacing.md,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (entry.packageNames.isNotEmpty)
                              Text(
                                'Items: ${entry.packageNames.join(', ')}',
                                style: theme.textTheme.bodySmall,
                              ),
                            if (entry.failureMessage != null &&
                                entry.failureMessage!.isNotEmpty) ...[
                              const SizedBox(height: AppSpacing.xs),
                              Text(
                                entry.failureMessage!,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.error,
                                ),
                              ),
                            ],
                            if (entry.logExcerpt.isNotEmpty) ...[
                              const SizedBox(height: AppSpacing.xs),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(AppSpacing.sm),
                                decoration: BoxDecoration(
                                  color: colorScheme.surfaceContainerLowest,
                                  borderRadius: BorderRadius.circular(
                                    AppSpacing.controlRadius,
                                  ),
                                ),
                                child: SelectableText(
                                  entry.logExcerpt.join('\n'),
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    fontFamily: 'monospace',
                                    fontSize: 11,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }

  static String _formatDate(DateTime utc) {
    final local = utc.toLocal();
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '${local.year}-$month-$day $hour:$minute';
  }
}
