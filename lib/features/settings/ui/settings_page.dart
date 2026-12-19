import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';

/// Placeholder Settings screen for preferences, staging location, and safety defaults.
class SettingsPage extends StatelessWidget {
  /// Creates the [SettingsPage].
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Settings',
            style: theme.textTheme.headlineMedium,
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Appearance, staging retention, and local-only privacy preferences.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: AppSpacing.lg),
          const AppCard(
            title: 'Appearance',
            subtitle: 'Theme automatically follows your system light or dark preference.',
            child: EmptyState(
              icon: Icons.settings_outlined,
              title: 'Preferences coming soon',
              description:
                  'Staging folder retention, scan exclusions, and keyboard shortcuts will live here.',
            ),
          ),
        ],
      ),
    );
  }
}
