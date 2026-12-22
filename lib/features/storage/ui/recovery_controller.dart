import 'package:flutter/foundation.dart';

import '../../../core/database/models/trash_index_entry.dart';
import '../../../core/services/safe_trash_models.dart';
import '../../../core/services/safe_trash_service.dart';
import '../../../core/utils/byte_formatter.dart';

/// State controller for the V2 Recovery center (active items, batch restore,
/// searchable history, retention configuration, and permanent clearing).
class RecoveryController extends ChangeNotifier {
  /// Creates a [RecoveryController].
  RecoveryController({
    required this.safeTrashService,
    this.potentialSavingsProvider,
  });

  /// Underlying Recovery / Safe Trash service.
  final SafeTrashService safeTrashService;

  /// Optional provider returning current potential savings bytes.
  final Future<int> Function()? potentialSavingsProvider;

  RecoverySpaceSummary _spaceSummary = const RecoverySpaceSummary(
    potentialSavingsBytes: 0,
    heldInRecoveryBytes: 0,
    actuallyRecoveredBytes: 0,
  );
  List<TrashIndexEntry> _allActiveItems = const <TrashIndexEntry>[];
  List<RecoveryHistoryItem> _historyItems = const <RecoveryHistoryItem>[];
  final Set<int> _selectedIds = <int>{};
  int _retentionDays = SafeTrashService.defaultRetentionDays;
  String _searchQuery = '';
  bool _showHistory = false;
  bool _isLoading = false;
  bool _isMutating = false;
  String? _statusMessage;
  String? _errorMessage;

  /// Three honest space numbers: could be recovered, held in Recovery,
  /// and actually freed on disk.
  RecoverySpaceSummary get spaceSummary => _spaceSummary;

  /// Active items in Recovery filtered by [searchQuery].
  List<TrashIndexEntry> get activeItems {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) {
      return _allActiveItems;
    }
    return _allActiveItems
        .where((item) => item.originalPath.toLowerCase().contains(q))
        .toList(growable: false);
  }

  /// Searchable Recovery history items.
  List<RecoveryHistoryItem> get historyItems => _historyItems;

  /// Currently selected active item IDs.
  Set<int> get selectedIds => Set<int>.unmodifiable(_selectedIds);

  /// Currently selected active [TrashIndexEntry] items.
  List<TrashIndexEntry> get selectedItems {
    return activeItems
        .where((item) => item.id != null && _selectedIds.contains(item.id))
        .toList(growable: false);
  }

  /// Combined size in bytes of [selectedItems].
  int get selectedBytes {
    return selectedItems.fold<int>(0, (sum, item) => sum + item.sizeBytes);
  }

  /// Configured retention period in days.
  int get retentionDays => _retentionDays;

  /// Active search query.
  String get searchQuery => _searchQuery;

  /// Whether the History tab is active instead of Active items.
  bool get showHistory => _showHistory;

  /// Whether initial/refresh loading is in progress.
  bool get isLoading => _isLoading;

  /// Whether a restore/purge/retention mutation is in progress.
  bool get isMutating => _isMutating;

  /// Latest non-error feedback message.
  String? get statusMessage => _statusMessage;

  /// Latest error message, if any.
  String? get errorMessage => _errorMessage;

  /// Loads active Recovery items, searchable history, retention days, and
  /// the three space accounting numbers.
  Future<void> load({int? potentialSavingsBytes}) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final potentialBytes = potentialSavingsBytes ??
          (potentialSavingsProvider != null
              ? await potentialSavingsProvider!()
              : _spaceSummary.potentialSavingsBytes);

      final active = await safeTrashService.listActive();
      final stats = await safeTrashService.getRecoveryStats(
        potentialSavingsBytes: potentialBytes,
      );
      final history = await safeTrashService.getRecoveryHistory(
        query: _searchQuery,
      );
      final retention = await safeTrashService.getRetentionDays();

      _allActiveItems = active;
      _spaceSummary = stats;
      _historyItems = history;
      _retentionDays = retention;
      _pruneSelection();
    } catch (error) {
      _errorMessage = 'Could not load Recovery: $error';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Updates the search query and refreshes searchable history.
  Future<void> setSearchQuery(String query) async {
    _searchQuery = query;
    _pruneSelection();
    try {
      _historyItems = await safeTrashService.getRecoveryHistory(
        query: _searchQuery,
      );
    } catch (_) {
      // Keep previous history list if search query fails transiently.
    }
    notifyListeners();
  }

  /// Switches between active Recovery items and searchable history.
  void setShowHistory(bool showHistory) {
    if (_showHistory == showHistory) {
      return;
    }
    _showHistory = showHistory;
    notifyListeners();
  }

  /// Toggles selection for the item with [id].
  void toggleSelection(int id) {
    if (_selectedIds.contains(id)) {
      _selectedIds.remove(id);
    } else {
      _selectedIds.add(id);
    }
    notifyListeners();
  }

  /// Selects all currently visible active items.
  void selectAll() {
    for (final item in activeItems) {
      if (item.id != null) {
        _selectedIds.add(item.id!);
      }
    }
    notifyListeners();
  }

  /// Clears all selected items.
  void clearSelection() {
    if (_selectedIds.isEmpty) {
      return;
    }
    _selectedIds.clear();
    notifyListeners();
  }

  /// Updates the configurable retention period in days.
  Future<void> setRetentionDays(int days) async {
    _isMutating = true;
    _errorMessage = null;
    _statusMessage = null;
    notifyListeners();

    try {
      await safeTrashService.setRetentionDays(days);
      _retentionDays = days;
      _statusMessage = 'Recovery retention set to $days days.';
    } catch (error) {
      _errorMessage = 'Could not update retention: $error';
    } finally {
      _isMutating = false;
      notifyListeners();
    }
  }

  /// Restores a single [item] back to its original location, safely renaming
  /// if the original name is already taken.
  Future<TrashBatchRestoreResult?> restoreItem(
    TrashIndexEntry item, {
    RestoreConflictStrategy conflictStrategy =
        RestoreConflictStrategy.autoRename,
  }) {
    return _restoreItems(
      <TrashIndexEntry>[item],
      conflictStrategy: conflictStrategy,
    );
  }

  /// Restores all currently selected items in batch.
  Future<TrashBatchRestoreResult?> restoreSelected({
    RestoreConflictStrategy conflictStrategy =
        RestoreConflictStrategy.autoRename,
  }) {
    final items = selectedItems;
    if (items.isEmpty) {
      return Future<TrashBatchRestoreResult?>.value();
    }
    return _restoreItems(items, conflictStrategy: conflictStrategy);
  }

  Future<TrashBatchRestoreResult?> _restoreItems(
    List<TrashIndexEntry> items, {
    required RestoreConflictStrategy conflictStrategy,
  }) async {
    _isMutating = true;
    _errorMessage = null;
    _statusMessage = null;
    notifyListeners();

    try {
      final result = await safeTrashService.restoreBatch(
        items,
        conflictStrategy: conflictStrategy,
      );
      if (result.restoredCount > 0) {
        final sizeLabel = ByteFormatter.format(result.restoredBytes);
        _statusMessage = result.restoredCount == 1
            ? 'Restored 1 item ($sizeLabel) to ${result.restored.first.restoredPath}.'
            : 'Restored ${result.restoredCount} items ($sizeLabel).';
      } else if (result.skipped.isNotEmpty) {
        _statusMessage =
            'Skipped ${result.skipped.length} item(s) because the destination name is already taken.';
      }
      if (result.failures.isNotEmpty) {
        _errorMessage = result.failures.first.error;
      }
      await load();
      return result;
    } catch (error) {
      _errorMessage = 'Could not restore items: $error';
      return null;
    } finally {
      _isMutating = false;
      notifyListeners();
    }
  }

  /// Permanently deletes [selectedItems] after explicit user approval.
  Future<TrashPurgeResult?> purgeSelectedConfirmed() async {
    final items = selectedItems;
    if (items.isEmpty) {
      return null;
    }
    _isMutating = true;
    _errorMessage = null;
    _statusMessage = null;
    notifyListeners();

    try {
      final result = await safeTrashService.purgeSelected(
        items,
        userConfirmed: true,
      );
      _statusMessage =
          'Permanently cleared ${result.purgedCount} item(s), freeing ${ByteFormatter.format(result.freedBytes)} on disk.';
      if (result.failures.isNotEmpty) {
        _errorMessage = result.failures.first.error.message;
      }
      await load();
      return result;
    } catch (error) {
      _errorMessage = 'Could not permanently clear items: $error';
      return null;
    } finally {
      _isMutating = false;
      notifyListeners();
    }
  }

  /// Permanently deletes all active items in Recovery after explicit approval.
  Future<TrashPurgeResult?> emptyRecoveryConfirmed() async {
    _isMutating = true;
    _errorMessage = null;
    _statusMessage = null;
    notifyListeners();

    try {
      final result = await safeTrashService.emptyRecovery(userConfirmed: true);
      _statusMessage =
          'Emptied Recovery (${result.purgedCount} item(s)), freeing ${ByteFormatter.format(result.freedBytes)} on disk.';
      if (result.failures.isNotEmpty) {
        _errorMessage = result.failures.first.error.message;
      }
      await load();
      return result;
    } catch (error) {
      _errorMessage = 'Could not empty Recovery: $error';
      return null;
    } finally {
      _isMutating = false;
      notifyListeners();
    }
  }

  /// Clears transient feedback messages.
  void clearMessages() {
    _statusMessage = null;
    _errorMessage = null;
    notifyListeners();
  }

  void _pruneSelection() {
    final validIds = _allActiveItems
        .map((e) => e.id)
        .whereType<int>()
        .toSet();
    _selectedIds.removeWhere((id) => !validIds.contains(id));
  }
}
