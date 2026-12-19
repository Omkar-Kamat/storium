import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';

/// Placeholder Updates screen for system and application update management.
class UpdatesPage extends StatelessWidget {
  /// Creates the [UpdatesPage].
  const UpdatesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Updates',
            style: theme.textTheme.headlineMedium,
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Inspect and apply Ubuntu system, Flatpak, and Snap updates cleanly.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: AppSpacing.lg),
          const AppCard(
            child: EmptyState(
              icon: Icons.system_update_alt_outlined,
              title: 'Update checks not configured yet',
              description:
                  'Available system and application updates will be summarized here.',
              actionLabel: 'Check Updates Coming Soon',
            ),
          ),
        ],
      ),
    );
  }
}
