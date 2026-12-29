import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../../../core/widgets/widgets.dart';
import '../domain/file_inbox_models.dart';
import 'inbox_swipe_review_controller.dart';

/// Right-side panel staging files marked for removal before explicit
/// confirmation moves them to Recovery.
class InboxReviewTrayPanel extends StatelessWidget {
  /// Creates an [InboxReviewTrayPanel].
  const InboxReviewTrayPanel({
    required this.controller,
    this.width = 290,
    super.key,
  });

  /// Controller managing the Review Tray and Recovery confirmation.
  final InboxSwipeReviewController controller;

  /// Fixed panel width on desktop.
  final double width;

  Future<void> _confirmMoveToRecovery(BuildContext context) async {
    final tray = controller.reviewTray;
    if (tray.isEmpty) {
      return;
    }
    final count = tray.length;
    final totalBytes = ByteFormatter.format(controller.trayBytes);
    final confirmed = await showAppConfirmDialog(
      context: context,
      title: 'Move $count ${count == 1 ? 'file' : 'files'} to Recovery?',
      message:
          'Move $count ${count == 1 ? 'file' : 'files'} ($totalBytes) from the '
          'Review Tray to Recovery? You can restore them anytime from Activity → Recovery.',
      confirmLabel: 'Move to Recovery',
      isDestructive: true,
    );
    if (!confirmed || !context.mounted) {
      return;
    }

    final movedCount = await controller.confirmMoveTrayToRecovery();
    if (!context.mounted || movedCount == 0) {
      return;
    }
    showAppToast(
      context: context,
      message:
          'Moved $movedCount ${movedCount == 1 ? 'file' : 'files'} to Recovery.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      width: width,
      decoration: BoxDecoration(
        color: colorScheme.surface,
        border: Border(
          left: BorderSide(color: colorScheme.outlineVariant),
        ),
      ),
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final tray = controller.reviewTray;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Row(
                  children: [
                    Icon(
                      Icons.delete_sweep_outlined,
                      color: colorScheme.error,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Review Tray (${tray.length})',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            tray.isEmpty
                                ? 'Removals stage here first'
                                : '${ByteFormatter.format(controller.trayBytes)} staged',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: tray.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(AppSpacing.lg),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.swipe_left_outlined,
                                size: 36,
                                color: colorScheme.onSurfaceVariant,
                              ),
                              const SizedBox(height: AppSpacing.sm),
                              Text(
                                'Nothing staged for removal',
                                style: theme.textTheme.titleSmall,
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: AppSpacing.xs),
                              Text(
                                'Swipe left or press ← to stage files here. Nothing goes to Recovery until you confirm.',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.all(AppSpacing.sm),
                        itemCount: tray.length,
                        separatorBuilder: (_, _) =>
                            const SizedBox(height: AppSpacing.xs),
                        itemBuilder: (context, index) {
                          final item = tray[index];
                          return _TrayItemTile(
                            key: ValueKey<String>('tray_${item.path}'),
                            item: item,
                            controller: controller,
                          );
                        },
                      ),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: FilledButton.icon(
                  onPressed: tray.isEmpty || controller.isBusy
                      ? null
                      : () => _confirmMoveToRecovery(context),
                  style: FilledButton.styleFrom(
                    backgroundColor: colorScheme.error,
                    foregroundColor: colorScheme.onError,
                  ),
                  icon: const Icon(Icons.restore_from_trash_outlined, size: 18),
                  label: Text(
                    tray.isEmpty
                        ? 'Move to Recovery'
                        : 'Move to Recovery (${tray.length})',
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _TrayItemTile extends StatelessWidget {
  const _TrayItemTile({
    required this.item,
    required this.controller,
    super.key,
  });

  final FileInboxItem item;
  final InboxSwipeReviewController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final preview = controller.cachedPreviewFor(item.path);

    return Container(
      padding: const EdgeInsets.all(AppSpacing.xs),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              width: 40,
              height: 40,
              child: preview != null && preview.isNotEmpty
                  ? Image.memory(preview, fit: BoxFit.cover)
                  : ColoredBox(
                      color: colorScheme.surfaceContainerHighest,
                      child: Icon(
                        _iconForKind(item.kind),
                        size: 20,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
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
                Text(
                  ByteFormatter.format(item.sizeBytes),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Put back in queue',
            icon: const Icon(Icons.undo_rounded, size: 16),
            visualDensity: VisualDensity.compact,
            onPressed: controller.isBusy
                ? null
                : () => controller.removeFromTray(item),
          ),
        ],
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
