import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import '../../../features/media_review/data/media_thumbnail_generator.dart';
import '../../../features/media_review/domain/media_models.dart';
import '../domain/quick_look_models.dart';

/// Shared bounded LRU thumbnail cache with in-flight deduplication (`QLK-05`).
class SharedThumbnailCache {
  /// Creates a [SharedThumbnailCache].
  SharedThumbnailCache({
    MediaThumbnailGenerator? thumbnailGenerator,
    this.maxEntries = 240,
    this.maxTotalBytes = 64 * 1024 * 1024,
    this.maxDirectPhotoFallbackBytes = 6 * 1024 * 1024,
  }) : _thumbnailGenerator = thumbnailGenerator ?? MediaThumbnailGenerator();

  final MediaThumbnailGenerator _thumbnailGenerator;

  /// Maximum number of thumbnails kept in memory.
  final int maxEntries;

  /// Maximum total bytes of thumbnails kept in memory.
  final int maxTotalBytes;

  /// Maximum image size for direct fallback read when `ffmpeg` is absent.
  final int maxDirectPhotoFallbackBytes;

  final LinkedHashMap<String, Uint8List> _memoryCache =
      LinkedHashMap<String, Uint8List>();
  final Map<String, Future<Uint8List?>> _inFlight =
      <String, Future<Uint8List?>>{};
  int _currentBytes = 0;

  /// Number of entries currently held in memory.
  int get entryCount => _memoryCache.length;

  /// Total bytes currently held in memory.
  int get currentBytes => _currentBytes;

  /// Builds a deterministic cache key for [path], [sizeBytes], and [modifiedAt].
  static String buildKey(
    String path, {
    int? sizeBytes,
    DateTime? modifiedAt,
  }) {
    final mtime = modifiedAt?.millisecondsSinceEpoch ?? 0;
    final size = sizeBytes ?? -1;
    return '$path|$size|$mtime';
  }

  /// Returns cached thumbnail bytes synchronously if present in memory.
  Uint8List? get(
    String path, {
    int? sizeBytes,
    DateTime? modifiedAt,
  }) {
    final key = buildKey(path, sizeBytes: sizeBytes, modifiedAt: modifiedAt);
    final hit = _memoryCache.remove(key);
    if (hit != null) {
      _memoryCache[key] = hit;
      return hit;
    }
    // Also check path-only prefix if caller didn't pass size/mtime.
    if (sizeBytes == null && modifiedAt == null) {
      final prefix = '$path|';
      for (final entryKey in _memoryCache.keys.toList().reversed) {
        if (entryKey.startsWith(prefix)) {
          final bytes = _memoryCache.remove(entryKey)!;
          _memoryCache[entryKey] = bytes;
          return bytes;
        }
      }
    }
    return null;
  }

  /// Stores [bytes] in the LRU cache, evicting oldest entries if needed.
  void put(
    String path,
    Uint8List bytes, {
    int? sizeBytes,
    DateTime? modifiedAt,
  }) {
    if (bytes.isEmpty || bytes.length > maxTotalBytes) {
      return;
    }
    final key = buildKey(path, sizeBytes: sizeBytes, modifiedAt: modifiedAt);
    final previous = _memoryCache.remove(key);
    if (previous != null) {
      _currentBytes -= previous.length;
    }
    _memoryCache[key] = bytes;
    _currentBytes += bytes.length;
    _evictIfNeeded();
  }

  /// Clears all in-memory cached thumbnails.
  void clear() {
    _memoryCache.clear();
    _currentBytes = 0;
  }

  /// Lazily loads or generates a thumbnail for [item], deduplicating concurrent
  /// requests for the same item.
  Future<Uint8List?> getOrLoad(
    QuickLookItem item,
    QuickLookMediaKind kind,
  ) {
    if (item.isOffline || item.isFolder) {
      return Future<Uint8List?>.value();
    }
    if (kind != QuickLookMediaKind.image &&
        kind != QuickLookMediaKind.video &&
        kind != QuickLookMediaKind.audio) {
      return Future<Uint8List?>.value();
    }

    final cached = get(
      item.path,
      sizeBytes: item.sizeBytes,
      modifiedAt: item.modifiedAt,
    );
    if (cached != null) {
      return Future<Uint8List?>.value(cached);
    }

    final key = buildKey(
      item.path,
      sizeBytes: item.sizeBytes,
      modifiedAt: item.modifiedAt,
    );
    final existingFuture = _inFlight[key];
    if (existingFuture != null) {
      return existingFuture;
    }

    final future = _loadFromDiskOrGenerate(item, kind).then((bytes) {
      if (bytes != null && bytes.isNotEmpty) {
        put(
          item.path,
          bytes,
          sizeBytes: item.sizeBytes,
          modifiedAt: item.modifiedAt,
        );
      }
      return bytes;
    }).whenComplete(() {
      _inFlight.remove(key);
    });

    _inFlight[key] = future;
    return future;
  }

  Future<Uint8List?> _loadFromDiskOrGenerate(
    QuickLookItem item,
    QuickLookMediaKind kind,
  ) async {
    try {
      final existingThumb = item.thumbnailPath;
      if (existingThumb != null && existingThumb.isNotEmpty) {
        final thumbFile = File(existingThumb);
        if (await thumbFile.exists()) {
          final bytes = await thumbFile.readAsBytes();
          if (bytes.isNotEmpty) {
            return bytes;
          }
        }
      }

      final sourceFile = File(item.path);
      if (!await sourceFile.exists()) {
        return null;
      }

      final mediaType = switch (kind) {
        QuickLookMediaKind.image => MediaType.photo,
        QuickLookMediaKind.video => MediaType.video,
        QuickLookMediaKind.audio => MediaType.audio,
        _ => MediaType.photo,
      };

      final mediaItem = MediaItem(
        path: item.path,
        name: item.displayName,
        folder: item.resolvedParentPath,
        type: mediaType,
        sizeBytes: item.sizeBytes,
        modifiedAt: item.modifiedAt ?? DateTime.fromMillisecondsSinceEpoch(0),
        dateTaken: item.modifiedAt ?? DateTime.fromMillisecondsSinceEpoch(0),
        indexedAt: DateTime.now(),
        durationMs: item.durationMs,
        width: item.width,
        height: item.height,
        thumbnailPath: item.thumbnailPath,
      );

      final generatedPath =
          await _thumbnailGenerator.getOrGenerateThumbnail(mediaItem);
      if (generatedPath != null) {
        final file = File(generatedPath);
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          if (bytes.isNotEmpty) {
            return bytes;
          }
        }
      }

      if (kind == QuickLookMediaKind.image &&
          item.sizeBytes > 0 &&
          item.sizeBytes <= maxDirectPhotoFallbackBytes) {
        final bytes = await sourceFile.readAsBytes();
        if (bytes.isNotEmpty) {
          return bytes;
        }
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  void _evictIfNeeded() {
    while (_memoryCache.length > maxEntries || _currentBytes > maxTotalBytes) {
      if (_memoryCache.isEmpty) {
        _currentBytes = 0;
        break;
      }
      final oldestKey = _memoryCache.keys.first;
      final removed = _memoryCache.remove(oldestKey);
      if (removed != null) {
        _currentBytes -= removed.length;
      }
    }
  }
}
