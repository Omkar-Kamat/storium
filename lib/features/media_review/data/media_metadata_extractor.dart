import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../domain/media_models.dart';

/// Extracted dimensions, duration, and capture date for a media file.
class ExtractedMediaMetadata {
  /// Creates an [ExtractedMediaMetadata].
  const ExtractedMediaMetadata({
    required this.dateTaken,
    this.durationMs,
    this.width,
    this.height,
  });

  /// Effective media date (creation tag if present, otherwise file modified time).
  final DateTime dateTaken;

  /// Duration in milliseconds for video/audio, or `null`.
  final int? durationMs;

  /// Pixel width for photo/video, or `null`.
  final int? width;

  /// Pixel height for photo/video, or `null`.
  final int? height;
}

/// Pure-Dart + `ffprobe` metadata extractor for photos, videos, and audio.
class MediaMetadataExtractor {
  /// Creates a [MediaMetadataExtractor].
  const MediaMetadataExtractor({this.ffprobeExecutable = 'ffprobe'});

  /// Executable name or path for `ffprobe`.
  final String ffprobeExecutable;

  static const Set<String> _imageExtensions = <String>{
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
  };

  static const Set<String> _videoExtensions = <String>{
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

  static const Set<String> _audioExtensions = <String>{
    'mp3',
    'wav',
    'flac',
    'aac',
    'ogg',
    'm4a',
    'wma',
    'opus',
    'aiff',
  };

  /// Returns the [MediaType] for [path], or `null` if not a supported media file.
  static MediaType? classifyPath(String path) {
    final dot = path.lastIndexOf('.');
    if (dot < 0 || dot == path.length - 1) {
      return null;
    }
    final ext = path.substring(dot + 1).toLowerCase();
    if (_imageExtensions.contains(ext)) {
      return MediaType.photo;
    }
    if (_videoExtensions.contains(ext)) {
      return MediaType.video;
    }
    if (_audioExtensions.contains(ext)) {
      return MediaType.audio;
    }
    return null;
  }

  /// Extracts metadata for [path] of [type] with filesystem [modifiedAt] fallback.
  Future<ExtractedMediaMetadata> extract({
    required String path,
    required MediaType type,
    required DateTime modifiedAt,
    bool allowFfprobe = true,
  }) async {
    if (type == MediaType.photo) {
      final dims = await _tryReadImageDimensions(path);
      if (dims != null) {
        return ExtractedMediaMetadata(
          dateTaken: modifiedAt,
          width: dims.$1,
          height: dims.$2,
        );
      }
      if (!allowFfprobe) {
        return ExtractedMediaMetadata(dateTaken: modifiedAt);
      }
      return _probeWithFfprobe(path, modifiedAt);
    }

    if (type == MediaType.audio && path.toLowerCase().endsWith('.wav')) {
      final wavDuration = await _tryReadWavDurationMs(path);
      if (wavDuration != null && !allowFfprobe) {
        return ExtractedMediaMetadata(
          dateTaken: modifiedAt,
          durationMs: wavDuration,
        );
      }
    }

    if (!allowFfprobe) {
      return ExtractedMediaMetadata(dateTaken: modifiedAt);
    }
    return _probeWithFfprobe(path, modifiedAt);
  }

  Future<(int, int)?> _tryReadImageDimensions(String path) async {
    RandomAccessFile? raf;
    try {
      raf = await File(path).open();
      final header = await raf.read(65536);
      if (header.length < 10) {
        return null;
      }

      // PNG: 89 50 4E 47 0D 0A 1A 0A, IHDR at offset 16..24
      if (header.length >= 24 &&
          header[0] == 0x89 &&
          header[1] == 0x50 &&
          header[2] == 0x4E &&
          header[3] == 0x47) {
        final data = ByteData.sublistView(header);
        final w = data.getUint32(16);
        final h = data.getUint32(20);
        if (w > 0 && h > 0) {
          return (w, h);
        }
      }

      // GIF: "GIF87a" or "GIF89a", width/height at 6..10 LE
      if (header.length >= 10 &&
          header[0] == 0x47 &&
          header[1] == 0x49 &&
          header[2] == 0x46) {
        final data = ByteData.sublistView(header);
        final w = data.getUint16(6, Endian.little);
        final h = data.getUint16(8, Endian.little);
        if (w > 0 && h > 0) {
          return (w, h);
        }
      }

      // BMP: "BM", width/height at 18..26 LE
      if (header.length >= 26 && header[0] == 0x42 && header[1] == 0x4D) {
        final data = ByteData.sublistView(header);
        final w = data.getInt32(18, Endian.little).abs();
        final h = data.getInt32(22, Endian.little).abs();
        if (w > 0 && h > 0) {
          return (w, h);
        }
      }

      // JPEG: FF D8 ... SOFn marker
      if (header[0] == 0xFF && header[1] == 0xD8) {
        var offset = 2;
        while (offset + 9 < header.length) {
          if (header[offset] != 0xFF) {
            offset++;
            continue;
          }
          final marker = header[offset + 1];
          if (marker == 0xD9 || marker == 0xDA) {
            break;
          }
          if (marker == 0x00 || (marker >= 0xD0 && marker <= 0xD7)) {
            offset += 2;
            continue;
          }
          final segLen = (header[offset + 2] << 8) | header[offset + 3];
          if (segLen < 2) {
            break;
          }
          final isSof = (marker >= 0xC0 && marker <= 0xC3) ||
              (marker >= 0xC5 && marker <= 0xC7) ||
              (marker >= 0xC9 && marker <= 0xCB) ||
              (marker >= 0xCD && marker <= 0xCF);
          if (isSof && offset + 8 < header.length) {
            final h = (header[offset + 5] << 8) | header[offset + 6];
            final w = (header[offset + 7] << 8) | header[offset + 8];
            if (w > 0 && h > 0) {
              return (w, h);
            }
            break;
          }
          offset += 2 + segLen;
        }
      }

      return null;
    } catch (_) {
      return null;
    } finally {
      await raf?.close();
    }
  }

  Future<int?> _tryReadWavDurationMs(String path) async {
    RandomAccessFile? raf;
    try {
      raf = await File(path).open();
      final header = await raf.read(44);
      if (header.length < 44) {
        return null;
      }
      if (ascii.decode(header.sublist(0, 4), allowInvalid: true) != 'RIFF' ||
          ascii.decode(header.sublist(8, 12), allowInvalid: true) != 'WAVE') {
        return null;
      }
      final data = ByteData.sublistView(header);
      final byteRate = data.getUint32(28, Endian.little);
      final dataSize = data.getUint32(40, Endian.little);
      if (byteRate <= 0 || dataSize <= 0) {
        return null;
      }
      return ((dataSize / byteRate) * 1000).round();
    } catch (_) {
      return null;
    } finally {
      await raf?.close();
    }
  }

  Future<ExtractedMediaMetadata> _probeWithFfprobe(
    String path,
    DateTime modifiedAt,
  ) async {
    try {
      final result = await Process.run(
        ffprobeExecutable,
        <String>[
          '-v',
          'quiet',
          '-print_format',
          'json',
          '-show_format',
          '-show_streams',
          path,
        ],
      );
      if (result.exitCode != 0) {
        return ExtractedMediaMetadata(dateTaken: modifiedAt);
      }

      final decoded = jsonDecode(result.stdout as String);
      if (decoded is! Map<String, dynamic>) {
        return ExtractedMediaMetadata(dateTaken: modifiedAt);
      }

      int? width;
      int? height;
      int? durationMs;
      var dateTaken = modifiedAt;

      final streams = decoded['streams'];
      if (streams is List) {
        for (final stream in streams) {
          if (stream is! Map<String, dynamic>) {
            continue;
          }
          final codecType = stream['codec_type'] as String?;
          if (codecType == 'video') {
            final w = stream['width'];
            final h = stream['height'];
            if (w is int && h is int && w > 0 && h > 0) {
              width ??= w;
              height ??= h;
            }
          }
          durationMs ??= _parseDurationMs(stream['duration']);
        }
      }

      final format = decoded['format'];
      if (format is Map<String, dynamic>) {
        durationMs ??= _parseDurationMs(format['duration']);
        final tags = format['tags'];
        if (tags is Map<String, dynamic>) {
          final rawTime =
              (tags['creation_time'] ?? tags['date'] ?? tags['DATE']) as String?;
          if (rawTime != null && rawTime.trim().isNotEmpty) {
            final parsed = DateTime.tryParse(rawTime.trim());
            if (parsed != null) {
              dateTaken = parsed.toUtc();
            }
          }
        }
      }

      return ExtractedMediaMetadata(
        dateTaken: dateTaken,
        durationMs: durationMs,
        width: width,
        height: height,
      );
    } catch (_) {
      return ExtractedMediaMetadata(dateTaken: modifiedAt);
    }
  }

  int? _parseDurationMs(Object? raw) {
    if (raw == null) {
      return null;
    }
    final seconds = double.tryParse(raw.toString());
    if (seconds == null || !seconds.isFinite || seconds <= 0) {
      return null;
    }
    return (seconds * 1000).round();
  }
}
