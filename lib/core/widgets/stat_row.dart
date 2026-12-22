import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';

/// A single metric item displayed inside a [StatRow].
class StatRowItem {
  /// Creates a [StatRowItem].
  const StatRowItem({
    required this.label,
    required this.value,
    this.subtitle,
    this.icon,
  });

  /// Short metric label (e.g., `'Free space'`).
  final String label;

  /// Formatted metric value (e.g., `'128.4 GB'`).
  final String value;

  /// Optional supporting detail shown beneath [value].
  final String? subtitle;

  /// Optional leading icon.
  final IconData? icon;
}

/// A compact horizontal strip displaying multiple metrics in one clean container.
class StatRow extends StatelessWidget {
  /// Creates a [StatRow].
  const StatRow({
    required this.items,
    super.key,
  });

  /// Metrics displayed left-to-right with subtle vertical dividers.
  final List<StatRowItem> items;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.compact,
        ),
        child: IntrinsicHeight(
          child: Row(
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                    ),
                    child: VerticalDivider(
                      width: 1,
                      color: colorScheme.outlineVariant,
                    ),
                  ),
                Expanded(
                  child: Row(
                    children: [
                      if (items[i].icon != null) ...[
                        Icon(
                          items[i].icon,
                          size: 18,
                          color: colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: AppSpacing.sm),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              items[i].label,
                              style: theme.textTheme.labelMedium,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              items[i].value,
                              style: theme.textTheme.titleLarge,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (items[i].subtitle != null) ...[
                              const SizedBox(height: 2),
                              Text(
                                items[i].subtitle!,
                                style: theme.textTheme.bodySmall,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
