import 'package:flutter/foundation.dart';

/// Shared multi-selection state controller for list and grid workspaces.
///
/// Supports single selection, `Ctrl`/toggle selection, `Shift` range
/// selection from the most recent anchor index, select-all, and clear.
class SelectionController<T> extends ChangeNotifier {
  /// Creates a [SelectionController].
  SelectionController({Set<T>? initialSelection})
      : _selected = <T>{...?initialSelection};

  final Set<T> _selected;
  int? _anchorIndex;

  /// Unmodifiable view of currently selected items.
  Set<T> get selected => Set<T>.unmodifiable(_selected);

  /// Number of selected items.
  int get count => _selected.length;

  /// Whether any item is selected.
  bool get hasSelection => _selected.isNotEmpty;

  /// Most recent anchor index used for range selection.
  int? get anchorIndex => _anchorIndex;

  /// Returns `true` if [item] is currently selected.
  bool isSelected(T item) => _selected.contains(item);

  /// Selects only [item] and updates the anchor to [index].
  void selectOnly(T item, {int? index}) {
    _selected
      ..clear()
      ..add(item);
    _anchorIndex = index;
    notifyListeners();
  }

  /// Toggles [item] in the selection and updates the anchor to [index].
  void toggle(T item, {int? index}) {
    if (!_selected.remove(item)) {
      _selected.add(item);
    }
    if (index != null) {
      _anchorIndex = index;
    }
    notifyListeners();
  }

  /// Selects a contiguous range in [items] from the anchor index to [toIndex].
  ///
  /// When [additive] is `false`, existing items outside the range are cleared.
  void selectRange(
    List<T> items,
    int toIndex, {
    bool additive = false,
  }) {
    if (items.isEmpty || toIndex < 0 || toIndex >= items.length) {
      return;
    }
    final anchor = (_anchorIndex ?? toIndex).clamp(0, items.length - 1);
    final start = anchor < toIndex ? anchor : toIndex;
    final end = anchor < toIndex ? toIndex : anchor;
    if (!additive) {
      _selected.clear();
    }
    for (var i = start; i <= end; i++) {
      _selected.add(items[i]);
    }
    _anchorIndex ??= anchor;
    notifyListeners();
  }

  /// Replaces the selection with all [items].
  void selectAll(Iterable<T> items) {
    _selected
      ..clear()
      ..addAll(items);
    _anchorIndex = _selected.isEmpty ? null : 0;
    notifyListeners();
  }

  /// Clears all selected items and resets the anchor index.
  void clear() {
    if (_selected.isEmpty && _anchorIndex == null) {
      return;
    }
    _selected.clear();
    _anchorIndex = null;
    notifyListeners();
  }

  /// Removes any selected items that are no longer present in [validItems].
  void retainWhere(Set<T> validItems) {
    final before = _selected.length;
    _selected.retainWhere(validItems.contains);
    if (_selected.length != before) {
      notifyListeners();
    }
  }
}
