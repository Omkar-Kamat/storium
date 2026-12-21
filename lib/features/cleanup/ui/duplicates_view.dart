import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';

import '../domain/duplicate_models.dart';
import 'cleanup_result_card.dart';
import 'duplicate_controller.dart';
import 'duplicate_group_card.dart';

/// Two-stage Duplicates & Similar Photos review view on the Cleanup screen.
class DuplicatesView extends StatelessWidget {
  /// Creates a [DuplicatesView].
  const DuplicatesView({
    required this.controller,
    super.key,
  });

  /// Controller managing duplicate scanning, similarity slider, and Safe Trash.
  final DuplicateController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final groups = controller.visibleGroups;
    final scanResult = controller.scanResult;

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
        if (controller.lastResult != null) ...[
          CleanupResultCard(
            result: controller.lastResult!,
            undoResult: controller.lastUndoResult,
            isUndoing: controller.isUndoing,
            onUndo: controller.undoLastMove,
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        _buildControlsCard(context, theme, scanResult),
        const SizedBox(height: AppSpacing.md),
        Expanded(
          child: controller.isScanning && scanResult == null
              ? const Center(child: CircularProgressIndicator())
              : groups.isEmpty
                  ? EmptyState(
                      icon: Icons.compare_outlined,
                      title: 'No duplicates found',
                      description: scanResult == null
                          ? 'Run a scan to compare files by size, fingerprint, and photo similarity.'
                          : 'No ${controller.filter.label.toLowerCase()} matched at ${controller.similarityPercent}% similarity.',
                    )
                  : ListView.separated(
                      itemCount: groups.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(height: AppSpacing.md),
                      itemBuilder: (context, index) => DuplicateGroupCard(
                        group: groups[index],
                        controller: controller,
                      ),
                    ),
        ),
      ],
    );
  }

  Widget _buildControlsCard(
    BuildContext context,
    ThemeData theme,
    DuplicateScanResult? scanResult,
  ) {
    final removalCount = controller.selectedRemovalCount;
    final removalBytes = controller.selectedRemovalBytes;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final filter in DuplicateFilter.values)
                ChoiceChip(
                  label: Text(filter.label),
                  selected: controller.filter == filter,
                  onSelected: (_) => controller.setFilter(filter),
                ),
              const SizedBox(width: AppSpacing.md),
              if (scanResult != null)
                Text(
                  '${controller.exactGroups.length} exact • '
                  '${controller.similarGroups.length} similar photo groups '
                  '(${scanResult.scannedFilesCount} files, '
                  '${scanResult.scannedPhotosCount} photos)',
                  style: theme.textTheme.bodySmall,
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.md,
            runSpacing: AppSpacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Photo similarity: ${controller.similarityPercent}%',
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  SizedBox(
                    width: 220,
                    child: Slider(
                      value: controller.similarityPercent.toDouble(),
                      min: 75,
                      max: 98,
                      divisions: 23,
                      label: '${controller.similarityPercent}%',
                      onChanged: controller.isScanning
                          ? null
                          : (value) =>
                              controller.setSimilarityPercent(value.round()),
                    ),
                  ),
                ],
              ),
              PrimaryButton(
                label: controller.isMoving
                    ? 'Moving to Safe Trash...'
                    : 'Move $removalCount to Safe Trash (${ByteFormatter.format(removalBytes)})',
                icon: Icons.delete_outline,
                onPressed: (removalCount == 0 || controller.isMoving)
                    ? null
                    : () => _confirmAndMove(
                          context,
                          removalCount,
                          removalBytes,
                        ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _confirmAndMove(
    BuildContext context,
    int count,
    int bytes,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Move duplicate copies to Safe Trash?'),
        content: Text(
          'Move $count selected duplicate copies (${ByteFormatter.format(bytes)}) '
          'to Safe Trash? Your chosen Keep copies will remain untouched, and '
          'everything moved can be restored with Undo.',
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
      ),
    );

    if (confirmed == true) {
      await controller.moveSelectedToSafeTrash();
    }
  }
}
