import 'package:material_ui/material_ui.dart';

import '../../../core/database/models/favourite_folder_entry.dart';
import '../../../core/theme/app_spacing.dart';
import '../domain/file_inbox_models.dart';

/// Sidebar displaying configured Folder Targets with `1`–`9` keyboard shortcut
/// badges and drag-and-drop batch filing (`INB-06`, `INB-07`).
class InboxTargetsSidebar extends StatelessWidget {
  /// Creates an [InboxTargetsSidebar].
  const InboxTargetsSidebar({
    required this.targets,
    required this.selectedCount,
    required this.isBusy,
    required this.onFileItems,
    required this.onAddFolder,
    required this.onRemoveTarget,
    this.width = 256,
    super.key,
  });

  /// Ordered list of Folder Targets.
  final List<FavouriteFolderEntry> targets;

  /// Number of currently selected inbox items.
  final int selectedCount;

  /// Whether a batch operation is currently in progress.
  final bool isBusy;

  /// Called when items are dropped onto or clicked on [target].
  final Future<void> Function(
    FavouriteFolderEntry target,
    List<FileInboxItem> items,
  ) onFileItems;

  /// Called to add a new Folder Target.
  final VoidCallback onAddFolder;

  /// Called to remove a Folder Target.
  final ValueChanged<String> onRemoveTarget;

  /// Fixed sidebar width on desktop.
  final double width;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      width: width,
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.compact,
              AppSpacing.sm,
              AppSpacing.xs,
            ),
            child: Row(
              children: [
                Icon(
                  Icons.drive_file_move_outlined,
                  size: 18,
                  color: colorScheme.primary,
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(
                    'Folder Targets',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Add Folder Target',
                  onPressed: isBusy ? null : onAddFolder,
                  icon: const Icon(Icons.create_new_folder_outlined, size: 18),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            child: Text(
              selectedCount > 0
                  ? 'Click or press 1–9 to file $selectedCount selected.'
                  : 'Drag files here, or select files and press 1–9.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          const Divider(height: 1),
          Expanded(
            child: targets.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'No Folder Targets yet',
                            style: theme.textTheme.bodyMedium,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          OutlinedButton.icon(
                            onPressed: isBusy ? null : onAddFolder,
                            icon: const Icon(Icons.add, size: 16),
                            label: const Text('Add folder'),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(AppSpacing.sm),
                    itemCount: targets.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: AppSpacing.xs),
                    itemBuilder: (context, index) {
                      final target = targets[index];
                      final shortcut = index < 9 ? index + 1 : null;
                      return _TargetDropTile(
                        key: ValueKey<String>('inbox_target_${target.path}'),
                        target: target,
                        shortcutNumber: shortcut,
                        canClickToFile: !isBusy && selectedCount > 0,
                        isEnabled: !isBusy,
                        onDrop: (items) => onFileItems(target, items),
                        onClickToFile: () =>
                            onFileItems(target, const <FileInboxItem>[]),
                        onRemove: () => onRemoveTarget(target.path),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _TargetDropTile extends StatefulWidget {
  const _TargetDropTile({
    required this.target,
    required this.shortcutNumber,
    required this.canClickToFile,
    required this.isEnabled,
    required this.onDrop,
    required this.onClickToFile,
    required this.onRemove,
    super.key,
  });

  final FavouriteFolderEntry target;
  final int? shortcutNumber;
  final bool canClickToFile;
  final bool isEnabled;
  final ValueChanged<List<FileInboxItem>> onDrop;
  final VoidCallback onClickToFile;
  final VoidCallback onRemove;

  @override
  State<_TargetDropTile> createState() => _TargetDropTileState();
}

class _TargetDropTileState extends State<_TargetDropTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return DragTarget<List<FileInboxItem>>(
      onWillAcceptWithDetails: (details) =>
          widget.isEnabled && details.data.isNotEmpty,
      onAcceptWithDetails: (details) => widget.onDrop(details.data),
      builder: (context, candidateData, rejectedData) {
        final isDropHover = candidateData.isNotEmpty;
        return MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: InkWell(
            onTap: widget.canClickToFile ? widget.onClickToFile : null,
            borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm,
                vertical: AppSpacing.xs,
              ),
              decoration: BoxDecoration(
                color: isDropHover
                    ? colorScheme.primaryContainer
                    : (_hovered
                          ? colorScheme.surfaceContainerHighest
                          : colorScheme.surface),
                borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
                border: Border.all(
                  color: isDropHover
                      ? colorScheme.primary
                      : colorScheme.outlineVariant,
                ),
              ),
              child: Row(
                children: [
                  if (widget.shortcutNumber != null)
                    Container(
                      width: 22,
                      height: 22,
                      alignment: Alignment.center,
                      margin: const EdgeInsets.only(right: AppSpacing.xs),
                      decoration: BoxDecoration(
                        color: colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '${widget.shortcutNumber}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: colorScheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.target.label,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w500,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          widget.target.path,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  if (_hovered)
                    IconButton(
                      tooltip: 'Remove target',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.close_rounded, size: 15),
                      onPressed: widget.onRemove,
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
