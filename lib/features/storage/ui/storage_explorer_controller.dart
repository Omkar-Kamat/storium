import 'package:flutter/foundation.dart';

import '../../../core/database/models/trash_index_entry.dart';
import '../../../core/services/safe_trash_models.dart';
import '../../dashboard/domain/storage_category.dart';
import '../../external_drives/ui/external_drives_controller.dart';
import '../domain/storage_explorer_models.dart';
import '../domain/storage_explorer_service.dart';

/// State controller for the unified V2 Storage Explorer.
class StorageExplorerController extends ChangeNotifier {
  /// Creates a [StorageExplorerController].
  StorageExplorerController({
    required this._service,
    this.externalDrivesController,
  });

  final StorageExplorerService _service;

  /// Optional controller tracking connected external drives.
  final ExternalDrivesController? externalDrivesController;

  ExplorerViewSnapshot? _snapshot;
  ExplorerEntry? _selectedEntry;
  ExplorerPreviewData? _previewData;
  StorageCategory? _selectedCategory;
  ExplorerSortField _sortField = ExplorerSortField.size;
  ExplorerSortDirection _sortDirection = ExplorerSortDirection.descending;
  String _searchQuery = '';
  String? _currentPath;
  String? _rootPath;
  bool _isLoading = false;
  bool _isLoadingPreview = false;
  bool _isMutating = false;
  bool _isQuickLookOpen = false;
  String? _errorMessage;
  int _previewRequestId = 0;

  /// Latest loaded folder/drive snapshot.
  ExplorerViewSnapshot? get snapshot => _snapshot;

  /// Currently selected row in the explorer list.
  ExplorerEntry? get selectedEntry => _selectedEntry;

  /// Loaded preview for [selectedEntry], if any.
  ExplorerPreviewData? get previewData => _previewData;

  /// Active category filter, or `null` for all categories.
  StorageCategory? get selectedCategory => _selectedCategory;

  /// Active sort field.
  ExplorerSortField get sortField => _sortField;

  /// Active sort direction.
  ExplorerSortDirection get sortDirection => _sortDirection;

  /// Current search query.
  String get searchQuery => _searchQuery;

  /// Current directory path being viewed.
  String? get currentPath => _currentPath ?? _snapshot?.currentPath;

  /// Root path of the explorer.
  String? get rootPath => _rootPath ?? _snapshot?.rootPath;

  /// Whether the explorer view is currently loading.
  bool get isLoading => _isLoading;

  /// Whether a file preview is currently loading.
  bool get isLoadingPreview => _isLoadingPreview;

  /// Whether a file action (protect / move to Recovery) is in flight.
  bool get isMutating => _isMutating;

  /// Whether the Quick Look modal is open.
  bool get isQuickLookOpen => _isQuickLookOpen;

  /// Non-fatal error message for display.
  String? get errorMessage => _errorMessage;

  /// Whether the user can navigate up to a parent folder.
  bool get canNavigateUp {
    final snap = _snapshot;
    if (snap == null) {
      return false;
    }
    return snap.breadcrumbs.length > 1;
  }

  /// Loads the explorer at the root (or current) directory.
  Future<void> load({bool forceReloadIndex = false}) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final stillConnected =
          await externalDrivesController?.verifyActiveDriveConnected() ?? true;
      if (!stillConnected) {
        _errorMessage = externalDrivesController?.disconnectedWarning;
        return;
      }
      final snap = await _service.browse(
        rootPath: _rootPath,
        folderPath: _currentPath,
        categoryFilter: _selectedCategory,
        searchQuery: _searchQuery,
        sortField: _sortField,
        sortDirection: _sortDirection,
        forceReloadIndex: forceReloadIndex,
      );
      _snapshot = snap;
      _rootPath = snap.rootPath;
      _currentPath = snap.currentPath;
      _syncSelectedEntryWithSnapshot(snap);
    } catch (error) {
      final stillConnected =
          await externalDrivesController?.verifyActiveDriveConnected() ?? true;
      if (!stillConnected) {
        _errorMessage = externalDrivesController?.disconnectedWarning;
      } else {
        _errorMessage = 'Could not load storage explorer: $error';
      }
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Switches the explorer root to [rootPath] (or back to default Home when `null`).
  Future<void> browseRoot(
    String? rootPath, {
    String? initialFolderPath,
  }) async {
    _rootPath = rootPath;
    _currentPath = initialFolderPath ?? rootPath;
    _selectedEntry = null;
    _previewData = null;
    _isQuickLookOpen = false;
    _selectedCategory = null;
    _searchQuery = '';
    await load(forceReloadIndex: true);
  }

  /// Navigates into [folderPath].
  Future<void> navigateTo(String folderPath) async {
    _currentPath = folderPath;
    _selectedEntry = null;
    _previewData = null;
    _isQuickLookOpen = false;
    await load();
  }

  /// Drills down into [entry] if it is a folder, or opens Quick Look if a file.
  Future<void> openEntry(ExplorerEntry entry) async {
    if (entry.isFolder) {
      await navigateTo(entry.path);
    } else {
      await openQuickLook(entry);
    }
  }

  /// Navigates up one folder level toward the root.
  Future<void> navigateUp() async {
    final crumbs = _snapshot?.breadcrumbs;
    if (crumbs == null || crumbs.length <= 1) {
      return;
    }
    final parent = crumbs[crumbs.length - 2];
    await navigateTo(parent.path);
  }

  /// Filters by [category], or clears the filter when tapping the active one.
  Future<void> toggleCategory(StorageCategory? category) async {
    if (category == _selectedCategory) {
      _selectedCategory = null;
    } else {
      _selectedCategory = category;
    }
    await load();
  }

  /// Updates the search query and refreshes the current scope.
  Future<void> setSearchQuery(String query) async {
    if (query == _searchQuery) {
      return;
    }
    _searchQuery = query;
    await load();
  }

  /// Updates the sort field and optional direction.
  Future<void> setSort(
    ExplorerSortField field, {
    ExplorerSortDirection? direction,
  }) async {
    if (direction != null) {
      _sortField = field;
      _sortDirection = direction;
    } else if (_sortField == field) {
      _sortDirection = _sortDirection == ExplorerSortDirection.descending
          ? ExplorerSortDirection.ascending
          : ExplorerSortDirection.descending;
    } else {
      _sortField = field;
      _sortDirection = field == ExplorerSortField.name
          ? ExplorerSortDirection.ascending
          : ExplorerSortDirection.descending;
    }
    await load();
  }

  /// Selects [entry] and loads its inline preview if it is a file.
  Future<void> selectEntry(ExplorerEntry? entry) async {
    _selectedEntry = entry;
    _previewData = null;
    if (entry == null || entry.isFolder) {
      _isLoadingPreview = false;
      notifyListeners();
      return;
    }

    final requestId = ++_previewRequestId;
    _isLoadingPreview = true;
    notifyListeners();

    try {
      final preview = await _service.loadPreview(entry);
      if (requestId != _previewRequestId) {
        return;
      }
      _previewData = preview;
    } catch (_) {
      if (requestId != _previewRequestId) {
        return;
      }
      _previewData = ExplorerPreviewData(
        path: entry.path,
        kind: ExplorerPreviewKind.none,
        errorMessage: 'Could not load preview.',
      );
    } finally {
      if (requestId == _previewRequestId) {
        _isLoadingPreview = false;
        notifyListeners();
      }
    }
  }

  /// Opens Quick Look for [entry] (or the currently selected file).
  Future<void> openQuickLook([ExplorerEntry? entry]) async {
    final target = entry ?? _selectedEntry;
    if (target == null || target.isFolder) {
      return;
    }
    _isQuickLookOpen = true;
    if (_selectedEntry?.path != target.path || _previewData == null) {
      await selectEntry(target);
    } else {
      notifyListeners();
    }
  }

  /// Closes the Quick Look modal.
  void closeQuickLook() {
    if (!_isQuickLookOpen) {
      return;
    }
    _isQuickLookOpen = false;
    notifyListeners();
  }

  /// Toggles Quick Look for the selected file (bound to `Space`).
  Future<void> toggleQuickLook() async {
    if (_isQuickLookOpen) {
      closeQuickLook();
      return;
    }
    await openQuickLook();
  }

  /// Opens the containing folder for [entry] in the desktop file manager.
  Future<bool> showInFolder(ExplorerEntry entry) {
    return _service.showInFolder(entry.path);
  }

  /// Adds [entry] to protected locations and refreshes protection badges.
  Future<void> addToProtectedLocations(ExplorerEntry entry) async {
    _isMutating = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await _service.addToProtectedLocations(entry.path, label: entry.name);
      await load();
    } catch (error) {
      _errorMessage = 'Could not protect location: $error';
    } finally {
      _isMutating = false;
      notifyListeners();
    }
  }

  /// Removes [entry] from user-added protected locations.
  Future<void> removeFromProtectedLocations(ExplorerEntry entry) async {
    _isMutating = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await _service.removeFromProtectedLocations(entry.path);
      await load();
    } catch (error) {
      _errorMessage = 'Could not remove protection: $error';
    } finally {
      _isMutating = false;
      notifyListeners();
    }
  }

  /// Moves [entry] to Recovery via Safe Trash and refreshes the view.
  Future<TrashIndexEntry?> moveToRecovery(ExplorerEntry entry) async {
    _isMutating = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final stillConnected =
          await externalDrivesController?.verifyActiveDriveConnected() ?? true;
      if (!stillConnected) {
        _errorMessage = externalDrivesController?.disconnectedWarning;
        return null;
      }
      final trashed = await _service.moveToRecovery(entry.path);
      if (_selectedEntry?.path == entry.path) {
        _selectedEntry = null;
        _previewData = null;
        _isQuickLookOpen = false;
      }
      await load();
      return trashed;
    } catch (error) {
      final stillConnected =
          await externalDrivesController?.verifyActiveDriveConnected() ?? true;
      if (!stillConnected) {
        _errorMessage = externalDrivesController?.disconnectedWarning;
      } else {
        _errorMessage = 'Could not move to Recovery: $error';
      }
      return null;
    } finally {
      _isMutating = false;
      notifyListeners();
    }
  }

  /// Undoes a previous move to Recovery.
  Future<bool> undoMoveToRecovery(TrashIndexEntry entry) async {
    _isMutating = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final result = await _service.undoMoveToRecovery(entry);
      await load();
      return result.status == RestoreStatus.restored;
    } catch (error) {
      _errorMessage = 'Could not restore from Recovery: $error';
      return false;
    } finally {
      _isMutating = false;
      notifyListeners();
    }
  }

  void _syncSelectedEntryWithSnapshot(ExplorerViewSnapshot snap) {
    final currentSelected = _selectedEntry;
    if (currentSelected == null) {
      return;
    }
    for (final item in snap.entries) {
      if (item.path == currentSelected.path) {
        _selectedEntry = item;
        return;
      }
    }
    _selectedEntry = null;
    _previewData = null;
  }
}
