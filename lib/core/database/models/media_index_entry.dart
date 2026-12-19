/// Persisted metadata for an indexed photo, video, or audio file.
class MediaIndexEntry {
  /// Creates a [MediaIndexEntry].
  const MediaIndexEntry({
    required this.path,
    required this.name,
    required this.folder,
    required this.mediaType,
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

  /// Absolute file path (primary key).
  final String path;

  /// File name including extension.
  final String name;

  /// Parent directory path.
  final String folder;

  /// Media type string (`photo`, `video`, or `audio`).
  final String mediaType;

  /// File size in bytes.
  final int sizeBytes;

  /// Filesystem modification timestamp (UTC).
  final DateTime modifiedAt;

  /// Effective media date (EXIF/tag creation date or modified fallback, UTC).
  final DateTime dateTaken;

  /// Duration in milliseconds for video/audio items, or `null` for photos.
  final int? durationMs;

  /// Pixel width for photos/videos, or `null` when unknown/audio.
  final int? width;

  /// Pixel height for photos/videos, or `null` when unknown/audio.
  final int? height;

  /// Cached local thumbnail file path, if generated.
  final String? thumbnailPath;

  /// Cached local short video preview clip path, if generated.
  final String? previewClipPath;

  /// Timestamp when this entry was last indexed (UTC).
  final DateTime indexedAt;

  /// Returns a copy with updated fields.
  MediaIndexEntry copyWith({
    String? thumbnailPath,
    String? previewClipPath,
  }) {
    return MediaIndexEntry(
      path: path,
      name: name,
      folder: folder,
      mediaType: mediaType,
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
