import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/byte_formatter.dart';
import '../../../core/widgets/app_card.dart';
import '../../dashboard/domain/storage_category.dart';
import '../../dashboard/domain/storage_scan_models.dart';

/// Visual stacked-bar overview of storage usage by [StorageCategory], with
/// clickable category chips to filter the explorer view.
class StorageCategoryOverviewBar extends StatelessWidget {
  /// Creates a [StorageCategoryOverviewBar].
  const StorageCategoryOverviewBar({
    required this.categories,
    required this.totalBytes,
    required this.selectedCategory,
    required this.onCategorySelected,
    super.key,
  });

  /// Usage breakdown per [StorageCategory].
  final List<CategoryUsage> categories;

  /// Total bytes in the current scope.
  final int totalBytes;

  /// Currently active category filter, or `null` for all.
  final StorageCategory? selectedCategory;

  /// Called when a user clicks a category segment or chip.
  final ValueChanged<StorageCategory?> onCategorySelected;

  /// Returns the calm desktop palette color for [category].
  static Color colorForCategory(StorageCategory category, bool isDark) {
    return switch (category) {
      StorageCategory.images =>
        isDark ? const Color(0xFF4299E1) : const Color(0xFF2B6CB0),
      StorageCategory.videos =>
        isDark ? const Color(0xFF805AD5) : const Color(0xFF6B46C1),
      StorageCategory.audio =>
        isDark ? const Color(0xFF38B2AC) : const Color(0xFF2C7A7B),
      StorageCategory.documents =>
        isDark ? const Color(0xFF48BB78) : const Color(0xFF2F855A),
      StorageCategory.archives =>
        isDark ? const Color(0xFFED8936) : const Color(0xFFC05621),
      StorageCategory.appsAndCaches =>
        isDark ? const Color(0xFFF56565) : const Color(0xFFC53030),
      StorageCategory.other =>
        isDark ? const Color(0xFF718096) : const Color(0xFF64748B),
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    final nonEmpty = categories
        .where((c) => c.bytes > 0)
        .toList(growable: false)
      ..sort((a, b) => b.bytes.compareTo(a.bytes));

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'Storage by category',
                style: theme.textTheme.titleSmall,
              ),
              const Spacer(),
              if (selectedCategory != null)
                TextButton(
                  onPressed: () => onCategorySelected(null),
                  child: const Text('Clear filter'),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          ClipRRect(
            borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
            child: SizedBox(
              height: 14,
              child: totalBytes <= 0 || nonEmpty.isEmpty
                  ? ColoredBox(color: colorScheme.secondaryContainer)
                  : Row(
                      children: [
                        for (final usage in nonEmpty)
                          Expanded(
                            flex: _flexForBytes(usage.bytes, totalBytes),
                            child: Semantics(
                              button: true,
                              selected: selectedCategory == usage.category,
                              label:
                                  'Filter by ${usage.category.label}, ${ByteFormatter.format(usage.bytes)}',
                              child: Tooltip(
                                message:
                                    '${usage.category.label}: ${ByteFormatter.format(usage.bytes)} (${usage.fileCount} files)',
                                child: GestureDetector(
                                onTap: () => onCategorySelected(usage.category),
                                child: AnimatedOpacity(
                                  duration: MediaQuery.disableAnimationsOf(context)
                                      ? Duration.zero
                                      : AppSpacing.animDuration,
                                  opacity: selectedCategory == null ||
                                          selectedCategory == usage.category
                                      ? 1.0
                                      : 0.35,
                                  child: ColoredBox(
                                    color: colorForCategory(
                                      usage.category,
                                      isDark,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          ),
                      ],
                    ),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              for (final usage in nonEmpty)
                _CategoryChip(
                  usage: usage,
                  color: colorForCategory(usage.category, isDark),
                  isSelected: selectedCategory == usage.category,
                  onTap: () => onCategorySelected(usage.category),
                ),
            ],
          ),
        ],
      ),
    );
  }

  int _flexForBytes(int bytes, int total) {
    if (total <= 0) {
      return 1;
    }
    final scaled = ((bytes / total) * 1000).round();
    return scaled < 1 ? 1 : scaled;
  }
}

class _CategoryChip extends StatelessWidget {
  const _CategoryChip({
    required this.usage,
    required this.color,
    required this.isSelected,
    required this.onTap,
  });

  final CategoryUsage usage;
  final Color color;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return FilterChip(
      selected: isSelected,
      onSelected: (_) => onTap(),
      avatar: Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
        ),
      ),
      label: Text(
        '${usage.category.label} · ${ByteFormatter.format(usage.bytes)}',
        style: theme.textTheme.labelMedium?.copyWith(
          color: isSelected
              ? colorScheme.onPrimaryContainer
              : colorScheme.onSurface,
        ),
      ),
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
    );
  }
}
