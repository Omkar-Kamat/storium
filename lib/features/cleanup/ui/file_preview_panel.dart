import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../domain/file_finder_models.dart';

/// Compact side inspector showing file metadata, inline preview (when
/// supported), and a one-click "Show in folder" action.
class FilePreviewPanel extends StatelessWidget {
  /// Creates a [FilePreviewPanel].
  const FilePreviewPanel({
    required this.item,
    required this.previewData,
    required this.isLoading,
    required this.onShowInFolder,
    super.key,
  });

  /// File currently being inspected.
  final ScannedFileItem item;

  /// Loaded preview payload, if available.
  final FilePreviewData? previewData;

  /// Whether the preview is currently loading.
  final bool isLoading;

  /// Callback invoked when the user clicks "Show in folder".
  final VoidCallback onShowInFolder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  item.name,
                  style: theme.textTheme.titleMedium,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                onPressed: onShowInFolder,
                tooltip: 'Show in folder',
                icon: const Icon(Icons.folder_open_outlined),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            '${ByteFormatter.format(item.sizeBytes)} · ${item.category.label}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Expanded(
            child: _buildPreviewContent(theme, colorScheme),
          ),
          const SizedBox(height: AppSpacing.sm),
          const Divider(height: 1),
          const SizedBox(height: AppSpacing.sm),
          _MetadataRow(label: 'Folder', value: item.folder),
          const SizedBox(height: AppSpacing.xs),
          _MetadataRow(
            label: 'Modified',
            value: _formatDate(item.modifiedAt),
          ),
          if (item.accessedAt != null) ...[
            const SizedBox(height: AppSpacing.xs),
            _MetadataRow(
              label: 'Last opened',
              value: _formatDate(item.accessedAt!),
            ),
          ],
          if (item.isUsedInstallerOrArchive) ...[
            const SizedBox(height: AppSpacing.sm),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm,
                vertical: AppSpacing.xs,
              ),
              decoration: BoxDecoration(
                color: colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                item.isInstaller
                    ? 'Installer appears already used'
                    : 'Archive appears already extracted/used',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colorScheme.onSecondaryContainer,
                ),
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.sm),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: onShowInFolder,
              icon: const Icon(Icons.folder_open_outlined, size: 18),
              label: const Text('Show in folder'),
            ),
          ),
        ],
      ),
    ),
    );
  }

  Widget _buildPreviewContent(ThemeData theme, ColorScheme colorScheme) {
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
        preview.kind == FilePreviewKind.image &&
        preview.imageBytes != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: double.infinity,
          color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
          child: Image.memory(
            preview.imageBytes!,
            fit: BoxFit.contain,
            errorBuilder: (context, error, stackTrace) =>
                const _PreviewPlaceholder(
              icon: Icons.broken_image_outlined,
              message: 'Could not decode image preview.',
            ),
          ),
        ),
      );
    }

    if (preview != null &&
        preview.kind == FilePreviewKind.text &&
        preview.textSnippet != null) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(AppSpacing.sm),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(8),
        ),
        child: SingleChildScrollView(
          child: SelectableText(
            preview.textSnippet!,
            style: theme.textTheme.bodySmall?.copyWith(
              fontFamily: 'monospace',
              height: 1.4,
            ),
          ),
        ),
      );
    }

    return const _PreviewPlaceholder(
      icon: Icons.insert_drive_file_outlined,
      message: 'Preview not available for this file type.',
    );
  }

  static String _formatDate(DateTime date) {
    final local = date.toLocal();
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    return '${local.year}-$month-$day';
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
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 32, color: colorScheme.onSurfaceVariant),
          const SizedBox(height: AppSpacing.sm),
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
          width: 78,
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
