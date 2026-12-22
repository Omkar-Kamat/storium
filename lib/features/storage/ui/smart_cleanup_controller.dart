import 'package:flutter/foundation.dart';

import '../domain/smart_cleanup_models.dart';
import '../domain/smart_cleanup_service.dart';

/// State controller for the unified V2 Smart Cleanup view in Storage.
class SmartCleanupController extends ChangeNotifier {
  /// Creates a [SmartCleanupController].
  SmartCleanupController({
    required this.service,
  });

  /// Underlying Smart Cleanup service.
  final SmartCleanupService service;

  SmartCleanupScanResult? _scanResult;
  SmartCleanupGroup? _activeGroup;
  SmartCleanupFilter _activeFilter = SmartCleanupFilter.all;
  SmartCleanupSortField _sortField = SmartCleanupSortField.size;
  bool _sortAscending = false;
  String _searchQuery = '';
  bool _isLoading = false;
  bool _isCleaning = false;
  String? _errorMessage;
  SmartCleanupMoveResult? _lastMoveResult;
  final Set<String> _selectedPaths = <String>{};

  /// Latest completed scan result, or `null` if not yet scanned.
  SmartCleanupScanResult? get scanResult => _scanResult;

  /// Active group filter, or `null` for all actionable items (excluding protected).
  SmartCleanupGroup? get activeGroup => _activeGroup;

  /// Active issue/type filter on the Smart Cleanup view.
  SmartCleanupFilter get activeFilter => _activeFilter;

  /// Active sort field.
  SmartCleanupSortField get sortField => _sortField;

  /// Whether sort order is ascending.
  bool get sortAscending => _sortAscending;

  /// Current search query.
  String get searchQuery => _searchQuery;

  /// Whether a scan is currently running.
  bool get isLoading => _isLoading;

  /// Whether a Recovery move or undo operation is in progress.
  bool get isCleaning => _isCleaning;

  /// Latest user-facing error message, if any.
  String? get errorMessage => _errorMessage;

  /// Result of the most recent move to Recovery (for Undo).
  SmartCleanupMoveResult? get lastMoveResult => _lastMoveResult;

  /// Currently selected item paths.
  Set<String> get selectedPaths => Set<String>.unmodifiable(_selectedPaths);

  /// Group summary for [group], or empty summary before first scan.
  SmartCleanupGroupSummary summaryFor(SmartCleanupGroup group) {
    return _scanResult?.summaryFor(group) ??
        SmartCleanupGroupSummary(group: group, itemCount: 0, totalBytes: 0);
  }

  /// Items visible under the current group, filter, search, and sort.
  ///
  /// Protected items are excluded by default unless [activeGroup] is
  /// [SmartCleanupGroup.protected] or [activeFilter] is
  /// [SmartCleanupFilter.protected].
  List<SmartCleanupItem> get visibleItems {
    final result = _scanResult;
    if (result == null) {
      return const <SmartCleanupItem>[];
    }

    final query = _searchQuery.trim().toLowerCase();
    final showProtected = _activeGroup == SmartCleanupGroup.protected ||
        _activeFilter == SmartCleanupFilter.protected;

    final filtered = result.items.where((item) {
      if (!showProtected && item.group == SmartCleanupGroup.protected) {
        return false;
      }
      if (_activeGroup != null && item.group != _activeGroup) {
        return false;
      }
      if (_activeFilter != SmartCleanupFilter.all &&
          !item.filters.contains(_activeFilter)) {
        return false;
      }
      if (query.isNotEmpty) {
        final matchesName = item.name.toLowerCase().contains(query);
        final matchesPath = item.path.toLowerCase().contains(query);
        final matchesReason = item.reason.toLowerCase().contains(query);
        if (!matchesName && !matchesPath && !matchesReason) {
          return false;
        }
      }
      return true;
    }).toList(growable: false);

    filtered.sort((a, b) {
      final cmp = switch (_sortField) {
        SmartCleanupSortField.size => a.sizeBytes.compareTo(b.sizeBytes),
        SmartCleanupSortField.lastOpened => _effectiveTimestamp(a).compareTo(
            _effectiveTimestamp(b),
          ),
        SmartCleanupSortField.name => a.name.toLowerCase().compareTo(
            b.name.toLowerCase(),
          ),
      };
      if (cmp != 0) {
        return _sortAscending ? cmp : -cmp;
      }
      return a.path.compareTo(b.path);
    });

    return filtered;
  }

  /// Currently selected [SmartCleanupItem] instances.
  List<SmartCleanupItem> get selectedItems {
    final result = _scanResult;
    if (result == null || _selectedPaths.isEmpty) {
      return const <SmartCleanupItem>[];
    }
    return result.items
        .where(
          (item) => item.isSelectable && _selectedPaths.contains(item.path),
        )
        .toList(growable: false);
  }

  /// Total bytes of currently selected items.
  int get selectedBytes =>
      selectedItems.fold<int>(0, (sum, item) => sum + item.sizeBytes);

  /// Runs a Smart Cleanup scan if not loaded yet, or when [forceRefresh] is `true`.
  Future<void> load({bool forceRefresh = false}) async {
    if (_isLoading) {
      return;
    }
    if (!forceRefresh && _scanResult != null) {
      return;
    }
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      _scanResult = await service.scan();
      _selectedPaths.removeWhere(
        (path) => !_scanResult!.items.any((i) => i.path == path && i.isSelectable),
      );
    } catch (error) {
      _errorMessage = 'Could not scan storage: $error';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Applies a group and/or filter (used by UI and recommendation deep links).
  void setGroupAndFilter({
    SmartCleanupGroup? group,
    SmartCleanupFilter? filter,
  }) {
    _activeGroup = group;
    if (filter != null) {
      _activeFilter = filter;
    }
    notifyListeners();
  }

  /// Sets the active [SmartCleanupGroup] (`null` for all actionable items).
  void setGroup(SmartCleanupGroup? group) {
    if (_activeGroup == group) {
      return;
    }
    _activeGroup = group;
    if (group == SmartCleanupGroup.protected) {
      _activeFilter = SmartCleanupFilter.protected;
    } else if (_activeFilter == SmartCleanupFilter.protected) {
      _activeFilter = SmartCleanupFilter.all;
    }
    notifyListeners();
  }

  /// Sets the active [SmartCleanupFilter].
  void setFilter(SmartCleanupFilter filter) {
    if (_activeFilter == filter) {
      return;
    }
    _activeFilter = filter;
    if (filter == SmartCleanupFilter.protected) {
      _activeGroup = SmartCleanupGroup.protected;
    } else if (_activeGroup == SmartCleanupGroup.protected) {
      _activeGroup = null;
    }
    notifyListeners();
  }

  /// Updates the search query.
  void setSearchQuery(String query) {
    if (_searchQuery == query) {
      return;
    }
    _searchQuery = query;
    notifyListeners();
  }

  /// Updates sort field or toggles direction when tapping the same field.
  void setSort(SmartCleanupSortField field) {
    if (_sortField == field) {
      _sortAscending = !_sortAscending;
    } else {
      _sortField = field;
      _sortAscending = field == SmartCleanupSortField.name;
    }
    notifyListeners();
  }

  /// Toggles selection for [item] (protected items are always ignored).
  void toggleSelected(SmartCleanupItem item) {
    if (!item.isSelectable) {
      return;
    }
    if (_selectedPaths.contains(item.path)) {
      _selectedPaths.remove(item.path);
    } else {
      _selectedPaths.add(item.path);
    }
    notifyListeners();
  }

  /// Selects all selectable items currently visible.
  void selectAllVisible() {
    for (final item in visibleItems) {
      if (item.isSelectable) {
        _selectedPaths.add(item.path);
      }
    }
    notifyListeners();
  }

  /// Selects extra duplicate copies (not suggested to keep) currently visible.
  void selectExtraDuplicates() {
    for (final item in visibleItems) {
      if (item.isSelectable &&
          item.filters.contains(SmartCleanupFilter.duplicates) &&
          !item.isSuggestedKeep) {
        _selectedPaths.add(item.path);
      }
    }
    notifyListeners();
  }

  /// Clears all selected items.
  void clearSelection() {
    if (_selectedPaths.isEmpty) {
      return;
    }
    _selectedPaths.clear();
    notifyListeners();
  }

  /// Moves all [SmartCleanupGroup.regenerable] items to Recovery after preview.
  Future<SmartCleanupMoveResult?> cleanRegenerable() async {
    final result = _scanResult;
    if (result == null) {
      return null;
    }
    final items = result.itemsForGroup(SmartCleanupGroup.regenerable);
    return _executeMove(items);
  }

  /// Moves currently selected items to Recovery after user approval.
  Future<SmartCleanupMoveResult?> moveSelectedToRecovery() async {
    return _executeMove(selectedItems);
  }

  Future<SmartCleanupMoveResult?> _executeMove(
    List<SmartCleanupItem> items,
  ) async {
    if (items.isEmpty || _isCleaning) {
      return null;
    }
    _isCleaning = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final moveResult = await service.moveToRecovery(items);
      _lastMoveResult = moveResult;
      final movedSet = moveResult.movedPaths.toSet();
      _selectedPaths.removeAll(movedSet);
      if (_scanResult != null) {
        final remaining = _scanResult!.items
            .where((item) => !movedSet.contains(item.path))
            .toList(growable: false);
        _scanResult = SmartCleanupScanResult(
          items: remaining,
          scannedAt: _scanResult!.scannedAt,
          rootPath: _scanResult!.rootPath,
        );
      }
      if (moveResult.failedPaths.isNotEmpty) {
        _errorMessage =
            '${moveResult.failedPaths.length} item(s) could not be moved to Recovery.';
      }
      return moveResult;
    } catch (error) {
      _errorMessage = 'Could not move items to Recovery: $error';
      return null;
    } finally {
      _isCleaning = false;
      notifyListeners();
    }
  }

  /// Restores the most recent move from Recovery.
  Future<int> undoLastMove() async {
    final last = _lastMoveResult;
    if (last == null || last.trashEntryIds.isEmpty || _isCleaning) {
      return 0;
    }
    _isCleaning = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final restored = await service.undoMove(last.trashEntryIds);
      _lastMoveResult = null;
      _scanResult = await service.scan();
      return restored;
    } catch (error) {
      _errorMessage = 'Could not undo move: $error';
      return 0;
    } finally {
      _isCleaning = false;
      notifyListeners();
    }
  }

  /// Opens the folder containing [item].
  Future<void> openContainingFolder(SmartCleanupItem item) {
    return service.openContainingFolder(item.path);
  }

  static int _effectiveTimestamp(SmartCleanupItem item) {
    final ts = item.lastOpenedAt ?? item.modifiedAt;
    return ts?.millisecondsSinceEpoch ?? 0;
  }
}
