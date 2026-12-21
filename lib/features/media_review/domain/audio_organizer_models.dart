/// High-level classification of an audio file.
enum AudioCategory {
  /// Music tracks (default when not classified as podcast or voice note).
  music('Music'),

  /// Spoken-word podcasts or episodes.
  podcast('Podcast'),

  /// Voice memos, call recordings, or dictations.
  voiceNote('Voice Note');

  const AudioCategory(this.label);

  /// Display label.
  final String label;
}

/// Grouping modes for the Audio Organizer view.
enum AudioGroupingMode {
  /// Group audio files by artist name.
  artist('By Artist'),

  /// Group audio files by album name.
  album('By Album'),

  /// Show podcasts grouped by show/artist.
  podcasts('Podcasts'),

  /// Show voice notes grouped by folder or year.
  voiceNotes('Voice Notes'),

  /// Show flagged duplicates and low-quality copies.
  flagged('Flagged');

  const AudioGroupingMode(this.label);

  /// Display label for the grouping tab.
  final String label;
}

/// Rich audio item with tag metadata and quality/duplicate flags.
class AudioTrackItem {
  /// Creates an [AudioTrackItem].
  const AudioTrackItem({
    required this.path,
    required this.name,
    required this.folder,
    required this.sizeBytes,
    required this.modifiedAt,
    required this.category,
    this.title,
    this.artist,
    this.album,
    this.durationMs,
    this.bitrateKbps,
    this.sampleRateHz,
    this.isLowQuality = false,
    this.lowQualityReason,
    this.duplicateGroupId,
    this.isSuggestedKeepInDuplicateGroup = false,
  });

  /// Full path to the audio file.
  final String path;

  /// Base file name.
  final String name;

  /// Parent folder path.
  final String folder;

  /// File size in bytes.
  final int sizeBytes;

  /// Last modified timestamp.
  final DateTime modifiedAt;

  /// Classified category (music, podcast, voice note).
  final AudioCategory category;

  /// Track title from tags, if present.
  final String? title;

  /// Artist or creator name from tags, if present.
  final String? artist;

  /// Album or podcast show name from tags, if present.
  final String? album;

  /// Duration in milliseconds, if known.
  final int? durationMs;

  /// Audio bitrate in kbps, if known.
  final int? bitrateKbps;

  /// Audio sample rate in Hz, if known.
  final int? sampleRateHz;

  /// Whether this file is flagged as a low-quality copy.
  final bool isLowQuality;

  /// Plain-language explanation of why [isLowQuality] is true.
  final String? lowQualityReason;

  /// Non-null when this track has one or more exact duplicates.
  final String? duplicateGroupId;

  /// Whether this copy is the suggested best copy to keep in its duplicate group.
  final bool isSuggestedKeepInDuplicateGroup;

  /// Whether this track is part of a duplicate group.
  bool get isDuplicate => duplicateGroupId != null;

  /// Whether this track is flagged for review (duplicate or low-quality).
  bool get isFlagged => isDuplicate || isLowQuality;

  /// Display title falling back to filename.
  String get displayTitle =>
      (title != null && title!.trim().isNotEmpty) ? title!.trim() : name;

  /// Display artist falling back to `Unknown Artist`.
  String get displayArtist =>
      (artist != null && artist!.trim().isNotEmpty)
          ? artist!.trim()
          : 'Unknown Artist';

  /// Display album falling back to `Unknown Album`.
  String get displayAlbum =>
      (album != null && album!.trim().isNotEmpty)
          ? album!.trim()
          : 'Unknown Album';
}

/// Group of [AudioTrackItem]s under a shared heading.
class AudioGroup {
  /// Creates an [AudioGroup].
  const AudioGroup({
    required this.title,
    required this.items,
  });

  /// Group heading (artist name, album name, etc.).
  final String title;

  /// Audio tracks belonging to this group.
  final List<AudioTrackItem> items;

  /// Combined size in bytes of all tracks in this group.
  int get totalBytes => items.fold(0, (sum, item) => sum + item.sizeBytes);
}

/// Result of scanning audio files across configured folders.
class AudioScanResult {
  /// Creates an [AudioScanResult].
  const AudioScanResult({
    required this.tracks,
    required this.scannedFolders,
    required this.duplicateCount,
    required this.lowQualityCount,
  });

  /// All discovered audio tracks.
  final List<AudioTrackItem> tracks;

  /// Folders that were scanned.
  final List<String> scannedFolders;

  /// Number of tracks belonging to duplicate groups.
  final int duplicateCount;

  /// Number of tracks flagged as low quality.
  final int lowQualityCount;
}
