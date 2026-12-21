import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import 'media_library_controller.dart';

/// Dialog for managing included media folders and never-touch excluded folders.
class MediaFoldersDialog extends StatelessWidget {
  /// Creates a [MediaFoldersDialog].
  const MediaFoldersDialog({
    required this.controller,
    super.key,
  });

  /// Controller managing folder configuration state.
  final MediaLibraryController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return AlertDialog(
      title: const Text('Media Library Folders'),
      content: SizedBox(
        width: 560,
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final config = controller.config;
            return SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Included Folders',
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: controller.pickAndAddIncludedFolder,
                        icon: const Icon(Icons.create_new_folder_outlined),
                        label: const Text('Add Folder'),
                      ),
                    ],
                  ),
                  Text(
                    'Only photos, videos, and audio inside these folders will be indexed.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  _FolderList(
                    folders: config.includedFolders,
                    emptyText: 'No included folders selected yet.',
                    icon: Icons.folder_outlined,
                    onRemove: controller.removeIncludedFolder,
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Never-Touch Folders',
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: controller.pickAndAddExcludedFolder,
                        icon: const Icon(Icons.block_outlined),
                        label: const Text('Exclude Folder'),
                      ),
                    ],
                  ),
                  Text(
                    'Storium will never scan, index, or modify anything inside these folders.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  _FolderList(
                    folders: config.excludedFolders,
                    emptyText: 'No excluded folders configured.',
                    icon: Icons.folder_off_outlined,
                    onRemove: controller.removeExcludedFolder,
                  ),
                ],
              ),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Done'),
        ),
      ],
    );
  }
}

class _FolderList extends StatelessWidget {
  const _FolderList({
    required this.folders,
    required this.emptyText,
    required this.icon,
    required this.onRemove,
  });

  final List<String> folders;
  final String emptyText;
  final IconData icon;
  final Future<void> Function(String path) onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (folders.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        child: Text(
          emptyText,
          style: theme.textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }

    return Column(
      children: [
        for (final folder in folders)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(icon, size: 20),
            title: Text(
              folder,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: IconButton(
              tooltip: 'Remove',
              icon: const Icon(Icons.close, size: 18),
              onPressed: () => onRemove(folder),
            ),
          ),
      ],
    );
  }
}
