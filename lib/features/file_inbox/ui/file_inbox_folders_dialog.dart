import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import 'file_inbox_controller.dart';

/// Dialog for managing the folders watched by the V2 File Inbox.
class FileInboxFoldersDialog extends StatelessWidget {
  /// Creates a [FileInboxFoldersDialog].
  const FileInboxFoldersDialog({
    required this.controller,
    super.key,
  });

  /// Controller managing watched folders.
  final FileInboxController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final folders = controller.watchedFolders;
        return AlertDialog(
          title: const Text('Folders to watch'),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Choose which folders File Inbox checks for unorganised '
                  'photos, videos, audio, documents, archives, and other files.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                if (folders.isEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(AppSpacing.md),
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerHighest
                          .withValues(alpha: 0.45),
                      borderRadius:
                          BorderRadius.circular(AppSpacing.controlRadius),
                    ),
                    child: Text(
                      'No folders selected yet. Add a folder to get started.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  )
                else
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 260),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: folders.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(height: AppSpacing.xs),
                      itemBuilder: (context, index) {
                        final folder = folders[index];
                        return Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.compact,
                            vertical: AppSpacing.xs,
                          ),
                          decoration: BoxDecoration(
                            border:
                                Border.all(color: colorScheme.outlineVariant),
                            borderRadius:
                                BorderRadius.circular(AppSpacing.controlRadius),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.folder_outlined,
                                size: 18,
                                color: colorScheme.primary,
                              ),
                              const SizedBox(width: AppSpacing.sm),
                              Expanded(
                                child: Text(
                                  folder,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium,
                                ),
                              ),
                              IconButton(
                                tooltip: 'Remove folder',
                                iconSize: 18,
                                visualDensity: VisualDensity.compact,
                                onPressed: () =>
                                    controller.removeWatchedFolder(folder),
                                icon: const Icon(Icons.close_rounded),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton.icon(
              onPressed: controller.pickAndAddWatchedFolder,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Add folder'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Done'),
            ),
          ],
        );
      },
    );
  }
}
