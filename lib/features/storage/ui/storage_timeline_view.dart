import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/preview/domain/quick_look_models.dart';
import '../../../core/preview/ui/quick_look_dialog.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../../../core/widgets/app_card.dart';
import '../../../core/widgets/empty_state.dart';
import '../../../core/widgets/stat_row.dart';
import '../../dashboard/domain/storage_category.dart';
import '../domain/storage_timeline_models.dart';
import 'storage_timeline_controller.dart';

/// Answers "Where did my free space go?" using compact historical snapshots
/// (SNP-01 to SNP-06).
class StorageTimelineView extends StatefulWidget {
  /// Creates a [StorageTimelineView].
  const StorageTimelineView({
    required this.controller,
    required this.onOpenFolder,
    this.onOpenFile,
    this.onOpenCategory,
    super.key,
  });

  /// Controller managing timeline state, snapshot selection, and retention.
  final StorageTimelineController controller;

  /// Called when the user clicks an existing folder to open it in Explorer.
  final Future<void> Function(String folderPath) onOpenFolder;

  /// Called when the user clicks an existing file to open its parent folder
  /// and select it in Explorer.
  final Future<void> Function(String parentPath, String filePath)? onOpenFile;

  /// Called when the user clicks a category contributor to filter Explorer.
  final Future<void> Function(StorageCategory category)? onOpenCategory;

  @override
  State<StorageTimelineView> createState() => _StorageTimelineViewState();
}

enum _FileDiffTab { added, grown, removed }

class _StorageTimelineViewState extends State<StorageTimelineView> {
  _FileDiffTab _fileDiffTab = _FileDiffTab.added;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final report = widget.controller.report;

        return Focus(
          onKeyEvent: (node, event) => _handleKeyEvent(event, report),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
            _buildControlsRow(context, report),
            if (report != null &&
                (report.availableVolumes.length > 1 ||
                    report.availableSnapshots.length >= 2)) ...[
              const SizedBox(height: AppSpacing.sm),
              _buildSnapshotPickerRow(context, report),
            ],
            const SizedBox(height: AppSpacing.md),
            if (widget.controller.errorMessage != null) ...[
              _TimelineBanner(
                message: widget.controller.errorMessage!,
                isError: true,
              ),
              const SizedBox(height: AppSpacing.sm),
            ],
            if (widget.controller.statusMessage != null) ...[
              _TimelineBanner(
                message: widget.controller.statusMessage!,
                isError: false,
              ),
              const SizedBox(height: AppSpacing.sm),
            ],
            Expanded(child: _buildBody(context, report)),
          ],
          ),
        );
      },
    );
  }

  KeyEventResult _handleKeyEvent(
    KeyEvent event,
    StorageTimelineReport? report,
  ) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.space ||
        report == null) {
      return KeyEventResult.ignored;
    }
    final primaryWidget = FocusManager.instance.primaryFocus?.context?.widget;
    if (primaryWidget is EditableText) {
      return KeyEventResult.ignored;
    }
    final activeList = switch (_fileDiffTab) {
      _FileDiffTab.added => report.addedFiles,
      _FileDiffTab.grown => report.grownFiles,
      _FileDiffTab.removed => report.removedFiles,
    };
    if (activeList.isEmpty) {
      return KeyEventResult.ignored;
    }
    unawaited(_openQuickLook(files: activeList, initialIndex: 0));
    return KeyEventResult.handled;
  }

  Future<void> _openQuickLook({
    required List<TimelineFileChange> files,
    required int initialIndex,
  }) async {
    if (files.isEmpty || !mounted) {
      return;
    }
    await showQuickLookDialog(
      context: context,
      items: files
          .map(
            (file) => QuickLookItem(
              path: file.path,
              displayName: file.name,
              sizeBytes: file.currentBytes > 0
                  ? file.currentBytes
                  : file.baselineBytes,
              categoryLabel: file.category.label,
              parentPath: file.parentPath,
              isOffline: !file.existsCurrently,
              offlineReason: file.existsCurrently
                  ? null
                  : 'This file no longer exists at its recorded path.',
            ),
          )
          .toList(growable: false),
      initialIndex: initialIndex,
    );
  }

  Widget _buildControlsRow(
    BuildContext context,
    StorageTimelineReport? report,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: WrapAlignment.spaceBetween,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 260, maxWidth: 460),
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
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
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
              selected: <TimelinePeriod>{widget.controller.period},
              onSelectionChanged: (selection) {
                if (selection.isNotEmpty) {
                  unawaited(widget.controller.setPeriod(selection.first));
                }
              },
            ),
            OutlinedButton.icon(
              onPressed: widget.controller.isRecording
                  ? null
                  : () => unawaited(widget.controller.startRecording()),
              icon: const Icon(Icons.camera_alt_outlined, size: 16),
              label: Text(
                widget.controller.isRecording
                    ? 'Recording...'
                    : 'Take snapshot',
              ),
            ),
            IconButton(
              tooltip: 'History & retention settings',
              onPressed: () => unawaited(_showRetentionDialog(context)),
              icon: const Icon(Icons.tune_outlined),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSnapshotPickerRow(
    BuildContext context,
    StorageTimelineReport report,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final snapshots = report.availableSnapshots;
    final baselineKey = report.baselineSnapshot?.snapshotKey;
    final currentKey = report.currentSnapshot?.snapshotKey;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Wrap(
        spacing: AppSpacing.md,
        runSpacing: AppSpacing.sm,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (report.availableVolumes.length > 1)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Volume:',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                DropdownButton<String>(
                  value: report.selectedVolumeKey,
                  isDense: true,
                  underline: const SizedBox.shrink(),
                  items: [
                    for (final vol in report.availableVolumes)
                      DropdownMenuItem<String>(
                        value: vol.volumeKey,
                        child: Text(
                          '${vol.label} (${vol.snapshotCount})',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (next) {
                    if (next != null) {
                      unawaited(widget.controller.selectVolume(next));
                    }
                  },
                ),
              ],
            ),
          if (snapshots.length >= 2 &&
              baselineKey != null &&
              currentKey != null) ...[
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Baseline:',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                DropdownButton<String>(
                  value: baselineKey,
                  isDense: true,
                  underline: const SizedBox.shrink(),
                  items: [
                    for (final snap in snapshots)
                      DropdownMenuItem<String>(
                        value: snap.snapshotKey,
                        enabled: snap.snapshotKey != currentKey,
                        child: Text(snap.selectorLabel),
                      ),
                  ],
                  onChanged: (next) {
                    if (next != null && next != currentKey) {
                      unawaited(
                        widget.controller.selectSnapshotPair(
                          baselineKey: next,
                          currentKey: currentKey,
                        ),
                      );
                    }
                  },
                ),
              ],
            ),
            Icon(
              Icons.arrow_forward,
              size: 16,
              color: colorScheme.onSurfaceVariant,
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Compare with:',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                DropdownButton<String>(
                  value: currentKey,
                  isDense: true,
                  underline: const SizedBox.shrink(),
                  items: [
                    for (final snap in snapshots)
                      DropdownMenuItem<String>(
                        value: snap.snapshotKey,
                        enabled: snap.snapshotKey != baselineKey,
                        child: Text(snap.selectorLabel),
                      ),
                  ],
                  onChanged: (next) {
                    if (next != null && next != baselineKey) {
                      unawaited(
                        widget.controller.selectSnapshotPair(
                          baselineKey: baselineKey,
                          currentKey: next,
                        ),
                      );
                    }
                  },
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  String _subtitleForReport(StorageTimelineReport? report) {
    if (report == null) {
      return 'Loading saved storage snapshots...';
    }
    if (report.historyStatus == TimelineHistoryStatus.none) {
      return widget.controller.isRecording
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
    if (widget.controller.isLoading && report == null) {
      return const Center(child: CircularProgressIndicator());
    }

    if (report == null || report.historyStatus == TimelineHistoryStatus.none) {
      return Center(
        child: EmptyState(
          icon: Icons.timeline_outlined,
          title: 'Not enough history yet',
          description: widget.controller.isRecording
              ? 'We have started recording your first storage snapshot now. '
                    'Check back after your next scan or tomorrow to see what grew or shrank.'
              : 'Storium needs at least two snapshots to show where your '
                    'space went. Start recording your first snapshot now.',
          actionLabel: widget.controller.isRecording
              ? 'Recording...'
              : 'Start recording',
          onAction: widget.controller.isRecording
              ? null
              : () => unawaited(widget.controller.startRecording()),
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
          actionLabel: widget.controller.isRecording
              ? 'Recording...'
              : 'Record snapshot now',
          onAction: widget.controller.isRecording
              ? null
              : () => unawaited(widget.controller.startRecording()),
        ),
      );
    }

    return ListView(
      children: [
        if (report.dataHealth.hasWarnings) ...[
          _buildDataHealthCard(context, report.dataHealth),
          const SizedBox(height: AppSpacing.md),
        ],
        _buildSummaryCard(context, report),
        if (report.dailyPoints.length >= 2) ...[
          const SizedBox(height: AppSpacing.md),
          _buildTrendCard(context, report),
        ],
        if (report.largestContributors.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.md),
          _buildLargestContributorsCard(context, report),
        ],
        const SizedBox(height: AppSpacing.md),
        _buildFileChangesCard(context, report),
        const SizedBox(height: AppSpacing.md),
        _buildCategoryBreakdownCard(context, report),
        const SizedBox(height: AppSpacing.md),
        _buildFolderBreakdownCard(context, report),
        const SizedBox(height: AppSpacing.lg),
      ],
    );
  }

  Widget _buildDataHealthCard(
    BuildContext context,
    TimelineDataHealth health,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colorScheme.secondaryContainer.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.info_outline,
            size: 20,
            color: colorScheme.onSecondaryContainer,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (health.staleReason != null)
                  Text(
                    health.staleReason!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSecondaryContainer,
                    ),
                  ),
                if (health.staleReason != null &&
                    health.inaccessibleReason != null)
                  const SizedBox(height: 4),
                if (health.inaccessibleReason != null)
                  Text(
                    health.inaccessibleReason!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSecondaryContainer,
                    ),
                  ),
              ],
            ),
          ),
          if (health.hasStaleData) ...[
            const SizedBox(width: AppSpacing.sm),
            TextButton(
              onPressed: widget.controller.isRecording
                  ? null
                  : () => unawaited(widget.controller.startRecording()),
              child: const Text('Refresh'),
            ),
          ],
        ],
      ),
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
              if (report.rootPath != null)
                Text(
                  report.rootPath!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          StatRow(
            items: <StatRowItem>[
              StatRowItem(
                label: 'Baseline (${report.baselineDate})',
                value: ByteFormatter.format(report.baselineBytes),
                icon: Icons.history,
              ),
              StatRowItem(
                label: 'Compared (${report.currentDate})',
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

  Widget _buildLargestContributorsCard(
    BuildContext context,
    StorageTimelineReport report,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final items = report.largestContributors;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Largest contributors',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'Biggest drivers of growth or freed space across folders and files.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          for (final item in items)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
              child: Row(
                children: [
                  Icon(
                    switch (item.kind) {
                      TimelineContributorKind.folder => Icons.folder_outlined,
                      TimelineContributorKind.file =>
                        Icons.insert_drive_file_outlined,
                      TimelineContributorKind.category =>
                        Icons.pie_chart_outline,
                    },
                    size: 18,
                    color: _deltaColor(colorScheme, item.deltaBytes),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.title,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (item.path.isNotEmpty)
                          Text(
                            item.path,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  if (!item.existsCurrently && item.path.isNotEmpty)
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
                        'No longer on disk',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  const SizedBox(width: AppSpacing.sm),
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
                  const SizedBox(width: AppSpacing.xs),
                  if (item.existsCurrently && item.path.isNotEmpty)
                    TextButton.icon(
                      onPressed: () {
                        if (item.kind == TimelineContributorKind.file &&
                            item.parentPath != null &&
                            widget.onOpenFile != null) {
                          unawaited(
                            widget.onOpenFile!(item.parentPath!, item.path),
                          );
                        } else if (item.kind ==
                            TimelineContributorKind.folder) {
                          unawaited(widget.onOpenFolder(item.path));
                        } else if (item.parentPath != null) {
                          unawaited(widget.onOpenFolder(item.parentPath!));
                        }
                      },
                      icon: const Icon(Icons.open_in_new, size: 15),
                      label: const Text('Open'),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFileChangesCard(
    BuildContext context,
    StorageTimelineReport report,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (report.fileDetailStatus != SnapshotFileDetailStatus.detailed) {
      return AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.layers_outlined,
                  size: 18,
                  color: colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: AppSpacing.xs),
                Text(
                  'File-level changes (aggregate-only snapshots)',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              report.fileDetailNotice ??
                  'File-level details are not available for aggregate-only '
                      'snapshots. Only volume, folder, and category changes '
                      'are shown.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
    }

    final activeList = switch (_fileDiffTab) {
      _FileDiffTab.added => report.addedFiles,
      _FileDiffTab.grown => report.grownFiles,
      _FileDiffTab.removed => report.removedFiles,
    };

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Text(
                'File-level changes',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              SegmentedButton<_FileDiffTab>(
                segments: <ButtonSegment<_FileDiffTab>>[
                  ButtonSegment<_FileDiffTab>(
                    value: _FileDiffTab.added,
                    label: Text('Added (${report.addedFiles.length})'),
                  ),
                  ButtonSegment<_FileDiffTab>(
                    value: _FileDiffTab.grown,
                    label: Text('Grown (${report.grownFiles.length})'),
                  ),
                  ButtonSegment<_FileDiffTab>(
                    value: _FileDiffTab.removed,
                    label: Text('Removed (${report.removedFiles.length})'),
                  ),
                ],
                selected: <_FileDiffTab>{_fileDiffTab},
                onSelectionChanged: (selection) {
                  if (selection.isNotEmpty) {
                    setState(() {
                      _fileDiffTab = selection.first;
                    });
                  }
                },
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          if (activeList.isEmpty)
            Text(
              switch (_fileDiffTab) {
                _FileDiffTab.added => 'No notable added files detected.',
                _FileDiffTab.grown =>
                  'No significantly enlarged files detected.',
                _FileDiffTab.removed => 'No notable removed files detected.',
              },
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            )
          else
            for (final file in activeList.take(20))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                child: Row(
                  children: [
                    Icon(
                      _iconForCategory(file.category),
                      size: 18,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            file.name,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            file.path,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    if (file.changeKind == TimelineFileChangeKind.grown)
                      Text(
                        '${ByteFormatter.format(file.baselineBytes)} → '
                        '${ByteFormatter.format(file.currentBytes)}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    const SizedBox(width: AppSpacing.md),
                    SizedBox(
                      width: 96,
                      child: Text(
                        _formatSignedBytes(file.deltaBytes),
                        textAlign: TextAlign.right,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: _deltaColor(colorScheme, file.deltaBytes),
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    IconButton(
                      tooltip: 'Quick Look (Space)',
                      onPressed: () {
                        final list = activeList.take(20).toList(growable: false);
                        final idx = list
                            .indexWhere((f) => f.path == file.path)
                            .clamp(0, list.isEmpty ? 0 : list.length - 1);
                        unawaited(
                          _openQuickLook(files: list, initialIndex: idx),
                        );
                      },
                      icon: const Icon(Icons.visibility_outlined, size: 16),
                    ),
                    if (file.existsCurrently)
                      TextButton.icon(
                        onPressed: () {
                          if (widget.onOpenFile != null) {
                            unawaited(
                              widget.onOpenFile!(file.parentPath, file.path),
                            );
                          } else {
                            unawaited(widget.onOpenFolder(file.parentPath));
                          }
                        },
                        icon: const Icon(Icons.open_in_new, size: 15),
                        label: const Text('Explorer'),
                      )
                    else
                      Text(
                        'Removed',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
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
                onTap: widget.onOpenCategory == null
                    ? null
                    : () => unawaited(widget.onOpenCategory!(item.category)),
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
            'Click any existing folder to inspect it in Explorer.',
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
                onTap: folder.existsCurrently
                    ? () => unawaited(widget.onOpenFolder(folder.folderPath))
                    : null,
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
                        color: folder.existsCurrently
                            ? colorScheme.primary
                            : colorScheme.onSurfaceVariant,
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
                      if (folder.existsCurrently)
                        TextButton.icon(
                          onPressed: () => unawaited(
                            widget.onOpenFolder(folder.folderPath),
                          ),
                          icon: const Icon(Icons.open_in_new, size: 15),
                          label: const Text('Explorer'),
                        )
                      else
                        Text(
                          'Removed',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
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

  Future<void> _showRetentionDialog(BuildContext context) async {
    var policy = widget.controller.retentionPolicy;
    const detailedOptions = <int>[7, 14, 30, 60, 90];
    const maxOptions = <int>[90, 180, 365, 0];

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Snapshot history & retention'),
              content: SizedBox(
                width: 440,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Recent snapshots keep notable file-level details. '
                      'Older snapshots are compacted into aggregate folder and '
                      'category summaries to save space.',
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Expanded(child: Text('Keep file-level details')),
                        DropdownButton<int>(
                          value:
                              detailedOptions.contains(
                                policy.detailedRetentionDays,
                              )
                              ? policy.detailedRetentionDays
                              : 30,
                          items: [
                            for (final days in detailedOptions)
                              DropdownMenuItem<int>(
                                value: days,
                                child: Text('$days days'),
                              ),
                          ],
                          onChanged: (next) {
                            if (next != null) {
                              setDialogState(() {
                                policy = policy.copyWith(
                                  detailedRetentionDays: next,
                                );
                              });
                            }
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Expanded(child: Text('Keep aggregate history')),
                        DropdownButton<int>(
                          value: maxOptions.contains(policy.maxRetentionDays)
                              ? policy.maxRetentionDays
                              : 365,
                          items: [
                            for (final days in maxOptions)
                              DropdownMenuItem<int>(
                                value: days,
                                child: Text(
                                  days == 0 ? 'Forever' : '$days days',
                                ),
                              ),
                          ],
                          onChanged: (next) {
                            if (next != null) {
                              setDialogState(() {
                                policy = policy.copyWith(
                                  maxRetentionDays: next,
                                );
                              });
                            }
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Auto-compact old snapshots'),
                      subtitle: const Text(
                        'Automatically compact and prune expired history on new scans.',
                      ),
                      value: policy.autoCompact,
                      onChanged: (val) {
                        setDialogState(() {
                          policy = policy.copyWith(autoCompact: val);
                        });
                      },
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    Navigator.of(dialogContext).pop();
                    unawaited(widget.controller.applyRetentionNow());
                  },
                  child: const Text('Compact & prune now'),
                ),
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () {
                    Navigator.of(dialogContext).pop();
                    unawaited(widget.controller.updateRetentionPolicy(policy));
                  },
                  child: const Text('Save'),
                ),
              ],
            );
          },
        );
      },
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

class _TimelineBanner extends StatelessWidget {
  const _TimelineBanner({required this.message, required this.isError});

  final String message;
  final bool isError;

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
        color: isError
            ? colorScheme.errorContainer
            : colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        message,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: isError
              ? colorScheme.onErrorContainer
              : colorScheme.onPrimaryContainer,
        ),
      ),
    );
  }
}
