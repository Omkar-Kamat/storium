import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/widgets/empty_state.dart';

/// A compact virtualized desktop list with multi-select toolbar and empty state.
class SelectableListView<T> extends StatelessWidget {
  /// Creates a [SelectableListView].
  const SelectableListView({
    required this.items,
    required this.selectedItems,
    required this.itemBuilder,
    required this.onSelectAll,
    required this.onClearSelection,
    this.primaryActionLabel,
    this.onPrimaryAction,
    this.emptyState,
    this.shrinkWrap = false,
    this.itemExtent,
    super.key,
  });

  /// Items to render in the list.
  final List<T> items;

  /// Currently selected items.
  final Set<T> selectedItems;

  /// Builder for each item row.
  final Widget Function(BuildContext context, T item, bool isSelected)
      itemBuilder;

  /// Callback invoked when the user clicks **Select all**.
  final VoidCallback onSelectAll;

  /// Callback invoked when the user clicks **Clear**.
  final VoidCallback onClearSelection;

  /// Optional bulk action label shown when one or more items are selected.
  final String? primaryActionLabel;

  /// Optional bulk action callback when [primaryActionLabel] is pressed.
  final VoidCallback? onPrimaryAction;

  /// Optional empty state displayed when [items] is empty.
  final EmptyState? emptyState;

  /// Whether the internal [ListView] should shrink-wrap its children.
  final bool shrinkWrap;

  /// Optional fixed extent for large lists.
  final double? itemExtent;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return emptyState ??
          const EmptyState(
            icon: Icons.inbox_outlined,
            title: 'Nothing here',
            description: 'There are no items to show.',
          );
    }

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final selectedCount = selectedItems.length;
    final allSelected = selectedCount == items.length && items.isNotEmpty;

    final listView = ListView.builder(
      shrinkWrap: shrinkWrap,
      physics: shrinkWrap ? const NeverScrollableScrollPhysics() : null,
      itemExtent: itemExtent,
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        return itemBuilder(context, item, selectedItems.contains(item));
      },
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: shrinkWrap ? MainAxisSize.min : MainAxisSize.max,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: colorScheme.secondaryContainer.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
            border: Border.all(color: colorScheme.outlineVariant),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.compact,
              vertical: AppSpacing.xs + 2,
            ),
            child: Row(
              children: [
                Text(
                  selectedCount == 0
                      ? '${items.length} item${items.length == 1 ? '' : 's'}'
                      : '$selectedCount of ${items.length} selected',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colorScheme.onSurface,
                  ),
                ),
                const Spacer(),
                if (!allSelected)
                  TextButton(
                    onPressed: onSelectAll,
                    child: const Text('Select all'),
                  ),
                if (selectedCount > 0) ...[
                  TextButton(
                    onPressed: onClearSelection,
                    child: const Text('Clear'),
                  ),
                  if (primaryActionLabel != null && onPrimaryAction != null) ...[
                    const SizedBox(width: AppSpacing.xs),
                    FilledButton(
                      onPressed: onPrimaryAction,
                      child: Text(primaryActionLabel!),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        if (shrinkWrap) listView else Expanded(child: listView),
      ],
    );
  }
}
