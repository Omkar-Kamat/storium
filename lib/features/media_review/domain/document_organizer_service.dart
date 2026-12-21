import '../../../core/database/models/trash_index_entry.dart';
import '../../../core/services/safe_file_mover.dart';
import 'document_models.dart';

/// Pure-Dart service contract for scanning, previewing, filing, and safely
/// trashing documents and PDFs.
abstract interface class DocumentOrganizerService {
  /// Scans configured folders (or [folders] override) for documents.
  Future<DocumentScanResult> scanDocuments({List<String>? folders});

  /// Loads a text or PDF preview for [item].
  Future<DocumentPreview> loadPreview(DocumentItem item);

  /// Moves [items] to Safe Trash after explicit user confirmation.
  Future<List<TrashIndexEntry>> moveToTrash(List<DocumentItem> items);

  /// Restores previously trashed [entries].
  Future<void> undoTrash(List<TrashIndexEntry> entries);

  /// Safely files [items] into [destinationDir].
  Future<List<SafeMoveRecord>> moveToFolder(
    List<DocumentItem> items, {
    required String destinationDir,
  });

  /// Undoes a previous folder move.
  Future<void> undoMove(List<SafeMoveRecord> records);
}
