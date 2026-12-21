/// Document category classified by file extension.
enum DocumentType {
  /// PDF documents (`.pdf`).
  pdf('PDF'),

  /// Plain text, Markdown, and notes (`.txt`, `.md`, `.rtf`, `.log`).
  textAndNotes('Text & Notes'),

  /// Spreadsheets and tabular data (`.csv`, `.tsv`, `.xlsx`, `.xls`, `.ods`).
  spreadsheet('Spreadsheets'),

  /// Word processing and presentations (`.doc`, `.docx`, `.odt`, `.ppt`, `.pptx`, `.odp`).
  office('Word & Slides'),

  /// Structured config and data (`.json`, `.yaml`, `.yml`, `.xml`, `.toml`, `.ini`).
  dataAndConfig('Data & Config');

  const DocumentType(this.label);

  /// Display label.
  final String label;
}

/// Age bucket relative to the current date.
enum DocumentAgeBucket {
  /// Modified within the last 30 days.
  last30Days('Last 30 days'),

  /// Modified 1 to 6 months ago.
  oneToSixMonths('1–6 months'),

  /// Modified 6 to 12 months ago.
  sixToTwelveMonths('6–12 months'),

  /// Modified 1 to 2 years ago.
  oneToTwoYears('1–2 years'),

  /// Modified more than 2 years ago.
  overTwoYears('2+ years');

  const DocumentAgeBucket(this.label);

  /// Display label.
  final String label;

  /// Computes the [DocumentAgeBucket] for [modifiedAt] relative to [now].
  static DocumentAgeBucket fromDate(DateTime modifiedAt, {DateTime? now}) {
    final days = (now ?? DateTime.now()).difference(modifiedAt).inDays;
    if (days <= 30) {
      return DocumentAgeBucket.last30Days;
    }
    if (days <= 180) {
      return DocumentAgeBucket.oneToSixMonths;
    }
    if (days <= 365) {
      return DocumentAgeBucket.sixToTwelveMonths;
    }
    if (days <= 730) {
      return DocumentAgeBucket.oneToTwoYears;
    }
    return DocumentAgeBucket.overTwoYears;
  }
}

/// Sort order for the Documents list.
enum DocumentSortField {
  /// Sort by age (modified timestamp).
  age('Age'),

  /// Sort by document type.
  type('Type'),

  /// Sort by file size.
  size('Size'),

  /// Sort alphabetically by name.
  name('Name');

  const DocumentSortField(this.label);

  /// Display label.
  final String label;
}

/// Metadata for a discovered document file.
class DocumentItem {
  /// Creates a [DocumentItem].
  const DocumentItem({
    required this.path,
    required this.name,
    required this.folder,
    required this.extension,
    required this.sizeBytes,
    required this.modifiedAt,
    required this.type,
    required this.ageBucket,
  });

  /// Full path to the document.
  final String path;

  /// Base file name.
  final String name;

  /// Parent folder path.
  final String folder;

  /// Lowercase file extension without leading dot.
  final String extension;

  /// File size in bytes.
  final int sizeBytes;

  /// Last modified timestamp.
  final DateTime modifiedAt;

  /// Classified document type.
  final DocumentType type;

  /// Age bucket at scan time.
  final DocumentAgeBucket ageBucket;
}

/// Loaded preview payload for a PDF or text document.
class DocumentPreview {
  /// Creates a [DocumentPreview].
  const DocumentPreview({
    required this.path,
    required this.isPdf,
    this.textContent,
    this.isTruncated = false,
    this.errorMessage,
  });

  /// Path to the previewed file.
  final String path;

  /// Whether this preview was extracted from a PDF.
  final bool isPdf;

  /// Extracted text snippet, if available.
  final String? textContent;

  /// Whether the preview was truncated for display.
  final bool isTruncated;

  /// Error message if previewing failed or format is binary.
  final String? errorMessage;
}

/// Result of scanning documents across configured folders.
class DocumentScanResult {
  /// Creates a [DocumentScanResult].
  const DocumentScanResult({
    required this.items,
    required this.scannedFolders,
  });

  /// Discovered document items.
  final List<DocumentItem> items;

  /// Folders that were scanned.
  final List<String> scannedFolders;
}
