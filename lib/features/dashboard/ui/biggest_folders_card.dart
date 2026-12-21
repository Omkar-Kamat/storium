import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';

import '../domain/storage_scan_models.dart';

/// Card displaying the largest directories discovered during the storage scan.
class BiggestFoldersCard extends StatelessWidget {
  /// Creates a [BiggestFoldersCard].
  const BiggestFoldersCard({
    required this.folders,
    super.key,
  });

  /// Largest directories sorted descending by size.
  final List<FolderUsage> folders;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (folders.isEmpty) {
      return const AppCard(
        title: 'Biggest Folders',
        subtitle: 'Largest directories in the scanned location.',
        child: EmptyState(
          icon: Icons.folder_open_outlined,
          title: 'No folder data yet',
          description:
              'Run a quick scan to see which folders take up the most space.',
        ),
      );
    }

    final maxBytes = folders.first.bytes > 0 ? folders.first.bytes : 1;

    return AppCard(
      title: 'Biggest Folders',
      subtitle: 'Top directories ranked by total file size.',
      child: Column(
        children: [
          for (var i = 0; i < folders.length; i++) ...[
            _FolderRow(
              folder: folders[i],
              fraction: (folders[i].bytes / maxBytes).clamp(0.0, 1.0),
              iconColor: theme.colorScheme.primary,
            ),
            if (i < folders.length - 1) const SizedBox(height: AppSpacing.md),
          ],
        ],
      ),
    );
  }
}

class _FolderRow extends StatelessWidget {
  const _FolderRow({
    required this.folder,
    required this.fraction,
    required this.iconColor,
  });

  final FolderUsage folder;
  final double fraction;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Row(
      children: [
        Icon(Icons.folder_outlined, size: 20, color: iconColor),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: AppProgressBar(
            value: fraction,
            label: folder.name,
            valueText:
                '${ByteFormatter.format(folder.bytes)} · ${folder.fileCount} files',
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Text(
          '${(fraction * 100).toStringAsFixed(0)}%',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}
