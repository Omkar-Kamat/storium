import 'dart:typed_data';

/// Distinguishes between byte-for-byte exact duplicates and visually similar photos.
enum DuplicateKind {
  /// Files confirmed to have identical content bytes.
  exact('Exact duplicate'),

  /// Photos with matching perceptual fingerprints within the similarity threshold.
  similarPhoto('Similar photo');

  const DuplicateKind(this.label);

  /// Human-readable label for display.
  final String label;
}

/// Filter options for viewing duplicate groups in the Duplicates tab.
enum DuplicateFilter {
  /// Show both exact duplicate groups and similar photo groups.
  all('All groups'),

  /// Show only byte-for-byte exact duplicate groups.
  exactOnly('Exact duplicates'),

  /// Show only perceptually similar photo groups.
  similarOnly('Similar photos');

  const DuplicateFilter(this.label);

  /// Human-readable filter label.
  final String label;
}

/// Cached perceptual fingerprint record for a scanned photo, enabling instant
/// re-clustering when the user adjusts the similarity level.
class PhotoFingerprint {
  /// Creates a [PhotoFingerprint].
  const PhotoFingerprint({
    required this.path,
    required this.name,
    required this.folderPath,
    required this.sizeBytes,
    required this.modifiedAt,
    required this.width,
    required this.height,
    required this.dHash,
    this.dHashVertical = 0,
    this.colorSignature,
    this.rotatedDHashes,
    this.rotatedDHashVerticals,
  });

  /// Absolute file path on disk.
  final String path;

  /// Base file name.
  final String name;

  /// Parent directory path.
  final String folderPath;

  /// File size in bytes.
  final int sizeBytes;

  /// Last modified timestamp.
  final DateTime modifiedAt;

  /// Decoded pixel width.
  final int width;

  /// Decoded pixel height.
  final int height;

  /// 64-bit horizontal difference hash (dHash) perceptual fingerprint.
  final int dHash;

  /// 64-bit vertical difference hash (dHash) perceptual fingerprint.
  final int dHashVertical;

  /// Optional 4x4 RGB color signature (48 bytes) for color-aware matching.
  final Uint8List? colorSignature;

  /// Optional 64-bit horizontal `dHash` values for 90°, 180°, and 270° CW
  /// rotations.
  final List<int>? rotatedDHashes;

  /// Optional 64-bit vertical `dHash` values for 90°, 180°, and 270° CW
  /// rotations.
  final List<int>? rotatedDHashVerticals;

  /// Total pixel count (`width * height`).
  int get pixelCount => width * height;
}

/// A single file within a [DuplicateGroup].
class DuplicateItem {
  /// Creates a [DuplicateItem].
  const DuplicateItem({
    required this.path,
    required this.name,
    required this.folderPath,
    required this.sizeBytes,
    required this.modifiedAt,
    required this.isImage,
    this.width,
    this.height,
    this.similarityToAnchor = 100,
    this.keepReason = '',
    this.isEditedHint = false,
    this.isPreferredLocation = false,
    this.isProtectedCopy = false,
    this.protectionReason = '',
    this.qualityLabel = '',
    this.metadataSummary = '',
  });

  /// Absolute file path on disk.
  final String path;

  /// Base file name.
  final String name;

  /// Parent directory path.
  final String folderPath;

  /// File size in bytes.
  final int sizeBytes;

  /// Last modified timestamp.
  final DateTime modifiedAt;

  /// Whether this item is an image file with preview support.
  final bool isImage;

  /// Optional image width in pixels.
  final int? width;

  /// Optional image height in pixels.
  final int? height;

  /// Similarity percentage (`0..100`) relative to the group's primary copy.
  final int similarityToAnchor;

  /// Short explanation for why this copy is ranked as best to keep.
  final String keepReason;

  /// Whether the filename or folder suggests this is an edited photo version.
  final bool isEditedHint;

  /// Whether this copy lives in a user-preferred or organised library folder.
  final bool isPreferredLocation;

  /// Whether this copy is an intentional backup or protected copy that must
  /// not be selected for removal (`DUP-09`).
  final bool isProtectedCopy;

  /// Plain-language explanation of why this copy is protected.
  final String protectionReason;

  /// Plain-language quality/format summary (e.g., `Lossless PNG`, `High-detail JPEG`).
  final String qualityLabel;

  /// Plain-language metadata summary (e.g., capture/date or naming signal).
  final String metadataSummary;

  /// Whether this copy may be selected for removal by the user.
  bool get canSelectForRemoval => !isProtectedCopy;

  /// Total pixel count when dimensions are known, otherwise `0`.
  int get pixelCount =>
      (width != null && height != null) ? width! * height! : 0;

  /// Formatted resolution string (e.g., `1280x720`) or `null` if unknown.
  String? get resolutionLabel =>
      (width != null && height != null) ? '${width}x$height' : null;
}

/// A group of two or more duplicate or visually similar files.
class DuplicateGroup {
  /// Creates a [DuplicateGroup].
  const DuplicateGroup({
    required this.id,
    required this.kind,
    required this.items,
    required this.suggestedKeepPath,
    required this.similarityPercent,
    this.keepExplanation = '',
    this.recommendationReasons = const <String>[],
  });

  /// Deterministic identifier for this group.
  final String id;

  /// Whether this group represents exact duplicates or similar photos.
  final DuplicateKind kind;

  /// Copies belonging to this group, ordered with the suggested keep first.
  final List<DuplicateItem> items;

  /// Path of the copy automatically suggested to keep.
  final String suggestedKeepPath;

  /// Overall similarity percentage for this group (`100` for exact duplicates).
  final int similarityPercent;

  /// Plain-language explanation for why [suggestedKeepPath] is recommended,
  /// or why the user should compare copies manually.
  final String keepExplanation;

  /// Structured plain-language reasons supporting the recommendation (`DUP-07`).
  final List<String> recommendationReasons;

  /// Whether any copy in this group appears to be an edited photo.
  bool get hasEditedCopy => items.any((item) => item.isEditedHint);

  /// Whether any copy in this group is protected as an intentional backup or
  /// preferred copy.
  bool get hasProtectedCopy => items.any((item) => item.isProtectedCopy);

  /// Total bytes that would be freed if every non-protected copy except
  /// [suggestedKeepPath] were removed.
  int get defaultReclaimableBytes {
    var total = 0;
    for (final item in items) {
      if (item.path != suggestedKeepPath && item.canSelectForRemoval) {
        total += item.sizeBytes;
      }
    }
    return total;
  }
}

/// Complete result of a two-stage duplicate scan.
class DuplicateScanResult {
  /// Creates a [DuplicateScanResult].
  const DuplicateScanResult({
    required this.rootPath,
    required this.scannedFilesCount,
    required this.scannedPhotosCount,
    required this.exactGroups,
    required this.similarPhotoGroups,
    required this.photoFingerprints,
    required this.excludedExactPaths,
    required this.similarityPercent,
    required this.scanDuration,
    required this.scannedAt,
  });

  /// Root directory scanned.
  final String rootPath;

  /// Total regular files inspected during Stage 1.
  final int scannedFilesCount;

  /// Total photo files fingerprinted during Stage 2.
  final int scannedPhotosCount;

  /// Confirmed byte-for-byte exact duplicate groups.
  final List<DuplicateGroup> exactGroups;

  /// Perceptually similar photo groups at [similarityPercent].
  final List<DuplicateGroup> similarPhotoGroups;

  /// Cached photo fingerprints for instant re-grouping when similarity changes.
  final List<PhotoFingerprint> photoFingerprints;

  /// Non-anchor paths already covered by [exactGroups] so they are not
  /// double-counted in Stage 2.
  final Set<String> excludedExactPaths;

  /// Similarity threshold (`70..98`) used for [similarPhotoGroups].
  final int similarityPercent;

  /// Total elapsed scan duration.
  final Duration scanDuration;

  /// Timestamp when the scan finished.
  final DateTime scannedAt;

  /// Total reclaimable bytes across all groups using default keep suggestions.
  int get totalReclaimableBytes {
    var total = 0;
    for (final group in exactGroups) {
      total += group.defaultReclaimableBytes;
    }
    for (final group in similarPhotoGroups) {
      total += group.defaultReclaimableBytes;
    }
    return total;
  }
}
