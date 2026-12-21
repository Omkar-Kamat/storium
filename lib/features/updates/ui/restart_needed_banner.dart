import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';

/// Banner notifying the user that a system restart is required, with a
/// 'Restart Later' choice and an explicit-confirmation 'Restart Now' action.
class RestartNeededBanner extends StatelessWidget {
  /// Creates a [RestartNeededBanner].
  const RestartNeededBanner({
    required this.onRestartLater,
    required this.onRestartNow,
    super.key,
  });

  /// Called when the user chooses to defer the restart for now.
  final VoidCallback onRestartLater;

  /// Called after the user confirms they want to restart the computer now.
  final VoidCallback onRestartNow;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return AppCard(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.md,
      ),
      child: Row(
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
            ),
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.sm),
              child: Icon(
                Icons.restart_alt_rounded,
                color: colorScheme.onErrorContainer,
                size: 22,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Restart needed to finish updates',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: colorScheme.error,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Some system or kernel updates require a restart to take effect.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          OutlinedButton(
            onPressed: onRestartLater,
            child: const Text('Restart Later'),
          ),
          const SizedBox(width: AppSpacing.sm),
          FilledButton.icon(
            onPressed: () => _confirmRestart(context),
            icon: const Icon(Icons.power_settings_new, size: 18),
            label: const Text('Restart Now'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmRestart(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Restart computer now?'),
        content: const Text(
          'Make sure you have saved any open work before restarting.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Restart Later'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Restart Now'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      onRestartNow();
    }
  }
}
