import '../../../core/database/models/trash_index_entry.dart';
import '../../../core/services/safe_file_mover.dart';
import 'audio_organizer_models.dart';

/// Pure-Dart service contract for scanning, grouping, flagging, filing, and
/// safely trashing audio files.
abstract interface class AudioOrganizerService {
  /// Scans configured media folders (or [folders] override) for audio files,
  /// extracting tags, classifying podcasts/voice notes, and flagging duplicates
  /// and low-quality copies.
  Future<AudioScanResult> scanAudio({List<String>? folders});

  /// Moves [tracks] to Safe Trash after explicit user confirmation.
  Future<List<TrashIndexEntry>> moveToTrash(List<AudioTrackItem> tracks);

  /// Restores previously trashed [entries].
  Future<void> undoTrash(List<TrashIndexEntry> entries);

  /// Safely files [tracks] into [destinationDir].
  Future<List<SafeMoveRecord>> moveToFolder(
    List<AudioTrackItem> tracks, {
    required String destinationDir,
  });

  /// Undoes a previous folder move.
  Future<void> undoMove(List<SafeMoveRecord> records);
}
