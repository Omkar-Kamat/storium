import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';

import '../../automation/domain/automation_models.dart';
import '../domain/storage_scan_models.dart';
import 'biggest_folders_card.dart';
import 'category_breakdown_chart.dart';
import 'dashboard_actions_row.dart';
import 'dashboard_controller.dart';

/// Dashboard screen showing disk space, category breakdown, biggest folders, and actions.
class DashboardPage extends StatefulWidget {
  /// Creates the [DashboardPage].
  const DashboardPage({
    this.controller,
    this.onCleanNow,
    this.onUpdateNow,
    this.onSortMedia,
    super.key,
  });

  /// Optional controller managing cached and background storage scans.
  final DashboardController? controller;

  /// Callback triggered by the **Clean now** action.
  final VoidCallback? onCleanNow;

  /// Callback triggered by the **Update now** action.
  final VoidCallback? onUpdateNow;

  /// Callback triggered by the **Sort my media** action.
  final VoidCallback? onSortMedia;

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  late DashboardController _controller;
  late bool _ownsController;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? DashboardController();
    _controller.initialize();
  }

  @override
  void didUpdateWidget(covariant DashboardPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      if (_ownsController) {
        _controller.dispose();
      }
      _ownsController = widget.controller == null;
      _controller = widget.controller ?? DashboardController();
      _controller.initialize();
    }
  }

  @override
  void dispose() {
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final theme = Theme.of(context);
        final snapshot = _controller.snapshot;
        final volume = snapshot?.volumeStats;
        final isScanning = _controller.isScanning;
        final progress = _controller.progress;

        return SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildHeader(theme, snapshot, isScanning),
              if (_controller.lowDiskCleanResult != null) ...[
                const SizedBox(height: AppSpacing.md),
                _buildLowDiskResultBanner(
                  theme,
                  _controller.lowDiskCleanResult!,
                ),
              ],
              if (_controller.isLowDiskSpace && volume != null) ...[
                const SizedBox(height: AppSpacing.md),
                _buildLowDiskSpaceBanner(theme, volume),
              ],
              if (isScanning) ...[
                const SizedBox(height: AppSpacing.md),
                _buildScanProgressCard(theme, progress),
              ],
              if (_controller.errorMessage != null) ...[
                const SizedBox(height: AppSpacing.md),
                _buildErrorBanner(theme, _controller.errorMessage!),
              ],
              const SizedBox(height: AppSpacing.lg),
              _buildSpaceTiles(volume),
              const SizedBox(height: AppSpacing.lg),
              DashboardActionsRow(
                onCleanNow: widget.onCleanNow ?? () {},
                onUpdateNow: widget.onUpdateNow ?? () {},
                onSortMedia: widget.onSortMedia ?? () {},
              ),
              const SizedBox(height: AppSpacing.lg),
              _buildStorageOverviewCard(snapshot),
              const SizedBox(height: AppSpacing.lg),
              BiggestFoldersCard(
                folders: snapshot?.biggestFolders ?? const <FolderUsage>[],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHeader(
    ThemeData theme,
    StorageScanSnapshot? snapshot,
    bool isScanning,
  ) {
    final subtitleText = switch ((snapshot, isScanning)) {
      (null, false) =>
        'Local-only overview of disk health, category usage, and quick actions.',
      (null, true) => 'Scanning local storage in the background...',
      (final s?, true) when s.isFromCache =>
        'Showing cached results (${s.totalFiles} files) · Refreshing in background...',
      (final s?, true) =>
        'Refreshing scan (${s.totalFiles} files cached)...',
      (final s?, false) when s.isFromCache =>
        'Loaded ${s.totalFiles} cached files (${ByteFormatter.format(s.totalScannedBytes)}).',
      (final s?, false) =>
        'Scanned ${s.totalFiles} files (${ByteFormatter.format(s.totalScannedBytes)}) locally.',
    };

    return Row(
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
                subtitleText,
                style: theme.textTheme.bodyMedium,
              ),
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        if (isScanning)
          OutlinedButton.icon(
            onPressed: _controller.isCancelling ? null : _controller.cancelScan,
            icon: const Icon(Icons.close_rounded, size: 18),
            label: Text(_controller.isCancelling ? 'Cancelling...' : 'Cancel'),
          )
        else
          PrimaryButton(
            label: 'Quick Scan',
            icon: Icons.radar_outlined,
            onPressed: _controller.startScan,
          ),
      ],
    );
  }

  Widget _buildScanProgressCard(ThemeData theme, ScanProgress? progress) {
    final files = progress?.scannedFiles ?? 0;
    final bytes = ByteFormatter.format(progress?.scannedBytes ?? 0);
    final currentPath = progress?.currentPath ?? 'Preparing scan...';

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Scanning in background · $files files ($bytes)',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              TextButton(
                onPressed: _controller.isCancelling ? null : _controller.cancelScan,
                child: Text(_controller.isCancelling ? 'Cancelling...' : 'Cancel'),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              minHeight: 8,
              backgroundColor: theme.colorScheme.secondaryContainer,
              valueColor: AlwaysStoppedAnimation<Color>(theme.colorScheme.primary),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            currentPath,
            style: theme.textTheme.bodySmall,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner(ThemeData theme, String message) {
    return AppCard(
      child: Row(
        children: [
          Icon(Icons.error_outline, color: theme.colorScheme.error),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSpaceTiles(DiskVolumeStats? volume) {
    final hasVolume = volume != null && volume.totalBytes > 0;
    final totalText = hasVolume ? ByteFormatter.format(volume.totalBytes) : '—';
    final usedText = hasVolume ? ByteFormatter.format(volume.usedBytes) : '—';
    final freeText = hasVolume ? ByteFormatter.format(volume.freeBytes) : '—';
    final mountSubtitle = hasVolume ? 'Volume ${volume.mountPath}' : 'No scan run yet';
    final usedPercent = hasVolume
        ? '${(volume.usedFraction * 100).toStringAsFixed(0)}% of disk'
        : 'Awaiting scan';

    return Row(
      children: [
        Expanded(
          child: StatTile(
            label: 'Total Space',
            value: totalText,
            subtitle: mountSubtitle,
            icon: Icons.storage_outlined,
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: StatTile(
            label: 'Used Space',
            value: usedText,
            subtitle: usedPercent,
            icon: Icons.pie_chart_outline,
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: StatTile(
            label: 'Free Space',
            value: freeText,
            subtitle: hasVolume ? 'Available now' : 'Awaiting scan',
            icon: Icons.check_circle_outline,
          ),
        ),
      ],
    );
  }

  Widget _buildStorageOverviewCard(StorageScanSnapshot? snapshot) {
    final volume = snapshot?.volumeStats;
    final hasVolume = volume != null && volume.totalBytes > 0;

    return AppCard(
      title: 'Storage Overview',
      subtitle: snapshot == null
          ? 'Disk usage and category breakdown will appear here once scanning completes.'
          : 'Category breakdown across ${snapshot.totalFiles} scanned files.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppProgressBar(
            value: hasVolume ? volume.usedFraction : 0,
            label: hasVolume ? 'Volume (${volume.mountPath})' : 'Primary Volume',
            valueText: hasVolume
                ? '${ByteFormatter.format(volume.usedBytes)} / ${ByteFormatter.format(volume.totalBytes)}'
                : 'Not scanned yet',
          ),
          const SizedBox(height: AppSpacing.lg),
          if (snapshot != null)
            CategoryBreakdownChart(
              categories: snapshot.categories,
              totalScannedBytes: snapshot.totalScannedBytes,
            )
          else
            const EmptyState(
              icon: Icons.donut_large_outlined,
              title: 'No category breakdown yet',
              description:
                  'Start a quick scan to group files into images, videos, audio, documents, archives, apps & caches, and other.',
            ),
        ],
      ),
    );
  }

  Widget _buildLowDiskSpaceBanner(ThemeData theme, DiskVolumeStats volume) {
    final freePercent = volume.totalBytes > 0
        ? ((volume.freeBytes / volume.totalBytes) * 100).round()
        : 0;
    final canOneClickClean = _controller.automationService != null;

    return AppCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.warning_amber_rounded,
            color: theme.colorScheme.error,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Low disk space: ${ByteFormatter.format(volume.freeBytes)} free ($freePercent% remaining)',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Move temporary caches, thumbnails, and desktop trash to Safe Trash. '
                  'Personal media and documents are never touched.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          if (canOneClickClean)
            FilledButton.icon(
              onPressed: _controller.isCleaningLowDisk
                  ? null
                  : _controller.runOneClickLowDiskCleanup,
              icon: const Icon(Icons.cleaning_services_outlined, size: 18),
              label: Text(
                _controller.isCleaningLowDisk
                    ? 'Cleaning...'
                    : 'Clean Safe Junk Now',
              ),
            )
          else
            FilledButton.icon(
              onPressed: widget.onCleanNow,
              icon: const Icon(Icons.cleaning_services_outlined, size: 18),
              label: const Text('Clean Now'),
            ),
          const SizedBox(width: AppSpacing.xs),
          IconButton(
            tooltip: 'Dismiss alert',
            onPressed: _controller.dismissLowDiskAlert,
            icon: const Icon(Icons.close, size: 18),
          ),
        ],
      ),
    );
  }

  Widget _buildLowDiskResultBanner(
    ThemeData theme,
    AutomationTaskRunResult result,
  ) {
    return AppCard(
      child: Row(
        children: [
          Icon(
            result.success
                ? Icons.check_circle_outline
                : Icons.error_outline,
            color: result.success
                ? theme.colorScheme.primary
                : theme.colorScheme.error,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(result.summary, style: theme.textTheme.bodyMedium),
          ),
        ],
      ),
    );
  }
}
