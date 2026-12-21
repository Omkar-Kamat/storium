import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';
import 'package:storage_keeper/features/updates/domain/update_models.dart';

/// Card offering cleanup of old package versions, leftovers, and the
/// administrator-only system items deferred from Prompt 14.
class PostUpdateCleanupCard extends StatelessWidget {
  /// Creates a [PostUpdateCleanupCard].
  const PostUpdateCleanupCard({
    required this.options,
    required this.selectedIds,
    required this.isScanning,
    required this.isRunning,
    required this.onToggleOption,
    required this.onRunCleanup,
    required this.onDismiss,
    super.key,
  });

  /// Discovered cleanup options.
  final List<PostUpdateCleanupOption> options;

  /// Currently selected option IDs.
  final Set<String> selectedIds;

  /// Whether options are still being scanned.
  final bool isScanning;

  /// Whether cleanup commands are currently running.
  final bool isRunning;

  /// Toggles an option by its [PostUpdateCleanupOption.id].
  final ValueChanged<String> onToggleOption;

  /// Runs the selected cleanup options after user confirmation.
  final VoidCallback onRunCleanup;

  /// Dismisses this cleanup panel.
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final selectedCount =
        options.where((o) => selectedIds.contains(o.id)).length;

    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.cleaning_services_outlined,
                color: colorScheme.primary,
                size: 20,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Post-Update & System Cleanup (Admin)',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      'Clean up old package versions, cached downloads, and administrator-only leftovers using the standard Ubuntu authentication prompt.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Close cleanup panel',
                onPressed: isRunning ? null : onDismiss,
                icon: const Icon(Icons.close, size: 18),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          if (isScanning)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: AppSpacing.md),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (options.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Text(
                'No old package versions or system leftovers were found.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else ...[
            ...options.map((option) {
              final checked = selectedIds.contains(option.id);
              final sizeText = option.estimatedBytes > 0
                  ? ByteFormatter.format(option.estimatedBytes)
                  : (option.itemCount > 0
                      ? '${option.itemCount} item(s)'
                      : null);
              return CheckboxListTile(
                value: checked,
                enabled: !isRunning,
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                onChanged: (_) => onToggleOption(option.id),
                title: Row(
                  children: [
                    Expanded(
                      child: Text(
                        option.title,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    if (option.fromPrompt14) ...[
                      const SizedBox(width: AppSpacing.xs),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.xs + 2,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: colorScheme.secondaryContainer,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          'System Cleanup',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colorScheme.onSecondaryContainer,
                          ),
                        ),
                      ),
                    ],
                    if (sizeText != null) ...[
                      const SizedBox(width: AppSpacing.sm),
                      Text(
                        sizeText,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
                subtitle: Text(
                  option.description,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              );
            }),
            const SizedBox(height: AppSpacing.sm),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: isRunning ? null : onDismiss,
                  child: const Text('Skip'),
                ),
                const SizedBox(width: AppSpacing.sm),
                FilledButton.icon(
                  onPressed: isRunning || selectedCount == 0
                      ? null
                      : () => _confirmAndRun(context, selectedCount),
                  icon: const Icon(Icons.admin_panel_settings_outlined, size: 18),
                  label: Text('Clean Selected ($selectedCount)'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _confirmAndRun(BuildContext context, int count) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Run system cleanup?'),
        content: Text(
          'This will clean $count selected system item(s). '
          'Ubuntu will ask for your administrator password when required.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      onRunCleanup();
    }
  }
}
