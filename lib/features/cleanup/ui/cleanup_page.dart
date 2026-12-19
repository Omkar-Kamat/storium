import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';

/// Placeholder Cleanup screen for safe, recoverable storage cleaning.
class CleanupPage extends StatelessWidget {
  /// Creates the [CleanupPage].
  const CleanupPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Cleanup',
            style: theme.textTheme.headlineMedium,
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Review caches, build artifacts, and duplicates with recoverable staging.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: AppSpacing.lg),
          const AppCard(
            child: EmptyState(
              icon: Icons.cleaning_services_outlined,
              title: 'Ready to scan for reclaimable space',
              description:
                  'Nothing is ever deleted permanently without a recoverable copy and explicit confirmation.',
              actionLabel: 'Scan Coming Soon',
            ),
          ),
        ],
      ),
    );
  }
}
