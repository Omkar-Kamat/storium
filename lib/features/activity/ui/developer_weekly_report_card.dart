import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';

import '../domain/activity_models.dart';

/// Displays the 7-day Developer Weekly Report with space recovered,
/// repositories needing attention, and available toolchain/dependency updates.
class DeveloperWeeklyReportCard extends StatelessWidget {
  /// Creates a [DeveloperWeeklyReportCard].
  const DeveloperWeeklyReportCard({
    required this.report,
    super.key,
  });

  /// Developer weekly report metrics to render.
  final DeveloperWeeklyReport report;

  @override
  Widget build(BuildContext context) {
    final attentionSubtitle = _buildAttentionSubtitle();
    final updatesSubtitle = _buildUpdatesSubtitle();

    return AppCard(
      title: 'Developer Weekly Report',
      subtitle:
          'Last 7 days across developer caches, repositories, and toolchains.',
      child: Row(
        children: [
          Expanded(
            child: StatTile(
              label: 'Actually freed',
              value: ByteFormatter.format(report.spaceRecoveredBytes),
              icon: Icons.layers_clear_outlined,
              subtitle: 'Permanently cleared & Docker',
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: StatTile(
              label: 'Repos needing attention',
              value: '${report.reposNeedingAttentionCount}',
              icon: Icons.warning_amber_outlined,
              subtitle: attentionSubtitle,
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: StatTile(
              label: 'Updates available',
              value: '${report.updatesAvailableCount}',
              icon: Icons.code_outlined,
              subtitle: updatesSubtitle,
            ),
          ),
        ],
      ),
    );
  }

  String _buildAttentionSubtitle() {
    final parts = <String>[];
    if (report.unpushedReposCount > 0) {
      parts.add('${report.unpushedReposCount} unpushed');
    }
    if (report.advisoryProjectsCount > 0) {
      parts.add('${report.advisoryProjectsCount} advisories');
    }
    if (parts.isEmpty) {
      return 'Unpushed, dirty, or advisories';
    }
    return parts.join(' · ');
  }

  String _buildUpdatesSubtitle() {
    final parts = <String>[];
    if (report.toolchainUpdatesCount > 0) {
      parts.add('${report.toolchainUpdatesCount} toolchains');
    }
    if (report.outdatedDepsCount > 0) {
      parts.add('${report.outdatedDepsCount} deps');
    }
    if (parts.isEmpty) {
      return 'Toolchains & dependencies';
    }
    return parts.join(' · ');
  }
}
