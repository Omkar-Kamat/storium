import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/utils/byte_formatter.dart';
import 'package:storage_keeper/core/widgets/widgets.dart';

import '../domain/cleanup_models.dart';

/// Card displaying a single cleanup category with its size, plain-language
/// explanation, and selection or administrator notice.
class CleanupCategoryCard extends StatelessWidget {
  /// Creates a [CleanupCategoryCard].
  const CleanupCategoryCard({
    required this.category,
    required this.isSelected,
    required this.onSelectedChanged,
    super.key,
  });

  /// Category metadata and discovered files.
  final CleanupCategory category;

  /// Whether this category is currently selected for cleanup.
  final bool isSelected;

  /// Called when the user toggles selection for this category.
  final ValueChanged<bool> onSelectedChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final canSelect = !category.requiresAdmin && category.items.isNotEmpty;

    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (category.requiresAdmin)
                Padding(
                  padding: const EdgeInsets.only(top: 2, right: AppSpacing.sm),
                  child: Icon(
                    Icons.admin_panel_settings_outlined,
                    color: colorScheme.onSurfaceVariant,
                    size: 22,
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.only(right: AppSpacing.xs),
                  child: Checkbox(
                    value: isSelected && canSelect,
                    onChanged: canSelect
                        ? (value) => onSelectedChanged(value ?? false)
                        : null,
                  ),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            category.title,
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Text(
                          ByteFormatter.format(category.totalBytes),
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: category.requiresAdmin
                                ? colorScheme.onSurfaceVariant
                                : colorScheme.primary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      category.explanation,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _MetaPill(
                          label:
                              '${category.itemCount} ${category.itemCount == 1 ? 'file' : 'files'}',
                        ),
                        if (category.requiresAdmin)
                          _MetaPill(
                            label: category.adminNotice ??
                                'Handled in the Updates phase',
                            highlighted: true,
                          )
                        else
                          const _MetaPill(label: 'Safe Trash'),
                        if (category.accessRestricted)
                          const _MetaPill(
                            label: 'Some paths require admin access to read',
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MetaPill extends StatelessWidget {
  const _MetaPill({
    required this.label,
    this.highlighted = false,
  });

  final String label;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: highlighted
            ? colorScheme.secondaryContainer
            : colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          color: highlighted
              ? colorScheme.onSecondaryContainer
              : colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
