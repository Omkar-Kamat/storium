import 'package:flutter/foundation.dart';

import '../domain/folder_target_models.dart';
import '../domain/folder_target_service.dart';
import '../domain/media_models.dart';

/// View-model controller managing destination folder targets and safe file
/// moves / undos across both Swipe Review and Grid View.
class FolderTargetsController extends ChangeNotifier {
  /// Creates a [FolderTargetsController].
  FolderTargetsController({
    required this.service,
  });

  /// Pure-Dart service backing target persistence and file moves.
  final FolderTargetService service;

  List<FolderTarget> _targets = const <FolderTarget>[];
  bool _isInitialized = false;
  bool _isBusy = false;
  String? _statusMessage;
  String? _errorMessage;
  List<MovedItemRecord> _lastMovedBatch = const <MovedItemRecord>[];
  int _idCounter = 0;

  /// Configured folder targets, pinned first then ordered by user preference.
  List<FolderTarget> get targets => List<FolderTarget>.unmodifiable(_targets);

  /// Whether saved targets have been loaded from disk.
  bool get isInitialized => _isInitialized;

  /// Whether a file move or undo operation is currently in progress.
  bool get isBusy => _isBusy;

  /// Latest user-facing informational banner message.
  String? get statusMessage => _statusMessage;

  /// Latest user-facing error banner message.
  String? get errorMessage => _errorMessage;

  /// Most recent moved batch available for quick undo from the grid view.
  List<MovedItemRecord> get lastMovedBatch =>
      List<MovedItemRecord>.unmodifiable(_lastMovedBatch);

  /// Whether a grid-level undo is available.
  bool get canUndoLastMove => _lastMovedBatch.isNotEmpty && !_isBusy;

  /// Loads persisted folder targets once.
  Future<void> initialize() async {
    if (_isInitialized) {
      return;
    }
    try {
      _targets = await service.loadTargets();
      _isInitialized = true;
    } catch (error) {
      _errorMessage = 'Failed to load folder targets: $error';
    } finally {
      notifyListeners();
    }
  }

  /// Opens the native folder picker and adds the chosen folder as a target.
  Future<FolderTarget?> pickAndAddTarget({
    String? customName,
    DateSubfolderMode dateSubfolderMode = DateSubfolderMode.none,
  }) async {
    final pickedPath = await service.pickFolder();
    if (pickedPath == null || pickedPath.trim().isEmpty) {
      return null;
    }
    return addTarget(
      path: pickedPath,
      name: customName,
      dateSubfolderMode: dateSubfolderMode,
    );
  }

  /// Adds a folder target for [path] (or returns existing target if duplicate).
  Future<FolderTarget> addTarget({
    required String path,
    String? name,
    DateSubfolderMode dateSubfolderMode = DateSubfolderMode.none,
  }) async {
    final normalized = _normalizePath(path);
    final existing = _targets.where((t) => t.path == normalized).firstOrNull;
    if (existing != null) {
      _statusMessage = 'Folder "${existing.name}" is already in targets.';
      notifyListeners();
      return existing;
    }

    final displayName = (name != null && name.trim().isNotEmpty)
        ? name.trim()
        : _basename(normalized);
    final nextOrder = _targets.length;
    final target = FolderTarget(
      id: 'ft_${DateTime.now().microsecondsSinceEpoch}_${_idCounter++}',
      name: displayName,
      path: normalized,
      sortOrder: nextOrder,
      dateSubfolderMode: dateSubfolderMode,
    );
    _targets = _normalizeAndSort(<FolderTarget>[..._targets, target]);
    await service.saveTargets(_targets);
    notifyListeners();
    return target;
  }

  /// Renames the target matching [id].
  Future<void> renameTarget(String id, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) {
      return;
    }
    _targets = <FolderTarget>[
      for (final target in _targets)
        if (target.id == id) target.copyWith(name: trimmed) else target,
    ];
    await service.saveTargets(_targets);
    notifyListeners();
  }

  /// Toggles pinned state for the target matching [id].
  Future<void> togglePin(String id) async {
    final updated = <FolderTarget>[
      for (final target in _targets)
        if (target.id == id)
          target.copyWith(isPinned: !target.isPinned)
        else
          target,
    ];
    _targets = _normalizeAndSort(updated);
    await service.saveTargets(_targets);
    notifyListeners();
  }

  /// Updates the [DateSubfolderMode] for the target matching [id].
  Future<void> setDateSubfolderMode(String id, DateSubfolderMode mode) async {
    _targets = <FolderTarget>[
      for (final target in _targets)
        if (target.id == id)
          target.copyWith(dateSubfolderMode: mode)
        else
          target,
    ];
    await service.saveTargets(_targets);
    notifyListeners();
  }

  /// Moves target [id] one position earlier within its pinned/unpinned group.
  Future<void> moveTargetUp(String id) async {
    final index = _targets.indexWhere((t) => t.id == id);
    if (index <= 0) {
      return;
    }
    if (_targets[index - 1].isPinned != _targets[index].isPinned) {
      return;
    }
    final updated = List<FolderTarget>.from(_targets);
    final item = updated.removeAt(index);
    updated.insert(index - 1, item);
    _targets = _renumberOrder(updated);
    await service.saveTargets(_targets);
    notifyListeners();
  }

  /// Moves target [id] one position later within its pinned/unpinned group.
  Future<void> moveTargetDown(String id) async {
    final index = _targets.indexWhere((t) => t.id == id);
    if (index < 0 || index >= _targets.length - 1) {
      return;
    }
    if (_targets[index + 1].isPinned != _targets[index].isPinned) {
      return;
    }
    final updated = List<FolderTarget>.from(_targets);
    final item = updated.removeAt(index);
    updated.insert(index + 1, item);
    _targets = _renumberOrder(updated);
    await service.saveTargets(_targets);
    notifyListeners();
  }

  /// Reorders a target from [oldIndex] to [newIndex] (keeping pinned items first).
  Future<void> reorderTarget(int oldIndex, int newIndex) async {
    if (oldIndex < 0 ||
        oldIndex >= _targets.length ||
        newIndex < 0 ||
        newIndex > _targets.length) {
      return;
    }
    var adjustedNew = newIndex;
    if (oldIndex < adjustedNew) {
      adjustedNew -= 1;
    }
    if (oldIndex == adjustedNew) {
      return;
    }
    final updated = List<FolderTarget>.from(_targets);
    final moved = updated.removeAt(oldIndex);
    updated.insert(adjustedNew, moved);
    _targets = _normalizeAndSort(_renumberOrder(updated));
    await service.saveTargets(_targets);
    notifyListeners();
  }

  /// Removes target [id] from the side panel (does not delete any folder on disk).
  Future<void> removeTarget(String id) async {
    final updated = _targets.where((t) => t.id != id).toList();
    _targets = _renumberOrder(updated);
    await service.saveTargets(_targets);
    notifyListeners();
  }

  /// Moves [items] into [target] and updates status/error banners.
  Future<FolderMoveResult> moveItems(
    List<MediaItem> items, {
    required FolderTarget target,
    NameClashPrompt? onNameClash,
  }) async {
    _isBusy = true;
    _statusMessage = null;
    _errorMessage = null;
    notifyListeners();

    try {
      final result = await service.moveItems(
        items,
        target: target,
        onNameClash: onNameClash,
      );
      if (result.movedItems.isNotEmpty) {
        _lastMovedBatch = result.movedItems;
        _statusMessage = result.summaryMessage;
      }
      if (result.hasFailures) {
        _errorMessage = result.failures.first.message;
      } else if (!result.hasMoved && result.skippedPaths.isNotEmpty) {
        _statusMessage = 'Skipped ${result.skippedPaths.length} item(s).';
      }
      return result;
    } catch (error) {
      _errorMessage = 'Failed to move item(s): $error';
      return FolderMoveResult(
        target: target,
        movedItems: const <MovedItemRecord>[],
        skippedPaths: const <String>[],
        failures: <FolderMoveFailure>[
          for (final item in items)
            FolderMoveFailure(
              item: item,
              reason: FolderMoveFailureReason.failed,
              message: _errorMessage!,
            ),
        ],
      );
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  /// Undoes the specified [records].
  Future<FolderUndoResult> undoMoveRecords(List<MovedItemRecord> records) async {
    if (records.isEmpty) {
      return const FolderUndoResult(
        restoredItems: <MovedItemRecord>[],
        failedMessages: <String>[],
      );
    }
    _isBusy = true;
    _statusMessage = null;
    _errorMessage = null;
    notifyListeners();

    try {
      final result = await service.undoMoves(records);
      if (result.restoredItems.isNotEmpty) {
        final restoredPaths = result.restoredItems
            .map((r) => r.originalPath)
            .toSet();
        _lastMovedBatch = _lastMovedBatch
            .where((r) => !restoredPaths.contains(r.originalPath))
            .toList(growable: false);
        _statusMessage = result.restoredItems.length == 1
            ? 'Restored ${result.restoredItems.first.item.name} to original folder.'
            : 'Restored ${result.restoredItems.length} items to original folders.';
      }
      if (result.failedMessages.isNotEmpty) {
        _errorMessage = result.failedMessages.first;
      }
      return result;
    } catch (error) {
      _errorMessage = 'Failed to undo move: $error';
      return FolderUndoResult(
        restoredItems: const <MovedItemRecord>[],
        failedMessages: <String>[_errorMessage!],
      );
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  /// Undoes the most recent grid/batch folder move.
  Future<FolderUndoResult> undoLastMove() {
    return undoMoveRecords(_lastMovedBatch);
  }

  /// Dismisses status and error banners.
  void clearMessages() {
    _statusMessage = null;
    _errorMessage = null;
    notifyListeners();
  }

  List<FolderTarget> _normalizeAndSort(List<FolderTarget> list) {
    final copy = List<FolderTarget>.from(list);
    copy.sort((a, b) {
      if (a.isPinned != b.isPinned) {
        return a.isPinned ? -1 : 1;
      }
      return a.sortOrder.compareTo(b.sortOrder);
    });
    return _renumberOrder(copy);
  }

  List<FolderTarget> _renumberOrder(List<FolderTarget> list) {
    return <FolderTarget>[
      for (var i = 0; i < list.length; i++) list[i].copyWith(sortOrder: i),
    ];
  }

  static String _normalizePath(String path) {
    final trimmed = path.trim();
    if (trimmed.length > 1 && trimmed.endsWith('/')) {
      return trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  static String _basename(String path) {
    final index = path.lastIndexOf('/');
    if (index == -1 || index == path.length - 1) {
      return path;
    }
    return path.substring(index + 1);
  }
}
