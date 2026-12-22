import 'dart:collection';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../external_drives/ui/external_drives_controller.dart';
import '../domain/file_inbox_models.dart';
import '../domain/file_inbox_service.dart';

/// View-model controller for the unified V2 File Inbox screen.
class FileInboxController extends ChangeNotifier {
  /// Creates a [FileInboxController] backed by [service].
  FileInboxController({
    required this.service,
    this.externalDrivesController,
  });

  /// Underlying pure-Dart File Inbox service.
  final FileInboxService service;

  /// Optional external drives controller for disconnect-safe operations.
  final ExternalDrivesController? externalDrivesController;

  static const int _maxCachedPreviews = 200;
  final LinkedHashMap<String, Uint8List?> _previewCache =
      LinkedHashMap<String, Uint8List?>();
  final Set<String> _inFlightPreviews = <String>{};

  List<FileInboxItem> _allItems = const <FileInboxItem>[];
  List<FileInboxItem> _visibleItems = const <FileInboxItem>[];
  FileInboxFilterCounts _filterCounts = const FileInboxFilterCounts();
  List<String> _watchedFolders = const <String>[];

  FileInboxFilter _activeFilter = FileInboxFilter.all;
  FileInboxSort _sortBy = FileInboxSort.newest;
  String _searchQuery = '';
  int _keptCount = 0;
  bool _isInitialized = false;
  bool _isLoading = false;
  bool _isScanning = false;
  String? _errorMessage;
  String? _activeAudioPath;
  FileInboxUndoToken? _lastUndoToken;

  /// All pending items across watched folders.
  List<FileInboxItem> get allItems => _allItems;

  /// Filtered and sorted items currently shown in the list.
  List<FileInboxItem> get visibleItems => _visibleItems;

  /// Counts for each filter chip (`All`, `Photos`, `Videos`, `Files`).
  FileInboxFilterCounts get filterCounts => _filterCounts;

  /// Currently configured watched folders.
  List<String> get watchedFolders => _watchedFolders;

  /// Number of files currently marked kept/reviewed.
  int get keptCount => _keptCount;

  /// Active filter chip.
  FileInboxFilter get activeFilter => _activeFilter;

  /// Active sort order.
  FileInboxSort get sortBy => _sortBy;

  /// Active search query.
  String get searchQuery => _searchQuery;

  /// Whether [initialize] has completed.
  bool get isInitialized => _isInitialized;

  /// Whether initial load is running.
  bool get isLoading => _isLoading;

  /// Whether a folder scan is currently running.
  bool get isScanning => _isScanning;

  /// Latest user-facing error message, if any.
  String? get errorMessage => _errorMessage;

  /// Path of the audio file currently playing inline, or `null`.
  String? get activeAudioPath => _activeAudioPath;

  /// Whether an undoable action is available.
  bool get canUndo => _lastUndoToken != null;

  /// Loads cached inbox items and refreshes watched folders.
  Future<void> initialize() async {
    if (_isInitialized || _isLoading) {
      return;
    }
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final cached = await service.loadInbox();
      _applySnapshot(cached);
    } catch (error) {
      _errorMessage = 'Could not load File Inbox: $error';
    } finally {
      _isLoading = false;
      _isInitialized = true;
      notifyListeners();
    }

    await refresh();
  }

  /// Scans watched folders for new, changed, or removed files.
  Future<void> refresh() async {
    if (_isScanning) {
      return;
    }
    _isScanning = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final stillConnected =
          await externalDrivesController?.verifyActiveDriveConnected() ?? true;
      if (!stillConnected) {
        _errorMessage = externalDrivesController?.disconnectedWarning;
        return;
      }
      final snapshot = await service.scanInbox();
      _applySnapshot(snapshot);
    } catch (error) {
      final stillConnected =
          await externalDrivesController?.verifyActiveDriveConnected() ?? true;
      if (!stillConnected) {
        _errorMessage = externalDrivesController?.disconnectedWarning;
      } else {
        _errorMessage = 'Could not scan folders: $error';
      }
    } finally {
      _isScanning = false;
      notifyListeners();
    }
  }

  /// Sets the active filter chip.
  void setFilter(FileInboxFilter filter) {
    if (_activeFilter == filter) {
      return;
    }
    _activeFilter = filter;
    _recomputeVisible();
    notifyListeners();
  }

  /// Sets the active sort order.
  void setSort(FileInboxSort sort) {
    if (_sortBy == sort) {
      return;
    }
    _sortBy = sort;
    _recomputeVisible();
    notifyListeners();
  }

  /// Updates the search query.
  void setSearchQuery(String query) {
    final normalized = query.trim();
    if (_searchQuery == normalized) {
      return;
    }
    _searchQuery = normalized;
    _recomputeVisible();
    notifyListeners();
  }

  /// Opens a folder picker and adds the selected folder to watched folders.
  Future<bool> pickAndAddWatchedFolder() async {
    final picked = await service.pickFolder(
      initialPath: _watchedFolders.isNotEmpty ? _watchedFolders.first : null,
    );
    if (picked == null || picked.trim().isEmpty) {
      return false;
    }
    await addWatchedFolder(picked);
    return true;
  }

  /// Adds [folderPath] to watched folders and rescans.
  Future<void> addWatchedFolder(String folderPath) async {
    final trimmed = folderPath.trim();
    if (trimmed.isEmpty || _watchedFolders.contains(trimmed)) {
      return;
    }
    final updated = await service.setWatchedFolders(<String>[
      ..._watchedFolders,
      trimmed,
    ]);
    _watchedFolders = updated;
    notifyListeners();
    await refresh();
  }

  /// Removes [folderPath] from watched folders and rescans.
  Future<void> removeWatchedFolder(String folderPath) async {
    final next = _watchedFolders
        .where((p) => p != folderPath)
        .toList(growable: false);
    _watchedFolders = await service.setWatchedFolders(next);
    notifyListeners();
    await refresh();
  }

  /// Keeps [item] where it is and marks it reviewed.
  Future<bool> keepInPlace(FileInboxItem item) async {
    try {
      final stillConnected =
          await externalDrivesController?.verifyActiveDriveConnected() ?? true;
      if (!stillConnected) {
        _errorMessage = externalDrivesController?.disconnectedWarning;
        notifyListeners();
        return false;
      }
      final token = await service.keepInPlace(item);
      _lastUndoToken = token;
      if (_activeAudioPath == item.path) {
        _activeAudioPath = null;
      }
      _allItems = _allItems
          .where((entry) => entry.path != item.path)
          .toList(growable: false);
      _keptCount++;
      _recomputeCountsAndVisible();
      notifyListeners();
      return true;
    } catch (error) {
      _errorMessage = 'Could not mark "${item.name}" as kept: $error';
      notifyListeners();
      return false;
    }
  }

  /// Moves [item] to Recovery (Safe Trash) and removes it from the inbox.
  Future<bool> moveToRecovery(FileInboxItem item) async {
    try {
      final stillConnected =
          await externalDrivesController?.verifyActiveDriveConnected() ?? true;
      if (!stillConnected) {
        _errorMessage = externalDrivesController?.disconnectedWarning;
        notifyListeners();
        return false;
      }
      final token = await service.moveToRecovery(item);
      _lastUndoToken = token;
      if (_activeAudioPath == item.path) {
        _activeAudioPath = null;
      }
      _allItems = _allItems
          .where((entry) => entry.path != item.path)
          .toList(growable: false);
      _recomputeCountsAndVisible();
      notifyListeners();
      return true;
    } catch (error) {
      _errorMessage = 'Could not move "${item.name}" to Recovery: $error';
      notifyListeners();
      return false;
    }
  }

  /// Undoes the most recent keep or Recovery action.
  Future<bool> undoLast() async {
    final token = _lastUndoToken;
    if (token == null) {
      return false;
    }
    try {
      await service.undoAction(token);
      _lastUndoToken = null;
      if (token.kind == FileInboxUndoKind.keep && _keptCount > 0) {
        _keptCount--;
      }
      if (!_allItems.any((entry) => entry.path == token.item.path)) {
        _allItems = <FileInboxItem>[token.item, ..._allItems];
      }
      _recomputeCountsAndVisible();
      notifyListeners();
      return true;
    } catch (error) {
      _errorMessage = 'Could not undo last action: $error';
      notifyListeners();
      return false;
    }
  }

  /// Resets all kept files back to pending so the user can review them again.
  Future<int> requestAnotherReview() async {
    try {
      final count = await service.requestAnotherReview();
      await refresh();
      return count;
    } catch (error) {
      _errorMessage = 'Could not reset reviewed files: $error';
      notifyListeners();
      return 0;
    }
  }

  /// Sets which audio file is currently active for inline playback.
  void setActiveAudioPath(String? path) {
    if (_activeAudioPath == path) {
      return;
    }
    _activeAudioPath = path;
    notifyListeners();
  }

  /// Returns cached preview bytes if already loaded.
  Uint8List? cachedPreviewFor(String path) => _previewCache[path];

  /// Loads preview thumbnail bytes for [item] and caches them in memory.
  Future<Uint8List?> loadPreviewBytes(FileInboxItem item) async {
    if (_previewCache.containsKey(item.path)) {
      return _previewCache[item.path];
    }
    if (_inFlightPreviews.contains(item.path)) {
      return null;
    }
    _inFlightPreviews.add(item.path);
    try {
      final bytes = await service.loadPreviewBytes(item);
      if (_previewCache.length >= _maxCachedPreviews) {
        _previewCache.remove(_previewCache.keys.first);
      }
      _previewCache[item.path] = bytes;
      return bytes;
    } catch (_) {
      return null;
    } finally {
      _inFlightPreviews.remove(item.path);
    }
  }

  /// Opens the folder containing [item] in the desktop file manager.
  Future<void> openInFolder(FileInboxItem item) => service.openInFolder(item.path);

  void _applySnapshot(FileInboxSnapshot snapshot) {
    _allItems = snapshot.items;
    _watchedFolders = snapshot.watchedFolders;
    _keptCount = snapshot.keptCount;
    _recomputeCountsAndVisible();
  }

  void _recomputeCountsAndVisible() {
    _filterCounts = FileInboxFilterCounts.fromItems(_allItems);
    _recomputeVisible();
  }

  void _recomputeVisible() {
    final query = _searchQuery.toLowerCase();
    final filtered = _allItems.where((item) {
      if (!_activeFilter.matches(item.kind)) {
        return false;
      }
      if (query.isNotEmpty) {
        final matchesName = item.name.toLowerCase().contains(query);
        final matchesFolder =
            item.sourceFolderLabel.toLowerCase().contains(query);
        if (!matchesName && !matchesFolder) {
          return false;
        }
      }
      return true;
    }).toList(growable: false);

    filtered.sort((a, b) {
      return switch (_sortBy) {
        FileInboxSort.newest => b.modifiedAt.compareTo(a.modifiedAt),
        FileInboxSort.largest => b.sizeBytes.compareTo(a.sizeBytes),
        FileInboxSort.type => _compareByType(a, b),
      };
    });

    _visibleItems = filtered;
  }

  int _compareByType(FileInboxItem a, FileInboxItem b) {
    final kindDiff = a.kind.sortOrder.compareTo(b.kind.sortOrder);
    if (kindDiff != 0) {
      return kindDiff;
    }
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  }
}
