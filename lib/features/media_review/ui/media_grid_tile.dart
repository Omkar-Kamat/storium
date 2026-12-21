import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../domain/media_models.dart';

/// Compact grid tile displaying a media item's thumbnail (or audio waveform),
/// duration/type badges, and key metadata.
class MediaGridTile extends StatelessWidget {
  /// Creates a [MediaGridTile].
  const MediaGridTile({
    required this.item,
    required this.thumbnailBytes,
    required this.isLoadingThumbnail,
    required this.onTap,
    this.isSelected = false,
    this.showSelectionControl = false,
    this.onToggleSelect,
    this.dragItems,
    super.key,
  });

  /// Media item rendered by this tile.
  final MediaItem item;

  /// Cached thumbnail bytes, or `null` when unavailable/audio without cover art.
  final Uint8List? thumbnailBytes;

  /// Whether the thumbnail is currently being generated/loaded.
  final bool isLoadingThumbnail;

  /// Callback invoked when the user clicks the tile.
  final VoidCallback onTap;

  /// Whether this tile is selected in multi-select mode.
  final bool isSelected;

  /// Whether to show the selection checkbox overlay.
  final bool showSelectionControl;

  /// Callback invoked when the selection checkbox is toggled.
  final VoidCallback? onToggleSelect;

  /// Items carried when dragging this tile onto a folder target.
  final List<MediaItem>? dragItems;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final card = Card(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: isSelected
            ? BorderSide(color: colorScheme.primary, width: 2.5)
            : BorderSide.none,
      ),
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _buildThumbnailArea(colorScheme),
                  Positioned(
                    top: AppSpacing.xs,
                    left: AppSpacing.xs,
                    child: _BadgePill(
                      icon: _typeIcon(item.type),
                      label: item.type.singularLabel,
                    ),
                  ),
                  if (showSelectionControl || isSelected)
                    Positioned(
                      top: AppSpacing.xs,
                      right: AppSpacing.xs,
                      child: Material(
                        color: isSelected
                            ? colorScheme.primary
                            : Colors.black54,
                        shape: const CircleBorder(),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: onToggleSelect ?? onTap,
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: Icon(
                              isSelected
                                  ? Icons.check_rounded
                                  : Icons.circle_outlined,
                              size: 16,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (item.durationLabel != null)
                    Positioned(
                      bottom: AppSpacing.xs,
                      right: AppSpacing.xs,
                      child: _BadgePill(label: item.durationLabel!),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(AppSpacing.xs),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _subtitleText(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    final payload = dragItems;
    if (payload == null || payload.isEmpty) {
      return card;
    }

    return Draggable<List<MediaItem>>(
      data: payload,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: Material(
        elevation: 6,
        borderRadius: BorderRadius.circular(12),
        color: colorScheme.primaryContainer,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.drive_file_move_outlined,
                size: 18,
                color: colorScheme.onPrimaryContainer,
              ),
              const SizedBox(width: 8),
              Text(
                payload.length == 1
                    ? payload.first.name
                    : 'Move ${payload.length} items',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: colorScheme.onPrimaryContainer,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
      childWhenDragging: Opacity(opacity: 0.45, child: card),
      child: card,
    );
  }

  Widget _buildThumbnailArea(ColorScheme colorScheme) {
    final bytes = thumbnailBytes;
    if (bytes != null && bytes.isNotEmpty) {
      return Image.memory(
        bytes,
        fit: BoxFit.cover,
        cacheWidth: 320,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _fallbackVisual(colorScheme),
      );
    }
    return _fallbackVisual(colorScheme);
  }

  Widget _fallbackVisual(ColorScheme colorScheme) {
    if (item.type == MediaType.audio) {
      return Container(
        color: colorScheme.primaryContainer.withValues(alpha: 0.45),
        child: Center(
          child: Icon(
            Icons.graphic_eq_rounded,
            size: 44,
            color: colorScheme.primary,
          ),
        ),
      );
    }
    return Container(
      color: colorScheme.surfaceContainerHighest,
      child: Center(
        child: Icon(
          _typeIcon(item.type),
          size: 36,
          color: isLoadingThumbnail
              ? colorScheme.primary
              : colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  String _subtitleText() {
    final parts = <String>[ByteFormatter.format(item.sizeBytes)];
    final dims = item.dimensionsLabel;
    if (dims != null) {
      parts.add(dims);
    }
    return parts.join(' · ');
  }

  IconData _typeIcon(MediaType type) {
    return switch (type) {
      MediaType.photo => Icons.image_outlined,
      MediaType.video => Icons.videocam_outlined,
      MediaType.audio => Icons.audiotrack_outlined,
    };
  }
}

class _BadgePill extends StatelessWidget {
  const _BadgePill({
    required this.label,
    this.icon,
  });

  final String label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.68),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: Colors.white),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
