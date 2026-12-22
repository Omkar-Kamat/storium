import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';

import '../domain/cleanup_models.dart';

/// Always-visible preview showing the exact files that will be moved to
/// Safe Trash for the current selection.
class CleanupPreviewCard extends StatelessWidget {
  /// Creates a [CleanupPreviewCard].
  const CleanupPreviewCard({
    required this.items,
    required this.totalBytes,
    required this.dryRun,
    super.key,
  });

  /// Exact list of files scheduled for removal.
  final List<CleanupItem> items;

  /// Total bytes across [items].
  final int totalBytes;

  /// Whether dry-run mode is active.
  final bool dryRun;

  static const int _maxVisibleItems = 100;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final visibleItems = items.take(_maxVisibleItems).toList();
    final remainingCount = items.length - visibleItems.length;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.preview_outlined,
                color: colorScheme.primary,
                size: 20,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  dryRun
                      ? 'Removal preview (Preview only — no files will be moved)'
                      : 'Exact removal preview (moved to Recovery)',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              Text(
                '${items.length} ${items.length == 1 ? 'file' : 'files'} · ${ByteFormatter.format(totalBytes)}',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: colorScheme.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          if (items.isEmpty)
            Text(
              'Select one or more categories above to preview the exact files that will be moved to Recovery.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: visibleItems.length + (remainingCount > 0 ? 1 : 0),
                separatorBuilder: (_, _) => Divider(
                  height: 1,
                  color: colorScheme.outlineVariant,
                ),
                itemBuilder: (context, index) {
                  if (index >= visibleItems.length) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: AppSpacing.sm,
                      ),
                      child: Text(
                        '...and $remainingCount more ${remainingCount == 1 ? 'file' : 'files'}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    );
                  }
                  final item = visibleItems[index];
                  return Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: AppSpacing.xs + 2,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            item.path,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontFamily: 'monospace',
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.md),
                        Text(
                          ByteFormatter.format(item.sizeBytes),
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
