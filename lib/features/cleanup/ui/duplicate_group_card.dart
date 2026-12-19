import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';

import '../domain/duplicate_models.dart';
import 'duplicate_controller.dart';

/// Displays a single [DuplicateGroup] with its copies arranged side by side.
class DuplicateGroupCard extends StatelessWidget {
  /// Creates a [DuplicateGroupCard].
  const DuplicateGroupCard({
    required this.group,
    required this.controller,
    super.key,
  });

  /// Duplicate or similar-photo group to display.
  final DuplicateGroup group;

  /// Controller managing Keep selection, removal toggles, and thumbnails.
  final DuplicateController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final keepPath = controller.keepPathFor(group);
    final isExact = group.kind == DuplicateKind.exact;

    var removalBytes = 0;
    var removalCount = 0;
    for (final item in group.items) {
      if (controller.isSelectedForRemoval(item.path)) {
        removalBytes += item.sizeBytes;
        removalCount++;
      }
    }

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: isExact
                      ? colorScheme.primaryContainer
                      : colorScheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  isExact
                      ? 'Exact duplicate'
                      : 'Similar photo • ${group.similarityPercent}% match',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: isExact
                        ? colorScheme.onPrimaryContainer
                        : colorScheme.onSecondaryContainer,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                '${group.items.length} copies',
                style: theme.textTheme.bodySmall,
              ),
              const Spacer(),
              Text(
                removalCount > 0
                    ? 'Removing $removalCount (${ByteFormatter.format(removalBytes)})'
                    : 'No copies marked for removal',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < group.items.length; i++) ...[
                  _DuplicateCopyTile(
                    group: group,
                    item: group.items[i],
                    isKeep: group.items[i].path == keepPath,
                    isSuggestedKeep:
                        group.items[i].path == group.suggestedKeepPath,
                    isMarkedForRemoval: controller.isSelectedForRemoval(
                      group.items[i].path,
                    ),
                    controller: controller,
                  ),
                  if (i < group.items.length - 1)
                    const SizedBox(width: AppSpacing.md),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DuplicateCopyTile extends StatelessWidget {
  const _DuplicateCopyTile({
    required this.group,
    required this.item,
    required this.isKeep,
    required this.isSuggestedKeep,
    required this.isMarkedForRemoval,
    required this.controller,
  });

  final DuplicateGroup group;
  final DuplicateItem item;
  final bool isKeep;
  final bool isSuggestedKeep;
  final bool isMarkedForRemoval;
  final DuplicateController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final thumbnail = item.isImage ? controller.thumbnailFor(item.path) : null;

    final borderColor = isKeep
        ? colorScheme.primary
        : (isMarkedForRemoval
              ? colorScheme.error.withValues(alpha: 0.45)
              : colorScheme.outlineVariant);

    return Container(
      width: 248,
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: isKeep
            ? colorScheme.primaryContainer.withValues(alpha: 0.18)
            : colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: borderColor,
          width: isKeep ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Container(
              height: 120,
              width: double.infinity,
              color: colorScheme.surfaceContainerHighest,
              child: thumbnail != null
                  ? Image.memory(
                      thumbnail,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => Icon(
                        Icons.broken_image_outlined,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    )
                  : Icon(
                      item.isImage
                          ? Icons.image_outlined
                          : Icons.insert_drive_file_outlined,
                      size: 36,
                      color: colorScheme.onSurfaceVariant,
                    ),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              if (isSuggestedKeep)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  margin: const EdgeInsets.only(right: 6),
                  decoration: BoxDecoration(
                    color: colorScheme.primary.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    'Suggested',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colorScheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              Expanded(
                child: Text(
                  item.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
              ),
              IconButton(
                tooltip: 'Show in folder',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.folder_open_outlined, size: 18),
                onPressed: () => controller.showInFolder(item.path),
              ),
            ],
          ),
          Text(
            [
              ByteFormatter.format(item.sizeBytes),
              if (item.resolutionLabel != null) item.resolutionLabel!,
              if (group.kind == DuplicateKind.similarPhoto)
                '${item.similarityToAnchor}%',
            ].join(' • '),
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 2),
          Text(
            item.folderPath,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          Text(
            _formatDate(item.modifiedAt),
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          if (item.keepReason.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              item.keepReason,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: colorScheme.primary,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Expanded(
                child: isKeep
                    ? FilledButton.tonalIcon(
                        onPressed: null,
                        icon: const Icon(Icons.check_circle_outline, size: 16),
                        label: const Text('Keeping'),
                      )
                    : OutlinedButton(
                        onPressed: () => controller.setKeepPath(
                          group,
                          item.path,
                        ),
                        child: const Text('Keep this'),
                      ),
              ),
              if (!isKeep) ...[
                const SizedBox(width: AppSpacing.xs),
                Tooltip(
                  message: 'Move to Safe Trash',
                  child: Checkbox(
                    value: isMarkedForRemoval,
                    onChanged: (checked) => controller.toggleRemoval(
                      group,
                      item.path,
                      checked ?? false,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  String _formatDate(DateTime date) {
    final local = date.toLocal();
    final y = local.year.toString().padLeft(4, '0');
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }
}
