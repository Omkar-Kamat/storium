/// Immutable record in the `scan_cache` table.
class ScanCacheEntry {
  /// Creates a [ScanCacheEntry].
  const ScanCacheEntry({
    required this.path,
    required this.sizeBytes,
    required this.modifiedAt,
    required this.category,
    required this.scannedAt,
    this.sha256,
  });

  /// Absolute file path (primary key).
  final String path;

  /// File size in bytes at scan time.
  final int sizeBytes;

  /// File modification UTC timestamp.
  final DateTime modifiedAt;

  /// Local classification (for example `photo`, `video`, `audio`, `document`).
  final String category;

  /// Optional SHA-256 hex digest for local duplicate detection.
  final String? sha256;

  /// UTC timestamp when this file was last scanned.
  final DateTime scannedAt;

  /// Returns a copy of this entry with the given fields replaced.
  ScanCacheEntry copyWith({
    String? path,
    int? sizeBytes,
    DateTime? modifiedAt,
    String? category,
    String? sha256,
    DateTime? scannedAt,
  }) {
    return ScanCacheEntry(
      path: path ?? this.path,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      modifiedAt: modifiedAt ?? this.modifiedAt,
      category: category ?? this.category,
      sha256: sha256 ?? this.sha256,
      scannedAt: scannedAt ?? this.scannedAt,
    );
  }
}
