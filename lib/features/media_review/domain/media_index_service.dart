import 'dart:typed_data';

import 'media_models.dart';

/// Pure-Dart service contract for indexing, caching, and previewing local media.
abstract interface class MediaIndexService {
  /// Loads the saved included and never-touch excluded folder configuration.
  Future<MediaLibraryConfig> loadConfig();

  /// Persists the updated [config].
  Future<void> saveConfig(MediaLibraryConfig config);

  /// Opens a native folder picker dialog and returns the selected path, or `null`.
  Future<String?> pickFolder({String? initialPath});

  /// Returns all currently indexed media items from local storage.
  Future<List<MediaItem>> getIndexedItems({MediaType? type});

  /// Scans configured included folders (skipping excluded folders) in the background.
  Stream<MediaIndexProgress> indexLibrary({bool forceRefresh = false});

  /// Requests cooperative cancellation of an active indexing run.
  Future<void> cancelIndexing();

  /// Returns the cached thumbnail path for [item], generating it if needed.
  ///
  /// Returns `null` when an audio file has no embedded cover art (so the UI
  /// displays a waveform icon) or when thumbnail generation is unavailable.
  Future<String?> getOrGenerateThumbnail(MediaItem item);

  /// Loads thumbnail image bytes for [item], generating and caching on disk first.
  Future<Uint8List?> loadThumbnailBytes(MediaItem item);

  /// Generates and caches a short preview clip for a video [item] on demand.
  Future<String?> generateVideoPreviewClip(
    MediaItem item, {
    int maxDurationSeconds = 4,
  });

  /// Opens a generated preview clip or media file in the system viewer/player.
  Future<void> openInSystemViewer(String path);
}
