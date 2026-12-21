import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../domain/media_models.dart';
import 'media_library_controller.dart';

/// Detail dialog inspecting a [MediaItem] and generating short video preview
/// clips on demand.
class MediaDetailDialog extends StatelessWidget {
  /// Creates a [MediaDetailDialog].
  const MediaDetailDialog({
    required this.item,
    required this.controller,
    super.key,
  });

  /// Media item to inspect.
  final MediaItem item;

  /// Controller providing cached thumbnails and preview clip generation.
  final MediaLibraryController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return AlertDialog(
      title: Text(
        item.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      content: SizedBox(
        width: 480,
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final thumbBytes = controller.thumbnailBytesFor(item);
            final previewPath = controller.previewClipPathFor(item);
            final isGeneratingPreview =
                controller.isGeneratingPreviewClip(item.path);

            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  height: 200,
                  width: double.infinity,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: thumbBytes != null && thumbBytes.isNotEmpty
                      ? Image.memory(
                          thumbBytes,
                          fit: BoxFit.contain,
                          gaplessPlayback: true,
                        )
                      : Center(
                          child: Icon(
                            item.type == MediaType.audio
                                ? Icons.graphic_eq_rounded
                                : Icons.perm_media_outlined,
                            size: 56,
                            color: colorScheme.primary,
                          ),
                        ),
                ),
                const SizedBox(height: AppSpacing.md),
                _MetaRow(label: 'Type', value: item.type.singularLabel),
                _MetaRow(
                  label: 'Size',
                  value: ByteFormatter.format(item.sizeBytes),
                ),
                _MetaRow(
                  label: 'Date',
                  value: _formatDate(item.dateTaken.toLocal()),
                ),
                if (item.dimensionsLabel != null)
                  _MetaRow(label: 'Dimensions', value: item.dimensionsLabel!),
                if (item.durationLabel != null)
                  _MetaRow(label: 'Duration', value: item.durationLabel!),
                _MetaRow(label: 'Folder', value: item.folder),
                if (item.type == MediaType.video) ...[
                  const SizedBox(height: AppSpacing.md),
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.sm,
                    children: [
                      FilledButton.icon(
                        onPressed: isGeneratingPreview
                            ? null
                            : () => controller.generatePreviewClip(item),
                        icon: isGeneratingPreview
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.movie_creation_outlined),
                        label: Text(
                          previewPath != null
                              ? 'Preview Clip Ready'
                              : isGeneratingPreview
                                  ? 'Generating Preview...'
                                  : 'Generate Preview Clip',
                        ),
                      ),
                      if (previewPath != null)
                        OutlinedButton.icon(
                          onPressed: () =>
                              controller.openInSystemViewer(previewPath),
                          icon: const Icon(Icons.play_arrow_outlined),
                          label: const Text('Play Clip'),
                        ),
                    ],
                  ),
                ],
              ],
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => controller.openInSystemViewer(item.path),
          child: const Text('Open Original'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }

  String _formatDate(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$y-$m-$d $hh:$mm';
  }
}

class _MetaRow extends StatelessWidget {
  const _MetaRow({
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}
