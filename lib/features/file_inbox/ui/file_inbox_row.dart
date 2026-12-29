import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../../../core/widgets/widgets.dart';
import '../../media_review/ui/swipe_media_player.dart';
import '../domain/file_inbox_models.dart';
import 'file_inbox_audio_player.dart';

/// A single row in the unified File Inbox showing preview, name, source folder,
/// size, optional inline audio player, and Keep / Recovery actions.
class FileInboxRow extends StatefulWidget {
  /// Creates a [FileInboxRow].
  const FileInboxRow({
    required this.item,
    required this.loadPreviewBytes,
    required this.cachedPreviewBytes,
    required this.onKeepInPlace,
    required this.onMoveToRecovery,
    required this.onOpenInFolder,
    required this.isAudioActive,
    required this.onActivateAudio,
    required this.onDeactivateAudio,
    this.isSelected = false,
    this.onToggleSelect,
    this.dragItemsProvider,
    this.onRename,
    this.onQuickLook,
    this.playerFactory = defaultSwipeMediaPlayerFactory,
    super.key,
  });

  /// The inbox item to display.
  final FileInboxItem item;

  /// Callback to load preview bytes asynchronously.
  final Future<Uint8List?> Function(FileInboxItem item) loadPreviewBytes;

  /// Synchronously cached preview bytes, if already loaded.
  final Uint8List? cachedPreviewBytes;

  /// Called when the user chooses to keep the file where it is.
  final VoidCallback onKeepInPlace;

  /// Called when the user chooses to move the file to Recovery.
  final VoidCallback onMoveToRecovery;

  /// Called when the user chooses to rename the file (or selected batch).
  final VoidCallback? onRename;

  /// Called when the user opens Quick Look for this item.
  final VoidCallback? onQuickLook;

  /// Called when the user opens the containing folder.
  final VoidCallback onOpenInFolder;

  /// Whether this row's inline audio player is active.
  final bool isAudioActive;

  /// Called when the user clicks Play on an audio row.
  final VoidCallback onActivateAudio;

  /// Called when the user stops the audio player.
  final VoidCallback onDeactivateAudio;

  /// Whether this row is selected for batch operations (`INB-07`).
  final bool isSelected;

  /// Called when the user toggles selection on this row (`INB-07`).
  final VoidCallback? onToggleSelect;

  /// Optional provider returning the list of items to drag when this row is
  /// dragged onto a Folder Target (`INB-07`).
  final List<FileInboxItem> Function()? dragItemsProvider;

  /// Factory for creating [SwipeMediaPlayer] instances.
  final SwipeMediaPlayerFactory playerFactory;

  @override
  State<FileInboxRow> createState() => _FileInboxRowState();
}

class _FileInboxRowState extends State<FileInboxRow> {
  Uint8List? _previewBytes;
  bool _hovered = false;

  @override
  void initState() {
    super.initState();
    _previewBytes = widget.cachedPreviewBytes;
    _maybeLoadPreview();
  }

  @override
  void didUpdateWidget(covariant FileInboxRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.path != widget.item.path ||
        oldWidget.item.modifiedAt != widget.item.modifiedAt) {
      _previewBytes = widget.cachedPreviewBytes;
      _maybeLoadPreview();
    } else if (_previewBytes == null && widget.cachedPreviewBytes != null) {
      _previewBytes = widget.cachedPreviewBytes;
    }
  }

  void _maybeLoadPreview() {
    if (_previewBytes != null) {
      return;
    }
    final kind = widget.item.kind;
    if (kind != FileInboxKind.photo &&
        kind != FileInboxKind.video &&
        kind != FileInboxKind.audio) {
      return;
    }
    final targetPath = widget.item.path;
    widget.loadPreviewBytes(widget.item).then((bytes) {
      if (!mounted || widget.item.path != targetPath || bytes == null) {
        return;
      }
      setState(() => _previewBytes = bytes);
    });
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final item = widget.item;

    final rowContent = AppContextMenuRegion(
      itemsBuilder: () => <AppContextMenuItem>[
        if (widget.onQuickLook != null)
          AppContextMenuItem(
            label: 'Quick Look (Space)',
            icon: Icons.visibility_outlined,
            onSelected: widget.onQuickLook!,
          ),
        AppContextMenuItem(
          label: 'Keep here',
          icon: Icons.check_circle_outline,
          onSelected: widget.onKeepInPlace,
        ),
        AppContextMenuItem(
          label: 'Show in folder',
          icon: Icons.folder_open_outlined,
          onSelected: widget.onOpenInFolder,
        ),
        if (widget.onRename != null)
          AppContextMenuItem(
            label: 'Rename...',
            icon: Icons.drive_file_rename_outline,
            onSelected: widget.onRename!,
          ),
        AppContextMenuItem(
          label: 'Move to Recovery',
          icon: Icons.delete_outline,
          isDestructive: true,
          onSelected: widget.onMoveToRecovery,
        ),
      ],
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : AppSpacing.animDuration,
          curve: AppSpacing.animCurve,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.compact,
            vertical: AppSpacing.sm,
          ),
          decoration: BoxDecoration(
            color: widget.isSelected
                ? colorScheme.primaryContainer.withValues(alpha: 0.38)
                : (_hovered
                      ? colorScheme.secondaryContainer.withValues(alpha: 0.45)
                      : colorScheme.surface),
            borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
            border: Border.all(
              color: widget.isSelected
                  ? colorScheme.primary
                  : colorScheme.outlineVariant,
            ),
          ),
          child: Row(
            children: [
              if (widget.onToggleSelect != null) ...[
                Checkbox(
                  value: widget.isSelected,
                  onChanged: (_) => widget.onToggleSelect!(),
                ),
                const SizedBox(width: AppSpacing.xs),
              ],
              _PreviewBox(
                bytes: _previewBytes,
                fallbackIcon: _iconForKind(item.kind),
                isVideo: item.kind == FileInboxKind.video,
              ),
              const SizedBox(width: AppSpacing.compact),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            item.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (item.associatedItems.isNotEmpty) ...[
                          const SizedBox(width: AppSpacing.xs),
                          Tooltip(
                            message: item.associatedItems
                                .map((e) => e.name)
                                .join(', '),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: colorScheme.secondaryContainer,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                '+${item.associatedItems.length} paired',
                                style: theme.textTheme.labelSmall,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Icon(
                          Icons.folder_outlined,
                          size: 13,
                          color: colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            item.sourceFolderLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Text(
                          '· ${item.kind.label}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (item.kind == FileInboxKind.audio) ...[
                const SizedBox(width: AppSpacing.compact),
                FileInboxAudioPlayer(
                  filePath: item.path,
                  isActive: widget.isAudioActive,
                  onActivate: widget.onActivateAudio,
                  onDeactivate: widget.onDeactivateAudio,
                  playerFactory: widget.playerFactory,
                ),
              ],
              const SizedBox(width: AppSpacing.compact),
              SizedBox(
                width: 78,
                child: Text(
                  ByteFormatter.format(item.totalGroupBytes),
                  textAlign: TextAlign.right,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.compact),
              OutlinedButton.icon(
                onPressed: widget.onKeepInPlace,
                icon: const Icon(Icons.check_rounded, size: 16),
                label: const Text('Keep here'),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              IconButton(
                tooltip: 'Move to Recovery',
                onPressed: widget.onMoveToRecovery,
                icon: const Icon(Icons.delete_outline, size: 20),
              ),
            ],
          ),
        ),
      ),
    );

    if (widget.dragItemsProvider == null) {
      return rowContent;
    }

    final dragItems = widget.dragItemsProvider!();
    return Draggable<List<FileInboxItem>>(
      data: dragItems,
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
                Icons.drive_file_move_outlined,
                size: 18,
                color: colorScheme.onPrimaryContainer,
              ),
              const SizedBox(width: AppSpacing.xs),
              Text(
                dragItems.length == 1
                    ? item.name
                    : '${dragItems.length} files',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: colorScheme.onPrimaryContainer,
                ),
              ),
            ],
          ),
        ),
      ),
      child: rowContent,
    );
  }
}

class _PreviewBox extends StatelessWidget {
  const _PreviewBox({
    required this.bytes,
    required this.fallbackIcon,
    required this.isVideo,
  });

  final Uint8List? bytes;
  final IconData fallbackIcon;
  final bool isVideo;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final data = bytes;

    return ClipRRect(
      borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
      child: Container(
        width: 44,
        height: 44,
        color: colorScheme.surfaceContainerHighest,
        child: data != null
            ? Stack(
                fit: StackFit.expand,
                children: [
                  Image.memory(
                    data,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => Icon(
                      fallbackIcon,
                      size: 22,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (isVideo)
                    Center(
                      child: Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.55),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.play_arrow_rounded,
                          size: 16,
                          color: Colors.white,
                        ),
                      ),
                    ),
                ],
              )
            : Icon(
                fallbackIcon,
                size: 22,
                color: colorScheme.onSurfaceVariant,
              ),
      ),
    );
  }
}
