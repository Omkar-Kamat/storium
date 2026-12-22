import 'package:material_ui/material_ui.dart';

import '../../../core/database/models/favourite_folder_entry.dart';
import '../../../core/theme/app_spacing.dart';
import '../domain/file_inbox_models.dart';
import 'inbox_swipe_review_controller.dart';

/// Left-side panel displaying favourite destination folders with `1`–`9`
/// keyboard shortcut badges, drag-and-drop filing, and a New folder action.
class InboxFolderTargetsPanel extends StatelessWidget {
  /// Creates an [InboxFolderTargetsPanel].
  const InboxFolderTargetsPanel({
    required this.controller,
    required this.onFileItems,
    this.isEnabled = true,
    this.width = 280,
    super.key,
  });

  /// Controller managing favourite folders and filing actions.
  final InboxSwipeReviewController controller;

  /// Callback invoked when items are dropped onto or clicked on [target].
  final Future<void> Function(
    FavouriteFolderEntry target,
    List<FileInboxItem> items,
  ) onFileItems;

  /// Whether filing into targets is currently enabled.
  final bool isEnabled;

  /// Fixed panel width on desktop.
  final double width;

  Future<void> _showNewFolderDialog(BuildContext context) async {
    final result = await showDialog<_NewFolderResult>(
      context: context,
      builder: (dialogContext) => _NewFolderDialog(
        onPickParent: controller.service.pickFolder,
        onPickExisting: () async {
          final added = await controller.pickAndAddFavouriteFolder();
          return added != null;
        },
      ),
    );
    if (result == null || !context.mounted) {
      return;
    }
    if (result.parentPath != null && result.folderName != null) {
      await controller.createAndAddFavouriteFolder(
        parentPath: result.parentPath!,
        folderName: result.folderName!,
      );
    }
  }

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
          final folders = controller.favouriteFolders;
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
                          : () => _showNewFolderDialog(context),
                      icon: const Icon(
                        Icons.create_new_folder_outlined,
                        size: 16,
                      ),
                      label: const Text('New folder'),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                child: Text(
                  'Click, drag, or press 1–9 to file into a favourite folder.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              const Divider(height: 1),
              Expanded(
                child: folders.isEmpty
                    ? _EmptyFoldersState(
                        onNewFolder: () => _showNewFolderDialog(context),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.all(AppSpacing.sm),
                        itemCount: folders.length,
                        separatorBuilder: (_, _) =>
                            const SizedBox(height: AppSpacing.xs),
                        itemBuilder: (context, index) {
                          final folder = folders[index];
                          final shortcutNumber = index < 9 ? index + 1 : null;
                          return _FolderTargetTile(
                            key: ValueKey<String>('fav_folder_${folder.path}'),
                            folder: folder,
                            shortcutNumber: shortcutNumber,
                            isEnabled: isEnabled && !controller.isBusy,
                            onTap: () {
                              final items = controller.viewMode.name == 'grid' &&
                                      controller.selectedItems.isNotEmpty
                                  ? controller.selectedItems
                                  : (controller.currentItem != null
                                        ? <FileInboxItem>[
                                            controller.currentItem!,
                                          ]
                                        : const <FileInboxItem>[]);
                              if (items.isNotEmpty) {
                                onFileItems(folder, items);
                              }
                            },
                            onDrop: (items) => onFileItems(folder, items),
                            onRemove: () =>
                                controller.removeFavouriteFolder(folder.path),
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
}

class _EmptyFoldersState extends StatelessWidget {
  const _EmptyFoldersState({required this.onNewFolder});

  final VoidCallback onNewFolder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.folder_special_outlined,
              size: 36,
              color: colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              'No favourite folders yet',
              style: theme.textTheme.titleSmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Add or create folders to file items with one click or keys 1–9.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.md),
            OutlinedButton.icon(
              onPressed: onNewFolder,
              icon: const Icon(Icons.create_new_folder_outlined, size: 16),
              label: const Text('New folder'),
            ),
          ],
        ),
      ),
    );
  }
}

class _FolderTargetTile extends StatelessWidget {
  const _FolderTargetTile({
    required this.folder,
    required this.shortcutNumber,
    required this.isEnabled,
    required this.onTap,
    required this.onDrop,
    required this.onRemove,
    super.key,
  });

  final FavouriteFolderEntry folder;
  final int? shortcutNumber;
  final bool isEnabled;
  final VoidCallback onTap;
  final Future<void> Function(List<FileInboxItem> items) onDrop;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return DragTarget<List<FileInboxItem>>(
      onWillAcceptWithDetails: (details) => isEnabled && details.data.isNotEmpty,
      onAcceptWithDetails: (details) => onDrop(details.data),
      builder: (context, candidateData, _) {
        final isHovered = candidateData.isNotEmpty;
        return Material(
          color: isHovered
              ? colorScheme.primaryContainer
              : colorScheme.surface,
          borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
          child: InkWell(
            onTap: isEnabled ? onTap : null,
            borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm,
                vertical: AppSpacing.sm,
              ),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
                border: Border.all(
                  color: isHovered
                      ? colorScheme.primary
                      : colorScheme.outlineVariant,
                  width: isHovered ? 1.5 : 1,
                ),
              ),
              child: Row(
                children: [
                  if (shortcutNumber != null) ...[
                    Container(
                      width: 24,
                      height: 24,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '$shortcutNumber',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colorScheme.onPrimaryContainer,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                  ] else ...[
                    Icon(
                      Icons.folder_outlined,
                      size: 20,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          folder.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          folder.path,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Remove from favourites',
                    icon: const Icon(Icons.close_rounded, size: 16),
                    visualDensity: VisualDensity.compact,
                    onPressed: onRemove,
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

class _NewFolderResult {
  const _NewFolderResult({this.parentPath, this.folderName});

  final String? parentPath;
  final String? folderName;
}

class _NewFolderDialog extends StatefulWidget {
  const _NewFolderDialog({
    required this.onPickParent,
    required this.onPickExisting,
  });

  final Future<String?> Function() onPickParent;
  final Future<bool> Function() onPickExisting;

  @override
  State<_NewFolderDialog> createState() => _NewFolderDialogState();
}

class _NewFolderDialogState extends State<_NewFolderDialog> {
  final TextEditingController _nameController = TextEditingController();
  String? _parentPath;
  String? _error;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Add folder target'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OutlinedButton.icon(
              onPressed: () async {
                final added = await widget.onPickExisting();
                if (added && context.mounted) {
                  Navigator.of(context).pop();
                }
              },
              icon: const Icon(Icons.folder_open_outlined, size: 18),
              label: const Text('Choose existing folder…'),
            ),
            const SizedBox(height: AppSpacing.md),
            const Divider(),
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Or create a new folder',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                Expanded(
                  child: Text(
                    _parentPath ?? 'No parent folder selected',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                TextButton(
                  onPressed: () async {
                    final picked = await widget.onPickParent();
                    if (picked != null && mounted) {
                      setState(() {
                        _parentPath = picked;
                        _error = null;
                      });
                    }
                  },
                  child: const Text('Parent…'),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            TextField(
              controller: _nameController,
              decoration: InputDecoration(
                labelText: 'New folder name',
                hintText: 'e.g. Receipts 2026',
                errorText: _error,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            final name = _nameController.text.trim();
            if (_parentPath == null || _parentPath!.isEmpty) {
              setState(() => _error = 'Choose a parent folder first.');
              return;
            }
            if (name.isEmpty || name.contains('/') || name.contains('\\')) {
              setState(() => _error = 'Enter a valid folder name.');
              return;
            }
            Navigator.of(context).pop(
              _NewFolderResult(parentPath: _parentPath, folderName: name),
            );
          },
          child: const Text('Create & add'),
        ),
      ],
    );
  }
}
