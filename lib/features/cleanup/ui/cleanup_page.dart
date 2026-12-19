import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';

import 'cleanup_category_card.dart';
import 'cleanup_controller.dart';
import 'cleanup_preview_card.dart';
import 'cleanup_result_card.dart';

/// Cleanup screen for items that are safe to clear via Safe Trash.
class CleanupPage extends StatefulWidget {
  /// Creates the [CleanupPage].
  const CleanupPage({
    this.controller,
    super.key,
  });

  /// Optional controller managing category scans, dry runs, and Safe Trash.
  final CleanupController? controller;

  @override
  State<CleanupPage> createState() => _CleanupPageState();
}

class _CleanupPageState extends State<CleanupPage> {
  late CleanupController _controller;
  late bool _ownsController;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? CleanupController();
    _controller.initialize();
  }

  @override
  void didUpdateWidget(covariant CleanupPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      if (_ownsController) {
        _controller.dispose();
      }
      _ownsController = widget.controller == null;
      _controller = widget.controller ?? CleanupController();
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
        final colorScheme = theme.colorScheme;
        final scanResult = _controller.scanResult;
        final isScanning = _controller.isScanning;
        final isCleaning = _controller.isCleaning;
        final lastResult = _controller.lastResult;

        return SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildHeader(theme, colorScheme, isScanning),
              if (_controller.errorMessage != null) ...[
                const SizedBox(height: AppSpacing.md),
                AppCard(
                  child: Row(
                    children: [
                      Icon(Icons.error_outline, color: colorScheme.error),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          _controller.errorMessage!,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colorScheme.error,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (lastResult != null) ...[
                const SizedBox(height: AppSpacing.lg),
                CleanupResultCard(
                  result: lastResult,
                  undoResult: _controller.lastUndoResult,
                  isUndoing: _controller.isUndoing,
                  onUndo: _controller.undoLastCleanup,
                ),
              ],
              const SizedBox(height: AppSpacing.lg),
              if (isScanning && scanResult == null)
                const AppCard(
                  child: Center(
                    child: Padding(
                      padding: EdgeInsets.all(AppSpacing.xl),
                      child: Column(
                        children: [
                          CircularProgressIndicator(),
                          SizedBox(height: AppSpacing.md),
                          Text('Scanning safe cleanup categories...'),
                        ],
                      ),
                    ),
                  ),
                )
              else if (scanResult == null)
                const AppCard(
                  child: EmptyState(
                    icon: Icons.cleaning_services_outlined,
                    title: 'Ready to scan for safe cleanup items',
                    description:
                        'Items inside your home folder are moved to Safe Trash so every cleanup can be undone.',
                  ),
                )
              else ...[
                _buildCategoriesSection(scanResult.categories),
                const SizedBox(height: AppSpacing.lg),
                CleanupPreviewCard(
                  items: _controller.previewItems,
                  totalBytes: _controller.selectedBytes,
                  dryRun: _controller.dryRun,
                ),
                const SizedBox(height: AppSpacing.lg),
                _buildActionBar(theme, isCleaning),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildHeader(
    ThemeData theme,
    ColorScheme colorScheme,
    bool isScanning,
  ) {
    final scanResult = _controller.scanResult;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Cleanup', style: theme.textTheme.headlineMedium),
              const SizedBox(height: AppSpacing.xs),
              Text(
                scanResult == null
                    ? 'Review caches, thumbnails, logs, trash, and leftover packages. Home items go through Safe Trash.'
                    : 'Reclaimable in home: ${ByteFormatter.format(scanResult.cleanableBytes)} · Selected: ${ByteFormatter.format(_controller.selectedBytes)}',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        OutlinedButton.icon(
          onPressed: isScanning ? null : _controller.scan,
          icon: isScanning
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.refresh_outlined),
          label: Text(isScanning ? 'Scanning...' : 'Rescan'),
        ),
      ],
    );
  }

  Widget _buildCategoriesSection(List<dynamic> categories) {
    return Column(
      children: [
        for (var i = 0; i < categories.length; i++) ...[
          CleanupCategoryCard(
            category: _controller.scanResult!.categories[i],
            isSelected: _controller.selectedCategoryIds.contains(
              _controller.scanResult!.categories[i].id,
            ),
            onSelectedChanged: (selected) => _controller.toggleCategory(
              _controller.scanResult!.categories[i].id,
              selected,
            ),
          ),
          if (i < categories.length - 1) const SizedBox(height: AppSpacing.sm),
        ],
      ],
    );
  }

  Widget _buildActionBar(ThemeData theme, bool isCleaning) {
    final dryRun = _controller.dryRun;
    final hasSelection = _controller.selectedItemCount > 0;

    return AppCard(
      child: Row(
        children: [
          Switch(
            value: dryRun,
            onChanged: isCleaning ? null : _controller.setDryRun,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Dry run',
                  style: theme.textTheme.titleSmall,
                ),
                Text(
                  'Simulate cleanup and calculate space recovered without moving any files.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          PrimaryButton(
            label: isCleaning
                ? (dryRun ? 'Simulating...' : 'Moving to Safe Trash...')
                : (dryRun ? 'Run Dry Run' : 'Clean Selected'),
            icon: dryRun
                ? Icons.science_outlined
                : Icons.cleaning_services_outlined,
            onPressed:
                (!hasSelection || isCleaning) ? null : _controller.runCleanup,
          ),
        ],
      ),
    );
  }
}
