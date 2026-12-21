import 'dart:async';

import 'package:flutter/foundation.dart';

import '../domain/folder_target_models.dart';
import '../domain/media_models.dart';
import '../domain/swipe_review_models.dart';
import '../domain/swipe_review_service.dart';

/// Callback invoked when undoing a filed-to-folder decision.
typedef UndoFiledMoveCallback = Future<FolderUndoResult> Function(
  List<MovedItemRecord> records,
);

/// View-model controller for the full-screen Swipe Review card stack.
class SwipeReviewController extends ChangeNotifier {
  /// Creates a [SwipeReviewController].
  SwipeReviewController({
    required List<MediaItem> items,
    required this.service,
    this.preloadAheadCount = 3,
    this.sessionTitle,
    this.itemHints = const <String, String>{},
    this.onItemsTrashed,
    this.onUndoFiledMove,
  }) : _queue = List<MediaItem>.from(items) {
    _preloadWindow();
  }

  /// Backing service for full-resolution loading, thumbnails, and Safe Trash.
  final SwipeReviewService service;

  /// Number of upcoming cards to preload ahead of the current card.
  final int preloadAheadCount;

  /// Optional human-readable title of the active smart review session.
  final String? sessionTitle;

  /// Optional per-path context hints (e.g., blurriness or duplicate similarity).
  final Map<String, String> itemHints;

  /// Optional callback invoked when items are moved to Safe Trash.
  final ValueChanged<List<String>>? onItemsTrashed;

  /// Optional callback invoked when undoing a folder move decision.
  final UndoFiledMoveCallback? onUndoFiledMove;

  List<MediaItem> _queue;
  int _currentIndex = 0;

  final List<MediaItem> _reviewTray = <MediaItem>[];
  final List<MediaItem> _laterItems = <MediaItem>[];
  int _keptCount = 0;
  int _filedCount = 0;
  int _confirmedTrashedCount = 0;
  int _confirmedSavedBytes = 0;

  SwipeUndoRecord? _lastDecision;

  final Map<String, Uint8List?> _preloadedMediaBytes = <String, Uint8List?>{};
  final Set<String> _loadingMediaPaths = <String>{};
  final Map<String, Uint8List?> _trayThumbnails = <String, Uint8List?>{};
  final Set<String> _loadingTrayThumbs = <String>{};

  bool _isTrashing = false;
  SwipeTrashResult? _lastTrashResult;
  String? _errorMessage;

  /// Total number of cards in the current review pass.
  int get totalCount => _queue.length;

  /// Number of cards reviewed so far in this pass.
  int get reviewedCount => _currentIndex.clamp(0, _queue.length);

  /// Normalized progress (`0.0` to `1.0`) through the current deck.
  double get progress => _queue.isEmpty ? 1.0 : reviewedCount / _queue.length;

  /// Current deck index.
  int get currentIndex => _currentIndex;

  /// Whether all cards in the current pass have been reviewed.
  bool get isComplete => _currentIndex >= _queue.length;

  /// Top card currently in focus, or `null` if the deck is complete.
  MediaItem? get currentItem => isComplete ? null : _queue[_currentIndex];

  /// Up to [preloadAheadCount] upcoming cards behind [currentItem].
  List<MediaItem> get upcomingItems {
    if (isComplete) {
      return const <MediaItem>[];
    }
    final start = _currentIndex + 1;
    final end = (start + preloadAheadCount).clamp(start, _queue.length);
    if (start >= end) {
      return const <MediaItem>[];
    }
    return _queue.sublist(start, end);
  }

  /// Items staged in the Review Tray (not yet deleted).
  List<MediaItem> get reviewTray => List<MediaItem>.unmodifiable(_reviewTray);

  /// Items marked "decide later" in the current pass.
  List<MediaItem> get laterItems => List<MediaItem>.unmodifiable(_laterItems);

  /// Count of items kept in the current pass.
  int get keptCount => _keptCount;

  /// Count of items filed into folder targets in the current pass.
  int get filedCount => _filedCount;

  /// Count of items confirmed moved to Safe Trash in this session.
  int get confirmedTrashedCount => _confirmedTrashedCount;

  /// Total items deleted or staged for deletion (confirmed + Review Tray).
  int get deletedCount => _confirmedTrashedCount + _reviewTray.length;

  /// Optional context hint for [item] from the active smart session.
  String? hintFor(MediaItem item) => itemHints[item.path];

  /// Total bytes currently staged in the Review Tray.
  int get trayBytes =>
      _reviewTray.fold<int>(0, (sum, item) => sum + item.sizeBytes);

  /// Running total of space saved (staged in tray + confirmed to Safe Trash).
  int get spaceSavedBytes => _confirmedSavedBytes + trayBytes;

  /// Whether one-step undo is currently available.
  bool get canUndo => _lastDecision != null && !_isTrashing;

  /// Most recent undoable decision, if any.
  SwipeUndoRecord? get lastDecision => _lastDecision;

  /// Whether a Safe Trash batch move is currently in progress.
  bool get isTrashing => _isTrashing;

  /// Result of the most recent `Confirm delete all` action, if any.
  SwipeTrashResult? get lastTrashResult => _lastTrashResult;

  /// Latest user-facing error message, if any.
  String? get errorMessage => _errorMessage;

  /// Returns preloaded image/poster bytes for [item], or `null` while loading.
  Uint8List? preloadedBytesFor(MediaItem item) =>
      _preloadedMediaBytes[item.path];

  /// Whether [item] is currently preloading its media bytes.
  bool isPreloading(MediaItem item) => _loadingMediaPaths.contains(item.path);

  /// Returns cached thumbnail bytes for a [trayItem], triggering load if needed.
  Uint8List? trayThumbnailFor(MediaItem trayItem) {
    if (_trayThumbnails.containsKey(trayItem.path)) {
      return _trayThumbnails[trayItem.path];
    }
    _requestTrayThumbnail(trayItem);
    return null;
  }

  /// Applies [decision] to [currentItem], advances the stack, and preloads
  /// the next [preloadAheadCount] cards.
  void applyDecision(SwipeDecision decision) {
    final item = currentItem;
    if (item == null || _isTrashing) {
      return;
    }

    _lastTrashResult = null;
    _errorMessage = null;
    _lastDecision = SwipeUndoRecord(
      item: item,
      index: _currentIndex,
      decision: decision,
    );

    switch (decision) {
      case SwipeDecision.delete:
        _reviewTray.add(item);
        _requestTrayThumbnail(item);
      case SwipeDecision.keep:
        _keptCount++;
      case SwipeDecision.later:
        _laterItems.add(item);
      case SwipeDecision.filed:
        _filedCount++;
    }

    _currentIndex++;
    _preloadWindow();
    notifyListeners();
  }

  /// Records that [currentItem] was filed into [targetName] via [movedRecord],
  /// advances to the next card, and stores a one-step undo handle.
  void recordFiledDecision(
    MovedItemRecord movedRecord, {
    required String targetName,
  }) {
    final item = currentItem;
    if (item == null || _isTrashing) {
      return;
    }

    _lastTrashResult = null;
    _errorMessage = null;
    _lastDecision = SwipeUndoRecord(
      item: item,
      index: _currentIndex,
      decision: SwipeDecision.filed,
      movedRecord: movedRecord,
      targetName: targetName,
    );
    _filedCount++;
    _currentIndex++;
    _preloadWindow();
    notifyListeners();
  }

  /// Reverses the single most recent swipe or file decision (one-step undo).
  Future<void> undo() async {
    final record = _lastDecision;
    if (record == null || _isTrashing) {
      return;
    }

    if (record.decision == SwipeDecision.filed &&
        onUndoFiledMove != null &&
        record.movedRecord != null) {
      final undoResult = await onUndoFiledMove!(<MovedItemRecord>[
        record.movedRecord!,
      ]);
      if (!undoResult.isCompleteSuccess) {
        _errorMessage = undoResult.failedMessages.isNotEmpty
            ? undoResult.failedMessages.first
            : 'Could not restore ${record.item.name}.';
        notifyListeners();
        return;
      }
    }

    _lastDecision = null;
    _errorMessage = null;

    switch (record.decision) {
      case SwipeDecision.delete:
        _reviewTray.removeWhere((item) => item.path == record.item.path);
        _trayThumbnails.remove(record.item.path);
      case SwipeDecision.keep:
        if (_keptCount > 0) {
          _keptCount--;
        }
      case SwipeDecision.later:
        _laterItems.removeWhere((item) => item.path == record.item.path);
      case SwipeDecision.filed:
        if (_filedCount > 0) {
          _filedCount--;
        }
    }

    _currentIndex = record.index.clamp(0, _queue.length);
    _preloadWindow();
    notifyListeners();
  }

  /// Removes a single [item] from the Review Tray without deleting it.
  void removeFromTray(MediaItem item) {
    if (_isTrashing) {
      return;
    }
    _reviewTray.removeWhere((entry) => entry.path == item.path);
    _trayThumbnails.remove(item.path);
    if (_lastDecision?.item.path == item.path &&
        _lastDecision?.decision == SwipeDecision.delete) {
      _lastDecision = null;
    }
    notifyListeners();
  }

  /// Moves all items currently in the Review Tray to Safe Trash.
  Future<SwipeTrashResult?> confirmDeleteAll() async {
    if (_isTrashing || _reviewTray.isEmpty) {
      return null;
    }

    _isTrashing = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final batch = List<MediaItem>.unmodifiable(_reviewTray);
      final result = await service.confirmDeleteAll(batch);
      _lastTrashResult = result;
      _confirmedTrashedCount += result.trashedCount;
      _confirmedSavedBytes += result.bytesMovedToTrash;

      final trashedSet = result.trashedPaths.toSet();
      _reviewTray.removeWhere((item) => trashedSet.contains(item.path));
      for (final path in trashedSet) {
        _trayThumbnails.remove(path);
      }

      if (_lastDecision != null &&
          trashedSet.contains(_lastDecision!.item.path)) {
        _lastDecision = null;
      }

      if (result.errorMessage != null) {
        _errorMessage = result.errorMessage;
      }

      if (result.trashedPaths.isNotEmpty) {
        onItemsTrashed?.call(result.trashedPaths);
      }

      return result;
    } catch (error) {
      _errorMessage = 'Failed to move items to Safe Trash: $error';
      return null;
    } finally {
      _isTrashing = false;
      notifyListeners();
    }
  }

  /// Starts a new review pass over items previously marked "decide later".
  void reviewLaterItems() {
    if (_laterItems.isEmpty || _isTrashing) {
      return;
    }
    _queue = List<MediaItem>.from(_laterItems);
    _laterItems.clear();
    _currentIndex = 0;
    _lastDecision = null;
    _preloadWindow();
    notifyListeners();
  }

  /// Dismisses the most recent trash confirmation banner.
  void clearTrashResult() {
    _lastTrashResult = null;
    notifyListeners();
  }

  void _preloadWindow() {
    if (_queue.isEmpty) {
      return;
    }

    final windowStart = (_currentIndex - 1).clamp(0, _queue.length);
    final windowEnd =
        (_currentIndex + preloadAheadCount + 1).clamp(0, _queue.length);

    final keepPaths = <String>{
      for (var i = windowStart; i < windowEnd; i++) _queue[i].path,
      if (_lastDecision != null) _lastDecision!.item.path,
    };

    _preloadedMediaBytes.removeWhere((path, _) => !keepPaths.contains(path));

    final preloadEnd =
        (_currentIndex + preloadAheadCount + 1).clamp(0, _queue.length);
    for (var i = _currentIndex; i < preloadEnd; i++) {
      final item = _queue[i];
      if (_preloadedMediaBytes.containsKey(item.path) ||
          _loadingMediaPaths.contains(item.path)) {
        continue;
      }
      _preloadItem(item);
    }
  }

  Future<void> _preloadItem(MediaItem item) async {
    _loadingMediaPaths.add(item.path);
    try {
      final bytes = item.type == MediaType.photo
          ? await service.loadFullImageBytes(item)
          : await service.loadThumbnailBytes(item);
      _preloadedMediaBytes[item.path] = bytes;
    } catch (_) {
      _preloadedMediaBytes[item.path] = null;
    } finally {
      _loadingMediaPaths.remove(item.path);
      notifyListeners();
    }
  }

  Future<void> _requestTrayThumbnail(MediaItem item) async {
    if (_loadingTrayThumbs.contains(item.path)) {
      return;
    }
    _loadingTrayThumbs.add(item.path);
    try {
      final bytes = await service.loadThumbnailBytes(item);
      if (_reviewTray.any((entry) => entry.path == item.path)) {
        _trayThumbnails[item.path] = bytes;
      }
    } catch (_) {
      _trayThumbnails[item.path] = null;
    } finally {
      _loadingTrayThumbs.remove(item.path);
      notifyListeners();
    }
  }
}
