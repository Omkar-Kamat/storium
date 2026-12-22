import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../core/widgets/stat_row.dart';
import '../../dashboard/domain/storage_category.dart';
import '../domain/storage_timeline_models.dart';
import 'storage_timeline_controller.dart';

/// Answers "Where did my free space go?" using saved daily snapshots over
/// 7, 30, and 90 days, broken down by category and folder.
class StorageTimelineView extends StatelessWidget {
  /// Creates a [StorageTimelineView].
  const StorageTimelineView({
    required this.controller,
    required this.onOpenFolder,
    this.onOpenCategory,
    super.key,
  });

  /// Controller managing timeline state and snapshot recording.
  final StorageTimelineController controller;

  /// Called when the user clicks a folder contributor to open it in Explorer.
  final Future<void> Function(String folderPath) onOpenFolder;

  /// Called when the user clicks a category contributor to filter Explorer.
  final Future<void> Function(StorageCategory category)? onOpenCategory;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final report = controller.report;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildControlsRow(context, report),
            const SizedBox(height: AppSpacing.md),
            if (controller.errorMessage != null) ...[
              _TimelineErrorBanner(message: controller.errorMessage!),
              const SizedBox(height: AppSpacing.sm),
            ],
            Expanded(
              child: _buildBody(context, report),
            ),
          ],
        );
      },
    );
  }

  Widget _buildControlsRow(
    BuildContext context,
    StorageTimelineReport? report,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Where did my free space go?',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                _subtitleForReport(report),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        SegmentedButton<TimelinePeriod>(
          segments: const <ButtonSegment<TimelinePeriod>>[
            ButtonSegment<TimelinePeriod>(
              value: TimelinePeriod.days7,
              label: Text('7 days'),
            ),
            ButtonSegment<TimelinePeriod>(
              value: TimelinePeriod.days30,
              label: Text('30 days'),
            ),
            ButtonSegment<TimelinePeriod>(
              value: TimelinePeriod.days90,
              label: Text('90 days'),
            ),
          ],
          selected: <TimelinePeriod>{controller.period},
          onSelectionChanged: (selection) {
            if (selection.isNotEmpty) {
              unawaited(controller.setPeriod(selection.first));
            }
          },
        ),
      ],
    );
  }

  String _subtitleForReport(StorageTimelineReport? report) {
    if (report == null) {
      return 'Loading saved storage snapshots...';
    }
    if (report.historyStatus == TimelineHistoryStatus.none) {
      return controller.isRecording
          ? 'Recording your first storage snapshot now...'
          : 'No snapshots saved yet.';
    }
    if (report.historyStatus == TimelineHistoryStatus.singleSnapshot) {
      return 'First snapshot recorded on ${report.currentDate}.';
    }
    final range = '${report.baselineDate} to ${report.currentDate}';
    if (report.isPartialWindow) {
      return 'Comparing $range (${report.recordedDaysCount} recorded days so far)';
    }
    return 'Comparing $range';
  }

  Widget _buildBody(BuildContext context, StorageTimelineReport? report) {
    if (controller.isLoading && report == null) {
      return const Center(child: CircularProgressIndicator());
    }

    if (report == null || report.historyStatus == TimelineHistoryStatus.none) {
      return Center(
        child: EmptyState(
          icon: Icons.timeline_outlined,
          title: 'Not enough history yet',
          description: controller.isRecording
              ? 'We have started recording your first storage snapshot now. '
                    'Check back after your next scan or tomorrow to see what grew or shrank.'
              : 'Storium needs at least two daily snapshots to show where your '
                    'free space went. Start recording your first snapshot now.',
          actionLabel: controller.isRecording
              ? 'Recording...'
              : 'Start recording',
          onAction: controller.isRecording
              ? null
              : () => unawaited(controller.startRecording()),
        ),
      );
    }

    if (report.historyStatus == TimelineHistoryStatus.singleSnapshot) {
      return Center(
        child: EmptyState(
          icon: Icons.history_toggle_off_outlined,
          title: 'Recording started',
          description:
              'Your baseline snapshot (${report.currentDate}, '
              '${ByteFormatter.format(report.currentBytes)}) is saved. '
              'Check back after your next scan or tomorrow to see growth and shrinkage.',
          actionLabel: controller.isRecording
              ? 'Recording...'
              : 'Record snapshot now',
          onAction: controller.isRecording
              ? null
              : () => unawaited(controller.startRecording()),
        ),
      );
    }

    return ListView(
      children: [
        _buildSummaryCard(context, report),
        if (report.dailyPoints.length >= 2) ...[
          const SizedBox(height: AppSpacing.md),
          _buildTrendCard(context, report),
        ],
        const SizedBox(height: AppSpacing.md),
        _buildCategoryBreakdownCard(context, report),
        const SizedBox(height: AppSpacing.md),
        _buildFolderBreakdownCard(context, report),
        const SizedBox(height: AppSpacing.lg),
      ],
    );
  }

  Widget _buildSummaryCard(
    BuildContext context,
    StorageTimelineReport report,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final delta = report.netDeltaBytes;
    final String headline;
    final Color deltaColor;
    final IconData deltaIcon;

    if (delta > 0) {
      headline = 'Used space grew by ${ByteFormatter.format(delta)}';
      deltaColor = colorScheme.error;
      deltaIcon = Icons.trending_up;
    } else if (delta < 0) {
      headline = 'Used space shrank by ${ByteFormatter.format(delta.abs())}';
      deltaColor = colorScheme.primary;
      deltaIcon = Icons.trending_down;
    } else {
      headline = 'No net change in used space';
      deltaColor = colorScheme.onSurfaceVariant;
      deltaIcon = Icons.trending_flat;
    }

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(deltaIcon, color: deltaColor, size: 20),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  headline,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: deltaColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          StatRow(
            items: <StatRowItem>[
              StatRowItem(
                label: 'Starting (${report.baselineDate})',
                value: ByteFormatter.format(report.baselineBytes),
                icon: Icons.history,
              ),
              StatRowItem(
                label: 'Latest (${report.currentDate})',
                value: ByteFormatter.format(report.currentBytes),
                icon: Icons.storage_outlined,
              ),
              StatRowItem(
                label: 'Net change',
                value: _formatSignedBytes(delta),
                icon: deltaIcon,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTrendCard(BuildContext context, StorageTimelineReport report) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final points = report.dailyPoints;
    final maxBytes = points.fold<int>(
      1,
      (maxVal, p) => p.totalBytes > maxVal ? p.totalBytes : maxVal,
    );

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Daily total (${points.length} snapshots)',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          SizedBox(
            height: 76,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final point in points)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Tooltip(
                        message:
                            '${point.date}: ${ByteFormatter.format(point.totalBytes)}',
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: FractionallySizedBox(
                            heightFactor: (point.totalBytes / maxBytes)
                                .clamp(0.12, 1.0),
                            widthFactor: 1.0,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: point == points.last
                                    ? colorScheme.primary
                                    : colorScheme.primary.withValues(
                                        alpha: 0.42,
                                      ),
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                points.first.date,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              Text(
                points.last.date,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryBreakdownCard(
    BuildContext context,
    StorageTimelineReport report,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final changes = report.categoryChanges;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Change by category',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          if (changes.isEmpty)
            Text(
              'No category breakdown recorded for these snapshots.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            )
          else
            for (final item in changes)
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: onOpenCategory == null
                    ? null
                    : () => unawaited(onOpenCategory!(item.category)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: AppSpacing.xs,
                    horizontal: AppSpacing.xs,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        _iconForCategory(item.category),
                        size: 18,
                        color: colorScheme.primary,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          item.category.label,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      Text(
                        '${ByteFormatter.format(item.baselineBytes)} → '
                        '${ByteFormatter.format(item.currentBytes)}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.md),
                      SizedBox(
                        width: 96,
                        child: Text(
                          _formatSignedBytes(item.deltaBytes),
                          textAlign: TextAlign.right,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: _deltaColor(colorScheme, item.deltaBytes),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
        ],
      ),
    );
  }

  Widget _buildFolderBreakdownCard(
    BuildContext context,
    StorageTimelineReport report,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final folders = report.folderChanges;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Top contributors by folder',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'Click any folder to inspect it in Explorer.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          if (folders.isEmpty)
            Text(
              'No folder-level snapshots recorded for this period.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            )
          else
            for (final folder in folders)
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => unawaited(onOpenFolder(folder.folderPath)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: AppSpacing.xs,
                    horizontal: AppSpacing.xs,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.folder_outlined,
                        size: 20,
                        color: colorScheme.primary,
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    folder.folderName,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: AppSpacing.xs),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: colorScheme.surfaceContainerHighest,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    folder.groupLabel,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            Text(
                              folder.folderPath,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Text(
                        '${ByteFormatter.format(folder.baselineBytes)} → '
                        '${ByteFormatter.format(folder.currentBytes)}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.md),
                      SizedBox(
                        width: 96,
                        child: Text(
                          _formatSignedBytes(folder.deltaBytes),
                          textAlign: TextAlign.right,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: _deltaColor(colorScheme, folder.deltaBytes),
                          ),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      TextButton.icon(
                        onPressed: () =>
                            unawaited(onOpenFolder(folder.folderPath)),
                        icon: const Icon(Icons.open_in_new, size: 15),
                        label: const Text('Explorer'),
                      ),
                    ],
                  ),
                ),
              ),
        ],
      ),
    );
  }

  static String _formatSignedBytes(int deltaBytes) {
    if (deltaBytes == 0) {
      return '0 B';
    }
    final prefix = deltaBytes > 0 ? '+' : '-';
    return '$prefix${ByteFormatter.format(deltaBytes.abs())}';
  }

  static Color _deltaColor(ColorScheme colorScheme, int deltaBytes) {
    if (deltaBytes > 0) {
      return colorScheme.error;
    }
    if (deltaBytes < 0) {
      return colorScheme.primary;
    }
    return colorScheme.onSurfaceVariant;
  }

  static IconData _iconForCategory(StorageCategory category) {
    return switch (category) {
      StorageCategory.images => Icons.image_outlined,
      StorageCategory.videos => Icons.movie_outlined,
      StorageCategory.audio => Icons.audiotrack_outlined,
      StorageCategory.documents => Icons.description_outlined,
      StorageCategory.archives => Icons.archive_outlined,
      StorageCategory.appsAndCaches => Icons.apps_outlined,
      StorageCategory.other => Icons.insert_drive_file_outlined,
    };
  }
}

class _TimelineErrorBanner extends StatelessWidget {
  const _TimelineErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        message,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: colorScheme.onErrorContainer,
        ),
      ),
    );
  }
}
