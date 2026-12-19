import 'package:flutter/foundation.dart';

import '../../dashboard/domain/storage_category.dart';
import '../domain/cleanup_models.dart';
import '../domain/file_finder_models.dart';
import '../domain/file_finder_service.dart';

/// View-model managing the Biggest Files and Forgotten Files tools on the
/// Cleanup screen, including cached filtering/sorting for tens of thousands
/// of rows, inline previews, folder reveal, and Safe Trash + Undo.
class FileFinderController extends ChangeNotifier {
  /// Creates a [FileFinderController].
  FileFinderController({
    this.service,
    DateTime Function()? clock,
  }) : _clock = clock ?? (() => DateTime.now().toUtc());

  /// Service used to scan files, load previews, open folders, and move to Safe Trash.
  final FileFinderService? service;
  final DateTime Function() _clock;

  CleanupTab _activeTab = CleanupTab.junk;
  FileFinderScanResult? _scanResult;
  List<ScannedFileItem> _allFiles = const <ScannedFileItem>[];
  List<String> _availableFolders = const <String>[];
  List<ScannedFileItem> _biggestVisible = const <ScannedFileItem>[];
  List<ScannedFileItem> _forgottenVisible = const <ScannedFileItem>[];

  StorageCategory? _selectedCategory;
  String? _selectedFolder;
  FileSortField _biggestSortField = FileSortField.size;
  SortDirection _biggestSortDirection = SortDirection.descending;

  ForgottenPeriod _forgottenPeriod = ForgottenPeriod.sixMonths;
  ForgottenFilterMode _forgottenFilterMode = ForgottenFilterMode.all;
  FileSortField _forgottenSortField = FileSortField.modifiedAt;
  SortDirection _forgottenSortDirection = SortDirection.ascending;

  final Set<String> _selectedPaths = <String>{};
  ScannedFileItem? _inspectedItem;
  FilePreviewData? _previewData;
  bool _isLoadingPreview = false;
  int _previewRequestId = 0;

  bool _isScanning = false;
  bool _isMovingToTrash = false;
  bool _isUndoing = false;
  bool _hasScanned = false;
  bool _disposed = false;

  CleanupExecutionResult? _lastResult;
  CleanupUndoResult? _lastUndoResult;
  String? _errorMessage;
  String? _statusMessage;

  /// Currently active tab on the Cleanup screen.
  CleanupTab get activeTab => _activeTab;

  /// Latest file scan result, or `null` if not yet scanned.
  FileFinderScanResult? get scanResult => _scanResult;

  /// Distinct parent folders discovered in the latest scan.
  List<String> get availableFolders => _availableFolders;

  /// Filtered and sorted items for the Biggest Files view.
  List<ScannedFileItem> get biggestFiles => _biggestVisible;

  /// Filtered and sorted items for the Forgotten Files view.
  List<ScannedFileItem> get forgottenFiles => _forgottenVisible;

  /// Currently visible items for whichever file-finder tab is active.
  List<ScannedFileItem> get activeVisibleFiles =>
      _activeTab == CleanupTab.forgottenFiles
          ? _forgottenVisible
          : _biggestVisible;

  /// Selected file type filter (`null` means all types).
  StorageCategory? get selectedCategory => _selectedCategory;

  /// Selected folder filter (`null` means all folders).
  String? get selectedFolder => _selectedFolder;

  /// Sort field for Biggest Files.
  FileSortField get biggestSortField => _biggestSortField;

  /// Sort direction for Biggest Files.
  SortDirection get biggestSortDirection => _biggestSortDirection;

  /// Inactivity threshold for Forgotten Files.
  ForgottenPeriod get forgottenPeriod => _forgottenPeriod;

  /// Sub-filter for Forgotten Files.
  ForgottenFilterMode get forgottenFilterMode => _forgottenFilterMode;

  /// Sort field for Forgotten Files.
  FileSortField get forgottenSortField => _forgottenSortField;

  /// Sort direction for Forgotten Files.
  SortDirection get forgottenSortDirection => _forgottenSortDirection;

  /// Active sort field for the current tab.
  FileSortField get activeSortField => _activeTab == CleanupTab.forgottenFiles
      ? _forgottenSortField
      : _biggestSortField;

  /// Active sort direction for the current tab.
  SortDirection get activeSortDirection =>
      _activeTab == CleanupTab.forgottenFiles
          ? _forgottenSortDirection
          : _biggestSortDirection;

  /// Unmodifiable view of selected file paths.
  Set<String> get selectedPaths => Set<String>.unmodifiable(_selectedPaths);

  /// Whether [path] is currently selected.
  bool isSelected(String path) => _selectedPaths.contains(path);

  /// Number of currently selected files.
  int get selectedCount => _selectedPaths.length;

  /// Selected [ScannedFileItem] objects in scan order.
  List<ScannedFileItem> get selectedItems {
    if (_selectedPaths.isEmpty) {
      return const <ScannedFileItem>[];
    }
    return _allFiles
        .where((item) => _selectedPaths.contains(item.path))
        .toList(growable: false);
  }

  /// Total bytes across all currently selected files.
  int get selectedBytes {
    if (_selectedPaths.isEmpty) {
      return 0;
    }
    var sum = 0;
    for (final item in _allFiles) {
      if (_selectedPaths.contains(item.path)) {
        sum += item.sizeBytes;
      }
    }
    return sum;
  }

  /// Item currently open in the preview inspector.
  ScannedFileItem? get inspectedItem => _inspectedItem;

  /// Loaded preview data for [inspectedItem], if available.
  FilePreviewData? get previewData => _previewData;

  /// Whether a preview is currently loading.
  bool get isLoadingPreview => _isLoadingPreview;

  /// Whether a background scan is currently running.
  bool get isScanning => _isScanning;

  /// Whether selected files are currently being moved to Safe Trash.
  bool get isMovingToTrash => _isMovingToTrash;

  /// Whether an Undo restore is currently running.
  bool get isUndoing => _isUndoing;

  /// Result from the most recent Safe Trash move.
  CleanupExecutionResult? get lastResult => _lastResult;

  /// Result from undoing [lastResult].
  CleanupUndoResult? get lastUndoResult => _lastUndoResult;

  /// Latest error message, if any.
  String? get errorMessage => _errorMessage;

  /// Latest informational status message (e.g. from `Show in folder`).
  String? get statusMessage => _statusMessage;

  /// Switches the active Cleanup tab and triggers an initial scan when
  /// entering Biggest Files or Forgotten Files for the first time.
  Future<void> setActiveTab(CleanupTab tab) async {
    if (_activeTab == tab || _disposed) {
      return;
    }
    _activeTab = tab;
    _statusMessage = null;
    notifyListeners();

    if (tab != CleanupTab.junk && !_hasScanned && service != null) {
      await scan();
    }
  }

  /// Scans files in the background using [service].
  Future<void> scan() async {
    if (_disposed || service == null || _isScanning) {
      return;
    }

    _isScanning = true;
    _errorMessage = null;
    _statusMessage = null;
    notifyListeners();

    try {
      final result = await service!.scanFiles();
      if (_disposed) {
        return;
      }
      _hasScanned = true;
      _scanResult = result;
      _allFiles = result.files;
      _selectedPaths.clear();
      _inspectedItem = null;
      _previewData = null;
      _rebuildFolders();
      _recomputeVisibleLists();
    } catch (error) {
      if (!_disposed) {
        _errorMessage = error.toString();
      }
    } finally {
      if (!_disposed) {
        _isScanning = false;
        notifyListeners();
      }
    }
  }

  /// Seeds the controller with pre-scanned files (useful for testing or cached loads).
  void setScannedResult(FileFinderScanResult result) {
    _hasScanned = true;
    _scanResult = result;
    _allFiles = result.files;
    _selectedPaths.clear();
    _inspectedItem = null;
    _previewData = null;
    _rebuildFolders();
    _recomputeVisibleLists();
    notifyListeners();
  }

  /// Updates the storage category filter (`null` = all types).
  void setCategoryFilter(StorageCategory? category) {
    if (_selectedCategory == category) {
      return;
    }
    _selectedCategory = category;
    _recomputeVisibleLists();
    notifyListeners();
  }

  /// Updates the folder filter (`null` = all folders).
  void setFolderFilter(String? folder) {
    if (_selectedFolder == folder) {
      return;
    }
    _selectedFolder = folder;
    _recomputeVisibleLists();
    notifyListeners();
  }

  /// Updates the sort field for the active file-finder tab.
  void setSortField(FileSortField field) {
    if (_activeTab == CleanupTab.forgottenFiles) {
      if (_forgottenSortField == field) {
        return;
      }
      _forgottenSortField = field;
    } else {
      if (_biggestSortField == field) {
        return;
      }
      _biggestSortField = field;
    }
    _recomputeVisibleLists();
    notifyListeners();
  }

  /// Toggles ascending/descending sort direction for the active file-finder tab.
  void toggleSortDirection() {
    if (_activeTab == CleanupTab.forgottenFiles) {
      _forgottenSortDirection =
          _forgottenSortDirection == SortDirection.ascending
              ? SortDirection.descending
              : SortDirection.ascending;
    } else {
      _biggestSortDirection = _biggestSortDirection == SortDirection.ascending
          ? SortDirection.descending
          : SortDirection.ascending;
    }
    _recomputeVisibleLists();
    notifyListeners();
  }

  /// Updates the inactivity period for Forgotten Files.
  void setForgottenPeriod(ForgottenPeriod period) {
    if (_forgottenPeriod == period) {
      return;
    }
    _forgottenPeriod = period;
    _recomputeForgottenList();
    notifyListeners();
  }

  /// Updates the sub-filter mode for Forgotten Files.
  void setForgottenFilterMode(ForgottenFilterMode mode) {
    if (_forgottenFilterMode == mode) {
      return;
    }
    _forgottenFilterMode = mode;
    _recomputeForgottenList();
    notifyListeners();
  }

  /// Toggles selection of [path].
  void toggleSelection(String path, bool selected) {
    if (selected) {
      _selectedPaths.add(path);
    } else {
      _selectedPaths.remove(path);
    }
    notifyListeners();
  }

  /// Selects all currently visible files in the active tab.
  void selectAllVisible() {
    for (final item in activeVisibleFiles) {
      _selectedPaths.add(item.path);
    }
    notifyListeners();
  }

  /// Clears all selected file paths.
  void clearSelection() {
    if (_selectedPaths.isEmpty) {
      return;
    }
    _selectedPaths.clear();
    notifyListeners();
  }

  /// Selects [item] for inspection and loads its local preview if supported.
  Future<void> inspectItem(ScannedFileItem item) async {
    _inspectedItem = item;
    _previewData = null;
    _statusMessage = null;

    if (item.previewKind == FilePreviewKind.none || service == null) {
      _isLoadingPreview = false;
      notifyListeners();
      return;
    }

    final requestId = ++_previewRequestId;
    _isLoadingPreview = true;
    notifyListeners();

    try {
      final preview = await service!.loadPreview(item);
      if (_disposed || requestId != _previewRequestId) {
        return;
      }
      _previewData = preview;
    } catch (error) {
      if (!_disposed && requestId == _previewRequestId) {
        _previewData = FilePreviewData(
          path: item.path,
          kind: FilePreviewKind.none,
          errorMessage: error.toString(),
        );
      }
    } finally {
      if (!_disposed && requestId == _previewRequestId) {
        _isLoadingPreview = false;
        notifyListeners();
      }
    }
  }

  /// Opens the containing folder for [filePath] via [service].
  Future<void> showInFolder(String filePath) async {
    if (_disposed || service == null) {
      return;
    }
    final opened = await service!.showInFolder(filePath);
    if (_disposed) {
      return;
    }
    _statusMessage = opened
        ? 'Opened containing folder.'
        : 'Could not open containing folder on this system.';
    notifyListeners();
  }

  /// Moves currently selected files to Safe Trash.
  ///
  /// Must only be invoked after explicit user confirmation in the UI.
  Future<void> moveSelectedToSafeTrash() async {
    if (_disposed || service == null || _isMovingToTrash) {
      return;
    }
    final itemsToMove = selectedItems;
    if (itemsToMove.isEmpty) {
      return;
    }

    _isMovingToTrash = true;
    _errorMessage = null;
    _statusMessage = null;
    _lastUndoResult = null;
    notifyListeners();

    try {
      final result = await service!.moveToSafeTrash(itemsToMove);
      if (_disposed) {
        return;
      }
      _lastResult = result;
      final movedOriginalPaths =
          result.movedEntries.map((entry) => entry.originalPath).toSet();
      if (movedOriginalPaths.isNotEmpty) {
        _allFiles = _allFiles
            .where((item) => !movedOriginalPaths.contains(item.path))
            .toList(growable: false);
        _selectedPaths.removeAll(movedOriginalPaths);
        if (_inspectedItem != null &&
            movedOriginalPaths.contains(_inspectedItem!.path)) {
          _inspectedItem = null;
          _previewData = null;
        }
        _rebuildFolders();
        _recomputeVisibleLists();
      }
    } catch (error) {
      if (!_disposed) {
        _errorMessage = error.toString();
      }
    } finally {
      if (!_disposed) {
        _isMovingToTrash = false;
        notifyListeners();
      }
    }
  }

  /// Restores files moved in [lastResult] back from Safe Trash.
  Future<void> undoLastMove() async {
    final result = _lastResult;
    if (_disposed ||
        service == null ||
        _isUndoing ||
        result == null ||
        result.isDryRun ||
        result.undone ||
        result.movedEntries.isEmpty) {
      return;
    }

    _isUndoing = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final undoResult = await service!.undoSafeTrash(result);
      if (_disposed) {
        return;
      }
      _lastUndoResult = undoResult;
      if (undoResult.restoredCount > 0) {
        _lastResult = result.copyWith(undone: true);
        // Re-scan so restored files reappear with up-to-date metadata.
        _isUndoing = false;
        notifyListeners();
        await scan();
        return;
      }
    } catch (error) {
      if (!_disposed) {
        _errorMessage = error.toString();
      }
    } finally {
      if (!_disposed) {
        _isUndoing = false;
        notifyListeners();
      }
    }
  }

  void _rebuildFolders() {
    final folderSizes = <String, int>{};
    for (final item in _allFiles) {
      folderSizes[item.folder] = (folderSizes[item.folder] ?? 0) + item.sizeBytes;
    }
    final folders = folderSizes.keys.toList()
      ..sort((a, b) {
        final sizeCmp = (folderSizes[b] ?? 0).compareTo(folderSizes[a] ?? 0);
        return sizeCmp != 0 ? sizeCmp : a.compareTo(b);
      });
    _availableFolders = folders;
    if (_selectedFolder != null && !folderSizes.containsKey(_selectedFolder)) {
      _selectedFolder = null;
    }
  }

  void _recomputeVisibleLists() {
    _recomputeBiggestList();
    _recomputeForgottenList();
  }

  void _recomputeBiggestList() {
    final filtered = _applyCommonFilters(_allFiles);
    _sortList(filtered, _biggestSortField, _biggestSortDirection);
    _biggestVisible = filtered;
  }

  void _recomputeForgottenList() {
    final cutoff = _clock().subtract(_forgottenPeriod.duration);
    final base = _applyCommonFilters(_allFiles);
    final filtered = <ScannedFileItem>[];
    for (final item in base) {
      final untouched = item.isUntouchedSince(cutoff);
      final usedPackage = item.isUsedInstallerOrArchive;
      final matches = switch (_forgottenFilterMode) {
        ForgottenFilterMode.all => untouched || usedPackage,
        ForgottenFilterMode.untouchedOnly => untouched,
        ForgottenFilterMode.usedInstallersAndArchives => usedPackage,
      };
      if (matches) {
        filtered.add(item);
      }
    }
    _sortList(filtered, _forgottenSortField, _forgottenSortDirection);
    _forgottenVisible = filtered;
  }

  List<ScannedFileItem> _applyCommonFilters(List<ScannedFileItem> source) {
    final category = _selectedCategory;
    final folder = _selectedFolder;
    if (category == null && folder == null) {
      return List<ScannedFileItem>.from(source);
    }
    return source.where((item) {
      if (category != null && item.category != category) {
        return false;
      }
      if (folder != null && item.folder != folder) {
        return false;
      }
      return true;
    }).toList();
  }

  static void _sortList(
    List<ScannedFileItem> items,
    FileSortField field,
    SortDirection direction,
  ) {
    final sign = direction == SortDirection.ascending ? 1 : -1;
    items.sort((a, b) {
      final cmp = switch (field) {
        FileSortField.size => a.sizeBytes.compareTo(b.sizeBytes),
        FileSortField.name =>
          a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        FileSortField.type => a.category.label.compareTo(b.category.label),
        FileSortField.folder =>
          a.folder.toLowerCase().compareTo(b.folder.toLowerCase()),
        FileSortField.modifiedAt => a.modifiedAt.compareTo(b.modifiedAt),
        FileSortField.accessedAt =>
          a.lastActivityAt.compareTo(b.lastActivityAt),
      };
      if (cmp != 0) {
        return cmp * sign;
      }
      return a.path.compareTo(b.path);
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
