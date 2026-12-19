import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';

/// Placeholder Automation screen for scheduled maintenance rules.
class AutomationPage extends StatelessWidget {
  /// Creates the [AutomationPage].
  const AutomationPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Automation',
            style: theme.textTheme.headlineMedium,
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Configure safe, scheduled background scans and cache-cleanup rules.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: AppSpacing.lg),
          const AppCard(
            child: EmptyState(
              icon: Icons.auto_awesome_outlined,
              title: 'No automation rules active',
              description:
                  'Personal files are never removed automatically. Rules will only stage safe items for review.',
              actionLabel: 'Create Rule Coming Soon',
            ),
          ),
        ],
      ),
    );
  }
}
