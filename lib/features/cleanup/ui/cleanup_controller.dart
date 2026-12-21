import 'package:flutter/foundation.dart';

import '../domain/cleanup_models.dart';
import '../domain/cleanup_service.dart';

/// View-model managing cleanup category scanning, selection, dry-run,
/// Safe Trash execution, and batch Undo.
class CleanupController extends ChangeNotifier {
  /// Creates a [CleanupController].
  CleanupController({this.cleanupService});

  /// Service used to scan categories, move items to Safe Trash, and undo.
  final CleanupService? cleanupService;

  CleanupScanResult? _scanResult;
  final Set<CleanupCategoryId> _selectedCategoryIds = <CleanupCategoryId>{};
  bool _dryRun = false;
  bool _isScanning = false;
  bool _isCleaning = false;
  bool _isUndoing = false;
  bool _initialized = false;
  bool _disposed = false;
  CleanupExecutionResult? _lastResult;
  CleanupUndoResult? _lastUndoResult;
  String? _errorMessage;

  /// Latest scan result across all seven cleanup categories.
  CleanupScanResult? get scanResult => _scanResult;

  /// Currently selected cleanable category IDs.
  Set<CleanupCategoryId> get selectedCategoryIds =>
      Set<CleanupCategoryId>.unmodifiable(_selectedCategoryIds);

  /// Whether dry-run simulation mode is enabled.
  bool get dryRun => _dryRun;

  /// Whether a category scan is currently running.
  bool get isScanning => _isScanning;

  /// Whether a cleanup or dry-run is currently executing.
  bool get isCleaning => _isCleaning;

  /// Whether an Undo restore is currently executing.
  bool get isUndoing => _isUndoing;

  /// Result from the most recent cleanup or dry-run execution.
  CleanupExecutionResult? get lastResult => _lastResult;

  /// Result from undoing [lastResult], if an Undo was performed.
  CleanupUndoResult? get lastUndoResult => _lastUndoResult;

  /// Non-null when an operation failed unexpectedly.
  String? get errorMessage => _errorMessage;

  /// Selected categories that are eligible for Safe Trash cleanup.
  List<CleanupCategory> get selectedCategories {
    final categories = _scanResult?.categories ?? const <CleanupCategory>[];
    return categories
        .where(
          (category) =>
              !category.requiresAdmin &&
              _selectedCategoryIds.contains(category.id),
        )
        .toList();
  }

  /// Exact list of files that will be removed for the current selection.
  List<CleanupItem> get previewItems {
    final seenPaths = <String>{};
    final items = <CleanupItem>[];
    for (final category in selectedCategories) {
      for (final item in category.items) {
        if (seenPaths.add(item.path)) {
          items.add(item);
        }
      }
    }
    return items;
  }

  /// Total bytes that will be moved to Safe Trash for the current selection.
  int get selectedBytes => previewItems.fold<int>(
        0,
        (sum, item) => sum + item.sizeBytes,
      );

  /// Total number of files that will be moved for the current selection.
  int get selectedItemCount => previewItems.length;

  /// Performs the initial scan when the Cleanup screen opens.
  Future<void> initialize() async {
    if (_initialized || _disposed || cleanupService == null) {
      return;
    }
    _initialized = true;
    await scan();
  }

  /// Scans all cleanup categories in the background.
  Future<void> scan() async {
    if (_disposed || cleanupService == null || _isScanning) {
      return;
    }

    _isScanning = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final result = await cleanupService!.scanCategories();
      if (_disposed) {
        return;
      }
      _scanResult = result;
      _syncDefaultSelection(result.categories);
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

  void _syncDefaultSelection(List<CleanupCategory> categories) {
    _selectedCategoryIds
      ..clear()
      ..addAll(
        categories
            .where((category) => category.isCleanable)
            .map((category) => category.id),
      );
  }

  /// Selects or deselects a user-cleanable category.
  void toggleCategory(CleanupCategoryId id, bool selected) {
    final categories = _scanResult?.categories ?? const <CleanupCategory>[];
    final match = categories.where((c) => c.id == id).firstOrNull;
    if (match == null || match.requiresAdmin || match.items.isEmpty) {
      return;
    }
    if (selected) {
      _selectedCategoryIds.add(id);
    } else {
      _selectedCategoryIds.remove(id);
    }
    notifyListeners();
  }

  /// Enables or disables dry-run simulation mode.
  void setDryRun(bool value) {
    if (_dryRun == value) {
      return;
    }
    _dryRun = value;
    notifyListeners();
  }

  /// Executes cleanup (or dry-run simulation) for [selectedCategories].
  Future<void> runCleanup() async {
    if (_disposed ||
        cleanupService == null ||
        _isCleaning ||
        _isUndoing ||
        selectedItemCount == 0) {
      return;
    }

    _isCleaning = true;
    _errorMessage = null;
    _lastUndoResult = null;
    notifyListeners();

    try {
      final result = await cleanupService!.cleanSelected(
        categories: selectedCategories,
        dryRun: _dryRun,
      );
      if (_disposed) {
        return;
      }
      _lastResult = result;
    } catch (error) {
      if (!_disposed) {
        _errorMessage = error.toString();
      }
    } finally {
      if (!_disposed) {
        _isCleaning = false;
        notifyListeners();
      }
    }

    if (!_disposed && !_dryRun) {
      await scan();
    }
  }

  /// Restores all files moved in [lastResult] from Safe Trash.
  Future<void> undoLastCleanup() async {
    final result = _lastResult;
    if (_disposed ||
        cleanupService == null ||
        result == null ||
        result.isDryRun ||
        result.undone ||
        result.movedEntries.isEmpty ||
        _isUndoing ||
        _isCleaning) {
      return;
    }

    _isUndoing = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final undoResult = await cleanupService!.undoCleanup(result);
      if (_disposed) {
        return;
      }
      _lastUndoResult = undoResult;
      _lastResult = result.copyWith(undone: true);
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

    if (!_disposed) {
      await scan();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
