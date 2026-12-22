import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';

import '../domain/cleanup_models.dart';

/// Result card displayed after cleaning or running a dry-run simulation,
/// showing space recovered and an Undo button when files were moved.
class CleanupResultCard extends StatelessWidget {
  /// Creates a [CleanupResultCard].
  const CleanupResultCard({
    required this.result,
    required this.undoResult,
    required this.isUndoing,
    required this.onUndo,
    super.key,
  });

  /// Completed cleanup or dry-run result.
  final CleanupExecutionResult result;

  /// Optional result if the user already clicked Undo.
  final CleanupUndoResult? undoResult;

  /// Whether an Undo restore is currently in progress.
  final bool isUndoing;

  /// Callback triggered by the Undo button.
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final canUndo =
        !result.isDryRun && !result.undone && result.movedEntries.isNotEmpty;

    final String title;
    final String subtitle;
    final IconData icon;

    if (result.undone && undoResult != null) {
      icon = Icons.restore_outlined;
      title = 'Cleanup undone';
      subtitle =
          'Restored ${undoResult!.restoredCount} ${undoResult!.restoredCount == 1 ? 'file' : 'files'} (${ByteFormatter.format(undoResult!.restoredBytes)}) back to their original locations.';
    } else if (result.isDryRun) {
      icon = Icons.science_outlined;
      title =
          'Preview complete: ${ByteFormatter.format(result.recoveredBytes)} would move to Recovery';
      subtitle =
          '${result.cleanedItemCount} ${result.cleanedItemCount == 1 ? 'file' : 'files'} would be moved to Recovery. No files were modified.';
    } else {
      icon = Icons.check_circle_outline;
      title =
          'Moved to Recovery (still on disk): ${ByteFormatter.format(result.recoveredBytes)}';
      subtitle =
          'Moved ${result.cleanedItemCount} ${result.cleanedItemCount == 1 ? 'file' : 'files'} to Recovery. You can restore them anytime or click Undo.';
    }

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: colorScheme.primary, size: 24),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.titleMedium),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (canUndo) ...[
                const SizedBox(width: AppSpacing.md),
                OutlinedButton.icon(
                  onPressed: isUndoing ? null : onUndo,
                  icon: isUndoing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.undo_outlined),
                  label: Text(isUndoing ? 'Undoing...' : 'Undo'),
                ),
              ],
            ],
          ),
          if (result.failures.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              '${result.failures.length} ${result.failures.length == 1 ? 'item' : 'items'} could not be moved.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.error,
              ),
            ),
          ],
          if (undoResult != null && undoResult!.failures.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              '${undoResult!.failures.length} ${undoResult!.failures.length == 1 ? 'item' : 'items'} could not be restored.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.error,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
