import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../domain/storage_explorer_models.dart';

/// Displays an honest volume accounting bar separating **Indexed**,
/// **Inaccessible** (unreadable/skipped), **Unaccounted** (system/other used
/// space outside the indexed root), and **Free** storage (EXP-07).
class StorageSpaceAccountingBar extends StatelessWidget {
  /// Creates a [StorageSpaceAccountingBar].
  const StorageSpaceAccountingBar({required this.breakdown, super.key});

  /// Space breakdown for the active volume and current scope.
  final StorageSpaceBreakdown breakdown;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final total = breakdown.volumeTotalBytes;
    final indexed = breakdown.volumeIndexedBytes;
    final unaccounted = breakdown.unaccountedBytes;
    final free = breakdown.volumeFreeBytes;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: 6,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (total > 0) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: SizedBox(
                  height: 6,
                  child: Row(
                    children: [
                      if (indexed > 0)
                        Expanded(
                          flex: _flex(indexed, total),
                          child: ColoredBox(color: colorScheme.primary),
                        ),
                      if (unaccounted > 0)
                        Expanded(
                          flex: _flex(unaccounted, total),
                          child: ColoredBox(color: colorScheme.tertiary),
                        ),
                      if (free > 0)
                        Expanded(
                          flex: _flex(free, total),
                          child: ColoredBox(
                            color: colorScheme.surfaceContainerHighest,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 4),
            ],
            Wrap(
              spacing: AppSpacing.md,
              runSpacing: AppSpacing.xs,
              children: [
                _LegendItem(
                  color: colorScheme.primary,
                  label: 'Indexed',
                  value: ByteFormatter.format(indexed),
                ),
                _LegendItem(
                  color: colorScheme.error,
                  label: 'Inaccessible',
                  value: breakdown.inaccessibleCount == 0
                      ? '0 skipped'
                      : '${breakdown.inaccessibleCount} skipped (unreadable)',
                ),
                _LegendItem(
                  color: colorScheme.tertiary,
                  label: 'Unaccounted',
                  value: ByteFormatter.format(unaccounted),
                ),
                _LegendItem(
                  color: colorScheme.surfaceContainerHighest,
                  label: 'Free',
                  value: total > 0 ? ByteFormatter.format(free) : '—',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  int _flex(int part, int total) {
    if (part <= 0 || total <= 0) {
      return 0;
    }
    return ((part / total) * 1000).round().clamp(1, 1000);
  }
}

class _LegendItem extends StatelessWidget {
  const _LegendItem({
    required this.color,
    required this.label,
    required this.value,
  });

  final Color color;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          '$label: ',
          style: theme.textTheme.labelSmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        Text(
          value,
          style: theme.textTheme.labelSmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}
