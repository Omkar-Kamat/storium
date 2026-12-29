import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../domain/storage_explorer_models.dart';

/// Compact side inspector showing file metadata, inline preview, and quick actions.
class ExplorerPreviewPanel extends StatelessWidget {
  /// Creates an [ExplorerPreviewPanel].
  const ExplorerPreviewPanel({
    required this.entry,
    required this.previewData,
    required this.isLoading,
    required this.onQuickLook,
    required this.onShowInFolder,
    required this.onProtect,
    required this.onMoveToRecovery,
    this.scopeTotalBytes = 0,
    this.onOpenFolder,
    this.onSendToSwipeReview,
    this.onSendToFileInbox,
    this.onSendToSmartCleanup,
    super.key,
  });

  /// File or folder currently selected in the explorer or treemap.
  final ExplorerEntry entry;

  /// Loaded preview payload, if available.
  final ExplorerPreviewData? previewData;

  /// Whether the preview is currently loading.
  final bool isLoading;

  /// Total bytes in the current scope for share-of-parent calculation.
  final int scopeTotalBytes;

  /// Opens the larger Quick Look modal.
  final VoidCallback onQuickLook;

  /// Drills down into [entry] when it is a folder.
  final VoidCallback? onOpenFolder;

  /// Sends the selected file or folder to Swipe Review.
  final VoidCallback? onSendToSwipeReview;

  /// Sends the selected file or folder to File Inbox.
  final VoidCallback? onSendToFileInbox;

  /// Opens Smart Cleanup for review.
  final VoidCallback? onSendToSmartCleanup;

  /// Opens the containing folder in the system file manager.
  final VoidCallback onShowInFolder;

  /// Adds or removes protection on this entry.
  final VoidCallback? onProtect;

  /// Moves this entry to Recovery (after confirmation).
  final VoidCallback? onMoveToRecovery;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isCompact = constraints.maxHeight < 340;
            final previewWidget = ExplorerPreviewBody(
              entry: entry,
              previewData: previewData,
              isLoading: isLoading,
            );
            final children = <Widget>[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      entry.name,
                      style: theme.textTheme.titleMedium,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (!entry.isFolder)
                    IconButton(
                      onPressed: onQuickLook,
                      tooltip: 'Quick Look (Space)',
                      icon: const Icon(Icons.visibility_outlined, size: 18),
                    )
                  else if (onOpenFolder != null)
                    IconButton(
                      onPressed: onOpenFolder,
                      tooltip: 'Open folder',
                      icon: const Icon(Icons.subdirectory_arrow_right, size: 18),
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                entry.isFolder
                    ? '${ByteFormatter.format(entry.sizeBytes)} · ${entry.fileCount} files · ${entry.category.label}'
                    : '${ByteFormatter.format(entry.sizeBytes)} · ${entry.category.label}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (scopeTotalBytes > 0) ...[
                const SizedBox(height: 2),
                Text(
                  '${(entry.sizeBytes / scopeTotalBytes * 100).toStringAsFixed(1)}% of current view',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              if (entry.isProtected) ...[
                const SizedBox(height: AppSpacing.xs),
                Row(
                  children: [
                    Icon(
                      Icons.shield_outlined,
                      size: 14,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Text(
                      entry.isSystemProtected
                          ? 'System protected'
                          : 'Protected location',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colorScheme.primary,
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: AppSpacing.sm),
              if (isCompact)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 110),
                  child: previewWidget,
                )
              else
                Expanded(child: previewWidget),
              const SizedBox(height: AppSpacing.sm),
              const Divider(height: 1),
              const SizedBox(height: AppSpacing.sm),
              _MetadataRow(label: 'Folder', value: entry.parentPath),
              const SizedBox(height: AppSpacing.xs),
              _MetadataRow(
                label: 'Modified',
                value: _formatDate(entry.modifiedAt),
              ),
              if (entry.isFolder) ...[
                const SizedBox(height: AppSpacing.xs),
                _MetadataRow(label: 'Items', value: '${entry.fileCount} files'),
              ] else if (entry.extension.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.xs),
                _MetadataRow(label: 'Type', value: '.${entry.extension}'),
              ],
              const SizedBox(height: AppSpacing.sm),
              if (onSendToSwipeReview != null ||
                  onSendToFileInbox != null ||
                  onSendToSmartCleanup != null) ...[
                Row(
                  children: [
                    if (onSendToSwipeReview != null)
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: onSendToSwipeReview,
                          icon: const Icon(Icons.swipe_outlined, size: 16),
                          label: const Text('Swipe Review'),
                        ),
                      ),
                    if (onSendToSwipeReview != null &&
                        onSendToFileInbox != null)
                      const SizedBox(width: AppSpacing.xs),
                    if (onSendToFileInbox != null)
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: onSendToFileInbox,
                          icon: const Icon(Icons.inbox_outlined, size: 16),
                          label: const Text('File Inbox'),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
              ],
              Row(
                children: [
                  if (entry.isFolder && onOpenFolder != null) ...[
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: onOpenFolder,
                        icon: const Icon(Icons.folder_outlined, size: 16),
                        label: const Text('Open folder'),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                  ],
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: onShowInFolder,
                      icon: const Icon(Icons.folder_open_outlined, size: 16),
                      label: const Text('Show in folder'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              Row(
                children: [
                  if (onProtect != null)
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: onProtect,
                        icon: Icon(
                          entry.isProtected
                              ? Icons.shield
                              : Icons.shield_outlined,
                          size: 16,
                        ),
                        label: Text(entry.isProtected ? 'Unprotect' : 'Protect'),
                      ),
                    ),
                  if (onProtect != null && onMoveToRecovery != null)
                    const SizedBox(width: AppSpacing.xs),
                  if (onMoveToRecovery != null)
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: onMoveToRecovery,
                        icon: const Icon(Icons.delete_outline, size: 16),
                        label: const Text('Recovery'),
                      ),
                    ),
                ],
              ),
            ];
            if (isCompact) {
              return SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: children,
                ),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: children,
            );
          },
        ),
      ),
    );
  }
}

/// Modal Quick Look dialog triggered by pressing `Space` on a selected file.
class QuickLookDialog extends StatelessWidget {
  /// Creates a [QuickLookDialog].
  const QuickLookDialog({
    required this.entry,
    required this.previewData,
    required this.isLoading,
    required this.onShowInFolder,
    required this.onProtect,
    required this.onMoveToRecovery,
    required this.onClose,
    super.key,
  });

  /// File being previewed.
  final ExplorerEntry entry;

  /// Loaded preview payload.
  final ExplorerPreviewData? previewData;

  /// Whether the preview is still loading.
  final bool isLoading;

  /// Opens the containing folder.
  final VoidCallback onShowInFolder;

  /// Toggles protected-location status.
  final VoidCallback? onProtect;

  /// Moves the file to Recovery.
  final VoidCallback? onMoveToRecovery;

  /// Closes the Quick Look dialog.
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: 720,
          maxHeight: 560,
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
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
                          entry.name,
                          style: theme.textTheme.titleLarge,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${ByteFormatter.format(entry.sizeBytes)} · '
                          '${entry.category.label} · '
                          'Modified ${_formatDate(entry.modifiedAt)}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: onClose,
                    tooltip: 'Close (Space / Esc)',
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              Expanded(
                child: ExplorerPreviewBody(
                  entry: entry,
                  previewData: previewData,
                  isLoading: isLoading,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      entry.parentPath,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  OutlinedButton.icon(
                    onPressed: onShowInFolder,
                    icon: const Icon(Icons.folder_open_outlined, size: 16),
                    label: const Text('Show in folder'),
                  ),
                  if (onProtect != null) ...[
                    const SizedBox(width: AppSpacing.xs),
                    OutlinedButton.icon(
                      onPressed: onProtect,
                      icon: Icon(
                        entry.isProtected
                            ? Icons.shield
                            : Icons.shield_outlined,
                        size: 16,
                      ),
                      label: Text(entry.isProtected ? 'Unprotect' : 'Protect'),
                    ),
                  ],
                  if (onMoveToRecovery != null) ...[
                    const SizedBox(width: AppSpacing.xs),
                    FilledButton.icon(
                      onPressed: onMoveToRecovery,
                      icon: const Icon(Icons.delete_outline, size: 16),
                      label: const Text('Move to Recovery'),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shared image/text/fallback preview body used by [ExplorerPreviewPanel] and [QuickLookDialog].
class ExplorerPreviewBody extends StatelessWidget {
  /// Creates an [ExplorerPreviewBody].
  const ExplorerPreviewBody({
    required this.entry,
    required this.previewData,
    required this.isLoading,
    super.key,
  });

  /// File being previewed.
  final ExplorerEntry entry;

  /// Loaded preview payload.
  final ExplorerPreviewData? previewData;

  /// Whether preview bytes are loading.
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    final preview = previewData;
    if (preview != null && preview.errorMessage != null) {
      return _PreviewPlaceholder(
        icon: Icons.info_outline,
        message: preview.errorMessage!,
      );
    }

    if (preview != null &&
        preview.kind == ExplorerPreviewKind.image &&
        preview.imageBytes != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
        child: Container(
          width: double.infinity,
          color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
          child: Image.memory(
            preview.imageBytes!,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => const _PreviewPlaceholder(
              icon: Icons.broken_image_outlined,
              message: 'Could not decode image preview.',
            ),
          ),
        ),
      );
    }

    if (preview != null &&
        preview.kind == ExplorerPreviewKind.text &&
        preview.textSnippet != null) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppSpacing.sm),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
        ),
        child: SingleChildScrollView(
          child: SelectableText(
            preview.textSnippet!.isEmpty
                ? '(Empty text file)'
                : preview.textSnippet!,
            style: theme.textTheme.bodySmall?.copyWith(
              fontFamily: 'monospace',
              height: 1.4,
            ),
          ),
        ),
      );
    }

    return _PreviewPlaceholder(
      icon: Icons.insert_drive_file_outlined,
      message: entry.extension.isEmpty
          ? 'No inline preview for this file type.'
          : 'No inline preview for .${entry.extension} files.',
    );
  }
}

class _PreviewPlaceholder extends StatelessWidget {
  const _PreviewPlaceholder({
    required this.icon,
    required this.message,
  });

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 32, color: colorScheme.onSurfaceVariant),
          const SizedBox(height: AppSpacing.xs),
          Text(
            message,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _MetadataRow extends StatelessWidget {
  const _MetadataRow({
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 72,
          child: Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: theme.textTheme.bodySmall,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

String _formatDate(DateTime dateTime) {
  final local = dateTime.toLocal();
  final y = local.year.toString().padLeft(4, '0');
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}
