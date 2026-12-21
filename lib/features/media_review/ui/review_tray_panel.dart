import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../domain/media_models.dart';
import 'swipe_review_controller.dart';

/// Side panel displaying items staged for deletion and a single
/// `Confirm delete all` action backed by Safe Trash.
class ReviewTrayPanel extends StatelessWidget {
  /// Creates a [ReviewTrayPanel].
  const ReviewTrayPanel({
    required this.controller,
    super.key,
  });

  /// Controller managing the Review Tray and Safe Trash confirmation.
  final SwipeReviewController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final tray = controller.reviewTray;

    return Container(
      width: 300,
      decoration: BoxDecoration(
        color: colorScheme.surface,
        border: Border(
          left: BorderSide(color: colorScheme.outlineVariant),
        ),
      ),
      child: Column(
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
                            ? 'Swipe left to stage files here'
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
                            size: 40,
                            color: colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          Text(
                            'Nothing staged for deletion yet',
                            style: theme.textTheme.titleSmall,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: AppSpacing.xs),
                          Text(
                            'Swiping left adds items here. Nothing is moved to Safe Trash until you confirm.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  )
                : GridView.builder(
                    padding: const EdgeInsets.all(AppSpacing.sm),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      mainAxisSpacing: AppSpacing.xs,
                      crossAxisSpacing: AppSpacing.xs,
                    ),
                    itemCount: tray.length,
                    itemBuilder: (context, index) {
                      final item = tray[index];
                      return _TrayThumbnailTile(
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
              onPressed: tray.isEmpty || controller.isTrashing
                  ? null
                  : controller.confirmDeleteAll,
              style: FilledButton.styleFrom(
                backgroundColor: colorScheme.error,
                foregroundColor: colorScheme.onError,
                minimumSize: const Size(double.infinity, 44),
              ),
              icon: controller.isTrashing
                  ? SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: colorScheme.onError,
                      ),
                    )
                  : const Icon(Icons.delete_outline_rounded),
              label: Text(
                controller.isTrashing
                    ? 'Moving to Safe Trash...'
                    : 'Confirm delete all',
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TrayThumbnailTile extends StatelessWidget {
  const _TrayThumbnailTile({
    required this.item,
    required this.controller,
  });

  final MediaItem item;
  final SwipeReviewController controller;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final bytes = controller.trayThumbnailFor(item);

    return Tooltip(
      message: '${item.name}\n${ByteFormatter.format(item.sizeBytes)}',
      child: Stack(
        fit: StackFit.expand,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Container(
              color: colorScheme.surfaceContainerHighest,
              child: bytes != null && bytes.isNotEmpty
                  ? Image.memory(
                      bytes,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                    )
                  : Icon(
                      switch (item.type) {
                        MediaType.photo => Icons.photo_outlined,
                        MediaType.video => Icons.videocam_outlined,
                        MediaType.audio => Icons.graphic_eq_rounded,
                      },
                      color: colorScheme.onSurfaceVariant,
                    ),
            ),
          ),
          Positioned(
            top: 2,
            right: 2,
            child: Material(
              color: Colors.black.withValues(alpha: 0.65),
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () => controller.removeFromTray(item),
                child: const Padding(
                  padding: EdgeInsets.all(3),
                  child: Icon(
                    Icons.close_rounded,
                    size: 12,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
