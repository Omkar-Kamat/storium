import 'dart:collection';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../../core/database/models/favourite_folder_entry.dart';
import '../../../core/services/learned_filing_preferences_models.dart';
import '../../external_drives/ui/external_drives_controller.dart';
import '../domain/file_inbox_models.dart';
import '../domain/file_inbox_service.dart';
import '../domain/inbox_batch_plan_models.dart';
import '../domain/inbox_batch_service.dart';
import '../domain/inbox_sidecar_grouper.dart';

/// View-model controller for the unified V3 Smart Inbox screen.
class FileInboxController extends ChangeNotifier {
  /// Creates a [FileInboxController] backed by [service].
  FileInboxController({
    required this.service,
    this.externalDrivesController,
    this.batchService,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// Underlying pure-Dart File Inbox service.
  final FileInboxService service;

  /// Optional external drives controller for disconnect-safe operations.
  final ExternalDrivesController? externalDrivesController;

  /// Optional batch organisation & Folder Targets service (`INB-03` to `INB-11`).
  final InboxBatchService? batchService;

  final DateTime Function() _clock;

  static const int _maxCachedPreviews = 200;
  final LinkedHashMap<String, Uint8List?> _previewCache =
      LinkedHashMap<String, Uint8List?>();
  final Set<String> _inFlightPreviews = <String>{};

  List<FileInboxItem> _allItems = const <FileInboxItem>[];
  List<FileInboxItem> _visibleItems = const <FileInboxItem>[];
  List<FileInboxGroup> _groupedItems = const <FileInboxGroup>[];
  FileInboxFilterCounts _filterCounts = const FileInboxFilterCounts();
  List<String> _watchedFolders = const <String>[];
  List<FavouriteFolderEntry> _folderTargets = const <FavouriteFolderEntry>[];
  final Set<String> _selectedPaths = <String>{};
  String? _lastSelectedPath;

  FileInboxFilter _activeFilter = FileInboxFilter.all;
  FileInboxSort _sortBy = FileInboxSort.newest;
  FileInboxGroupBy _groupBy = FileInboxGroupBy.none;
  String _searchQuery = '';
  int _keptCount = 0;
  bool _isInitialized = false;
  bool _isLoading = false;
  bool _isScanning = false;
  bool _isExecutingBatch = false;
  String? _errorMessage;
  String? _activeAudioPath;
  FileInboxUndoToken? _lastUndoToken;
  String? _lastBatchOperationId;
  FilingPreferenceOffer? _pendingPreferenceOffer;

  /// All pending items across watched folders.
  List<FileInboxItem> get allItems => _allItems;

  /// Filtered and sorted items currently shown in the list.
  List<FileInboxItem> get visibleItems => _visibleItems;

  /// Filtered and sorted items grouped according to [groupBy] (`INB-02`).
  List<FileInboxGroup> get groupedItems => _groupedItems;

  /// Counts for each filter chip (`All`, `Photos`, `Videos`, `Files`).
  FileInboxFilterCounts get filterCounts => _filterCounts;

  /// Currently configured watched folders.
  List<String> get watchedFolders => _watchedFolders;

  /// Configured Folder Targets (`INB-06`).
  List<FavouriteFolderEntry> get folderTargets => _folderTargets;

  /// Paths of currently selected items (`INB-07`).
  Set<String> get selectedPaths => Set<String>.unmodifiable(_selectedPaths);

  /// Currently selected items in visible order (`INB-07`).
  List<FileInboxItem> get selectedItems => _visibleItems
      .where((item) => _selectedPaths.contains(item.path))
      .toList(growable: false);

  /// Whether [path] is currently selected.
  bool isSelected(String path) => _selectedPaths.contains(path);

  /// Number of files currently marked kept/reviewed.
  int get keptCount => _keptCount;

  /// Active filter chip.
  FileInboxFilter get activeFilter => _activeFilter;

  /// Active sort order.
  FileInboxSort get sortBy => _sortBy;

  /// Active grouping mode (`INB-02`).
  FileInboxGroupBy get groupBy => _groupBy;

  /// Active search query.
  String get searchQuery => _searchQuery;

  /// Whether [initialize] has completed.
  bool get isInitialized => _isInitialized;

  /// Whether initial load is running.
  bool get isLoading => _isLoading;

  /// Whether a folder scan is currently running.
  bool get isScanning => _isScanning;

  /// Whether a batch organisation plan is currently executing.
  bool get isExecutingBatch => _isExecutingBatch;

  /// Latest user-facing error message, if any.
  String? get errorMessage => _errorMessage;

  /// Path of the audio file currently playing inline, or `null`.
  String? get activeAudioPath => _activeAudioPath;

  /// Whether an undoable single-item action is available.
  bool get canUndo => _lastUndoToken != null;

  /// Operation ID of the most recent batch execution, if undoable.
  String? get lastBatchOperationId => _lastBatchOperationId;

  /// Pending local preference offer from recent batch filing, if any.
  FilingPreferenceOffer? get pendingPreferenceOffer => _pendingPreferenceOffer;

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
      await loadFolderTargets();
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

  /// Sets the active grouping mode (`INB-02`).
  void setGroupBy(FileInboxGroupBy groupBy) {
    if (_groupBy == groupBy) {
      return;
    }
    _groupBy = groupBy;
    _recomputeVisible();
    notifyListeners();
  }

  /// Toggles selection for [path], optionally selecting a contiguous range
  /// from the last selected item (`INB-07`).
  void toggleSelection(String path, {bool range = false}) {
    if (range && _lastSelectedPath != null) {
      final startIdx = _visibleItems.indexWhere(
        (e) => e.path == _lastSelectedPath,
      );
      final endIdx = _visibleItems.indexWhere((e) => e.path == path);
      if (startIdx >= 0 && endIdx >= 0) {
        final low = startIdx < endIdx ? startIdx : endIdx;
        final high = startIdx > endIdx ? startIdx : endIdx;
        for (var i = low; i <= high; i++) {
          _selectedPaths.add(_visibleItems[i].path);
        }
        _lastSelectedPath = path;
        notifyListeners();
        return;
      }
    }

    if (!_selectedPaths.add(path)) {
      _selectedPaths.remove(path);
    }
    _lastSelectedPath = path;
    notifyListeners();
  }

  /// Selects all items in [group].
  void selectGroup(FileInboxGroup group) {
    for (final item in group.items) {
      _selectedPaths.add(item.path);
    }
    notifyListeners();
  }

  /// Selects all currently visible items.
  void selectAllVisible() {
    for (final item in _visibleItems) {
      _selectedPaths.add(item.path);
    }
    notifyListeners();
  }

  /// Clears the current selection.
  void clearSelection() {
    if (_selectedPaths.isEmpty) {
      return;
    }
    _selectedPaths.clear();
    _lastSelectedPath = null;
    notifyListeners();
  }

  /// Loads configured Folder Targets (`INB-06`).
  Future<void> loadFolderTargets() async {
    final batch = batchService;
    if (batch == null) {
      return;
    }
    try {
      _folderTargets = await batch.getFolderTargets();
      notifyListeners();
    } catch (_) {
      // Non-fatal; Folder Targets remain empty.
    }
  }

  /// Picks and adds an existing Folder Target.
  Future<FavouriteFolderEntry?> pickAndAddFolderTarget() async {
    final batch = batchService;
    if (batch == null) {
      return null;
    }
    final picked = await batch.pickFolder();
    if (picked == null || picked.trim().isEmpty) {
      return null;
    }
    final added = await batch.addFolderTarget(path: picked);
    _folderTargets = await batch.getFolderTargets();
    notifyListeners();
    return added;
  }

  /// Creates a new directory and registers it as a Folder Target.
  Future<FavouriteFolderEntry?> createAndAddFolderTarget({
    required String parentPath,
    required String folderName,
  }) async {
    final batch = batchService;
    if (batch == null) {
      return null;
    }
    final added = await batch.createFolderTarget(
      parentPath: parentPath,
      folderName: folderName,
    );
    _folderTargets = await batch.getFolderTargets();
    notifyListeners();
    return added;
  }

  /// Removes a Folder Target by [path].
  Future<void> removeFolderTarget(String path) async {
    final batch = batchService;
    if (batch == null) {
      return;
    }
    await batch.removeFolderTarget(path);
    _folderTargets = await batch.getFolderTargets();
    notifyListeners();
  }

  /// Generates a reviewable [InboxBatchPlan] (`INB-04`, `INB-05`, `INB-09`).
  Future<InboxBatchPlan?> buildBatchPlan({
    List<FileInboxItem>? items,
    FavouriteFolderEntry? forcedTarget,
  }) async {
    final batch = batchService;
    if (batch == null) {
      return null;
    }
    final targetItems = items ??
        (_selectedPaths.isNotEmpty ? selectedItems : _visibleItems);
    if (targetItems.isEmpty) {
      return null;
    }
    return batch.buildBatchPlan(targetItems, forcedTarget: forcedTarget);
  }

  /// Re-evaluates conflicts and folder creations for [plan].
  Future<InboxBatchPlan> refreshBatchPlan(InboxBatchPlan plan) {
    return batchService!.refreshPlanConflicts(plan);
  }

  /// Executes an approved [plan] via the shared operation pipeline (`INB-11`).
  Future<InboxBatchExecutionResult?> executeBatchPlan(
    InboxBatchPlan plan, {
    bool acknowledgeSyncFolders = false,
  }) async {
    final batch = batchService;
    if (batch == null || _isExecutingBatch) {
      return null;
    }
    _isExecutingBatch = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final stillConnected =
          await externalDrivesController?.verifyActiveDriveConnected() ?? true;
      if (!stillConnected) {
        _errorMessage = externalDrivesController?.disconnectedWarning;
        return null;
      }
      final result = await batch.executeBatchPlan(
        plan,
        acknowledgeSyncFolders: acknowledgeSyncFolders,
      );
      if (result.supportsBatchUndo && result.operationId != null) {
        _lastBatchOperationId = result.operationId;
      }
      if (result.preferenceOffers.isNotEmpty) {
        _pendingPreferenceOffer = result.preferenceOffers.first;
      }
      _selectedPaths.clear();
      _lastSelectedPath = null;
      await refresh();
      return result;
    } catch (error) {
      _errorMessage = 'Could not apply batch plan: $error';
      return null;
    } finally {
      _isExecutingBatch = false;
      notifyListeners();
    }
  }

  /// Undoes the most recent batch execution (`INB-11`).
  Future<bool> undoLastBatch() async {
    final batch = batchService;
    final opId = _lastBatchOperationId;
    if (batch == null || opId == null) {
      return false;
    }
    try {
      final ok = await batch.undoBatchExecution(opId);
      if (ok) {
        _lastBatchOperationId = null;
        await refresh();
      }
      return ok;
    } catch (error) {
      _errorMessage = 'Could not undo batch plan: $error';
      notifyListeners();
      return false;
    }
  }

  /// Accepts [offer] into local learned filing preferences.
  Future<void> acceptPreferenceOffer(FilingPreferenceOffer offer) async {
    await batchService?.acceptPreferenceOffer(offer);
    _pendingPreferenceOffer = null;
    notifyListeners();
  }

  /// Dismisses [offer] so it is not offered again.
  Future<void> dismissPreferenceOffer(FilingPreferenceOffer offer) async {
    await batchService?.dismissPreferenceOffer(offer);
    _pendingPreferenceOffer = null;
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
    final visibleSet = filtered.map((e) => e.path).toSet();
    _selectedPaths.removeWhere((p) => !visibleSet.contains(p));
    _groupedItems = _buildGroups(filtered);
  }

  List<FileInboxGroup> _buildGroups(List<FileInboxItem> items) {
    if (_groupBy == FileInboxGroupBy.none || items.isEmpty) {
      return <FileInboxGroup>[
        FileInboxGroup(key: 'all', label: 'All files', items: items),
      ];
    }

    final nowLocal = _clock().toLocal();
    final today = DateTime(nowLocal.year, nowLocal.month, nowLocal.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final weekStart = today.subtract(const Duration(days: 7));

    final buckets = <String, List<FileInboxItem>>{};
    final labels = <String, String>{};

    for (final item in items) {
      late final String key;
      late final String label;
      switch (_groupBy) {
        case FileInboxGroupBy.none:
          key = 'all';
          label = 'All files';
        case FileInboxGroupBy.date:
          final localMod = item.modifiedAt.toLocal();
          final day = DateTime(localMod.year, localMod.month, localMod.day);
          if (!day.isBefore(today)) {
            key = 'date_today';
            label = 'Today';
          } else if (!day.isBefore(yesterday)) {
            key = 'date_yesterday';
            label = 'Yesterday';
          } else if (!day.isBefore(weekStart)) {
            key = 'date_week';
            label = 'Last 7 days';
          } else {
            final ym =
                '${localMod.year}-${localMod.month.toString().padLeft(2, '0')}';
            key = 'date_$ym';
            label = ym;
          }
        case FileInboxGroupBy.type:
          key = 'type_${item.kind.storageValue}';
          label = switch (item.kind) {
            FileInboxKind.photo => 'Photos',
            FileInboxKind.video => 'Videos',
            FileInboxKind.audio => 'Audio',
            FileInboxKind.document => 'Documents',
            FileInboxKind.archive => 'Archives',
            FileInboxKind.other => 'Other files',
          };
        case FileInboxGroupBy.source:
          key = 'source_${item.sourceFolderLabel}';
          label = item.sourceFolderLabel;
        case FileInboxGroupBy.metadata:
          final meta = InboxSidecarGrouper.inferMetadataLabel(item);
          key = 'meta_$meta';
          label = meta;
      }
      labels[key] = label;
      (buckets[key] ??= <FileInboxItem>[]).add(item);
    }

    return buckets.entries
        .map(
          (entry) => FileInboxGroup(
            key: entry.key,
            label: labels[entry.key]!,
            items: entry.value,
          ),
        )
        .toList(growable: false);
  }

  int _compareByType(FileInboxItem a, FileInboxItem b) {
    final kindDiff = a.kind.sortOrder.compareTo(b.kind.sortOrder);
    if (kindDiff != 0) {
      return kindDiff;
    }
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  }
}
