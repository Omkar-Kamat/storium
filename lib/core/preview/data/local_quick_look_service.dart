import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../domain/quick_look_models.dart';
import '../domain/quick_look_service.dart';
import 'native_open_with_service.dart';
import 'shared_thumbnail_cache.dart';

/// Shared pure-Dart implementation of [QuickLookService] (`QLK-01` to `QLK-08`).
class LocalQuickLookService implements QuickLookService {
  /// Creates a [LocalQuickLookService].
  LocalQuickLookService({
    SharedThumbnailCache? thumbnailCache,
    NativeOpenWithService? openWithService,
    PreviewCommandRunner? commandRunner,
    this.pdftotextExecutable = 'pdftotext',
    this.maxFullImageBytes = 25 * 1024 * 1024,
    this.maxTextPreviewBytes = 32 * 1024,
    this.maxTextPreviewChars = 12000,
  })  : _thumbnailCache = thumbnailCache ?? SharedThumbnailCache(),
        _openWithService = openWithService ?? LinuxOpenWithService(),
        _runCommand = commandRunner ?? Process.run;

  final SharedThumbnailCache _thumbnailCache;
  final NativeOpenWithService _openWithService;
  final PreviewCommandRunner _runCommand;

  /// Executable name or path for `pdftotext`.
  final String pdftotextExecutable;

  /// Maximum image file size read directly into memory for full-size preview.
  final int maxFullImageBytes;

  /// Maximum byte slice read for text previews.
  final int maxTextPreviewBytes;

  /// Maximum character count returned in text/PDF previews.
  final int maxTextPreviewChars;

  static const Set<String> _imageExtensions = <String>{
    'png',
    'jpg',
    'jpeg',
    'gif',
    'webp',
    'bmp',
    'ico',
    'heic',
    'heif',
    'avif',
    'tif',
    'tiff',
  };

  static const Set<String> _directFlutterImageExtensions = <String>{
    'png',
    'jpg',
    'jpeg',
    'gif',
    'webp',
    'bmp',
    'ico',
  };

  static const Set<String> _videoExtensions = <String>{
    'mp4',
    'mkv',
    'mov',
    'avi',
    'webm',
    'm4v',
    'flv',
    'wmv',
    'mpeg',
    'mpg',
    '3gp',
  };

  static const Set<String> _audioExtensions = <String>{
    'mp3',
    'flac',
    'wav',
    'ogg',
    'oga',
    'opus',
    'm4a',
    'aac',
    'wma',
    'aiff',
  };

  /// Extensions rendered strictly as read-only plain text so embedded scripts
  /// or active document content are never executed (`QLK-08`).
  static const Set<String> _textAndSafeSourceExtensions = <String>{
    'txt',
    'md',
    'markdown',
    'log',
    'csv',
    'tsv',
    'json',
    'yaml',
    'yml',
    'toml',
    'ini',
    'conf',
    'cfg',
    'env',
    'rtf',
    'xml',
    'xsl',
    'xslt',
    'svg',
    'html',
    'htm',
    'xhtml',
    'css',
    'scss',
    'js',
    'mjs',
    'cjs',
    'ts',
    'tsx',
    'jsx',
    'dart',
    'py',
    'sh',
    'bash',
    'zsh',
    'fish',
    'rb',
    'pl',
    'php',
    'go',
    'rs',
    'c',
    'h',
    'cpp',
    'hpp',
    'java',
    'kt',
    'sql',
    'desktop',
    'service',
    'gitignore',
    'dockerignore',
  };

  /// Exposed [SharedThumbnailCache] for callers needing direct cache access.
  SharedThumbnailCache get thumbnailCache => _thumbnailCache;

  @override
  QuickLookMediaKind classify(QuickLookItem item) {
    if (item.isFolder) {
      return QuickLookMediaKind.folder;
    }
    final ext = item.normalizedExtension;
    if (_imageExtensions.contains(ext)) {
      return QuickLookMediaKind.image;
    }
    if (_videoExtensions.contains(ext)) {
      return QuickLookMediaKind.video;
    }
    if (_audioExtensions.contains(ext)) {
      return QuickLookMediaKind.audio;
    }
    if (ext == 'pdf') {
      return QuickLookMediaKind.pdf;
    }
    if (_textAndSafeSourceExtensions.contains(ext)) {
      return QuickLookMediaKind.text;
    }
    return QuickLookMediaKind.unsupported;
  }

  @override
  Uint8List? getCachedThumbnail(
    String path, {
    int? sizeBytes,
    DateTime? modifiedAt,
  }) {
    return _thumbnailCache.get(
      path,
      sizeBytes: sizeBytes,
      modifiedAt: modifiedAt,
    );
  }

  @override
  Future<Uint8List?> loadThumbnailBytes(QuickLookItem item) {
    final kind = classify(item);
    return _thumbnailCache.getOrLoad(item, kind);
  }

  @override
  void clearCache() {
    _thumbnailCache.clear();
  }

  @override
  Future<List<QuickLookOpenWithApp>> listOpenWithApps(String path) {
    return _openWithService.listAppsForFile(path);
  }

  @override
  Future<bool> openDefault(String path) {
    return _openWithService.openDefault(path);
  }

  @override
  Future<bool> openWithApp(String path, QuickLookOpenWithApp app) {
    return _openWithService.openWithApp(path, app);
  }

  @override
  Future<bool> showInFolder(String path) {
    return _openWithService.showInFolder(path);
  }

  @override
  Future<QuickLookPreviewPayload> loadPreview(QuickLookItem item) async {
    final kind = classify(item);

    if (item.isOffline) {
      return QuickLookPreviewPayload(
        path: item.path,
        kind: kind,
        width: item.width,
        height: item.height,
        durationMs: item.durationMs,
        isDisconnected: true,
        errorMessage: item.offlineReason ??
            'This file is on a disconnected drive and cannot be previewed right now.',
      );
    }

    if (item.isFolder) {
      final dir = Directory(item.path);
      if (!await dir.exists()) {
        return QuickLookPreviewPayload(
          path: item.path,
          kind: QuickLookMediaKind.folder,
          isDisconnected: true,
          errorMessage: 'Folder is no longer available on disk.',
        );
      }
      final apps = await _safeListApps(item.path);
      return QuickLookPreviewPayload(
        path: item.path,
        kind: QuickLookMediaKind.folder,
        openWithApps: apps,
      );
    }

    final file = File(item.path);
    try {
      if (!await file.exists()) {
        return QuickLookPreviewPayload(
          path: item.path,
          kind: kind,
          width: item.width,
          height: item.height,
          durationMs: item.durationMs,
          isDisconnected: true,
          errorMessage:
              'File is no longer available on disk (it may have been moved, deleted, or disconnected).',
        );
      }
    } on FileSystemException catch (error) {
      return QuickLookPreviewPayload(
        path: item.path,
        kind: kind,
        isDisconnected: true,
        errorMessage: 'Cannot access file: ${error.message}',
      );
    }

    final appsFuture = _safeListApps(item.path);
    final mimeFuture = _safeDetectMime(item.path);

    try {
      final stat = await file.stat();
      if (stat.size == 0 && kind != QuickLookMediaKind.text) {
        return QuickLookPreviewPayload(
          path: item.path,
          kind: kind,
          mimeType: await mimeFuture,
          isCorrupt: true,
          errorMessage: 'This file is empty (0 bytes) and cannot be previewed.',
          openWithApps: await appsFuture,
        );
      }

      switch (kind) {
        case QuickLookMediaKind.image:
          return await _loadImagePreview(
            item,
            file,
            stat.size,
            mimeType: await mimeFuture,
            openWithApps: await appsFuture,
          );
        case QuickLookMediaKind.video:
        case QuickLookMediaKind.audio:
          final thumb = await _thumbnailCache.getOrLoad(item, kind);
          return QuickLookPreviewPayload(
            path: item.path,
            kind: kind,
            thumbnailBytes: thumb,
            width: item.width,
            height: item.height,
            durationMs: item.durationMs,
            mimeType: await mimeFuture,
            openWithApps: await appsFuture,
          );
        case QuickLookMediaKind.pdf:
          return await _loadPdfPreview(
            item,
            mimeType: await mimeFuture,
            openWithApps: await appsFuture,
          );
        case QuickLookMediaKind.text:
          return await _loadTextPreview(
            item,
            file,
            stat.size,
            mimeType: await mimeFuture,
            openWithApps: await appsFuture,
          );
        case QuickLookMediaKind.folder:
        case QuickLookMediaKind.unsupported:
          final ext = item.normalizedExtension;
          return QuickLookPreviewPayload(
            path: item.path,
            kind: QuickLookMediaKind.unsupported,
            mimeType: await mimeFuture,
            isUnsupported: true,
            errorMessage: ext.isEmpty
                ? 'No inline preview is available for this file type.'
                : 'No inline preview is available for .$ext files.',
            openWithApps: await appsFuture,
          );
      }
    } on FileSystemException catch (error) {
      return QuickLookPreviewPayload(
        path: item.path,
        kind: kind,
        isCorrupt: true,
        errorMessage: 'Could not read file: ${error.message}',
        openWithApps: await appsFuture,
      );
    }
  }

  Future<QuickLookPreviewPayload> _loadImagePreview(
    QuickLookItem item,
    File file,
    int fileSize, {
    required String? mimeType,
    required List<QuickLookOpenWithApp> openWithApps,
  }) async {
    final ext = item.normalizedExtension;
    final cachedThumb = _thumbnailCache.get(
      item.path,
      sizeBytes: item.sizeBytes > 0 ? item.sizeBytes : fileSize,
      modifiedAt: item.modifiedAt,
    );

    if (fileSize > maxFullImageBytes) {
      final thumb = cachedThumb ??
          await _thumbnailCache.getOrLoad(item, QuickLookMediaKind.image);
      if (thumb != null && thumb.isNotEmpty) {
        return QuickLookPreviewPayload(
          path: item.path,
          kind: QuickLookMediaKind.image,
          imageBytes: thumb,
          thumbnailBytes: thumb,
          width: item.width,
          height: item.height,
          mimeType: mimeType,
          openWithApps: openWithApps,
        );
      }
      return QuickLookPreviewPayload(
        path: item.path,
        kind: QuickLookMediaKind.image,
        width: item.width,
        height: item.height,
        mimeType: mimeType,
        errorMessage:
            'Image is larger than ${maxFullImageBytes ~/ (1024 * 1024)} MB; full-size preview skipped.',
        openWithApps: openWithApps,
      );
    }

    if (!_directFlutterImageExtensions.contains(ext)) {
      final thumb = cachedThumb ??
          await _thumbnailCache.getOrLoad(item, QuickLookMediaKind.image);
      if (thumb != null && thumb.isNotEmpty) {
        return QuickLookPreviewPayload(
          path: item.path,
          kind: QuickLookMediaKind.image,
          imageBytes: thumb,
          thumbnailBytes: thumb,
          width: item.width,
          height: item.height,
          mimeType: mimeType,
          openWithApps: openWithApps,
        );
      }
      return QuickLookPreviewPayload(
        path: item.path,
        kind: QuickLookMediaKind.image,
        width: item.width,
        height: item.height,
        mimeType: mimeType,
        isUnsupported: true,
        errorMessage: 'Could not decode .$ext image preview.',
        openWithApps: openWithApps,
      );
    }

    final bytes = await file.readAsBytes();
    if (!_looksLikeValidImageHeader(ext, bytes)) {
      return QuickLookPreviewPayload(
        path: item.path,
        kind: QuickLookMediaKind.image,
        width: item.width,
        height: item.height,
        mimeType: mimeType,
        isCorrupt: true,
        errorMessage:
            'Could not decode image preview. The file may be corrupted.',
        openWithApps: openWithApps,
      );
    }

    return QuickLookPreviewPayload(
      path: item.path,
      kind: QuickLookMediaKind.image,
      imageBytes: bytes,
      thumbnailBytes: cachedThumb,
      width: item.width,
      height: item.height,
      mimeType: mimeType,
      openWithApps: openWithApps,
    );
  }

  Future<QuickLookPreviewPayload> _loadTextPreview(
    QuickLookItem item,
    File file,
    int fileSize, {
    required String? mimeType,
    required List<QuickLookOpenWithApp> openWithApps,
  }) async {
    final bytes = await file
        .openRead(0, maxTextPreviewBytes + 1)
        .fold<List<int>>(<int>[], (acc, chunk) => acc..addAll(chunk));
    var truncated = bytes.length > maxTextPreviewBytes ||
        fileSize > maxTextPreviewBytes;
    final slice = truncated && bytes.length > maxTextPreviewBytes
        ? bytes.sublist(0, maxTextPreviewBytes)
        : bytes;
    var text = utf8.decode(slice, allowMalformed: true);
    if (text.length > maxTextPreviewChars) {
      text = text.substring(0, maxTextPreviewChars);
      truncated = true;
    }
    return QuickLookPreviewPayload(
      path: item.path,
      kind: QuickLookMediaKind.text,
      textContent: text,
      isTruncated: truncated,
      mimeType: mimeType,
      openWithApps: openWithApps,
    );
  }

  Future<QuickLookPreviewPayload> _loadPdfPreview(
    QuickLookItem item, {
    required String? mimeType,
    required List<QuickLookOpenWithApp> openWithApps,
  }) async {
    // Only extract plain text; never execute embedded PDF scripts (`QLK-08`).
    try {
      final result = await _runCommand(pdftotextExecutable, <String>[
        '-f',
        '1',
        '-l',
        '5',
        item.path,
        '-',
      ]);
      if (result.exitCode == 0 && result.stdout is String) {
        var text = (result.stdout as String).trim();
        if (text.isNotEmpty) {
          var truncated = false;
          if (text.length > maxTextPreviewChars) {
            text = text.substring(0, maxTextPreviewChars);
            truncated = true;
          }
          return QuickLookPreviewPayload(
            path: item.path,
            kind: QuickLookMediaKind.pdf,
            textContent: text,
            isTruncated: truncated,
            mimeType: mimeType,
            openWithApps: openWithApps,
          );
        }
      }
    } catch (_) {
      // pdftotext optional; fall back to pure-Dart PDF text stream parser.
    }

    try {
      final bytes = await File(item.path)
          .openRead(0, 128 * 1024)
          .fold<List<int>>(<int>[], (acc, chunk) => acc..addAll(chunk));
      final raw = latin1.decode(bytes, allowInvalid: true);
      if (!raw.contains('%PDF-')) {
        return QuickLookPreviewPayload(
          path: item.path,
          kind: QuickLookMediaKind.pdf,
          mimeType: mimeType,
          isCorrupt: true,
          errorMessage:
              'Could not read PDF preview. The file header is invalid or corrupted.',
          openWithApps: openWithApps,
        );
      }
      final extracted = extractPdfTextFallback(raw);
      if (extracted.isNotEmpty) {
        var truncated = false;
        var text = extracted;
        if (text.length > maxTextPreviewChars) {
          text = text.substring(0, maxTextPreviewChars);
          truncated = true;
        }
        return QuickLookPreviewPayload(
          path: item.path,
          kind: QuickLookMediaKind.pdf,
          textContent: text,
          isTruncated: truncated,
          mimeType: mimeType,
          openWithApps: openWithApps,
        );
      }
      return QuickLookPreviewPayload(
        path: item.path,
        kind: QuickLookMediaKind.pdf,
        mimeType: mimeType,
        errorMessage:
            'No extractable text found in PDF (it may be scanned, encrypted, or compressed).',
        openWithApps: openWithApps,
      );
    } on FileSystemException catch (error) {
      return QuickLookPreviewPayload(
        path: item.path,
        kind: QuickLookMediaKind.pdf,
        mimeType: mimeType,
        isCorrupt: true,
        errorMessage: 'Could not read PDF preview: ${error.message}',
        openWithApps: openWithApps,
      );
    }
  }

  /// Extracts literal `(text) Tj` strings from uncompressed PDF streams
  /// when `pdftotext` is unavailable.
  static String extractPdfTextFallback(String rawPdf) {
    final buffer = StringBuffer();
    final tjRegex = RegExp(r'\(([^()\\]*(?:\\.[^()\\]*)*)\)\s*Tj');
    for (final match in tjRegex.allMatches(rawPdf)) {
      final snippet = match.group(1);
      if (snippet != null && snippet.trim().isNotEmpty) {
        buffer.writeln(
          snippet
              .replaceAll(r'\(', '(')
              .replaceAll(r'\)', ')')
              .replaceAll(r'\\', r'\'),
        );
      }
    }
    return buffer.toString().trim();
  }

  static bool _looksLikeValidImageHeader(String ext, Uint8List bytes) {
    if (bytes.length < 4) {
      return false;
    }
    switch (ext) {
      case 'png':
        return bytes.length >= 8 &&
            bytes[0] == 0x89 &&
            bytes[1] == 0x50 &&
            bytes[2] == 0x4E &&
            bytes[3] == 0x47;
      case 'jpg':
      case 'jpeg':
        return bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF;
      case 'gif':
        return bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46;
      case 'bmp':
        return bytes[0] == 0x42 && bytes[1] == 0x4D;
      case 'webp':
        return bytes.length >= 12 &&
            bytes[0] == 0x52 &&
            bytes[1] == 0x49 &&
            bytes[2] == 0x46 &&
            bytes[3] == 0x46 &&
            bytes[8] == 0x57 &&
            bytes[9] == 0x45 &&
            bytes[10] == 0x42 &&
            bytes[11] == 0x50;
      default:
        return true;
    }
  }

  Future<List<QuickLookOpenWithApp>> _safeListApps(String path) async {
    try {
      return await _openWithService.listAppsForFile(path);
    } catch (_) {
      return const <QuickLookOpenWithApp>[];
    }
  }

  Future<String?> _safeDetectMime(String path) async {
    try {
      return await _openWithService.detectMimeType(path);
    } catch (_) {
      return null;
    }
  }
}
