import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../../core/database/models/favourite_folder_entry.dart';
import '../../../core/services/learned_filing_preferences_models.dart';
import '../domain/file_inbox_models.dart';
import '../domain/inbox_swipe_review_models.dart';
import '../domain/inbox_swipe_review_service.dart';

/// View-model controller for desktop Swipe Review 2.0 reading from File Inbox.
class InboxSwipeReviewController extends ChangeNotifier {
  /// Creates an [InboxSwipeReviewController].
  InboxSwipeReviewController({
    required this.service,
    required List<FileInboxItem> availableItems,
    InboxSwipeSessionState? resumedSession,
    this.preloadAheadCount = 3,
  }) : _availableByPath = <String, FileInboxItem>{
         for (final item in availableItems) item.path: item,
       } {
    if (resumedSession != null) {
      _restoreFromSession(resumedSession, availableItems);
    } else {
      _queue = List<FileInboxItem>.from(availableItems);
    }
    _preloadWindow();
  }

  /// Backing pure-Dart service for filing, keeping, Recovery, and sessions.
  final InboxSwipeReviewService service;

  /// Number of upcoming cards to preload ahead of [currentItem].
  final int preloadAheadCount;

  final Map<String, FileInboxItem> _availableByPath;

  List<FileInboxItem> _queue = <FileInboxItem>[];
  int _currentIndex = 0;

  final List<FileInboxItem> _reviewTray = <FileInboxItem>[];
  final List<FileInboxItem> _laterItems = <FileInboxItem>[];
  final List<_UndoEntry> _undoStack = <_UndoEntry>[];
  final Set<String> _selectedPaths = <String>{};

  List<FavouriteFolderEntry> _favouriteFolders = const <FavouriteFolderEntry>[];
  InboxReviewMode _viewMode = InboxReviewMode.single;

  int _keptCount = 0;
  int _filedCount = 0;
  int _trashedCount = 0;
  int _savedBytes = 0;

  bool _isInitialized = false;
  bool _isBusy = false;
  String? _errorMessage;
  FilingDestinationSuggestion? _currentSuggestion;
  FilingPreferenceOffer? _pendingOffer;

  static const int _maxCachedPreviews = 120;
  final LinkedHashMap<String, Uint8List?> _preloadedPreviews =
      LinkedHashMap<String, Uint8List?>();
  final Set<String> _loadingPreviews = <String>{};

  /// Total items in the review queue.
  int get totalCount => _queue.length;

  /// Number of items reviewed so far in single-file order.
  int get reviewedCount => _currentIndex.clamp(0, _queue.length);

  /// Normalized progress (`0.0` to `1.0`).
  double get progress => _queue.isEmpty ? 1.0 : reviewedCount / _queue.length;

  /// Current index in [_queue].
  int get currentIndex => _currentIndex;

  /// Whether all queued items have been reviewed.
  bool get isComplete => _currentIndex >= _queue.length;

  /// Current card in focus, or `null` if complete.
  FileInboxItem? get currentItem => isComplete ? null : _queue[_currentIndex];

  /// Remaining unreviewed items (used in Grid mode).
  List<FileInboxItem> get remainingItems => isComplete
      ? const <FileInboxItem>[]
      : List<FileInboxItem>.unmodifiable(_queue.sublist(_currentIndex));

  /// Up to [preloadAheadCount] upcoming cards behind [currentItem].
  List<FileInboxItem> get upcomingItems {
    if (isComplete) {
      return const <FileInboxItem>[];
    }
    final start = _currentIndex + 1;
    final end = (start + preloadAheadCount).clamp(start, _queue.length);
    if (start >= end) {
      return const <FileInboxItem>[];
    }
    return _queue.sublist(start, end);
  }

  /// Items staged in the Review Tray (not yet moved to Recovery).
  List<FileInboxItem> get reviewTray =>
      List<FileInboxItem>.unmodifiable(_reviewTray);

  /// Total size in bytes of items currently staged in the Review Tray.
  int get trayBytes =>
      _reviewTray.fold<int>(0, (sum, item) => sum + item.sizeBytes);

  /// Items deferred with "Later".
  List<FileInboxItem> get laterItems =>
      List<FileInboxItem>.unmodifiable(_laterItems);

  /// Favourite destination folders ordered for display and `1`–`9` shortcuts.
  List<FavouriteFolderEntry> get favouriteFolders => _favouriteFolders;

  /// Current display mode (`single` or `grid`).
  InboxReviewMode get viewMode => _viewMode;

  /// Selected item paths in Grid mode.
  Set<String> get selectedPaths => Set<String>.unmodifiable(_selectedPaths);

  /// Selected [FileInboxItem]s in Grid mode.
  List<FileInboxItem> get selectedItems => remainingItems
      .where((item) => _selectedPaths.contains(item.path))
      .toList(growable: false);

  /// Number of items kept in place in this session.
  int get keptCount => _keptCount;

  /// Number of items filed into folders in this session.
  int get filedCount => _filedCount;

  /// Number of items confirmed moved to Recovery in this session.
  int get trashedCount => _trashedCount;

  /// Total bytes moved to Recovery in this session.
  int get savedBytes => _savedBytes;

  /// Number of undoable steps currently in the undo history.
  int get undoCount => _undoStack.length;

  /// Whether at least one action can be undone.
  bool get canUndo => _undoStack.isNotEmpty;

  /// Whether initial load has completed.
  bool get isInitialized => _isInitialized;

  /// Whether a file operation (move, keep, Recovery) is in progress.
  bool get isBusy => _isBusy;

  /// Latest user-facing error message, if any.
  String? get errorMessage => _errorMessage;

  /// Remembered destination suggestion for [currentItem], if any.
  ///
  /// Suggestions always require explicit user confirmation.
  FilingDestinationSuggestion? get currentSuggestion => _currentSuggestion;

  /// One-time offer to remember a detected filing destination pattern.
  FilingPreferenceOffer? get pendingOffer => _pendingOffer;

  /// Cached thumbnail/preview bytes for [path], if already loaded.
  Uint8List? cachedPreviewFor(String path) => _preloadedPreviews[path];

  /// Loads favourite folders and ensures previews are preloaded.
  Future<void> initialize() async {
    if (_isInitialized) {
      return;
    }
    try {
      _favouriteFolders = await service.getFavouriteFolders();
    } catch (error) {
      _errorMessage = 'Could not load favourite folders: $error';
    } finally {
      _isInitialized = true;
      notifyListeners();
    }
    await _persistSession();
  }

  /// Switches between [InboxReviewMode.single] and [InboxReviewMode.grid].
  void setViewMode(InboxReviewMode mode) {
    if (_viewMode == mode) {
      return;
    }
    _viewMode = mode;
    if (mode == InboxReviewMode.single) {
      _selectedPaths.clear();
    }
    notifyListeners();
    unawaited(_persistSession());
  }

  /// Toggles selection of [path] in Grid mode.
  void toggleSelection(String path) {
    if (_selectedPaths.contains(path)) {
      _selectedPaths.remove(path);
    } else {
      _selectedPaths.add(path);
    }
    notifyListeners();
  }

  /// Selects all remaining items in Grid mode.
  void selectAllRemaining() {
    _selectedPaths
      ..clear()
      ..addAll(remainingItems.map((item) => item.path));
    notifyListeners();
  }

  /// Clears all selected items in Grid mode.
  void clearSelection() {
    if (_selectedPaths.isEmpty) {
      return;
    }
    _selectedPaths.clear();
    notifyListeners();
  }

  /// Stages [currentItem] in the Review Tray and advances to the next card.
  Future<void> removeCurrentToTray() async {
    final item = currentItem;
    if (item == null || _isBusy) {
      return;
    }
    final prevIndex = _currentIndex;
    _reviewTray.add(item);
    _currentIndex++;
    _undoStack.add(
      _UndoEntry(
        decision: InboxSwipeDecision.removeToTray,
        items: <FileInboxItem>[item],
        previousIndex: prevIndex,
        removedQueueIndices: <int>[prevIndex],
      ),
    );
    _preloadWindow();
    notifyListeners();
    await _persistSession();
  }

  /// Marks [currentItem] as kept in place and advances to the next card.
  Future<void> keepCurrent() async {
    final item = currentItem;
    if (item == null || _isBusy) {
      return;
    }
    await _keepItems(<FileInboxItem>[item], advanceSingleIndex: true);
  }

  /// Defers [currentItem] for later and advances to the next card.
  Future<void> deferCurrentLater() async {
    final item = currentItem;
    if (item == null || _isBusy) {
      return;
    }
    final prevIndex = _currentIndex;
    _laterItems.add(item);
    _currentIndex++;
    _undoStack.add(
      _UndoEntry(
        decision: InboxSwipeDecision.later,
        items: <FileInboxItem>[item],
        previousIndex: prevIndex,
        removedQueueIndices: <int>[prevIndex],
      ),
    );
    _preloadWindow();
    notifyListeners();
    await _persistSession();
  }

  /// Stages all [selectedItems] in the Review Tray (Grid batch action).
  Future<void> removeSelectedToTray() async {
    final items = selectedItems;
    if (items.isEmpty || _isBusy) {
      return;
    }
    final prevIndex = _currentIndex;
    final removedIndices = <int>[];
    for (final item in items) {
      final idx = _queue.indexOf(item, _currentIndex);
      if (idx >= 0) {
        removedIndices.add(idx);
      }
      _reviewTray.add(item);
    }
    _removePathsFromRemaining(items.map((e) => e.path).toSet());
    _selectedPaths.clear();
    _undoStack.add(
      _UndoEntry(
        decision: InboxSwipeDecision.removeToTray,
        items: items,
        previousIndex: prevIndex,
        removedQueueIndices: removedIndices,
      ),
    );
    _preloadWindow();
    notifyListeners();
    await _persistSession();
  }

  /// Marks all [selectedItems] as kept in place (Grid batch action).
  Future<void> keepSelected() async {
    final items = selectedItems;
    if (items.isEmpty || _isBusy) {
      return;
    }
    await _keepItems(items, advanceSingleIndex: false);
  }

  /// Files [currentItem] (or [selectedItems] in Grid mode) into favourite folder
  /// at 0-based [index] (mapped from keyboard keys `1`–`9`).
  Future<bool> fileToFavouriteIndex(int index) async {
    if (index < 0 || index >= _favouriteFolders.length) {
      return false;
    }
    final target = _favouriteFolders[index];
    if (_viewMode == InboxReviewMode.grid && _selectedPaths.isNotEmpty) {
      return fileSelectedToFolder(target);
    }
    return fileCurrentToFolder(target);
  }

  /// Files [currentItem] into [target].
  Future<bool> fileCurrentToFolder(FavouriteFolderEntry target) async {
    final item = currentItem;
    if (item == null || _isBusy) {
      return false;
    }
    return _fileItems(
      <FileInboxItem>[item],
      target: target,
      advanceSingleIndex: true,
    );
  }

  /// Explicitly confirms and moves [currentItem] to [currentSuggestion].
  Future<bool> confirmSuggestedMove() async {
    final suggestion = _currentSuggestion;
    final item = currentItem;
    if (suggestion == null || item == null || _isBusy) {
      return false;
    }
    final target = FavouriteFolderEntry(
      path: suggestion.destinationPath,
      label: suggestion.destinationLabel,
      createdAt: DateTime.now().toUtc(),
    );
    return fileCurrentToFolder(target);
  }

  /// Accepts [pendingOffer] and remembers it for future suggestions.
  Future<void> acceptPendingOffer() async {
    final offer = _pendingOffer;
    if (offer == null) {
      return;
    }
    _pendingOffer = null;
    notifyListeners();
    try {
      await service.acceptPreferenceOffer(offer);
      await _refreshSuggestion();
    } catch (error) {
      _errorMessage = 'Could not save learned preference: $error';
      notifyListeners();
    }
  }

  /// Dismisses [pendingOffer] ("Not now") so it is not offered again.
  Future<void> dismissPendingOffer() async {
    final offer = _pendingOffer;
    if (offer == null) {
      return;
    }
    _pendingOffer = null;
    notifyListeners();
    try {
      await service.dismissPreferenceOffer(offer);
    } catch (error) {
      _errorMessage = 'Could not dismiss preference offer: $error';
      notifyListeners();
    }
  }

  /// Files all [selectedItems] into [target].
  Future<bool> fileSelectedToFolder(FavouriteFolderEntry target) async {
    final items = selectedItems;
    if (items.isEmpty || _isBusy) {
      return false;
    }
    return _fileItems(
      items,
      target: target,
      advanceSingleIndex: false,
    );
  }

  /// Files arbitrary [items] (e.g. from drag-and-drop) into [target].
  Future<bool> fileItemsToFolder(
    List<FileInboxItem> items, {
    required FavouriteFolderEntry target,
  }) async {
    if (items.isEmpty || _isBusy) {
      return false;
    }
    final isSingleCurrent =
        items.length == 1 && currentItem?.path == items.first.path;
    return _fileItems(
      items,
      target: target,
      advanceSingleIndex: isSingleCurrent && _viewMode == InboxReviewMode.single,
    );
  }

  /// Undoes the most recent decision on the multi-step undo stack.
  Future<bool> undoLast() async {
    if (_undoStack.isEmpty || _isBusy) {
      return false;
    }
    _isBusy = true;
    _errorMessage = null;
    notifyListeners();

    final entry = _undoStack.removeLast();
    try {
      switch (entry.decision) {
        case InboxSwipeDecision.removeToTray:
          final paths = entry.items.map((e) => e.path).toSet();
          _reviewTray.removeWhere((item) => paths.contains(item.path));
          _restoreItemsToQueue(entry);
        case InboxSwipeDecision.later:
          final paths = entry.items.map((e) => e.path).toSet();
          _laterItems.removeWhere((item) => paths.contains(item.path));
          _restoreItemsToQueue(entry);
        case InboxSwipeDecision.keep:
          await service.undoKeepTokens(entry.keepTokens);
          _keptCount = (_keptCount - entry.items.length).clamp(0, 1 << 30);
          _restoreItemsToQueue(entry);
        case InboxSwipeDecision.fileToFolder:
          await service.undoFiledMoves(entry.filedRecords);
          _filedCount =
              (_filedCount - entry.filedRecords.length).clamp(0, 1 << 30);
          _restoreItemsToQueue(entry);
      }
      _preloadWindow();
      await _persistSession();
      return true;
    } catch (error) {
      _undoStack.add(entry);
      _errorMessage = 'Could not undo: $error';
      return false;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  /// Removes a single [item] from the Review Tray and puts it back into the
  /// remaining queue.
  Future<void> removeFromTray(FileInboxItem item) async {
    if (_isBusy) {
      return;
    }
    final removed = _reviewTray.any((e) => e.path == item.path);
    if (!removed) {
      return;
    }
    _reviewTray.removeWhere((e) => e.path == item.path);
    _queue.insert(_currentIndex.clamp(0, _queue.length), item);
    _preloadWindow();
    notifyListeners();
    await _persistSession();
  }

  /// Moves all items in the Review Tray to Recovery (`SafeTrashService`).
  ///
  /// Callers must obtain explicit user confirmation before invoking this.
  Future<int> confirmMoveTrayToRecovery() async {
    if (_reviewTray.isEmpty || _isBusy) {
      return 0;
    }
    _isBusy = true;
    _errorMessage = null;
    notifyListeners();

    final itemsToMove = List<FileInboxItem>.from(_reviewTray);
    try {
      final tokens = await service.moveTrayToRecovery(itemsToMove);
      final movedPaths = tokens.map((t) => t.item.path).toSet();
      final movedBytes = tokens.fold<int>(
        0,
        (sum, t) => sum + t.item.sizeBytes,
      );
      _reviewTray.removeWhere((item) => movedPaths.contains(item.path));
      _trashedCount += tokens.length;
      _savedBytes += movedBytes;

      // Remove any tray-staging undo entries for items now moved to Recovery.
      _undoStack.removeWhere(
        (entry) =>
            entry.decision == InboxSwipeDecision.removeToTray &&
            entry.items.any((item) => movedPaths.contains(item.path)),
      );

      await _persistSession();
      return tokens.length;
    } catch (error) {
      _errorMessage = 'Could not move items to Recovery: $error';
      return 0;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  /// Picks an existing folder and adds it to favourite folders.
  Future<FavouriteFolderEntry?> pickAndAddFavouriteFolder() async {
    final picked = await service.pickFolder();
    if (picked == null || picked.trim().isEmpty) {
      return null;
    }
    try {
      final added = await service.addFavouriteFolder(path: picked);
      _favouriteFolders = await service.getFavouriteFolders();
      _errorMessage = null;
      notifyListeners();
      return added;
    } catch (error) {
      _errorMessage = 'Could not add folder: $error';
      notifyListeners();
      return null;
    }
  }

  /// Creates a new subfolder inside [parentPath] and adds it to favourites.
  Future<FavouriteFolderEntry?> createAndAddFavouriteFolder({
    required String parentPath,
    required String folderName,
  }) async {
    try {
      final added = await service.createAndAddFavouriteFolder(
        parentPath: parentPath,
        folderName: folderName,
      );
      _favouriteFolders = await service.getFavouriteFolders();
      _errorMessage = null;
      notifyListeners();
      return added;
    } catch (error) {
      _errorMessage = 'Could not create folder: $error';
      notifyListeners();
      return null;
    }
  }

  /// Removes [path] from favourite folders (keeps the folder on disk).
  Future<void> removeFavouriteFolder(String path) async {
    try {
      await service.removeFavouriteFolder(path);
      _favouriteFolders = await service.getFavouriteFolders();
      notifyListeners();
    } catch (error) {
      _errorMessage = 'Could not remove favourite folder: $error';
      notifyListeners();
    }
  }

  /// Loads preview thumbnail bytes for [item].
  Future<Uint8List?> loadPreviewBytes(FileInboxItem item) async {
    if (_preloadedPreviews.containsKey(item.path)) {
      final cached = _preloadedPreviews.remove(item.path);
      _preloadedPreviews[item.path] = cached;
      return cached;
    }
    if (_loadingPreviews.contains(item.path)) {
      return null;
    }
    _loadingPreviews.add(item.path);
    try {
      final bytes = await service.loadPreviewBytes(item);
      _cachePreview(item.path, bytes);
      notifyListeners();
      return bytes;
    } finally {
      _loadingPreviews.remove(item.path);
    }
  }

  /// Loads full-size preview data for [item].
  Future<InboxFullPreviewData> loadFullPreview(FileInboxItem item) {
    return service.loadFullPreview(item);
  }

  /// Brings all "Later" items back to the end of the queue for review.
  Future<void> reviewLaterItemsNow() async {
    if (_laterItems.isEmpty) {
      return;
    }
    _queue.addAll(_laterItems);
    _laterItems.clear();
    _preloadWindow();
    notifyListeners();
    await _persistSession();
  }

  /// Opens [item]'s parent folder in the desktop file manager.
  Future<void> openInFolder(FileInboxItem item) {
    return service.openInFolder(item.path);
  }

  Future<void> _keepItems(
    List<FileInboxItem> items, {
    required bool advanceSingleIndex,
  }) async {
    _isBusy = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final tokens = await service.keepItemsInPlace(items);
      final prevIndex = _currentIndex;
      if (advanceSingleIndex) {
        _currentIndex++;
        _undoStack.add(
          _UndoEntry(
            decision: InboxSwipeDecision.keep,
            items: items,
            previousIndex: prevIndex,
            removedQueueIndices: <int>[prevIndex],
            keepTokens: tokens,
          ),
        );
      } else {
        final paths = items.map((e) => e.path).toSet();
        final removedIndices = <int>[];
        for (var i = _currentIndex; i < _queue.length; i++) {
          if (paths.contains(_queue[i].path)) {
            removedIndices.add(i);
          }
        }
        _removePathsFromRemaining(paths);
        _selectedPaths.removeAll(paths);
        _undoStack.add(
          _UndoEntry(
            decision: InboxSwipeDecision.keep,
            items: items,
            previousIndex: prevIndex,
            removedQueueIndices: removedIndices,
            keepTokens: tokens,
          ),
        );
      }
      _keptCount += tokens.length;
      _preloadWindow();
      await _persistSession();
    } catch (error) {
      _errorMessage = 'Could not keep files: $error';
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<bool> _fileItems(
    List<FileInboxItem> items, {
    required FavouriteFolderEntry target,
    required bool advanceSingleIndex,
  }) async {
    _isBusy = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final result = await service.fileItemsToFolder(items, target: target);
      if (result.failures.isNotEmpty) {
        _errorMessage = result.failures.join('\n');
      }
      if (result.moved.isEmpty) {
        return false;
      }

      final movedItems = result.moved.map((r) => r.item).toList(growable: false);
      final movedPaths = movedItems.map((e) => e.path).toSet();
      final prevIndex = _currentIndex;

      if (advanceSingleIndex && movedItems.length == 1) {
        _currentIndex++;
        _undoStack.add(
          _UndoEntry(
            decision: InboxSwipeDecision.fileToFolder,
            items: movedItems,
            previousIndex: prevIndex,
            removedQueueIndices: <int>[prevIndex],
            filedRecords: result.moved,
          ),
        );
      } else {
        final removedIndices = <int>[];
        for (var i = _currentIndex; i < _queue.length; i++) {
          if (movedPaths.contains(_queue[i].path)) {
            removedIndices.add(i);
          }
        }
        _removePathsFromRemaining(movedPaths);
        _selectedPaths.removeAll(movedPaths);
        _undoStack.add(
          _UndoEntry(
            decision: InboxSwipeDecision.fileToFolder,
            items: movedItems,
            previousIndex: prevIndex,
            removedQueueIndices: removedIndices,
            filedRecords: result.moved,
          ),
        );
      }

      _filedCount += result.moved.length;
      if (result.preferenceOffer != null) {
        _pendingOffer = result.preferenceOffer;
      }
      _preloadWindow();
      await _persistSession();
      return result.failures.isEmpty;
    } catch (error) {
      _errorMessage = 'Could not file items: $error';
      return false;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  void _removePathsFromRemaining(Set<String> paths) {
    final prefix = _queue.sublist(0, _currentIndex);
    final suffix = _queue
        .sublist(_currentIndex)
        .where((item) => !paths.contains(item.path))
        .toList();
    _queue = <FileInboxItem>[...prefix, ...suffix];
  }

  void _restoreItemsToQueue(_UndoEntry entry) {
    if (entry.previousIndex < _currentIndex) {
      _currentIndex = entry.previousIndex.clamp(0, _queue.length);
      return;
    }
    // Batch items were removed from remaining suffix; re-insert at currentIndex.
    final existingPaths = _queue.map((e) => e.path).toSet();
    final toInsert = entry.items
        .where((item) => !existingPaths.contains(item.path))
        .toList(growable: false);
    _queue.insertAll(_currentIndex.clamp(0, _queue.length), toInsert);
  }

  void _restoreFromSession(
    InboxSwipeSessionState session,
    List<FileInboxItem> availableItems,
  ) {
    final rebuilt = <FileInboxItem>[];
    var adjustedIndex = 0;
    for (var i = 0; i < session.queuePaths.length; i++) {
      final item = _availableByPath[session.queuePaths[i]];
      if (item != null) {
        if (i < session.currentIndex) {
          adjustedIndex++;
        }
        rebuilt.add(item);
      }
    }
    final seen = rebuilt.map((e) => e.path).toSet();
    for (final item in availableItems) {
      if (!seen.contains(item.path) &&
          !session.reviewTrayPaths.contains(item.path) &&
          !session.laterPaths.contains(item.path)) {
        rebuilt.add(item);
      }
    }

    _queue = rebuilt;
    _currentIndex = adjustedIndex.clamp(0, _queue.length);

    for (final path in session.reviewTrayPaths) {
      final item = _availableByPath[path];
      if (item != null) {
        _reviewTray.add(item);
      }
    }
    for (final path in session.laterPaths) {
      final item = _availableByPath[path];
      if (item != null) {
        _laterItems.add(item);
      }
    }

    _keptCount = session.keptCount;
    _filedCount = session.filedCount;
    _trashedCount = session.trashedCount;
    _savedBytes = session.savedBytes;
    _viewMode = session.viewMode;
  }

  Future<void> _persistSession() async {
    final state = InboxSwipeSessionState(
      queuePaths: _queue.map((e) => e.path).toList(growable: false),
      currentIndex: _currentIndex,
      reviewTrayPaths: _reviewTray.map((e) => e.path).toList(growable: false),
      laterPaths: _laterItems.map((e) => e.path).toList(growable: false),
      keptCount: _keptCount,
      filedCount: _filedCount,
      trashedCount: _trashedCount,
      savedBytes: _savedBytes,
      viewMode: _viewMode,
      updatedAt: DateTime.now().toUtc(),
    );
    if (!state.hasPendingWork && _laterItems.isEmpty) {
      await service.clearSessionState();
    } else {
      await service.saveSessionState(state);
    }
  }

  /// Persists the current review session so the user can pause and resume
  /// later (including after closing and reopening the app).
  Future<void> pauseAndSaveSession() async {
    await _persistSession();
  }

  /// Cancels the review session cleanly without moving any staged tray items
  /// to Recovery, and clears the saved session checkpoint.
  Future<void> cancelSession() async {
    _reviewTray.clear();
    _laterItems.clear();
    _selectedPaths.clear();
    _undoStack.clear();
    _currentIndex = _queue.length;
    await service.clearSessionState();
    notifyListeners();
  }

  void _preloadWindow() {
    final targets = <FileInboxItem>[
      ?currentItem,
      ...upcomingItems,
    ];
    for (final item in targets) {
      if (!_preloadedPreviews.containsKey(item.path) &&
          !_loadingPreviews.contains(item.path)) {
        unawaited(loadPreviewBytes(item));
      }
    }
    unawaited(_refreshSuggestion());
  }

  Future<void> _refreshSuggestion() async {
    final item = currentItem;
    if (item == null) {
      if (_currentSuggestion != null) {
        _currentSuggestion = null;
        notifyListeners();
      }
      return;
    }
    try {
      final suggestion = await service.suggestDestination(item);
      if (currentItem?.path != item.path) {
        return;
      }
      _currentSuggestion = suggestion;
      notifyListeners();
    } catch (_) {
      // Non-fatal: suggestions are optional helpers.
    }
  }

  void _cachePreview(String path, Uint8List? bytes) {
    if (_preloadedPreviews.length >= _maxCachedPreviews &&
        !_preloadedPreviews.containsKey(path)) {
      _preloadedPreviews.remove(_preloadedPreviews.keys.first);
    }
    _preloadedPreviews[path] = bytes;
  }
}

class _UndoEntry {
  const _UndoEntry({
    required this.decision,
    required this.items,
    required this.previousIndex,
    required this.removedQueueIndices,
    this.keepTokens = const <FileInboxUndoToken>[],
    this.filedRecords = const <InboxFiledRecord>[],
  });

  final InboxSwipeDecision decision;
  final List<FileInboxItem> items;
  final int previousIndex;
  final List<int> removedQueueIndices;
  final List<FileInboxUndoToken> keepTokens;
  final List<InboxFiledRecord> filedRecords;
}
