import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/widgets.dart';
import '../domain/auto_care_models.dart';
import 'auto_care_controller.dart';

/// Reusable card displaying the optional Auto Care master toggle, the five
/// plain switches, temporary pause controls, progressive-disclosure preferences
/// (battery, idle, maintenance window), and queued personal-file approvals.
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
    final prefs = config.preferences;

    return AppCard(
      title: 'Auto Care (Optional)',
      subtitle:
          'Runs light work when idle, avoids heavy work on battery or high load, '
          'and sends one combined notification only when something needs attention.',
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
          if (config.isEnabled) ...[
            const SizedBox(height: AppSpacing.xs),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (config.isPaused)
                  FilledButton.tonalIcon(
                    onPressed: controller.resume,
                    icon: const Icon(Icons.play_circle_outline, size: 18),
                    label: const Text('Resume Auto Care'),
                  )
                else ...[
                  OutlinedButton.icon(
                    onPressed: () =>
                        controller.pauseFor(const Duration(hours: 2)),
                    icon: const Icon(Icons.pause_circle_outline, size: 18),
                    label: const Text('Pause 2h'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () =>
                        controller.pauseFor(const Duration(hours: 24)),
                    icon: const Icon(Icons.bedtime_outlined, size: 18),
                    label: const Text('Pause 24h'),
                  ),
                ],
              ],
            ),
          ],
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
          if (config.pendingApprovals.isNotEmpty) ...[
            const Divider(height: AppSpacing.md),
            Text(
              'Personal-file suggestions waiting for your approval (${config.pendingApprovals.length})',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: AppSpacing.xs),
            for (final approval in config.pendingApprovals.take(5))
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(approval.sourcePath.split('/').last),
                subtitle: Text(
                  '${approval.reason} → ${approval.suggestedDestination}',
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton(
                      onPressed: () =>
                          controller.approvePendingChange(approval.id),
                      child: const Text('Approve'),
                    ),
                    TextButton(
                      onPressed: () =>
                          controller.dismissPendingChange(approval.id),
                      child: const Text('Dismiss'),
                    ),
                  ],
                ),
              ),
          ],
          const Divider(height: AppSpacing.md),
          DisclosureSection(
            title: 'Preferences & Maintenance Window',
            subtitle: prefs.maintenanceWindowEnabled
                ? 'Window ${prefs.maintenanceWindowStartHour.toString().padLeft(2, '0')}:00–${prefs.maintenanceWindowEndHour.toString().padLeft(2, '0')}:00'
                : 'Conservative defaults',
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('Wait until computer is idle'),
                  subtitle: const Text(
                    'Defers background runs while you are actively working.',
                  ),
                  value: prefs.requireIdle,
                  onChanged: (value) => controller.updatePreferences(
                    prefs.copyWith(requireIdle: value),
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('Allow heavy tasks on battery'),
                  subtitle: const Text(
                    'Off by default to protect laptop battery life.',
                  ),
                  value: prefs.allowOnBattery,
                  onChanged: (value) => controller.updatePreferences(
                    prefs.copyWith(allowOnBattery: value),
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('Use a quiet maintenance window'),
                  subtitle: const Text(
                    'Only run automatic background care during chosen hours.',
                  ),
                  value: prefs.maintenanceWindowEnabled,
                  onChanged: (value) => controller.updatePreferences(
                    prefs.copyWith(maintenanceWindowEnabled: value),
                  ),
                ),
                if (prefs.maintenanceWindowEnabled)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.xs),
                    child: Wrap(
                      spacing: AppSpacing.md,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        DropdownButton<int>(
                          value: prefs.maintenanceWindowStartHour.clamp(0, 23),
                          onChanged: (value) {
                            if (value != null) {
                              controller.updatePreferences(
                                prefs.copyWith(
                                  maintenanceWindowStartHour: value,
                                ),
                              );
                            }
                          },
                          items: List<DropdownMenuItem<int>>.generate(
                            24,
                            (h) => DropdownMenuItem<int>(
                              value: h,
                              child: Text(
                                'From ${h.toString().padLeft(2, '0')}:00',
                              ),
                            ),
                          ),
                        ),
                        DropdownButton<int>(
                          value: prefs.maintenanceWindowEndHour.clamp(0, 23),
                          onChanged: (value) {
                            if (value != null) {
                              controller.updatePreferences(
                                prefs.copyWith(
                                  maintenanceWindowEndHour: value,
                                ),
                              );
                            }
                          },
                          items: List<DropdownMenuItem<int>>.generate(
                            24,
                            (h) => DropdownMenuItem<int>(
                              value: h,
                              child: Text(
                                'To ${h.toString().padLeft(2, '0')}:00',
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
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
