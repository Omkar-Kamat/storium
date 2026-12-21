import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../../../core/widgets/widgets.dart';
import '../domain/downloads_inbox_models.dart';
import 'downloads_inbox_controller.dart';

/// One-by-one Downloads Inbox triage screen with quick File, Keep, Delete
/// (Safe Trash), and Undo actions.
class DownloadsInboxView extends StatefulWidget {
  /// Creates a [DownloadsInboxView].
  const DownloadsInboxView({
    required this.controller,
    super.key,
  });

  /// Controller managing Downloads inbox state.
  final DownloadsInboxController controller;

  @override
  State<DownloadsInboxView> createState() => _DownloadsInboxViewState();
}

class _DownloadsInboxViewState extends State<DownloadsInboxView> {
  @override
  void initState() {
    super.initState();
    if (!widget.controller.isInitialized) {
      widget.controller.initialize();
    }
  }

  Future<void> _pickDownloadsFolder() async {
    final picked = await widget.controller.pickFolder();
    if (picked != null && picked.isNotEmpty) {
      await widget.controller.changeDownloadsFolder(picked);
    }
  }

  Future<void> _fileItem(DownloadsInboxItem item) async {
    final suggested = item.suggestedDestination;
    if (suggested != null && suggested.isNotEmpty) {
      await widget.controller.fileItemTo(suggested);
      return;
    }
    final picked = await widget.controller.pickFolder();
    if (picked != null && picked.isNotEmpty) {
      await widget.controller.fileItemTo(picked);
    }
  }

  Future<void> _chooseCustomFolderAndFile() async {
    final picked = await widget.controller.pickFolder();
    if (picked != null && picked.isNotEmpty) {
      await widget.controller.fileItemTo(picked);
    }
  }

  Future<void> _confirmDelete(DownloadsInboxItem item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Move Download to Safe Trash?'),
        content: Text(
          'Move "${item.name}" to Safe Trash? You can restore it anytime within the retention window.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Move to Safe Trash'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await widget.controller.deleteCurrent();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final ctrl = widget.controller;
        final theme = Theme.of(context);
        final colorScheme = theme.colorScheme;
        final current = ctrl.currentItem;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Folder: ${ctrl.downloadsPath}',
                    style: theme.textTheme.bodySmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: _pickDownloadsFolder,
                  icon: const Icon(Icons.folder_open_outlined, size: 18),
                  label: const Text('Change Folder'),
                ),
                const SizedBox(width: AppSpacing.sm),
                OutlinedButton.icon(
                  onPressed: ctrl.isLoading ? null : ctrl.refresh,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('Refresh'),
                ),
                if (ctrl.canUndo) ...[
                  const SizedBox(width: AppSpacing.sm),
                  TextButton.icon(
                    onPressed: ctrl.undoLast,
                    icon: const Icon(Icons.undo, size: 18),
                    label: const Text('Undo'),
                  ),
                ],
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.md,
              children: [
                Text(
                  'Remaining: ${(ctrl.items.length - ctrl.currentIndex).clamp(0, ctrl.items.length)}',
                  style: theme.textTheme.labelMedium,
                ),
                Text('Filed: ${ctrl.filedCount}', style: theme.textTheme.labelMedium),
                Text('Kept: ${ctrl.keptCount}', style: theme.textTheme.labelMedium),
                Text('Safe Trash: ${ctrl.deletedCount}', style: theme.textTheme.labelMedium),
              ],
            ),
            if (ctrl.errorMessage != null) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                ctrl.errorMessage!,
                style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.error),
              ),
            ],
            if (ctrl.statusMessage != null) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                ctrl.statusMessage!,
                style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.primary),
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            Expanded(
              child: ctrl.isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : current == null
                      ? AppCard(
                          child: EmptyState(
                            icon: Icons.inbox_outlined,
                            title: 'Downloads inbox is clear',
                            description:
                                'You have reviewed all new arrivals in ${ctrl.downloadsPath}.',
                            actionLabel: 'Refresh Inbox',
                            onAction: ctrl.refresh,
                          ),
                        )
                      : Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 620),
                            child: AppCard(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      CircleAvatar(
                                        radius: 24,
                                        backgroundColor:
                                            colorScheme.primaryContainer,
                                        child: Icon(
                                          _iconForCategory(current.categoryLabel),
                                          color: colorScheme.onPrimaryContainer,
                                        ),
                                      ),
                                      const SizedBox(width: AppSpacing.md),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              current.name,
                                              style: theme.textTheme.titleLarge,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            const SizedBox(height: 4),
                                            Text(
                                              '${current.categoryLabel} · ${ByteFormatter.format(current.sizeBytes)} · ${_formatDate(current.modifiedAt)}',
                                              style: theme.textTheme.bodySmall,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (current.matchedRule != null ||
                                      current.suggestedDestination != null) ...[
                                    const SizedBox(height: AppSpacing.md),
                                    Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.all(AppSpacing.sm),
                                      decoration: BoxDecoration(
                                        color: colorScheme.secondaryContainer
                                            .withValues(alpha: 0.5),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Row(
                                        children: [
                                          Icon(
                                            Icons.auto_awesome_outlined,
                                            size: 18,
                                            color:
                                                colorScheme.onSecondaryContainer,
                                          ),
                                          const SizedBox(width: AppSpacing.xs),
                                          Expanded(
                                            child: Text(
                                              current.matchedRule != null
                                                  ? 'Rule "${current.matchedRule!.name}" → ${current.suggestedDestination ?? current.matchedRule!.destination ?? ''}'
                                                  : 'Suggested folder: ${current.suggestedDestination}',
                                              style: theme.textTheme.bodySmall,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                  const SizedBox(height: AppSpacing.lg),
                                  Wrap(
                                    spacing: AppSpacing.sm,
                                    runSpacing: AppSpacing.sm,
                                    children: [
                                      FilledButton.icon(
                                        onPressed: () => _fileItem(current),
                                        icon: const Icon(
                                          Icons.drive_file_move_outlined,
                                          size: 18,
                                        ),
                                        label: Text(
                                          current.suggestedDestination != null
                                              ? 'File to Suggested'
                                              : 'File to Folder',
                                        ),
                                      ),
                                      if (current.suggestedDestination != null)
                                        OutlinedButton.icon(
                                          onPressed: _chooseCustomFolderAndFile,
                                          icon: const Icon(
                                            Icons.create_new_folder_outlined,
                                            size: 18,
                                          ),
                                          label: const Text('Choose Folder'),
                                        ),
                                      OutlinedButton.icon(
                                        onPressed: ctrl.keepCurrent,
                                        icon: const Icon(
                                          Icons.check_circle_outline,
                                          size: 18,
                                        ),
                                        label: const Text('Keep'),
                                      ),
                                      OutlinedButton.icon(
                                        onPressed: () => _confirmDelete(current),
                                        icon: const Icon(
                                          Icons.delete_outline,
                                          size: 18,
                                        ),
                                        label: const Text('Delete'),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
            ),
          ],
        );
      },
    );
  }

  static IconData _iconForCategory(String label) {
    return switch (label) {
      'PDF' => Icons.picture_as_pdf_outlined,
      'Photo' => Icons.image_outlined,
      'Audio' => Icons.audiotrack_outlined,
      'Video' => Icons.videocam_outlined,
      'Archive' => Icons.folder_zip_outlined,
      'Installer' => Icons.install_desktop_outlined,
      _ => Icons.insert_drive_file_outlined,
    };
  }

  static String _formatDate(DateTime dt) {
    final local = dt.toLocal();
    final y = local.year.toString().padLeft(4, '0');
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }
}

extension on DownloadsInboxController {
  Future<void> fileItemTo(String destinationDir) {
    return fileCurrent(destinationDir: destinationDir);
  }
}
