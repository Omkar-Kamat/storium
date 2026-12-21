import 'package:material_ui/material_ui.dart';

import '../domain/downloads_inbox_models.dart';
import '../domain/downloads_inbox_service.dart';

/// UI state controller for one-by-one triage of the Downloads inbox.
class DownloadsInboxController extends ChangeNotifier {
  /// Creates a [DownloadsInboxController].
  DownloadsInboxController({required this.service});

  /// Underlying Downloads inbox service.
  final DownloadsInboxService service;

  bool _isInitialized = false;
  bool _isLoading = false;
  String? _errorMessage;
  String? _statusMessage;
  String _downloadsPath = '';
  List<DownloadsInboxItem> _items = const <DownloadsInboxItem>[];
  int _currentIndex = 0;
  int _keptCount = 0;
  int _filedCount = 0;
  int _deletedCount = 0;
  final List<DownloadsInboxUndoRecord> _undoStack = <DownloadsInboxUndoRecord>[];

  /// Whether initial load has run.
  bool get isInitialized => _isInitialized;

  /// Whether inbox items are currently loading.
  bool get isLoading => _isLoading;

  /// Latest error message, if any.
  String? get errorMessage => _errorMessage;

  /// Latest status message, if any.
  String? get statusMessage => _statusMessage;

  /// Active Downloads folder path.
  String get downloadsPath => _downloadsPath;

  /// Remaining items in the inbox queue.
  List<DownloadsInboxItem> get items => _items;

  /// Current item index.
  int get currentIndex => _currentIndex;

  /// Currently displayed inbox item, or `null` when caught up.
  DownloadsInboxItem? get currentItem =>
      (_currentIndex >= 0 && _currentIndex < _items.length)
          ? _items[_currentIndex]
          : null;

  /// Number of items kept in this session.
  int get keptCount => _keptCount;

  /// Number of items filed in this session.
  int get filedCount => _filedCount;

  /// Number of items moved to Safe Trash in this session.
  int get deletedCount => _deletedCount;

  /// Whether an action can be undone.
  bool get canUndo => _undoStack.isNotEmpty;

  /// Loads the Downloads folder path and inbox items.
  Future<void> initialize({String? folderPath}) async {
    _isInitialized = true;
    await refresh(folderPath: folderPath);
  }

  /// Reloads the Downloads inbox.
  Future<void> refresh({String? folderPath}) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      _downloadsPath = folderPath ?? await service.getDownloadsFolderPath();
      _items = await service.loadInboxItems(folderPath: _downloadsPath);
      _currentIndex = 0;
    } catch (error) {
      _errorMessage = 'Could not load Downloads inbox: $error';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Changes the watched Downloads folder path and reloads.
  Future<void> changeDownloadsFolder(String path) async {
    await service.setDownloadsFolderPath(path);
    _keptCount = 0;
    _filedCount = 0;
    _deletedCount = 0;
    _undoStack.clear();
    await refresh(folderPath: path);
  }

  /// Marks the current item as Kept and advances to the next arrival.
  void keepCurrent() {
    final item = currentItem;
    if (item == null) {
      return;
    }
    _undoStack.add(
      DownloadsInboxUndoRecord(
        item: item,
        decision: DownloadsInboxDecision.keep,
      ),
    );
    _keptCount++;
    _currentIndex++;
    _statusMessage = 'Kept "${item.name}" in Downloads.';
    notifyListeners();
  }

  /// Files the current item into [destinationDir] and advances.
  Future<void> fileCurrent({required String destinationDir}) async {
    final item = currentItem;
    if (item == null) {
      return;
    }
    _errorMessage = null;
    try {
      final record = await service.fileItem(
        item,
        destinationDir: destinationDir,
      );
      _undoStack.add(record);
      _filedCount++;
      _items = List<DownloadsInboxItem>.of(_items)..removeAt(_currentIndex);
      _statusMessage = 'Filed "${item.name}" to $destinationDir.';
      notifyListeners();
    } catch (error) {
      _errorMessage = 'Could not file "${item.name}": $error';
      notifyListeners();
    }
  }

  /// Moves the current item to Safe Trash and advances.
  Future<void> deleteCurrent() async {
    final item = currentItem;
    if (item == null) {
      return;
    }
    _errorMessage = null;
    try {
      final record = await service.deleteItem(item);
      _undoStack.add(record);
      _deletedCount++;
      _items = List<DownloadsInboxItem>.of(_items)..removeAt(_currentIndex);
      _statusMessage = 'Moved "${item.name}" to Safe Trash.';
      notifyListeners();
    } catch (error) {
      _errorMessage = 'Could not move "${item.name}" to Safe Trash: $error';
      notifyListeners();
    }
  }

  /// Undoes the most recent inbox decision.
  Future<void> undoLast() async {
    if (_undoStack.isEmpty) {
      return;
    }
    final record = _undoStack.removeLast();
    _errorMessage = null;
    try {
      await service.undoAction(record);
      switch (record.decision) {
        case DownloadsInboxDecision.keep:
          _keptCount = (_keptCount - 1).clamp(0, 1 << 30);
          _currentIndex = (_currentIndex - 1).clamp(0, _items.length);
        case DownloadsInboxDecision.file:
          _filedCount = (_filedCount - 1).clamp(0, 1 << 30);
          _items = List<DownloadsInboxItem>.of(_items)
            ..insert(_currentIndex.clamp(0, _items.length), record.item);
        case DownloadsInboxDecision.delete:
          _deletedCount = (_deletedCount - 1).clamp(0, 1 << 30);
          _items = List<DownloadsInboxItem>.of(_items)
            ..insert(_currentIndex.clamp(0, _items.length), record.item);
      }
      _statusMessage = 'Undid action on "${record.item.name}".';
      notifyListeners();
    } catch (error) {
      _errorMessage = 'Could not undo action: $error';
      notifyListeners();
    }
  }

  /// Opens a native folder picker.
  Future<String?> pickFolder({String? initialPath}) {
    return service.pickFolder(initialPath: initialPath ?? _downloadsPath);
  }
}
