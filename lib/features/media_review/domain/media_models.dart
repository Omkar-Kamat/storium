/// Supported media categories in the Storium media library.
enum MediaType {
  /// Still image files (JPEG, PNG, WebP, GIF, HEIC, etc.).
  photo('photo', 'Photo', 'Photos'),

  /// Video files (MP4, MKV, MOV, WebM, etc.).
  video('video', 'Video', 'Videos'),

  /// Audio files (MP3, WAV, FLAC, M4A, OGG, etc.).
  audio('audio', 'Audio', 'Audio');

  const MediaType(this.storageValue, this.singularLabel, this.pluralLabel);

  /// Persisted string key used in SQLite.
  final String storageValue;

  /// Human-readable singular label.
  final String singularLabel;

  /// Human-readable plural label.
  final String pluralLabel;

  /// Parses a [MediaType] from its [storageValue], defaulting to [photo].
  static MediaType fromStorageValue(String value) {
    return MediaType.values.firstWhere(
      (type) => type.storageValue == value,
      orElse: () => MediaType.photo,
    );
  }
}

/// Sort fields supported by the media library grid.
enum MediaSortField {
  /// Sort by date taken / modified date.
  date('Date'),

  /// Sort by file size in bytes.
  size('Size'),

  /// Sort alphabetically by file name.
  name('Name'),

  /// Sort by media type.
  type('Type'),

  /// Sort by duration in milliseconds.
  duration('Duration');

  const MediaSortField(this.label);

  /// Display label for UI controls.
  final String label;
}

/// Immutable representation of an indexed photo, video, or audio item.
class MediaItem {
  /// Creates a [MediaItem].
  const MediaItem({
    required this.path,
    required this.name,
    required this.folder,
    required this.type,
    required this.sizeBytes,
    required this.modifiedAt,
    required this.dateTaken,
    required this.indexedAt,
    this.durationMs,
    this.width,
    this.height,
    this.thumbnailPath,
    this.previewClipPath,
  });

  /// Absolute file path.
  final String path;

  /// File name with extension.
  final String name;

  /// Parent directory path.
  final String folder;

  /// Media type ([MediaType.photo], [MediaType.video], or [MediaType.audio]).
  final MediaType type;

  /// File size in bytes.
  final int sizeBytes;

  /// Last modified timestamp (UTC).
  final DateTime modifiedAt;

  /// Media capture/creation timestamp (UTC), falling back to [modifiedAt].
  final DateTime dateTaken;

  /// Duration in milliseconds for video/audio, or `null` for photos.
  final int? durationMs;

  /// Pixel width for photos/videos, or `null`.
  final int? width;

  /// Pixel height for photos/videos, or `null`.
  final int? height;

  /// Cached local thumbnail path, or `null` if not yet generated / no cover art.
  final String? thumbnailPath;

  /// Cached local short video preview clip path, if generated.
  final String? previewClipPath;

  /// Timestamp when this item was last indexed (UTC).
  final DateTime indexedAt;

  /// Formatted `WxH` dimensions label, or `null` if unavailable.
  String? get dimensionsLabel {
    if (width == null || height == null || width! <= 0 || height! <= 0) {
      return null;
    }
    return '${width}x$height';
  }

  /// Formatted `MM:SS` or `HH:MM:SS` duration label, or `null` if unavailable.
  String? get durationLabel {
    if (durationMs == null || durationMs! <= 0) {
      return null;
    }
    final totalSeconds = (durationMs! / 1000).round();
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    final mm = minutes.toString().padLeft(2, '0');
    final ss = seconds.toString().padLeft(2, '0');
    if (hours > 0) {
      return '$hours:$mm:$ss';
    }
    return '$minutes:$ss';
  }

  /// Returns a copy with updated cached paths.
  MediaItem copyWith({
    String? thumbnailPath,
    String? previewClipPath,
  }) {
    return MediaItem(
      path: path,
      name: name,
      folder: folder,
      type: type,
      sizeBytes: sizeBytes,
      modifiedAt: modifiedAt,
      dateTaken: dateTaken,
      indexedAt: indexedAt,
      durationMs: durationMs,
      width: width,
      height: height,
      thumbnailPath: thumbnailPath ?? this.thumbnailPath,
      previewClipPath: previewClipPath ?? this.previewClipPath,
    );
  }
}

/// User-configured included and never-touch excluded folders for indexing.
class MediaLibraryConfig {
  /// Creates a [MediaLibraryConfig].
  const MediaLibraryConfig({
    this.includedFolders = const <String>[],
    this.excludedFolders = const <String>[],
  });

  /// Folders scanned for media files.
  final List<String> includedFolders;

  /// Folders that are never scanned or touched, even if nested in an included folder.
  final List<String> excludedFolders;

  /// Returns a copy with updated folder lists.
  MediaLibraryConfig copyWith({
    List<String>? includedFolders,
    List<String>? excludedFolders,
  }) {
    return MediaLibraryConfig(
      includedFolders: includedFolders ?? this.includedFolders,
      excludedFolders: excludedFolders ?? this.excludedFolders,
    );
  }
}

/// Live progress update emitted while indexing the media library.
class MediaIndexProgress {
  /// Creates a [MediaIndexProgress].
  const MediaIndexProgress({
    required this.scannedFiles,
    required this.indexedItems,
    required this.currentFolder,
    this.isComplete = false,
  });

  /// Total filesystem entries visited so far.
  final int scannedFiles;

  /// Total media items indexed so far.
  final int indexedItems;

  /// Folder currently being scanned.
  final String currentFolder;

  /// Whether indexing has completed.
  final bool isComplete;
}
