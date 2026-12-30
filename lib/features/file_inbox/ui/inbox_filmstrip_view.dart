import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../../media_review/ui/swipe_media_player.dart';
import '../domain/file_inbox_models.dart';
import '../domain/inbox_swipe_review_models.dart';
import 'inbox_swipe_card_view.dart';
import 'inbox_swipe_review_controller.dart';

/// Filmstrip review workspace showing a large shared media preview above a
/// horizontal thumbnail strip (`REV-01`, `REV-02`, `REV-08`).
class InboxFilmstripView extends StatelessWidget {
  /// Creates an [InboxFilmstripView].
  const InboxFilmstripView({
    required this.controller,
    required this.playerFactory,
    required this.onRemoveCurrent,
    required this.onKeepCurrent,
    required this.onLaterCurrent,
    required this.onOpenFullPreview,
    this.groupBanner,
    super.key,
  });

  /// Shared review workspace controller.
  final InboxSwipeReviewController controller;

  /// Factory creating [SwipeMediaPlayer] instances for video/audio previews.
  final SwipeMediaPlayerFactory playerFactory;

  /// Callback staging the focused item for Recovery.
  final VoidCallback onRemoveCurrent;

  /// Callback staging the focused item as Keep.
  final VoidCallback onKeepCurrent;

  /// Callback deferring the focused item for Later.
  final VoidCallback onLaterCurrent;

  /// Callback opening the full preview dialog for [item].
  final ValueChanged<FileInboxItem> onOpenFullPreview;

  /// Optional grouped-review banner when grouped mode is active.
  final Widget? groupBanner;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final current = controller.currentItem;
    final queue = controller.queueItems;

    if (current == null) {
      return const SizedBox.shrink();
    }

    final hint = controller.hintFor(current.path);
    final stagedDecision = controller.stagedDecisionFor(current.path);

    return Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        children: [
          if (groupBanner != null) ...[
            groupBanner!,
            const SizedBox(height: AppSpacing.sm),
          ],
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: 740,
                  maxHeight: 500,
                ),
                child: Stack(
                  children: [
                    InboxSwipeCardView(
                      key: ValueKey<String>('filmstrip_active_${current.path}'),
                      item: current,
                      previewBytes: controller.cachedPreviewFor(current.path),
                      dragOffset: Offset.zero,
                      isTopCard: true,
                      onOpenFullPreview: () => onOpenFullPreview(current),
                      playerFactory: playerFactory,
                    ),
                    if (hint != null || stagedDecision != null)
                      Positioned(
                        top: 12,
                        right: 12,
                        child: Wrap(
                          spacing: AppSpacing.xs,
                          children: [
                            if (hint != null)
                              _StatusBadge(
                                label: hint,
                                color: colorScheme.secondary,
                              ),
                            if (stagedDecision != null)
                              _StatusBadge(
                                label: _decisionLabel(
                                  stagedDecision,
                                  controller.stagedTargetLabelFor(current.path),
                                ),
                                color: _decisionColor(stagedDecision, colorScheme),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            alignment: WrapAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: controller.isBusy ? null : onRemoveCurrent,
                icon: Icon(
                  Icons.delete_outline_rounded,
                  color: colorScheme.error,
                  size: 18,
                ),
                label: Text(
                  'Remove (←)',
                  style: TextStyle(color: colorScheme.error),
                ),
              ),
              OutlinedButton.icon(
                onPressed: controller.isBusy ? null : onLaterCurrent,
                icon: const Icon(Icons.schedule_rounded, size: 18),
                label: const Text('Later (↓)'),
              ),
              FilledButton.icon(
                onPressed: controller.isBusy ? null : onKeepCurrent,
                icon: const Icon(Icons.check_rounded, size: 18),
                label: const Text('Keep (→)'),
              ),
              OutlinedButton.icon(
                onPressed: () => onOpenFullPreview(current),
                icon: const Icon(Icons.fullscreen_rounded, size: 18),
                label: const Text('Full preview (Space)'),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          SizedBox(
            height: 112,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
                border: Border.all(color: colorScheme.outlineVariant),
              ),
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.all(AppSpacing.xs),
                itemCount: queue.length,
                separatorBuilder: (_, _) =>
                    const SizedBox(width: AppSpacing.xs),
                itemBuilder: (context, index) {
                  final item = queue[index];
                  final isFocused = index == controller.currentIndex;
                  final preview = controller.cachedPreviewFor(item.path);
                  if (preview == null) {
                    controller.loadPreviewBytes(item);
                  }
                  final decision = controller.stagedDecisionFor(item.path);
                  return _FilmstripThumbTile(
                    key: ValueKey<String>('filmstrip_thumb_${item.path}'),
                    item: item,
                    previewBytes: preview,
                    isFocused: isFocused,
                    decision: decision,
                    onTap: () => controller.focusIndex(index),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  static String _decisionLabel(
    InboxSwipeDecision decision,
    String? folderLabel,
  ) {
    return switch (decision) {
      InboxSwipeDecision.removeToTray => 'Staged: Recovery',
      InboxSwipeDecision.keep => 'Staged: Keep',
      InboxSwipeDecision.later => 'Deferred',
      InboxSwipeDecision.fileToFolder =>
        folderLabel != null ? 'Staged: $folderLabel' : 'Staged: File',
    };
  }

  static Color _decisionColor(
    InboxSwipeDecision decision,
    ColorScheme colorScheme,
  ) {
    return switch (decision) {
      InboxSwipeDecision.removeToTray => colorScheme.error,
      InboxSwipeDecision.keep => colorScheme.tertiary,
      InboxSwipeDecision.later => colorScheme.secondary,
      InboxSwipeDecision.fileToFolder => colorScheme.primary,
    };
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({
    required this.label,
    required this.color,
  });

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: Colors.white,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _FilmstripThumbTile extends StatelessWidget {
  const _FilmstripThumbTile({
    required this.item,
    required this.previewBytes,
    required this.isFocused,
    required this.decision,
    required this.onTap,
    super.key,
  });

  final FileInboxItem item;
  final Uint8List? previewBytes;
  final bool isFocused;
  final InboxSwipeDecision? decision;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
      child: Container(
        width: 108,
        decoration: BoxDecoration(
          color: isFocused
              ? colorScheme.primaryContainer.withValues(alpha: 0.4)
              : colorScheme.surface,
          borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
          border: Border.all(
            color: isFocused ? colorScheme.primary : colorScheme.outlineVariant,
            width: isFocused ? 2 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ClipRRect(
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(AppSpacing.controlRadius - 2),
                    ),
                    child: previewBytes != null && previewBytes!.isNotEmpty
                        ? Image.memory(previewBytes!, fit: BoxFit.cover)
                        : ColoredBox(
                            color: colorScheme.surfaceContainerHighest,
                            child: Icon(
                              _iconForKind(item.kind),
                              size: 22,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                  ),
                  if (decision != null)
                    Positioned(
                      top: 4,
                      right: 4,
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: colorScheme.surface.withValues(alpha: 0.9),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          _decisionIcon(decision!),
                          size: 12,
                          color: InboxFilmstripView._decisionColor(
                            decision!,
                            colorScheme,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontWeight: isFocused ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                  Text(
                    ByteFormatter.format(item.sizeBytes),
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 10,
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
  }

  IconData _decisionIcon(InboxSwipeDecision decision) {
    return switch (decision) {
      InboxSwipeDecision.removeToTray => Icons.delete_outline_rounded,
      InboxSwipeDecision.keep => Icons.check_rounded,
      InboxSwipeDecision.later => Icons.schedule_rounded,
      InboxSwipeDecision.fileToFolder => Icons.drive_file_move_outlined,
    };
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
