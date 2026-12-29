import 'file_inbox_models.dart';

/// Pure-Dart utility that groups recognised sidecars and paired files with
/// their primary [FileInboxItem] (`INB-08`) and derives metadata labels
/// (`INB-02`).
abstract final class InboxSidecarGrouper {
  static const Set<String> _metadataSidecarExts = <String>{
    'xmp',
    'aae',
    'thm',
    'pp3',
    'dop',
    'on1',
    'cos',
  };

  static const Set<String> _mediaCompanionExts = <String>{
    'srt',
    'vtt',
    'ass',
    'ssa',
    'sub',
    'idx',
    'nfo',
    'lrc',
  };

  static const Set<String> _rawPhotoExts = <String>{
    'raw',
    'cr2',
    'cr3',
    'nef',
    'nrw',
    'arw',
    'srf',
    'sr2',
    'dng',
    'raf',
    'orf',
    'rw2',
    'pef',
  };

  static const Set<String> _standardPhotoPairExts = <String>{
    'jpg',
    'jpeg',
    'heic',
    'heif',
  };

  static const Set<String> _installerExts = <String>{
    'deb',
    'rpm',
    'appimage',
    'flatpak',
    'snap',
    'msi',
    'exe',
    'dmg',
    'pkg',
  };

  static const Set<String> _spreadsheetDataExts = <String>{
    'csv',
    'tsv',
    'xls',
    'xlsx',
    'ods',
    'json',
    'yaml',
    'yml',
    'xml',
  };

  static const Set<String> _codeExts = <String>{
    'dart',
    'py',
    'js',
    'ts',
    'rs',
    'go',
    'c',
    'cpp',
    'h',
    'sh',
    'sql',
  };

  /// Groups recognised sidecars and paired files (such as RAW+JPEG, `.xmp`,
  /// `.aae`, `.srt`, `.lrc`, `.nfo`) in the same directory onto their primary
  /// [FileInboxItem] so they stay together during review and filing (`INB-08`).
  static List<FileInboxItem> groupItems(List<FileInboxItem> items) {
    if (items.length <= 1) {
      return items
          .map(_withMetadataLabel)
          .toList(growable: false);
    }

    // Group by parent folder path so we only pair files in the same directory.
    final byFolder = <String, List<FileInboxItem>>{};
    for (final item in items) {
      (byFolder[item.folder] ??= <FileInboxItem>[]).add(item);
    }

    final result = <FileInboxItem>[];
    for (final folderItems in byFolder.values) {
      result.addAll(_groupFolderItems(folderItems));
    }
    return result;
  }

  /// Derives a plain-language metadata classification label for [item]
  /// (`INB-02`).
  static String inferMetadataLabel(FileInboxItem item) {
    if (item.metadataLabel != null && item.metadataLabel!.trim().isNotEmpty) {
      return item.metadataLabel!;
    }
    final lowerName = item.name.toLowerCase();
    final ext = _extensionOf(lowerName);

    if (item.associatedItems.any((s) => _rawPhotoExts.contains(_extensionOf(s.name.toLowerCase()))) ||
        (_rawPhotoExts.contains(ext) && item.associatedItems.isNotEmpty)) {
      return 'RAW + JPEG';
    }
    if (lowerName.contains('screenshot') ||
        lowerName.contains('screen shot') ||
        lowerName.contains('screencast')) {
      return 'Screenshot';
    }
    if (lowerName.contains('receipt') ||
        lowerName.contains('invoice') ||
        lowerName.contains('statement') ||
        lowerName.contains('tax')) {
      return 'Receipt / Finance';
    }
    if (item.kind == FileInboxKind.photo) {
      if (_rawPhotoExts.contains(ext)) {
        return 'RAW Photo';
      }
      if (lowerName.startsWith('img_') ||
          lowerName.startsWith('dsc') ||
          lowerName.startsWith('pxl_') ||
          lowerName.startsWith('dcim')) {
        return 'Camera Photo';
      }
      return 'Image';
    }
    if (item.kind == FileInboxKind.video) {
      return 'Video Clip';
    }
    if (item.kind == FileInboxKind.audio) {
      return 'Audio Track';
    }
    if (ext == 'pdf') {
      return 'PDF Document';
    }
    if (_spreadsheetDataExts.contains(ext)) {
      return 'Spreadsheet & Data';
    }
    if (_installerExts.contains(ext)) {
      return 'Installer & Package';
    }
    if (_codeExts.contains(ext)) {
      return 'Code & Scripts';
    }
    if (_metadataSidecarExts.contains(ext) || _mediaCompanionExts.contains(ext)) {
      return 'Sidecar / Companion';
    }
    if (item.kind == FileInboxKind.document) {
      return 'Document';
    }
    if (item.kind == FileInboxKind.archive) {
      return 'Archive';
    }
    return 'General File';
  }

  static List<FileInboxItem> _groupFolderItems(List<FileInboxItem> folderItems) {
    // Map lowercase full filename -> item, and lowercase stem -> list of items.
    final byExactName = <String, FileInboxItem>{};
    final byStem = <String, List<FileInboxItem>>{};
    for (final item in folderItems) {
      final lower = item.name.toLowerCase();
      byExactName[lower] = item;
      final stem = _stemOf(lower);
      if (stem.isNotEmpty) {
        (byStem[stem] ??= <FileInboxItem>[]).add(item);
      }
    }

    final consumedPaths = <String>{};
    final attachedByPrimaryPath = <String, List<FileInboxItem>>{};

    // Pass 1: RAW + JPEG/HEIC pairs with matching stem.
    for (final entry in byStem.entries) {
      final group = entry.value;
      if (group.length < 2) {
        continue;
      }
      FileInboxItem? primaryPhoto;
      final rawFiles = <FileInboxItem>[];
      for (final candidate in group) {
        final ext = _extensionOf(candidate.name.toLowerCase());
        if (primaryPhoto == null && _standardPhotoPairExts.contains(ext)) {
          primaryPhoto = candidate;
        } else if (_rawPhotoExts.contains(ext)) {
          rawFiles.add(candidate);
        }
      }
      if (primaryPhoto != null && rawFiles.isNotEmpty) {
        final list = attachedByPrimaryPath[primaryPhoto.path] ??=
            <FileInboxItem>[];
        for (final raw in rawFiles) {
          if (raw.path != primaryPhoto.path && consumedPaths.add(raw.path)) {
            list.add(raw);
          }
        }
      }
    }

    // Pass 2: Metadata & subtitle/companion sidecars (e.g. photo.jpg.xmp or photo.xmp).
    for (final item in folderItems) {
      if (consumedPaths.contains(item.path)) {
        continue;
      }
      final lower = item.name.toLowerCase();
      final ext = _extensionOf(lower);
      final isMetaSidecar = _metadataSidecarExts.contains(ext);
      final isMediaSidecar = _mediaCompanionExts.contains(ext);
      if (!isMetaSidecar && !isMediaSidecar) {
        continue;
      }

      final stem = _stemOf(lower);
      FileInboxItem? primary;

      // Double-extension sidecar: `IMG_1234.JPG.xmp` -> look up `img_1234.jpg`.
      final exactCandidate = byExactName[stem];
      if (exactCandidate != null &&
          exactCandidate.path != item.path &&
          !consumedPaths.contains(exactCandidate.path)) {
        primary = exactCandidate;
      }

      // Single-stem sidecar: `IMG_1234.xmp` or `movie.srt`.
      if (primary == null) {
        final stemPeers = byStem[stem] ?? const <FileInboxItem>[];
        for (final peer in stemPeers) {
          if (peer.path == item.path || consumedPaths.contains(peer.path)) {
            continue;
          }
          final peerExt = _extensionOf(peer.name.toLowerCase());
          if (_metadataSidecarExts.contains(peerExt) ||
              _mediaCompanionExts.contains(peerExt)) {
            continue;
          }
          if (isMediaSidecar &&
              peer.kind != FileInboxKind.video &&
              peer.kind != FileInboxKind.audio) {
            continue;
          }
          if (isMetaSidecar &&
              peer.kind != FileInboxKind.photo &&
              peer.kind != FileInboxKind.video) {
            continue;
          }
          primary = peer;
          break;
        }
      }

      if (primary != null && consumedPaths.add(item.path)) {
        (attachedByPrimaryPath[primary.path] ??= <FileInboxItem>[]).add(item);
      }
    }

    final output = <FileInboxItem>[];
    for (final item in folderItems) {
      if (consumedPaths.contains(item.path)) {
        continue;
      }
      final attached = attachedByPrimaryPath[item.path] ?? const <FileInboxItem>[];
      final enriched = item.copyWith(
        extension: item.extension.isNotEmpty
            ? item.extension
            : _extensionOf(item.name.toLowerCase()),
        associatedItems: attached,
      );
      output.add(_withMetadataLabel(enriched));
    }
    return output;
  }

  static FileInboxItem _withMetadataLabel(FileInboxItem item) {
    final ext = item.extension.isNotEmpty
        ? item.extension
        : _extensionOf(item.name.toLowerCase());
    final withExt = item.extension == ext ? item : item.copyWith(extension: ext);
    return withExt.copyWith(metadataLabel: inferMetadataLabel(withExt));
  }

  static String _extensionOf(String lowerName) {
    final dot = lowerName.lastIndexOf('.');
    if (dot <= 0 || dot == lowerName.length - 1) {
      return '';
    }
    return lowerName.substring(dot + 1);
  }

  static String _stemOf(String lowerName) {
    final dot = lowerName.lastIndexOf('.');
    if (dot <= 0) {
      return lowerName;
    }
    return lowerName.substring(0, dot);
  }
}
