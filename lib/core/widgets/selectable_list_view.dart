import 'package:material_ui/material_ui.dart';
import 'package:storage_keeper/core/widgets/empty_state.dart';
import 'package:storage_keeper/core/widgets/selectable_collection_view.dart';

/// A compact virtualized desktop list with multi-select toolbar and empty state.
///
/// Delegates to [SelectableCollectionView] in list mode so existing callers
/// share the unified V3 collection and selection surface.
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
    return SelectableCollectionView<T>(
      items: items,
      selectedItems: selectedItems,
      itemBuilder: itemBuilder,
      onSelectAll: onSelectAll,
      onClearSelection: onClearSelection,
      primaryActionLabel: primaryActionLabel,
      onPrimaryAction: onPrimaryAction,
      emptyState: emptyState,
      shrinkWrap: shrinkWrap,
      itemExtent: itemExtent,
    );
  }
}
