import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/widgets.dart';
import '../domain/auto_care_models.dart';
import 'auto_care_controller.dart';

/// Reusable card displaying the optional Auto Care master toggle and the five
/// plain switches with one-line descriptions (no schedule builder).
class AutoCareCard extends StatelessWidget {
  /// Creates an [AutoCareCard].
  const AutoCareCard({
    required this.controller,
    this.showRunButton = true,
    super.key,
  });

  /// Controller backing Auto Care state.
  final AutoCareController controller;

  /// Whether to show a manual `Run now` button in the card header.
  final bool showRunButton;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final config = controller.config;

    return AppCard(
      title: 'Auto Care (Optional)',
      subtitle:
          'Runs light work when idle, avoids heavy work on battery, and sends '
          'one combined notification only when something needs attention.',
      trailing: showRunButton
          ? FilledButton.tonalIcon(
              onPressed: (!config.isEnabled || controller.isRunning)
                  ? null
                  : controller.runNow,
              icon: controller.isRunning
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.play_arrow_outlined, size: 18),
              label: Text(controller.isRunning ? 'Running…' : 'Run now'),
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Enable Auto Care'),
            subtitle: const Text(
              'Optional background care with sensible defaults and no schedule setup.',
            ),
            value: config.isEnabled,
            onChanged: (value) => controller.setMasterEnabled(enabled: value),
          ),
          const Divider(height: AppSpacing.md),
          for (final kind in AutoCareSwitchKind.values)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(kind.title),
              subtitle: Text(kind.description),
              value: config.isSwitchEnabled(kind),
              onChanged: config.isEnabled
                  ? (value) =>
                      controller.setSwitchEnabled(kind, enabled: value)
                  : null,
            ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Icon(
                Icons.shield_outlined,
                size: 16,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  'Personal files and source code are never removed automatically.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
