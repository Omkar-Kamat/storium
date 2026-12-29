import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../../../core/widgets/widgets.dart';
import '../domain/file_inbox_models.dart';
import 'inbox_swipe_review_controller.dart';
import 'review_commit_summary_dialog.dart';

/// Right-side panel showing all staged review decisions before explicit
/// confirmation commits them (`REV-06`, `REV-09`).
class InboxReviewTrayPanel extends StatelessWidget {
  /// Creates an [InboxReviewTrayPanel].
  const InboxReviewTrayPanel({
    required this.controller,
    this.width = 300,
    super.key,
  });

  /// Controller managing staged decisions and final commit.
  final InboxSwipeReviewController controller;

  /// Fixed panel width on desktop.
  final double width;

  Future<void> _openCommitSummary(BuildContext context) async {
    if (!controller.hasStagedChanges) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => ReviewCommitSummaryDialog(controller: controller),
    );
    if (confirmed != true || !context.mounted) {
      return;
    }
    final result = await controller.commitStagedDecisions();
    if (!context.mounted || result.totalCommitted == 0) {
      return;
    }
    final parts = <String>[];
    if (result.trashedCount > 0) {
      parts.add('${result.trashedCount} moved to Recovery');
    }
    if (result.filedCount > 0) {
      parts.add('${result.filedCount} filed');
    }
    if (result.keptCount > 0) {
      parts.add('${result.keptCount} kept');
    }
    showAppToast(
      context: context,
      message: 'Committed: ${parts.join(', ')}.',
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
          final stagedFiles = controller.stagedFiles;
          final stagedKeeps = controller.stagedKeeps;
          final totalStaged = controller.stagedActionCount;

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Row(
                  children: [
                    Icon(
                      Icons.fact_check_outlined,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Staged Changes ($totalStaged)',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            totalStaged == 0
                                ? 'Nothing changes until you commit'
                                : 'Recovery: ${tray.length} (${ByteFormatter.format(controller.trayBytes)}) · '
                                      'File: ${stagedFiles.length} · Keep: ${stagedKeeps.length}',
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
                child: totalStaged == 0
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
                                'No staged decisions yet',
                                style: theme.textTheme.titleSmall,
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: AppSpacing.xs),
                              Text(
                                'Decisions stage here first. Nothing moves or deletes until you review the final summary and commit.',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView(
                        padding: const EdgeInsets.all(AppSpacing.sm),
                        children: [
                          if (tray.isNotEmpty) ...[
                            _StagedSectionLabel(
                              label: 'Move to Recovery (${tray.length})',
                              color: colorScheme.error,
                            ),
                            for (final item in tray)
                              _TrayItemTile(
                                key: ValueKey<String>('tray_${item.path}'),
                                item: item,
                                subtitle: ByteFormatter.format(item.sizeBytes),
                                controller: controller,
                              ),
                            const SizedBox(height: AppSpacing.sm),
                          ],
                          if (stagedFiles.isNotEmpty) ...[
                            _StagedSectionLabel(
                              label: 'File to folders (${stagedFiles.length})',
                              color: colorScheme.primary,
                            ),
                            for (final decision in stagedFiles)
                              _TrayItemTile(
                                key: ValueKey<String>(
                                  'staged_file_${decision.item.path}',
                                ),
                                item: decision.item,
                                subtitle:
                                    '→ ${decision.target.label} · ${ByteFormatter.format(decision.item.sizeBytes)}',
                                controller: controller,
                              ),
                            const SizedBox(height: AppSpacing.sm),
                          ],
                          if (stagedKeeps.isNotEmpty) ...[
                            _StagedSectionLabel(
                              label: 'Keep in place (${stagedKeeps.length})',
                              color: colorScheme.tertiary,
                            ),
                            for (final item in stagedKeeps)
                              _TrayItemTile(
                                key: ValueKey<String>(
                                  'staged_keep_${item.path}',
                                ),
                                item: item,
                                subtitle: ByteFormatter.format(item.sizeBytes),
                                controller: controller,
                              ),
                          ],
                        ],
                      ),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: FilledButton.icon(
                  onPressed: totalStaged == 0 || controller.isBusy
                      ? null
                      : () => _openCommitSummary(context),
                  icon: const Icon(Icons.fact_check_rounded, size: 18),
                  label: Text(
                    totalStaged == 0
                        ? 'Review & Commit'
                        : 'Review & Commit ($totalStaged)',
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

class _StagedSectionLabel extends StatelessWidget {
  const _StagedSectionLabel({
    required this.label,
    required this.color,
  });

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 4, 6),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _TrayItemTile extends StatelessWidget {
  const _TrayItemTile({
    required this.item,
    required this.subtitle,
    required this.controller,
    super.key,
  });

  final FileInboxItem item;
  final String subtitle;
  final InboxSwipeReviewController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final preview = controller.cachedPreviewFor(item.path);

    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.xs),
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
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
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
                : () => controller.unstageItem(item.path),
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
