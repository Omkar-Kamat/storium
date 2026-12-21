import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../domain/folder_target_models.dart';
import '../domain/media_models.dart';
import 'folder_targets_controller.dart';

/// Side panel of large folder drop targets supporting drag-and-drop filing,
/// adding, renaming, reordering, pinning, and optional date subfolders.
class FolderTargetsPanel extends StatelessWidget {
  /// Creates a [FolderTargetsPanel].
  const FolderTargetsPanel({
    required this.controller,
    required this.onDropItems,
    this.onTapTarget,
    this.isDropEnabled = true,
    this.width = 300,
    super.key,
  });

  /// Controller managing folder targets and move state.
  final FolderTargetsController controller;

  /// Invoked when one or more [MediaItem]s are dropped onto [target].
  final Future<void> Function(FolderTarget target, List<MediaItem> items)
      onDropItems;

  /// Optional callback invoked when a target card is clicked directly.
  final Future<void> Function(FolderTarget target)? onTapTarget;

  /// Whether dropping items is currently enabled.
  final bool isDropEnabled;

  /// Fixed panel width.
  final double width;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      width: width,
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        border: Border(
          right: BorderSide(color: colorScheme.outlineVariant),
        ),
      ),
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final targets = controller.targets;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.md,
                  AppSpacing.md,
                  AppSpacing.sm,
                  AppSpacing.sm,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.drive_file_move_outlined,
                      size: 20,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Expanded(
                      child: Text(
                        'Folder Targets',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: controller.isBusy
                          ? null
                          : () => _handleAddFolder(context),
                      icon: const Icon(Icons.create_new_folder_outlined, size: 16),
                      label: const Text('Add'),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                child: Text(
                  'Drag a card or selected items onto a folder to file them.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              const Divider(height: 1),
              Expanded(
                child: targets.isEmpty
                    ? _buildEmptyState(context, theme, colorScheme)
                    : ListView.separated(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        itemCount: targets.length,
                        separatorBuilder: (_, _) =>
                            const SizedBox(height: AppSpacing.sm),
                        itemBuilder: (context, index) {
                          final target = targets[index];
                          return _FolderTargetDropCard(
                            key: ValueKey<String>('folder_target_${target.id}'),
                            target: target,
                            index: index,
                            totalCount: targets.length,
                            isDropEnabled: isDropEnabled && !controller.isBusy,
                            canMoveUp: index > 0 &&
                                targets[index - 1].isPinned == target.isPinned,
                            canMoveDown: index < targets.length - 1 &&
                                targets[index + 1].isPinned == target.isPinned,
                            onDrop: (items) => onDropItems(target, items),
                            onTap: onTapTarget == null
                                ? null
                                : () => onTapTarget!(target),
                            onTogglePin: () => controller.togglePin(target.id),
                            onRename: () => _showRenameDialog(context, target),
                            onMoveUp: () => controller.moveTargetUp(target.id),
                            onMoveDown: () =>
                                controller.moveTargetDown(target.id),
                            onChangeDateMode: (mode) =>
                                controller.setDateSubfolderMode(
                              target.id,
                              mode,
                            ),
                            onRemove: () => controller.removeTarget(target.id),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildEmptyState(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.folder_special_outlined,
              size: 40,
              color: colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              'No folder targets yet',
              style: theme.textTheme.titleSmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Add destination folders to drag and file photos or videos here.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.md),
            OutlinedButton.icon(
              onPressed: () => _handleAddFolder(context),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add folder target'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _handleAddFolder(BuildContext context) async {
    await controller.pickAndAddTarget();
  }

  Future<void> _showRenameDialog(
    BuildContext context,
    FolderTarget target,
  ) async {
    final textController = TextEditingController(text: target.name);
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Rename folder target'),
          content: TextField(
            controller: textController,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Target name',
              border: OutlineInputBorder(),
            ),
            onSubmitted: (value) => Navigator.of(dialogContext).pop(value),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.of(dialogContext).pop(textController.text),
              child: const Text('Save'),
            ),
          ],
        );
      },
    );
    textController.dispose();
    if (result != null && result.trim().isNotEmpty) {
      await controller.renameTarget(target.id, result);
    }
  }
}

class _FolderTargetDropCard extends StatelessWidget {
  const _FolderTargetDropCard({
    required this.target,
    required this.index,
    required this.totalCount,
    required this.isDropEnabled,
    required this.canMoveUp,
    required this.canMoveDown,
    required this.onDrop,
    required this.onTogglePin,
    required this.onRename,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onChangeDateMode,
    required this.onRemove,
    this.onTap,
    super.key,
  });

  final FolderTarget target;
  final int index;
  final int totalCount;
  final bool isDropEnabled;
  final bool canMoveUp;
  final bool canMoveDown;
  final Future<void> Function(List<MediaItem> items) onDrop;
  final VoidCallback? onTap;
  final VoidCallback onTogglePin;
  final VoidCallback onRename;
  final VoidCallback onMoveUp;
  final VoidCallback onMoveDown;
  final ValueChanged<DateSubfolderMode> onChangeDateMode;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return DragTarget<List<MediaItem>>(
      onWillAcceptWithDetails: (details) =>
          isDropEnabled && details.data.isNotEmpty,
      onAcceptWithDetails: (details) {
        onDrop(details.data);
      },
      builder: (context, candidateData, rejectedData) {
        final isHovering = candidateData.isNotEmpty;
        final hoverCount = isHovering ? candidateData.first?.length ?? 1 : 0;

        return AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          constraints: const BoxConstraints(minHeight: 78),
          decoration: BoxDecoration(
            color: isHovering
                ? colorScheme.primaryContainer.withValues(alpha: 0.65)
                : colorScheme.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isHovering
                  ? colorScheme.primary
                  : target.isPinned
                      ? colorScheme.primary.withValues(alpha: 0.45)
                      : colorScheme.outlineVariant,
              width: isHovering ? 2.2 : 1.0,
            ),
          ),
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: isDropEnabled ? onTap : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md,
                  vertical: AppSpacing.sm,
                ),
                child: Row(
                  children: [
                    Icon(
                      isHovering
                          ? Icons.folder_open_rounded
                          : Icons.folder_rounded,
                      size: 28,
                      color: isHovering || target.isPinned
                          ? colorScheme.primary
                          : colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  target.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (target.dateSubfolderMode !=
                                  DateSubfolderMode.none)
                                Container(
                                  margin: const EdgeInsets.only(left: 6),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: colorScheme.secondaryContainer,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    target.dateSubfolderMode.shortLabel,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: colorScheme.onSecondaryContainer,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            isHovering
                                ? 'Drop to file $hoverCount item(s)'
                                : target.path,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: isHovering
                                  ? colorScheme.primary
                                  : colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: target.isPinned ? 'Unpin folder' : 'Pin folder',
                      onPressed: onTogglePin,
                      iconSize: 18,
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        target.isPinned
                            ? Icons.push_pin_rounded
                            : Icons.push_pin_outlined,
                        color: target.isPinned
                            ? colorScheme.primary
                            : colorScheme.onSurfaceVariant,
                      ),
                    ),
                    PopupMenuButton<_FolderTargetMenuAction>(
                      tooltip: 'Folder target options',
                      iconSize: 18,
                      padding: EdgeInsets.zero,
                      onSelected: (action) {
                        switch (action) {
                          case _FolderTargetMenuAction.rename:
                            onRename();
                          case _FolderTargetMenuAction.moveUp:
                            onMoveUp();
                          case _FolderTargetMenuAction.moveDown:
                            onMoveDown();
                          case _FolderTargetMenuAction.dateNone:
                            onChangeDateMode(DateSubfolderMode.none);
                          case _FolderTargetMenuAction.dateYear:
                            onChangeDateMode(DateSubfolderMode.year);
                          case _FolderTargetMenuAction.dateYearMonth:
                            onChangeDateMode(DateSubfolderMode.yearMonth);
                          case _FolderTargetMenuAction.remove:
                            onRemove();
                        }
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem(
                          value: _FolderTargetMenuAction.rename,
                          child: Text('Rename'),
                        ),
                        if (canMoveUp)
                          const PopupMenuItem(
                            value: _FolderTargetMenuAction.moveUp,
                            child: Text('Move up'),
                          ),
                        if (canMoveDown)
                          const PopupMenuItem(
                            value: _FolderTargetMenuAction.moveDown,
                            child: Text('Move down'),
                          ),
                        const PopupMenuDivider(),
                        PopupMenuItem(
                          value: _FolderTargetMenuAction.dateNone,
                          child: Text(
                            target.dateSubfolderMode == DateSubfolderMode.none
                                ? '✓ Date subfolders: None'
                                : 'Date subfolders: None',
                          ),
                        ),
                        PopupMenuItem(
                          value: _FolderTargetMenuAction.dateYear,
                          child: Text(
                            target.dateSubfolderMode == DateSubfolderMode.year
                                ? '✓ Date subfolders: Year (YYYY)'
                                : 'Date subfolders: Year (YYYY)',
                          ),
                        ),
                        PopupMenuItem(
                          value: _FolderTargetMenuAction.dateYearMonth,
                          child: Text(
                            target.dateSubfolderMode ==
                                    DateSubfolderMode.yearMonth
                                ? '✓ Date subfolders: Year / Month'
                                : 'Date subfolders: Year / Month',
                          ),
                        ),
                        const PopupMenuDivider(),
                        const PopupMenuItem(
                          value: _FolderTargetMenuAction.remove,
                          child: Text('Remove target'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

enum _FolderTargetMenuAction {
  rename,
  moveUp,
  moveDown,
  dateNone,
  dateYear,
  dateYearMonth,
  remove,
}
