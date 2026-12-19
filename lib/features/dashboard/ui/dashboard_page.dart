import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';

/// Placeholder Dashboard screen showcasing storage overview and key metrics.
class DashboardPage extends StatelessWidget {
  /// Creates the [DashboardPage].
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Dashboard',
                      style: theme.textTheme.headlineMedium,
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      'Local-only overview of disk health, pending cleanup, and recent activity.',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              PrimaryButton(
                label: 'Quick Scan',
                icon: Icons.radar_outlined,
                onPressed: () {},
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          const Row(
            children: [
              Expanded(
                child: StatTile(
                  label: 'Reclaimable Space',
                  value: '0.0 GB',
                  subtitle: 'No scan run yet',
                  icon: Icons.cleaning_services_outlined,
                ),
              ),
              SizedBox(width: AppSpacing.md),
              Expanded(
                child: StatTile(
                  label: 'Media to Review',
                  value: '0 items',
                  subtitle: 'Queue is empty',
                  icon: Icons.photo_library_outlined,
                ),
              ),
              SizedBox(width: AppSpacing.md),
              Expanded(
                child: StatTile(
                  label: 'System Updates',
                  value: 'Up to date',
                  subtitle: 'Last checked: —',
                  icon: Icons.system_update_alt_outlined,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          const AppCard(
            title: 'Storage Overview',
            subtitle: 'Disk usage summary will appear here once scanning is connected.',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppProgressBar(
                  value: 0.42,
                  label: 'Primary Volume',
                  valueText: '42% used (placeholder)',
                ),
                SizedBox(height: AppSpacing.md),
                AppProgressBar(
                  value: 0.14,
                  label: 'Recoverable Staging',
                  valueText: '0.0 GB staged',
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          const AppCard(
            title: 'Recent Activity',
            child: EmptyState(
              icon: Icons.history_outlined,
              title: 'No actions recorded yet',
              description:
                  'Every cleanup, move, or restore will be logged locally with full undo support.',
            ),
          ),
        ],
      ),
    );
  }
}
