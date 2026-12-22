import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../../media_review/ui/swipe_media_player.dart';
import '../domain/file_inbox_models.dart';
import 'inbox_media_player_view.dart';

/// Single-file review card for [FileInboxItem] supporting photos, videos,
/// audio, documents, archives, drag-to-folder, and swipe stamps.
class InboxSwipeCardView extends StatelessWidget {
  /// Creates an [InboxSwipeCardView].
  const InboxSwipeCardView({
    required this.item,
    required this.previewBytes,
    required this.dragOffset,
    required this.isTopCard,
    this.onOpenFullPreview,
    this.playerFactory = defaultSwipeMediaPlayerFactory,
    super.key,
  });

  /// File represented by this card.
  final FileInboxItem item;

  /// Cached thumbnail/preview bytes, if available.
  final Uint8List? previewBytes;

  /// Active drag offset used to render `REMOVE` / `KEEP` / `LATER` stamps.
  final Offset dragOffset;

  /// Whether this is the active front card in the stack.
  final bool isTopCard;

  /// Optional callback to open the full-size preview modal.
  final VoidCallback? onOpenFullPreview;

  /// Factory creating [SwipeMediaPlayer] instances for video/audio items.
  final SwipeMediaPlayerFactory playerFactory;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      elevation: isTopCard ? 4 : 1,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Container(
                  color: colorScheme.surfaceContainerLowest,
                  child: _buildMediaArea(context, theme, colorScheme),
                ),
              ),
              const Divider(height: 1),
              _buildFooter(context, theme, colorScheme),
            ],
          ),
          if (isTopCard) _buildStampOverlay(colorScheme),
        ],
      ),
    );
  }

  Widget _buildMediaArea(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    if (isTopCard &&
        (item.kind == FileInboxKind.video || item.kind == FileInboxKind.audio)) {
      return InboxMediaPlayerView(
        item: item,
        playerFactory: playerFactory,
        coverArtBytes: previewBytes,
      );
    }

    if (previewBytes != null && previewBytes!.isNotEmpty) {
      return Image.memory(
        previewBytes!,
        fit: BoxFit.contain,
        gaplessPlayback: true,
      );
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 84,
              height: 84,
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Icon(
                _iconForKind(item.kind),
                size: 42,
                color: colorScheme.primary,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              item.kind.label,
              style: theme.textTheme.labelLarge?.copyWith(
                color: colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              item.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFooter(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      color: colorScheme.surface,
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
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${item.kind.label} · ${ByteFormatter.format(item.sizeBytes)} · ${item.sourceFolderLabel}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (isTopCard) ...[
            const SizedBox(width: AppSpacing.sm),
            Draggable<List<FileInboxItem>>(
              data: <FileInboxItem>[item],
              feedback: Material(
                elevation: 6,
                borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: AppSpacing.sm,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _iconForKind(item.kind),
                        size: 16,
                        color: colorScheme.onPrimaryContainer,
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      Text(
                        item.name,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colorScheme.onPrimaryContainer,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              child: Chip(
                avatar: Icon(
                  Icons.drag_indicator_rounded,
                  size: 16,
                  color: colorScheme.primary,
                ),
                label: const Text('Drag to folder'),
                visualDensity: VisualDensity.compact,
              ),
            ),
            if (onOpenFullPreview != null) ...[
              const SizedBox(width: AppSpacing.xs),
              IconButton(
                tooltip: 'Full-size preview (Space)',
                icon: const Icon(Icons.fullscreen_rounded),
                onPressed: onOpenFullPreview,
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildStampOverlay(ColorScheme colorScheme) {
    final dx = dragOffset.dx;
    final dy = dragOffset.dy;
    const threshold = 48.0;

    String? label;
    Color? color;
    var alignment = Alignment.center;

    if (dx.abs() >= dy.abs() && dx.abs() > threshold) {
      if (dx < 0) {
        label = 'REMOVE';
        color = colorScheme.error;
        alignment = Alignment.topRight;
      } else {
        label = 'KEEP';
        color = const Color(0xFF2E7D32);
        alignment = Alignment.topLeft;
      }
    } else if (dy > threshold && dy > dx.abs()) {
      label = 'LATER';
      color = colorScheme.primary;
      alignment = Alignment.topCenter;
    }

    if (label == null || color == null) {
      return const SizedBox.shrink();
    }

    final opacity = ((dx.abs() > dy.abs() ? dx.abs() : dy.abs()) / 140)
        .clamp(0.25, 1.0);

    return Align(
      alignment: alignment,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Opacity(
          opacity: opacity,
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.xs,
            ),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
              border: Border.all(color: color, width: 2.5),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              label,
              style: TextStyle(
                color: color,
                fontWeight: FontWeight.w800,
                fontSize: 20,
                letterSpacing: 1.4,
              ),
            ),
          ),
        ),
      ),
    );
  }

  IconData _iconForKind(FileInboxKind kind) {
    return switch (kind) {
      FileInboxKind.photo => Icons.photo_outlined,
      FileInboxKind.video => Icons.videocam_outlined,
      FileInboxKind.audio => Icons.audiotrack_outlined,
      FileInboxKind.document => Icons.description_outlined,
      FileInboxKind.archive => Icons.folder_zip_outlined,
      FileInboxKind.other => Icons.insert_drive_file_outlined,
    };
  }
}
