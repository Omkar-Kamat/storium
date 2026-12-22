import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../../media_review/ui/swipe_media_player.dart';
import '../domain/file_inbox_models.dart';
import '../domain/inbox_swipe_review_models.dart';
import 'inbox_media_player_view.dart';
import 'inbox_swipe_review_controller.dart';

/// Result returned from [InboxFullPreviewDialog] if the user picks a quick
/// action inside the preview.
enum InboxPreviewAction {
  /// Stage the previewed item in the Review Tray.
  remove,

  /// Keep the previewed item in place.
  keep,
}

/// Full-size preview modal for any [FileInboxItem].
class InboxFullPreviewDialog extends StatefulWidget {
  /// Creates an [InboxFullPreviewDialog].
  const InboxFullPreviewDialog({
    required this.item,
    required this.controller,
    this.playerFactory = defaultSwipeMediaPlayerFactory,
    this.showDecisionButtons = true,
    super.key,
  });

  /// File to preview at full size.
  final FileInboxItem item;

  /// Controller used to load full-resolution bytes / text snippets.
  final InboxSwipeReviewController controller;

  /// Factory for video/audio playback widgets.
  final SwipeMediaPlayerFactory playerFactory;

  /// Whether to show `Remove` and `Keep` quick buttons at the bottom.
  final bool showDecisionButtons;

  @override
  State<InboxFullPreviewDialog> createState() => _InboxFullPreviewDialogState();
}

class _InboxFullPreviewDialogState extends State<InboxFullPreviewDialog> {
  late final Future<InboxFullPreviewData> _previewFuture;

  @override
  void initState() {
    super.initState();
    _previewFuture = widget.controller.loadFullPreview(widget.item);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final item = widget.item;

    return Dialog(
      insetPadding: const EdgeInsets.all(AppSpacing.xl),
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: 980,
          maxHeight: 740,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.md,
                AppSpacing.md,
                AppSpacing.md,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          '${item.kind.label} · ${ByteFormatter.format(item.sizeBytes)} · ${item.sourceFolderLabel}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Show in folder',
                    icon: const Icon(Icons.folder_open_outlined),
                    onPressed: () => widget.controller.openInFolder(item),
                  ),
                  IconButton(
                    tooltip: 'Close (Esc)',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: Container(
                color: colorScheme.surfaceContainerLowest,
                child: _buildBody(context, theme, colorScheme),
              ),
            ),
            if (widget.showDecisionButtons) ...[
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => Navigator.of(
                        context,
                      ).pop(InboxPreviewAction.remove),
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        color: colorScheme.error,
                        size: 18,
                      ),
                      label: Text(
                        'Remove',
                        style: TextStyle(color: colorScheme.error),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    FilledButton.icon(
                      onPressed: () => Navigator.of(
                        context,
                      ).pop(InboxPreviewAction.keep),
                      icon: const Icon(Icons.check_rounded, size: 18),
                      label: const Text('Keep'),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    final item = widget.item;
    if (item.kind == FileInboxKind.video || item.kind == FileInboxKind.audio) {
      return InboxMediaPlayerView(
        item: item,
        playerFactory: widget.playerFactory,
        coverArtBytes: widget.controller.cachedPreviewFor(item.path),
        startMuted: false,
      );
    }

    return FutureBuilder<InboxFullPreviewData>(
      future: _previewFuture,
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          final cached = widget.controller.cachedPreviewFor(item.path);
          if (item.kind == FileInboxKind.photo &&
              cached != null &&
              cached.isNotEmpty) {
            return Center(
              child: InteractiveViewer(
                minScale: 0.5,
                maxScale: 5.0,
                child: Image.memory(cached, fit: BoxFit.contain),
              ),
            );
          }
          return const Center(child: CircularProgressIndicator());
        }

        final data = snapshot.data!;
        if (data.errorMessage != null) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Text(
                data.errorMessage!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
            ),
          );
        }

        if (data.imageBytes != null && data.imageBytes!.isNotEmpty) {
          return Center(
            child: InteractiveViewer(
              minScale: 0.5,
              maxScale: 6.0,
              child: Image.memory(data.imageBytes!, fit: BoxFit.contain),
            ),
          );
        }

        if (data.textPreview != null && data.textPreview!.isNotEmpty) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  child: SelectableText(
                    data.textPreview!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontFamily: 'monospace',
                      height: 1.45,
                    ),
                  ),
                ),
              ),
              if (data.isTruncated)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    0,
                    AppSpacing.lg,
                    AppSpacing.sm,
                  ),
                  child: Text(
                    'Preview truncated to first 16 KB.',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          );
        }

        return Center(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.insert_drive_file_outlined,
                  size: 56,
                  color: colorScheme.onSurfaceVariant,
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  item.name,
                  style: theme.textTheme.titleMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  '${item.kind.label} · ${ByteFormatter.format(item.sizeBytes)}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  item.folder,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
