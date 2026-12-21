import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../../../core/widgets/widgets.dart';
import '../../dashboard/domain/storage_category.dart';
import '../domain/file_finder_models.dart';
import 'cleanup_result_card.dart';
import 'file_finder_controller.dart';
import 'file_preview_panel.dart';

/// Virtualized file list, filter/sort toolbar, preview inspector, and
/// confirmation-gated Safe Trash workflow for Biggest Files and Forgotten Files.
class FileFinderView extends StatelessWidget {
  /// Creates a [FileFinderView].
  const FileFinderView({
    required this.controller,
    super.key,
  });

  /// Controller managing scan data, filters, sorting, previews, and Safe Trash.
  final FileFinderController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isForgotten = controller.activeTab == CleanupTab.forgottenFiles;
    final visibleFiles = controller.activeVisibleFiles;
    final inspected = controller.inspectedItem;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (controller.errorMessage != null) ...[
          AppCard(
            child: Row(
              children: [
                Icon(Icons.error_outline, color: colorScheme.error),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    controller.errorMessage!,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.error,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        if (controller.statusMessage != null) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: Text(
              controller.statusMessage!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.primary,
              ),
            ),
          ),
        ],
        if (controller.lastResult != null) ...[
          CleanupResultCard(
            result: controller.lastResult!,
            undoResult: controller.lastUndoResult,
            isUndoing: controller.isUndoing,
            onUndo: controller.undoLastMove,
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        _buildFilterToolbar(context, theme, colorScheme, isForgotten),
        const SizedBox(height: AppSpacing.sm),
        _buildSelectionStrip(theme, colorScheme, visibleFiles.length),
        const SizedBox(height: AppSpacing.sm),
        Expanded(
          child: _buildMainContent(
            context,
            theme,
            colorScheme,
            visibleFiles,
            inspected,
            isForgotten,
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        _buildBottomActionBar(context, theme),
      ],
    );
  }

  Widget _buildFilterToolbar(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
    bool isForgotten,
  ) {
    final folders = controller.availableFolders;
    final selectedFolder = controller.selectedFolder;

    return AppCard(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: AppSpacing.md,
            runSpacing: AppSpacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _DropdownFilter<StorageCategory?>(
                label: 'Type',
                value: controller.selectedCategory,
                items: <DropdownMenuItem<StorageCategory?>>[
                  const DropdownMenuItem<StorageCategory?>(
                    child: Text('All types'),
                  ),
                  for (final category in StorageCategory.values)
                    DropdownMenuItem<StorageCategory?>(
                      value: category,
                      child: Text(category.label),
                    ),
                ],
                onChanged: controller.setCategoryFilter,
              ),
              _DropdownFilter<String?>(
                label: 'Folder',
                value: selectedFolder,
                maxWidth: 260,
                items: <DropdownMenuItem<String?>>[
                  const DropdownMenuItem<String?>(
                    child: Text('All folders'),
                  ),
                  for (final folder in folders)
                    DropdownMenuItem<String?>(
                      value: folder,
                      child: Text(
                        folder,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: controller.setFolderFilter,
              ),
              _DropdownFilter<FileSortField>(
                label: 'Sort by',
                value: controller.activeSortField,
                items: <DropdownMenuItem<FileSortField>>[
                  for (final field in FileSortField.values)
                    DropdownMenuItem<FileSortField>(
                      value: field,
                      child: Text(field.label),
                    ),
                ],
                onChanged: (field) {
                  if (field != null) {
                    controller.setSortField(field);
                  }
                },
              ),
              IconButton(
                onPressed: controller.toggleSortDirection,
                tooltip: controller.activeSortDirection ==
                        SortDirection.descending
                    ? 'Descending (click to reverse)'
                    : 'Ascending (click to reverse)',
                icon: Icon(
                  controller.activeSortDirection == SortDirection.descending
                      ? Icons.arrow_downward
                      : Icons.arrow_upward,
                ),
              ),
              if (isForgotten)
                _DropdownFilter<ForgottenPeriod>(
                  label: 'Not used for',
                  value: controller.forgottenPeriod,
                  items: <DropdownMenuItem<ForgottenPeriod>>[
                    for (final period in ForgottenPeriod.values)
                      DropdownMenuItem<ForgottenPeriod>(
                        value: period,
                        child: Text(period.label),
                      ),
                  ],
                  onChanged: (period) {
                    if (period != null) {
                      controller.setForgottenPeriod(period);
                    }
                  },
                ),
            ],
          ),
          if (isForgotten) ...[
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xs,
              children: [
                for (final mode in ForgottenFilterMode.values)
                  ChoiceChip(
                    label: Text(mode.label),
                    selected: controller.forgottenFilterMode == mode,
                    onSelected: (_) => controller.setForgottenFilterMode(mode),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSelectionStrip(
    ThemeData theme,
    ColorScheme colorScheme,
    int visibleCount,
  ) {
    return Row(
      children: [
        Text(
          '$visibleCount files shown',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const Spacer(),
        if (visibleCount > 0)
          TextButton(
            onPressed: controller.selectAllVisible,
            child: const Text('Select all visible'),
          ),
        if (controller.selectedCount > 0)
          TextButton(
            onPressed: controller.clearSelection,
            child: const Text('Clear selection'),
          ),
      ],
    );
  }

  Widget _buildMainContent(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
    List<ScannedFileItem> visibleFiles,
    ScannedFileItem? inspected,
    bool isForgotten,
  ) {
    if (controller.isScanning && controller.scanResult == null) {
      return const AppCard(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: AppSpacing.md),
              Text('Scanning files in background...'),
            ],
          ),
        ),
      );
    }

    if (controller.scanResult == null) {
      return const AppCard(
        child: EmptyState(
          icon: Icons.folder_copy_outlined,
          title: 'Ready to scan files',
          description:
              'Scan your folder to inspect largest files or forgotten items. Nothing is removed automatically.',
        ),
      );
    }

    if (visibleFiles.isEmpty) {
      return AppCard(
        child: EmptyState(
          icon: isForgotten
              ? Icons.history_toggle_off_outlined
              : Icons.insert_drive_file_outlined,
          title: isForgotten
              ? 'No forgotten files match this filter'
              : 'No files match this filter',
          description: isForgotten
              ? 'Try a shorter inactivity period or reset the type/folder filters.'
              : 'Try clearing the type or folder filter.',
        ),
      );
    }

    final scaledItemExtent =
        MediaQuery.textScalerOf(context).scale(64).clamp(64.0, 144.0);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Card(
            clipBehavior: Clip.antiAlias,
            child: ListView.builder(
              itemCount: visibleFiles.length,
              itemExtent: scaledItemExtent,
              itemBuilder: (context, index) {
                final item = visibleFiles[index];
                final isSelected = controller.isSelected(item.path);
                final isInspected = inspected?.path == item.path;
                return _FileListRow(
                  item: item,
                  isSelected: isSelected,
                  isInspected: isInspected,
                  showForgottenBadge: isForgotten,
                  onToggleSelected: (selected) =>
                      controller.toggleSelection(item.path, selected),
                  onInspect: () => controller.inspectItem(item),
                  onShowInFolder: () => controller.showInFolder(item.path),
                );
              },
            ),
          ),
        ),
        if (inspected != null) ...[
          const SizedBox(width: AppSpacing.md),
          SizedBox(
            width: 300,
            child: FilePreviewPanel(
              item: inspected,
              previewData: controller.previewData,
              isLoading: controller.isLoadingPreview,
              onShowInFolder: () => controller.showInFolder(inspected.path),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildBottomActionBar(BuildContext context, ThemeData theme) {
    final selectedCount = controller.selectedCount;
    final selectedBytes = controller.selectedBytes;
    final isMoving = controller.isMovingToTrash;

    return AppCard(
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  selectedCount == 0
                      ? 'No files selected'
                      : '$selectedCount ${selectedCount == 1 ? 'file' : 'files'} selected · ${ByteFormatter.format(selectedBytes)}',
                  style: theme.textTheme.titleSmall,
                ),
                Text(
                  'Selected files are moved to Safe Trash after confirmation. Nothing is deleted permanently.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          PrimaryButton(
            label: isMoving ? 'Moving to Safe Trash...' : 'Send to Safe Trash',
            icon: Icons.delete_outline,
            onPressed: (selectedCount == 0 || isMoving)
                ? null
                : () => _confirmAndMoveToSafeTrash(context),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmAndMoveToSafeTrash(BuildContext context) async {
    final items = controller.selectedItems;
    if (items.isEmpty) {
      return;
    }
    final totalBytes = controller.selectedBytes;
    final previewSample = items.take(5).toList(growable: false);
    final remainingCount = items.length - previewSample.length;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Move selected files to Safe Trash?'),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${items.length} ${items.length == 1 ? 'file' : 'files'} '
                  '(${ByteFormatter.format(totalBytes)}) will be moved to Safe Trash. '
                  'You can restore them anytime with Undo.',
                ),
                const SizedBox(height: AppSpacing.sm),
                for (final item in previewSample)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      '• ${item.name} (${ByteFormatter.format(item.sizeBytes)})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                if (remainingCount > 0)
                  Text('...and $remainingCount more'),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Move to Safe Trash'),
            ),
          ],
        );
      },
    );

    if (confirmed == true) {
      await controller.moveSelectedToSafeTrash();
    }
  }
}

class _DropdownFilter<T> extends StatelessWidget {
  const _DropdownFilter({
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
    this.maxWidth,
  });

  final String label;
  final T value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?> onChanged;
  final double? maxWidth;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dropdown = DropdownButton<T>(
      value: value,
      isDense: true,
      isExpanded: maxWidth != null,
      underline: const SizedBox.shrink(),
      items: items,
      onChanged: onChanged,
    );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '$label: ',
          style: theme.textTheme.labelMedium,
        ),
        if (maxWidth != null)
          SizedBox(
            width: maxWidth,
            child: dropdown,
          )
        else
          dropdown,
      ],
    );
  }
}

class _FileListRow extends StatelessWidget {
  const _FileListRow({
    required this.item,
    required this.isSelected,
    required this.isInspected,
    required this.showForgottenBadge,
    required this.onToggleSelected,
    required this.onInspect,
    required this.onShowInFolder,
  });

  final ScannedFileItem item;
  final bool isSelected;
  final bool isInspected;
  final bool showForgottenBadge;
  final ValueChanged<bool> onToggleSelected;
  final VoidCallback onInspect;
  final VoidCallback onShowInFolder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Material(
      color: isInspected
          ? colorScheme.primaryContainer.withValues(alpha: 0.28)
          : Colors.transparent,
      child: InkWell(
        onTap: onInspect,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
          child: Row(
            children: [
              Checkbox(
                value: isSelected,
                onChanged: (value) => onToggleSelected(value ?? false),
              ),
              Icon(
                _categoryIcon(item.category),
                size: 20,
                color: colorScheme.primary,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            item.name,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (showForgottenBadge &&
                            item.isUsedInstallerOrArchive) ...[
                          const SizedBox(width: AppSpacing.xs),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: colorScheme.secondaryContainer,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              item.isInstaller
                                  ? 'Used installer'
                                  : 'Used archive',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colorScheme.onSecondaryContainer,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    Text(
                      item.folder,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    ByteFormatter.format(item.sizeBytes),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    _formatDate(item.lastActivityAt),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(width: AppSpacing.xs),
              IconButton(
                onPressed: onShowInFolder,
                tooltip: 'Show in folder',
                icon: const Icon(Icons.folder_open_outlined, size: 20),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static IconData _categoryIcon(StorageCategory category) {
    return switch (category) {
      StorageCategory.images => Icons.image_outlined,
      StorageCategory.videos => Icons.videocam_outlined,
      StorageCategory.audio => Icons.audiotrack_outlined,
      StorageCategory.documents => Icons.description_outlined,
      StorageCategory.archives => Icons.folder_zip_outlined,
      StorageCategory.appsAndCaches => Icons.inventory_2_outlined,
      StorageCategory.other => Icons.insert_drive_file_outlined,
    };
  }

  static String _formatDate(DateTime date) {
    final local = date.toLocal();
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    return '${local.year}-$month-$day';
  }
}
