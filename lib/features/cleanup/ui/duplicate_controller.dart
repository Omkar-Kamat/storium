import 'package:flutter/foundation.dart';

import '../domain/cleanup_models.dart';
import '../domain/duplicate_models.dart';
import '../domain/duplicate_service.dart';

/// State controller for the two-stage Duplicates tab on the Cleanup screen.
class DuplicateController extends ChangeNotifier {
  /// Creates a [DuplicateController].
  DuplicateController({this.service});

  /// Duplicate detection and Safe Trash service.
  final DuplicateService? service;

  bool _isScanning = false;
  bool _isMoving = false;
  bool _isUndoing = false;
  bool _hasInitialized = false;
  bool _disposed = false;
  String? _errorMessage;
  DuplicateScanResult? _scanResult;
  List<DuplicateGroup> _similarGroups = const <DuplicateGroup>[];
  List<DuplicateGroup> _exactGroups = const <DuplicateGroup>[];
  DuplicateFilter _filter = DuplicateFilter.all;
  int _similarityPercent = 92;
  CleanupExecutionResult? _lastResult;
  CleanupUndoResult? _lastUndoResult;
  String? _lastRootPath;

  final Map<String, String> _keepPathByGroupId = <String, String>{};
  final Set<String> _selectedForRemovalPaths = <String>{};
  final Map<String, Uint8List?> _thumbnailCache = <String, Uint8List?>{};
  final Set<String> _loadingThumbnails = <String>{};

  /// Whether a two-stage duplicate scan is currently running.
  bool get isScanning => _isScanning;

  /// Whether selected duplicates are currently being moved to Safe Trash.
  bool get isMoving => _isMoving;

  /// Whether at least one scan has been initiated.
  bool get hasInitialized => _hasInitialized;

  /// Latest error message, if any.
  String? get errorMessage => _errorMessage;

  /// Latest complete scan result.
  DuplicateScanResult? get scanResult => _scanResult;

  /// Active group filter.
  DuplicateFilter get filter => _filter;

  /// Current similarity threshold (`75..98`%) for Stage 2 similar photos.
  int get similarityPercent => _similarityPercent;

  /// Latest Safe Trash execution result, used for the Undo banner.
  CleanupExecutionResult? get lastResult => _lastResult;

  /// Latest Undo result, if an Undo has been executed.
  CleanupUndoResult? get lastUndoResult => _lastUndoResult;

  /// Whether an Undo operation is currently running.
  bool get isUndoing => _isUndoing;

  /// Exact duplicate groups currently visible.
  List<DuplicateGroup> get exactGroups => _exactGroups;

  /// Similar photo groups at [similarityPercent].
  List<DuplicateGroup> get similarGroups => _similarGroups;

  /// Groups matching the active [filter].
  List<DuplicateGroup> get visibleGroups {
    return switch (_filter) {
      DuplicateFilter.all => <DuplicateGroup>[
        ..._exactGroups,
        ..._similarGroups,
      ],
      DuplicateFilter.exactOnly => _exactGroups,
      DuplicateFilter.similarOnly => _similarGroups,
    };
  }

  /// Number of individual files currently marked for Safe Trash removal.
  int get selectedRemovalCount => _selectedForRemovalPaths.length;

  /// Total bytes of all files currently marked for Safe Trash removal.
  int get selectedRemovalBytes {
    var total = 0;
    for (final group in <DuplicateGroup>[..._exactGroups, ..._similarGroups]) {
      for (final item in group.items) {
        if (_selectedForRemovalPaths.contains(item.path)) {
          total += item.sizeBytes;
        }
      }
    }
    return total;
  }

  /// Initializes the controller and triggers an initial scan if needed.
  Future<void> initialize() async {
    if (_hasInitialized) {
      return;
    }
    _hasInitialized = true;
    await scan();
  }

  /// Runs a two-stage duplicate scan on [rootPath] (or default scan root).
  Future<void> scan({String? rootPath}) async {
    final service = this.service;
    if (service == null || _isScanning) {
      return;
    }

    _lastRootPath = rootPath;
    _isScanning = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final result = await service.scanDuplicates(
        rootPath: rootPath,
        similarityPercent: _similarityPercent,
      );
      _scanResult = result;
      _exactGroups = result.exactGroups;
      _similarGroups = result.similarPhotoGroups;
      _thumbnailCache.clear();
      _loadingThumbnails.clear();
      _resetSelections();
    } catch (error) {
      _errorMessage = 'Duplicate scan failed: $error';
    } finally {
      _isScanning = false;
      notifyListeners();
    }
  }

  /// Updates the active [DuplicateFilter].
  void setFilter(DuplicateFilter filter) {
    if (_filter == filter) {
      return;
    }
    _filter = filter;
    notifyListeners();
  }

  /// Adjusts the Stage 2 similarity percentage (`75..98`) and instantaneously
  /// re-clusters cached photo fingerprints without rescanning disk.
  void setSimilarityPercent(int percent) {
    final clamped = percent.clamp(75, 98);
    if (_similarityPercent == clamped) {
      return;
    }
    _similarityPercent = clamped;

    final service = this.service;
    final result = _scanResult;
    if (service != null && result != null) {
      _similarGroups = service.regroupSimilarPhotos(
        photoFingerprints: result.photoFingerprints,
        excludedExactPaths: result.excludedExactPaths,
        similarityPercent: clamped,
      );
      _syncSimilarSelections();
    }
    notifyListeners();
  }

  /// Returns the currently selected Keep path for [group].
  String keepPathFor(DuplicateGroup group) {
    return _keepPathByGroupId[group.id] ?? group.suggestedKeepPath;
  }

  /// Returns `true` if [path] is marked for Safe Trash removal.
  bool isSelectedForRemoval(String path) {
    return _selectedForRemovalPaths.contains(path);
  }

  /// Changes which copy to keep in [group] to [newKeepPath].
  ///
  /// For similar photo groups, changing the keep copy never auto-selects the
  /// previous copy for removal because similar photos require manual approval.
  void setKeepPath(DuplicateGroup group, String newKeepPath) {
    final previousKeep = keepPathFor(group);
    if (previousKeep == newKeepPath) {
      return;
    }
    _keepPathByGroupId[group.id] = newKeepPath;
    _selectedForRemovalPaths.remove(newKeepPath);
    if (group.kind == DuplicateKind.exact &&
        group.items.any((item) => item.path == previousKeep)) {
      _selectedForRemovalPaths.add(previousKeep);
    }
    notifyListeners();
  }

  /// Toggles whether a non-keep [path] in [group] is marked for removal.
  void toggleRemoval(DuplicateGroup group, String path, bool selected) {
    if (keepPathFor(group) == path) {
      return;
    }
    if (selected) {
      _selectedForRemovalPaths.add(path);
    } else {
      _selectedForRemovalPaths.remove(path);
    }
    notifyListeners();
  }

  /// Returns cached thumbnail bytes for [path], triggering an async load if
  /// not yet cached.
  Uint8List? thumbnailFor(String path) {
    if (_thumbnailCache.containsKey(path)) {
      return _thumbnailCache[path];
    }
    final service = this.service;
    if (service != null && !_loadingThumbnails.contains(path)) {
      _loadingThumbnails.add(path);
      service.loadThumbnail(path).then((bytes) {
        _loadingThumbnails.remove(path);
        if (_disposed) {
          return;
        }
        _thumbnailCache[path] = bytes;
        notifyListeners();
      });
    }
    return null;
  }

  /// Opens the containing folder for [filePath].
  Future<void> showInFolder(String filePath) async {
    await service?.showInFolder(filePath);
  }

  /// Moves all copies marked for removal to Safe Trash.
  Future<void> moveSelectedToSafeTrash() async {
    final service = this.service;
    if (service == null || _isMoving || _selectedForRemovalPaths.isEmpty) {
      return;
    }

    _isMoving = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final targets = _selectedForRemovalPaths.toList();
      final result = await service.moveToSafeTrash(targets);
      _lastResult = result;
      _lastUndoResult = null;

      final movedPaths = result.movedEntries
          .map((entry) => entry.originalPath)
          .toSet();
      _selectedForRemovalPaths.removeAll(movedPaths);
      _exactGroups = _pruneMovedFromGroups(_exactGroups, movedPaths);
      _similarGroups = _pruneMovedFromGroups(_similarGroups, movedPaths);
    } catch (error) {
      _errorMessage = 'Failed to move duplicates to Safe Trash: $error';
    } finally {
      _isMoving = false;
      notifyListeners();
    }
  }

  /// Undoes the latest Safe Trash move and refreshes the duplicate groups.
  Future<void> undoLastMove() async {
    final service = this.service;
    final last = _lastResult;
    if (service == null || last == null || _isUndoing || _isMoving) {
      return;
    }

    _isUndoing = true;
    _errorMessage = null;
    notifyListeners();

    try {
      _lastUndoResult = await service.undoSafeTrash(last);
      _isUndoing = false;
      notifyListeners();
      await scan(rootPath: _lastRootPath);
    } catch (error) {
      _errorMessage = 'Undo failed: $error';
      _isUndoing = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _resetSelections() {
    _keepPathByGroupId.clear();
    _selectedForRemovalPaths.clear();
    for (final group in _exactGroups) {
      _keepPathByGroupId[group.id] = group.suggestedKeepPath;
      for (final item in group.items) {
        if (item.path != group.suggestedKeepPath) {
          _selectedForRemovalPaths.add(item.path);
        }
      }
    }
    // Similar photos always need manual approval — never pre-select for removal.
    for (final group in _similarGroups) {
      _keepPathByGroupId[group.id] = group.suggestedKeepPath;
    }
  }

  void _syncSimilarSelections() {
    final exactRemovedPaths = <String>{};
    for (final group in _exactGroups) {
      final keep = keepPathFor(group);
      for (final item in group.items) {
        if (item.path != keep && _selectedForRemovalPaths.contains(item.path)) {
          exactRemovedPaths.add(item.path);
        }
      }
    }

    _keepPathByGroupId.removeWhere((id, _) => id.startsWith('similar_'));
    _selectedForRemovalPaths
      ..clear()
      ..addAll(exactRemovedPaths);

    // Similar photos always need manual approval — never pre-select for removal.
    for (final group in _similarGroups) {
      _keepPathByGroupId[group.id] = group.suggestedKeepPath;
    }
  }

  List<DuplicateGroup> _pruneMovedFromGroups(
    List<DuplicateGroup> groups,
    Set<String> movedPaths,
  ) {
    final updated = <DuplicateGroup>[];
    for (final group in groups) {
      final remaining = group.items
          .where((item) => !movedPaths.contains(item.path))
          .toList();
      if (remaining.length >= 2) {
        final keep = remaining.any((i) => i.path == keepPathFor(group))
            ? keepPathFor(group)
            : remaining.first.path;
        _keepPathByGroupId[group.id] = keep;
        updated.add(
          DuplicateGroup(
            id: group.id,
            kind: group.kind,
            items: remaining,
            suggestedKeepPath: keep,
            similarityPercent: group.similarityPercent,
            keepExplanation: group.keepExplanation,
          ),
        );
      }
    }
    return updated;
  }
}
