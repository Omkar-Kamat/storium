import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';

import '../domain/duplicate_models.dart';

/// Displays a single [DuplicateGroup] with its copies arranged side by side
/// for Best Copy comparison and manual approval.
class BestCopyGroupCard extends StatelessWidget {
  /// Creates a [BestCopyGroupCard].
  const BestCopyGroupCard({
    required this.group,
    required this.keepPath,
    required this.isSelectedForRemoval,
    required this.thumbnailFor,
    required this.onSetKeepPath,
    required this.onToggleRemoval,
    required this.onShowInFolder,
    this.isCopyProtected,
    this.onSelectSuggestedExact,
    this.onCompareSideBySide,
    this.onProtectCopy,
    super.key,
  });

  /// Duplicate or similar-photo group to display.
  final DuplicateGroup group;

  /// Currently chosen Keep path for this group.
  final String keepPath;

  /// Returns `true` if [path] is marked to move to Recovery.
  final bool Function(String path) isSelectedForRemoval;

  /// Optional predicate returning `true` if [item] is protected as an
  /// intentional backup or preferred copy (`DUP-09`).
  final bool Function(DuplicateItem item)? isCopyProtected;

  /// Returns cached thumbnail bytes for [path], or `null` while loading.
  final Uint8List? Function(String path) thumbnailFor;

  /// Called when the user selects a different copy to keep.
  final void Function(String path) onSetKeepPath;

  /// Called when the user toggles whether a non-keep copy moves to Recovery.
  final void Function(String path, bool selected) onToggleRemoval;

  /// Called when the user clicks "Show in folder" on a copy.
  final void Function(String path) onShowInFolder;

  /// Optional quick-select callback for exact duplicate groups.
  final VoidCallback? onSelectSuggestedExact;

  /// Optional callback to open the side-by-side synchronised zoom comparison.
  final void Function([String? candidatePath])? onCompareSideBySide;

  /// Optional callback to mark a copy as a protected preferred copy.
  final void Function(String path)? onProtectCopy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isExact = group.kind == DuplicateKind.exact;

    bool checkProtected(DuplicateItem item) =>
        isCopyProtected?.call(item) ?? item.isProtectedCopy;

    var removalBytes = 0;
    var removalCount = 0;
    var selectableExtraCount = 0;
    for (final item in group.items) {
      if (isSelectedForRemoval(item.path)) {
        removalBytes += item.sizeBytes;
        removalCount++;
      }
      if (item.path != keepPath && !checkProtected(item)) {
        selectableExtraCount++;
      }
    }

    final suggestedItem = group.items.cast<DuplicateItem?>().firstWhere(
          (item) => item?.path == group.suggestedKeepPath,
          orElse: () => null,
        );
    final reasons = group.recommendationReasons;
    final explanation = group.keepExplanation.isNotEmpty
        ? group.keepExplanation
        : (suggestedItem?.keepReason ?? '');

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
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
                            : 'Similar photos · ${group.similarityPercent}% match',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: isExact
                              ? colorScheme.onPrimaryContainer
                              : colorScheme.onSecondaryContainer,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Text(
                      isExact
                          ? '${group.items.length} copies'
                          : '${group.items.length} versions',
                      style: theme.textTheme.bodySmall,
                    ),
                    if (group.hasEditedCopy)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.xs + 2,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: colorScheme.tertiaryContainer,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          'Includes edited photo',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colorScheme.onTertiaryContainer,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              if (onCompareSideBySide != null) ...[
                OutlinedButton.icon(
                  onPressed: () => onCompareSideBySide!(),
                  icon: const Icon(Icons.compare_outlined, size: 16),
                  label: const Text('Compare side by side'),
                ),
                const SizedBox(width: AppSpacing.xs),
              ],
              if (isExact &&
                  onSelectSuggestedExact != null &&
                  removalCount < selectableExtraCount) ...[
                TextButton(
                  onPressed: onSelectSuggestedExact,
                  child: const Text('Select extra copies'),
                ),
                const SizedBox(width: AppSpacing.xs),
              ],
              Flexible(
                child: Text(
                  removalCount > 0
                      ? 'Moving $removalCount to Recovery (${ByteFormatter.format(removalBytes)})'
                      : (isExact
                            ? 'No copies selected'
                            : 'Needs your approval · nothing selected'),
                  textAlign: TextAlign.end,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          if ((reasons.isNotEmpty || explanation.isNotEmpty) &&
              suggestedItem != null) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              reasons.isNotEmpty
                  ? 'Suggested to keep ${suggestedItem.name}: ${reasons.join(' • ')}'
                  : 'Suggested to keep ${suggestedItem.name}: $explanation',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.primary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < group.items.length; i++) ...[
                  _BestCopyTile(
                    group: group,
                    item: group.items[i],
                    isKeep: group.items[i].path == keepPath,
                    isSuggestedKeep:
                        group.items[i].path == group.suggestedKeepPath,
                    isProtected: checkProtected(group.items[i]),
                    isMarkedForRemoval:
                        isSelectedForRemoval(group.items[i].path),
                    thumbnail: group.items[i].isImage
                        ? thumbnailFor(group.items[i].path)
                        : null,
                    onSetKeep: () => onSetKeepPath(group.items[i].path),
                    onToggleRemoval: (selected) =>
                        onToggleRemoval(group.items[i].path, selected),
                    onShowInFolder: () => onShowInFolder(group.items[i].path),
                    onCompare: onCompareSideBySide == null
                        ? null
                        : () => onCompareSideBySide!(group.items[i].path),
                    onProtectCopy: onProtectCopy == null
                        ? null
                        : () => onProtectCopy!(group.items[i].path),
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

class _BestCopyTile extends StatelessWidget {
  const _BestCopyTile({
    required this.group,
    required this.item,
    required this.isKeep,
    required this.isSuggestedKeep,
    required this.isProtected,
    required this.isMarkedForRemoval,
    required this.thumbnail,
    required this.onSetKeep,
    required this.onToggleRemoval,
    required this.onShowInFolder,
    this.onCompare,
    this.onProtectCopy,
  });

  final DuplicateGroup group;
  final DuplicateItem item;
  final bool isKeep;
  final bool isSuggestedKeep;
  final bool isProtected;
  final bool isMarkedForRemoval;
  final Uint8List? thumbnail;
  final VoidCallback onSetKeep;
  final ValueChanged<bool> onToggleRemoval;
  final VoidCallback onShowInFolder;
  final VoidCallback? onCompare;
  final VoidCallback? onProtectCopy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final borderColor = isKeep
        ? colorScheme.primary
        : (isMarkedForRemoval
              ? colorScheme.error.withValues(alpha: 0.45)
              : colorScheme.outlineVariant);

    return Container(
      width: 264,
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
          InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: onCompare,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Container(
                height: 120,
                width: double.infinity,
                color: colorScheme.surfaceContainerHighest,
                child: thumbnail != null
                    ? Image.memory(
                        thumbnail!,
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
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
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
                onPressed: onShowInFolder,
              ),
            ],
          ),
          if (isSuggestedKeep ||
              item.isEditedHint ||
              item.isPreferredLocation ||
              isProtected) ...[
            const SizedBox(height: 4),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                if (isSuggestedKeep)
                  _SmallBadge(
                    label: 'Suggested',
                    background: colorScheme.primary.withValues(alpha: 0.14),
                    foreground: colorScheme.primary,
                  ),
                if (item.isEditedHint)
                  _SmallBadge(
                    label: 'Edited',
                    background: colorScheme.tertiaryContainer,
                    foreground: colorScheme.onTertiaryContainer,
                  ),
                if (item.isPreferredLocation)
                  _SmallBadge(
                    label: 'Preferred',
                    background: colorScheme.secondaryContainer,
                    foreground: colorScheme.onSecondaryContainer,
                  ),
                if (isProtected)
                  _SmallBadge(
                    label: 'Protected backup',
                    background: colorScheme.primaryContainer,
                    foreground: colorScheme.onPrimaryContainer,
                  ),
              ],
            ),
          ],
          const SizedBox(height: 4),
          _MetaRow(
            label: 'Resolution',
            value: item.resolutionLabel ?? (item.isImage ? 'Unknown' : '—'),
          ),
          if (item.qualityLabel.isNotEmpty)
            _MetaRow(
              label: 'Quality',
              value: item.qualityLabel,
            ),
          _MetaRow(
            label: 'Size',
            value: ByteFormatter.format(item.sizeBytes),
          ),
          _MetaRow(
            label: 'Date',
            value: _formatDate(item.modifiedAt),
          ),
          _MetaRow(
            label: 'Location',
            value: item.folderPath,
          ),
          if (group.kind == DuplicateKind.similarPhoto)
            _MetaRow(
              label: 'Match',
              value: '${item.similarityToAnchor}%',
            ),
          if (isProtected) ...[
            const SizedBox(height: 4),
            Text(
              item.protectionReason.isNotEmpty
                  ? item.protectionReason
                  : 'Protected as preferred copy',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: colorScheme.primary,
              ),
            ),
          ] else if (item.keepReason.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              item.keepReason,
              maxLines: 2,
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
                        onPressed: onSetKeep,
                        child: const Text('Keep this'),
                      ),
              ),
              if (!isProtected && onProtectCopy != null) ...[
                const SizedBox(width: AppSpacing.xs),
                IconButton(
                  tooltip: 'Protect as preferred copy',
                  visualDensity: VisualDensity.compact,
                  onPressed: onProtectCopy,
                  icon: const Icon(Icons.shield_outlined, size: 18),
                ),
              ],
              if (!isKeep) ...[
                const SizedBox(width: AppSpacing.xs),
                Tooltip(
                  message: isProtected
                      ? 'Protected backup or preferred copy cannot be moved'
                      : 'Move to Recovery',
                  child: Checkbox(
                    value: !isProtected && isMarkedForRemoval,
                    onChanged: isProtected
                        ? null
                        : (checked) => onToggleRemoval(checked ?? false),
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

class _SmallBadge extends StatelessWidget {
  const _SmallBadge({
    required this.label,
    required this.background,
    required this.foreground,
  });

  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      margin: const EdgeInsets.only(right: 6),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: foreground,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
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
    final colorScheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Row(
        children: [
          SizedBox(
            width: 68,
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
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}
