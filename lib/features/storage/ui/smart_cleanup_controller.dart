import 'package:flutter/foundation.dart';

import '../../cleanup/domain/duplicate_models.dart';
import '../domain/smart_cleanup_models.dart';
import '../domain/smart_cleanup_service.dart';

/// State controller for the unified V2 Smart Cleanup view in Storage.
class SmartCleanupController extends ChangeNotifier {
  /// Creates a [SmartCleanupController].
  SmartCleanupController({
    required this.service,
    this.thumbnailLoader,
    this.protectLocation,
  });

  /// Underlying Smart Cleanup service.
  final SmartCleanupService service;

  /// Optional loader for image thumbnails in Best Copy comparison cards.
  final Future<Uint8List?> Function(String path)? thumbnailLoader;

  /// Optional callback to persist a protected/preferred copy or folder (`DUP-09`).
  final Future<void> Function(String path, {String? label})? protectLocation;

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
  SmartCleanupExecutionResult? _lastExecutionResult;
  final Set<String> _selectedPaths = <String>{};
  final Map<String, String> _keepPathByGroupId = <String, String>{};
  final Set<String> _protectedCopyPaths = <String>{};
  final Map<String, Uint8List?> _thumbnailCache = <String, Uint8List?>{};
  final Set<String> _loadingThumbnails = <String>{};
  bool _disposed = false;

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

  /// Result of the most recent deduplicated cleanup plan execution (`CLN-09`).
  SmartCleanupExecutionResult? get lastExecutionResult => _lastExecutionResult;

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
      _keepPathByGroupId.clear();
      _thumbnailCache.clear();
      _loadingThumbnails.clear();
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
  ///
  /// When viewing Best Copy duplicates, only non-protected exact duplicate
  /// extra copies are selected; similar photos always require manual approval.
  void selectAllVisible() {
    if (_activeFilter == SmartCleanupFilter.duplicates &&
        duplicateGroups.isNotEmpty) {
      selectExtraDuplicates();
      return;
    }
    for (final item in visibleItems) {
      if (item.isSelectable && !_protectedCopyPaths.contains(item.path)) {
        _selectedPaths.add(item.path);
      }
    }
    notifyListeners();
  }

  /// Related duplicate & similar photo groups for Best Copy review,
  /// filtered by [_searchQuery].
  List<DuplicateGroup> get duplicateGroups {
    final groups = _scanResult?.duplicateGroups ?? const <DuplicateGroup>[];
    final query = _searchQuery.trim().toLowerCase();
    if (query.isEmpty) {
      return groups;
    }
    return groups
        .where(
          (group) => group.items.any(
            (item) =>
                item.name.toLowerCase().contains(query) ||
                item.folderPath.toLowerCase().contains(query),
          ),
        )
        .toList(growable: false);
  }

  /// Currently selected Keep path for [group].
  String keepPathForGroup(DuplicateGroup group) =>
      _keepPathByGroupId[group.id] ?? group.suggestedKeepPath;

  /// Returns `true` if [path] is marked to move to Recovery.
  bool isSelectedForRemoval(String path) => _selectedPaths.contains(path);

  /// Returns `true` if [item] is protected as an intentional backup or
  /// user-marked preferred copy (`DUP-09`).
  bool isCopyProtected(DuplicateItem item) =>
      item.isProtectedCopy || _protectedCopyPaths.contains(item.path);

  /// Marks [path] in [group] as a protected preferred copy, keeps it, and
  /// prevents it from being selected for removal (`DUP-09`).
  Future<void> protectAsPreferredCopy(
    DuplicateGroup group,
    String path,
  ) async {
    _protectedCopyPaths.add(path);
    _selectedPaths.remove(path);
    _keepPathByGroupId[group.id] = path;
    notifyListeners();
    await protectLocation?.call(path, label: 'Preferred copy');
  }

  /// Updates which copy to keep in [group] without auto-selecting similar
  /// photos for removal.
  void setKeepPathForGroup(DuplicateGroup group, String newKeepPath) {
    final previousKeep = keepPathForGroup(group);
    if (previousKeep == newKeepPath) {
      return;
    }
    _keepPathByGroupId[group.id] = newKeepPath;
    _selectedPaths.remove(newKeepPath);
    notifyListeners();
  }

  /// Toggles whether a non-keep, non-protected [path] in [group] is marked for
  /// Recovery.
  void toggleDuplicateRemoval(
    DuplicateGroup group,
    String path,
    bool selected,
  ) {
    if (keepPathForGroup(group) == path) {
      return;
    }
    final isProtected = group.items.any(
      (item) => item.path == path && isCopyProtected(item),
    );
    if (isProtected) {
      return;
    }
    if (selected) {
      _selectedPaths.add(path);
    } else {
      _selectedPaths.remove(path);
    }
    notifyListeners();
  }

  /// Selects extra non-protected copies in an exact-duplicate [group] after
  /// user click.
  void selectSuggestedExactForGroup(DuplicateGroup group) {
    if (group.kind != DuplicateKind.exact) {
      return;
    }
    final keep = keepPathForGroup(group);
    for (final item in group.items) {
      if (item.path != keep && !isCopyProtected(item)) {
        _selectedPaths.add(item.path);
      }
    }
    notifyListeners();
  }

  /// Returns cached thumbnail bytes for [path], triggering async load if needed.
  Uint8List? thumbnailFor(String path) {
    if (_thumbnailCache.containsKey(path)) {
      return _thumbnailCache[path];
    }
    final loader = thumbnailLoader;
    if (loader != null && !_loadingThumbnails.contains(path)) {
      _loadingThumbnails.add(path);
      loader(path).then((bytes) {
        _loadingThumbnails.remove(path);
        if (_disposed) {
          return;
        }
        _thumbnailCache[path] = bytes;
        notifyListeners();
      });
    }
    return null;
  }

  /// Selects extra exact duplicate copies (never auto-selects similar photos).
  void selectExtraDuplicates() {
    final groups = duplicateGroups;
    if (groups.isNotEmpty) {
      for (final group in groups) {
        if (group.kind == DuplicateKind.exact) {
          final keep = keepPathForGroup(group);
          for (final item in group.items) {
            if (item.path != keep && !isCopyProtected(item)) {
              _selectedPaths.add(item.path);
            }
          }
        }
      }
      notifyListeners();
      return;
    }

    for (final item in visibleItems) {
      if (item.isSelectable &&
          item.filters.contains(SmartCleanupFilter.duplicates) &&
          !item.isSuggestedKeep &&
          !item.reason.startsWith('Similar photo')) {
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

  /// Builds one deduplicated cleanup plan for currently selected items (`CLN-08`).
  SmartCleanupPlan? buildPlanForSelection() {
    final items = selectedItems;
    if (items.isEmpty) {
      return null;
    }
    return service.buildCleanupPlan(items);
  }

  /// Builds one deduplicated cleanup plan for all regenerable items (`CLN-08`).
  SmartCleanupPlan? buildPlanForRegenerable() {
    final result = _scanResult;
    if (result == null) {
      return null;
    }
    final items = result.itemsForGroup(SmartCleanupGroup.regenerable);
    if (items.isEmpty) {
      return null;
    }
    return service.buildCleanupPlan(items);
  }

  /// Executes an approved [plan] and records measured space savings (`CLN-08`, `CLN-09`).
  Future<SmartCleanupExecutionResult?> executeApprovedPlan(
    SmartCleanupPlan plan,
  ) async {
    if (plan.isEmpty || _isCleaning) {
      return null;
    }
    _isCleaning = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final execResult = await service.executeCleanupPlan(
        plan,
        userApproved: true,
      );
      _lastExecutionResult = execResult;
      if (execResult.movedPaths.isNotEmpty ||
          execResult.trashEntryIds.isNotEmpty) {
        _lastMoveResult = SmartCleanupMoveResult(
          movedCount: execResult.movedCount,
          movedBytes: execResult.heldInRecoveryBytes,
          movedPaths: execResult.movedPaths,
          trashEntryIds: execResult.trashEntryIds,
          failedPaths: execResult.failedPaths,
        );
      }

      final completedPaths = <String>{
        ...execResult.movedPaths,
        if (execResult.packageCleanupsCompleted > 0)
          for (final entry in plan.packageArtifactEntries)
            if (!execResult.failedPaths.contains(entry.item.path))
              entry.item.path,
      };
      _removePathsFromCurrentScan(completedPaths);

      if (execResult.adminAuthCancelled) {
        _errorMessage =
            'Administrator authentication was cancelled before package cleanup finished.';
      } else if (execResult.failedPaths.isNotEmpty) {
        _errorMessage =
            '${execResult.failedPaths.length} item(s) could not be cleaned.';
      } else if (execResult.errorMessage != null &&
          execResult.errorMessage!.isNotEmpty) {
        _errorMessage = execResult.errorMessage;
      }
      return execResult;
    } catch (error) {
      _errorMessage = 'Could not complete cleanup: $error';
      return null;
    } finally {
      _isCleaning = false;
      notifyListeners();
    }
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
      _removePathsFromCurrentScan(movedSet);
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

  /// Opens the folder containing [path].
  Future<void> openContainingFolderPath(String path) {
    return service.openContainingFolder(path);
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  static int _effectiveTimestamp(SmartCleanupItem item) {
    final ts = item.lastOpenedAt ?? item.modifiedAt;
    return ts?.millisecondsSinceEpoch ?? 0;
  }

  void _removePathsFromCurrentScan(Set<String> removedPaths) {
    if (removedPaths.isEmpty) {
      return;
    }
    _selectedPaths.removeAll(removedPaths);
    if (_scanResult == null) {
      return;
    }
    final remaining = _scanResult!.items
        .where((item) => !removedPaths.contains(item.path))
        .toList(growable: false);
    final remainingGroups = <DuplicateGroup>[];
    for (final group in _scanResult!.duplicateGroups) {
      final keptItems = group.items
          .where((item) => !removedPaths.contains(item.path))
          .toList(growable: false);
      if (keptItems.length >= 2) {
        final keep = keptItems.any((i) => i.path == keepPathForGroup(group))
            ? keepPathForGroup(group)
            : keptItems.first.path;
        _keepPathByGroupId[group.id] = keep;
        remainingGroups.add(
          DuplicateGroup(
            id: group.id,
            kind: group.kind,
            items: keptItems,
            suggestedKeepPath: keep,
            similarityPercent: group.similarityPercent,
            keepExplanation: group.keepExplanation,
          ),
        );
      }
    }
    _scanResult = SmartCleanupScanResult(
      items: remaining,
      scannedAt: _scanResult!.scannedAt,
      rootPath: _scanResult!.rootPath,
      duplicateGroups: remainingGroups,
    );
  }
}
