import 'dart:typed_data';

/// High-level preview category for Universal Quick Look (`QLK-02`).
enum QuickLookMediaKind {
  /// Raster image previewable inline.
  image('Image'),

  /// Video file playable inline with audio/video controls.
  video('Video'),

  /// Audio file playable inline with cover art or waveform fallback.
  audio('Audio'),

  /// PDF document previewable via safe text extraction (no active scripts).
  pdf('PDF'),

  /// Plain-text or source/markup file rendered strictly as read-only text.
  text('Text'),

  /// Folder entry (metadata & contents summary).
  folder('Folder'),

  /// Binary or unrecognised file type with metadata & Open With actions.
  unsupported('File');

  const QuickLookMediaKind(this.label);

  /// Plain-language label shown in metadata and headers.
  final String label;
}

/// Normalised item descriptor passed to Quick Look from any Storium screen.
class QuickLookItem {
  /// Creates a [QuickLookItem].
  const QuickLookItem({
    required this.path,
    required this.displayName,
    this.sizeBytes = 0,
    this.modifiedAt,
    this.extension = '',
    this.categoryLabel,
    this.parentPath,
    this.isFolder = false,
    this.isProtected = false,
    this.isOffline = false,
    this.offlineReason,
    this.width,
    this.height,
    this.durationMs,
    this.thumbnailPath,
    this.extraMetadata = const <String, String>{},
  });

  /// Actual path on disk (or last known path if offline/disconnected).
  final String path;

  /// Human-friendly file name shown in the Quick Look header.
  final String displayName;

  /// File size in bytes.
  final int sizeBytes;

  /// Last modified timestamp, if known.
  final DateTime? modifiedAt;

  /// File extension without leading dot (lowercase preferred).
  final String extension;

  /// Optional human-readable category label (e.g. `Photos`, `Documents`).
  final String? categoryLabel;

  /// Optional parent folder path shown in metadata.
  final String? parentPath;

  /// Whether this item represents a directory.
  final bool isFolder;

  /// Whether this path is in a protected location.
  final bool isProtected;

  /// Whether the item is known to be on a disconnected drive or removed.
  final bool isOffline;

  /// Optional explanation when [isOffline] is `true`.
  final String? offlineReason;

  /// Optional media width in pixels.
  final int? width;

  /// Optional media height in pixels.
  final int? height;

  /// Optional media duration in milliseconds.
  final int? durationMs;

  /// Optional pre-generated disk thumbnail path.
  final String? thumbnailPath;

  /// Optional extra key-value metadata (e.g. `Original path` in Recovery).
  final Map<String, String> extraMetadata;

  /// Lowercase extension without leading dot.
  String get normalizedExtension {
    final trimmed = extension.trim().toLowerCase();
    if (trimmed.isNotEmpty) {
      return trimmed.startsWith('.') ? trimmed.substring(1) : trimmed;
    }
    final dot = displayName.lastIndexOf('.');
    if (dot <= 0 || dot == displayName.length - 1) {
      return '';
    }
    return displayName.substring(dot + 1).toLowerCase();
  }

  /// Resolved parent directory path.
  String get resolvedParentPath {
    final explicit = parentPath;
    if (explicit != null && explicit.isNotEmpty) {
      return explicit;
    }
    final slash = path.lastIndexOf('/');
    if (slash <= 0) {
      return '/';
    }
    return path.substring(0, slash);
  }
}

/// Native Linux desktop application available to open a file (`QLK-03`).
class QuickLookOpenWithApp {
  /// Creates a [QuickLookOpenWithApp].
  const QuickLookOpenWithApp({
    required this.id,
    required this.name,
    this.desktopFile,
    this.isDefault = false,
  });

  /// Desktop entry ID (e.g. `org.gnome.Loupe.desktop`).
  final String id;

  /// Human-readable application name (e.g. `Image Viewer`).
  final String name;

  /// Full path to the `.desktop` file if resolved.
  final String? desktopFile;

  /// Whether this is the system default application for the file's MIME type.
  final bool isDefault;
}

/// Loaded preview payload returned by [QuickLookService].
class QuickLookPreviewPayload {
  /// Creates a [QuickLookPreviewPayload].
  const QuickLookPreviewPayload({
    required this.path,
    required this.kind,
    this.imageBytes,
    this.thumbnailBytes,
    this.textContent,
    this.isTruncated = false,
    this.width,
    this.height,
    this.durationMs,
    this.mimeType,
    this.isCorrupt = false,
    this.isDisconnected = false,
    this.isUnsupported = false,
    this.errorMessage,
    this.openWithApps = const <QuickLookOpenWithApp>[],
  });

  /// File path that was previewed.
  final String path;

  /// Classified preview kind.
  final QuickLookMediaKind kind;

  /// Full-size image bytes for inline image display.
  final Uint8List? imageBytes;

  /// Cached or generated thumbnail bytes (also used as audio cover art).
  final Uint8List? thumbnailBytes;

  /// Extracted text snippet for text, script, or PDF previews.
  final String? textContent;

  /// Whether [textContent] was truncated to the preview byte/char limit.
  final bool isTruncated;

  /// Image/video width in pixels if known.
  final int? width;

  /// Image/video height in pixels if known.
  final int? height;

  /// Media duration in milliseconds if known.
  final int? durationMs;

  /// Detected MIME type, if available.
  final String? mimeType;

  /// Whether the file appears unreadable, empty, or corrupted (`QLK-07`).
  final bool isCorrupt;

  /// Whether the file is missing or on a disconnected drive (`QLK-07`).
  final bool isDisconnected;

  /// Whether the file type has no inline preview (`QLK-07`).
  final bool isUnsupported;

  /// Human-friendly error or status explanation.
  final String? errorMessage;

  /// Discovered native Open With applications (`QLK-03`).
  final List<QuickLookOpenWithApp> openWithApps;
}
