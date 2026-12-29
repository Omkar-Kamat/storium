import 'package:flutter/foundation.dart';

import '../../../core/operations/operation_models.dart';
import '../domain/bulk_rename_models.dart';
import '../domain/bulk_rename_service.dart';

/// View-model managing state and live preview for the bulk rename workflow
/// (`REN-01` to `REN-08`).
class BulkRenameController extends ChangeNotifier {
  /// Creates a [BulkRenameController].
  BulkRenameController({
    required this.service,
    required List<String> paths,
  }) : _paths = List<String>.unmodifiable(paths);

  /// Backing pure-Dart bulk rename service.
  final BulkRenameService service;
  final List<String> _paths;

  List<BulkRenameItemInput> _items = const <BulkRenameItemInput>[];
  BulkRenameRuleConfig _config = const BulkRenameRuleConfig();
  BulkRenamePreview _preview = const BulkRenamePreview(
    items: <BulkRenamePreviewItem>[],
  );
  bool _isLoading = false;
  bool _isApplying = false;
  bool _isUndoing = false;
  String? _errorMessage;
  BulkRenameExecutionResult? _lastResult;
  bool _wasUndone = false;
  int _previewGeneration = 0;

  /// Loaded items eligible for rename.
  List<BulkRenameItemInput> get items => _items;

  /// Active rename rule configuration.
  BulkRenameRuleConfig get config => _config;

  /// Current live before/after preview.
  BulkRenamePreview get preview => _preview;

  /// Whether initial item metadata is loading.
  bool get isLoading => _isLoading;

  /// Whether a rename batch is currently executing.
  bool get isApplying => _isApplying;

  /// Whether an undo batch is currently executing.
  bool get isUndoing => _isUndoing;

  /// Error message from the most recent failed action, if any.
  String? get errorMessage => _errorMessage;

  /// Result of the most recent apply call, if any.
  BulkRenameExecutionResult? get lastResult => _lastResult;

  /// Whether the completed batch was undone.
  bool get wasUndone => _wasUndone;

  /// Whether the most recent completed batch can currently be undone.
  bool get canUndo =>
      !_wasUndone &&
      !_isUndoing &&
      (_lastResult?.succeeded ?? false) &&
      (_lastResult?.supportsUndo ?? false) &&
      _lastResult?.operationId != null;

  /// Loads item metadata and computes the initial preview.
  Future<void> load() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      _items = await service.loadItems(_paths);
      await _recomputePreview();
    } catch (error) {
      _errorMessage = 'Could not load selected files: $error';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Updates [config] and refreshes the live before/after preview (`REN-05`).
  Future<void> updateConfig(BulkRenameRuleConfig next) async {
    _config = next;
    _errorMessage = null;
    notifyListeners();
    await _recomputePreview();
  }

  /// Resets all rename rules back to defaults.
  Future<void> resetRules() async {
    await updateConfig(const BulkRenameRuleConfig());
  }

  /// Executes the current rename plan through `OperationPipeline` (`REN-01`).
  Future<BulkRenameExecutionResult> apply() async {
    if (_isApplying || !_preview.canApply) {
      return const BulkRenameExecutionResult(
        succeeded: false,
        renamedCount: 0,
      );
    }
    _isApplying = true;
    _errorMessage = null;
    _wasUndone = false;
    notifyListeners();
    try {
      final result = await service.apply(
        items: _items,
        config: _config,
        approval: OperationApproval(
          userApproved: true,
          summary: 'Bulk rename ${_preview.changedCount} items',
        ),
      );
      _lastResult = result;
      if (!result.succeeded) {
        _errorMessage = result.errorMessage ?? 'Rename failed.';
      }
      return result;
    } catch (error) {
      _errorMessage = 'Rename failed: $error';
      const failed = BulkRenameExecutionResult(
        succeeded: false,
        renamedCount: 0,
      );
      _lastResult = failed;
      return failed;
    } finally {
      _isApplying = false;
      notifyListeners();
    }
  }

  /// Undoes the completed rename batch (`REN-08`).
  Future<OperationUndoResult?> undoLastBatch() async {
    final opId = _lastResult?.operationId;
    if (!canUndo || opId == null) {
      return null;
    }
    _isUndoing = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final undoResult = await service.undoBatch(opId);
      if (undoResult.supported && undoResult.failedCount == 0) {
        _wasUndone = true;
      } else {
        _errorMessage =
            undoResult.reason ??
            (undoResult.failures.isNotEmpty
                ? undoResult.failures.first
                : 'Could not undo all renamed files.');
      }
      return undoResult;
    } catch (error) {
      _errorMessage = 'Undo failed: $error';
      return null;
    } finally {
      _isUndoing = false;
      notifyListeners();
    }
  }

  Future<void> _recomputePreview() async {
    final gen = ++_previewGeneration;
    final nextPreview = await service.preview(_items, _config);
    if (gen != _previewGeneration) {
      return;
    }
    _preview = nextPreview;
    notifyListeners();
  }
}
