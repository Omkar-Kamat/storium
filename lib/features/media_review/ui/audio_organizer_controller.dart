import 'package:material_ui/material_ui.dart';

import '../../../core/database/models/trash_index_entry.dart';
import '../../../core/services/safe_file_mover.dart';
import '../domain/audio_organizer_models.dart';
import '../domain/audio_organizer_service.dart';

/// UI state controller for the Audio Organizer view.
class AudioOrganizerController extends ChangeNotifier {
  /// Creates an [AudioOrganizerController].
  AudioOrganizerController({required this.service});

  /// Underlying audio organizer service.
  final AudioOrganizerService service;

  bool _isInitialized = false;
  bool _isScanning = false;
  String? _errorMessage;
  String? _statusMessage;
  AudioGroupingMode _groupingMode = AudioGroupingMode.artist;
  List<AudioTrackItem> _tracks = const <AudioTrackItem>[];
  List<String> _scannedFolders = const <String>[];
  int _duplicateCount = 0;
  int _lowQualityCount = 0;
  String? _activePlayingPath;
  List<TrashIndexEntry>? _lastTrashBatch;
  List<SafeMoveRecord>? _lastMoveBatch;

  /// Whether initial scan has run.
  bool get isInitialized => _isInitialized;

  /// Whether a scan is currently running.
  bool get isScanning => _isScanning;

  /// Latest error message, if any.
  String? get errorMessage => _errorMessage;

  /// Latest status message, if any.
  String? get statusMessage => _statusMessage;

  /// Active grouping mode.
  AudioGroupingMode get groupingMode => _groupingMode;

  /// All scanned audio tracks.
  List<AudioTrackItem> get tracks => _tracks;

  /// Folders included in the last scan.
  List<String> get scannedFolders => _scannedFolders;

  /// Count of tracks flagged as duplicates.
  int get duplicateCount => _duplicateCount;

  /// Count of tracks flagged as low quality.
  int get lowQualityCount => _lowQualityCount;

  /// Path of the track currently loaded in the inline audio player.
  String? get activePlayingPath => _activePlayingPath;

  /// Whether an undoable delete or move batch is available.
  bool get canUndo => _lastTrashBatch != null || _lastMoveBatch != null;

  /// Scans audio files across configured folders (or [folders] override).
  Future<void> initialize({List<String>? folders}) async {
    _isInitialized = true;
    await scan(folders: folders);
  }

  /// Scans audio files.
  Future<void> scan({List<String>? folders}) async {
    _isScanning = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final result = await service.scanAudio(folders: folders);
      _tracks = result.tracks;
      _scannedFolders = result.scannedFolders;
      _duplicateCount = result.duplicateCount;
      _lowQualityCount = result.lowQualityCount;
    } catch (error) {
      _errorMessage = 'Could not scan audio files: $error';
    } finally {
      _isScanning = false;
      notifyListeners();
    }
  }

  /// Changes the active grouping mode.
  void setGroupingMode(AudioGroupingMode mode) {
    if (_groupingMode == mode) {
      return;
    }
    _groupingMode = mode;
    notifyListeners();
  }

  /// Sets the currently playing track path.
  void setActivePlayingPath(String? path) {
    _activePlayingPath = path;
    notifyListeners();
  }

  /// Returns grouped tracks according to [groupingMode].
  List<AudioGroup> get groupedTracks {
    final map = <String, List<AudioTrackItem>>{};
    for (final track in _tracks) {
      switch (_groupingMode) {
        case AudioGroupingMode.artist:
          map.putIfAbsent(track.displayArtist, () => <AudioTrackItem>[]).add(track);
        case AudioGroupingMode.album:
          map.putIfAbsent(track.displayAlbum, () => <AudioTrackItem>[]).add(track);
        case AudioGroupingMode.podcasts:
          if (track.category == AudioCategory.podcast) {
            map
                .putIfAbsent(track.displayArtist, () => <AudioTrackItem>[])
                .add(track);
          }
        case AudioGroupingMode.voiceNotes:
          if (track.category == AudioCategory.voiceNote) {
            final year = '${track.modifiedAt.year}';
            map.putIfAbsent('Voice Notes · $year', () => <AudioTrackItem>[]).add(track);
          }
        case AudioGroupingMode.flagged:
          if (track.isFlagged) {
            final label = track.isDuplicate
                ? 'Duplicate Group (${track.duplicateGroupId})'
                : 'Low-Quality Copies';
            map.putIfAbsent(label, () => <AudioTrackItem>[]).add(track);
          }
      }
    }

    final groups = map.entries
        .map((e) => AudioGroup(title: e.key, items: e.value))
        .toList(growable: false);
    groups.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    return groups;
  }

  /// Moves [items] to Safe Trash after user confirmation.
  Future<void> moveToTrash(List<AudioTrackItem> items) async {
    if (items.isEmpty) {
      return;
    }
    _errorMessage = null;
    try {
      final entries = await service.moveToTrash(items);
      _lastTrashBatch = entries;
      _lastMoveBatch = null;
      final removed = items.map((e) => e.path).toSet();
      _tracks = _tracks
          .where((t) => !removed.contains(t.path))
          .toList(growable: false);
      if (_activePlayingPath != null && removed.contains(_activePlayingPath)) {
        _activePlayingPath = null;
      }
      _statusMessage = 'Moved ${entries.length} audio file(s) to Safe Trash.';
      notifyListeners();
    } catch (error) {
      _errorMessage = 'Could not move audio to Safe Trash: $error';
      notifyListeners();
    }
  }

  /// Files [items] into [destinationDir].
  Future<void> moveToFolder(
    List<AudioTrackItem> items, {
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
      _tracks = _tracks
          .where((t) => !moved.contains(t.path))
          .toList(growable: false);
      _statusMessage = 'Filed ${records.length} audio file(s) to $destinationDir.';
      notifyListeners();
    } catch (error) {
      _errorMessage = 'Could not file audio: $error';
      notifyListeners();
    }
  }

  /// Undoes the last Safe Trash or folder move batch.
  Future<void> undoLastAction() async {
    try {
      if (_lastTrashBatch != null) {
        await service.undoTrash(_lastTrashBatch!);
        _lastTrashBatch = null;
        _statusMessage = 'Restored audio from Safe Trash.';
      } else if (_lastMoveBatch != null) {
        await service.undoMove(_lastMoveBatch!);
        _lastMoveBatch = null;
        _statusMessage = 'Undid last audio move.';
      }
      await scan(folders: _scannedFolders.isNotEmpty ? _scannedFolders : null);
    } catch (error) {
      _errorMessage = 'Could not undo audio action: $error';
      notifyListeners();
    }
  }
}
