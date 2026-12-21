import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../domain/media_index_service.dart';
import '../domain/media_models.dart';

/// View-model controller for the Media Library index and verification grid.
class MediaLibraryController extends ChangeNotifier {
  /// Creates a [MediaLibraryController].
  MediaLibraryController({
    required this.service,
    this.maxCachedThumbnails = 240,
  });

  /// Backing media index service.
  final MediaIndexService service;

  /// Maximum number of decoded thumbnails kept in RAM at once.
  final int maxCachedThumbnails;

  final LinkedHashMap<String, Uint8List?> _thumbnailCache =
      LinkedHashMap<String, Uint8List?>();
  final Set<String> _loadingThumbnails = <String>{};
  final Map<String, String?> _previewClips = <String, String?>{};
  final Set<String> _generatingPreviews = <String>{};

  StreamSubscription<MediaIndexProgress>? _indexSub;

  MediaLibraryConfig _config = const MediaLibraryConfig();
  List<MediaItem> _allItems = const <MediaItem>[];
  List<MediaItem> _filteredItems = const <MediaItem>[];

  MediaType? _selectedType;
  String _searchQuery = '';
  MediaSortField _sortField = MediaSortField.date;
  bool _ascending = false;

  bool _isInitialized = false;
  bool _isLoading = false;
  bool _isIndexing = false;
  MediaIndexProgress? _progress;
  String? _errorMessage;

  final Set<String> _selectedPaths = <String>{};
  bool _selectionMode = false;

  /// Current included and never-touch excluded folder configuration.
  MediaLibraryConfig get config => _config;

  /// All indexed media items.
  List<MediaItem> get allItems => _allItems;

  /// Filtered and sorted media items for the grid.
  List<MediaItem> get filteredItems => _filteredItems;

  /// Active media type filter, or `null` for all types.
  MediaType? get selectedType => _selectedType;

  /// Active filename/folder search query.
  String get searchQuery => _searchQuery;

  /// Active sort field.
  MediaSortField get sortField => _sortField;

  /// Whether sort order is ascending.
  bool get ascending => _ascending;

  /// Whether initial load has completed.
  bool get isInitialized => _isInitialized;

  /// Whether cached items are loading from disk.
  bool get isLoading => _isLoading;

  /// Whether background indexing is currently running.
  bool get isIndexing => _isIndexing;

  /// Latest indexing progress update.
  MediaIndexProgress? get progress => _progress;

  /// Latest user-facing error message, if any.
  String? get errorMessage => _errorMessage;

  /// Whether multi-select mode is active in the grid view.
  bool get isSelectionMode => _selectionMode || _selectedPaths.isNotEmpty;

  /// Number of currently selected items in the grid view.
  int get selectedCount => _selectedPaths.length;

  /// Currently selected paths in the grid view.
  Set<String> get selectedPaths => Set<String>.unmodifiable(_selectedPaths);

  /// Selected [MediaItem]s in current filtered order.
  List<MediaItem> get selectedItems => _filteredItems
      .where((item) => _selectedPaths.contains(item.path))
      .toList(growable: false);

  /// Returns `true` if [path] is currently selected.
  bool isSelected(String path) => _selectedPaths.contains(path);

  /// Count of indexed items per [MediaType].
  Map<MediaType, int> get typeCounts {
    var photos = 0;
    var videos = 0;
    var audio = 0;
    for (final item in _allItems) {
      switch (item.type) {
        case MediaType.photo:
          photos++;
        case MediaType.video:
          videos++;
        case MediaType.audio:
          audio++;
      }
    }
    return <MediaType, int>{
      MediaType.photo: photos,
      MediaType.video: videos,
      MediaType.audio: audio,
    };
  }

  /// Loads saved folder config and cached index items once.
  Future<void> initialize() async {
    if (_isInitialized || _isLoading) {
      return;
    }
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      _config = await service.loadConfig();
      _allItems = await service.getIndexedItems();
      _rebuildFilteredItems();
      _isInitialized = true;
    } catch (error) {
      _errorMessage = 'Failed to load media index: $error';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Starts or refreshes background media indexing.
  Future<void> startIndexing({bool forceRefresh = false}) async {
    if (_isIndexing) {
      return;
    }
    _isIndexing = true;
    _errorMessage = null;
    _progress = const MediaIndexProgress(
      scannedFiles: 0,
      indexedItems: 0,
      currentFolder: '',
    );
    notifyListeners();

    await _indexSub?.cancel();
    _indexSub = service.indexLibrary(forceRefresh: forceRefresh).listen(
      (update) async {
        _progress = update;
        if (update.isComplete) {
          _allItems = await service.getIndexedItems();
          _rebuildFilteredItems();
          _isIndexing = false;
        }
        notifyListeners();
      },
      onError: (Object error) {
        _isIndexing = false;
        _errorMessage = 'Media indexing failed: $error';
        notifyListeners();
      },
      onDone: () {
        if (_isIndexing) {
          _isIndexing = false;
          notifyListeners();
        }
      },
    );
  }

  /// Cooperatively cancels an active indexing run.
  Future<void> cancelIndexing() async {
    if (!_isIndexing) {
      return;
    }
    await service.cancelIndexing();
  }

  /// Opens the native folder picker and adds the folder to included folders.
  Future<void> pickAndAddIncludedFolder() async {
    final picked = await service.pickFolder(
      initialPath: _config.includedFolders.isNotEmpty
          ? _config.includedFolders.first
          : null,
    );
    if (picked == null) {
      return;
    }
    await addIncludedFolder(picked);
  }

  /// Adds [path] to included folders and persists config.
  Future<void> addIncludedFolder(String path) async {
    final trimmed = path.trim();
    if (trimmed.isEmpty || _config.includedFolders.contains(trimmed)) {
      return;
    }
    final updated = _config.copyWith(
      includedFolders: <String>[..._config.includedFolders, trimmed],
    );
    await _saveConfig(updated);
  }

  /// Removes [path] from included folders and persists config.
  Future<void> removeIncludedFolder(String path) async {
    final updated = _config.copyWith(
      includedFolders: _config.includedFolders
          .where((p) => p != path)
          .toList(growable: false),
    );
    await _saveConfig(updated);
  }

  /// Opens the native folder picker and adds the folder to never-touch excluded folders.
  Future<void> pickAndAddExcludedFolder() async {
    final picked = await service.pickFolder();
    if (picked == null) {
      return;
    }
    await addExcludedFolder(picked);
  }

  /// Adds [path] to never-touch excluded folders and persists config.
  Future<void> addExcludedFolder(String path) async {
    final trimmed = path.trim();
    if (trimmed.isEmpty || _config.excludedFolders.contains(trimmed)) {
      return;
    }
    final updated = _config.copyWith(
      excludedFolders: <String>[..._config.excludedFolders, trimmed],
    );
    await _saveConfig(updated);
  }

  /// Removes [path] from never-touch excluded folders and persists config.
  Future<void> removeExcludedFolder(String path) async {
    final updated = _config.copyWith(
      excludedFolders: _config.excludedFolders
          .where((p) => p != path)
          .toList(growable: false),
    );
    await _saveConfig(updated);
  }

  /// Updates the active [MediaType] filter.
  void setTypeFilter(MediaType? type) {
    if (_selectedType == type) {
      return;
    }
    _selectedType = type;
    _rebuildFilteredItems();
    notifyListeners();
  }

  /// Updates the search query.
  void setSearchQuery(String query) {
    if (_searchQuery == query) {
      return;
    }
    _searchQuery = query;
    _rebuildFilteredItems();
    notifyListeners();
  }

  /// Updates the sort field and direction.
  void setSort(MediaSortField field, {bool? ascending}) {
    final nextAsc = ascending ??
        (_sortField == field ? !_ascending : field == MediaSortField.name);
    _sortField = field;
    _ascending = nextAsc;
    _rebuildFilteredItems();
    notifyListeners();
  }

  /// Toggles multi-select mode in the grid view (clearing selection when off).
  void toggleSelectionMode() {
    _selectionMode = !_selectionMode;
    if (!_selectionMode) {
      _selectedPaths.clear();
    }
    notifyListeners();
  }

  /// Toggles selection of [item] in the grid view.
  void toggleItemSelection(MediaItem item) {
    if (_selectedPaths.contains(item.path)) {
      _selectedPaths.remove(item.path);
    } else {
      _selectedPaths.add(item.path);
      _selectionMode = true;
    }
    notifyListeners();
  }

  /// Selects all items in [filteredItems].
  void selectAllFiltered() {
    _selectionMode = true;
    _selectedPaths
      ..clear()
      ..addAll(_filteredItems.map((item) => item.path));
    notifyListeners();
  }

  /// Clears all selected items and exits selection mode.
  void clearSelection() {
    _selectionMode = false;
    _selectedPaths.clear();
    notifyListeners();
  }

  /// Reloads indexed items from the repository after file moves or undos.
  Future<void> reloadFromRepository() async {
    try {
      _allItems = await service.getIndexedItems();
      final validPaths = _allItems.map((item) => item.path).toSet();
      _selectedPaths.removeWhere((path) => !validPaths.contains(path));
      _rebuildFilteredItems();
      notifyListeners();
    } catch (error) {
      _errorMessage = 'Failed to refresh media index: $error';
      notifyListeners();
    }
  }

  /// Returns cached thumbnail bytes if loaded, or triggers background loading.
  Uint8List? thumbnailBytesFor(MediaItem item) {
    if (_thumbnailCache.containsKey(item.path)) {
      final bytes = _thumbnailCache.remove(item.path);
      _thumbnailCache[item.path] = bytes;
      return bytes;
    }
    if (!_loadingThumbnails.contains(item.path)) {
      _requestThumbnail(item);
    }
    return null;
  }

  /// Whether a thumbnail is currently loading for [path].
  bool isThumbnailLoading(String path) => _loadingThumbnails.contains(path);

  /// Returns cached preview clip path for [item], if generated.
  String? previewClipPathFor(MediaItem item) {
    return _previewClips[item.path] ?? item.previewClipPath;
  }

  /// Whether a preview clip is currently generating for [path].
  bool isGeneratingPreviewClip(String path) =>
      _generatingPreviews.contains(path);

  /// Generates a short preview clip for a video [item] on demand.
  Future<String?> generatePreviewClip(MediaItem item) async {
    if (item.type != MediaType.video) {
      return null;
    }
    final existing = previewClipPathFor(item);
    if (existing != null) {
      return existing;
    }
    if (_generatingPreviews.contains(item.path)) {
      return null;
    }
    _generatingPreviews.add(item.path);
    notifyListeners();

    try {
      final generated = await service.generateVideoPreviewClip(item);
      _previewClips[item.path] = generated;
      return generated;
    } finally {
      _generatingPreviews.remove(item.path);
      notifyListeners();
    }
  }

  /// Opens [path] in the system's default viewer/player.
  Future<void> openInSystemViewer(String path) {
    return service.openInSystemViewer(path);
  }

  /// Removes items moved to Safe Trash from the in-memory library state.
  void removeTrashedPaths(List<String> paths) {
    if (paths.isEmpty) {
      return;
    }
    final removed = paths.toSet();
    _allItems = _allItems
        .where((item) => !removed.contains(item.path))
        .toList(growable: false);
    for (final path in removed) {
      _thumbnailCache.remove(path);
      _previewClips.remove(path);
    }
    _rebuildFilteredItems();
    notifyListeners();
  }

  Future<void> _saveConfig(MediaLibraryConfig updated) async {
    _config = updated;
    await service.saveConfig(updated);
    notifyListeners();
  }

  Future<void> _requestThumbnail(MediaItem item) async {
    _loadingThumbnails.add(item.path);
    try {
      final bytes = await service.loadThumbnailBytes(item);
      _thumbnailCache.remove(item.path);
      _thumbnailCache[item.path] = bytes;
      while (_thumbnailCache.length > maxCachedThumbnails) {
        _thumbnailCache.remove(_thumbnailCache.keys.first);
      }
    } catch (_) {
      _thumbnailCache[item.path] = null;
    } finally {
      _loadingThumbnails.remove(item.path);
      notifyListeners();
    }
  }

  void _rebuildFilteredItems() {
    final query = _searchQuery.trim().toLowerCase();
    final filtered = _allItems.where((item) {
      if (_selectedType != null && item.type != _selectedType) {
        return false;
      }
      if (query.isNotEmpty) {
        final nameMatch = item.name.toLowerCase().contains(query);
        final folderMatch = item.folder.toLowerCase().contains(query);
        if (!nameMatch && !folderMatch) {
          return false;
        }
      }
      return true;
    }).toList(growable: false);

    filtered.sort((a, b) {
      final cmp = switch (_sortField) {
        MediaSortField.date => a.dateTaken.compareTo(b.dateTaken),
        MediaSortField.size => a.sizeBytes.compareTo(b.sizeBytes),
        MediaSortField.name =>
          a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        MediaSortField.type => a.type.index.compareTo(b.type.index),
        MediaSortField.duration =>
          (a.durationMs ?? -1).compareTo(b.durationMs ?? -1),
      };
      if (cmp != 0) {
        return _ascending ? cmp : -cmp;
      }
      return a.path.compareTo(b.path);
    });

    _filteredItems = filtered;
  }

  @override
  void dispose() {
    _indexSub?.cancel();
    super.dispose();
  }
}
