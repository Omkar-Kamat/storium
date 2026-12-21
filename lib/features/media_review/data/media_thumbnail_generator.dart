import 'dart:io';

import '../domain/media_models.dart';

/// Generates and caches thumbnails and short video preview clips locally.
class MediaThumbnailGenerator {
  /// Creates a [MediaThumbnailGenerator].
  MediaThumbnailGenerator({
    this.ffmpegExecutable = 'ffmpeg',
    String? cacheRootPath,
  }) : _cacheRootOverride = cacheRootPath;

  /// Executable name or path for `ffmpeg`.
  final String ffmpegExecutable;
  final String? _cacheRootOverride;

  /// Resolves the root cache directory (`$XDG_CACHE_HOME/storage_keeper`).
  Directory resolveCacheRoot() {
    final override = _cacheRootOverride;
    if (override != null && override.isNotEmpty) {
      return Directory(override);
    }
    final env = Platform.environment;
    final xdgCache = env['XDG_CACHE_HOME']?.trim();
    if (xdgCache != null && xdgCache.isNotEmpty) {
      return Directory('$xdgCache/storage_keeper');
    }
    final home = env['HOME']?.trim();
    if (home != null && home.isNotEmpty) {
      return Directory('$home/.cache/storage_keeper');
    }
    return Directory('${Directory.current.path}/.storage_keeper_cache');
  }

  /// Computes a deterministic 64-bit FNV-1a cache key for [item].
  String cacheKeyFor(MediaItem item) {
    final input =
        '${item.path}|${item.sizeBytes}|${item.modifiedAt.millisecondsSinceEpoch}';
    var hash = 0xcbf29ce484222325;
    for (final unit in input.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
    }
    return hash.toRadixString(16).padLeft(16, '0');
  }

  /// Generates and caches a thumbnail for [item], or returns `null`.
  Future<String?> getOrGenerateThumbnail(MediaItem item) async {
    final existing = item.thumbnailPath;
    if (existing != null && File(existing).existsSync()) {
      return existing;
    }

    final thumbsDir = Directory('${resolveCacheRoot().path}/media_thumbs');
    if (!thumbsDir.existsSync()) {
      thumbsDir.createSync(recursive: true);
    }

    final outPath = '${thumbsDir.path}/${cacheKeyFor(item)}.jpg';
    final outFile = File(outPath);
    if (outFile.existsSync() && outFile.lengthSync() > 0) {
      return outPath;
    }

    switch (item.type) {
      case MediaType.photo:
        final ok = await _runFfmpeg(<String>[
          '-y',
          '-v',
          'error',
          '-i',
          item.path,
          '-vf',
          'scale=320:-2',
          '-q:v',
          '5',
          outPath,
        ]);
        if (ok && outFile.existsSync() && outFile.lengthSync() > 0) {
          return outPath;
        }
        // Direct fallback for Flutter-decodable image formats.
        if (_isDirectlyRenderableImage(item.path) &&
            File(item.path).existsSync()) {
          return item.path;
        }
        return null;

      case MediaType.video:
        final seekSeconds = _representativeSeekSeconds(item.durationMs);
        final ok = await _runFfmpeg(<String>[
          '-y',
          '-v',
          'error',
          '-ss',
          seekSeconds.toStringAsFixed(2),
          '-i',
          item.path,
          '-frames:v',
          '1',
          '-vf',
          'scale=320:-2',
          '-q:v',
          '5',
          outPath,
        ]);
        if (ok && outFile.existsSync() && outFile.lengthSync() > 0) {
          return outPath;
        }
        return null;

      case MediaType.audio:
        // Extract embedded cover art if present; otherwise return null so UI
        // renders a waveform icon.
        final ok = await _runFfmpeg(<String>[
          '-y',
          '-v',
          'error',
          '-i',
          item.path,
          '-an',
          '-map',
          '0:v:0',
          '-frames:v',
          '1',
          '-vf',
          'scale=320:-2',
          '-q:v',
          '5',
          outPath,
        ]);
        if (ok && outFile.existsSync() && outFile.lengthSync() > 0) {
          return outPath;
        }
        if (outFile.existsSync()) {
          outFile.deleteSync();
        }
        return null;
    }
  }

  /// Generates and caches a short preview clip for a video [item] on demand.
  Future<String?> generateVideoPreviewClip(
    MediaItem item, {
    int maxDurationSeconds = 4,
  }) async {
    if (item.type != MediaType.video) {
      return null;
    }

    final existing = item.previewClipPath;
    if (existing != null && File(existing).existsSync()) {
      return existing;
    }

    final previewsDir = Directory('${resolveCacheRoot().path}/media_previews');
    if (!previewsDir.existsSync()) {
      previewsDir.createSync(recursive: true);
    }

    final outPath = '${previewsDir.path}/${cacheKeyFor(item)}.mp4';
    final outFile = File(outPath);
    if (outFile.existsSync() && outFile.lengthSync() > 0) {
      return outPath;
    }

    final startSec = _representativeSeekSeconds(item.durationMs);
    final ok = await _runFfmpeg(<String>[
      '-y',
      '-v',
      'error',
      '-ss',
      startSec.toStringAsFixed(2),
      '-t',
      '$maxDurationSeconds',
      '-i',
      item.path,
      '-vf',
      'scale=480:-2',
      '-c:v',
      'libx264',
      '-preset',
      'ultrafast',
      '-crf',
      '28',
      '-movflags',
      '+faststart',
      '-an',
      outPath,
    ]);
    if (ok && outFile.existsSync() && outFile.lengthSync() > 0) {
      return outPath;
    }
    if (outFile.existsSync()) {
      outFile.deleteSync();
    }
    return null;
  }

  double _representativeSeekSeconds(int? durationMs) {
    if (durationMs == null || durationMs <= 1000) {
      return 0;
    }
    final quarterSec = (durationMs / 1000) * 0.25;
    return quarterSec.clamp(0.5, 3.0);
  }

  bool _isDirectlyRenderableImage(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.bmp');
  }

  Future<bool> _runFfmpeg(List<String> args) async {
    try {
      final result = await Process.run(ffmpegExecutable, args)
          .timeout(const Duration(seconds: 30));
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }
}
