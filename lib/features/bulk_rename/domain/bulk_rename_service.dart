import '../../../core/operations/operation_models.dart';
import '../../../core/safety/safety_models.dart';
import 'bulk_rename_models.dart';

/// Pure-Dart service contract for bulk renaming selected files and folders
/// (`REN-01` to `REN-08`).
abstract interface class BulkRenameService {
  /// Loads file/folder metadata and protection status for [paths] locally.
  Future<List<BulkRenameItemInput>> loadItems(List<String> paths);

  /// Computes a live before/after [BulkRenamePreview] for [items] and [config],
  /// checking invalid names, collisions, case-sensitivity issues, and cycles.
  Future<BulkRenamePreview> preview(
    List<BulkRenameItemInput> items,
    BulkRenameRuleConfig config,
  );

  /// Applies the rename batch through the central `OperationPipeline` with
  /// explicit [approval] and safe cycle/case-sensitivity handling (`REN-07`).
  Future<BulkRenameExecutionResult> apply({
    required List<BulkRenameItemInput> items,
    required BulkRenameRuleConfig config,
    required OperationApproval approval,
    SafetyEntryPoint entryPoint = SafetyEntryPoint.ui,
  });

  /// Undoes a previously completed rename batch by [operationId] (`REN-08`).
  Future<OperationUndoResult> undoBatch(String operationId);
}
