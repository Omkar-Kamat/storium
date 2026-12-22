import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';

import '../domain/activity_models.dart';

/// Displays the 7-day weekly report card with space recovered, items sorted,
/// and updates installed.
class WeeklyReportCard extends StatelessWidget {
  /// Creates a [WeeklyReportCard].
  const WeeklyReportCard({
    required this.report,
    super.key,
  });

  /// Weekly report metrics to render.
  final WeeklyReportSummary report;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      title: 'Weekly Report Card',
      subtitle: 'Summary of the last 7 days (${report.totalActionsCount} completed actions).',
      child: Row(
        children: [
          Expanded(
            child: StatTile(
              label: 'Could be recovered',
              value: ByteFormatter.format(report.potentialSavingsBytes),
              icon: Icons.savings_outlined,
              subtitle: 'Potential cleanup savings',
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: StatTile(
              label: 'Held in Recovery',
              value: ByteFormatter.format(report.heldInRecoveryBytes),
              icon: Icons.restore_from_trash_outlined,
              subtitle: 'Still on disk until cleared',
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: StatTile(
              label: 'Actually freed',
              value: ByteFormatter.format(report.spaceRecoveredBytes),
              icon: Icons.cleaning_services_outlined,
              subtitle: 'Permanently cleared',
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: StatTile(
              label: 'Items sorted',
              value: '${report.itemsSortedCount}',
              icon: Icons.drive_file_move_outlined,
              subtitle: 'Photos, audio, docs & rules',
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: StatTile(
              label: 'Updates installed',
              value: '${report.updatesInstalledCount}',
              icon: Icons.system_update_alt_outlined,
              subtitle: 'System & app packages',
            ),
          ),
        ],
      ),
    );
  }
}
