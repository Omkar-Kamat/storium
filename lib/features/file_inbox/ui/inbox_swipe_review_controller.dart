import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../../core/database/models/favourite_folder_entry.dart';
import '../../../core/services/learned_filing_preferences_models.dart';
import '../../media_review/domain/media_models.dart';
import '../../media_review/domain/smart_session_models.dart';
import '../../media_review/domain/smart_session_service.dart';
import '../domain/file_inbox_models.dart';
import '../domain/inbox_swipe_review_models.dart';
import '../domain/inbox_swipe_review_service.dart';
import '../domain/review_item_grouper.dart';

/// Unified view-model controller for Swipe, Grid, and Filmstrip review.
///
/// All review decisions (Remove, Keep, File to folder, Later) are staged in
/// memory and persisted for session resumption without mutating files on disk
/// until the user explicitly commits them after reviewing the final summary.
class InboxSwipeReviewController extends ChangeNotifier {
  /// Creates an [InboxSwipeReviewController].
  InboxSwipeReviewController({
    required this.service,
    required List<FileInboxItem> availableItems,
    this.smartSessionService,
    InboxSwipeSessionState? resumedSession,
    this.preloadAheadCount = 3,
  }) : _allAvailableItems = List<FileInboxItem>.unmodifiable(availableItems),
       _availableByPath = <String, FileInboxItem>{
         for (final item in availableItems) item.path: item,
       } {
    if (resumedSession != null) {
      _restoreFromSession(resumedSession, availableItems);
    } else {
      _queue = List<FileInboxItem>.from(availableItems);
    }
    _rebuildGroups();
    _preloadWindow();
  }

  /// Backing pure-Dart service for filing, keeping, Recovery, and sessions.
  final InboxSwipeReviewService service;

  /// Optional pure-Dart smart session service for curated review decks.
  final SmartSessionService? smartSessionService;

  /// Number of upcoming cards to preload ahead of [currentItem].
  final int preloadAheadCount;

  final List<FileInboxItem> _allAvailableItems;
  final Map<String, FileInboxItem> _availableByPath;

  List<FileInboxItem> _queue = <FileInboxItem>[];
  int _currentIndex = 0;

  final List<FileInboxItem> _reviewTray = <FileInboxItem>[];
  final List<FileInboxItem> _stagedKeeps = <FileInboxItem>[];
  final Map<String, StagedFileDecision> _stagedFiles =
      <String, StagedFileDecision>{};
  final List<FileInboxItem> _laterItems = <FileInboxItem>[];

  final List<_StagedAction> _undoStack = <_StagedAction>[];
  final List<_StagedAction> _redoStack = <_StagedAction>[];
  final Set<String> _selectedPaths = <String>{};

  List<FavouriteFolderEntry> _favouriteFolders = const <FavouriteFolderEntry>[];
  InboxReviewMode _viewMode = InboxReviewMode.single;
  bool _isGroupedMode = false;
  List<ReviewGroup> _groups = const <ReviewGroup>[];

  List<SmartSessionSummary> _smartSessions = const <SmartSessionSummary>[];
  SmartSessionKind? _activeSmartSession;
  Map<String, String> _itemHints = const <String, String>{};
  bool _isLoadingSmartSessions = false;
  Future<void>? _smartSessionsFuture;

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

  /// All items originally supplied to this review workspace.
  List<FileInboxItem> get allAvailableItems => _allAvailableItems;

  /// Ordered items in the current review queue.
  List<FileInboxItem> get queueItems => List<FileInboxItem>.unmodifiable(_queue);

  /// Total items in the review queue.
  int get totalCount => _queue.length;

  /// Number of items reviewed so far in queue order.
  int get reviewedCount => _currentIndex.clamp(0, _queue.length);

  /// Normalized progress (`0.0` to `1.0`).
  double get progress => _queue.isEmpty ? 1.0 : reviewedCount / _queue.length;

  /// Current index in [_queue].
  int get currentIndex => _currentIndex;

  /// Whether all queued items have been reviewed.
  bool get isComplete => _currentIndex >= _queue.length;

  /// Current item in focus, or `null` if complete.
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

  /// Items staged to be marked as kept in place on commit.
  List<FileInboxItem> get stagedKeeps =>
      List<FileInboxItem>.unmodifiable(_stagedKeeps);

  /// Items staged to be filed into favourite folders on commit.
  List<StagedFileDecision> get stagedFiles =>
      List<StagedFileDecision>.unmodifiable(_stagedFiles.values);

  /// Total number of staged decisions awaiting commit.
  int get stagedActionCount =>
      _reviewTray.length + _stagedKeeps.length + _stagedFiles.length;

  /// Whether any staged decision is waiting to be committed.
  bool get hasStagedChanges => stagedActionCount > 0;

  /// Total size in bytes of items currently staged in the Review Tray.
  int get trayBytes =>
      _reviewTray.fold<int>(0, (sum, item) => sum + item.sizeBytes);

  /// Items deferred with "Later".
  List<FileInboxItem> get laterItems =>
      List<FileInboxItem>.unmodifiable(_laterItems);

  /// Favourite destination folders ordered for display and `1`–`9` shortcuts.
  List<FavouriteFolderEntry> get favouriteFolders => _favouriteFolders;

  /// Current display mode (`single`, `grid`, or `filmstrip`).
  InboxReviewMode get viewMode => _viewMode;

  /// Whether grouped review of related/similar items is enabled.
  bool get isGroupedMode => _isGroupedMode;

  /// Computed groups for the remaining unreviewed items.
  List<ReviewGroup> get groups => _groups;

  /// Group containing [currentItem] when grouped mode is active.
  ReviewGroup? get currentGroup {
    final item = currentItem;
    if (item == null || !_isGroupedMode) {
      return null;
    }
    for (final group in _groups) {
      if (group.items.any((entry) => entry.path == item.path)) {
        return group;
      }
    }
    return null;
  }

  /// Available smart session summaries.
  List<SmartSessionSummary> get smartSessions => _smartSessions;

  /// Currently active smart session kind, or `null` for all items.
  SmartSessionKind? get activeSmartSession => _activeSmartSession;

  /// Whether smart session summaries are currently being computed.
  bool get isLoadingSmartSessions => _isLoadingSmartSessions;

  /// Per-item hint badges (e.g. from Smart Sessions).
  Map<String, String> get itemHints => _itemHints;

  /// Optional hint badge for [path].
  String? hintFor(String path) => _itemHints[path];

  /// Selected item paths in Grid mode.
  Set<String> get selectedPaths => Set<String>.unmodifiable(_selectedPaths);

  /// Selected [FileInboxItem]s in Grid mode.
  List<FileInboxItem> get selectedItems => remainingItems
      .where((item) => _selectedPaths.contains(item.path))
      .toList(growable: false);

  /// Number of items committed as kept in place in this session.
  int get keptCount => _keptCount;

  /// Number of items committed as filed into folders in this session.
  int get filedCount => _filedCount;

  /// Number of items committed to Recovery in this session.
  int get trashedCount => _trashedCount;

  /// Total bytes committed to Recovery in this session.
  int get savedBytes => _savedBytes;

  /// Number of undoable steps currently in the undo history.
  int get undoCount => _undoStack.length;

  /// Whether at least one staged action can be undone.
  bool get canUndo => _undoStack.isNotEmpty;

  /// Number of redoable steps currently in the redo history.
  int get redoCount => _redoStack.length;

  /// Whether at least one undone action can be redone.
  bool get canRedo => _redoStack.isNotEmpty;

  /// Whether initial load has completed.
  bool get isInitialized => _isInitialized;

  /// Whether a file commit or smart-session build is in progress.
  bool get isBusy => _isBusy;

  /// Latest user-facing error message, if any.
  String? get errorMessage => _errorMessage;

  /// Remembered destination suggestion for [currentItem], if any.
  FilingDestinationSuggestion? get currentSuggestion => _currentSuggestion;

  /// One-time offer to remember a detected filing destination pattern.
  FilingPreferenceOffer? get pendingOffer => _pendingOffer;

  /// Cached thumbnail/preview bytes for [path], if already loaded.
  Uint8List? cachedPreviewFor(String path) => _preloadedPreviews[path];

  /// Returns the currently staged decision for [path], if any.
  InboxSwipeDecision? stagedDecisionFor(String path) {
    if (_reviewTray.any((e) => e.path == path)) {
      return InboxSwipeDecision.removeToTray;
    }
    if (_stagedKeeps.any((e) => e.path == path)) {
      return InboxSwipeDecision.keep;
    }
    if (_stagedFiles.containsKey(path)) {
      return InboxSwipeDecision.fileToFolder;
    }
    if (_laterItems.any((e) => e.path == path)) {
      return InboxSwipeDecision.later;
    }
    return null;
  }

  /// Returns the staged destination label for [path], if staged for filing.
  String? stagedTargetLabelFor(String path) => _stagedFiles[path]?.target.label;

  /// Loads favourite folders, smart session summaries, and preloads previews.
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
    if (smartSessionService != null && _allAvailableItems.isNotEmpty) {
      unawaited(loadSmartSessions());
    }
    await _persistSession();
  }

  /// Computes smart session summaries from [_allAvailableItems].
  Future<void> loadSmartSessions() async {
    final smart = smartSessionService;
    if (smart == null) {
      return;
    }
    if (_smartSessionsFuture != null) {
      return _smartSessionsFuture;
    }
    _isLoadingSmartSessions = true;
    notifyListeners();
    final future = () async {
      try {
        final mediaItems = _allAvailableItems
            .map(_toMediaItem)
            .toList(growable: false);
        _smartSessions = await smart.buildSessionSummaries(mediaItems);
      } catch (_) {
        // Smart sessions are optional; fail quietly without blocking review.
      } finally {
        _isLoadingSmartSessions = false;
        _smartSessionsFuture = null;
        notifyListeners();
      }
    }();
    _smartSessionsFuture = future;
    return future;
  }

  /// Switches the active review deck to the given [SmartSessionKind].
  Future<void> startSmartSession(SmartSessionKind kind) async {
    final smart = smartSessionService;
    if (smart == null || _isBusy) {
      return;
    }
    _isBusy = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final mediaItems = _allAvailableItems
          .map(_toMediaItem)
          .toList(growable: false);
      final deck = await smart.buildSessionDeck(kind, mediaItems);
      final deckItems = <FileInboxItem>[];
      for (final media in deck.items) {
        final existing = _availableByPath[media.path];
        if (existing != null) {
          deckItems.add(existing);
        }
      }
      _clearStagingAndHistory();
      _queue = deckItems;
      _currentIndex = 0;
      _activeSmartSession = kind;
      _itemHints = deck.itemHints;
      if (kind == SmartSessionKind.duplicates) {
        _isGroupedMode = true;
      }
      _rebuildGroups();
      _preloadWindow();
      await _persistSession();
    } catch (error) {
      _errorMessage = 'Could not load smart session: $error';
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  /// Resets the workspace back to all available items.
  Future<void> resetToAllItems() async {
    if (_isBusy) {
      return;
    }
    _clearStagingAndHistory();
    _queue = List<FileInboxItem>.from(_allAvailableItems);
    _currentIndex = 0;
    _activeSmartSession = null;
    _itemHints = const <String, String>{};
    _rebuildGroups();
    _preloadWindow();
    notifyListeners();
    await _persistSession();
  }

  /// Switches between [InboxReviewMode.single], [InboxReviewMode.grid], and
  /// [InboxReviewMode.filmstrip], preserving progress and staged decisions.
  void setViewMode(InboxReviewMode mode) {
    if (_viewMode == mode) {
      return;
    }
    _viewMode = mode;
    if (mode != InboxReviewMode.grid) {
      _selectedPaths.clear();
    }
    notifyListeners();
    unawaited(_persistSession());
  }

  /// Toggles grouped review of related and similar items.
  void setGroupedMode(bool enabled) {
    if (_isGroupedMode == enabled) {
      return;
    }
    _isGroupedMode = enabled;
    _rebuildGroups();
    notifyListeners();
    unawaited(_persistSession());
  }

  /// Focuses the item at [index] in [_queue] (used by Filmstrip navigation).
  void focusIndex(int index) {
    if (_queue.isEmpty) {
      return;
    }
    final clamped = index.clamp(0, _queue.length - 1);
    if (_currentIndex == clamped) {
      return;
    }
    _currentIndex = clamped;
    _preloadWindow();
    notifyListeners();
    unawaited(_persistSession());
  }

  /// Focuses the item matching [path] in [_queue], if present.
  void focusItemByPath(String path) {
    final idx = _queue.indexWhere((item) => item.path == path);
    if (idx >= 0) {
      focusIndex(idx);
    }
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

  /// Selects all items in [group] in Grid mode.
  void selectGroup(ReviewGroup group) {
    for (final item in group.items) {
      _selectedPaths.add(item.path);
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
    await _stageAction(
      decision: InboxSwipeDecision.removeToTray,
      items: <FileInboxItem>[item],
      advanceSingleIndex: true,
    );
  }

  /// Stages [currentItem] as kept in place and advances to the next card.
  Future<void> keepCurrent() async {
    final item = currentItem;
    if (item == null || _isBusy) {
      return;
    }
    await _stageAction(
      decision: InboxSwipeDecision.keep,
      items: <FileInboxItem>[item],
      advanceSingleIndex: true,
    );
  }

  /// Defers [currentItem] for later and advances to the next card.
  Future<void> deferCurrentLater() async {
    final item = currentItem;
    if (item == null || _isBusy) {
      return;
    }
    await _stageAction(
      decision: InboxSwipeDecision.later,
      items: <FileInboxItem>[item],
      advanceSingleIndex: true,
    );
  }

  /// Stages all [selectedItems] in the Review Tray (Grid batch action).
  Future<void> removeSelectedToTray() async {
    final items = selectedItems;
    if (items.isEmpty || _isBusy) {
      return;
    }
    await _stageAction(
      decision: InboxSwipeDecision.removeToTray,
      items: items,
      advanceSingleIndex: false,
    );
  }

  /// Stages all [selectedItems] as kept in place (Grid batch action).
  Future<void> keepSelected() async {
    final items = selectedItems;
    if (items.isEmpty || _isBusy) {
      return;
    }
    await _stageAction(
      decision: InboxSwipeDecision.keep,
      items: items,
      advanceSingleIndex: false,
    );
  }

  /// Stages [decision] for a specific [item] without advancing the stack index.
  Future<void> stageDecisionForItem(
    FileInboxItem item,
    InboxSwipeDecision decision,
  ) async {
    if (_isBusy) {
      return;
    }
    await _stageAction(
      decision: decision,
      items: <FileInboxItem>[item],
      advanceSingleIndex: false,
    );
  }

  /// Stages all items in [group] as kept in place.
  Future<void> keepGroup(ReviewGroup group) async {
    if (group.items.isEmpty || _isBusy) {
      return;
    }
    await _stageAction(
      decision: InboxSwipeDecision.keep,
      items: group.items,
      advanceSingleIndex: false,
    );
  }

  /// Stages all items in [group] in the Review Tray.
  Future<void> removeGroupToTray(ReviewGroup group) async {
    if (group.items.isEmpty || _isBusy) {
      return;
    }
    await _stageAction(
      decision: InboxSwipeDecision.removeToTray,
      items: group.items,
      advanceSingleIndex: false,
    );
  }

  /// Stages the first item in [group] as Keep and stages the rest in the Review Tray.
  Future<void> keepFirstAndRemoveRestInGroup(ReviewGroup group) async {
    if (group.items.length < 2 || _isBusy) {
      return;
    }
    await _stageAction(
      decision: InboxSwipeDecision.keep,
      items: <FileInboxItem>[group.items.first],
      advanceSingleIndex: false,
    );
    await _stageAction(
      decision: InboxSwipeDecision.removeToTray,
      items: group.items.sublist(1),
      advanceSingleIndex: false,
    );
  }

  /// Stages all items in [group] to be filed into [target].
  Future<bool> fileGroupToFolder(
    ReviewGroup group, {
    required FavouriteFolderEntry target,
  }) async {
    if (group.items.isEmpty || _isBusy) {
      return false;
    }
    await _stageAction(
      decision: InboxSwipeDecision.fileToFolder,
      items: group.items,
      targetFolder: target,
      advanceSingleIndex: false,
    );
    return true;
  }

  /// Stages [currentItem] (or [selectedItems] in Grid mode) to be filed into
  /// favourite folder at 0-based [index] (mapped from keyboard keys `1`–`9`).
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

  /// Stages [currentItem] to be filed into [target].
  Future<bool> fileCurrentToFolder(FavouriteFolderEntry target) async {
    final item = currentItem;
    if (item == null || _isBusy) {
      return false;
    }
    await _stageAction(
      decision: InboxSwipeDecision.fileToFolder,
      items: <FileInboxItem>[item],
      targetFolder: target,
      advanceSingleIndex: true,
    );
    return true;
  }

  /// Explicitly confirms and stages [currentItem] to [currentSuggestion].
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

  /// Stages all [selectedItems] to be filed into [target].
  Future<bool> fileSelectedToFolder(FavouriteFolderEntry target) async {
    final items = selectedItems;
    if (items.isEmpty || _isBusy) {
      return false;
    }
    await _stageAction(
      decision: InboxSwipeDecision.fileToFolder,
      items: items,
      targetFolder: target,
      advanceSingleIndex: false,
    );
    return true;
  }

  /// Stages arbitrary [items] (e.g. from drag-and-drop) to be filed into [target].
  Future<bool> fileItemsToFolder(
    List<FileInboxItem> items, {
    required FavouriteFolderEntry target,
  }) async {
    if (items.isEmpty || _isBusy) {
      return false;
    }
    final isSingleCurrent =
        items.length == 1 && currentItem?.path == items.first.path;
    await _stageAction(
      decision: InboxSwipeDecision.fileToFolder,
      items: items,
      targetFolder: target,
      advanceSingleIndex: isSingleCurrent && _viewMode != InboxReviewMode.grid,
    );
    return true;
  }

  /// Undoes the most recent staged decision on the multi-step undo stack
  /// and pushes it onto the redo stack.
  Future<bool> undoLast() async {
    if (_undoStack.isEmpty || _isBusy) {
      return false;
    }
    final entry = _undoStack.removeLast();
    _revertStagedAction(entry);
    _redoStack.add(entry);
    _rebuildGroups();
    _preloadWindow();
    notifyListeners();
    await _persistSession();
    return true;
  }

  /// Redoes the most recently undone staged decision.
  Future<bool> redoLast() async {
    if (_redoStack.isEmpty || _isBusy) {
      return false;
    }
    final entry = _redoStack.removeLast();
    _applyStagedAction(entry);
    _undoStack.add(entry);
    _rebuildGroups();
    _preloadWindow();
    notifyListeners();
    await _persistSession();
    return true;
  }

  /// Removes a single [item] from the Review Tray and puts it back into the
  /// remaining queue.
  Future<void> removeFromTray(FileInboxItem item) async {
    await unstageItem(item.path);
  }

  /// Unstages any staged decision for [path] and returns the item to the queue.
  Future<void> unstageItem(String path) async {
    if (_isBusy) {
      return;
    }
    FileInboxItem? restored;
    final trayIndex = _reviewTray.indexWhere((e) => e.path == path);
    if (trayIndex >= 0) {
      restored = _reviewTray.removeAt(trayIndex);
    }
    final keepIndex = _stagedKeeps.indexWhere((e) => e.path == path);
    if (keepIndex >= 0) {
      restored ??= _stagedKeeps.removeAt(keepIndex);
    }
    final stagedFile = _stagedFiles.remove(path);
    if (stagedFile != null) {
      restored ??= stagedFile.item;
    }
    if (restored == null) {
      return;
    }
    if (!_queue.any((e) => e.path == path)) {
      _queue.insert(_currentIndex.clamp(0, _queue.length), restored);
    }
    _rebuildGroups();
    _preloadWindow();
    notifyListeners();
    await _persistSession();
  }

  /// Builds the final affected-file summary before commit.
  ReviewCommitSummary buildCommitSummary() {
    return ReviewCommitSummary(
      removals: List<FileInboxItem>.unmodifiable(_reviewTray),
      filings: List<StagedFileDecision>.unmodifiable(_stagedFiles.values),
      keeps: List<FileInboxItem>.unmodifiable(_stagedKeeps),
      deferred: List<FileInboxItem>.unmodifiable(_laterItems),
    );
  }

  /// Commits all staged decisions (Recovery moves, folder filings, and keeps)
  /// through the backing [InboxSwipeReviewService].
  ///
  /// Callers must show the final affected-file summary and obtain explicit user
  /// confirmation before invoking this.
  Future<ReviewCommitResult> commitStagedDecisions() async {
    if (!hasStagedChanges || _isBusy) {
      return const ReviewCommitResult();
    }
    _isBusy = true;
    _errorMessage = null;
    notifyListeners();

    var trashed = 0;
    var filed = 0;
    var kept = 0;
    var bytesMovedToRecovery = 0;
    final failures = <String>[];

    try {
      // 1. Move staged removals to Recovery.
      if (_reviewTray.isNotEmpty) {
        final toTrash = List<FileInboxItem>.from(_reviewTray);
        try {
          final tokens = await service.moveTrayToRecovery(toTrash);
          final movedPaths = tokens.map((t) => t.item.path).toSet();
          final movedBytes = tokens.fold<int>(
            0,
            (sum, t) => sum + t.item.sizeBytes,
          );
          _reviewTray.removeWhere((item) => movedPaths.contains(item.path));
          trashed = tokens.length;
          bytesMovedToRecovery = movedBytes;
          _trashedCount += trashed;
          _savedBytes += bytesMovedToRecovery;
        } catch (error) {
          failures.add('Could not move items to Recovery: $error');
        }
      }

      // 2. File staged items grouped by destination folder.
      if (_stagedFiles.isNotEmpty) {
        final byTargetPath = <String, List<StagedFileDecision>>{};
        for (final decision in _stagedFiles.values) {
          byTargetPath
              .putIfAbsent(
                decision.target.path,
                () => <StagedFileDecision>[],
              )
              .add(decision);
        }
        for (final group in byTargetPath.values) {
          final target = group.first.target;
          final items = group.map((e) => e.item).toList(growable: false);
          try {
            final result = await service.fileItemsToFolder(
              items,
              target: target,
            );
            if (result.failures.isNotEmpty) {
              failures.addAll(result.failures);
            }
            for (final moved in result.moved) {
              _stagedFiles.remove(moved.item.path);
            }
            filed += result.moved.length;
            _filedCount += result.moved.length;
            if (result.preferenceOffer != null) {
              _pendingOffer = result.preferenceOffer;
            }
          } catch (error) {
            failures.add('Could not file into "${target.label}": $error');
          }
        }
      }

      // 3. Mark staged keeps in place.
      if (_stagedKeeps.isNotEmpty) {
        final toKeep = List<FileInboxItem>.from(_stagedKeeps);
        try {
          final tokens = await service.keepItemsInPlace(toKeep);
          final keptPaths = tokens.map((t) => t.item.path).toSet();
          _stagedKeeps.removeWhere((item) => keptPaths.contains(item.path));
          kept = tokens.length;
          _keptCount += kept;
        } catch (error) {
          failures.add('Could not keep items: $error');
        }
      }

      if (failures.isNotEmpty) {
        _errorMessage = failures.join('\n');
      }
      _undoStack.clear();
      _redoStack.clear();
      await _persistSession();

      return ReviewCommitResult(
        trashedCount: trashed,
        filedCount: filed,
        keptCount: kept,
        savedBytes: bytesMovedToRecovery,
        failures: failures,
      );
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  /// Legacy helper committing only the Review Tray items to Recovery.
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

      _undoStack.removeWhere(
        (entry) =>
            entry.decision == InboxSwipeDecision.removeToTray &&
            entry.items.any((item) => movedPaths.contains(item.path)),
      );
      _redoStack.removeWhere(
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
    _rebuildGroups();
    _preloadWindow();
    notifyListeners();
    await _persistSession();
  }

  /// Opens [item]'s parent folder in the desktop file manager.
  Future<void> openInFolder(FileInboxItem item) {
    return service.openInFolder(item.path);
  }

  /// Persists the current review session so the user can pause and resume
  /// later (including after closing and reopening the app).
  Future<void> pauseAndSaveSession() async {
    await _persistSession();
  }

  /// Cancels the review session cleanly without modifying any files on disk,
  /// and clears the saved session checkpoint.
  Future<void> cancelSession() async {
    _clearStagingAndHistory();
    _currentIndex = _queue.length;
    _rebuildGroups();
    await service.clearSessionState();
    notifyListeners();
  }

  Future<void> _stageAction({
    required InboxSwipeDecision decision,
    required List<FileInboxItem> items,
    required bool advanceSingleIndex,
    FavouriteFolderEntry? targetFolder,
  }) async {
    final prevIndex = _currentIndex;
    final removedIndices = <int>[];
    if (advanceSingleIndex && items.length == 1) {
      removedIndices.add(prevIndex);
    } else {
      final paths = items.map((e) => e.path).toSet();
      for (var i = _currentIndex; i < _queue.length; i++) {
        if (paths.contains(_queue[i].path)) {
          removedIndices.add(i);
        }
      }
    }

    final action = _StagedAction(
      decision: decision,
      items: List<FileInboxItem>.unmodifiable(items),
      previousIndex: prevIndex,
      removedQueueIndices: removedIndices,
      advanceSingleIndex: advanceSingleIndex && items.length == 1,
      targetFolder: targetFolder,
    );

    _applyStagedAction(action);
    _undoStack.add(action);
    _redoStack.clear();
    _rebuildGroups();
    _preloadWindow();
    notifyListeners();
    await _persistSession();
  }

  void _applyStagedAction(_StagedAction action) {
    final paths = action.items.map((e) => e.path).toSet();
    // Remove from any previous staged bucket first to avoid duplicates.
    _reviewTray.removeWhere((e) => paths.contains(e.path));
    _stagedKeeps.removeWhere((e) => paths.contains(e.path));
    _laterItems.removeWhere((e) => paths.contains(e.path));
    for (final p in paths) {
      _stagedFiles.remove(p);
    }

    switch (action.decision) {
      case InboxSwipeDecision.removeToTray:
        _reviewTray.addAll(action.items);
      case InboxSwipeDecision.keep:
        _stagedKeeps.addAll(action.items);
      case InboxSwipeDecision.later:
        _laterItems.addAll(action.items);
      case InboxSwipeDecision.fileToFolder:
        final target = action.targetFolder!;
        for (final item in action.items) {
          _stagedFiles[item.path] = StagedFileDecision(
            item: item,
            target: target,
          );
        }
    }

    if (action.advanceSingleIndex) {
      _currentIndex = (action.previousIndex + 1).clamp(0, _queue.length);
    } else {
      _removePathsFromRemaining(paths);
      _selectedPaths.removeAll(paths);
    }
  }

  void _revertStagedAction(_StagedAction action) {
    final paths = action.items.map((e) => e.path).toSet();
    switch (action.decision) {
      case InboxSwipeDecision.removeToTray:
        _reviewTray.removeWhere((e) => paths.contains(e.path));
      case InboxSwipeDecision.keep:
        _stagedKeeps.removeWhere((e) => paths.contains(e.path));
      case InboxSwipeDecision.later:
        _laterItems.removeWhere((e) => paths.contains(e.path));
      case InboxSwipeDecision.fileToFolder:
        for (final p in paths) {
          _stagedFiles.remove(p);
        }
    }
    _restoreItemsToQueue(action);
  }

  void _removePathsFromRemaining(Set<String> paths) {
    final prefix = _queue.sublist(0, _currentIndex);
    final suffix = _queue
        .sublist(_currentIndex)
        .where((item) => !paths.contains(item.path))
        .toList();
    _queue = <FileInboxItem>[...prefix, ...suffix];
  }

  void _restoreItemsToQueue(_StagedAction entry) {
    if (entry.advanceSingleIndex && entry.previousIndex < _currentIndex) {
      _currentIndex = entry.previousIndex.clamp(0, _queue.length);
      return;
    }
    final existingPaths = _queue.map((e) => e.path).toSet();
    final toInsert = entry.items
        .where((item) => !existingPaths.contains(item.path))
        .toList(growable: false);
    _queue.insertAll(_currentIndex.clamp(0, _queue.length), toInsert);
  }

  void _clearStagingAndHistory() {
    _reviewTray.clear();
    _stagedKeeps.clear();
    _stagedFiles.clear();
    _laterItems.clear();
    _selectedPaths.clear();
    _undoStack.clear();
    _redoStack.clear();
  }

  void _rebuildGroups() {
    _groups = ReviewItemGrouper.groupItems(
      remainingItems,
      itemHints: _itemHints,
      smartSessionKind: _activeSmartSession,
    );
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

    final stagedPaths = <String>{
      ...session.reviewTrayPaths,
      ...session.laterPaths,
      ...session.stagedKeepPaths,
      ...session.stagedFiles.map((e) => e.filePath),
    };

    final seen = rebuilt.map((e) => e.path).toSet();
    for (final item in availableItems) {
      if (!seen.contains(item.path) && !stagedPaths.contains(item.path)) {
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
    for (final path in session.stagedKeepPaths) {
      final item = _availableByPath[path];
      if (item != null) {
        _stagedKeeps.add(item);
      }
    }
    for (final staged in session.stagedFiles) {
      final item = _availableByPath[staged.filePath];
      if (item != null && staged.folderPath.isNotEmpty) {
        _stagedFiles[staged.filePath] = StagedFileDecision(
          item: item,
          target: FavouriteFolderEntry(
            path: staged.folderPath,
            label: staged.folderLabel.isNotEmpty
                ? staged.folderLabel
                : staged.folderPath.split('/').last,
            createdAt: session.updatedAt,
          ),
        );
      }
    }

    _keptCount = session.keptCount;
    _filedCount = session.filedCount;
    _trashedCount = session.trashedCount;
    _savedBytes = session.savedBytes;
    _viewMode = session.viewMode;
    _isGroupedMode = session.isGrouped;
    if (session.smartSessionKind != null) {
      for (final kind in SmartSessionKind.values) {
        if (kind.storageValue == session.smartSessionKind) {
          _activeSmartSession = kind;
          break;
        }
      }
    }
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
      stagedKeepPaths: _stagedKeeps.map((e) => e.path).toList(growable: false),
      stagedFiles: _stagedFiles.values
          .map(
            (e) => StagedFileTarget(
              filePath: e.item.path,
              folderPath: e.target.path,
              folderLabel: e.target.label,
            ),
          )
          .toList(growable: false),
      smartSessionKind: _activeSmartSession?.storageValue,
      isGrouped: _isGroupedMode,
    );
    if (!state.hasPendingWork && _laterItems.isEmpty) {
      await service.clearSessionState();
    } else {
      await service.saveSessionState(state);
    }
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

  MediaItem _toMediaItem(FileInboxItem item) {
    final mediaType = switch (item.kind) {
      FileInboxKind.photo => MediaType.photo,
      FileInboxKind.video => MediaType.video,
      FileInboxKind.audio => MediaType.audio,
      _ => MediaType.photo,
    };
    return MediaItem(
      path: item.path,
      name: item.name,
      folder: item.folder,
      type: mediaType,
      sizeBytes: item.sizeBytes,
      modifiedAt: item.modifiedAt,
      dateTaken: item.modifiedAt,
      indexedAt: item.detectedAt,
      thumbnailPath: item.thumbnailPath,
    );
  }
}

class _StagedAction {
  const _StagedAction({
    required this.decision,
    required this.items,
    required this.previousIndex,
    required this.removedQueueIndices,
    required this.advanceSingleIndex,
    this.targetFolder,
  });

  final InboxSwipeDecision decision;
  final List<FileInboxItem> items;
  final int previousIndex;
  final List<int> removedQueueIndices;
  final bool advanceSingleIndex;
  final FavouriteFolderEntry? targetFolder;
}
