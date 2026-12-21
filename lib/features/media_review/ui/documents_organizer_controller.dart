import 'package:material_ui/material_ui.dart';

import '../../../core/database/models/trash_index_entry.dart';
import '../../../core/services/safe_file_mover.dart';
import '../domain/document_models.dart';
import '../domain/document_organizer_service.dart';

/// UI state controller for the Documents Organizer view.
class DocumentsOrganizerController extends ChangeNotifier {
  /// Creates a [DocumentsOrganizerController].
  DocumentsOrganizerController({required this.service});

  /// Underlying document organizer service.
  final DocumentOrganizerService service;

  bool _isInitialized = false;
  bool _isScanning = false;
  bool _isLoadingPreview = false;
  String? _errorMessage;
  String? _statusMessage;
  List<DocumentItem> _items = const <DocumentItem>[];
  List<String> _scannedFolders = const <String>[];
  DocumentType? _typeFilter;
  DocumentAgeBucket? _ageFilter;
  DocumentSortField _sortField = DocumentSortField.age;
  bool _sortAscending = true; // oldest first when sorting by age
  DocumentItem? _selectedItem;
  DocumentPreview? _preview;
  List<TrashIndexEntry>? _lastTrashBatch;
  List<SafeMoveRecord>? _lastMoveBatch;

  /// Whether initial scan has run.
  bool get isInitialized => _isInitialized;

  /// Whether a scan is currently running.
  bool get isScanning => _isScanning;

  /// Whether a preview is currently loading.
  bool get isLoadingPreview => _isLoadingPreview;

  /// Latest error message, if any.
  String? get errorMessage => _errorMessage;

  /// Latest status message, if any.
  String? get statusMessage => _statusMessage;

  /// Active document type filter (`null` = All).
  DocumentType? get typeFilter => _typeFilter;

  /// Active age bucket filter (`null` = All).
  DocumentAgeBucket? get ageFilter => _ageFilter;

  /// Active sort field.
  DocumentSortField get sortField => _sortField;

  /// Whether sort order is ascending.
  bool get sortAscending => _sortAscending;

  /// Currently selected document for preview.
  DocumentItem? get selectedItem => _selectedItem;

  /// Loaded preview for [selectedItem].
  DocumentPreview? get preview => _preview;

  /// Whether an undoable delete or move batch is available.
  bool get canUndo => _lastTrashBatch != null || _lastMoveBatch != null;

  /// Scans documents across configured folders (or [folders] override).
  Future<void> initialize({List<String>? folders}) async {
    _isInitialized = true;
    await scan(folders: folders);
  }

  /// Scans documents.
  Future<void> scan({List<String>? folders}) async {
    _isScanning = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final result = await service.scanDocuments(folders: folders);
      _items = result.items;
      _scannedFolders = result.scannedFolders;
      final visible = filteredAndSortedItems;
      if (visible.isNotEmpty) {
        await selectItem(visible.first);
      } else {
        _selectedItem = null;
        _preview = null;
      }
    } catch (error) {
      _errorMessage = 'Could not scan documents: $error';
    } finally {
      _isScanning = false;
      notifyListeners();
    }
  }

  /// Sets the type filter.
  void setTypeFilter(DocumentType? type) {
    _typeFilter = type;
    notifyListeners();
  }

  /// Sets the age bucket filter.
  void setAgeFilter(DocumentAgeBucket? age) {
    _ageFilter = age;
    notifyListeners();
  }

  /// Sets sort field (or toggles direction if already selected).
  void setSortField(DocumentSortField field) {
    if (_sortField == field) {
      _sortAscending = !_sortAscending;
    } else {
      _sortField = field;
      _sortAscending = field != DocumentSortField.size;
    }
    notifyListeners();
  }

  /// Returns filtered and sorted documents.
  List<DocumentItem> get filteredAndSortedItems {
    final filtered = _items.where((item) {
      if (_typeFilter != null && item.type != _typeFilter) {
        return false;
      }
      if (_ageFilter != null && item.ageBucket != _ageFilter) {
        return false;
      }
      return true;
    }).toList(growable: false);

    filtered.sort((a, b) {
      int cmp;
      switch (_sortField) {
        case DocumentSortField.age:
          cmp = a.modifiedAt.compareTo(b.modifiedAt);
        case DocumentSortField.type:
          cmp = a.type.label.compareTo(b.type.label);
        case DocumentSortField.size:
          cmp = a.sizeBytes.compareTo(b.sizeBytes);
        case DocumentSortField.name:
          cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      }
      return _sortAscending ? cmp : -cmp;
    });
    return filtered;
  }

  /// Selects [item] and loads its PDF or text preview.
  Future<void> selectItem(DocumentItem item) async {
    _selectedItem = item;
    _isLoadingPreview = true;
    _preview = null;
    notifyListeners();
    try {
      final loaded = await service.loadPreview(item);
      if (_selectedItem?.path == item.path) {
        _preview = loaded;
      }
    } catch (error) {
      _preview = DocumentPreview(
        path: item.path,
        isPdf: item.type == DocumentType.pdf,
        errorMessage: 'Preview failed: $error',
      );
    } finally {
      _isLoadingPreview = false;
      notifyListeners();
    }
  }

  /// Moves [items] to Safe Trash after explicit user confirmation.
  Future<void> moveToTrash(List<DocumentItem> items) async {
    if (items.isEmpty) {
      return;
    }
    _errorMessage = null;
    try {
      final entries = await service.moveToTrash(items);
      _lastTrashBatch = entries;
      _lastMoveBatch = null;
      final removed = items.map((e) => e.path).toSet();
      _items = _items
          .where((d) => !removed.contains(d.path))
          .toList(growable: false);
      if (_selectedItem != null && removed.contains(_selectedItem!.path)) {
        _selectedItem = null;
        _preview = null;
      }
      _statusMessage = 'Moved ${entries.length} document(s) to Safe Trash.';
      notifyListeners();
    } catch (error) {
      _errorMessage = 'Could not move document to Safe Trash: $error';
      notifyListeners();
    }
  }

  /// Files [items] into [destinationDir].
  Future<void> moveToFolder(
    List<DocumentItem> items, {
    required String destinationDir,
  }) async {
    if (items.isEmpty) {
      return;
    }
    _errorMessage = null;
    try {
      final records = await service.moveToFolder(
        items,
        destinationDir: destinationDir,
      );
      _lastMoveBatch = records;
      _lastTrashBatch = null;
      final moved = items.map((e) => e.path).toSet();
      _items = _items
          .where((d) => !moved.contains(d.path))
          .toList(growable: false);
      if (_selectedItem != null && moved.contains(_selectedItem!.path)) {
        _selectedItem = null;
        _preview = null;
      }
      _statusMessage = 'Filed ${records.length} document(s) to $destinationDir.';
      notifyListeners();
    } catch (error) {
      _errorMessage = 'Could not file document: $error';
      notifyListeners();
    }
  }

  /// Undoes the last Safe Trash or folder move batch.
  Future<void> undoLastAction() async {
    try {
      if (_lastTrashBatch != null) {
        await service.undoTrash(_lastTrashBatch!);
        _lastTrashBatch = null;
        _statusMessage = 'Restored document(s) from Safe Trash.';
      } else if (_lastMoveBatch != null) {
        await service.undoMove(_lastMoveBatch!);
        _lastMoveBatch = null;
        _statusMessage = 'Undid last document move.';
      }
      await scan(folders: _scannedFolders.isNotEmpty ? _scannedFolders : null);
    } catch (error) {
      _errorMessage = 'Could not undo document action: $error';
      notifyListeners();
    }
  }
}
