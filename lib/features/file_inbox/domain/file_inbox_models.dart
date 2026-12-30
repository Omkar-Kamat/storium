import '../../../core/database/models/trash_index_entry.dart';

/// Supported file categories discovered in the File Inbox.
enum FileInboxKind {
  /// Still images (JPEG, PNG, WebP, GIF, HEIC, SVG, RAW, etc.).
  photo('photo', 'Photo', 0),

  /// Video files (MP4, MKV, MOV, WebM, AVI, etc.).
  video('video', 'Video', 1),

  /// Audio files (MP3, WAV, FLAC, AAC, OGG, M4A, Opus, etc.).
  audio('audio', 'Audio', 2),

  /// Documents and text files (PDF, DOCX, TXT, MD, CSV, XLSX, etc.).
  document('document', 'Document', 3),

  /// Archives and disk images (ZIP, TAR, GZ, 7Z, RAR, ISO, etc.).
  archive('archive', 'Archive', 4),

  /// Any other uncategorized file.
  other('other', 'Other', 5);

  const FileInboxKind(this.storageValue, this.label, this.sortOrder);

  /// Persisted string value stored in `inbox_items.media_type`.
  final String storageValue;

  /// Human-friendly singular label.
  final String label;

  /// Deterministic ordering when sorting by type.
  final int sortOrder;

  /// Whether this kind belongs to the `Files` filter chip.
  bool get isFileBucket =>
      this == audio || this == document || this == archive || this == other;

  /// Parses a [FileInboxKind] from its [storageValue].
  static FileInboxKind fromStorageValue(String value) {
    return FileInboxKind.values.firstWhere(
      (kind) => kind.storageValue == value,
      orElse: () => FileInboxKind.other,
    );
  }
}

/// Filter chips shown at the top of the File Inbox.
enum FileInboxFilter {
  /// All pending files across every category.
  all('All'),

  /// Pending photos.
  photos('Photos'),

  /// Pending videos.
  videos('Videos'),

  /// Pending audio, documents, archives, and other files.
  files('Files');

  const FileInboxFilter(this.label);

  /// Display label for the filter chip.
  final String label;

  /// Returns whether [kind] matches this filter.
  bool matches(FileInboxKind kind) {
    return switch (this) {
      FileInboxFilter.all => true,
      FileInboxFilter.photos => kind == FileInboxKind.photo,
      FileInboxFilter.videos => kind == FileInboxKind.video,
      FileInboxFilter.files => kind.isFileBucket,
    };
  }
}

/// Counts for each [FileInboxFilter] chip.
class FileInboxFilterCounts {
  /// Creates a [FileInboxFilterCounts].
  const FileInboxFilterCounts({
    this.all = 0,
    this.photos = 0,
    this.videos = 0,
    this.files = 0,
  });

  /// Computes counts from [items].
  factory FileInboxFilterCounts.fromItems(Iterable<FileInboxItem> items) {
    var all = 0;
    var photos = 0;
    var videos = 0;
    var files = 0;
    for (final item in items) {
      all++;
      switch (item.kind) {
        case FileInboxKind.photo:
          photos++;
        case FileInboxKind.video:
          videos++;
        case FileInboxKind.audio:
        case FileInboxKind.document:
        case FileInboxKind.archive:
        case FileInboxKind.other:
          files++;
      }
    }
    return FileInboxFilterCounts(
      all: all,
      photos: photos,
      videos: videos,
      files: files,
    );
  }

  /// Total count of all pending items.
  final int all;

  /// Count of pending photos.
  final int photos;

  /// Count of pending videos.
  final int videos;

  /// Count of pending audio, documents, archives, and other files.
  final int files;

  /// Returns the count corresponding to [filter].
  int countFor(FileInboxFilter filter) {
    return switch (filter) {
      FileInboxFilter.all => all,
      FileInboxFilter.photos => photos,
      FileInboxFilter.videos => videos,
      FileInboxFilter.files => files,
    };
  }
}

/// Sort orders supported by the File Inbox.
enum FileInboxSort {
  /// Most recently modified files first.
  newest('Newest'),

  /// Largest files first.
  largest('Largest'),

  /// Grouped by file type, then sorted by name.
  type('Type');

  const FileInboxSort(this.label);

  /// Display label for the sort control.
  final String label;
}

/// Grouping modes supported by the Smart Inbox (`INB-02`).
enum FileInboxGroupBy {
  /// Flat list without group headers.
  none('None'),

  /// Group by modification date bucket (Today, Yesterday, This week, Month).
  date('Date'),

  /// Group by file kind (Photos, Videos, Audio, Documents, Archives, Other).
  type('Type'),

  /// Group by configured source folder label.
  source('Source'),

  /// Group by available metadata classification (Screenshots, Camera, PDFs, etc.).
  metadata('Metadata');

  const FileInboxGroupBy(this.label);

  /// Display label for the group selector.
  final String label;
}

/// A logical group of [FileInboxItem]s for display and batch actions (`INB-02`).
class FileInboxGroup {
  /// Creates a [FileInboxGroup].
  const FileInboxGroup({
    required this.key,
    required this.label,
    required this.items,
  });

  /// Stable key for this group.
  final String key;

  /// Human-friendly group title.
  final String label;

  /// Items belonging to this group.
  final List<FileInboxItem> items;

  /// Combined logical bytes of all items (including associated sidecars).
  int get totalBytes => items.fold<int>(
    0,
    (sum, item) => sum + item.totalGroupBytes,
  );
}

/// An unorganised file waiting for review in the File Inbox.
class FileInboxItem {
  /// Creates a [FileInboxItem].
  const FileInboxItem({
    required this.path,
    required this.name,
    required this.folder,
    required this.sourceFolderLabel,
    required this.kind,
    required this.sizeBytes,
    required this.modifiedAt,
    required this.detectedAt,
    this.thumbnailPath,
    this.extension = '',
    this.metadataLabel,
    this.associatedItems = const <FileInboxItem>[],
  });

  /// Absolute file path on disk.
  final String path;

  /// Display file name with extension.
  final String name;

  /// Parent directory path.
  final String folder;

  /// Friendly source folder label (e.g., `Downloads` or `Pictures/Trip`).
  final String sourceFolderLabel;

  /// Categorized file kind.
  final FileInboxKind kind;

  /// File size in bytes.
  final int sizeBytes;

  /// Last modified timestamp (UTC).
  final DateTime modifiedAt;

  /// Timestamp when the file entered the inbox (UTC).
  final DateTime detectedAt;

  /// Optional cached thumbnail path for photos, videos, or audio cover art.
  final String? thumbnailPath;

  /// Lowercase file extension without leading dot (e.g. `jpg`, `pdf`), if any.
  final String extension;

  /// Optional metadata classification label (e.g. `Screenshot`, `RAW + JPEG`).
  final String? metadataLabel;

  /// Recognised sidecar or paired files kept together with this item (`INB-08`).
  final List<FileInboxItem> associatedItems;

  /// Total size of this item plus all [associatedItems].
  int get totalGroupBytes =>
      sizeBytes +
      associatedItems.fold<int>(0, (sum, sidecar) => sum + sidecar.sizeBytes);

  /// All files in this logical unit (primary + [associatedItems]).
  List<FileInboxItem> get allGroupItems =>
      <FileInboxItem>[this, ...associatedItems];

  /// Returns a copy with optional fields replaced.
  FileInboxItem copyWith({
    String? path,
    String? name,
    String? folder,
    String? sourceFolderLabel,
    FileInboxKind? kind,
    int? sizeBytes,
    DateTime? modifiedAt,
    DateTime? detectedAt,
    String? thumbnailPath,
    String? extension,
    String? metadataLabel,
    List<FileInboxItem>? associatedItems,
  }) {
    return FileInboxItem(
      path: path ?? this.path,
      name: name ?? this.name,
      folder: folder ?? this.folder,
      sourceFolderLabel: sourceFolderLabel ?? this.sourceFolderLabel,
      kind: kind ?? this.kind,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      modifiedAt: modifiedAt ?? this.modifiedAt,
      detectedAt: detectedAt ?? this.detectedAt,
      thumbnailPath: thumbnailPath ?? this.thumbnailPath,
      extension: extension ?? this.extension,
      metadataLabel: metadataLabel ?? this.metadataLabel,
      associatedItems: associatedItems ?? this.associatedItems,
    );
  }
}

/// Snapshot returned after loading or scanning the File Inbox.
class FileInboxSnapshot {
  /// Creates a [FileInboxSnapshot].
  const FileInboxSnapshot({
    required this.items,
    required this.watchedFolders,
    required this.keptCount,
    required this.scannedAt,
  });

  /// Pending items waiting to be organised.
  final List<FileInboxItem> items;

  /// Currently configured watched folders.
  final List<String> watchedFolders;

  /// Number of files currently marked kept/reviewed in watched folders.
  final int keptCount;

  /// Timestamp of this snapshot (UTC).
  final DateTime scannedAt;
}

/// Kind of reversible File Inbox action for Undo support.
enum FileInboxUndoKind {
  /// File was kept in place (marked reviewed).
  keep,

  /// File was moved to Recovery.
  trash,
}

/// Token representing an undoable File Inbox action.
class FileInboxUndoToken {
  /// Creates a [FileInboxUndoToken].
  const FileInboxUndoToken({
    required this.kind,
    required this.item,
    this.trashEntry,
  });

  /// Type of action that was performed.
  final FileInboxUndoKind kind;

  /// The affected inbox item.
  final FileInboxItem item;

  /// Trash entry when [kind] is [FileInboxUndoKind.trash].
  final TrashIndexEntry? trashEntry;
}

/// Pure-Dart classifier mapping file names/paths to [FileInboxKind].
abstract final class FileInboxClassifier {
  static const Set<String> _photoExts = <String>{
    'jpg',
    'jpeg',
    'png',
    'gif',
    'webp',
    'bmp',
    'tiff',
    'tif',
    'heic',
    'heif',
    'avif',
    'svg',
    'raw',
    'cr2',
    'nef',
    'arw',
    'dng',
    'ico',
  };

  static const Set<String> _videoExts = <String>{
    'mp4',
    'mkv',
    'avi',
    'mov',
    'wmv',
    'flv',
    'webm',
    'm4v',
    'mpg',
    'mpeg',
    '3gp',
    'ts',
    'mts',
    'ogv',
  };

  static const Set<String> _audioExts = <String>{
    'mp3',
    'wav',
    'flac',
    'aac',
    'ogg',
    'm4a',
    'wma',
    'opus',
    'aiff',
    'mid',
    'midi',
  };

  static const Set<String> _documentExts = <String>{
    'pdf',
    'doc',
    'docx',
    'xls',
    'xlsx',
    'ppt',
    'pptx',
    'odt',
    'ods',
    'odp',
    'txt',
    'md',
    'markdown',
    'rtf',
    'csv',
    'tsv',
    'epub',
    'tex',
    'pages',
    'numbers',
    'key',
  };

  static const Set<String> _archiveExts = <String>{
    'zip',
    'tar',
    'gz',
    'tgz',
    'bz2',
    'xz',
    '7z',
    'rar',
    'zst',
    'lz4',
    'iso',
    'img',
  };

  /// Classifies [pathOrName] into a [FileInboxKind] by extension.
  static FileInboxKind classify(String pathOrName) {
    final dotIndex = pathOrName.lastIndexOf('.');
    final slashIndex = pathOrName.lastIndexOf('/');
    if (dotIndex <= slashIndex + 1 || dotIndex == pathOrName.length - 1) {
      return FileInboxKind.other;
    }
    final ext = pathOrName.substring(dotIndex + 1).toLowerCase();
    if (_photoExts.contains(ext)) {
      return FileInboxKind.photo;
    }
    if (_videoExts.contains(ext)) {
      return FileInboxKind.video;
    }
    if (_audioExts.contains(ext)) {
      return FileInboxKind.audio;
    }
    if (_documentExts.contains(ext)) {
      return FileInboxKind.document;
    }
    if (_archiveExts.contains(ext)) {
      return FileInboxKind.archive;
    }
    return FileInboxKind.other;
  }
}
