import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/services/workspace_preferences_service.dart';
import 'package:storage_keeper/core/theme/app_spacing.dart';
import 'package:storage_keeper/core/widgets/app_context_menu.dart';
import 'package:storage_keeper/core/widgets/empty_state.dart';

/// Shared virtualized desktop collection supporting both list and grid layouts,
/// multi-selection bar, bulk actions, and progressive-disclosure secondary
/// actions.
class SelectableCollectionView<T> extends StatelessWidget {
  /// Creates a [SelectableCollectionView].
  const SelectableCollectionView({
    required this.items,
    required this.selectedItems,
    required this.itemBuilder,
    required this.onSelectAll,
    required this.onClearSelection,
    this.gridItemBuilder,
    this.layoutMode = WorkspaceViewLayoutMode.list,
    this.onLayoutModeChanged,
    this.primaryActionLabel,
    this.onPrimaryAction,
    this.secondaryBulkActions = const <AppContextMenuItem>[],
    this.emptyState,
    this.shrinkWrap = false,
    this.itemExtent,
    this.gridMinTileWidth = AppSpacing.gridTileMinWidth,
    this.gridChildAspectRatio = 1.05,
    super.key,
  });

  /// Items to render in the collection.
  final List<T> items;

  /// Currently selected items.
  final Set<T> selectedItems;

  /// Builder for list mode rows.
  final Widget Function(BuildContext context, T item, bool isSelected)
      itemBuilder;

  /// Optional builder for grid mode tiles. Falls back to [itemBuilder] when
  /// omitted.
  final Widget Function(BuildContext context, T item, bool isSelected)?
      gridItemBuilder;

  /// Active layout mode (`list` or `grid`).
  final WorkspaceViewLayoutMode layoutMode;

  /// Optional callback invoked when the user switches list/grid mode in the
  /// collection bar.
  final ValueChanged<WorkspaceViewLayoutMode>? onLayoutModeChanged;

  /// Callback invoked when the user clicks **Select all**.
  final VoidCallback onSelectAll;

  /// Callback invoked when the user clicks **Clear**.
  final VoidCallback onClearSelection;

  /// Optional bulk action label shown when one or more items are selected.
  final String? primaryActionLabel;

  /// Optional bulk action callback when [primaryActionLabel] is pressed.
  final VoidCallback? onPrimaryAction;

  /// Optional secondary bulk actions tucked behind a progressive-disclosure
  /// overflow menu when items are selected.
  final List<AppContextMenuItem> secondaryBulkActions;

  /// Optional empty state displayed when [items] is empty.
  final EmptyState? emptyState;

  /// Whether the internal scrollable should shrink-wrap its children.
  final bool shrinkWrap;

  /// Optional fixed extent for large lists.
  final double? itemExtent;

  /// Maximum cross-axis extent for each grid tile.
  final double gridMinTileWidth;

  /// Aspect ratio for grid tiles.
  final double gridChildAspectRatio;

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

    final Widget collectionWidget;
    if (layoutMode == WorkspaceViewLayoutMode.grid) {
      final tileBuilder = gridItemBuilder ?? itemBuilder;
      collectionWidget = GridView.builder(
        shrinkWrap: shrinkWrap,
        physics: shrinkWrap ? const NeverScrollableScrollPhysics() : null,
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: gridMinTileWidth,
          mainAxisSpacing: AppSpacing.sm,
          crossAxisSpacing: AppSpacing.sm,
          childAspectRatio: gridChildAspectRatio,
        ),
        itemCount: items.length,
        itemBuilder: (context, index) {
          final item = items[index];
          return tileBuilder(context, item, selectedItems.contains(item));
        },
      );
    } else {
      collectionWidget = ListView.builder(
        shrinkWrap: shrinkWrap,
        physics: shrinkWrap ? const NeverScrollableScrollPhysics() : null,
        itemExtent: itemExtent,
        itemCount: items.length,
        itemBuilder: (context, index) {
          final item = items[index];
          return itemBuilder(context, item, selectedItems.contains(item));
        },
      );
    }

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
                if (onLayoutModeChanged != null) ...[
                  IconButton(
                    tooltip: 'List view',
                    visualDensity: VisualDensity.compact,
                    onPressed: () =>
                        onLayoutModeChanged!(WorkspaceViewLayoutMode.list),
                    icon: Icon(
                      Icons.view_list_outlined,
                      size: 18,
                      color: layoutMode == WorkspaceViewLayoutMode.list
                          ? colorScheme.primary
                          : colorScheme.onSurfaceVariant,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Grid view',
                    visualDensity: VisualDensity.compact,
                    onPressed: () =>
                        onLayoutModeChanged!(WorkspaceViewLayoutMode.grid),
                    icon: Icon(
                      Icons.grid_view_outlined,
                      size: 18,
                      color: layoutMode == WorkspaceViewLayoutMode.grid
                          ? colorScheme.primary
                          : colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                ],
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
                  if (primaryActionLabel != null &&
                      onPrimaryAction != null) ...[
                    const SizedBox(width: AppSpacing.xs),
                    FilledButton(
                      onPressed: onPrimaryAction,
                      child: Text(primaryActionLabel!),
                    ),
                  ],
                  if (secondaryBulkActions.isNotEmpty) ...[
                    const SizedBox(width: AppSpacing.xs),
                    PopupMenuButton<int>(
                      tooltip: 'More selection actions',
                      icon: const Icon(Icons.more_horiz, size: 18),
                      onSelected: (index) {
                        if (index >= 0 && index < secondaryBulkActions.length) {
                          secondaryBulkActions[index].onSelected();
                        }
                      },
                      itemBuilder: (context) => [
                        for (var i = 0; i < secondaryBulkActions.length; i++)
                          PopupMenuItem<int>(
                            value: i,
                            enabled: secondaryBulkActions[i].enabled,
                            child: Text(secondaryBulkActions[i].label),
                          ),
                      ],
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        if (shrinkWrap) collectionWidget else Expanded(child: collectionWidget),
      ],
    );
  }
}
